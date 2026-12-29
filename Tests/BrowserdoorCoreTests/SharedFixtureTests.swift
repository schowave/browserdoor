@testable import BrowserdoorCore
import Foundation
import Testing

/// The fixtures in `fixtures/` are shared with the Windows app's Rust tests
/// (`windows/core/tests/shared_fixtures.rs`), so both read Zen's files and match domain rules
/// the same way.
/// `fixtures/zen/zen-sessions.jsonlz4` was written by a real Zen (`contract/zen_contract.py`).
struct SharedFixtureTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("fixtures")

    private struct Expected: Decodable {
        var uuid: String
        var name: String
        var icon: String?
    }

    @Test func readsTheSessionFileZenWrote() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("zen/zen-sessions.jsonlz4"))
        let spaces = try ZenSpaces.parse(sessionJSON: MozLz4.decompress(data))
        let expected = try JSONDecoder().decode(
            [Expected].self, from: Data(contentsOf: Self.root.appendingPathComponent("zen/spaces.json"))
        )
        #expect(spaces.map(\.uuid) == expected.map(\.uuid))
        #expect(spaces.map(\.name) == expected.map(\.name))
        #expect(spaces.map(\.emojiIcon) == expected.map(\.icon))
    }

    /// `fixtures/zen/routing.json`: a case's `file` as the bytes of zen-space-routing.jsonlz4.
    private static func routingFile(_ value: Any) throws -> Data? {
        switch value {
        case is NSNull: nil
        case let text as String where text == "corrupt": Data("not mozLz4".utf8)
        default: try MozLz4.compress(JSONSerialization.data(withJSONObject: value))
        }
    }

    private static func routingCases() throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent("zen/routing.json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func tellsWhetherZenOverridesTheSpaceAsWindowsDoes() throws {
        let cases = try #require(Self.routingCases()["overrides"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let version = try #require(item["version"] as? String)
            let file = try Self.routingFile(item["file"] as Any)
            #expect(ZenRouting.overridesSpace(version: version, routingFile: file) == item["overrides"] as? Bool,
                    "\(version) \(item["file"] ?? "nil")")
        }
    }

    @Test func setsZensDefaultRouteAsWindowsDoes() throws {
        let cases = try #require(Self.routingCases()["set"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let file = try Self.routingFile(item["file"] as Any)
            let result = try? ZenRouting.settingMostRecentSpace(file)
            if let expected = item["result"] as? [String: Any] {
                let written = try JSONSerialization.jsonObject(with: MozLz4.decompress(#require(result)))
                #expect((written as? NSDictionary) == expected as NSDictionary, "\(item["file"] ?? "nil")")
            } else {
                #expect(result == nil, "\(item["file"] ?? "nil")")
            }
        }
    }

    private struct DomainRuleCases: Decodable {
        struct Normalize: Decodable {
            var input: String
            var host: String?
        }

        struct Match: Decodable {
            var rules: [String: String]
            var links: [String]
            var target: String?
        }

        var normalize: [Normalize]
        var match: [Match]
    }

    private static func domainRuleCases() throws -> DomainRuleCases {
        try JSONDecoder().decode(
            DomainRuleCases.self, from: Data(contentsOf: root.appendingPathComponent("domain-rules/cases.json"))
        )
    }

    /// Input that Foundation and the URL standard (the Windows app's parser) read differently
    /// stays out of the fixture: backslashes, more than two slashes after the scheme (so a typed
    /// `//host`), percent-encoded hosts, invalid `xn--` labels, leading or trailing hyphens and
    /// underscores, tabs and newlines, ports above 65535.
    @Test func normalizesDomainRuleHostsAsWindowsDoes() throws {
        for item in try Self.domainRuleCases().normalize {
            let host = DomainRules.normalize(item.input)
            #expect(host == item.host, "\(item.input)")
            if let host {
                #expect(DomainRules.normalize(host) == host, "normalizing \(host) again")
            }
        }
    }

    @Test func matchesDomainRulesAsWindowsDoes() throws {
        let targets = ["a", "b"].map {
            Target(id: $0, name: $0.uppercased(), kind: .app(URL(fileURLWithPath: "/Applications/\($0).app")))
        }
        for item in try Self.domainRuleCases().match {
            // The fixture keeps the map of 0.9.0–0.10.2, which the Windows app still reads; as rules it is the migration's.
            let state = CatalogState(base: Config(rules: Config.migratingDomainRules(item.rules)), targets: targets,
                                     configIsUnreadable: false)
            let links = try item.links.map { try #require(URL(string: $0)) }
            #expect(state.directTarget(for: links)?.id == item.target, "\(item.rules) \(item.links)")
        }
    }
}

/// `fixtures/safe-links/cases.json`: where a Microsoft Safe Link leads.
struct SafeLinkFixtureTests {
    private struct Cases: Decodable {
        struct Case: Decodable {
            var link: String
            var destination: String?
        }

        var cases: [Case]
    }

    @Test func readsSafeLinksAsWindowsDoes() throws {
        let cases = try JSONDecoder().decode(
            Cases.self, from: Data(contentsOf: SharedFixtureTests.root.appendingPathComponent("safe-links/cases.json"))
        ).cases
        #expect(!cases.isEmpty)
        for item in cases {
            let link = try #require(URL(string: item.link))
            #expect(SafeLinks.isWrapped(link) == (item.destination != nil), "\(item.link)")
            #expect(SafeLinks.destination(of: link).absoluteString == item.destination ?? item.link)
        }
    }
}

/// `fixtures/rules/cases.json`: the move from the domainRules of 0.9.0–0.10.2, and which rule a link follows.
struct SharedRuleFixtureTests {
    private struct Cases: Decodable {
        struct Migrate: Decodable {
            var domainRules: [String: String]
            var rules: [Config.Rule]
        }

        struct Downgrade: Decodable {
            var rules: [Config.Rule]
            var domainRules: [String: String]?
        }

        struct Match: Decodable {
            struct Case: Decodable {
                var link: String
                var opener: [String]?
                var target: String?
            }

            var rules: [Config.Rule]
            var cases: [Case]
        }

        var migrate: [Migrate]
        var downgrade: [Downgrade]
        var match: [Match]
    }

    private static func cases() throws -> Cases {
        try JSONDecoder().decode(
            Cases.self, from: Data(contentsOf: SharedFixtureTests.root.appendingPathComponent("rules/cases.json"))
        )
    }

    @Test func migratesDomainRulesAsWindowsWill() throws {
        for item in try Self.cases().migrate {
            let json = try JSONEncoder().encode(["domainRules": item.domainRules])
            #expect(try Config.decode(json).rules == item.rules, "\(item.domainRules)")
        }
    }

    @Test func copiesRulesForOlderVersionsAsWindowsWill() throws {
        for item in try Self.cases().downgrade {
            #expect(Config.domainRulesForOlderVersions(item.rules) == item.domainRules, "\(item.rules)")
        }
    }

    @Test func matchesRulesAsWindowsWill() throws {
        for group in try Self.cases().match {
            for item in group.cases {
                let link = try #require(URL(string: item.link))
                let opener = item.opener.map { Opener(pid: 1, executable: nil, bundleIds: $0, name: "opener") }
                #expect(group.rules.target(for: link, from: opener) == item.target, "\(item.link) \(item.opener ?? [])")
            }
        }
    }
}
