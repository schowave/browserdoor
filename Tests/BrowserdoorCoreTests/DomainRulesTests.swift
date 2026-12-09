@testable import BrowserdoorCore
import Foundation
import Testing

/// Domain rules through the catalog, against a temporary config file and the sample machine:
/// which links skip the picker, and how the settings edit the rules. How hosts are read and
/// matched is pinned by the shared fixture (`SharedFixtureTests`).
struct DomainRulesTests {
    let configURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("browserdoor-domains-\(UUID().uuidString)/config.json")

    func catalog() -> TargetCatalog {
        TargetCatalog(environment: sampleEnvironment(), configURL: configURL)
    }

    func links(_ strings: String...) -> [URL] {
        strings.compactMap(URL.init(string:))
    }

    func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: configURL)
    }

    @Test func withoutRulesEveryLinkShowsThePicker() {
        let state = catalog().load()
        #expect(state.domainRules.isEmpty)
        #expect(state.domainRuleRows.isEmpty)
        #expect(state.directTarget(for: links("https://vpn.example.com/")) == nil)
        #expect(state.directTarget(for: links("https://example.com/", "file:///Users/test/a.html")) == nil)
        #expect(state.directTarget(for: []) == nil)
    }

    @Test func aRuledLinkOpensInItsTarget() {
        var state = catalog().load()
        state.setDomainRule("vpn.example.com", target: "zen:{aaaa}")
        state.setDomainRule("mail.example.com", target: "zen:{aaaa}")
        #expect(state.directTarget(for: links("https://vpn.example.com/login"))?.id == "zen:{aaaa}")
        #expect(state.directTarget(for: links("https://vpn.example.com/", "https://mail.example.com/"))?.id == "zen:{aaaa}")
    }

    @Test func mixedBatchesShowThePicker() {
        var state = catalog().load()
        state.setDomainRule("vpn.example.com", target: "zen:{aaaa}")
        state.setDomainRule("mail.example.com", target: "zen:{bbbb}")
        #expect(state.directTarget(for: links("https://vpn.example.com/", "https://mail.example.com/")) == nil)
        #expect(state.directTarget(for: links("https://vpn.example.com/", "https://example.org/")) == nil)
    }

    @Test func aHiddenTargetStillOpens() {
        var state = catalog().load()
        state.setHidden("zen:{aaaa}", true)
        state.setDomainRule("vpn.example.com", target: "zen:{aaaa}")
        #expect(!state.pickerEntries.contains { $0.id == "zen:{aaaa}" })
        #expect(state.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{aaaa}")
    }

    @Test func aRuleForATargetThatIsGoneShowsThePickerAndIsKept() throws {
        try Config(domainRules: ["vpn.example.com": "zen:{gone}"]).save(to: configURL)
        let state = catalog().load()
        #expect(state.directTarget(for: links("https://vpn.example.com/")) == nil)
        #expect(state.domainRuleRows == [DomainRuleRow(host: "vpn.example.com", targetID: "zen:{gone}", targetName: nil, isHost: true)])
        try catalog().save(state)
        #expect(try Config.load(from: configURL).domainRules == ["vpn.example.com": "zen:{gone}"])
    }

    @Test func aHandWrittenKeyMatchesAndIsSavedAsWritten() throws {
        try write(#"{"domainRules": {"VPN.Example.com.": "zen:{bbbb}"}}"#)
        var state = catalog().load()
        #expect(state.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{bbbb}")
        state.rename("zen:{bbbb}", to: "Zuhause")
        #expect(state.domainRuleRows == [DomainRuleRow(host: "VPN.Example.com.", targetID: "zen:{bbbb}", targetName: "Zuhause", isHost: true)])
        try catalog().save(state)
        #expect(try Config.load(from: configURL).domainRules == ["VPN.Example.com.": "zen:{bbbb}"])
    }

    @Test func aHandWrittenKeyThatIsNoHostMatchesNothingAndCanOnlyBeRemoved() throws {
        try write(#"{"domainRules": {"*.example.com": "zen:{bbbb}"}}"#)
        var state = catalog().load()
        #expect(state.directTarget(for: links("https://vpn.example.com/")) == nil)
        #expect(state.domainRuleRows.map(\.isHost) == [false])
        #expect(state.setDomainRule("*.example.com", target: "zen:{aaaa}") == nil)
        #expect(state.domainRules == ["*.example.com": "zen:{bbbb}"])
        state.removeDomainRule("*.example.com")
        #expect(state.domainRules.isEmpty)
    }

    @Test func ofTwoKeysForOneHostTheFirstInSortedOrderWins() throws {
        try Config(domainRules: ["vpn.example.com": "zen:{aaaa}", "VPN.example.com": "zen:{bbbb}"]).save(to: configURL)
        let state = catalog().load()
        #expect(state.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{bbbb}")
        #expect(state.domainRuleRows.map(\.host) == ["VPN.example.com", "vpn.example.com"])
    }

    @Test func settingARuleNormalizesAndReplacesTheRuleForTheSameHost() {
        var state = catalog().load()
        state.domainRules = ["VPN.Example.com.": "zen:{aaaa}", "mail.example.com": "zen:{aaaa}"]
        let host = state.setDomainRule(" https://vpn.example.com:8443/login ", target: "zen:{bbbb}")
        #expect(host == "vpn.example.com")
        #expect(state.domainRules == ["vpn.example.com": "zen:{bbbb}", "mail.example.com": "zen:{aaaa}"])
    }

    @Test func refusedInputChangesNothing() {
        var state = catalog().load()
        state.setDomainRule("vpn.example.com", target: "zen:{aaaa}")
        for input in ["", "*.example.com", "10.0.0.1", "[::1]", "ftp://vpn.example.com", "vpn example.com"] {
            let host = state.setDomainRule(input, target: "zen:{bbbb}")
            #expect(host == nil, "\(input)")
        }
        #expect(state.domainRules == ["vpn.example.com": "zen:{aaaa}"])
    }

    @Test func rulesRoundTripAndCanBeRemoved() throws {
        var state = catalog().load()
        state.setDomainRule("vpn.example.com", target: "zen:{aaaa}")
        try catalog().save(state)
        var reloaded = catalog().load()
        #expect(reloaded.directTarget(for: links("https://vpn.example.com/"))?.id == "zen:{aaaa}")
        reloaded.removeDomainRule("vpn.example.com")
        #expect(reloaded.directTarget(for: links("https://vpn.example.com/")) == nil)
        try catalog().save(reloaded)
        #expect(try Config.load(from: configURL).domainRules == nil)
    }

    @Test func savingAConfigWithoutRulesWritesNoDomainRulesKey() throws {
        var state = catalog().load()
        state.rename("zen:{aaaa}", to: "Kunde")
        try catalog().save(state)
        #expect(try !String(contentsOf: configURL, encoding: .utf8).contains("domainRules"))
    }

    @Test func rulesThatAreNoMapOfTargetIDsMakeTheConfigUnreadable() throws {
        try write(#"{"domainRules": {"a.com": 5}}"#)
        let state = catalog().load()
        #expect(state.configIsUnreadable)
        #expect(state.directTarget(for: links("https://a.com/")) == nil)
    }

    // MARK: Direct open (the 0.3 s batch window)

    /// A catalog with rules to two spaces.
    func ruledCatalog() -> CatalogState {
        var state = catalog().load()
        state.setDomainRule("vpn.example.com", target: "zen:{aaaa}")
        state.setDomainRule("mail.example.com", target: "zen:{aaaa}")
        state.setDomainRule("wiki.example.com", target: "zen:{bbbb}")
        return state
    }

    func holdNumber(_ decision: DirectOpen.Decision) -> UInt64? {
        if case let .hold(number) = decision {
            number
        } else {
            nil
        }
    }

    @Test func aDirectOpenHoldsItsLinksUntilTheWindowEnds() throws {
        var direct = DirectOpen()
        let decision = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let number = try #require(holdNumber(decision))
        #expect(direct.held != nil)
        let expired = direct.expire(number)
        let held = try #require(expired)
        #expect(held.links == links("https://vpn.example.com/"))
        #expect(held.target.id == "zen:{aaaa}")
        #expect(direct.held == nil)
        let again = direct.expire(number)
        #expect(again == nil, "a hold opens once")
    }

    @Test func linksThatFollowJoinTheHeldOnesAndReuseTheirCatalog() throws {
        var direct = DirectOpen()
        let firstDecision = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let first = try #require(holdNumber(firstDecision))
        let joined = direct.arrive(links("https://mail.example.com/")) {
            Issue.record("held links keep their catalog")
            return ruledCatalog()
        }
        let second = try #require(holdNumber(joined))
        let stale = direct.expire(first)
        #expect(stale == nil, "the first timer is stale once links joined")
        let expired = direct.expire(second)
        let held = try #require(expired)
        #expect(held.links == links("https://vpn.example.com/", "https://mail.example.com/"))
    }

    @Test(arguments: ["https://wiki.example.com/", "https://example.org/"])
    func aLinkThatFollowsToElsewhereShowsThePickerWithEveryLink(other: String) throws {
        var direct = DirectOpen()
        let firstDecision = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let first = try #require(holdNumber(firstDecision))
        guard case let .picker(shown, _) = direct.arrive(links(other), discover: ruledCatalog) else {
            Issue.record("\(other) goes elsewhere")
            return
        }
        #expect(shown == links("https://vpn.example.com/", other))
        #expect(direct.held == nil)
        let stale = direct.expire(first)
        #expect(stale == nil, "the picker has the links now")
    }

    @Test func linksWithoutRulesShowThePickerAndQuittingFlushesHeldOnes() {
        var direct = DirectOpen()
        guard case let .picker(shown, _) = direct.arrive(links("https://example.org/"), discover: ruledCatalog) else {
            Issue.record("no rule covers example.org")
            return
        }
        #expect(shown == links("https://example.org/"))
        let nothing = direct.flush()
        #expect(nothing == nil)
        _ = direct.arrive(links("https://vpn.example.com/"), discover: ruledCatalog)
        let flushed = direct.flush()
        #expect(flushed?.target.id == "zen:{aaaa}")
        #expect(direct.held == nil)
    }
}
