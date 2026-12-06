//! Errors and options of the core API.

use std::cell::Cell;

use base32_key::{
    Case, ErrorCode, GenerateOptions, Options, format_input, from_bytes, from_hex, generate_key, sign_key, suggest,
    to_bytes, to_bytes_length, to_hex, validate, verify_key, verify_key_with_tag,
};

#[test]
fn from_hex_input() {
    let o = Options::default();
    assert_eq!(from_hex("0xC0FFEE", &o).unwrap(), "222ET-3ZZGN");
    for bad in ["", "0x", "xyz", "c0ffée"] {
        let err = from_hex(bad, &o).unwrap_err();
        assert_eq!(err.code(), ErrorCode::InvalidHex, "{bad}");
        assert_ne!(err.message(), "");
    }
    assert_eq!(from_hex("c0ffee", &o.clone().case(Case::Auto)).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(from_hex("c0ffee", &o.clone().prefix("a-b")).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(from_hex("c0ffee", &o.clone().prefix("")).unwrap(), "222ET-3ZZGN");
}

#[test]
fn error_messages() {
    let o = Options::default();
    let err = to_hex("222ET-3ZZGX", &o).unwrap_err();
    assert_eq!(err.to_string(), "Invalid key: group 2 has a check digit that does not match");
    let err = to_hex("222EX-3ZZGN-2222", &o).unwrap_err();
    assert_eq!(err.to_string(), "Invalid key: groups 1, 3 have a check digit that does not match");
    let err = to_hex("222ET", &o.clone().groups(2)).unwrap_err();
    assert_eq!(err.to_string(), "Invalid key: expected 2 groups, got 1");
    assert_eq!(err.invalid_groups(), &[1]);
    let err = to_hex("222ET-3ZZGN", &o.clone().prefix("LC")).unwrap_err();
    assert_eq!(err.to_string(), "Invalid key: expected the prefix \"LC\"");
    let err = to_hex("222E!-3ZZGN", &o).unwrap_err();
    assert_eq!((err.code(), err.code().to_string()), (ErrorCode::InvalidCharacter, "INVALID_CHARACTER".into()));
}

#[test]
fn options_errors() {
    let o = Options::default();
    assert_eq!(validate("222ET", &o.clone().groups(0)).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(validate("222ET", &o.clone().ungrouped().groups(1)).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(to_hex("222ET-3ZZGN", &o.clone().groups(2)).unwrap(), "c0ffee");
    assert_eq!(suggest("222TE", &o, 0).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(suggest("XX-222TE-3ZZGN", &o.clone().prefix("LC"), 5).unwrap(), Vec::<String>::new());
    assert_eq!(format_input("x", &o.clone().prefix("a b")).unwrap_err().code(), ErrorCode::InvalidOptions);
}

#[test]
fn prefixes() {
    let o = Options::default().prefix("LC");
    assert_eq!(to_hex(" lc - 222et 3zzgn", &o.clone().normalize()).unwrap(), "c0ffee");
    assert_eq!(to_hex("lc-222ET-3ZZGN", &o).unwrap_err().code(), ErrorCode::InvalidPrefix);
    assert_eq!(format_input("l", &o).unwrap(), "L");
    assert_eq!(format_input("lc 222e", &o).unwrap(), "LC-222E");
}

#[test]
fn bytes() {
    let o = Options::default();
    assert_eq!(from_bytes(&[], false, &o).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(from_bytes(&[1], true, &o.clone().ungrouped()).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(to_bytes("22222", true, &o.clone().ungrouped()).unwrap_err().code(), ErrorCode::InvalidOptions);
    let key = from_bytes(&[0, 0, 7], true, &o).unwrap();
    assert_eq!(to_bytes(&key, true, &o).unwrap(), [0, 0, 7]);
    // Cut short, or with an extra group.
    let cut = key.rsplit_once('-').unwrap().0;
    assert_eq!(to_bytes(cut, true, &o).unwrap_err().code(), ErrorCode::InvalidLength);
    assert_eq!(to_bytes(&format!("{key}-22222"), true, &o).unwrap_err().code(), ErrorCode::InvalidLength);
    assert_eq!(to_bytes("222ET-3ZZGN", false, &o).unwrap(), [0xc0, 0xff, 0xee]);
    assert_eq!(to_bytes_length("222ET-3ZZGN", 5, &o).unwrap(), [0, 0, 0xc0, 0xff, 0xee]);
    assert_eq!(to_bytes_length("22222", 0, &o).unwrap(), Vec::<u8>::new());
    assert_eq!(to_bytes_length("222ET-3ZZGN", 2, &o).unwrap_err().code(), ErrorCode::InvalidLength);
}

#[test]
fn generate() {
    let key = generate_key(&GenerateOptions::default()).unwrap();
    assert_eq!(key.len(), 23);
    assert!(validate(&key, &Options::default()).unwrap().valid);

    let zeros = |buf: &mut [u8]| buf.fill(0);
    let g = GenerateOptions { random: Some(&zeros), groups: 2, ..Default::default() };
    assert_eq!(generate_key(&g).unwrap(), "22222-22222");
    let ungrouped = GenerateOptions { options: Options::default().ungrouped().lower(), ..g };
    assert_eq!(generate_key(&ungrouped).unwrap(), "aaaaaaaaa");

    let calls = Cell::new(0);
    let reject = |_: &str| {
        calls.set(calls.get() + 1);
        false
    };
    let g = GenerateOptions { filter: Some(&reject), max_attempts: 3, ..Default::default() };
    assert_eq!(generate_key(&g).unwrap_err().code(), ErrorCode::GenerationFailed);
    assert_eq!(calls.get(), 3);
    for bad in [
        GenerateOptions { groups: 0, ..Default::default() },
        GenerateOptions { max_attempts: 0, ..Default::default() },
        GenerateOptions { options: Options::default().case(Case::Auto), ..Default::default() },
    ] {
        assert_eq!(generate_key(&bad).unwrap_err().code(), ErrorCode::InvalidOptions);
    }
    let prefixed = GenerateOptions { options: Options::default().prefix("LC"), ..Default::default() };
    assert!(generate_key(&prefixed).unwrap().starts_with("LC-"));
}

#[test]
fn signed() {
    let o = Options::default();
    let key = sign_key(&[0, 0x2a], b"s3cret", &o.clone().lower()).unwrap();
    assert_eq!(verify_key(&key, b"s3cret", &o.clone().case(Case::Auto)).unwrap(), [0, 0x2a]);
    assert_eq!(sign_key(&[1], b"", &o).unwrap_err().code(), ErrorCode::InvalidOptions);
    assert_eq!(verify_key_with_tag(&key, b"s3cret", 3, &o).unwrap_err().code(), ErrorCode::InvalidOptions);
    let short = from_bytes(&[1, 2], true, &o).unwrap();
    assert_eq!(verify_key(&short, b"s3cret", &o).unwrap_err().code(), ErrorCode::InvalidSignature);
    let err = verify_key("222AF-22222-223CQ-C3JCL-3HCRX", b"s3cret", &o).unwrap_err();
    assert_eq!((err.code(), err.invalid_groups()), (ErrorCode::ChecksumMismatch, &[4][..]));
}

#[test]
fn suggestions() {
    let o = Options::default();
    assert_eq!(suggest("222ET-3ZZGN", &o, 5).unwrap(), Vec::<String>::new());
    assert_eq!(suggest("222TE-3ZZNG", &o, 5).unwrap(), ["222ET-3ZZGN"]);
    assert_eq!(suggest("222TE-3ZZNG", &o.clone().groups(3), 5).unwrap(), Vec::<String>::new());
    assert_eq!(suggest("aaa3n-b99qw", &o.clone().case(Case::Auto), 5).unwrap(), ["aaan3-b99qw"]);
}
