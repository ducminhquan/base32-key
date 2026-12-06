//! Human-friendly Base32 keys with a check digit per group, such as
//! `222ET-3ZZGN`.
//!
//! A Rust port of the [base32-key](https://github.com/ducminhquan/base32-key)
//! npm package: hex and bytes encoding, decoding with per-group errors,
//! normalized input, prefixes, typo suggestions, random and HMAC-signed keys
//! and key templates. It is tested against the same `test-vectors.json` as
//! the npm package and the Python and Go ports, so a key made in one
//! language decodes in the others.
//!
//! ```
//! use base32_key::{from_hex, to_hex, ErrorCode, Options};
//!
//! let key = from_hex("c0ffee", &Options::default())?;
//! assert_eq!(key, "222ET-3ZZGN");
//! assert_eq!(to_hex("222et 3zzgn", &Options::default().normalize())?, "c0ffee");
//!
//! let err = to_hex("222ET-3ZZGX", &Options::default()).unwrap_err();
//! assert_eq!(err.code(), ErrorCode::ChecksumMismatch);
//! assert_eq!(err.invalid_groups(), &[1]);
//! # Ok::<(), base32_key::Error>(())
//! ```
//!
//! The format is described in
//! [SPEC.md](https://github.com/ducminhquan/base32-key/blob/master/SPEC.md).

use std::fmt::Write as _;

mod bits;
mod error;
mod generate;
mod input;
mod sign;
pub mod template;

pub use error::{Error, ErrorCode};
pub use generate::{GenerateOptions, RandomFn, generate_key};
pub use input::{format_input, suggest};
pub use sign::{DEFAULT_TAG_BYTES, sign_key, sign_key_with_tag, verify_key, verify_key_with_tag};

/// The version of this crate.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// The uppercase alphabet (the default).
pub const UPPER: &str = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";
/// The lowercase alphabet.
pub const LOWER: &str = "abcdefghijkmnpqrstuvwxyz23456789";

/// The largest byte length a `with_length` key can store (20 bits).
pub const MAX_LENGTH_PREFIXED_BYTES: usize = 0xF_FFFF;

const CRC5: [u8; 32] = [
    0, 5, 10, 15, 20, 17, 30, 27, 13, 8, 7, 2, 25, 28, 19, 22, 26, 31, 16, 21, 14, 11, 4, 1, 23, 18, 29, 24, 3, 6, 9,
    12,
];

/// The letter case of a key.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]
#[cfg_attr(feature = "serde", serde(rename_all = "lowercase"))]
pub enum Case {
    /// The uppercase alphabet [`UPPER`].
    #[default]
    Upper,
    /// The lowercase alphabet [`LOWER`].
    Lower,
    /// Decoding only: try the uppercase alphabet, then the lowercase one,
    /// and keep the one whose check digits match. Formatting uses
    /// uppercase.
    Auto,
}

impl Case {
    fn alphabet(self) -> Result<&'static str, Error> {
        match self {
            Case::Upper => Ok(UPPER),
            Case::Lower => Ok(LOWER),
            Case::Auto => Err(Error::options("case auto only applies when decoding")),
        }
    }
}

/// Options that control the key format.
///
/// [`Options::default()`] gives grouped, checked, uppercase keys. Change
/// the fields you need, or use the builder methods:
///
/// ```
/// use base32_key::{Case, Options};
///
/// let options = Options { case: Case::Lower, ..Options::default() };
/// let options = Options::default().prefix("LC").normalize();
/// ```
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Options {
    /// Split the key into groups joined by hyphens (default `true`).
    pub grouped: bool,
    /// Add a check digit to every group (default `true`).
    pub checked: bool,
    /// The alphabet (default [`Case::Upper`]).
    pub case: Case,
    /// Letters and digits put in front of the key, as in `LC-222ET-3ZZGN`.
    /// Decoding requires it and fails with [`ErrorCode::InvalidPrefix`]
    /// otherwise. `None` or an empty string means no prefix.
    pub prefix: Option<String>,
    /// Decoding only: ignore spaces and hyphens and fold the case, so
    /// `"lc 222et 3zzgn"` reads as `"LC-222ET-3ZZGN"`.
    pub normalize: bool,
    /// Decoding only (grouped keys): the exact number of groups a key must
    /// have. Missing or extra groups give [`ErrorCode::InvalidLength`] and
    /// are listed in the invalid groups. [`format_input`] keeps at most
    /// this many groups.
    pub groups: Option<usize>,
}

