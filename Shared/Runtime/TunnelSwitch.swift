import Darwin
import Foundation
import CoreFoundation
import os

struct CachedNodeChoice: Equatable, Sendable {
    let endpoint: WARPEndpoint
    let automatic: Bool
    static func resolve(_ cache: NodeCache, stored: String?, measurements: [String: NodeMeasurement] = [:]) -> Self? {
        if let stored, stored != "auto", let endpoint = cache.results.first(where: { $0.endpoint.id == stored })?.endpoint {
            return Self(endpoint: endpoint, automatic: false)
        }
        return rankedEndpoints(in: cache, measurements: measurements).first.map { Self(endpoint: $0, automatic: true) }
    }

    static func rankedEndpoints(in cache: NodeCache, measurements: [String: NodeMeasurement]) -> [WARPEndpoint] {
        let indexed = Array(cache.results.enumerated())
        var healthy: [(idx: Int, ep: WARPEndpoint, ms: Int)] = []
        var failed: [WARPEndpoint] = []
        for (idx, res) in indexed {
            let ep = res.endpoint
            if let live = measurements[ep.id]?.latencyMS {
                if live < 0 {
                    failed.append(ep)
                } else if live > 0 {
                    healthy.append((idx, ep, live))
                } else {
                    let med = res.median.flatMap { $0 > 0 ? Int($0) : nil } ?? Int.max
                    healthy.append((idx, ep, med))
                }
            } else {
                let med = res.median.flatMap { $0 > 0 ? Int($0) : nil } ?? Int.max
                healthy.append((idx, ep, med))
            }
        }
        healthy.sort { lhs, rhs in
            if lhs.ms != rhs.ms { return lhs.ms < rhs.ms }
            return lhs.idx < rhs.idx
        }
        return healthy.map(\.ep) + failed
    }
}

enum CachedTunnelTarget {
    /// A cache must match the running network snapshot; queued MTU/DNS changes stay queued.
    static func load(kind: WARPProtocol, running: UserSettings, latest: UserSettings,
        accounts: any AccountStoring, caches: any NodeCacheStoring, now: Date = Date()) throws -> NodeCache? {
        let settings = running.forProtocol(kind).withCachePolicy(from: latest)
        guard settings.addressFamily == running.addressFamily,
              let account = try accounts.load(kind), let cache = try caches.load(for: settings),
              cache.isValid(for: account, now: now, family: settings.addressFamily, settings: settings) else { return nil }
        return cache
    }
}

extension UserSettings {
    func forProtocol(_ kind: WARPProtocol) -> Self { var value = self; value.tunnelProtocol = kind; return value }
}

/// Equal dual-primary tunnel target representation (Cloudflare WG/AWG vs GLaDOS AnyTLS).
enum TunnelTarget: Codable, Equatable, Sendable {
    case cloudflare(endpoint: WARPEndpoint, accountID: String?)
    case glados(nodeID: String, nodeName: String, server: String, port: Int)

    var endpointID: String {
        switch self {
        case .cloudflare(let endpoint, _):
            return endpoint.id
        case .glados(let nodeID, let nodeName, _, _):
            let label = nodeName.isEmpty ? nodeID : nodeName
            return "glados:\(label)"
        }
    }

    var isGLaDOS: Bool {
        if case .glados = self { return true }
        return false
    }

}

