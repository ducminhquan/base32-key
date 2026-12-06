//! Property tests: round trips, and decoding arbitrary input never panics.
//! Set `PROPTEST_CASES` to run more cases than the default 256.
#![allow(clippy::format_collect)]

use base32_key::template::{KeyTemplate, TemplateDefinition, TemplateField, Value, VerifyOptions};
use base32_key::{
    Case, Options, format_input, from_bytes, from_hex, suggest, to_bytes, to_bytes_length, to_hex, validate,
};
use proptest::prelude::*;

fn formats() -> impl Strategy<Value = Options> {
    (any::<bool>(), any::<bool>(), any::<bool>()).prop_map(|(grouped, checked, lower)| Options {
        grouped,
        checked,
        case: if lower { Case::Lower } else { Case::Upper },
        ..Options::default()
    })
}

/// Key-like text: alphabet characters, look-alikes, separators and noise.
fn keyish() -> impl Strategy<Value = String> {
    proptest::collection::vec(
        proptest::sample::select(
            "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdeqwxyz01OIl- éß\u{feff}".chars().collect::<Vec<_>>(),
        ),
        0..40,
    )
    .prop_map(|chars| chars.into_iter().collect())
}

fn groups(o: &Options) -> impl Strategy<Value = Option<usize>> + use<> {
    let grouped = o.grouped;
    proptest::sample::select(vec![None, Some(1), Some(2), Some(4)]).prop_map(move |g| g.filter(|_| grouped))
}

fn trimmed(hex: &str) -> String {
    let t = hex.trim_start_matches('0');
    if t.is_empty() { "0".into() } else { t.into() }
}

fn swapcase(s: &str) -> String {
    s.chars().map(|c| if c.is_ascii_uppercase() { c.to_ascii_lowercase() } else { c.to_ascii_uppercase() }).collect()
}

proptest! {

    #[test]
    fn bytes_round_trip(data in proptest::collection::vec(any::<u8>(), 1..64), o in formats()) {
        let key = from_bytes(&data, false, &o).unwrap();
        let hex: String = data.iter().map(|b| format!("{b:02x}")).collect();
        prop_assert_eq!(to_hex(&key, &o).unwrap(), trimmed(&hex));
        prop_assert!(validate(&key, &o).unwrap().valid);
        prop_assert_eq!(to_bytes_length(&key, data.len(), &o).unwrap(), data.clone());
        if o.grouped {
            let key = from_bytes(&data, true, &o).unwrap();
            prop_assert_eq!(to_bytes(&key, true, &o).unwrap(), data);
        }
    }

    #[test]
    fn hex_round_trip_and_normalize(hex in "[0-9a-f]{1,40}", o in formats()) {
        let key = from_hex(&hex, &o).unwrap();
        let messy = format!(" {} ", swapcase(&key).replace('-', " "));
        prop_assert_eq!(to_hex(&messy, &o.clone().normalize()).unwrap(), trimmed(&hex));
    }

    #[test]
    fn decode_never_panics((o, groups) in formats().prop_flat_map(|o| { let g = groups(&o); (Just(o), g) }),
                           key in keyish(), normalize in any::<bool>(), auto in any::<bool>()) {
        let o = Options { normalize, groups, case: if auto { Case::Auto } else { o.case }, ..o };
        let result = validate(&key, &o).unwrap();
        prop_assert_eq!(result.valid, result.code.is_none());
        prop_assert_eq!(to_hex(&key, &o).is_ok(), result.valid);
        if let Err(e) = to_hex(&key, &o) {
            // A wrong group count is reported as such, before other errors.
            prop_assert!(Some(e.code()) == result.code || e.code() == base32_key::ErrorCode::InvalidLength);
        }
        let _ = to_bytes(&key, o.grouped, &o);
    }

    #[test]
    fn format_and_suggest((o, groups) in formats().prop_flat_map(|o| { let g = groups(&o); (Just(o), g) }),
                          key in keyish()) {
        let o = Options { groups, ..o };
        let formatted = format_input(&key, &o).unwrap();
        prop_assert_eq!(format_input(&formatted, &o).unwrap(), formatted.clone());
        let suggestions = suggest(&key, &o, 5).unwrap();
        prop_assert!(suggestions.len() <= 5);
        if validate(&key, &o.clone().normalize()).unwrap().valid {
            prop_assert!(suggestions.is_empty());
        }
        for s in &suggestions {
            prop_assert!(validate(s, &o).unwrap().valid, "{}", s);
        }
    }

    #[test]
    fn templates_round_trip(id in any::<u8>(), n in 0u64..(1 << 40), flag in any::<bool>(), day in 0u32..65_536,
                            encrypt in any::<bool>(), tag in 4usize..=32, secret in proptest::collection::vec(any::<u8>(), 1..40)) {
        let template = KeyTemplate::new(TemplateDefinition {
            id,
            fields: vec![TemplateField::uint("n", 40), TemplateField::boolean("flag"), TemplateField::date("day")],
            encrypt,
            tag_bytes: Some(if encrypt && tag == 4 { 0 } else { tag }),
            ..Default::default()
        }).unwrap();
        let date = base32_key::template::Date::from_unix_days(18_262 + i64::from(day)).unwrap();
        let values = [("n", Value::Uint(n)), ("flag", Value::Bool(flag)), ("day", Value::Date(date))];
        let key = template.sign(values.clone(), &secret).unwrap();
        prop_assert_eq!(key.split('-').count(), template.groups());
        let got = template.verify(&key, &secret, &VerifyOptions::default()).unwrap();
        for (name, value) in values {
            prop_assert_eq!(&got[name], &value);
        }
    }
}
