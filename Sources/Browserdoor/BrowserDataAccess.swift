import AppKit
import BrowserdoorCore
import CryptoKit

extension SystemEnvironment {
    /// The environment discovery runs in: browser data through `BrowserDataCache` (SPEC 3.7).
    /// `waits` lets a read wait for the user's answer to macOS; otherwise it waits briefly and
    /// uses the last copy, so a link never waits behind macOS's question.
    static func forDiscovery(waits: Bool = false) -> BrowserDataEnvironment {
        BrowserDataEnvironment(
            base: SystemEnvironment(),
            store: BrowserDataCache.Reader(cache: .shared, patience: waits ? nil : .milliseconds(500))
        )
    }
}

/// The last copy of every browser data file discovery read, in the app's cache folder. Writes
/// and lookups run one after the other on a background queue.
final class BrowserDataCache: @unchecked Sendable {
    static let shared = BrowserDataCache(
        directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.bundleId, isDirectory: true)
            .appendingPathComponent("Browser Data", isDirectory: true)
    )

    /// A copy that changed is written again at most this often: it only stands in while macOS
    /// refuses, and Zen's session file (megabytes) changes with every tab.
    static let rewriteInterval: TimeInterval = 10 * 60

    let directory: URL
    private let queue = DispatchQueue(label: "browserdoor.browser-data-cache", qos: .utility)
    /// Digest and time of the copy last written, per file (queue only).
    private var written: [String: (digest: SHA256.Digest, at: Date)] = [:]
    private let lock = NSLock()
    /// Files whose read is still waiting (macOS asks the user); no second read starts.
    private var reading: Set<URL> = []

    init(directory: URL) {
        self.directory = directory
    }

    /// Reads with a limit on the wait; `patience` nil waits as long as it takes.
    struct Reader: BrowserDataStore {
        var cache: BrowserDataCache
        var patience: DispatchTimeInterval?

        func read(_ file: URL) -> FileRead {
            cache.read(file, patience: patience)
        }

        func lastCopy(of file: URL) -> Data? {
            cache.lastCopy(of: file)
        }

        func keep(_ data: Data, of file: URL) {
            cache.keep(data, of: file)
        }

        func forget(_ file: URL) {
            cache.forget(file)
        }
    }

    func read(_ file: URL, patience: DispatchTimeInterval?) -> FileRead {
        guard let patience else { return Self.readNow(file) }
        guard lock.withLock({ reading.insert(file).inserted }) else { return .unavailable }

        // The result, and whether the caller stopped waiting for it.
        final class Outcome: @unchecked Sendable {
            let lock = NSLock()
            var result: FileRead?
            var abandoned = false
        }
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result = Self.readNow(file)
            lock.withLock { _ = reading.remove(file) }
            let late = outcome.lock.withLock {
                outcome.result = result
                return outcome.abandoned
            }
            // Nobody waits any more (the user answered macOS late): settle the copy here.
            if late {
                switch result {
                case let .data(data): keep(data, of: file)
                case .missing: forget(file)
                case .denied, .unavailable: break
                }
            }
            done.signal()
        }
        if done.wait(timeout: .now() + patience) == .success {
            return outcome.lock.withLock { outcome.result } ?? .unavailable
        }
        return outcome.lock.withLock {
            outcome.abandoned = true
            return outcome.result ?? .unavailable
        }
    }

    static func readNow(_ file: URL) -> FileRead {
        do {
            return try .data(Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return .missing
        } catch CocoaError.fileReadNoPermission {
            return .denied
        } catch {
            if (error as NSError).underlyingErrors.contains(where: { ($0 as NSError).domain == NSPOSIXErrorDomain && ($0 as NSError).code == Int(EPERM) }) {
                return .denied
            }
            return .unavailable
        }
    }

    func lastCopy(of file: URL) -> Data? {
        queue.sync { try? Data(contentsOf: copyURL(file)) }
    }

    func keep(_ data: Data, of file: URL) {
        queue.async { [self] in
            let digest = SHA256.hash(data: data)
            let key = file.path
            if let last = written[key] {
                guard last.digest != digest, Date().timeIntervalSince(last.at) >= Self.rewriteInterval else { return }
            } else if let stored = try? Data(contentsOf: copyURL(file)), SHA256.hash(data: stored) == digest {
                written[key] = (digest, Date())
                return
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: copyURL(file), options: .atomic)
                written[key] = (digest, Date())
            } catch {
                log.error("couldn't keep a copy of browser data: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func forget(_ file: URL) {
        queue.async { [self] in
            written[file.path] = nil
            try? FileManager.default.removeItem(at: copyURL(file))
        }
    }

    /// One file per path, named by the path's digest.
    private func copyURL(_ file: URL) -> URL {
        let name = SHA256.hash(data: Data(file.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name)
    }
}

/// Asking for the browser data once, with an explanation, before macOS asks per browser
/// (SPEC 3.7, 8.2): at the first launch, or the first launch on macOS 27.3 or later.
@MainActor
enum BrowserDataAccess {
    static let askedKey = "didAskForBrowserData"

    /// The pane of System Settings that lists the folders Browserdoor may read.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    static var isDue: Bool {
        !UserDefaults.standard.bool(forKey: askedKey)
            && ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    /// Explains which browsers' data Browserdoor reads, then reads it, waiting for each of
    /// macOS's questions. Names the browsers that stay refused and offers System Settings.
    static func askIfDue() async {
        guard isDue else { return }
        let folders = Discovery(environment: SystemEnvironment()).dataFolders()
        var names: [String] = []
        for folder in folders where !names.contains(folder.name) {
            names.append(folder.name)
        }
        UserDefaults.standard.set(true, forKey: askedKey)
        guard !names.isEmpty else { return }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L("Browserdoor reads your browsers' profiles")
        alert.informativeText = L("To offer each profile and Zen space as a target of its own, Browserdoor reads the profile list of %@, nothing else. macOS asks once per browser; choose “Allow” there.", ListFormatter.localizedString(byJoining: names))
        alert.addButton(withTitle: L("Continue"))
        alert.runModal()

        let refused = await Task.detached {
            TargetCatalog(environment: SystemEnvironment.forDiscovery(waits: true)).load().browsersWithoutAccess
        }.value
        guard !refused.isEmpty else { return }
        showRefused(refused)
    }

    /// Says which browsers' profiles Browserdoor can't read and offers System Settings.
    static func showRefused(_ names: [String]) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L("No access to %@", ListFormatter.localizedString(byJoining: names))
        alert.informativeText = L("Until then Browserdoor offers the profiles it read last, or one entry per browser. You can allow access in System Settings under Privacy & Security → Files & Folders → Browserdoor.")
        alert.addButton(withTitle: L("Open System Settings"))
        alert.addButton(withTitle: L("Not Now"))
        if alert.runModal() == .alertFirstButtonReturn {
            openSystemSettings()
        }
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(settingsURL)
    }
}
