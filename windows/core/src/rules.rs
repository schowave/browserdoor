//! Which rule a link follows (SPEC 4.1). A rule names an app (the link's opener), a host (the
//! link's, exactly), or both. The most specific rule that fits wins: app and host, then app
//! alone, then host alone; of two equally specific ones, the first in the list.
//! `fixtures/rules/cases.json` pins the results; the macOS app reads it too.

use serde::{Deserialize, Serialize};

use crate::config::Rule;
use crate::{domain_rules, safe_links};

/// The app a link came from. On Windows the process that started the launch which brought the
/// link (its parent), by `.exe` path: an app that opens a link starts the default browser, so
/// Browserdoor's launch is its child.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Opener {
    /// App IDs that stand for the opener (on Windows its `.exe` path, see [`app_id`]); compared
    /// ignoring case.
    pub app_ids: Vec<String>,
    /// The name to show: the program's description, else its file name.
    pub name: String,
}

impl Opener {
    /// The opener running `exe`, shown as `name`. Its App IDs are the path without a version
    /// ([`app_id`]) and, if that differs, `exe` itself, so a rule for either fits.
    pub fn from_exe(exe: &str, name: String) -> Opener {
        let stable = app_id(exe);
        let mut app_ids = vec![stable.clone()];
        if stable != exe {
            app_ids.push(exe.to_string());
        }
        Opener { app_ids, name }
    }
}

/// The App ID a rule names a program by on Windows (SPEC 4.2): the path of its `.exe`, without the
/// version that apps which update themselves put in it, so a rule still fits after an update:
/// - Squirrel (Slack, Discord, GitHub Desktop): `…\slack\app-4.41.105\slack.exe` becomes
///   `…\slack\slack.exe`, the launcher that stays next to the versioned folders;
/// - a packaged app: `…\WindowsApps\MSTeams_25031.805.3440.5290_x64__8wekyb3d8bbwe\ms-teams.exe`
///   becomes `…\WindowsApps\MSTeams_8wekyb3d8bbwe\ms-teams.exe`, its package family.
///
/// Other paths stay as they are.
pub fn app_id(exe: &str) -> String {
    let mut parts: Vec<String> = exe.split(['\\', '/']).map(str::to_string).collect();
    let mut changed = false;
    if let Some(i) = parts.iter().position(|p| p.eq_ignore_ascii_case("WindowsApps"))
        && i + 2 < parts.len()
        && let Some(family) = package_family(&parts[i + 1])
    {
        parts[i + 1] = family;
        changed = true;
    }
    if parts.len() >= 3 && is_squirrel_version(&parts[parts.len() - 2]) {
        parts.remove(parts.len() - 2);
        changed = true;
    }
    if changed { parts.join("\\") } else { exe.to_string() }
}

/// `app-4.41.105` (also `app-1.2.3-beta1`): a version folder Squirrel installs into.
fn is_squirrel_version(folder: &str) -> bool {
    let b = folder.as_bytes();
    b.len() > 4 && b[..4].eq_ignore_ascii_case(b"app-") && b[4].is_ascii_digit()
}

/// `Name_PublisherId` from a package folder `Name_Version_Architecture_ResourceId_PublisherId`.
fn package_family(folder: &str) -> Option<String> {
    let fields: Vec<&str> = folder.split('_').collect();
    let [name, version, _, _, publisher] = fields[..] else { return None };
    let is_version = !version.is_empty() && version.bytes().all(|c| c.is_ascii_digit() || c == b'.');
    (is_version && !name.is_empty() && !publisher.is_empty()).then(|| format!("{name}_{publisher}"))
}

/// The target ID `rules` send `link` to when `opener` opened it, or None.
pub fn target_for<'a>(rules: &'a [Rule], link: &str, opener: Option<&Opener>) -> Option<&'a str> {
    rule_for(rules, link, opener).map(|rule| rule.target.as_str())
}

/// The host a new rule for `link` can name so that later links like it follow that rule
/// ("Always open … here" in the picker, SPEC 4.1). None if the link has no host name, or if a rule
/// for its opener fits, which would still win over one for the host alone.
pub fn host_for_new_rule(rules: &[Rule], link: &str, opener: Option<&Opener>) -> Option<String> {
    if rule_for(rules, link, opener).is_some_and(|rule| rule.app.is_some()) {
        return None;
    }
    domain_rules::host_of(&safe_links::destination(link))
}

/// A Safe Link counts as the link wrapped in it; a rule for its own host still fits, but of two
/// equally specific ones the rule for the wrapped link's host wins (SPEC 4.3).
fn rule_for<'a>(rules: &'a [Rule], link: &str, opener: Option<&Opener>) -> Option<&'a Rule> {
    let destination = domain_rules::host_of(&safe_links::destination(link));
    let own = if safe_links::is_wrapped(link) { domain_rules::host_of(link) } else { None };
    let apps: Vec<String> = opener.map(|o| o.app_ids.iter().map(|a| a.to_lowercase()).collect()).unwrap_or_default();
    let mut best: Option<(u8, &Rule)> = None;
    for rule in rules {
        let wrapped = rank(rule, destination.as_deref(), &apps).map(|r| r * 2 + 1);
        let direct = own.as_deref().and_then(|host| rank(rule, Some(host), &apps)).map(|r| r * 2);
        if let Some(rank) = wrapped.max(direct)
            && best.is_none_or(|(b, _)| rank > b)
        {
            best = Some((rank, rule));
        }
    }
    best.map(|(_, rule)| rule)
}

