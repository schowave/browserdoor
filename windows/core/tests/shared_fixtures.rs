//! The fixtures in `fixtures/` are shared with the Swift tests, so both apps read Zen's files
//! and match domain rules the same way. `fixtures/zen/zen-sessions.jsonlz4` was written by a
//! real Zen (contract test).

use std::collections::BTreeMap;
use std::path::PathBuf;

use browserdoor_core::families::{ZenSpace, zen_spaces_from_session_file};
use browserdoor_core::{CatalogState, Config, Target, TargetKind, domain_rules, zen_routing};
use serde::Deserialize;

fn fixture(name: &str) -> Vec<u8> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures").join(name);
    std::fs::read(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

#[test]
fn reads_the_session_file_zen_wrote() {
    let spaces = zen_spaces_from_session_file(&fixture("zen/zen-sessions.jsonlz4")).unwrap();
    let expected: Vec<serde_json::Value> = serde_json::from_slice(&fixture("zen/spaces.json")).unwrap();
    let actual: Vec<serde_json::Value> = spaces.iter().map(|s: &ZenSpace| serde_json::to_value(s).unwrap()).collect();
    assert_eq!(actual, expected);
}

/// `fixtures/zen/routing.json`: a case's `file` as the bytes of zen-space-routing.jsonlz4.
fn routing_file(value: &serde_json::Value) -> Option<Vec<u8>> {
    match value {
        serde_json::Value::Null => None,
        serde_json::Value::String(s) if s == "corrupt" => Some(b"not mozLz4".to_vec()),
        other => Some(browserdoor_core::mozlz4::compress(&serde_json::to_vec(other).unwrap())),
    }
}

#[test]
fn tells_little_zen_as_macos_does() {
    let cases: serde_json::Value = serde_json::from_slice(&fixture("zen/routing.json")).unwrap();
    let cases = cases["littleZen"].as_array().unwrap();
    assert!(!cases.is_empty());
    for case in cases {
        let version = case["version"].as_str().unwrap();
        let file = routing_file(&case["file"]);
        assert_eq!(
            zen_routing::opens_in_little_zen(Some(version), file.as_deref()),
            case["littleZen"].as_bool().unwrap(),
            "{version} {}",
            case["file"]
        );
    }
}

#[test]
fn turns_little_zen_off_as_macos_does() {
    let cases: serde_json::Value = serde_json::from_slice(&fixture("zen/routing.json")).unwrap();
    let cases = cases["set"].as_array().unwrap();
    assert!(!cases.is_empty());
    for case in cases {
        let result = zen_routing::setting_most_recent_space(routing_file(&case["file"]).as_deref()).ok();
        match &case["result"] {
            serde_json::Value::Null => assert!(result.is_none(), "{}", case["file"]),
            expected => {
                let written = browserdoor_core::mozlz4::decompress(&result.unwrap()).unwrap();
                let written: serde_json::Value = serde_json::from_slice(&written).unwrap();
                assert_eq!(&written, expected, "{}", case["file"]);
            }
        }
    }
}

#[derive(Deserialize)]
struct DomainRuleCases {
    normalize: Vec<NormalizeCase>,
    #[serde(rename = "match")]
    matches: Vec<MatchCase>,
}

#[derive(Deserialize)]
struct NormalizeCase {
    input: String,
    host: Option<String>,
}

#[derive(Deserialize)]
struct MatchCase {
    rules: BTreeMap<String, String>,
    links: Vec<String>,
    target: Option<String>,
}

fn domain_rule_cases() -> DomainRuleCases {
    serde_json::from_slice(&fixture("domain-rules/cases.json")).unwrap()
}

/// Input that the URL standard (this app's parser) and Foundation (the macOS app's) read
/// differently stays out of the fixture: backslashes, more than two slashes after the scheme (so a
/// typed `//host`), percent-encoded hosts, invalid `xn--` labels, leading or trailing hyphens and
/// underscores, tabs and newlines, ports above 65535.
#[test]
fn normalizes_domain_rule_hosts_as_macos_does() {
    for case in domain_rule_cases().normalize {
        let host = domain_rules::normalize(&case.input);
        assert_eq!(host, case.host, "{:?}", case.input);
        if let Some(host) = host {
            assert_eq!(domain_rules::normalize(&host).as_ref(), Some(&host), "normalizing {host} again");
        }
    }
}

#[test]
fn matches_domain_rules_as_macos_does() {
    let targets: Vec<Target> = ["a", "b"]
        .iter()
        .map(|id| Target {
            id: id.to_string(),
            name: id.to_uppercase(),
            kind: TargetKind::App { exe: format!("{id}.exe") },
        })
        .collect();
    for case in domain_rule_cases().matches {
        let config = Config { domain_rules: Some(case.rules.clone()), ..Default::default() };
        let state = CatalogState::new(config, targets.clone(), false);
        let target = state.direct_target(&case.links).map(|t| t.id.clone());
        assert_eq!(target, case.target, "{:?} {:?}", case.rules, case.links);
    }
}
