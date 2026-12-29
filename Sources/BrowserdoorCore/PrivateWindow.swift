import Foundation

/// How a browser opens links in a private window from the command line (SPEC 4.4). Only browsers
/// it is known for: an unknown flag would be ignored and the link open in a normal window.
enum PrivateWindow: Equatable {
    /// `<flag> <url…>`
    case flag(String)
    /// `--private-window <url>`, one call per URL: Firefox and its relatives take a single one.
    case perLink

    static let byBundleId: [String: PrivateWindow] = {
        let flags: [PrivateWindow: [String]] = [
            .flag("--incognito"): [
                "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
                "org.chromium.Chromium", "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
                "com.vivaldi.Vivaldi", "net.imput.helium",
            ],
            .flag("--inprivate"): [
                "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev",
                "com.microsoft.edgemac.Canary",
            ],
            .perLink: [
                "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
                "app.zen-browser.zen", "one.ablaze.floorp", "io.gitlab.librewolf-community", "net.waterfox.waterfox",
            ],
        ]
        return Dictionary(uniqueKeysWithValues: flags.flatMap { way, ids in ids.map { ($0, way) } })
    }()

    /// The arguments of each call that opens `urls`.
    func arguments(for urls: [URL]) -> [[String]] {
        switch self {
        case let .flag(flag): [[flag] + urls.map(\.absoluteString)]
        case .perLink: urls.map { ["--private-window", $0.absoluteString] }
        }
    }
}

extension PrivateWindow: Hashable {}

public extension Target {
    /// Whether Browserdoor can open links in a private window of this target's browser.
    var opensPrivately: Bool {
        privateWindow != nil
    }

    internal var privateWindow: PrivateWindow? {
        TargetID(id).flatMap { PrivateWindow.byBundleId[$0.bundleId] }
    }

    /// Commands that open `urls` in a private window: always through `open -na`, whose second
    /// instance hands them to a running browser. Empty if the browser has no known way, so a link
    /// meant to be private never opens in a normal window. A Zen space gives Zen's private window,
    /// which has no spaces.
    internal func privateLaunchCommands(for urls: [URL]) -> [LaunchCommand] {
        let urls = URLPolicy.filter(urls)
        guard let privateWindow, !urls.isEmpty else { return [] }
        return privateWindow.arguments(for: urls).map { arguments in
            .run(executable: URL(fileURLWithPath: "/usr/bin/open"),
                 arguments: ["-na", appURL.path, "--args"] + kind.profileArguments + arguments)
        }
    }
}