/// Atomic file write using temp file + fsync + POSIX rename for cross-process crash safety.
enum AtomicFileWriter {
    static func write(_ data: Data, to destination: URL) throws {
        let dir = destination.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        let tmp = dir.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tmp, options: [.completeFileProtectionUntilFirstUserAuthentication])
        let fd = open(tmp.path, O_RDONLY)
        guard fd >= 0 else {
            let err = errno
            try? FileManager.default.removeItem(at: tmp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
        if fsync(fd) != 0 {
            let err = errno
            close(fd)
            try? FileManager.default.removeItem(at: tmp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
        close(fd)
        if Darwin.rename(tmp.path, destination.path) != 0 {
            let err = errno
            try? FileManager.default.removeItem(at: tmp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
        let dirFD = open(dir.path, O_RDONLY)
        if dirFD >= 0 {
            _ = fsync(dirFD)
            close(dirFD)
        }
    }
}

struct ActiveTunnelState: Codable, Equatable, Sendable {
    let sessionID: UUID
    let startedAt: Date
    let endpoint: WARPEndpoint
    var settings: UserSettings
    let automatic: Bool
    var revision: Int = 0
    var lastRequestID: UUID? = nil
    var tunOpenCount: Int = 1
    var routingRevision: String? = nil
    var gladosNodeID: String? = nil
    var gladosNodeName: String? = nil
    var gladosServer: String? = nil
    var gladosPort: Int? = nil
    var target: TunnelTarget? = nil

    enum CodingKeys: String, CodingKey {
        case sessionID, startedAt, endpoint, settings, automatic
        case revision, lastRequestID, tunOpenCount, routingRevision
        case gladosNodeID, gladosNodeName, gladosServer, gladosPort, target
    }

    init(
        sessionID: UUID,
        startedAt: Date,
        endpoint: WARPEndpoint,
        settings: UserSettings,
        automatic: Bool,
        revision: Int = 0,
        lastRequestID: UUID? = nil,
        tunOpenCount: Int = 1,
        routingRevision: String? = nil,
        gladosNodeID: String? = nil,
        gladosNodeName: String? = nil,
        gladosServer: String? = nil,
        gladosPort: Int? = nil,
        target: TunnelTarget? = nil
    ) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.endpoint = endpoint
        self.settings = settings
        self.automatic = automatic
        self.revision = revision
        self.lastRequestID = lastRequestID
        self.tunOpenCount = tunOpenCount
        self.routingRevision = routingRevision
        self.gladosNodeID = gladosNodeID
        self.gladosNodeName = gladosNodeName
        self.gladosServer = gladosServer
        self.gladosPort = gladosPort
        if let target {
            self.target = target
        } else if let gid = gladosNodeID, !gid.isEmpty {
            self.target = .glados(
                nodeID: gid,
                nodeName: gladosNodeName ?? gid,
                server: gladosServer ?? "",
                port: gladosPort ?? 443
            )
        } else {
            self.target = .cloudflare(endpoint: endpoint, accountID: nil)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decode(UUID.self, forKey: .sessionID)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endpoint = try c.decode(WARPEndpoint.self, forKey: .endpoint)
        settings = try c.decode(UserSettings.self, forKey: .settings)
        automatic = try c.decode(Bool.self, forKey: .automatic)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        lastRequestID = try c.decodeIfPresent(UUID.self, forKey: .lastRequestID)
        tunOpenCount = try c.decodeIfPresent(Int.self, forKey: .tunOpenCount) ?? 1
        routingRevision = try c.decodeIfPresent(String.self, forKey: .routingRevision)
        gladosNodeID = try c.decodeIfPresent(String.self, forKey: .gladosNodeID)
        gladosNodeName = try c.decodeIfPresent(String.self, forKey: .gladosNodeName)
        gladosServer = try c.decodeIfPresent(String.self, forKey: .gladosServer)
        gladosPort = try c.decodeIfPresent(Int.self, forKey: .gladosPort)
        if let decodedTarget = try c.decodeIfPresent(TunnelTarget.self, forKey: .target) {
            target = decodedTarget
        } else if let gid = gladosNodeID, !gid.isEmpty {
            target = .glados(
                nodeID: gid,
                nodeName: gladosNodeName ?? gid,
                server: gladosServer ?? "",
                port: gladosPort ?? 443
            )
        } else {
            target = .cloudflare(endpoint: endpoint, accountID: nil)
        }
    }

    var effectiveEndpointID: String {
        if let target { return target.endpointID }
        if let gid = gladosNodeID, !gid.isEmpty {
            return "glados:\(gladosNodeName ?? gid)"
        }
        return endpoint.id
    }

    var isRunningGLaDOS: Bool {
        if let target { return target.isGLaDOS }
        return gladosNodeID != nil
    }

    func selecting(_ endpoint: WARPEndpoint, automatic: Bool, requestID: UUID, settings: UserSettings) -> Self {
        var next = Self(
            sessionID: sessionID,
            startedAt: startedAt,
            endpoint: endpoint,
            settings: settings,
            automatic: automatic,
            target: .cloudflare(endpoint: endpoint, accountID: nil)
        )
        next.revision = revision + 1; next.lastRequestID = requestID; next.tunOpenCount = tunOpenCount
        next.routingRevision = routingRevision
        return next
    }

    func selectingGLaDOS(_ node: AnyTLSNode, requestID: UUID, settings: UserSettings) -> Self {
        var next = Self(
            sessionID: sessionID,
            startedAt: startedAt,
            endpoint: endpoint,
            settings: settings,
            automatic: false,
            gladosNodeID: node.id,
            gladosNodeName: node.localizedDisplayName,
            gladosServer: node.server,
            gladosPort: node.port,
            target: .glados(nodeID: node.id, nodeName: node.localizedDisplayName, server: node.server, port: node.port)
        )
        next.revision = revision + 1
        next.lastRequestID = requestID
        next.tunOpenCount = tunOpenCount
        next.routingRevision = routingRevision
        return next
    }
}

struct ActiveTunnelStore {
    var root: URL?
    private func url() throws -> URL { try (root ?? WARPConfiguration.container()).appendingPathComponent("active-tunnel.json") }
    private func lockURL() throws -> URL { try (root ?? WARPConfiguration.container()).appendingPathComponent(".active-tunnel.lock") }
    func load() throws -> ActiveTunnelState? {
        let url = try url()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ActiveTunnelState.self, from: Data(contentsOf: url))
    }
    func save(_ value: ActiveTunnelState) throws {
        try CrossProcessFileLock.withLock(at: try lockURL()) {
            let data = try JSONEncoder().encode(value)
            try AtomicFileWriter.write(data, to: try url())
        }
    }
    func remove(sessionID: UUID) throws {
        try CrossProcessFileLock.withLock(at: try lockURL()) {
            guard try load()?.sessionID == sessionID else { return }
            try FileManager.default.removeItem(at: url())
        }
    }
}

/// Control plane commands transmitted over App Group file + dynamic Darwin notification.
enum TunnelControlCommand: Codable, Equatable, Sendable {
    case reloadOutbounds
    case switchAnyTLS(nodeID: String)
    case reloadRules
    case updateQUICPolicy(UserSettings.AnyTLSQUICPolicy)
}

struct TunnelControlEnvelope: Codable, Equatable, Sendable {
    let seq: UInt64
    let timestamp: Date
    let command: TunnelControlCommand
}

struct TunnelControlAck: Codable, Equatable, Sendable {
    let seq: UInt64
    let success: Bool
    let error: String?
    let completedAt: Date
}

/// Dynamic AppIdentity-based cross-process control channel between Main App and PacketTunnel.
final class TunnelControlChannel: @unchecked Sendable {
    static let shared = TunnelControlChannel()
    private let lock = NSLock()
    let rootOverride: URL?

    init(root: URL? = nil) {
        self.rootOverride = root
    }

    static var darwinNotificationName: String {
        AppIdentity.controlNotificationName
    }

    private func containerURL() throws -> URL {
        if let rootOverride { return rootOverride }
        return try WARPConfiguration.container()
    }

    private func controlURL() throws -> URL {
        try containerURL().appendingPathComponent("tunnel_control.json")
    }

    private func ackURL() throws -> URL {
        try containerURL().appendingPathComponent("tunnel_control_ack.json")
    }

    private func lockURL() throws -> URL {
        try containerURL().appendingPathComponent(".tunnel_control.lock")
    }

    private static func decodeEnvelopes(from data: Data) -> [TunnelControlEnvelope] {
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([TunnelControlEnvelope].self, from: data) {
            return list
        }
        if let single = try? decoder.decode(TunnelControlEnvelope.self, from: data) {
            return [single]
        }
        return []
    }

    @discardableResult
    func send(_ command: TunnelControlCommand, postDarwinNotification: Bool = true) throws -> TunnelControlEnvelope {
        lock.lock(); defer { lock.unlock() }
        let envelope: TunnelControlEnvelope = try CrossProcessFileLock.withLock(at: try lockURL()) {
            let cURL = try controlURL()
            var envelopes: [TunnelControlEnvelope] = (try? Data(contentsOf: cURL)).map(Self.decodeEnvelopes(from:)) ?? []
            let prevSeq = envelopes.map(\.seq).max() ?? 0
            let next = TunnelControlEnvelope(seq: prevSeq &+ 1, timestamp: Date(), command: command)
            envelopes.append(next)
            if envelopes.count > 16 {
                envelopes = Array(envelopes.suffix(16))
            }
            try AtomicFileWriter.write(try JSONEncoder().encode(envelopes), to: cURL)
            return next
        }
        if postDarwinNotification {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let name = CFNotificationName(Self.darwinNotificationName as CFString)
            CFNotificationCenterPostNotification(center, name, nil, nil, true)
        }
        return envelope
    }

    func loadLatestEnvelope() -> TunnelControlEnvelope? {
        lock.lock(); defer { lock.unlock() }
        guard let url = try? controlURL(),
              let data = try? Data(contentsOf: url) else { return nil }
        return Self.decodeEnvelopes(from: data).max(by: { $0.seq < $1.seq })
    }

    func loadPendingEnvelopes(after seq: UInt64) -> [TunnelControlEnvelope] {
        lock.lock(); defer { lock.unlock() }
        guard let url = try? controlURL(),
              let data = try? Data(contentsOf: url) else { return [] }
        return Self.decodeEnvelopes(from: data)
            .filter { $0.seq > seq }
            .sorted { $0.seq < $1.seq }
    }

    private static func decodeAcks(from data: Data) -> [TunnelControlAck] {
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([TunnelControlAck].self, from: data) {
            return list
        }
        if let single = try? decoder.decode(TunnelControlAck.self, from: data) {
            return [single]
        }
        return []
    }

    func writeAck(_ ack: TunnelControlAck) {
        lock.lock(); defer { lock.unlock() }
        guard let lURL = try? lockURL(), let aURL = try? ackURL() else { return }
        CrossProcessFileLock.withLock(at: lURL) {
            var acks: [TunnelControlAck] = (try? Data(contentsOf: aURL)).map(Self.decodeAcks(from:)) ?? []
            acks.removeAll { $0.seq == ack.seq }
            acks.append(ack)
            if acks.count > 16 {
                acks = Array(acks.suffix(16))
            }
            if let data = try? JSONEncoder().encode(acks) {
                try? AtomicFileWriter.write(data, to: aURL)
            }
        }
    }

    func loadAck(forSeq seq: UInt64) -> TunnelControlAck? {
        lock.lock(); defer { lock.unlock() }
        guard let url = try? ackURL(),
              let data = try? Data(contentsOf: url) else { return nil }
        return Self.decodeAcks(from: data).last { $0.seq == seq }
    }

    func waitForAck(seq: UInt64, timeout: TimeInterval = 1.5) async -> TunnelControlAck? {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(max(0, timeout)))
        while clock.now < deadline {
            if Task.isCancelled { return nil }
            if let ack = loadAck(forSeq: seq) { return ack }
            do {
                try await Task.sleep(for: .milliseconds(40))
            } catch {
                return nil
            }
        }
        return Task.isCancelled ? nil : loadAck(forSeq: seq)
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        let removeFiles = {
            if let u = try? self.controlURL() { try? FileManager.default.removeItem(at: u) }
            if let u = try? self.ackURL() { try? FileManager.default.removeItem(at: u) }
        }
        if let lURL = try? lockURL() {
            CrossProcessFileLock.withLock(at: lURL, removeFiles)
        } else {
            removeFiles()
        }
    }
}

struct TunnelSwitchRequest: Codable, Sendable {
    struct RoutingUpdate: Codable, Sendable {
        let preferences: RoutingPreferences
        let revision: String?
    }
    let id: UUID
    let sessionID: UUID
    let expectedRevision: Int
    let endpoint: WARPEndpoint
    let automatic: Bool
    var measurementCacheCreatedAt: Date? = nil
    var routing: RoutingUpdate? = nil
    var failedEndpointIDs: [String]? = nil

    func usesMeasurementCache(_ cache: NodeCache, runningCache: NodeCache?, account: WARPAccount, current: ActiveTunnelState) -> Bool {
        // A live measurement may recheck expired nodes from the cache used by this tunnel.
        measurementCacheCreatedAt == cache.createdAt && runningCache == cache
            && endpoint.kind == current.endpoint.kind
            && cache.canExport(for: account, family: current.settings.addressFamily)
    }
    func isConfirmed(by state: ActiveTunnelState) -> Bool {
        state.sessionID == sessionID && state.lastRequestID == id && state.revision > expectedRevision
            && state.endpoint == endpoint && state.automatic == automatic
            && endpoint.matches(state.settings)
            && (routing.map { $0.preferences == state.settings.routing && $0.revision == state.routingRevision } ?? true)
    }
    func validate(current: ActiveTunnelState) throws {
        guard sessionID == current.sessionID, endpoint.isValid, endpoint.family == current.settings.addressFamily,
              expectedRevision == current.revision || current.lastRequestID == id else {
            throw WARPError.message("隧道状态已变化，请重试切换。")
        }
        if current.lastRequestID == id, current.endpoint != endpoint || current.automatic != automatic {
            throw WARPError.message("切换请求与已完成的请求不一致。")
        }
        if let routing {
            guard endpoint == current.endpoint, automatic == current.automatic,
                  routing.revision.map(RoutingManifest.isDigest) ?? true,
                  routing.preferences.mode == .split || routing.revision == nil,
                  current.lastRequestID != id || isConfirmed(by: current) else {
                throw WARPError.message("无效的路由切换请求。")
            }
        }
    }
}

struct TunnelSwitchReply: Codable, Sendable {
    let requestID: UUID
    let success: Bool
    let state: ActiveTunnelState?
    let error: String?
}

/// App Group file-based hot-switch command channel.
/// Provides a reliable fallback when `NETunnelProviderSession.sendProviderMessage` returns nil under self-signing.
final class TunnelSwitchCommandStore: @unchecked Sendable {
    static let shared = TunnelSwitchCommandStore()
    private let lock = NSLock()
    private static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    func switchDirectoryURL() throws -> URL {
        let dir = try WARPConfiguration.container().appendingPathComponent("ipc-switch", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        return dir
    }

    private func requestURL() throws -> URL {
        try switchDirectoryURL().appendingPathComponent("switch-request.json")
    }

    private func replyURL() throws -> URL {
        try switchDirectoryURL().appendingPathComponent("switch-reply.json")
    }

    private func lockURL() throws -> URL {
        try switchDirectoryURL().appendingPathComponent(".switch-ipc.lock")
    }

    func writeRequest(_ request: TunnelSwitchRequest) throws {
        lock.lock(); defer { lock.unlock() }
        try CrossProcessFileLock.withLock(at: try lockURL()) {
            let data = try JSONEncoder().encode(request)
            try data.write(to: requestURL(), options: Self.writeOptions)
        }
    }

    func loadRequest() -> TunnelSwitchRequest? {
        lock.lock(); defer { lock.unlock() }
        guard let url = try? requestURL(),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TunnelSwitchRequest.self, from: data)
    }

    func removeRequest(id: UUID) {
        lock.lock(); defer { lock.unlock() }
        guard let lurl = try? lockURL() else { return }
        CrossProcessFileLock.withLock(at: lurl) {
            guard let url = try? requestURL(),
                  let data = try? Data(contentsOf: url),
                  let existing = try? JSONDecoder().decode(TunnelSwitchRequest.self, from: data),
                  existing.id == id else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func writeReply(_ reply: TunnelSwitchReply) {
        lock.lock(); defer { lock.unlock() }
        guard let lurl = try? lockURL() else { return }
        CrossProcessFileLock.withLock(at: lurl) {
            guard let url = try? replyURL(),
                  let data = try? JSONEncoder().encode(reply) else { return }
            try? data.write(to: url, options: Self.writeOptions)
        }
    }

    func loadReply(for requestID: UUID) -> TunnelSwitchReply? {
        lock.lock(); defer { lock.unlock() }
        guard let url = try? replyURL(),
              let data = try? Data(contentsOf: url),
              let reply = try? JSONDecoder().decode(TunnelSwitchReply.self, from: data),
              reply.requestID == requestID else { return nil }
        return reply
    }

    func clearAll() {
        lock.lock(); defer { lock.unlock() }
        let removeFiles = {
            if let u = try? self.requestURL() { try? FileManager.default.removeItem(at: u) }
            if let u = try? self.replyURL() { try? FileManager.default.removeItem(at: u) }
        }
        if let lurl = try? lockURL() {
            CrossProcessFileLock.withLock(at: lurl, removeFiles)
        } else {
            removeFiles()
        }
    }
}

struct TunnelReloadFailure: LocalizedError {
    let message: LocalizedText
    let mayHaveChangedCore: Bool
    var errorDescription: String? { message.localized() }
}
struct TunnelSwitchFailure: LocalizedError {
    let message: LocalizedText
    let restored: Bool
    var errorDescription: String? { message.localized() }
}

/// A failed pre-commit reload keeps the old core; partial commits and later errors require rollback.
/// Called on the provider's serial queue. It never creates or stops a system VPN session.
struct TunnelSwitchTransaction {
    var installUnionRoutes: () throws -> Void
    var closeConnections: () -> Void
    var reloadTarget: () throws -> Void
    var installTargetRoutes: () throws -> Void
    var saveTarget: () throws -> Void
    var reloadPrevious: () throws -> Void
    var installPreviousRoutes: () throws -> Void
    var savePrevious: () throws -> Void

    func perform() throws {
        var changedCore = false, attemptedSave = false
        do {
            try installUnionRoutes()
            closeConnections()
            do { try reloadTarget(); changedCore = true }
            catch { changedCore = (error as? TunnelReloadFailure)?.mayHaveChangedCore ?? true; throw error }
            closeConnections()
            try installTargetRoutes()
            attemptedSave = true
            try saveTarget()
        } catch {
            do {
                if changedCore { closeConnections() }
                try installPreviousRoutes()
                if changedCore { try reloadPrevious() }
                if attemptedSave { try savePrevious() }
            } catch {
                throw TunnelSwitchFailure(message: "热切换失败且无法恢复原隧道，VPN 已停止，请手动重新连接。", restored: false)
            }
            throw TunnelSwitchFailure(message: "热切换失败，已保留原节点：\(error.localizedDescription)", restored: true)
        }
    }

    func performAsync(
        installUnionRoutesAsync: @escaping (@escaping (Error?) -> Void) -> Void,
        installTargetRoutesAsync: @escaping (@escaping (Error?) -> Void) -> Void,
        installPreviousRoutesAsync: @escaping (@escaping (Error?) -> Void) -> Void,
        completion: @escaping (Error?) -> Void
    ) {
        struct TxState: Sendable {
            var changedCore = false
            var attemptedSave = false
        }
        let stateBox = OSAllocatedUnfairLock(initialState: TxState())

        func rollback(for cause: Error) {
            let snap = stateBox.withLock { $0 }
            if snap.changedCore {
                closeConnections()
            }
            installPreviousRoutesAsync { restoreErr in
                if restoreErr != nil {
                    completion(TunnelSwitchFailure(message: "热切换失败且无法恢复原隧道，VPN 已停止，请手动重新连接。", restored: false))
                    return
                }
                var reloadErr: Error?
                if snap.changedCore {
                    do {
                        try reloadPrevious()
                    } catch {
                        reloadErr = error
                    }
                }
                if snap.attemptedSave {
                    do {
                        try savePrevious()
                    } catch {
                        completion(TunnelSwitchFailure(message: "热切换失败且无法恢复原隧道，VPN 已停止，请手动重新连接。", restored: false))
                        return
                    }
                }
                if let reloadErr {
                    completion(TunnelSwitchFailure(message: "热切换失败且原核心未能重载：\(reloadErr.localizedDescription)", restored: false))
                } else {
                    completion(TunnelSwitchFailure(message: "热切换失败，已保留原节点：\(cause.localizedDescription)", restored: true))
                }
            }
        }

        installUnionRoutesAsync { unionErr in
            if let unionErr {
                rollback(for: unionErr)
                return
            }
            closeConnections()
            do {
                try reloadTarget()
                stateBox.withLock { $0.changedCore = true }
            } catch {
                let maybeChanged = (error as? TunnelReloadFailure)?.mayHaveChangedCore ?? true
                stateBox.withLock { $0.changedCore = maybeChanged }
                rollback(for: error)
                return
            }
            closeConnections()
            installTargetRoutesAsync { targetErr in
                if let targetErr {
                    rollback(for: targetErr)
                    return
                }
                stateBox.withLock { $0.attemptedSave = true }
                do {
                    try saveTarget()
                    completion(nil)
                } catch {
                    rollback(for: error)
                }
            }
        }
    }
}

/// Tracks endpoints/nodes that recently failed or blackholed with exponential backoff (60s -> 180s -> 600s).
struct WatchdogFailedEndpointTable: Sendable {
    static let defaultTTL: TimeInterval = 600
    static let backoffSchedule: [TimeInterval] = [60, 180, 600]
    let ttl: TimeInterval
    let useExponentialBackoff: Bool
    private(set) var entries: [String: TimeInterval] = [:]
    private(set) var failureCounts: [String: Int] = [:]
    private(set) var lastFailureAt: [String: TimeInterval] = [:]

    init(ttl: TimeInterval = Self.defaultTTL, useExponentialBackoff: Bool = false) {
        self.ttl = ttl
        self.useExponentialBackoff = useExponentialBackoff
    }

    func cooldown(for id: String) -> TimeInterval {
        guard useExponentialBackoff else { return ttl }
        let count = failureCounts[id] ?? 1
        let idx = min(max(0, count - 1), Self.backoffSchedule.count - 1)
        return min(ttl, Self.backoffSchedule[idx])
    }

    mutating func pruneExpired(now: TimeInterval) {
        entries = entries.filter { id, ts in
            now - ts < cooldown(for: id)
        }
        let decayWindow = max(ttl * 2, 1_200)
        lastFailureAt = lastFailureAt.filter { _, ts in
            now - ts < decayWindow
        }
        failureCounts = failureCounts.filter { id, _ in
            entries[id] != nil || lastFailureAt[id] != nil
        }
    }

    mutating func markFailed(_ endpointIDs: [String], now: TimeInterval, excluding excludedID: String? = nil) {
        pruneExpired(now: now)
        for id in endpointIDs where !id.isEmpty && id != excludedID {
            entries[id] = now
            lastFailureAt[id] = now
            failureCounts[id] = (failureCounts[id] ?? 0) + 1
        }
    }

    mutating func touchFailed(_ endpointID: String, now: TimeInterval) {
        guard !endpointID.isEmpty else { return }
        entries[endpointID] = now
        lastFailureAt[endpointID] = now
    }

    mutating func clear(_ endpointID: String) {
        entries.removeValue(forKey: endpointID)
        failureCounts.removeValue(forKey: endpointID)
        lastFailureAt.removeValue(forKey: endpointID)
    }

    mutating func reset() {
        entries.removeAll(keepingCapacity: false)
        failureCounts.removeAll(keepingCapacity: false)
        lastFailureAt.removeAll(keepingCapacity: false)
    }

    func activeIDs(now: TimeInterval, excluding excludedID: String? = nil) -> [String] {
        entries.compactMap { id, ts in
            guard now - ts < cooldown(for: id), id != excludedID else { return nil }
            return id
        }
    }

    mutating func selectFailoverCandidate(
        in endpoints: [WARPEndpoint],
        current: WARPEndpoint,
        preferences: UserSettings,
        now: TimeInterval
    ) -> WARPEndpoint? {
        let currentID = current.id
        pruneExpired(now: now)
        entries[currentID] = now
        lastFailureAt[currentID] = now
        failureCounts[currentID] = (failureCounts[currentID] ?? 0) + 1
        var candidates = endpoints.filter {
            $0.id != currentID && $0.matches(preferences) && entries[$0.id] == nil
        }
        if candidates.isEmpty {
            entries = [currentID: now]
            failureCounts = failureCounts[currentID].map { [currentID: $0] } ?? [:]
            lastFailureAt = [currentID: now]
            candidates = endpoints.filter { $0.id != currentID && $0.matches(preferences) }
        }
        // Prefer an endpoint on a different UDP port to bypass single-port QoS/UDP blackholing.
        return candidates.first(where: { $0.port != current.port }) ?? candidates.first
    }

    mutating func selectFailoverAnyTLSNode(
        in nodes: [AnyTLSNode],
        currentID: String,
        latencies: [String: Int],
        now: TimeInterval
    ) -> AnyTLSNode? {
        pruneExpired(now: now)
        entries[currentID] = now
        lastFailureAt[currentID] = now
        failureCounts[currentID] = (failureCounts[currentID] ?? 0) + 1
        var candidates = nodes.filter { $0.id != currentID && entries[$0.id] == nil }
        if candidates.isEmpty {
            entries = [currentID: now]
            failureCounts = failureCounts[currentID].map { [currentID: $0] } ?? [:]
            lastFailureAt = [currentID: now]
            candidates = nodes.filter { $0.id != currentID }
        }
        return candidates.min { lhs, rhs in
            let lLat = latencies[lhs.id].flatMap { $0 > 0 ? $0 : nil } ?? Int.max
            let rLat = latencies[rhs.id].flatMap { $0 > 0 ? $0 : nil } ?? Int.max
            if lLat != rLat { return lLat < rLat }
            return lhs.id < rhs.id
        }
    }
}


// MARK: - M4 Runtime Telemetry (Per-Outbound AnyTLS Metrics + 3-Tier RSS Watermark)

struct AnyTLSOutboundMetrics: Codable, Equatable, Identifiable, Sendable {
    let outboundID: UInt16
    let label: String
    let activeTLSSessions: Int
    let activeMuxStreams: Int
    let activeUoTNAT: UInt64
    let icmp443Rejects: UInt64
    let uotTxPackets: UInt64
    let uotRxPackets: UInt64
    let breakerState: String
    let uotDowngradeState: String
    let lastHandshakeMs: UInt64?
    let handshakesTotal: UInt64?
    let handshakeFailures: UInt64?

    var id: UInt16 { outboundID }

    enum CodingKeys: String, CodingKey {
        case outboundID = "outbound_id"
        case label
        case activeTLSSessions = "active_tls_sessions"
        case activeMuxStreams = "active_mux_streams"
        case activeUoTNAT = "active_uot_nat"
        case icmp443Rejects = "icmp443_rejects"
        case uotTxPackets = "uot_tx_packets"
        case uotRxPackets = "uot_rx_packets"
        case breakerState = "breaker_state"
        case uotDowngradeState = "uot_downgrade_state"
        case lastHandshakeMs = "last_handshake_ms"
        case handshakesTotal = "handshakes_total"
        case handshakeFailures = "handshake_failures"
    }
}

struct TunnelRuntimeTelemetry: Codable, Equatable, Sendable {
    enum MemoryTier: String, Sendable {
        case normal   // < 26 MiB
        case elevated // 26..<32 MiB
        case critical // >= 32 MiB
    }

    let updatedAt: Date
    let rssMiB: Double
    let endpointLabel: String
    let anytlsOutbounds: [AnyTLSOutboundMetrics]
    let sessionID: UUID?
    let proxyRxPackets: UInt64?
    let lastRxAgeMs: UInt64?
    let txStalled: Bool?
    let isNetworkSuspended: Bool?
    let isEngineSleeping: Bool?

    init(
        updatedAt: Date,
        rssMiB: Double,
        endpointLabel: String,
        anytlsOutbounds: [AnyTLSOutboundMetrics],
        sessionID: UUID? = nil,
        proxyRxPackets: UInt64? = nil,
        lastRxAgeMs: UInt64? = nil,
        txStalled: Bool? = nil,
        isNetworkSuspended: Bool? = nil,
        isEngineSleeping: Bool? = nil
    ) {
        self.updatedAt = updatedAt
        self.rssMiB = rssMiB
        self.endpointLabel = endpointLabel
        self.anytlsOutbounds = anytlsOutbounds
        self.sessionID = sessionID
        self.proxyRxPackets = proxyRxPackets
        self.lastRxAgeMs = lastRxAgeMs
        self.txStalled = txStalled
        self.isNetworkSuspended = isNetworkSuspended
        self.isEngineSleeping = isEngineSleeping
    }

    /// Converts a fresh App Group telemetry snapshot into `RestoredTunnelHealth` for cold-start fast-path
    /// when `NETunnelProviderSession.sendProviderMessage` returns nil (e.g. p12 self-signed builds).
    func restoredHealth(for expectedSessionID: UUID?, now: Date = Date()) -> RestoredTunnelHealth? {
        guard let sid = sessionID else { return nil }
        if let expectedSessionID, sid != expectedSessionID { return nil }
        guard let proxyRxPackets,
              let lastRxAgeMs,
              let txStalled,
              let isNetworkSuspended,
              let isEngineSleeping else {
            return nil
        }
        let elapsed = now.timeIntervalSince(updatedAt)
        guard elapsed.isFinite, elapsed >= -5.0, elapsed <= 60.0 else { return nil }
        let elapsedMs = UInt64(max(0.0, elapsed) * 1000.0)
        let (sum, overflow) = lastRxAgeMs.addingReportingOverflow(elapsedMs)
        let effectiveRxAgeMs = overflow ? UInt64.max : sum
        return RestoredTunnelHealth(
            proxyRxPackets: proxyRxPackets,
            lastRxAgeMs: effectiveRxAgeMs,
            txStalled: txStalled,
            isNetworkSuspended: isNetworkSuspended,
            isEngineSleeping: isEngineSleeping
        )
    }

    var memoryTier: MemoryTier {
        if rssMiB >= 32.0 { return .critical }
        if rssMiB >= 26.0 { return .elevated }
        return .normal
    }

    var rssFillFraction: Double {
        max(0.0, min(1.0, rssMiB / 50.0))
    }

    var isFresh: Bool {
        abs(Date().timeIntervalSince(updatedAt)) <= 90.0
    }
}

struct TunnelTelemetryStore: Sendable {
    static let shared = TunnelTelemetryStore()
    private let filename = "tunnel-telemetry.json"

    private func fileURL(root: URL?) throws -> URL {
        let dir = try root ?? WARPConfiguration.container()
        return dir.appendingPathComponent(filename)
    }

    func save(_ telemetry: TunnelRuntimeTelemetry, root: URL? = nil) {
        guard let url = try? fileURL(root: root),
              let data = try? JSONEncoder().encode(telemetry) else { return }
        try? AtomicFileWriter.write(data, to: url)
    }

    func load(root: URL? = nil) -> TunnelRuntimeTelemetry? {
        guard let url = try? fileURL(root: root),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TunnelRuntimeTelemetry.self, from: data)
    }
}

enum WakeRebindDecision: Equatable, Sendable {
    case rebind(staleRxSeconds: Int?)
    case skipShortSleep
}

enum WakeRebindPolicy {
    static let shortSleepThresholdSeconds: TimeInterval = 45.0
    static let staleRxThresholdSeconds: TimeInterval = 75.0
    static let wakeRebindCooldownSeconds: TimeInterval = 30.0

    /// Decides whether a same-interface wake can safely skip UDP/transport rebind.
    /// Even when each individual sleep is short (< 45s), repeated short wakes can accumulate
    /// beyond router/carrier UDP NAT timeouts (> 75s without RX); in that case we proactively
    /// rebind unless another wake/watchdog rebind already occurred within the 30s cooldown.
    static func decide(
        reason: String,
        forceRebind: Bool,
        prevIfIndex: UInt32,
        currentIfIndex: UInt32,
        sleepSeconds: TimeInterval,
        nowBootSeconds: TimeInterval,
        lastObservedRxBootSeconds: TimeInterval?,
        lastWakeRebindBootSeconds: TimeInterval
    ) -> WakeRebindDecision {
        let isShortSameIfWake = reason == "wake"
            && !forceRebind
            && prevIfIndex == currentIfIndex
            && currentIfIndex != 0
            && sleepSeconds >= 0
            && sleepSeconds < shortSleepThresholdSeconds
        guard isShortSameIfWake else {
            return .rebind(staleRxSeconds: nil)
        }
        let withinRebindCooldown = lastWakeRebindBootSeconds > 0
            && nowBootSeconds >= lastWakeRebindBootSeconds
            && (nowBootSeconds - lastWakeRebindBootSeconds) < wakeRebindCooldownSeconds
        if withinRebindCooldown {
            return .skipShortSleep
        }
        if let lastRxBoot = lastObservedRxBootSeconds, lastRxBoot > 0, nowBootSeconds >= lastRxBoot {
            let rxIdleSeconds = nowBootSeconds - lastRxBoot
            if rxIdleSeconds >= staleRxThresholdSeconds {
                let staleSec: Int
                if !rxIdleSeconds.isFinite || rxIdleSeconds >= Double(Int.max) {
                    staleSec = Int.max
                } else {
                    staleSec = max(0, Int(rxIdleSeconds.rounded(.down)))
                }
                return .rebind(staleRxSeconds: staleSec)
            }
        }
        return .skipShortSleep
    }
}

enum StallIdleGapPolicy {
    static let maxIdleGapSeconds: TimeInterval = 30.0
    static let maxIdleGapMs: UInt64 = 30_000

    static func shouldResetStaleAnchor(
        nowMs: UInt64,
        lastTxActivityMs: UInt64,
        thresholdMs: UInt64 = maxIdleGapMs
    ) -> Bool {
        guard lastTxActivityMs > 0, nowMs >= lastTxActivityMs else { return false }
        return (nowMs - lastTxActivityMs) > thresholdMs
    }

    static func shouldResetStaleAnchor(
        nowSeconds: TimeInterval,
        lastTxActivitySeconds: TimeInterval,
        thresholdSeconds: TimeInterval = maxIdleGapSeconds
    ) -> Bool {
        guard lastTxActivitySeconds > 0, nowSeconds >= lastTxActivitySeconds else { return false }
        return (nowSeconds - lastTxActivitySeconds) > thresholdSeconds
    }
}

struct RestoredTunnelHealth: Equatable, Sendable {
    let proxyRxPackets: UInt64
    let lastRxAgeMs: UInt64
    let txStalled: Bool
    let isNetworkSuspended: Bool
    let isEngineSleeping: Bool
}

enum RestoredTunnelFastPathPolicy {
    static let maxFreshRxAgeMs: UInt64 = 45_000

    /// Determines whether a cold-started app can optimistically display "Connected"
    /// while performing silent end-to-end verification in the background.
    /// Requires recent real upstream proxy RX (never masked by local direct/FakeIP traffic),
    /// no active stall/sleep/suspend, and zero prior restored-verification failures.
    static func canOptimisticallyTrust(
        health: RestoredTunnelHealth,
        restoredVerifyFailCount: Int
    ) -> Bool {
        guard restoredVerifyFailCount == 0 else { return false }
        guard !health.isNetworkSuspended, !health.isEngineSleeping else { return false }
        guard !health.txStalled else { return false }
        guard health.proxyRxPackets > 0 else { return false }
        return health.lastRxAgeMs < maxFreshRxAgeMs
    }
}
