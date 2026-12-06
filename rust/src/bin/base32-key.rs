//! The `base32-key` command line tool, with the same commands as the npm
//! package's CLI.
//!
//! ```sh
//! cargo install base32-key --features cli
//! base32-key encode c0ffee                # 222ET-3ZZGN
//! base32-key decode --normalize "222et 3zzgn"
//! BASE32_KEY_SECRET=... base32-key sign --preset voucher --set campaign=12 \
//!   --set expires=2026-12-31 --set amount=50000 --serial-from 1 --count 1000 --csv
//! ```

use std::collections::{BTreeMap, HashMap};
use std::io::{self, BufRead, IsTerminal, Write};
use std::process::ExitCode;

use base32_key::template::{
    Date, FieldType, KeyTemplate, TemplateDefinition, Value, VerifyOptions, presets, verify_key_templates,
};
use base32_key::{
    Case, Error, ErrorCode, GenerateOptions, Options, VERSION, from_bytes, from_hex, generate_key, to_bytes, to_hex,
    validate,
};
use serde_json::{Map, Value as Json, json};

const SECRET_ENV: &str = "BASE32_KEY_SECRET";

const USAGE: &str = "\
Usage: base32-key <command> [options] [values...]

Encode, decode, validate and generate Base32 keys.

Commands:
  encode <hex...>     Encode hex strings as keys
  decode <key...>     Decode keys to hex strings
  validate <key...>   Check keys; exit code 1 if any is invalid
  generate            Generate random keys
  sign                Make keys from a key template (vouchers, ...)
  verify <key...>     Check template keys and print their values

Options:
  -h, --help          Show help (also after a command)
  -v, --version       Print the version

Values are read from standard input, one per line, when none are given.
sign and verify read the secret from the BASE32_KEY_SECRET environment variable.";

const COMMON_HELP: &str = "\
  --case <upper|lower|auto>  Alphabet: upper (default), lower, or auto when decoding
  --lower                    Same as --case lower
  --ungrouped                Keys are not split into groups
  --unchecked                Keys have no check digits
  --json                     Print one JSON object per value";

const TEMPLATE_HELP: &str = "\
  --template <file>          Key template definition (JSON)
  --preset <name>            A ready-made template: voucher, activation, member
  --prefix <prefix>          Override the template's prefix
  --json                     Print one JSON object per key";

fn command_help(command: &str) -> String {
    let (args, extra) = match command {
        "encode" => ("[hex...]", "  --file <path>              Encode the bytes of a file, keeping its length\n"),
        "decode" => (
            "[key...]",
            "  --groups <n>               The key must have exactly n groups\n  \
             --normalize                Ignore whitespace, case and hyphen placement\n  \
             --upper-hex                Print uppercase hex\n  \
             --file <path>              Write the bytes of one --file key to this path\n",
        ),
        "validate" => (
            "[key...]",
            "  --groups <n>               The key must have exactly n groups\n  \
             --strict                   Check the key exactly as typed\n",
        ),
        "generate" => (
            "",
            "  --groups <n>               Groups per key (default 4)\n  \
             --count <n>                Number of keys (default 1)\n",
        ),
        "sign" => (
            "",
            "  --set <name=value>         A field value (repeat for each field)\n  \
             --count <n>                Number of keys (default 1)\n  \
             --serial-from <n>          Number the keys from n in --serial-field\n  \
             --serial-field <name>      Field that --serial-from fills (default serial)\n  \
             --csv                      Print CSV with a header: key and fields\n",
        ),
        _ => ("[key...]", "  --today <YYYY-MM-DD>       Date for the expiry check (default: UTC today)\n"),
    };
    let common = if matches!(command, "sign" | "verify") { TEMPLATE_HELP } else { COMMON_HELP };
    let mut text = format!("Usage: base32-key {command} [options] {args}\n\nOptions:\n{extra}{common}\n");
    if command != "generate" && command != "sign" {
        text.push_str("\nValues are read from standard input, one per line, when none are given.\n");
    }
    if matches!(command, "sign" | "verify") {
        text.push_str("The signing secret is read from the BASE32_KEY_SECRET environment variable.\n");
    }
    text
}