impl Default for Options {
    fn default() -> Self {
        Options { grouped: true, checked: true, case: Case::Upper, prefix: None, normalize: false, groups: None }
    }
}

impl Options {
    /// Use the lowercase alphabet.
    #[must_use]
    pub fn lower(mut self) -> Self {
        self.case = Case::Lower;
        self
    }

    /// Set the letter case.
    #[must_use]
    pub fn case(mut self, case: Case) -> Self {
        self.case = case;
        self
    }

    /// Keys are one block of characters, without groups.
    #[must_use]
    pub fn ungrouped(mut self) -> Self {
        self.grouped = false;
        self
    }

    /// Keys have no check digits.
    #[must_use]
    pub fn unchecked(mut self) -> Self {
        self.checked = false;
        self
    }

    /// Put `prefix` in front of the key, and require it when decoding.
    #[must_use]
    pub fn prefix(mut self, prefix: impl Into<String>) -> Self {
        self.prefix = Some(prefix.into());
        self
    }

    /// Ignore spaces, hyphens and case when decoding.
    #[must_use]
    pub fn normalize(mut self) -> Self {
        self.normalize = true;
        self
    }

    /// Require exactly `groups` groups when decoding.
    #[must_use]
    pub fn groups(mut self, groups: usize) -> Self {
        self.groups = Some(groups);
        self
    }

    pub(crate) fn checked_prefix(&self) -> Result<Option<&str>, Error> {
        match self.prefix.as_deref() {
            None | Some("") => Ok(None),
            Some(p) if p.bytes().all(|b| b.is_ascii_alphanumeric()) => Ok(Some(p)),
            Some(p) => Err(Error::options(format!("prefix must contain only letters and digits, got {p:?}"))),
        }
    }

    pub(crate) fn checked_groups(&self) -> Result<Option<usize>, Error> {
        match self.groups {
            None => Ok(None),
            Some(0) => Err(Error::options("groups must be a positive integer, got 0")),
            Some(_) if !self.grouped => Err(Error::options("the groups option requires grouped keys")),
            Some(n) => Ok(Some(n)),
        }
    }
}

/// The result of [`validate`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Validation {
    /// Whether the key is valid.
    pub valid: bool,
    /// The 0-based indexes of the groups that failed.
    pub invalid_groups: Vec<usize>,
    /// Why the key is invalid, `None` when it is valid.
    pub code: Option<ErrorCode>,
}

pub(crate) fn crc5(digits: &[u8]) -> u8 {
    digits.iter().fold(0, |crc, &d| CRC5[usize::from(d ^ crc)])
}

pub(crate) fn add_prefix(key: String, prefix: Option<&str>) -> String {
    match prefix {
        Some(p) => format!("{p}-{key}"),
        None => key,
    }
}

/// Whitespace as JavaScript's `\s` sees it.
pub(crate) fn is_space(c: char) -> bool {
    c.is_whitespace() || c == '\u{feff}'
}

pub(crate) fn is_separator(c: char) -> bool {
    c == '-' || is_space(c)
}

/// Remove `prefix` from the front of a key, or return `None`.
pub(crate) fn strip_prefix<'a>(key: &'a str, prefix: Option<&str>, normalize: bool) -> Option<&'a str> {
    let Some(prefix) = prefix else {
        return Some(key);
    };
    if !normalize {
        return key.strip_prefix(prefix)?.strip_prefix('-');
    }
    let cleaned = key.trim_start_matches(is_separator);
    let mut chars = cleaned.char_indices();
    for expected in prefix.chars() {
        let (_, c) = chars.next()?;
        if !c.eq_ignore_ascii_case(&expected) {
            return None;
        }
    }
    Some(chars.next().map_or("", |(i, _)| &cleaned[i..]))
}

/// Split a key into groups. With `normalize` spaces and hyphens are
/// removed and the case is folded first.
pub(crate) fn split_key(key: &str, grouped: bool, checked: bool, case: Case, normalize: bool) -> Vec<String> {
    if !normalize {
        return key.split('-').map(str::to_owned).collect();
    }
    let cleaned: String = key.chars().filter(|&c| !is_separator(c)).collect();
    let folded = if case == Case::Lower { cleaned.to_lowercase() } else { cleaned.to_uppercase() };
    if !grouped {
        return vec![folded];
    }
    let size = if checked { 5 } else { 4 };
    let chars: Vec<char> = folded.chars().collect();
    if chars.is_empty() {
        return vec![String::new()];
    }
    chars.chunks(size).map(|c| c.iter().collect()).collect()
}

