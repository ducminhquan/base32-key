//! Key templates beyond the shared vectors.

use std::collections::{BTreeMap, HashSet};

use base32_key::template::{
    Date, KeyTemplate, TemplateDefinition, TemplateField, Value, VerifyOptions, presets, verify_key_templates,
};
use base32_key::{Case, ErrorCode};

const KEY: &str = "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ";

fn values() -> Vec<(&'static str, Value)> {
    vec![("campaign", 12.into()), ("expires", "2026-12-31".into()), ("amount", 50_000.into()), ("serial", 1.into())]
}

fn on(date: &str) -> VerifyOptions {
    VerifyOptions { today: Some(date.parse().unwrap()), strict: false }
}

fn voucher() -> KeyTemplate {
    KeyTemplate::new(presets::voucher().prefix("LC")).unwrap()
}

#[test]
fn round_trip_and_dates() {
    let voucher = voucher();
    let mut with_date = values();
    with_date[1].1 = Date::new(2026, 12, 31).unwrap().into();
    assert_eq!(voucher.sign(with_date, b"s3cret").unwrap(), KEY);
    let typed = KEY.to_lowercase().replace('-', " ");
    let got = voucher.verify(&typed, b"s3cret", &on("2026-12-31")).unwrap();
    assert_eq!(got["expires"], Value::Date(Date::new(2026, 12, 31).unwrap()));
    assert_eq!(got["campaign"], Value::Uint(12));
    assert_eq!(voucher.groups(), 6);
    assert_eq!(voucher.verify(KEY, b"s3cret", &on("2027-01-01")).unwrap_err().code(), ErrorCode::Expired);
    let strict = VerifyOptions { strict: true, ..on("2026-01-01") };
    assert_eq!(voucher.verify(&typed, b"s3cret", &strict).unwrap_err().code(), ErrorCode::InvalidPrefix);
}

#[test]
fn default_today() {
    let far = KeyTemplate::new(presets::activation()).unwrap();
    let key =
        far.sign([("product", Value::from(1)), ("expires", "2199-01-01".into()), ("serial", 2.into())], b"k").unwrap();
    assert_eq!(far.verify(&key, b"k", &VerifyOptions::default()).unwrap()["serial"], Value::Uint(2));
    let old =
        far.sign([("product", Value::from(1)), ("expires", "2020-01-02".into()), ("serial", 2.into())], b"k").unwrap();
    assert_eq!(far.verify(&old, b"k", &VerifyOptions::default()).unwrap_err().code(), ErrorCode::Expired);
}

#[test]
fn encrypted_serials_look_unrelated() {
    let order = KeyTemplate::new(
        TemplateDefinition { id: 9, fields: vec![TemplateField::uint("order", 40)], ..Default::default() }
            .encrypt(true)
            .tag_bytes(0),
    )
    .unwrap();
    let keys: Vec<String> = (0..200u64).map(|n| order.sign([("order", Value::Uint(n))], b"s").unwrap()).collect();
    assert!(keys.iter().map(|k| &k[..5]).collect::<HashSet<_>>().len() > 150);
    for (n, key) in keys.iter().enumerate() {
        assert_eq!(order.verify(key, b"s", &VerifyOptions::default()).unwrap()["order"], Value::Uint(n as u64));
    }
}

