//! The user's configuration, `%APPDATA%\Browserdoor\config.json`. Same keys as on macOS
//! (SPEC 5); target IDs carry Windows App IDs, so a file is only meaningful on its computer.

use std::collections::{BTreeMap, HashMap};
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::target::Target;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TargetOverride {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hotkey: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ZenConfig {
    #[serde(rename = "profilePath", skip_serializing_if = "Option::is_none")]
    pub profile_path: Option<String>,
}

/// A rule (SPEC 4.1): links from an app, to a host, or both, open in a target without the picker.
/// `app` is an App ID (on Windows the opener's `.exe` path); `host` is kept as written and
/// normalized only for matching ([`crate::domain_rules::normalize`]). A rule with neither
/// matches nothing.
#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Rule {
    /// An empty `app` written by hand counts as none, as in the settings.
    #[serde(default, deserialize_with = "empty_as_none", skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub host: Option<String>,
    pub target: String,
}

fn empty_as_none<'de, D: serde::Deserializer<'de>>(deserializer: D) -> Result<Option<String>, D::Error> {
    Ok(Option::<String>::deserialize(deserializer)?.filter(|app| !app.is_empty()))
}

/// Every field is optional; unknown fields are ignored.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Config {
    #[serde(rename = "defaultTarget", skip_serializing_if = "Option::is_none")]
    pub default_target: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub order: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hidden: Option<Vec<String>>,
    /// Paths of `.exe` files to offer as targets too.
    #[serde(rename = "extraApps", skip_serializing_if = "Option::is_none")]
    pub extra_apps: Option<Vec<String>>,
    /// A BTreeMap so the file's keys stay sorted (stable diffs).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub targets: Option<BTreeMap<String, TargetOverride>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub zen: Option<ZenConfig>,
    /// The rules, in the order the file has them. Up to Windows 0.2.0 the file had `domainRules`
    /// instead; [`Config::decode`] turns them into rules ([`migrating_domain_rules`]).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rules: Option<Vec<Rule>>,
}

/// What Windows 0.2.0 (and macOS 0.9.0–0.10.2) wrote and later versions only read.
#[derive(Deserialize)]
struct LegacyRules {
    #[serde(rename = "domainRules")]
    domain_rules: Option<BTreeMap<String, String>>,
}

/// The copy of `rules` that a save writes as `domainRules` for versions before `rules` (Windows
/// 0.2.0): those drop `rules` when they save, and would lose every rule. The rules without an
/// app, host as written → target; of rules for the same host only the first, which is the one
/// that wins. None without such rules. To be removed (issue #18).
pub fn domain_rules_for_older_versions(rules: &[Rule]) -> Option<BTreeMap<String, String>> {
    let mut hosts = std::collections::HashSet::new();
    let mut copy = BTreeMap::new();
    for rule in rules.iter().filter(|r| r.app.is_none()) {
        if let Some(host) = &rule.host
            && hosts.insert(crate::domain_rules::normalize(host).unwrap_or_else(|| host.clone()))
        {
            copy.insert(host.clone(), rule.target.clone());
        }
    }
    (!copy.is_empty()).then_some(copy)
}

/// The `domainRules` of 0.2.0 as rules: one per key, host as written, in the order 0.2.0 read them
/// (sorted by UTF-8 bytes, as the map is), so of two keys for the same host the first still wins.
pub fn migrating_domain_rules(domain_rules: &BTreeMap<String, String>) -> Vec<Rule> {
    domain_rules
        .iter()
        .map(|(host, target)| Rule { app: None, host: Some(host.clone()), target: target.clone() })
        .collect()
}

#[derive(Debug)]
pub enum ConfigError {
    Io(std::io::Error),
    Json(serde_json::Error),
}

impl std::fmt::Display for ConfigError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ConfigError::Io(e) => write!(f, "{e}"),
            ConfigError::Json(e) => write!(f, "{e}"),
        }
    }
}

