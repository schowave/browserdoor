//! Which rule a link follows (SPEC 4.1). A rule names an app (the link's opener), a host (the
//! link's, exactly), or both. The most specific rule that fits wins: app and host, then app
//! alone, then host alone; of two equally specific ones, the first in the list.
//! `fixtures/rules/cases.json` pins the results; the macOS app reads it too.

use serde::{Deserialize, Serialize};

use crate::config::Rule;
use crate::domain_rules;

/// The app a link came from. On Windows the process that started the launch which brought the
/// link (its parent), by `.exe` path: an app that opens a link starts the default browser, so
/// Browserdoor's launch is its child.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Opener {
    /// App IDs that stand for the opener (on Windows its `.exe` path); compared ignoring case.
    pub app_ids: Vec<String>,
    /// The name to show: the program's description, else its file name.
    pub name: String,
}

/// The target ID `rules` send `link` to when `opener` opened it, or None.
pub fn target_for<'a>(rules: &'a [Rule], link: &str, opener: Option<&Opener>) -> Option<&'a str> {
    let host = domain_rules::host_of(link);
    let apps: Vec<String> = opener.map(|o| o.app_ids.iter().map(|a| a.to_lowercase()).collect()).unwrap_or_default();
    let mut best: Option<(u8, &str)> = None;
    for rule in rules {
        if let Some(rank) = rank(rule, host.as_deref(), &apps)
            && best.is_none_or(|(b, _)| rank > b)
        {
            best = Some((rank, rule.target.as_str()));
        }
    }
    best.map(|(_, target)| target)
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