/// How specifically `rule` fits a link to `host` from one of `apps` (lowercase App IDs):
/// 3 app and host, 2 app alone, 1 host alone; None if it doesn't fit.
fn rank(rule: &Rule, host: Option<&str>, apps: &[String]) -> Option<u8> {
    if let Some(app) = &rule.app
        && !apps.contains(&app.to_lowercase())
    {
        return None;
    }
    match &rule.host {
        Some(rule_host) => {
            let host = host?;
            (domain_rules::normalize(rule_host).as_deref() == Some(host)).then_some(if rule.app.is_none() {
                1
            } else {
                3
            })
        }
        None => rule.app.as_ref().map(|_| 2),
    }
}

/// Whether `rule` can match a link at all: it names an app or a host, and its host (if any) is a
/// host name. A hand-written `*.example.com` can't, until it is edited.
pub fn can_match(rule: &Rule) -> bool {
    match &rule.host {
        Some(host) => domain_rules::normalize(host).is_some(),
        None => rule.app.is_some(),
    }
}

/// Whether `rule` is the one for `app` and `host` (None for any): the same app ignoring case, and
/// a host that stands for the same one, or neither has a host.
pub fn is_for(rule: &Rule, app: Option<&str>, host: Option<&str>) -> bool {
    if rule.app.as_ref().map(|a| a.to_lowercase()) != app.map(str::to_lowercase) {
        return false;
    }
    match (&rule.host, host) {
        (None, None) => true,
        (Some(own), Some(host)) => {
            let normalized = domain_rules::normalize(host);
            normalized.is_some() && domain_rules::normalize(own) == normalized
        }
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(app: Option<&str>, host: Option<&str>, target: &str) -> Rule {
        Rule { app: app.map(str::to_string), host: host.map(str::to_string), target: target.to_string() }
    }

    fn opener(ids: &[&str]) -> Opener {
        Opener { app_ids: ids.iter().map(|s| s.to_string()).collect(), name: "x".into() }
    }

    const VAULT: &str = r"C:\Program Files\Vault\Vault.exe";

    #[test]
    fn the_most_specific_rule_wins() {
        let rules = [
            rule(None, Some("login.example.com"), "a"),
            rule(Some(VAULT), None, "b"),
            rule(Some(&VAULT.to_uppercase()), Some("Login.Example.com."), "c"),
        ];
        let vault = opener(&[VAULT]);
        assert_eq!(target_for(&rules, "https://login.example.com/x", Some(&vault)), Some("c"));
        assert_eq!(target_for(&rules, "https://other.example.com/", Some(&vault)), Some("b"));
        assert_eq!(target_for(&rules, "https://login.example.com/x", Some(&opener(&["chat.exe"]))), Some("a"));
        assert_eq!(target_for(&rules, "https://login.example.com/x", None), Some("a"));
        assert_eq!(target_for(&rules, "https://other.example.com/", None), None);
    }

    #[test]
    fn app_ids_leave_out_the_version_of_apps_that_update_themselves() {
        let slack = r"C:\Users\a\AppData\Local\slack\app-4.41.105\slack.exe";
        assert_eq!(app_id(slack), r"C:\Users\a\AppData\Local\slack\slack.exe");
        assert_eq!(
            app_id(r"C:\Users\a\AppData\Local\Discord\App-1.0.9187-beta1\Discord.exe"),
            r"C:\Users\a\AppData\Local\Discord\Discord.exe"
        );
        assert_eq!(
            app_id(r"C:\Program Files\WindowsApps\MSTeams_25031.805.3440.5290_x64__8wekyb3d8bbwe\ms-teams.exe"),
            r"C:\Program Files\WindowsApps\MSTeams_8wekyb3d8bbwe\ms-teams.exe"
        );
        for unchanged in [
            VAULT,
            r"C:\Users\a\AppData\Local\1Password\app\8\1Password.exe",
            r"C:\Tools\app-store\app.exe",
            r"C:\Program Files\WindowsApps\Not_A_Package\x.exe",
            r"C:\Program Files\WindowsApps\Name_1.0_x64__pub",
            "app-1.0",
        ] {
            assert_eq!(app_id(unchanged), unchanged);
        }
    }

    #[test]
    fn an_opener_from_a_versioned_path_fits_rules_for_either_path() {
        let exe = r"C:\Users\a\AppData\Local\slack\app-4.41.106\slack.exe";
        let slack = Opener::from_exe(exe, "Slack".into());
        assert_eq!(slack.app_ids, [r"C:\Users\a\AppData\Local\slack\slack.exe", exe]);
        let rules = [rule(Some(r"c:\users\a\appdata\local\slack\slack.exe"), None, "a")];
        assert_eq!(target_for(&rules, "https://x.com/", Some(&slack)), Some("a"));
        assert_eq!(Opener::from_exe(VAULT, "Vault".into()).app_ids, [VAULT]);
    }

    #[test]
    fn rules_that_can_match_and_rules_for_the_same_app_and_host() {
        assert!(can_match(&rule(Some(VAULT), None, "a")));
        assert!(!can_match(&rule(None, None, "a")));
        assert!(!can_match(&rule(Some(VAULT), Some("*.example.com"), "a")));
        let r = rule(Some(VAULT), Some("VPN.Example.com."), "a");
        assert!(is_for(&r, Some(&VAULT.to_lowercase()), Some("vpn.example.com")));
        assert!(!is_for(&r, None, Some("vpn.example.com")));
        assert!(!is_for(&r, Some(VAULT), None));
        assert!(is_for(&rule(None, None, "a"), None, None));
    }
}