pub(crate) fn encode_digits(
    digits: &[u8],
    alphabet: &str,
    grouped: bool,
    checked: bool,
    keep_leading_zeros: bool,
) -> String {
    let alphabet = alphabet.as_bytes();
    let text = |ds: &[u8]| -> String { ds.iter().map(|&d| char::from(alphabet[usize::from(d)])).collect() };
    if grouped {
        return digits
            .chunks(4)
            .map(|group| {
                let mut group = group.to_vec();
                if checked {
                    group.push(crc5(&group));
                }
                text(&group)
            })
            .collect::<Vec<_>>()
            .join("-");
    }
    let mut digits = digits.to_vec();
    if checked {
        digits.push(crc5(&digits));
    }
    let mut start = 0;
    while !keep_leading_zeros && start + 1 < digits.len() && digits[start] == 0 {
        start += 1;
    }
    text(&digits[start..])
}

/// Encode a hex string (an optional `0x` prefix is allowed) as a key.
///
/// ```
/// # use base32_key::{from_hex, Options};
/// assert_eq!(from_hex("c0ffee", &Options::default().prefix("LC"))?, "LC-222ET-3ZZGN");
/// # Ok::<(), base32_key::Error>(())
/// ```
///
/// # Errors
///
/// [`ErrorCode::InvalidHex`] for an empty or non-hex string, and
/// [`ErrorCode::InvalidOptions`] for a bad prefix or [`Case::Auto`].
pub fn from_hex(hex: &str, options: &Options) -> Result<String, Error> {
    let prefix = options.checked_prefix()?;
    let alphabet = options.case.alphabet()?;
    let body = match hex.get(..2) {
        Some(p) if p.eq_ignore_ascii_case("0x") => &hex[2..],
        _ => hex,
    };
    if body.is_empty() || !body.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(Error::new(ErrorCode::InvalidHex, format!("Invalid hex string: \"{hex}\"")));
    }
    let nibbles: Vec<u32> = body.chars().filter_map(|c| c.to_digit(16)).collect();
    let mut padded = vec![0; (5 - nibbles.len() % 5) % 5];
    padded.extend(nibbles);
    let mut digits = Vec::with_capacity(padded.len() / 5 * 4);
    for chunk in padded.chunks(5) {
        let word = chunk.iter().fold(0u32, |acc, &n| acc << 4 | n);
        for shift in [15, 10, 5, 0] {
            digits.push(u8::try_from((word >> shift) & 31).unwrap_or_default());
        }
    }
    Ok(add_prefix(encode_digits(&digits, alphabet, options.grouped, options.checked, false), prefix))
}

fn decode_group(group: &str, alphabet: &str, grouped: bool, checked: bool) -> Result<String, ErrorCode> {
    let mut digits = Vec::with_capacity(group.len());
    for c in group.chars() {
        let d = alphabet.find(c).filter(|_| c.is_ascii()).ok_or(ErrorCode::InvalidCharacter)?;
        digits.push(u8::try_from(d).unwrap_or_default());
    }
    if digits.is_empty() || (grouped && digits.len() != 4 + usize::from(checked)) {
        return Err(ErrorCode::InvalidLength);
    }
    if checked {
        let check = digits.pop().unwrap_or_default();
        if crc5(&digits) != check {
            return Err(ErrorCode::ChecksumMismatch);
        }
    }
    let mut padded = vec![0; (4 - digits.len() % 4) % 4];
    padded.extend(digits);
    let mut hex = String::with_capacity(padded.len() / 4 * 5);
    for c in padded.chunks(4) {
        let word = c.iter().fold(0u32, |acc, &d| acc << 5 | u32::from(d));
        let _ = write!(hex, "{word:05x}");
    }
    Ok(hex)
}

struct Analysis {
    hex: String,
    invalid: Vec<usize>,
    code: Option<ErrorCode>,
    /// `(expected, actual)` when `groups` is set and the key has another count.
    group_count: Option<(usize, usize)>,
}

