//! How a browser opens links in a private window from the command line (SPEC 4.4). Only browsers
//! it is known for: an unknown flag would be ignored and the link open in a normal window.

use crate::paths;
use crate::target::{LaunchCommand, Target, TargetKind};
use crate::url_policy;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PrivateWindow {
    /// `<flag> <url…>`
    Flag(&'static str),
    /// `--private-window <url>`, one call per URL: Firefox and its relatives take a single one.
    PerLink,
}

/// By the program's file name: `chrome.exe` is also Chromium's and Helium's.
fn private_window(exe: &str) -> Option<PrivateWindow> {
    match paths::file_name(exe).to_ascii_lowercase().as_str() {
        "chrome.exe" | "brave.exe" | "vivaldi.exe" => Some(PrivateWindow::Flag("--incognito")),
        "msedge.exe" => Some(PrivateWindow::Flag("--inprivate")),
        "firefox.exe" | "zen.exe" | "librewolf.exe" | "waterfox.exe" | "floorp.exe" => Some(PrivateWindow::PerLink),
        _ => None,
    }
}

impl Target {
    /// Whether Browserdoor can open links in a private window of this target's browser.
    pub fn opens_privately(&self) -> bool {
        private_window(self.exe()).is_some()
    }

    /// Commands that open `urls` in a private window. Empty if the browser has no known way, so a
    /// link meant to be private never opens in a normal window. A Zen space gives Zen's private
    /// window, which has no spaces.
    pub fn private_launch_commands(&self, urls: &[String]) -> Vec<LaunchCommand> {
        let urls = url_policy::filter(urls);
        let Some(way) = private_window(self.exe()).filter(|_| !urls.is_empty()) else { return vec![] };
        let calls = match way {
            PrivateWindow::Flag(flag) => vec![[vec![flag.to_string()], urls].concat()],
            PrivateWindow::PerLink => urls.into_iter().map(|u| vec!["--private-window".to_string(), u]).collect(),
        };
        let profile = self.kind.profile_arguments();
        calls
            .into_iter()
            .map(|args| LaunchCommand { exe: self.exe().to_string(), args: [profile.clone(), args].concat() })
            .collect()
    }
}

impl TargetKind {
    /// Arguments that name the browser profile, before any others.
    pub(crate) fn profile_arguments(&self) -> Vec<String> {
        match self {
            TargetKind::App { .. } => vec![],
            TargetKind::ChromiumProfile { profile_directory, .. } => {
                vec![format!("--profile-directory={profile_directory}")]
            }
            TargetKind::FirefoxProfile { profile, .. } => vec!["-profile".to_string(), profile.clone()],
            TargetKind::ZenSpace { profile, .. } => {
                profile.iter().flat_map(|p| ["--profile".to_string(), p.clone()]).collect()
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn target(kind: TargetKind) -> Target {
        Target { id: "t".into(), name: "T".into(), kind }
    }

    fn args(kind: TargetKind) -> Vec<Vec<String>> {
        let urls = ["https://a.com/".to_string(), "javascript:x".into(), "https://b.com/".into()];
        target(kind).private_launch_commands(&urls).into_iter().map(|c| c.args).collect()
    }

    #[test]
    fn each_family_gets_its_flag_and_profile() {
        let chromium = |exe: &str| TargetKind::ChromiumProfile { exe: exe.into(), profile_directory: "P 1".into() };
        assert_eq!(
            args(chromium(r"C:\Google\Chrome\Application\chrome.exe")),
            [["--profile-directory=P 1", "--incognito", "https://a.com/", "https://b.com/"]]
        );
        assert_eq!(args(chromium(r"C:\Edge\MSEdge.exe"))[0][1], "--inprivate");
        assert_eq!(
            args(TargetKind::FirefoxProfile { exe: r"C:\ff\firefox.exe".into(), profile: r"C:\p".into() }),
            [
                ["-profile", r"C:\p", "--private-window", "https://a.com/"],
                ["-profile", r"C:\p", "--private-window", "https://b.com/"]
            ]
        );
        let zen = TargetKind::ZenSpace {
            exe: r"C:\Zen\zen.exe".into(),
            uuid: "{u}".into(),
            profile: None,
            icon: None,
            color: None,
        };
        assert_eq!(args(zen)[0], ["--private-window", "https://a.com/"], "no space: private windows have none");
        assert_eq!(args(TargetKind::App { exe: r"C:\ff\firefox.exe".into() }).len(), 2);
    }

    #[test]
    fn a_browser_without_a_known_flag_opens_nothing() {
        for exe in [r"C:\Opera\opera.exe", r"C:\Perplexity\Comet\Application\comet.exe"] {
            assert!(!target(TargetKind::App { exe: exe.into() }).opens_privately());
            assert!(args(TargetKind::App { exe: exe.into() }).is_empty());
        }
    }
}
