//! The shared test vectors in ../test-vectors.json, the same file the npm
//! package and the Python and Go ports are tested against.
#![cfg(feature = "serde")]
#![allow(clippy::struct_field_names, clippy::too_many_lines)]

use std::collections::BTreeMap;
use std::path::Path;

use base32_key::template::{KeyTemplate, TemplateDefinition, Value, VerifyOptions};
use base32_key::{
    Case, ErrorCode, Options, format_input, from_bytes, from_hex, sign_key_with_tag, suggest, to_bytes, to_hex,
    validate, verify_key_with_tag,
};
use serde::Deserialize;

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
struct JsonOptions {
    case: Option<Case>,
    grouped: Option<bool>,
    checked: Option<bool>,
    prefix: Option<String>,
    groups: Option<usize>,
    limit: Option<usize>,
}

impl JsonOptions {
    fn options(&self) -> Options {
        Options {
            grouped: self.grouped.unwrap_or(true),
            checked: self.checked.unwrap_or(true),
            case: self.case.unwrap_or_default(),
            prefix: self.prefix.clone(),
            groups: self.groups,
            ..Options::default()
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Vectors {
    valid: Vec<Valid>,
    invalid: Vec<Invalid>,
    bytes: Vec<BytesVector>,
    signed: Vec<Signed>,
    prefixed: Vec<Prefixed>,
    normalized: Vec<Normalized>,
    invalid_prefixed: Vec<InvalidPrefixed>,
    invalid_signed: Vec<InvalidSigned>,
    group_count: Vec<GroupCount>,
    auto_case: Vec<AutoCase>,
    formatted: Vec<Formatted>,
    suggestions: Vec<Suggestions>,
    templates: Vec<Template>,
    invalid_templates: Vec<InvalidTemplate>,
}

#[derive(Deserialize)]
struct Valid {
    hex: String,
    upper: BTreeMap<String, String>,
    lower: BTreeMap<String, String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Invalid {
    key: String,
    code: String,
    invalid_groups: Vec<usize>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BytesVector {
    hex: String,
    with_length: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Signed {
    payload_hex: String,
    secret: String,
    tag_bytes: usize,
    key: String,
    #[serde(flatten)]
    options: JsonOptions,
}

#[derive(Deserialize)]
struct Prefixed {
    hex: String,
    prefix: String,
    key: String,
}

#[derive(Deserialize)]
struct Normalized {
    input: String,
    hex: String,
    #[serde(flatten)]
    options: JsonOptions,
}

#[derive(Deserialize)]
struct InvalidPrefixed {
    key: String,
    prefix: String,
    code: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct InvalidSigned {
    key: String,
    secret: String,
    tag_bytes: usize,
    code: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct GroupCount {
    key: String,
    groups: usize,
    valid: bool,
    invalid_groups: Vec<usize>,
    code: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AutoCase {
    key: String,
    hex: Option<String>,
    code: Option<String>,
    invalid_groups: Option<Vec<usize>>,
}

#[derive(Deserialize)]
struct Formatted {
    input: String,
    options: JsonOptions,
    output: String,
}

#[derive(Deserialize)]
struct Suggestions {
    input: String,
    options: JsonOptions,
    suggestions: Vec<String>,
}

#[derive(Deserialize)]
struct Template {
    definition: TemplateDefinition,
    secret: String,
    values: BTreeMap<String, Value>,
    key: String,
}

#[derive(Deserialize)]
struct InvalidTemplate {
    definition: TemplateDefinition,
    secret: String,
    key: String,
    today: Option<String>,
    code: String,
}

fn load() -> Option<Vectors> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../test-vectors.json");
    // The vectors live at the repository root, outside the published crate.
    let raw = std::fs::read_to_string(path).ok()?;
    Some(serde_json::from_str(&raw).expect("test-vectors.json parses"))
}

fn hex_bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn shared_vectors() {
    let Some(v) = load() else {
        eprintln!("../test-vectors.json not found; run the tests from a clone");
        return;
    };

    let modes = [
        ("grouped", Options::default()),
        ("ungrouped", Options::default().ungrouped()),
        ("groupedUnchecked", Options::default().unchecked()),
        ("ungroupedUnchecked", Options::default().ungrouped().unchecked()),
    ];
    for item in &v.valid {
        for (mode, options) in &modes {
            for (case, keys) in [(Case::Upper, &item.upper), (Case::Lower, &item.lower)] {
                let o = options.clone().case(case);
                let key = &keys[*mode];
                assert_eq!(&from_hex(&item.hex, &o).unwrap(), key, "from_hex {} {mode}", item.hex);
                assert_eq!(to_hex(key, &o).unwrap(), item.hex, "to_hex {key}");
                assert!(validate(key, &o).unwrap().valid, "validate {key}");
            }
        }
    }

    for item in &v.invalid {
        let err = to_hex(&item.key, &Options::default()).unwrap_err();
        assert_eq!(err.code().as_str(), item.code, "{}", item.key);
        assert_eq!(err.invalid_groups(), item.invalid_groups, "{}", item.key);
        let result = validate(&item.key, &Options::default()).unwrap();
        assert!(!result.valid);
        assert_eq!(result.invalid_groups, item.invalid_groups);
    }

    for item in &v.bytes {
        let data = hex_bytes(&item.hex);
        assert_eq!(from_bytes(&data, true, &Options::default()).unwrap(), item.with_length);
        assert_eq!(to_bytes(&item.with_length, true, &Options::default()).unwrap(), data);
    }

    for item in &v.signed {
        let o = item.options.options();
        let payload = hex_bytes(&item.payload_hex);
        let key = sign_key_with_tag(&payload, item.secret.as_bytes(), item.tag_bytes, &o).unwrap();
        assert_eq!(key, item.key);
        assert_eq!(verify_key_with_tag(&key, item.secret.as_bytes(), item.tag_bytes, &o).unwrap(), payload);
    }
    for item in &v.invalid_signed {
        let err =
            verify_key_with_tag(&item.key, item.secret.as_bytes(), item.tag_bytes, &Options::default()).unwrap_err();
        assert_eq!(err.code().as_str(), item.code);
    }

    for item in &v.prefixed {
        let o = Options::default().prefix(&item.prefix);
        assert_eq!(from_hex(&item.hex, &o).unwrap(), item.key);
        assert_eq!(to_hex(&item.key, &o).unwrap(), item.hex);
    }
    for item in &v.invalid_prefixed {
        let err = to_hex(&item.key, &Options::default().prefix(&item.prefix)).unwrap_err();
        assert_eq!(err.code().as_str(), item.code, "{}", item.key);
    }

    for item in &v.normalized {
        let o = item.options.options().normalize();
        assert_eq!(to_hex(&item.input, &o).unwrap(), item.hex, "{:?}", item.input);
    }

    for item in &v.group_count {
        let result = validate(&item.key, &Options::default().groups(item.groups)).unwrap();
        assert_eq!(result.valid, item.valid, "{}", item.key);
        assert_eq!(result.invalid_groups, item.invalid_groups, "{}", item.key);
        assert_eq!(result.code.map(ErrorCode::as_str), item.code.as_deref(), "{}", item.key);
    }

    for item in &v.auto_case {
        let o = Options::default().case(Case::Auto);
        match (&item.hex, to_hex(&item.key, &o)) {
            (Some(hex), Ok(got)) => assert_eq!(&got, hex),
            (None, Err(err)) => {
                assert_eq!(Some(err.code().as_str()), item.code.as_deref(), "{}", item.key);
                assert_eq!(Some(err.invalid_groups().to_vec()), item.invalid_groups, "{}", item.key);
            }
            (want, got) => panic!("{}: want {want:?}, got {got:?}", item.key),
        }
    }

    for item in &v.formatted {
        assert_eq!(format_input(&item.input, &item.options.options()).unwrap(), item.output, "{:?}", item.input);
    }

    for item in &v.suggestions {
        let limit = item.options.limit.unwrap_or(5);
        assert_eq!(suggest(&item.input, &item.options.options(), limit).unwrap(), item.suggestions, "{:?}", item.input);
    }

    for item in &v.templates {
        let template = KeyTemplate::new(item.definition.clone()).unwrap();
        assert_eq!(template.sign(&item.values, item.secret.as_bytes()).unwrap(), item.key);
        let values = template
            .verify(
                &item.key,
                item.secret.as_bytes(),
                &VerifyOptions { today: Some("2020-01-01".parse().unwrap()), strict: true },
            )
            .unwrap();
        let plain: BTreeMap<String, Value> = values
            .into_iter()
            .map(|(k, v)| (k, if let Value::Date(d) = v { Value::Text(d.to_string()) } else { v }))
            .collect();
        assert_eq!(plain, item.values, "{}", item.key);
    }

    for item in &v.invalid_templates {
        let template = KeyTemplate::new(item.definition.clone()).unwrap();
        let today = item.today.as_ref().map(|t| t.parse().unwrap());
        let err =
            template.verify(&item.key, item.secret.as_bytes(), &VerifyOptions { today, strict: false }).unwrap_err();
        assert_eq!(err.code().as_str(), item.code, "{}", item.key);
    }
}