fn analyze_with(key: &str, options: &Options, case: Case, prefix: Option<&str>, groups: Option<usize>) -> Analysis {
    let alphabet = if case == Case::Lower { LOWER } else { UPPER };
    let Some(body) = strip_prefix(key, prefix, options.normalize) else {
        return Analysis {
            hex: String::new(),
            invalid: vec![],
            code: Some(ErrorCode::InvalidPrefix),
            group_count: None,
        };
    };
    let parts = split_key(body, options.grouped, options.checked, case, options.normalize);
    let mut hex = String::new();
    let mut invalid = Vec::new();
    let mut code = None;
    for (index, group) in parts.iter().enumerate() {
        match decode_group(group, alphabet, options.grouped, options.checked) {
            Ok(h) => hex.push_str(&h),
            Err(err) => {
                invalid.push(index);
                code = code.or(Some(err));
            }
        }
    }
    match groups {
        Some(expected) if expected != parts.len() => {
            let (lo, hi) = (expected.min(parts.len()), expected.max(parts.len()));
            invalid.extend(lo..hi);
            invalid.sort_unstable();
            invalid.dedup();
            Analysis {
                hex,
                invalid,
                code: code.or(Some(ErrorCode::InvalidLength)),
                group_count: Some((expected, parts.len())),
            }
        }
        _ => Analysis { hex, invalid, code, group_count: None },
    }
}

fn analyze(key: &str, options: &Options) -> Result<Analysis, Error> {
    let prefix = options.checked_prefix()?;
    let groups = options.checked_groups()?;
    let case = if options.case == Case::Auto { Case::Upper } else { options.case };
    let first = analyze_with(key, options, case, prefix, groups);
    if options.case != Case::Auto || first.code.is_none() {
        return Ok(first);
    }
    let other = analyze_with(key, options, Case::Lower, prefix, groups);
    if other.code.is_none() || other.invalid.len() < first.invalid.len() { Ok(other) } else { Ok(first) }
}

/// Check a key without decoding it.
///
/// ```
/// # use base32_key::{validate, ErrorCode, Options};
/// let result = validate("222ET", &Options::default().groups(2))?;
/// assert!(!result.valid);
/// assert_eq!(result.invalid_groups, [1]);
/// assert_eq!(result.code, Some(ErrorCode::InvalidLength));
/// # Ok::<(), base32_key::Error>(())
/// ```
///
/// # Errors
///
/// Only [`ErrorCode::InvalidOptions`]: problems with the key itself are
/// reported in the [`Validation`].
pub fn validate(key: &str, options: &Options) -> Result<Validation, Error> {
    let analysis = analyze(key, options)?;
    Ok(Validation { valid: analysis.code.is_none(), invalid_groups: analysis.invalid, code: analysis.code })
}

const fn describe(code: ErrorCode) -> &'static str {
    match code {
        ErrorCode::InvalidCharacter => "a character outside the alphabet",
        ErrorCode::ChecksumMismatch => "a check digit that does not match",
        _ => "the wrong length",
    }
}

/// Decode to hex, keeping the leading zeros of every group.
pub(crate) fn padded_hex(key: &str, options: &Options) -> Result<String, Error> {
    let analysis = analyze(key, options)?;
    let Some(code) = analysis.code else {
        return Ok(analysis.hex);
    };
    if code == ErrorCode::InvalidPrefix {
        let prefix = options.prefix.as_deref().unwrap_or_default();
        return Err(Error::new(code, format!("Invalid key: expected the prefix \"{prefix}\"")));
    }
    if let Some((expected, actual)) = analysis.group_count {
        return Err(Error::with_groups(
            ErrorCode::InvalidLength,
            format!("Invalid key: expected {expected} groups, got {actual}"),
            analysis.invalid,
        )
        .group_count_mismatch());
    }
    let invalid = analysis.invalid;
    let (where_, verb) = if invalid.len() == 1 {
        (format!("group {}", invalid[0] + 1), "has")
    } else {
        let list: Vec<String> = invalid.iter().map(|i| (i + 1).to_string()).collect();
        (format!("groups {}", list.join(", ")), "have")
    };
    Err(Error::with_groups(code, format!("Invalid key: {where_} {verb} {}", describe(code)), invalid))
}

/// Decode a key to a hex string without leading zeros.
///
/// With [`Options::normalize`] spaces and hyphens are ignored and letters
/// are folded, so `"222et 3zzgn"` reads as `"222ET-3ZZGN"`.
///
/// # Errors
///
/// An [`Error`] whose [`Error::invalid_groups`] names every group that
/// failed: [`ErrorCode::InvalidCharacter`], [`ErrorCode::InvalidLength`],
/// [`ErrorCode::ChecksumMismatch`] or [`ErrorCode::InvalidPrefix`].
pub fn to_hex(key: &str, options: &Options) -> Result<String, Error> {
    let hex = padded_hex(key, options)?;
    let trimmed = hex.trim_start_matches('0');
    Ok(if trimmed.is_empty() { "0".to_owned() } else { trimmed.to_owned() })
}

