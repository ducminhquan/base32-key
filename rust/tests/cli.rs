//! The base32-key command line tool.
#![cfg(feature = "cli")]

use std::io::Write;
use std::process::{Command, Stdio};

const KEY: &str = "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ";
const SET: [&str; 6] = ["--set", "campaign=12", "--set", "expires=2026-12-31", "--set", "amount=50000"];

fn run_with(stdin: Option<&str>, secret: Option<&str>, args: &[&str]) -> (i32, String, String) {
    let mut command = Command::new(env!("CARGO_BIN_EXE_base32-key"));
    command.args(args).env_remove("BASE32_KEY_SECRET").stdout(Stdio::piped()).stderr(Stdio::piped());
    if let Some(secret) = secret {
        command.env("BASE32_KEY_SECRET", secret);
    }
    command.stdin(Stdio::piped());
    let mut child = command.spawn().unwrap();
    let mut input = child.stdin.take().unwrap();
    input.write_all(stdin.unwrap_or_default().as_bytes()).unwrap();
    drop(input);
    let out = child.wait_with_output().unwrap();
    (out.status.code().unwrap(), String::from_utf8(out.stdout).unwrap(), String::from_utf8(out.stderr).unwrap())
}

fn run(args: &[&str]) -> (i32, String, String) {
    run_with(None, Some("s3cret"), args)
}

#[test]
fn encode_decode() {
    assert_eq!(run(&["encode", "c0ffee"]), (0, "222ET-3ZZGN\n".into(), String::new()));
    assert_eq!(run(&["encode", "--lower", "c0ffee"]).1, "aaan3-b99qw\n");
    assert_eq!(run(&["decode", "--case", "auto", "--upper-hex", "aaan3-b99qw"]).1, "C0FFEE\n");
    assert_eq!(run(&["decode", "--case=auto", "aaan3-b99qw"]).1, "c0ffee\n");
    assert_eq!(run_with(Some("222et 3zzgn\n\n"), None, &["decode", "--normalize"]).1, "c0ffee\n");
    let (code, _, err) = run(&["decode", "222ET-3ZZGX"]);
    assert_eq!(code, 1);
    assert!(err.contains("group 2"), "{err}");
}

#[test]
fn json() {
    let (code, out, _) = run(&["decode", "--json", "222ET-3ZZGN", "222ET-3ZZGX"]);
    let lines: Vec<serde_json::Value> = out.lines().map(|l| serde_json::from_str(l).unwrap()).collect();
    assert_eq!(code, 1);
    assert_eq!(lines[0]["hex"], "c0ffee");
    assert_eq!(lines[1]["code"], "CHECKSUM_MISMATCH");
    let (code, out, _) = run(&["encode", "--json", "zz"]);
    assert_eq!(code, 1);
    assert!(out.contains("INVALID_HEX"));
}

