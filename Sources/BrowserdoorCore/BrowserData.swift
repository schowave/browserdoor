import Foundation

/// The folder a browser keeps the files discovery reads (profile lists, Zen sessions).
/// macOS 27.3 guards these folders: an app reads them only after the user allows it, once per
/// browser (SPEC 3.7).
public struct BrowserDataFolder: Equatable, Sendable {
    public var bundleId: String
    /// The app's display name.
    public var name: String
    public var folder: URL

    public init(bundleId: String, name: String, folder: URL) {
        self.bundleId = bundleId
        self.name = name
        self.folder = folder
    }

    /// Whether `file` lies in this folder.
    public func contains(_ file: URL) -> Bool {
        let root = folder.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        return path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}

/// What reading a file came to.
public enum FileRead: Equatable, Sendable {
    case data(Data)
    /// The file doesn't exist.
    case missing
    /// macOS refused: the user hasn't allowed Browserdoor to read this browser's data.
    case denied
    /// No answer in time (macOS is still asking the user) or another error.
    case unavailable
}

/// Reads browser data and keeps the last copy read of each file.
public protocol BrowserDataStore {
    func read(_ file: URL) -> FileRead
    /// The copy kept from the last successful read, if any.
    func lastCopy(of file: URL) -> Data?
    func keep(_ data: Data, of file: URL)
    /// The file is gone, so its copy goes too.
    func forget(_ file: URL)
}

/// Discovery's file access on macOS: a file that can't be read right now (denied, or macOS is
/// still asking) gives its last copy, so targets and the rules pointing at them stay; a missing
/// file is missing. Records which files were denied.
public final class BrowserDataEnvironment: BrowserEnvironment {
    public let base: BrowserEnvironment
    public let store: BrowserDataStore
    private let lock = NSLock()
    private var denied: [URL] = []

    public init(base: BrowserEnvironment, store: BrowserDataStore) {
        self.base = base
        self.store = store
    }

    public var home: URL {
        base.home
    }

    public var ownBundleId: String {
        base.ownBundleId
    }

    public func httpsHandlers() -> [URL] {
        base.httpsHandlers()
    }

    public func appInfo(at app: URL) -> AppInfo? {
        base.appInfo(at: app)
    }

    public func applicationURL(bundleId: String) -> URL? {
        base.applicationURL(bundleId: bundleId)
    }

    public func contents(of file: URL) -> Data? {
        switch store.read(file) {
        case let .data(data):
            store.keep(data, of: file)
            return data
        case .missing:
            store.forget(file)
            return nil
        case .denied:
            lock.withLock { denied.append(file) }
            return store.lastCopy(of: file)
        case .unavailable:
            return store.lastCopy(of: file)
        }
    }

    public func takeDeniedFiles() -> [URL] {
        lock.withLock {
            defer { denied = [] }
            return denied
        }
    }
}