impl Config {
    /// Missing file → empty config. Malformed file → error, so the user gets told.
    pub fn load(path: &Path) -> Result<Config, ConfigError> {
        match std::fs::read(path) {
            Ok(data) => Config::decode(&data).map_err(ConfigError::Json),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Config::default()),
            Err(e) => Err(ConfigError::Io(e)),
        }
    }

    /// The config in `data`. A file without `rules` but with the `domainRules` of 0.2.0 gets those
    /// as rules; saving then writes `rules` (and a copy for older versions, see [`Config::save`]). With both, `rules` wins, so a rule removed since
    /// doesn't come back. Malformed `domainRules` make the file unreadable, as they did in 0.2.0.
    pub fn decode(data: &[u8]) -> Result<Config, serde_json::Error> {
        let mut config: Config = serde_json::from_slice(data)?;
        if config.rules.is_none()
            && let Some(domain_rules) = serde_json::from_slice::<LegacyRules>(data)?.domain_rules
        {
            config.rules = Some(migrating_domain_rules(&domain_rules));
        }
        Ok(config)
    }

    /// Pretty, key-sorted JSON (as on macOS), written atomically, with
    /// [`domain_rules_for_older_versions`] as `domainRules`.
    pub fn save(&self, path: &Path) -> Result<(), ConfigError> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).map_err(ConfigError::Io)?;
        }
        let mut value = serde_json::to_value(self).map_err(ConfigError::Json)?;
        if let (Some(copy), Some(object)) =
            (domain_rules_for_older_versions(self.rules.as_deref().unwrap_or_default()), value.as_object_mut())
        {
            object.insert("domainRules".into(), serde_json::to_value(copy).map_err(ConfigError::Json)?);
        }
        let mut text = serde_json::to_string_pretty(&sorted(value)).map_err(ConfigError::Json)?;
        text.push('\n');
        let tmp = path.with_extension("json.tmp");
        std::fs::write(&tmp, text).map_err(ConfigError::Io)?;
        std::fs::rename(&tmp, path).map_err(ConfigError::Io)
    }

    /// A label that differs from the detected name, or None.
    pub fn custom_label(label: Option<&str>, detected: &str) -> Option<String> {
        label.filter(|l| !l.is_empty() && *l != detected).map(str::to_string)
    }

    /// A single-character hotkey, lowercased, or None.
    pub fn custom_hotkey(hotkey: Option<&str>) -> Option<char> {
        let h = hotkey?;
        let mut chars = h.chars();
        let c = chars.next()?;
        if chars.next().is_some() {
            return None;
        }
        c.to_lowercase().next()
    }

    /// `discovered` in config order: listed IDs first, the rest in discovery order.
    pub fn ordered(&self, discovered: &[Target]) -> Vec<Target> {
        let mut rank: HashMap<&str, usize> = HashMap::new();
        for (i, id) in self.order.iter().flatten().enumerate() {
            rank.entry(id.as_str()).or_insert(i);
        }
        let mut indexed: Vec<(usize, &Target)> = discovered.iter().enumerate().collect();
        indexed.sort_by(|(ia, a), (ib, b)| match (rank.get(a.id.as_str()), rank.get(b.id.as_str())) {
            (Some(ra), Some(rb)) => ra.cmp(rb),
            (Some(_), None) => std::cmp::Ordering::Less,
            (None, Some(_)) => std::cmp::Ordering::Greater,
            (None, None) => ia.cmp(ib),
        });
        indexed.into_iter().map(|(_, t)| t.clone()).collect()
    }
}