#[test]
fn verify_errors() {
    let voucher = voucher();
    for (bad, code) in [("XX-262EC", ErrorCode::InvalidPrefix), ("LC-262EC", ErrorCode::InvalidLength)] {
        assert_eq!(voucher.verify(bad, b"s3cret", &VerifyOptions::default()).unwrap_err().code(), code);
    }
    assert_eq!(voucher.verify(KEY, b"", &VerifyOptions::default()).unwrap_err().code(), ErrorCode::InvalidOptions);
    let tiers = KeyTemplate::new(TemplateDefinition {
        id: 3,
        fields: vec![TemplateField::enumeration("tier", &["a", "b", "c"])],
        tag_bytes: Some(4),
        ..Default::default()
    })
    .unwrap();
    // An enum index past the list: sign the raw index with a 2-bit uint.
    let raw = KeyTemplate::new(TemplateDefinition {
        id: 3,
        fields: vec![TemplateField::uint("tier", 2)],
        tag_bytes: Some(4),
        ..Default::default()
    })
    .unwrap();
    let key = raw.sign([("tier", Value::Uint(3))], b"s").unwrap();
    assert_eq!(tiers.verify(&key, b"s", &VerifyOptions::default()).unwrap_err().code(), ErrorCode::UnknownTemplate);
}

#[test]
fn several_templates() {
    let voucher = voucher();
    let templates = [
        KeyTemplate::new(presets::member()).unwrap(),
        KeyTemplate::new(presets::activation().prefix("LC")).unwrap(),
        voucher.clone(),
    ];
    let (found, got) = verify_key_templates(&templates, KEY, b"s3cret", &on("2026-01-01")).unwrap();
    assert_eq!(found.definition().id, 1);
    assert_eq!(got["amount"], Value::Uint(50_000));
    let err = verify_key_templates(&templates, KEY, b"wrong", &on("2026-01-01")).unwrap_err();
    assert_eq!(err.code(), ErrorCode::InvalidSignature);
    let err = verify_key_templates(&templates[..1], KEY, b"s3cret", &on("2026-01-01")).unwrap_err();
    assert_eq!(err.code(), ErrorCode::UnknownTemplate);
    let err = verify_key_templates(&templates, "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURH!", b"s", &on("2026-01-01"))
        .unwrap_err();
    assert_eq!(err.code(), ErrorCode::InvalidCharacter);
}

#[test]
fn sign_errors() {
    let voucher = voucher();
    let with = |name: &str, value: Value| {
        let mut v: BTreeMap<String, Value> = values().into_iter().map(|(k, v)| (k.to_owned(), v)).collect();
        v.insert(name.to_owned(), value);
        v
    };
    let mut missing: BTreeMap<String, Value> = with("amount", 1000.into());
    missing.remove("serial");
    for bad in [
        with("extra", 1.into()),
        missing,
        with("amount", 50_001.into()),
        with("amount", (-1000).into()),
        with("amount", true.into()),
        with("expires", "2019-12-31".into()),
        with("expires", "2026-02-30".into()),
        with("expires", 5.into()),
    ] {
        assert_eq!(voucher.sign(&bad, b"s3cret").unwrap_err().code(), ErrorCode::InvalidOptions, "{bad:?}");
    }
    let twice = [("serial", Value::Uint(1)), ("serial", Value::Uint(2))];
    assert!(voucher.sign(twice, b"s3cret").is_err());
    let flags = KeyTemplate::new(TemplateDefinition {
        id: 4,
        fields: vec![TemplateField::boolean("on"), TemplateField::enumeration("color", &["red", "blue"])],
        ..Default::default()
    })
    .unwrap();
    assert!(flags.sign([("on", Value::from(1)), ("color", "red".into())], b"s").is_err());
    assert!(flags.sign([("on", Value::from(true)), ("color", "green".into())], b"s").is_err());
    let key = flags.sign([("on", Value::from(true)), ("color", "blue".into())], b"s").unwrap();
    let got = flags.verify(&key, b"s", &VerifyOptions::default()).unwrap();
    assert_eq!((got["on"].clone(), got["color"].clone()), (Value::Bool(true), Value::from("blue")));
}

