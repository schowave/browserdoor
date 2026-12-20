import AppKit
import BrowserdoorCore
import Darwin

/// Which app a link came from (its opener, for rules). macOS delivers links as Apple
/// Events (`GURL` for clicked links, `odoc` for opened files); the event carries its sender's PID.
/// AppKit calls `application(_:open:)` while handling that event, so it is still the current one.
@MainActor
enum OpenerLookup {
    /// The sender of the Apple Event being handled, or nil (no event, or no sender attribute).
    static func currentOpener() -> Opener? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value,
              pid > 0
        else { return nil }
        return opener(pid: pid)
    }

    /// The opener for a process: its own app and the apps containing it, or, for a process that
    /// is no app (`open`, a CLI), the first app among its parents (the terminal). Nil for a
    /// process that has already quit (a short-lived `open`): neither its program nor its parents
    /// can be read any more (SPEC 4.1).
    static func opener(pid: pid_t) -> Opener? {
        let executable = path(of: pid)
        let own = bundles(around: executable)
        if !own.isEmpty {
            return Opener(pid: pid, executable: executable, bundleIds: own.compactMap(\.bundleIdentifier),
                          name: name(of: own.last, pid: pid, executable: executable))
        }
        var parent = parentPID(of: pid)
        for _ in 0 ..< 8 {
            guard let ancestor = parent, ancestor > 1 else { break }
            let found = bundles(around: path(of: ancestor))
            if !found.isEmpty {
                return Opener(pid: pid, executable: executable, bundleIds: found.compactMap(\.bundleIdentifier),
                              name: name(of: found.last, pid: ancestor, executable: path(of: ancestor)),
                              via: executable.map { ($0 as NSString).lastPathComponent })
            }
            parent = parentPID(of: ancestor)
        }
        guard let executable else { return nil }
        return Opener(pid: pid, executable: executable, bundleIds: [],
                      name: name(of: nil, pid: pid, executable: executable))
    }

    private static func bundles(around executable: String?) -> [Bundle] {
        guard let executable else { return [] }
        return Opener.appBundlePaths(containing: executable).compactMap(Bundle.init(path:))
    }

    private static func name(of bundle: Bundle?, pid: pid_t, executable: String?) -> String {
        if let bundle {
            let name = FileManager.default.displayName(atPath: bundle.bundlePath)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return NSRunningApplication(processIdentifier: pid)?.localizedName
            ?? executable.map { ($0 as NSString).lastPathComponent }
            ?? String(pid)
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// From `sysctl`, as `ps` reads it: `proc_pidinfo` refuses processes of other users (`login`,
    /// between a terminal and its shell, runs as root).
    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
