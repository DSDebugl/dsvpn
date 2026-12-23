import Foundation

struct NodeMeasurement: Codable, Equatable, Sendable {
    var latencyMS: Int?
    var exitCountry: String? = nil
    var exitColo: String? = nil
    var exitIP: String? = nil
}

struct NodeMeasurementStore {
    var root: URL?
    private struct Snapshot: Codable {
        let accountFingerprint: String
        let cacheCreatedAt: Date
        let values: [String: NodeMeasurement]
    }
    private func url(_ cache: NodeCache) throws -> URL {
        let root = try root ?? WARPConfiguration.container()
        return root.appendingPathComponent("measurements-\(cache.kind.storageKey())-\(cache.addressFamily.rawValue).json")
    }
    func load(for cache: NodeCache) -> [String: NodeMeasurement] {
        guard let target = try? url(cache) else { return [:] }
        return CrossProcessFileLock.withLock(at: target.appendingPathExtension("lock")) {
            guard let data = try? Data(contentsOf: target),
                  let stored = try? JSONDecoder().decode(Snapshot.self, from: data),
                  stored.accountFingerprint == cache.accountFingerprint, stored.cacheCreatedAt == cache.createdAt else { return [:] }
            let ids = Set(cache.results.map { $0.endpoint.id })
            return stored.values.filter { ids.contains($0.key) }
        }
    }
    func save(_ values: [String: NodeMeasurement], for cache: NodeCache) throws {
        let target = try url(cache)
        let data = try JSONEncoder().encode(Snapshot(accountFingerprint: cache.accountFingerprint, cacheCreatedAt: cache.createdAt, values: values))
        try CrossProcessFileLock.withLock(at: target.appendingPathExtension("lock")) {
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}

/// 24-hour TTL sidecar persisting per-PoP latency baselines from lightweight `discoverPoPs` refreshes,
/// scoped by `(protocol, addressFamily, accountFingerprint)` so `PoPPickerSheet` opens warm without touching `NodeCache`.
struct PoPBaselineStore {
    static let ttl: TimeInterval = 24 * 60 * 60
    var root: URL?

    private struct Snapshot: Codable {
        let accountFingerprint: String
        let updatedAt: Date
        let summaries: [String: UserSettings.PoPLatencySummary]
    }

    private func url(kind: WARPProtocol, family: IPAddressFamily) throws -> URL {
        let dir = try root ?? WARPConfiguration.container()
        return dir.appendingPathComponent("pop-baselines-\(kind.storageKey())-\(family.rawValue).json")
    }

    func load(kind: WARPProtocol, family: IPAddressFamily, accountFingerprint: String, now: Date = Date()) -> [String: UserSettings.PoPLatencySummary] {
        guard !accountFingerprint.isEmpty, let target = try? url(kind: kind, family: family) else { return [:] }
        return CrossProcessFileLock.withLock(at: target.appendingPathExtension("lock")) {
            guard let data = try? Data(contentsOf: target),
                  let stored = try? JSONDecoder().decode(Snapshot.self, from: data),
                  stored.accountFingerprint == accountFingerprint else { return [:] }
            let age = now.timeIntervalSince(stored.updatedAt)
            guard age >= -60, age <= Self.ttl else { return [:] }
            return stored.summaries
        }
    }

    func save(_ summaries: [String: UserSettings.PoPLatencySummary], kind: WARPProtocol, family: IPAddressFamily, accountFingerprint: String, now: Date = Date()) throws {
        guard !accountFingerprint.isEmpty else { return }
        let target = try url(kind: kind, family: family)
        let data = try JSONEncoder().encode(Snapshot(accountFingerprint: accountFingerprint, updatedAt: now, summaries: summaries))
        try CrossProcessFileLock.withLock(at: target.appendingPathExtension("lock")) {
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func deleteAll() {
        for kind in [WARPProtocol.wg, WARPProtocol.awg] {
            for family in IPAddressFamily.allCases {
                guard let target = try? url(kind: kind, family: family) else { continue }
                CrossProcessFileLock.withLock(at: target.appendingPathExtension("lock")) {
                    try? FileManager.default.removeItem(at: target)
                }
            }
        }
    }
}
