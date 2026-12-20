@testable import BrowserdoorCore
import Foundation
import Testing

/// A store over the fake machine's files: listed files read as data, `denied` and `asking`
/// ones as macOS refusing or still asking, the rest as missing. Copies live in memory.
final class FakeBrowserDataStore: BrowserDataStore {
    var files: [String: Data]
    var denied: Set<String> = []
    var asking: Set<String> = []
    var copies: [String: Data] = [:]

    init(files: [String: Data]) {
        self.files = files
    }

    func read(_ file: URL) -> FileRead {
        if denied.contains(file.path) {
            return .denied
        }
        if asking.contains(file.path) {
            return .unavailable
        }
        return files[file.path].map { .data($0) } ?? .missing
    }

    func lastCopy(of file: URL) -> Data? {
        copies[file.path]
    }

    func keep(_ data: Data, of file: URL) {
        copies[file.path] = data
    }

    func forget(_ file: URL) {
        copies[file.path] = nil
    }
}

struct BrowserDataTests {
    let configURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("browserdoor-browserdata-\(UUID().uuidString)/config.json")
    let chrome = "/Users/test/Library/Application Support/Google/Chrome/Local State"
    let beta = "/Users/test/Library/Application Support/Google/Chrome Beta/Local State"

    func load(_ store: FakeBrowserDataStore) -> CatalogState {
        let env = BrowserDataEnvironment(base: sampleEnvironment(), store: store)
        return TargetCatalog(environment: env, configURL: configURL).load()
    }

    func chromeIDs(_ state: CatalogState) -> [String] {
        state.targets.map(\.id).filter { $0.contains("com.google.Chrome:") || $0 == "app:com.google.Chrome" }
    }

    @Test func dataFoldersOfInstalledBrowsersInDefaultOrder() {
        let folders = Discovery(environment: sampleEnvironment()).dataFolders()
        #expect(folders.map(\.name) == ["Zen", "Google Chrome", "Google Chrome Beta", "Firefox"])
        #expect(folders[1].folder.path == "/Users/test/Library/Application Support/Google/Chrome")
        #expect(folders[1].contains(URL(fileURLWithPath: chrome)))
        #expect(!folders[1].contains(URL(fileURLWithPath: beta)))
    }

    @Test func aZenProfileFromTheConfigCountsAsZens() {
        let profile = URL(fileURLWithPath: "/Volumes/Other/zen-profile", isDirectory: true)
        let folders = Discovery(environment: sampleEnvironment(), zenProfileOverride: profile).dataFolders()
        #expect(folders.filter { $0.name == "Zen" }.map(\.folder.path) == [ZenProfile.defaultRoot(home: URL(fileURLWithPath: "/Users/test")).path, profile.path])
    }

    @Test func readableDataIsKeptAndNoBrowserIsWithoutAccess() {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        let state = load(store)
        #expect(state.browsersWithoutAccess.isEmpty)
        #expect(chromeIDs(state) == ["chromium:com.google.Chrome:Default", "chromium:com.google.Chrome:Profile 2"])
        #expect(store.copies[chrome] != nil)
    }

    @Test func refusedDataGivesTheLastCopyAndNamesTheBrowser() {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        _ = load(store)
        store.denied = [chrome]
        let state = load(store)
        #expect(state.browsersWithoutAccess == ["Google Chrome"])
        #expect(chromeIDs(state) == ["chromium:com.google.Chrome:Default", "chromium:com.google.Chrome:Profile 2"])
    }

    @Test func refusedDataWithoutACopyGivesOneEntry() {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        store.denied = [chrome]
        let state = load(store)
        #expect(state.browsersWithoutAccess == ["Google Chrome"])
        #expect(chromeIDs(state) == ["app:com.google.Chrome"])
    }

    @Test func whileMacOSAsksTheLastCopyStandsInWithoutANotice() {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        _ = load(store)
        store.asking = [chrome]
        let state = load(store)
        #expect(state.browsersWithoutAccess.isEmpty)
        #expect(chromeIDs(state).count == 2)
    }

    @Test func aMissingFileDropsItsCopy() {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        _ = load(store)
        store.files[chrome] = nil
        let state = load(store)
        #expect(store.copies[chrome] == nil)
        #expect(chromeIDs(state) == ["app:com.google.Chrome"])
    }

    @Test func onlyRefusalsOfTheLatestLoadCount() {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        let env = BrowserDataEnvironment(base: sampleEnvironment(), store: store)
        let catalog = TargetCatalog(environment: env, configURL: configURL)
        store.denied = [chrome]
        #expect(catalog.load().browsersWithoutAccess == ["Google Chrome"])
        store.denied = []
        #expect(catalog.load().browsersWithoutAccess.isEmpty)
    }

    @Test func savingWithoutRediscoveryKeepsTheNotice() throws {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        store.denied = [chrome]
        let env = BrowserDataEnvironment(base: sampleEnvironment(), store: store)
        let catalog = TargetCatalog(environment: env, configURL: configURL)
        var state = catalog.load()
        state.rename("app:com.apple.Safari", to: "Web")
        #expect(try catalog.save(state).browsersWithoutAccess == ["Google Chrome"])
    }

    @Test func thePickerSessionCarriesTheNotice() throws {
        let store = FakeBrowserDataStore(files: sampleEnvironment().files)
        store.denied = [chrome, beta]
        let session = try PickerSession(links: [#require(URL(string: "https://example.com"))], catalog: load(store))
        #expect(session.browsersWithoutAccess == ["Google Chrome", "Google Chrome Beta"])
    }
}
