import Foundation
import XCTest
@testable import DSVPN

final class NodeQualityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private func result(samples: [Int32] = [100, 110, 100, 110, 105], speeds: [Double] = [12, 11], google: Int = 2, node: Int = 0) -> ProbeResult {
        ProbeResult(endpoint: WARPEndpoint.fixtures(for: .wg)[node], samples: samples, testedAt: now,
            downloadMbps: speeds, googleSuccesses: google, qualityVersion: 2)
    }
    private func account() -> WARPAccount {
        var value = WARPAccount.make(kind: .wg)
        value.id = "quality-test"; value.token = "test"; value.peerPublicKey = WARPConfiguration.peerKey
        value.ipv4 = "172.16.0.2"; value.state = .registered
        return value
    }
    func testFastButMostlyFailingNodeCannotEnterCache() throws {
        let fast = result(samples: [10, -1, -1, -1, -1], google: 0)
        let stable = ProbeResult(endpoint: WARPEndpoint.fixtures[1], samples: [180, 175], testedAt: now, qualityVersion: 4)
        var settings = UserSettings(); settings.strength = .low
        let cache = try NodeCache(account: account(), results: [fast, stable], now: now, settings: settings)
        XCTAssertEqual(cache.results.map(\.endpoint), [stable.endpoint])
        XCTAssertEqual(ProbeResult.fastest(cache.results), stable.endpoint)
    }
    func testSpeedFloorAndSlowestRoundAreEnforced() {
        XCTAssertFalse(result(speeds: [20, 1]).qualifies(.low))
        XCTAssertFalse(result(speeds: [3.1, 30]).qualifies(.low))
        XCTAssertTrue(result(speeds: [12, 11]).qualifies(.low))
        XCTAssertEqual(result(speeds: [12, 11]).speedMbps, 11)
        XCTAssertFalse(result(speeds: [.infinity, 20]).qualifies(.low))
    }
    func testYouTubeAndStabilityCannotBeReplacedByFastDownload() {
        XCTAssertFalse(result(google: 0).qualifies(.low))
        XCTAssertFalse(result(samples: [100, 110, 900, 115, 110]).qualifies(.low))
        XCTAssertTrue(result(samples: [100, 300, 110, 310, 105]).qualifies(.low))
    }
    func testEveryStrengthRequiresCompleteLatencyAndDownloadMeasurements() {
        for strength in UserSettings.Strength.allCases {
            let value = ProbeResult(endpoint: WARPEndpoint.fixtures[0], samples: Array(repeating: 100, count: strength.rounds), testedAt: now,
                downloadMbps: Array(repeating: 10, count: strength.downloadRounds), googleSuccesses: strength.rounds / 2, qualityVersion: 2)
            XCTAssertTrue(value.qualifies(strength))
            var missing = value; missing.downloadMbps = []
            XCTAssertFalse(missing.qualifies(strength))
        }
    }
    func testOldDelayOnlyCacheIsInvalidForNewPreparation() throws {
        let identity = account()
        let old = try NodeCache(account: identity, results: [ProbeResult(endpoint: WARPEndpoint.fixtures[0], samples: [10, 10, 10], testedAt: now)], now: now)
        XCTAssertFalse(old.isValid(for: identity, now: now, settings: UserSettings()))
    }

    func testSelectDiverseTopSpreadsSubnetsAndBackfillsGracefully() {
        func makeRes(_ ip: String, _ port: Int, _ ms: Int32) -> ProbeResult {
            ProbeResult(endpoint: WARPEndpoint(host: ip, port: port, kind: .wg),
                samples: [ms, ms, ms], testedAt: now, downloadMbps: [20], googleSuccesses: 2, qualityVersion: 2)
        }
        // 4 nodes clustered in 188.114.97.0/24 plus 3 nodes from distinct /24 subnets.
        let input = [
            makeRes("188.114.97.10", 2408, 60),
            makeRes("188.114.97.10", 854, 62),
            makeRes("188.114.97.20", 2408, 65),
            makeRes("188.114.97.30", 880, 68),
            makeRes("8.39.125.29", 854, 75),
            makeRes("162.159.195.10", 2408, 82),
            makeRes("8.35.211.193", 2408, 88),
        ]
        let top4 = ProbeResult.selectDiverseTop(input, limit: 4)
        XCTAssertEqual(top4.count, 4)
        XCTAssertEqual(Set(top4.map(\.endpoint.subnetDiversityKey)).count, 4)
        XCTAssertEqual(top4.first?.endpoint.host, "188.114.97.10")

        // Backfill to 6: Pass 2 picks distinct hosts (.20 and .30) before reusing .10 on another port.
        let top6 = ProbeResult.selectDiverseTop(input, limit: 6)
        XCTAssertEqual(top6.count, 6)
        XCTAssertEqual(Set(top6.map(\.endpoint.host)).count, 6)

        // Prioritized screening order puts distinct /24 subnets ahead of duplicate-subnet entries.
        let ordered = WARPEndpoint.prioritizeSubnetDiversity(input.map(\.endpoint))
        XCTAssertEqual(ordered.count, 7)
        XCTAssertEqual(Set(ordered.prefix(4).map(\.subnetDiversityKey)).count, 4)

        // Canonical IPv6 /48 normalization across leading zeros and `::` compressions.
        XCTAssertEqual(
            WARPEndpoint(host: "2606:4700:d0::1", port: 2408, kind: .wg).subnetDiversityKey,
            WARPEndpoint(host: "2606:4700:00d0::2", port: 2408, kind: .wg).subnetDiversityKey
        )
        XCTAssertEqual(
            WARPEndpoint(host: "2606:4700::1", port: 2408, kind: .wg).subnetDiversityKey,
            WARPEndpoint(host: "2606:4700:0::2", port: 2408, kind: .wg).subnetDiversityKey
        )
        XCTAssertEqual(
            WARPEndpoint(host: "2606::1", port: 2408, kind: .wg).subnetDiversityKey,
            WARPEndpoint(host: "2606::2", port: 2408, kind: .wg).subnetDiversityKey
        )
    }

    func testPoPPreferenceSoftExclusionAndFallback() {
        func makePoP(_ ip: String, _ ms: Int32, _ colo: String) -> ProbeResult {
            var r = ProbeResult(endpoint: WARPEndpoint(host: ip, port: 2408, kind: .wg),
                samples: [ms, ms, ms], testedAt: now, downloadMbps: [20], googleSuccesses: 2, qualityVersion: 2)
            r.exitColo = colo
            return r
        }
        let fra = makePoP("162.159.192.1", 60, "FRA")
        let sin = makePoP("8.39.125.29", 80, "SIN")
        let lax = makePoP("8.35.211.10", 90, "LAX")

        let euTop = ProbeResult.selectDiverseTop([fra, sin, lax], limit: 3, preference: .europe, excludedPoPs: [])
        XCTAssertEqual(euTop.first?.normalizedColo, "FRA")
        let asiaTop = ProbeResult.selectDiverseTop([fra, sin, lax], limit: 3, preference: .asia, excludedPoPs: [])
        XCTAssertEqual(asiaTop.first?.normalizedColo, "SIN")

        let exclSin = ProbeResult.selectDiverseTop([fra, sin, lax], limit: 3, preference: .asia, excludedPoPs: ["SIN"])
        XCTAssertNotEqual(exclSin.first?.normalizedColo, "SIN")
        XCTAssertEqual(exclSin.last?.normalizedColo, "SIN")

        let allExcl = ProbeResult.selectDiverseTop([fra, sin], limit: 2, preference: .asia, excludedPoPs: ["FRA", "SIN"])
        XCTAssertEqual(allExcl.count, 2)
    }

    func testAWGI1PresetsProduceValidPacketsAndBackwardCompatibleDecode() throws {
        let dns = UserSettings.AWGI1Preset.dns.makeI1Packet()
        XCTAssertEqual(dns.count, 44)
        XCTAssertEqual(dns[2], 0x85)
        let quic = UserSettings.AWGI1Preset.quic.makeI1Packet()
        XCTAssertTrue((48...64).contains(quic.count))
        XCTAssertEqual(quic[0], 0xc3)
        let stun = UserSettings.AWGI1Preset.stun.makeI1Packet()
        XCTAssertEqual(stun.count, 20)
        XCTAssertEqual(Array(stun[4..<8]), [0x21, 0x12, 0xa4, 0x42])
        let rand = UserSettings.AWGI1Preset.random.makeI1Packet()
        XCTAssertTrue((36...64).contains(rand.count))

        let decoded = try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded.awgI1Preset, .dns)
        XCTAssertEqual(decoded.popPreference, .asia)
        XCTAssertEqual(decoded.excludedPoPCodes, [])
    }

    func testNodeCacheDropsExcludedPoPsWhenNonExcludedExistAndFallsBackWhenAllExcluded() throws {
        let identity = account()
        func makePoP(_ ip: String, _ ms: Int32, _ colo: String) -> ProbeResult {
            var r = ProbeResult(endpoint: WARPEndpoint(host: ip, port: 2408, kind: .wg),
                samples: [ms, ms], testedAt: now, qualityVersion: 4)
            r.exitColo = colo
            return r
        }
        var settings = UserSettings()
        settings.tunnelProtocol = .wg
        settings.strength = .medium
        settings.excludedPoPCodes = ["AMS", "FRA"]

        let sin = makePoP("8.35.211.29", 88, "SIN")
        let sjc = makePoP("8.6.112.107", 180, "SJC")
        let ams = makePoP("188.114.97.252", 95, "AMS")
        let fra = makePoP("188.114.98.106", 105, "FRA")

        let cache = try NodeCache(account: identity, results: [sin, sjc, ams, fra], now: now, settings: settings)
        XCTAssertEqual(cache.results.count, 2)
        XCTAssertFalse(cache.results.contains { $0.normalizedColo == "AMS" || $0.normalizedColo == "FRA" })

        let fallbackCache = try NodeCache(account: identity, results: [ams, fra], now: now, settings: settings)
        XCTAssertEqual(fallbackCache.results.count, 2)
    }

    func testPoPQuickSelectCountsLinkToStrengthWithZeroOverlap() {
        for strength in UserSettings.Strength.allCases {
            let zero = UserSettings.PoPCatalog.quickSelectCounts(measuredCount: 0, strength: strength)
            XCTAssertEqual(zero.preferTop, 0)
            XCTAssertEqual(zero.excludeBottom, 0)
            let one = UserSettings.PoPCatalog.quickSelectCounts(measuredCount: 1, strength: strength)
            XCTAssertEqual(one.preferTop, 1)
            XCTAssertEqual(one.excludeBottom, 0)
            for n in 2...10 {
                let q = UserSettings.PoPCatalog.quickSelectCounts(measuredCount: n, strength: strength)
                XCTAssertGreaterThanOrEqual(q.preferTop, 1)
                XCTAssertLessThanOrEqual(q.preferTop + q.excludeBottom, n)
            }
        }
        let med4 = UserSettings.PoPCatalog.quickSelectCounts(measuredCount: 4, strength: .medium)
        XCTAssertEqual(med4.preferTop, 2)
        XCTAssertEqual(med4.excludeBottom, 2)
        let high6 = UserSettings.PoPCatalog.quickSelectCounts(measuredCount: 6, strength: .high)
        XCTAssertEqual(high6.preferTop, 3)
        XCTAssertEqual(high6.excludeBottom, 3)
    }

    func testExplicitPreferredPoPCodesOverrideDefaultRegionOrder() throws {
        func makePoP(_ ip: String, _ ms: Int32, _ colo: String) -> ProbeResult {
            var r = ProbeResult(endpoint: WARPEndpoint(host: ip, port: 2408, kind: .wg),
                samples: [ms, ms], testedAt: now, qualityVersion: 4)
            r.exitColo = colo
            return r
        }
        let sin = makePoP("8.35.211.29", 80, "SIN")
        let sjc = makePoP("8.6.112.107", 170, "SJC")
        let lax = makePoP("8.39.214.102", 190, "LAX")

        let top = ProbeResult.selectDiverseTop([sin, sjc, lax], limit: 3, preference: .asia, preferredPoPs: ["SJC"], excludedPoPs: [])
        XCTAssertEqual(top.first?.normalizedColo, "SJC")
    }

    func testSelectDiverseTopSpreadsExitPoPAndExitIPWhileKeepingFastestFirst() {
        func makeNode(_ entry: String, _ ms: Int32, _ colo: String, _ exitIP: String) -> ProbeResult {
            var r = ProbeResult(endpoint: WARPEndpoint(host: entry, port: 2408, kind: .wg),
                samples: [ms, ms], testedAt: now, qualityVersion: 4)
            r.exitColo = colo
            r.exitIP = exitIP
            return r
        }
        let candidates = [
            makeNode("8.35.211.10", 80, "SIN", "104.28.199.204"),
            makeNode("8.39.214.10", 90, "SIN", "104.28.199.204"), // duplicate exitIP
            makeNode("8.39.125.10", 95, "SIN", "104.28.199.205"), // distinct exitIP, 2nd SIN
            makeNode("8.6.112.10", 100, "SIN", "104.28.199.206"), // 3rd SIN -> capped at 2 in Pass 1
            makeNode("162.159.192.10", 110, "NRT", "104.28.200.10"),
            makeNode("162.159.193.10", 120, "HKG", "104.28.201.10"),
            makeNode("188.114.96.10", 150, "SJC", "104.28.231.10"),
            makeNode("188.114.97.10", 160, "LAX", "104.28.231.11"),
        ]
        let top6 = ProbeResult.selectDiverseTop(candidates, limit: 6, preference: .asia)
        XCTAssertEqual(top6.count, 6)
        // WG01 is always the globally fastest node.
        XCTAssertEqual(top6.first?.endpoint.host, "8.35.211.10")
        // Distinct exit IPs and per-PoP cap (<= 2 for medium/limit=6).
        XCTAssertEqual(Set(top6.compactMap(\.normalizedExitIP)).count, 6)
        let sinCount = top6.filter { $0.normalizedColo == "SIN" }.count
        XCTAssertEqual(sinCount, 2)
        // The duplicate-exitIP SIN node (8.39.214.10) is skipped in favor of distinct exitIP SIN (8.39.125.10).
        XCTAssertTrue(top6.contains { $0.endpoint.host == "8.39.125.10" })
        XCTAssertFalse(top6.contains { $0.endpoint.host == "8.39.214.10" })
    }

    func testSelectDiverseTopRespectsSinglePreferredPoPWithoutDilution() {
        func makeNode(_ entry: String, _ ms: Int32, _ colo: String, _ exitIP: String) -> ProbeResult {
            var r = ProbeResult(endpoint: WARPEndpoint(host: entry, port: 2408, kind: .wg),
                samples: [ms, ms], testedAt: now, qualityVersion: 4)
            r.exitColo = colo
            r.exitIP = exitIP
            return r
        }
        let candidates = [
            makeNode("8.35.211.10", 85, "SIN", "104.28.199.201"),
            makeNode("8.39.214.10", 95, "SIN", "104.28.199.202"),
            makeNode("8.39.125.10", 105, "SIN", "104.28.199.203"),
            makeNode("162.159.192.10", 115, "NRT", "104.28.200.10"),
            makeNode("162.159.193.10", 125, "LAX", "104.28.231.10"),
        ]
        let top4 = ProbeResult.selectDiverseTop(candidates, limit: 4, preference: .asia, preferredPoPs: ["SIN"])
        XCTAssertEqual(top4.count, 4)
        // All 3 SIN nodes must be retained ahead of non-preferred PoPs when user explicitly picked only SIN.
        XCTAssertEqual(top4.filter { $0.normalizedColo == "SIN" }.count, 3)
        XCTAssertEqual(top4.first?.normalizedColo, "SIN")
    }

    func testSelectDiverseTopBackfillsGracefullyWhenExitIPRepeatsAndStrengthPoolScales() {
        XCTAssertEqual(UserSettings.Strength.allCases.map(\.verificationPoolSize), [5, 9, 14])
        func makeNode(_ entry: String, _ ms: Int32, _ colo: String?, _ exitIP: String?) -> ProbeResult {
            var r = ProbeResult(endpoint: WARPEndpoint(host: entry, port: 2408, kind: .wg),
                samples: [ms, ms], testedAt: now, qualityVersion: 4)
            r.exitColo = colo
            r.exitIP = exitIP
            return r
        }
        // All 4 nodes share the exact same exitIP and colo, plus 2 nodes with nil exit metadata.
        let candidates = [
            makeNode("8.35.211.10", 80, "SIN", "104.28.199.204"),
            makeNode("8.39.214.10", 90, "SIN", "104.28.199.204"),
            makeNode("8.39.125.10", 100, "SIN", "104.28.199.204"),
            makeNode("8.6.112.10", 110, "SIN", "104.28.199.204"),
            makeNode("162.159.192.10", 120, nil, nil),
            makeNode("162.159.193.10", 130, nil, nil),
        ]
        let top6 = ProbeResult.selectDiverseTop(candidates, limit: 6, preference: .asia)
        XCTAssertEqual(top6.count, 6)
        XCTAssertEqual(Set(top6.map(\.endpoint.subnetDiversityKey)).count, 6)
    }

    func testPoPDiscoveryCandidatesCoverAllSubnetsWithoutDuplicates() {
        let ipv4 = EndpointCatalog.poPDiscoveryCandidates(kind: .awg, family: .ipv4)
        XCTAssertEqual(ipv4.count, EndpointCatalog.wireguardNetworks.count * 2)
        XCTAssertEqual(Set(ipv4.map(\.id)).count, ipv4.count)
        XCTAssertEqual(Set(ipv4.map(\.subnetDiversityKey)).count, EndpointCatalog.wireguardNetworks.count)
        XCTAssertTrue(ipv4.allSatisfy { EndpointCatalog.allowed($0, kind: .awg, family: .ipv4) })

        let ipv6 = EndpointCatalog.poPDiscoveryCandidates(kind: .wg, family: .ipv6)
        XCTAssertEqual(ipv6.count, 18)
        XCTAssertEqual(Set(ipv6.map(\.id)).count, 18)
        XCTAssertTrue(ipv6.allSatisfy { EndpointCatalog.allowed($0, kind: .wg, family: .ipv6) })
    }

    func testPoPCatalogCityNameMapsKnownAndFallsBackForUnknown() {
        XCTAssertEqual(UserSettings.PoPCatalog.cityName(for: "AMS"), "阿姆斯特丹")
        XCTAssertEqual(UserSettings.PoPCatalog.cityName(for: "LAX"), "洛杉矶")
        XCTAssertEqual(UserSettings.PoPCatalog.cityName(for: "sin"), "新加坡")
        XCTAssertEqual(UserSettings.PoPCatalog.cityName(for: "ZZZ"), "ZZZ")
    }

    func testPoPLatencySummaryTracksMinAndMaxLatency() {
        let s = UserSettings.PoPLatencySummary(code: "SIN", minLatencyMS: 77, maxLatencyMS: 237, nodeCount: 6)
        XCTAssertEqual(s.minLatencyMS, 77)
        XCTAssertEqual(s.maxLatencyMS, 237)
        let single = UserSettings.PoPLatencySummary(code: "SJC", minLatencyMS: 571, nodeCount: 1)
        XCTAssertEqual(single.maxLatencyMS, 571)
        let clamped = UserSettings.PoPLatencySummary(code: "HKG", minLatencyMS: 120, maxLatencyMS: 80, nodeCount: 2)
        XCTAssertEqual(clamped.maxLatencyMS, 120)
    }

    func testPoPBaselineStoreRoundTripTTLAndFingerprintScope() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pop-baseline-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = PoPBaselineStore(root: tmp)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let input: [String: UserSettings.PoPLatencySummary] = [
            "SIN": .init(code: "SIN", minLatencyMS: 72, maxLatencyMS: 118, nodeCount: 4),
            "LAX": .init(code: "LAX", minLatencyMS: 245, maxLatencyMS: 310, nodeCount: 2)
        ]
        try store.save(input, kind: .wg, family: .ipv4, accountFingerprint: "fp-a", now: now)

        // Fresh load with matching fingerprint succeeds
        let loaded = store.load(kind: .wg, family: .ipv4, accountFingerprint: "fp-a", now: now.addingTimeInterval(3600))
        XCTAssertEqual(loaded, input)

        // Mismatched fingerprint returns empty
        XCTAssertTrue(store.load(kind: .wg, family: .ipv4, accountFingerprint: "fp-b", now: now.addingTimeInterval(3600)).isEmpty)

        // Expired (>24h) returns empty
        XCTAssertTrue(store.load(kind: .wg, family: .ipv4, accountFingerprint: "fp-a", now: now.addingTimeInterval(PoPBaselineStore.ttl + 1)).isEmpty)

        // deleteAll clears persisted sidecar
        store.deleteAll()
        XCTAssertTrue(store.load(kind: .wg, family: .ipv4, accountFingerprint: "fp-a", now: now.addingTimeInterval(10)).isEmpty)
    }
}
