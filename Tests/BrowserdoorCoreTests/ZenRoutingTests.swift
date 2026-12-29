@testable import BrowserdoorCore
import Foundation
import Testing

/// Zen's default route (SPEC 3.1): the catalog notices when it overrides the space, the picker says so, and fixing it rewrites
/// Zen's routing file. Which file contents count is pinned in `fixtures/zen/routing.json`
/// (`SharedFixtureTests`).
struct ZenRoutingTests {
    static let routingPath = "/Users/test/Library/Application Support/zen/Profiles/p1/zen-space-routing.jsonlz4"

    private func catalog(_ env: FakeEnvironment) -> CatalogState {
        TargetCatalog(environment: env, configURL: URL(fileURLWithPath: "/nonexistent/config.json")).load()
    }

    @Test func zen125WithoutARouteOpensLinksInLittleZen() throws {
        let state = catalog(sampleEnvironment(zenVersion: "1.25.1b"))
        let zenOverride = try #require(state.zenOverride)
        #expect(zenOverride.routingFile.path == Self.routingPath)
        #expect(zenOverride.app.path == "/Applications/Zen.app")
        #expect(PickerSession(links: [], catalog: state).zenOverride)
    }

    @Test func aRouteToOneSpaceOverridesTheChoiceToo() {
        var env = sampleEnvironment(zenVersion: "1.25.1b")
        env.files[Self.routingPath] = mozLz4(json: #"{"routes":[],"defaultRouteExternal":"{b}"}"#)
        #expect(catalog(env).zenOverride != nil)
    }

    @Test func zen124AndARouteToTheMostRecentSpaceAreFine() {
        #expect(catalog(sampleEnvironment(zenVersion: "1.24.3b")).zenOverride == nil)
        var env = sampleEnvironment(zenVersion: "1.25.1b")
        env.files[Self.routingPath] = mozLz4(json: #"{"routes":[],"defaultRouteExternal":"most-recent-space"}"#)
        let state = catalog(env)
        #expect(state.zenOverride == nil)
        #expect(!PickerSession(links: [], catalog: state).zenOverride)
    }

    @Test func withoutZenSpacesThereIsNothingToSay() {
        var env = sampleEnvironment(zenVersion: "1.25.1b")
        env.files = env.files.filter { !$0.key.hasSuffix("zen-sessions.jsonlz4") } // Zen as a plain app
        #expect(catalog(env).zenOverride == nil)
    }

    @Test func theZenProfileOverrideIsTheOneChecked() throws {
        var env = sampleEnvironment(zenVersion: "1.25.1b")
        env.files["/Users/test/zen-alt/zen-sessions.jsonlz4"] = mozLz4(json: #"{"spaces":[{"uuid":"{alt}","name":"Alt"}]}"#)
        env.files[Self.routingPath] = mozLz4(json: #"{"defaultRouteExternal":"most-recent-space"}"#)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("routing-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let catalog = TargetCatalog(environment: env, configURL: url)
        var state = catalog.load()
        #expect(state.zenOverride == nil)
        state.setZenProfile("~/zen-alt")
        let saved = try catalog.save(state)
        #expect(saved.zenOverride?.routingFile.path == "/Users/test/zen-alt/zen-space-routing.jsonlz4")
    }

    @Test func settingZensDefaultRouteCreatesTheFileOrKeepsWhatIsInIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zen-routing-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(ZenRouting.fileName)
        let zenOverride = ZenOverride(app: URL(fileURLWithPath: "/Applications/Zen.app"), routingFile: file)
        let catalog = TargetCatalog(environment: FakeEnvironment(), configURL: dir.appendingPathComponent("c.json"))

        try catalog.removeZenOverride(zenOverride)
        #expect(try read(file) == ["defaultRouteExternal": "most-recent-space", "routes": [Any]()] as NSDictionary)

        try mozLz4(json: #"{"routes":[{"reference":"x"}],"defaultRouteExternal":"little-window"}"#).write(to: file)
        try catalog.removeZenOverride(zenOverride)
        #expect(try read(file) == ["defaultRouteExternal": "most-recent-space", "routes": [["reference": "x"]]] as NSDictionary)
    }

    @Test func aFileBrowserdoorCantReadIsLeftAlone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zen-routing-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(ZenRouting.fileName)
        try Data("not mozLz4".utf8).write(to: file)
        let catalog = TargetCatalog(environment: FakeEnvironment(), configURL: dir.appendingPathComponent("c.json"))
        #expect(throws: ZenRouting.WriteError.unreadable) {
            try catalog.removeZenOverride(ZenOverride(app: URL(fileURLWithPath: "/Applications/Zen.app"), routingFile: file))
        }
        #expect(try Data(contentsOf: file) == Data("not mozLz4".utf8))
    }

    @Test func theEncoderWritesWhatTheDecoderReads() throws {
        for size in [0, 1, 14, 15, 16, 269, 270, 271, 600] {
            let payload = Data((0 ..< size).map { UInt8(truncatingIfNeeded: $0 * 7) })
            #expect(try MozLz4.decompress(MozLz4.compress(payload)) == payload, "\(size) bytes")
        }
    }

    private func read(_ file: URL) throws -> NSDictionary? {
        try JSONSerialization.jsonObject(with: MozLz4.decompress(Data(contentsOf: file))) as? NSDictionary
    }
}