#[test]
fn validate() {
    assert_eq!(run(&["validate", "222et3zzgn"]), (0, "222et3zzgn: valid\n".into(), String::new()));
    let (code, out, _) = run(&["validate", "--strict", "222et3zzgn"]);
    assert_eq!(code, 1);
    assert!(out.contains("invalid (INVALID_CHARACTER) in group 1"), "{out}");
    assert_eq!(run(&["validate", "--groups", "2", "222ET"]).1, "222ET: invalid (INVALID_LENGTH) in group 2\n");
    assert!(run(&["validate", "--groups", "3", "222ET"]).1.contains("in groups 2, 3"));
    assert!(run(&["validate", "--json", "222ET-3ZZGX"]).1.contains(r#""invalidGroups":[1]"#));
}

#[test]
fn generate() {
    let (code, out, _) = run(&["generate", "--count", "3", "--groups", "2"]);
    let keys: Vec<&str> = out.lines().collect();
    assert_eq!((code, keys.len(), keys[0].len()), (0, 3, 11));
    assert_eq!(run(&["generate", "--case", "auto"]).0, 2);
    assert_eq!(run(&["generate", "--count", "0"]).0, 2);
    assert_eq!(run(&["generate", "--prefix", "x"]).0, 2);
}

#[test]
fn files() {
    let dir = std::env::temp_dir().join(format!("base32-key-cli-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let input = dir.join("in.bin");
    let output = dir.join("out.bin");
    std::fs::write(&input, [0u8, 0, 1, 2, 255]).unwrap();
    let (code, key, _) = run(&["encode", "--file", input.to_str().unwrap()]);
    assert_eq!(code, 0);
    let (code, out, _) = run(&["decode", "--file", output.to_str().unwrap(), key.trim()]);
    assert_eq!((code, out.starts_with("5 bytes written")), (0, true));
    assert_eq!(std::fs::read(&output).unwrap(), [0, 0, 1, 2, 255]);
    assert_eq!(run(&["decode", "--file", output.to_str().unwrap(), "a", "b"]).0, 2);
    assert_eq!(run(&["decode", "--file", output.to_str().unwrap(), "22222-2222X"]).0, 1);
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn usage() {
    for (args, code) in [
        (vec![], 2),
        (vec!["bogus"], 2),
        (vec!["help"], 0),
        (vec!["--version"], 0),
        (vec!["decode", "-h"], 0),
        (vec!["sign", "--help"], 0),
        (vec!["decode", "--case", "title", "x"], 2),
        (vec!["decode", "--groups"], 2),
        (vec!["decode", "--groups", "x", "222ET"], 2),
    ] {
        assert_eq!(run(&args).0, code, "{args:?}");
    }
    assert_eq!(run(&["version"]).1, format!("{}\n", env!("CARGO_PKG_VERSION")));
    assert!(run(&["decode", "--help"]).1.contains("--normalize"));
}

#[test]
fn sign() {
    let mut args = vec!["sign", "--preset", "voucher", "--prefix", "LC"];
    args.extend(SET);
    args.extend(["--set", "serial=1"]);
    assert_eq!(run(&args), (0, format!("{KEY}\n"), String::new()));

    let mut args = vec!["sign", "--preset", "voucher"];
    args.extend(SET);
    args.extend(["--serial-from", "1", "--count", "3", "--csv"]);
    let (_, out, _) = run(&args);
    assert_eq!(
        out.lines().collect::<Vec<_>>(),
        [
            "key,campaign,expires,amount,serial",
            "262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ,12,2026-12-31,50000,1",
            "262EC-39Y2M-2EJ2F-22J2X-WSEZZ-SZ2BD,12,2026-12-31,50000,2",
            "262EC-39Y2M-2EJ2F-22S23-EQST9-CCSB8,12,2026-12-31,50000,3",
        ]
    );

    let mut args = vec!["sign", "--preset", "voucher", "--json"];
    args.extend(SET);
    args.extend(["--set", "serial=1"]);
    let (_, out, _) = run(&args);
    let value: serde_json::Value = serde_json::from_str(out.trim()).unwrap();
    assert_eq!(value["values"]["expires"], "2026-12-31");
    assert_eq!(value["values"]["amount"], 50000);
}

#[test]
fn template_file_and_bool() {
    let dir = std::env::temp_dir().join(format!("base32-key-tpl-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("t.json");
    std::fs::write(
        &file,
        r#"{"id":5,"fields":[{"name":"on","type":"bool"},{"name":"note","type":"enum","values":["a,b","c"]}]}"#,
    )
    .unwrap();
    let path = file.to_str().unwrap();
    let (code, out, _) = run(&["sign", "--template", path, "--set", "on=true", "--set", "note=a,b", "--csv"]);
    assert_eq!(code, 0);
    let row = out.lines().nth(1).unwrap();
    assert!(row.ends_with(",true,\"a,b\""), "{row}");
    let key = row.split(',').next().unwrap();
    assert_eq!(run(&["verify", "--template", path, key]).1, format!("{key}: valid on=true note=a,b\n"));
    assert_eq!(run(&["sign", "--template", path, "--set", "on=yes", "--set", "note=c"]).0, 2);
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn verify() {
    let args = ["verify", "--preset", "voucher", "--prefix", "LC", "--today", "2026-12-01", KEY];
    assert_eq!(run(&args).1, format!("{KEY}: valid campaign=12 expires=2026-12-31 amount=50000 serial=1\n"));
    let (code, _, err) = run(&["verify", "--preset", "voucher", "--prefix", "LC", "--today", "2027-01-01", KEY]);
    assert_eq!(code, 1);
    assert!(err.contains("expired on 2026-12-31"), "{err}");
    let (code, out, _) =
        run_with(None, Some("wrong"), &["verify", "--json", "--preset", "voucher", "--prefix", "LC", KEY]);
    assert_eq!(code, 1);
    assert!(out.contains("INVALID_SIGNATURE"));
    let (code, out, _) = run_with(
        Some(&format!("{KEY}\n")),
        Some("s3cret"),
        &["verify", "--json", "--preset", "voucher", "--prefix", "LC", "--today", "2026-01-01"],
    );
    assert_eq!(code, 0);
    assert!(out.contains(r#""amount":50000"#));
}

#[test]
fn template_usage_errors() {
    for (secret, args) in [
        (Some("s3cret"), vec!["sign"]),
        (Some("s3cret"), vec!["sign", "--preset", "voucher", "--template", "x.json"]),
        (Some("s3cret"), vec!["sign", "--preset", "gift"]),
        (Some("s3cret"), vec!["sign", "--preset", "voucher", "--template", "missing.json"]),
        (None, vec!["sign", "--preset", "voucher"]),
        (Some(""), vec!["verify", "--preset", "voucher", KEY]),
        (Some("s3cret"), vec!["sign", "--preset", "voucher", "--set", "nope"]),
        (Some("s3cret"), vec!["sign", "--preset", "voucher", "--set", "colour=1"]),
        (Some("s3cret"), vec!["sign", "--preset", "voucher", "--count", "2"]),
        (Some("s3cret"), vec!["sign", "--preset", "voucher", "--serial-from", "-1"]),
        (Some("s3cret"), vec!["sign", "--preset", "voucher", "--set", "campaign=x"]),
        (Some("s3cret"), vec!["verify", "--preset", "voucher", "--today", "soon", KEY]),
    ] {
        assert_eq!(run_with(None, secret, &args).0, 2, "{args:?}");
    }
}
