import AppKit
import BrowserdoorCore
import CryptoKit

extension SystemEnvironment {
    /// The environment discovery runs in: browser data through `BrowserDataCache` (SPEC 3.7).
    /// `waits` lets a read wait for the user's answer to macOS; otherwise one discovery waits at
    /// most `BrowserDataCache.patience` in all and then uses the last copies, so a link never
    /// waits behind macOS's question.
    static func forDiscovery(waits: Bool = false) -> BrowserDataEnvironment {
        BrowserDataEnvironment(
            base: SystemEnvironment(),
            store: BrowserDataCache.Reader(cache: .shared, deadline: waits ? nil : .now() + BrowserDataCache.patience)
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

    /// How long one discovery that doesn't wait for macOS may spend waiting for files in all.
    static let patience: DispatchTimeInterval = .milliseconds(500)
    /// After that, how long a single read may still take (a file that isn't held up by macOS
    /// reads in a few milliseconds).
    static let lastChance: DispatchTimeInterval = .milliseconds(20)
    /// A larger copy that changed is written again at most every `rewriteInterval`: it only
    /// stands in while macOS refuses, and Zen's session file (megabytes) changes with every
    /// tab. Smaller files (a profile group database and its WAL) always stay current together.
    static let throttledSize = 1 << 20
    static let rewriteInterval: TimeInterval = 10 * 60

    let directory: URL
    private let queue = DispatchQueue(label: "browserdoor.browser-data-cache", qos: .utility)
    /// Digest and time of the copy last written, per file (queue only).
    private var written: [String: (digest: SHA256.Digest, at: Date)] = [:]
    private let lock = NSLock()
    /// Reads still under way per file (macOS asks the user); a discovery that doesn't wait
    /// starts no second one.
    private var reading: [URL: Int] = [:]
    /// While the explanation is due or showing, a discovery that doesn't wait reads no browser
    /// data at all, so macOS's questions come only after it (SPEC 3.7).
    private var held = false

    init(directory: URL) {
        self.directory = directory
    }

    var holdsReads: Bool {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }

    /// Reads for one discovery; `deadline` nil waits as long as it takes.
    struct Reader: BrowserDataStore {
        var cache: BrowserDataCache
        var deadline: DispatchTime?

        func read(_ file: URL) -> FileRead {
            cache.read(file, deadline: deadline)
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

    func read(_ file: URL, deadline: DispatchTime?) -> FileRead {
        guard let deadline else {
            begin(file)
            defer { end(file) }
            return Self.readNow(file)
        }
        let busy = lock.withLock { held || reading[file] != nil }
        guard !busy else { return .unavailable }
        begin(file)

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
            end(file)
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
        if done.wait(timeout: max(deadline, .now() + Self.lastChance)) == .success {
            return outcome.lock.withLock { outcome.result } ?? .unavailable
        }
        return outcome.lock.withLock {
            outcome.abandoned = true
            return outcome.result ?? .unavailable
        }
    }

    private func begin(_ file: URL) {
        lock.withLock { reading[file, default: 0] += 1 }
    }

    private func end(_ file: URL) {
        lock.withLock {
            let left = (reading[file] ?? 1) - 1
            reading[file] = left > 0 ? left : nil
        }
    }

    static func readNow(_ file: URL) -> FileRead {
        do {
            return try .data(Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return .missing
        } catch {
            // macOS's refusal is EPERM; EACCES is an ordinary file permission, which System
            // Settings can't fix.
            let posix = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)
                .flatMap { $0.domain == NSPOSIXErrorDomain ? $0.code : nil }
            switch posix {
            case Int(EPERM): return .denied
            case Int(EACCES): return .unavailable
            default: return (error as? CocoaError)?.code == .fileReadNoPermission ? .denied : .unavailable
            }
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
                guard last.digest != digest else { return }
                if data.count >= Self.throttledSize, Date().timeIntervalSince(last.at) < Self.rewriteInterval {
                    return
                }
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

    /// The service macOS 27.3 files the answers under, one per browser (`tccutil list`).
    nonisolated static let service = "SystemPolicyAppDataDetailed"

    /// Browsers refused at the app's last discovery (picker, settings), for the menu bar menu.
    private(set) static var refused: [String] = []
    /// Ask Again is under way; a second one would reset the answers just given.
    private(set) static var isAsking = false
    /// Posted when a read that waited for macOS's questions is done; the settings reload.
    static let didRead = Notification.Name("BrowserDataAccess.didRead")

    /// Records which browsers the discovery behind `state` found refused.
    static func note(_ state: CatalogState) {
        refused = state.browsersWithoutAccess
    }

    static var isDue: Bool {
        !UserDefaults.standard.bool(forKey: askedKey)
            && ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    /// At launch, before any link can arrive: while the explanation is due, the picker and the
    /// settings read no browser data, so macOS's questions can't come before it.
    static func holdReadsIfDue() {
        if isDue {
            BrowserDataCache.shared.holdsReads = true
        }
    }

    /// Explains which browsers' data Browserdoor reads, then reads it, waiting for each of
    /// macOS's questions. Names the browsers that stay refused and offers System Settings.
    /// Without a browser to read it stays due, for a browser installed later.
    static func askIfDue() async {
        defer { BrowserDataCache.shared.holdsReads = false }
        guard isDue else { return }
        let folders = Discovery(environment: SystemEnvironment()).dataFolders()
        var names: [String] = []
        for folder in folders where !names.contains(folder.name) {
            names.append(folder.name)
        }
        guard !names.isEmpty else { return }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L("Browserdoor reads your browsers' profiles")
        alert.informativeText = L("To offer each profile and Zen space as a target of its own, Browserdoor reads the profile list of %@, nothing else. macOS asks once per browser; choose “Allow” there.", ListFormatter.localizedString(byJoining: names))
        alert.addButton(withTitle: L("Continue"))
        alert.runModal()
        UserDefaults.standard.set(true, forKey: askedKey)

        await readWaiting()
    }

    /// Reads the browser data, waiting for each of macOS's questions; names the browsers that
    /// stay refused and offers System Settings.
    private static func readWaiting() async {
        refused = await Task.detached {
            TargetCatalog(environment: SystemEnvironment.forDiscovery(waits: true)).load().browsersWithoutAccess
        }.value
        NotificationCenter.default.post(name: didRead, object: nil)
        guard !refused.isEmpty else { return }
        showRefused(refused)
    }

    /// Forgets macOS's answers about Browserdoor's access to browser data (its own only, with
    /// `tccutil reset`) and reads again, so macOS asks once more per browser. Needed when an
    /// answer no longer fits Browserdoor: a refusal, or an answer given to a build signed
    /// differently, which macOS then blocks without asking (SPEC 3.7). macOS keeps its answers
    /// per app, not per browser, so it asks about every browser again. `then` runs once all
    /// questions are answered (the picker shows its links again); without a window left,
    /// Browserdoor gives the focus back.
    static func askAgain(then: (() -> Void)? = nil) {
        guard !isAsking else { return }
        isAsking = true
        NSApp.activate()
        Task {
            await Task.detached { resetAnswers() }.value
            await readWaiting()
            isAsking = false
            then?()
            if NSApp.isActive, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey }) {
                NSApp.hide(nil)
            }
        }
    }

    private nonisolated static func resetAnswers() {
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", service, AppIdentity.bundleId]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        do {
            try reset.run()
            reset.waitUntilExit()
            if reset.terminationStatus != 0 {
                log.error("tccutil reset ended with \(reset.terminationStatus)")
            }
        } catch {
            log.error("tccutil reset failed: \(error.localizedDescription, privacy: .public)")
        }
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