/// What the command line tool reads and writes; replaced in tests.
struct Io<'a> {
    stdin: &'a mut dyn BufRead,
    stdin_is_terminal: bool,
    stdout: &'a mut dyn Write,
    stderr: &'a mut dyn Write,
    env: &'a dyn Fn(&str) -> Option<String>,
}

/// A usage error: exit code 2.
struct Usage(String);

impl From<Error> for Usage {
    fn from(e: Error) -> Usage {
        Usage(e.to_string())
    }
}

impl From<io::Error> for Usage {
    fn from(e: io::Error) -> Usage {
        Usage(e.to_string())
    }
}

#[derive(Default)]
struct Args {
    flags: Vec<String>,
    options: HashMap<String, Vec<String>>,
    values: Vec<String>,
}

impl Args {
    fn flag(&self, name: &str) -> bool {
        self.flags.iter().any(|f| f == name)
    }

    fn get(&self, name: &str) -> Option<&str> {
        self.options.get(name).and_then(|v| v.last()).map(String::as_str)
    }

    fn all(&self, name: &str) -> &[String] {
        self.options.get(name).map_or(&[], Vec::as_slice)
    }

    fn positive(&self, name: &str, default: usize) -> Result<usize, Usage> {
        match self.get(name) {
            None => Ok(default),
            Some(raw) => match raw.parse::<usize>() {
                Ok(n) if n > 0 => Ok(n),
                _ => Err(Usage(format!("--{name} must be a positive integer, got {raw:?}"))),
            },
        }
    }
}

/// Parse `--flag`, `--option value` and `--option=value` (one dash works
/// too), with values anywhere and `--` ending the options.
fn parse_args(args: &[String], flags: &[&str], options: &[&str]) -> Result<Args, Usage> {
    let mut out = Args::default();
    let mut rest = args.iter();
    while let Some(arg) = rest.next() {
        if arg == "--" {
            out.values.extend(rest.cloned());
            break;
        }
        let Some(name) = arg.strip_prefix("--").or_else(|| arg.strip_prefix('-')).filter(|n| !n.is_empty()) else {
            out.values.push(arg.clone());
            continue;
        };
        let (name, inline) = match name.split_once('=') {
            Some((n, v)) => (n, Some(v.to_owned())),
            None => (name, None),
        };
        if flags.contains(&name) && inline.is_none() {
            out.flags.push(name.to_owned());
        } else if options.contains(&name) {
            let value = match inline {
                Some(v) => v,
                None => rest.next().cloned().ok_or_else(|| Usage(format!("--{name} needs a value")))?,
            };
            out.options.entry(name.to_owned()).or_default().push(value);
        } else {
            return Err(Usage(format!("unknown option {arg}")));
        }
    }
    Ok(out)
}

