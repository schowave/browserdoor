import Foundation

/// The app a link came from: the process that asked macOS to open it (the Apple Event's sender),
/// and the apps around it. A helper inside an app (`1Password.app/…/1Password Browser Helper.app`)
/// counts as that app too, so a rule can name either.
public struct Opener: Equatable, Sendable {
    public var pid: Int32
    /// The sender's executable, if it could be read.
    public var executable: String?
    /// Bundle IDs that stand for the sender: its own app first, then the apps containing it.
    /// When the sender is no app (`open` in a terminal), those of the first app among its
    /// parent processes.
    public var bundleIds: [String]
    /// The name to show: the outermost app's, else the executable's.
    public var name: String
    /// Set when `bundleIds` come from a parent process: the sender's own name (`open`).
    public var via: String?

    public init(pid: Int32, executable: String?, bundleIds: [String], name: String, via: String? = nil) {
        self.pid = pid
        self.executable = executable
        self.bundleIds = bundleIds
        self.name = name
        self.via = via
    }

    /// The `.app` bundles on an executable's path, innermost first:
    /// `/Applications/1Password.app/Contents/Library/LoginItems/Helper.app/Contents/MacOS/Helper`
    /// gives the helper's bundle, then `/Applications/1Password.app`.
    public static func appBundlePaths(containing executable: String) -> [String] {
        var paths: [String] = []
        var path = ""
        for component in executable.split(separator: "/", omittingEmptySubsequences: true) {
            path += "/" + component
            if component.hasSuffix(".app") {
                paths.append(path)
            }
        }
        return paths.reversed()
    }

    /// One line for the log and the picker's tooltip.
    public var details: String {
        var parts = ["pid \(pid)"]
        if let via {
            parts.append("via \(via)")
        }
        parts.append(bundleIds.isEmpty ? "no bundle ID" : bundleIds.joined(separator: " in "))
        if let executable {
            parts.append(executable)
        }
        return "\(name) (\(parts.joined(separator: ", ")))"
    }
}