pub(crate) fn hex_encode(data: &[u8]) -> String {
    const DIGITS: &[u8; 16] = b"0123456789abcdef";
    data.iter()
        .flat_map(|b| [char::from(DIGITS[usize::from(b >> 4)]), char::from(DIGITS[usize::from(b & 15)])])
        .collect()
}

pub(crate) fn hex_decode(hex: &str) -> Vec<u8> {
    hex.as_bytes()
        .chunks(2)
        .map(|pair| {
            let text = std::str::from_utf8(pair).unwrap_or("0");
            u8::from_str_radix(text, 16).unwrap_or_default()
        })
        .collect()
}

fn zfill(text: &str, width: usize) -> String {
    format!("{text:0>width$}")
}

/// Encode bytes as a key.
///
/// With `with_length` the first group stores the byte count, so leading
/// zero bytes survive and keys that were cut short are detected (see
/// SPEC.md, "Length-prefixed bytes").
///
/// ```
/// # use base32_key::{from_bytes, Options};
/// assert_eq!(from_bytes(&[0x00, 0xff], true, &Options::default())?, "2224C-229ZN");
/// # Ok::<(), base32_key::Error>(())
/// ```
///
/// # Errors
///
/// [`ErrorCode::InvalidOptions`] for empty bytes without `with_length`,
/// `with_length` with ungrouped keys, more than
/// [`MAX_LENGTH_PREFIXED_BYTES`] bytes, or bad options.
pub fn from_bytes(data: &[u8], with_length: bool, options: &Options) -> Result<String, Error> {
    if !with_length {
        if data.is_empty() {
            return Err(Error::options("cannot encode empty bytes without with_length"));
        }
        return from_hex(&hex_encode(data), options);
    }
    if !options.grouped {
        return Err(Error::options("with_length requires grouped keys"));
    }
    if data.len() > MAX_LENGTH_PREFIXED_BYTES {
        return Err(Error::options(format!("with_length supports at most {MAX_LENGTH_PREFIXED_BYTES} bytes")));
    }
    let hex = hex_encode(data);
    let width = hex.len().div_ceil(5) * 5;
    from_hex(&format!("{:05x}{}", data.len(), zfill(&hex, width)), options)
}

/// Decode a key made by [`from_bytes`].
///
/// # Errors
///
/// The errors of [`to_hex`]. With `with_length`, a key with too few or too
/// many groups for its stored length gives [`ErrorCode::InvalidLength`].
pub fn to_bytes(key: &str, with_length: bool, options: &Options) -> Result<Vec<u8>, Error> {
    if !with_length {
        let hex = to_hex(key, options)?;
        return Ok(hex_decode(&zfill(&hex, hex.len() + hex.len() % 2)));
    }
    if !options.grouped {
        return Err(Error::options("with_length requires grouped keys"));
    }
    let hex = padded_hex(key, options)?;
    let n = usize::from_str_radix(&hex[..5], 16).unwrap_or_default();
    let data = &hex[5..];
    let expected = (n * 2).div_ceil(5) * 5;
    let padding = data.get(..expected - n * 2).unwrap_or(data);
    if data.len() != expected || padding.bytes().any(|b| b != b'0') {
        return Err(Error::new(
            ErrorCode::InvalidLength,
            format!("Invalid key: a {n}-byte value needs {} groups, got {}", expected / 5 + 1, hex.len() / 5),
        ));
    }
    Ok(hex_decode(&data[padding.len()..]))
}

/// Decode a key to exactly `length` bytes, left-padded with zero bytes.
///
/// # Errors
///
/// The errors of [`to_hex`], and [`ErrorCode::InvalidLength`] when the
/// value needs more than `length` bytes.
pub fn to_bytes_length(key: &str, length: usize, options: &Options) -> Result<Vec<u8>, Error> {
    let mut out = to_bytes(key, false, options)?;
    if out == [0] {
        out.clear();
    }
    if out.len() > length {
        return Err(Error::new(
            ErrorCode::InvalidLength,
            format!("Invalid key: the value needs {} bytes, more than {length}", out.len()),
        ));
    }
    let mut padded = vec![0; length - out.len()];
    padded.extend(out);
    Ok(padded)
}