#[test]
fn definition_errors() {
    let base = TemplateDefinition { id: 1, fields: vec![TemplateField::uint("n", 8)], ..Default::default() };
    let field = |f: TemplateField| TemplateDefinition { fields: vec![f], ..base.clone() };
    let bad = [
        base.clone().tag_bytes(0),
        base.clone().tag_bytes(3),
        base.clone().tag_bytes(33),
        base.clone().case(Case::Auto),
        base.clone().prefix("a-b"),
        TemplateDefinition { fields: vec![], ..base.clone() },
        field(TemplateField::uint("1n", 8)),
        field(TemplateField::uint("n", 49)),
        field(TemplateField::uint("n", 0)),
        field(TemplateField { bits: None, ..TemplateField::uint("n", 8) }),
        field(TemplateField::uint("n", 8).unit(0)),
        field(TemplateField::date("n").bits(7)),
        field(TemplateField::enumeration("n", &["a"])),
        field(TemplateField::enumeration("n", &["a", "a"])),
        field(TemplateField::enumeration("n", &["a", ""])),
        TemplateDefinition { fields: vec![TemplateField::boolean("n"), TemplateField::boolean("n")], ..base.clone() },
        TemplateDefinition { expires: Some("n".into()), ..base.clone() },
        TemplateDefinition { fields: (0..6).map(|i| TemplateField::uint(&format!("n{i}"), 48)).collect(), ..base },
    ];
    for definition in bad {
        let err = KeyTemplate::new(definition.clone()).unwrap_err();
        assert_eq!(err.code(), ErrorCode::InvalidOptions, "{definition:?}");
    }
}

#[test]
fn presets_and_dates() {
    assert_eq!(KeyTemplate::new(presets::activation()).unwrap().groups(), 6);
    let member = KeyTemplate::new(presets::member().tag_bytes(8).encrypt(true)).unwrap();
    assert_eq!(member.groups(), 6);
    let key = member.sign([("member", Value::from(42)), ("tier", "platinum".into())], b"s").unwrap();
    let got = member.verify(&key, b"s", &VerifyOptions::default()).unwrap();
    assert_eq!(got["tier"], Value::from("platinum"));
    for name in presets::NAMES {
        assert!(presets::by_name(name).is_some());
    }
    assert!(presets::by_name("nope").is_none());

    for bad in ["2026-2-01", "2026-02-30", "0000-01-01", "nope", "2026-01-01x"] {
        assert!(bad.parse::<Date>().is_err(), "{bad}");
    }
    assert_eq!(Date::new(2024, 2, 29).unwrap().to_string(), "2024-02-29");
    assert!(Date::new(2023, 2, 29).is_none());
    assert_eq!(Date::new(1970, 1, 1).unwrap().unix_days(), 0);
    for days in [-719_162, -1, 0, 18_262, 2_932_896] {
        assert_eq!(Date::from_unix_days(days).unwrap().unix_days(), days);
    }
    assert!(Date::from_unix_days(2_932_897).is_none());
    let today = Date::today_utc();
    assert!(today.year() >= 2026 && (1..=12).contains(&today.month()) && today.day() >= 1);
}

#[cfg(feature = "serde")]
#[test]
fn json_definitions() {
    let json = r#"{"id":1,"fields":[{"name":"campaign","type":"uint","bits":12},{"name":"expires","type":"date"},
        {"name":"amount","type":"uint","bits":16,"unit":1000},{"name":"serial","type":"uint","bits":20}],
        "expires":"expires","prefix":"LC"}"#;
    let definition: TemplateDefinition = serde_json::from_str(json).unwrap();
    assert_eq!(definition, presets::voucher().prefix("LC"));
    let back = serde_json::to_string(&definition).unwrap();
    assert_eq!(serde_json::from_str::<TemplateDefinition>(&back).unwrap(), definition);
    let v: Value = serde_json::from_str("\"2026-12-31\"").unwrap();
    assert_eq!(v, Value::from("2026-12-31"));
    assert_eq!(serde_json::to_string(&Value::Date("2026-12-31".parse().unwrap())).unwrap(), "\"2026-12-31\"");
    assert!(serde_json::from_str::<TemplateDefinition>(r#"{"id":256,"fields":[]}"#).is_err());
}