/// serde_json keeps struct field order; the file has sorted keys everywhere.
fn sorted(value: serde_json::Value) -> serde_json::Value {
    match value {
        serde_json::Value::Object(map) => {
            let sorted: BTreeMap<String, serde_json::Value> = map.into_iter().map(|(k, v)| (k, sorted(v))).collect();
            serde_json::Value::Object(sorted.into_iter().collect())
        }
        serde_json::Value::Array(items) => serde_json::Value::Array(items.into_iter().map(sorted).collect()),
        other => other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_macos_shaped_file_and_ignores_unknown_fields() {
        let json = r#"{"defaultTarget":"zen:{a}","order":["zen:{a}"],"hidden":["app:X"],"extraApps":["C:\\x.exe"],
            "targets":{"zen:{a}":{"label":"David","hotkey":"d"}},"zen":{"profilePath":null},"future":1,
            "domainRules":{"vpn.example.com":"zen:{a}"}}"#;
        let c = Config::decode(json.as_bytes()).unwrap();
        assert_eq!(c.default_target.as_deref(), Some("zen:{a}"));
        assert_eq!(c.targets.unwrap()["zen:{a}"].hotkey.as_deref(), Some("d"));
        assert_eq!(c.zen, Some(ZenConfig { profile_path: None }));
        assert_eq!(c.rules, Some(vec![rule(None, Some("vpn.example.com"), "zen:{a}")]));
    }

    fn rule(app: Option<&str>, host: Option<&str>, target: &str) -> Rule {
        Rule { app: app.map(str::to_string), host: host.map(str::to_string), target: target.to_string() }
    }

    #[test]
    fn rules_are_optional_and_must_be_a_list_of_rules_with_targets() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("config.json");
        Config { default_target: Some("a".into()), ..Default::default() }.save(&path).unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        assert!(!text.contains("rules") && !text.contains("domainRules"));
        for json in [r#"{"domainRules":{"a.com":5}}"#, r#"{"rules":{"a.com":"x"}}"#, r#"{"rules":[{"host":"a.com"}]}"#]
        {
            std::fs::write(&path, json).unwrap();
            assert!(Config::load(&path).is_err(), "{json}");
        }
    }

    #[test]
    fn domain_rules_are_read_as_rules_and_saved_as_rules_with_a_copy_for_older_versions() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("config.json");
        std::fs::write(&path, r#"{"domainRules":{"vpn.example.com":"a","VPN.example.com":"b"}}"#).unwrap();
        let mut c = Config::load(&path).unwrap();
        assert_eq!(
            c.rules,
            Some(vec![rule(None, Some("VPN.example.com"), "b"), rule(None, Some("vpn.example.com"), "a")])
        );
        c.rules.as_mut().unwrap().push(rule(Some(r"C:\Vault\vault.exe"), None, "a"));
        c.save(&path).unwrap();
        // 0.2.0 reads the copy: the first rule for the host, the one that wins; not the app's rule.
        let saved: serde_json::Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
        assert_eq!(saved["domainRules"], serde_json::json!({ "VPN.example.com": "b" }));
        assert_eq!(Config::load(&path).unwrap(), c);
        // With both keys, rules win.
        std::fs::write(&path, r#"{"rules":[],"domainRules":{"vpn.example.com":"a"}}"#).unwrap();
        assert_eq!(Config::load(&path).unwrap().rules, Some(vec![]));
    }

    #[test]
    fn saves_sorted_and_loads_back() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("sub").join("config.json");
        assert_eq!(Config::load(&path).unwrap(), Config::default());
        let mut targets = BTreeMap::new();
        targets.insert("b".into(), TargetOverride { label: Some("B".into()), hotkey: None });
        targets.insert("a".into(), TargetOverride { label: None, hotkey: Some("x".into()) });
        let c = Config { default_target: Some("a".into()), targets: Some(targets), ..Default::default() };
        c.save(&path).unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        assert!(text.find("\"defaultTarget\"").unwrap() < text.find("\"targets\"").unwrap());
        assert!(text.find("\"a\"").unwrap() < text.find("\"b\"").unwrap());
        assert_eq!(Config::load(&path).unwrap(), c);
        std::fs::write(&path, "{ nope").unwrap();
        assert!(Config::load(&path).is_err());
    }

    #[test]
    fn hotkeys_and_labels() {
        assert_eq!(Config::custom_hotkey(Some("D")), Some('d'));
        assert_eq!(Config::custom_hotkey(Some("dd")), None);
        assert_eq!(Config::custom_hotkey(Some("")), None);
        assert_eq!(Config::custom_label(Some("Chrome"), "Chrome"), None);
        assert_eq!(Config::custom_label(Some(""), "Chrome"), None);
        assert_eq!(Config::custom_label(Some("Work"), "Chrome").as_deref(), Some("Work"));
    }
}