impl Io<'_> {
    fn values(&mut self, given: &[String]) -> Result<Vec<String>, Usage> {
        if !given.is_empty() {
            return Ok(given.to_vec());
        }
        if self.stdin_is_terminal {
            return Err(Usage("no values given".to_owned()));
        }
        let mut text = String::new();
        self.stdin.read_to_string(&mut text)?;
        Ok(text.lines().map(str::trim).filter(|l| !l.is_empty()).map(str::to_owned).collect())
    }

    fn line(&mut self, text: &str) {
        let _ = writeln!(self.stdout, "{text}");
    }

    fn error_line(&mut self, text: &str) {
        let _ = writeln!(self.stderr, "{text}");
    }

    fn run(&mut self, argv: &[String]) -> u8 {
        let Some((command, rest)) = argv.split_first() else {
            self.error_line(USAGE);
            return 2;
        };
        match command.as_str() {
            "-h" | "--help" | "help" => {
                self.line(USAGE);
                return 0;
            }
            "-v" | "--version" | "version" => {
                self.line(VERSION);
                return 0;
            }
            "encode" | "decode" | "validate" | "generate" | "sign" | "verify" => {}
            other => {
                self.error_line(&format!("base32-key: error: unknown command {other:?}\n\n{USAGE}"));
                return 2;
            }
        }
        if rest.iter().any(|a| a == "-h" || a == "--help") {
            self.line(&command_help(command));
            return 0;
        }
        let result = match command.as_str() {
            "sign" => self.sign(rest),
            "verify" => self.verify(rest),
            _ => self.basic(command, rest),
        };
        match result {
            Ok(failed) => u8::from(failed),
            Err(Usage(message)) => {
                self.error_line(&format!("base32-key: error: {message}"));
                2
            }
        }
    }

    fn emit(&mut self, json_out: bool, text: &str, data: Map<String, Json>) {
        if json_out {
            self.line(&Json::Object(data).to_string());
        } else {
            self.line(text);
        }
    }

    /// Run `f` on every value; returns whether any failed.
    fn each(
        &mut self,
        json_out: bool,
        values: &[String],
        mut f: impl FnMut(&str) -> Result<(String, Map<String, Json>, bool), Error>,
    ) -> bool {
        let mut failed = false;
        for value in values {
            match f(value) {
                Ok((text, fields, bad)) => {
                    failed |= bad;
                    let mut data = Map::new();
                    data.insert("input".into(), json!(value));
                    data.extend(fields);
                    self.emit(json_out, &text, data);
                }
                Err(e) => {
                    failed = true;
                    if json_out {
                        let code = (e.code() != ErrorCode::InvalidOptions).then(|| e.code().as_str());
                        self.line(&json!({"input": value, "error": e.to_string(), "code": code}).to_string());
                    } else {
                        self.error_line(&format!("{value}: {e}"));
                    }
                }
            }
        }
        failed
    }

    #[allow(clippy::too_many_lines)]
    fn basic(&mut self, command: &str, raw_args: &[String]) -> Result<bool, Usage> {
        let mut flags = vec!["lower", "ungrouped", "unchecked", "json"];
        let mut options = vec!["case"];
        match command {
            "encode" => options.push("file"),
            "decode" => {
                flags.extend(["normalize", "upper-hex"]);
                options.extend(["groups", "file"]);
            }
            "validate" => {
                flags.push("strict");
                options.push("groups");
            }
            _ => options.extend(["groups", "count"]),
        }
        let args = parse_args(raw_args, &flags, &options)?;
        let case = match args.get("case") {
            Some("lower") => Case::Lower,
            Some("auto") => Case::Auto,
            None if args.flag("lower") => Case::Lower,
            Some("upper") | None => Case::Upper,
            Some(other) => return Err(Usage(format!("--case must be upper, lower or auto, got {other:?}"))),
        };
        let mut o =
            Options { grouped: !args.flag("ungrouped"), checked: !args.flag("unchecked"), case, ..Options::default() };
        if case == Case::Auto && matches!(command, "encode" | "generate") {
            return Err(Usage("--case auto only applies when decoding".to_owned()));
        }
        let json_out = args.flag("json");
        if command == "generate" {
            if !args.values.is_empty() {
                return Err(Usage(format!("generate takes no values, got {:?}", args.values[0])));
            }
            let g = GenerateOptions { options: o, groups: args.positive("groups", 4)?, ..GenerateOptions::default() };
            for _ in 0..args.positive("count", 1)? {
                let key = generate_key(&g)?;
                let mut data = Map::new();
                data.insert("key".into(), json!(key));
                self.emit(json_out, &key, data);
            }
            return Ok(false);
        }
        if command != "encode" {
            o.groups = args.get("groups").map(|_| args.positive("groups", 0)).transpose()?;
        }
        let file = args.get("file").map(str::to_owned);
        match command {
            "encode" => {
                if let Some(path) = file {
                    let data = std::fs::read(&path).map_err(|e| Usage(format!("{path}: {e}")))?;
                    let key = from_bytes(&data, true, &o)?;
                    let mut fields = Map::new();
                    fields.insert("file".into(), json!(path));
                    fields.insert("bytes".into(), json!(data.len()));
                    fields.insert("key".into(), json!(key));
                    self.emit(json_out, &key, fields);
                    return Ok(false);
                }
                let values = self.values(&args.values)?;
                Ok(self.each(json_out, &values, |hex| {
                    let key = from_hex(hex, &o)?;
                    Ok((key.clone(), Map::from_iter([("key".into(), json!(key))]), false))
                }))
            }
            "decode" => {
                o.normalize = args.flag("normalize");
                let values = self.values(&args.values)?;
                if let Some(path) = file {
                    let [key] = values.as_slice() else {
                        return Err(Usage("--file takes exactly one key".to_owned()));
                    };
                    let data = match to_bytes(key, true, &o) {
                        Ok(data) => data,
                        Err(e) if e.code() == ErrorCode::InvalidOptions => return Err(e.into()),
                        Err(e) => {
                            self.error_line(&e.to_string());
                            return Ok(true);
                        }
                    };
                    std::fs::write(&path, &data).map_err(|e| Usage(format!("{path}: {e}")))?;
                    let mut fields = Map::new();
                    fields.insert("input".into(), json!(key));
                    fields.insert("file".into(), json!(path));
                    fields.insert("bytes".into(), json!(data.len()));
                    self.emit(json_out, &format!("{} bytes written to {path}", data.len()), fields);
                    return Ok(false);
                }
                let upper_hex = args.flag("upper-hex");
                Ok(self.each(json_out, &values, |key| {
                    let mut hex = to_hex(key, &o)?;
                    if upper_hex {
                        hex = hex.to_uppercase();
                    }
                    Ok((hex.clone(), Map::from_iter([("hex".into(), json!(hex))]), false))
                }))
            }
            _ => {
                o.normalize = !args.flag("strict");
                let values = self.values(&args.values)?;
                Ok(self.each(json_out, &values, |key| {
                    let result = validate(key, &o)?;
                    let mut data = Map::new();
                    data.insert("valid".into(), json!(result.valid));
                    data.insert("invalidGroups".into(), json!(result.invalid_groups));
                    let Some(code) = result.code else {
                        return Ok((format!("{key}: valid"), data, false));
                    };
                    data.insert("code".into(), json!(code.as_str()));
                    let noun = if result.invalid_groups.len() == 1 { "group" } else { "groups" };
                    let list: Vec<String> = result.invalid_groups.iter().map(|i| (i + 1).to_string()).collect();
                    Ok((format!("{key}: invalid ({code}) in {noun} {}", list.join(", ")), data, true))
                }))
            }
        }
    }

    fn template(&self, args: &Args) -> Result<(KeyTemplate, Vec<u8>), Usage> {
        let mut definition: TemplateDefinition = match (args.get("template"), args.get("preset")) {
            (Some(_), Some(_)) => return Err(Usage("use --template or --preset, not both".to_owned())),
            (Some(path), None) => {
                let raw = std::fs::read_to_string(path).map_err(|e| Usage(format!("{path}: {e}")))?;
                serde_json::from_str(&raw).map_err(|e| Usage(format!("{path}: {e}")))?
            }
            (None, Some(name)) => presets::by_name(name)
                .ok_or_else(|| Usage(format!("--preset must be {}, got {name:?}", presets::NAMES.join(", "))))?,
            (None, None) => return Err(Usage("sign and verify need --template or --preset".to_owned())),
        };
        if let Some(prefix) = args.get("prefix") {
            definition.prefix = Some(prefix.to_owned());
        }
        let template = KeyTemplate::new(definition)?;
        let secret = (self.env)(SECRET_ENV)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| Usage(format!("set the signing secret in the {SECRET_ENV} environment variable")))?;
        Ok((template, secret.into_bytes()))
    }

    fn sign(&mut self, raw_args: &[String]) -> Result<bool, Usage> {
        let args = parse_args(
            raw_args,
            &["json", "csv"],
            &["template", "preset", "prefix", "set", "count", "serial-from", "serial-field"],
        )?;
        if let Some(value) = args.values.first() {
            return Err(Usage(format!("sign takes no values, got {value:?}")));
        }
        let (template, secret) = self.template(&args)?;
        let fields = &template.definition().fields;
        let mut base: BTreeMap<String, Value> = BTreeMap::new();
        for assignment in args.all("set") {
            let Some((name, raw)) = assignment.split_once('=').filter(|(n, _)| !n.is_empty()) else {
                return Err(Usage(format!("--set takes name=value, got {assignment}")));
            };
            let field = fields.iter().find(|f| f.name == name).ok_or_else(|| Usage(format!("unknown field {name}")))?;
            let value = match field.kind {
                FieldType::Uint => raw.parse::<u64>().map_or_else(|_| Value::from(raw), Value::Uint),
                FieldType::Bool if raw == "true" || raw == "false" => Value::Bool(raw == "true"),
                _ => Value::from(raw),
            };
            base.insert(name.to_owned(), value);
        }
        let count = args.positive("count", 1)?;
        let serial_from = match args.get("serial-from") {
            None => None,
            Some(raw) => Some(
                raw.parse::<u64>()
                    .map_err(|_| Usage(format!("--serial-from must be a non-negative integer, got {raw:?}")))?,
            ),
        };
        if count > 1 && serial_from.is_none() {
            return Err(Usage("--count needs --serial-from, so that every key is different".to_owned()));
        }
        let serial_field = args.get("serial-field").unwrap_or("serial");
        let names: Vec<&str> = fields.iter().map(|f| f.name.as_str()).collect();
        let csv = args.flag("csv");
        if csv {
            self.line(&csv_row(std::iter::once("key").chain(names.iter().copied())));
        }
        for i in 0..count {
            let mut row = base.clone();
            if let Some(start) = serial_from {
                row.insert(serial_field.to_owned(), Value::Uint(start + i as u64));
            }
            let key = template.sign(&row, &secret)?;
            if csv {
                let cells: Vec<String> =
                    names.iter().map(|n| row.get(*n).map(ToString::to_string).unwrap_or_default()).collect();
                self.line(&csv_row(std::iter::once(key.as_str()).chain(cells.iter().map(String::as_str))));
            } else {
                let values: Map<String, Json> =
                    names.iter().filter_map(|n| row.get(*n).map(|v| ((*n).to_owned(), to_json(v)))).collect();
                let mut data = Map::new();
                data.insert("key".into(), json!(key));
                data.insert("values".into(), Json::Object(values));
                self.emit(args.flag("json"), &key, data);
            }
        }
        Ok(false)
    }

    fn verify(&mut self, raw_args: &[String]) -> Result<bool, Usage> {
        let args = parse_args(raw_args, &["json"], &["template", "preset", "prefix", "today"])?;
        let (template, secret) = self.template(&args)?;
        let today = args
            .get("today")
            .map(|raw| {
                raw.parse::<Date>().map_err(|_| Usage(format!("--today must be a date \"YYYY-MM-DD\", got {raw:?}")))
            })
            .transpose()?;
        let options = VerifyOptions { today, strict: false };
        let names: Vec<String> = template.definition().fields.iter().map(|f| f.name.clone()).collect();
        let templates = [template];
        let keys = self.values(&args.values)?;
        Ok(self.each(args.flag("json"), &keys, |key| {
            let (_, values) = verify_key_templates(&templates, key, &secret, &options)?;
            let mut plain = Map::new();
            let mut parts = Vec::new();
            for name in &names {
                if let Some(value) = values.get(name) {
                    plain.insert(name.clone(), to_json(value));
                    parts.push(format!("{name}={value}"));
                }
            }
            Ok((
                format!("{key}: valid {}", parts.join(" ")),
                Map::from_iter([("values".into(), Json::Object(plain))]),
                false,
            ))
        }))
    }
}

fn to_json(value: &Value) -> Json {
    match value {
        Value::Uint(n) => json!(n),
        Value::Bool(b) => json!(b),
        other => json!(other.to_string()),
    }
}

fn csv_row<'a>(cells: impl Iterator<Item = &'a str>) -> String {
    cells
        .map(|cell| {
            if cell.contains([',', '"', '\n', '\r']) {
                format!("\"{}\"", cell.replace('"', "\"\""))
            } else {
                cell.to_owned()
            }
        })
        .collect::<Vec<_>>()
        .join(",")
}

fn main() -> ExitCode {
    let argv: Vec<String> = std::env::args().skip(1).collect();
    let stdin = io::stdin();
    let stdin_is_terminal = stdin.is_terminal();
    let mut input = stdin.lock();
    let mut stdout = io::stdout().lock();
    let mut stderr = io::stderr().lock();
    let env = |name: &str| std::env::var(name).ok();
    let code =
        Io { stdin: &mut input, stdin_is_terminal, stdout: &mut stdout, stderr: &mut stderr, env: &env }.run(&argv);
    ExitCode::from(code)
}
