//! Key templates: keys that carry typed fields, signed and optionally
//! encrypted, such as vouchers, activation codes and order numbers.
//!
//! The definitions, layout and keys are the same as `base32-key/template`
//! in the npm package and the Python and Go ports (see SPEC.md, "Key
//! templates").
//!
//! ```
//! use base32_key::template::{presets, KeyTemplate, Value, VerifyOptions};
//!
//! let voucher = KeyTemplate::new(presets::voucher().prefix("LC"))?;
//! let key = voucher.sign(
//!     [("campaign", Value::from(12)), ("expires", "2026-12-31".into()),
//!      ("amount", 50_000.into()), ("serial", 1.into())],
//!     b"s3cret",
//! )?;
//! assert_eq!(key, "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ");
//!
//! let today = "2026-12-01".parse()?;
//! let values = voucher.verify(&key, b"s3cret", &VerifyOptions { today: Some(today), ..Default::default() })?;
//! assert_eq!(values["amount"], Value::Uint(50_000));
//! assert_eq!(values["expires"].to_string(), "2026-12-31");
//! # Ok::<(), Box<dyn std::error::Error>>(())
//! ```

use std::borrow::Borrow;
use std::collections::BTreeMap;
use std::fmt;
use std::str::FromStr;
use std::time::{SystemTime, UNIX_EPOCH};

use subtle::ConstantTimeEq;

use crate::bits::Bits;
use crate::sign::{check_secret, hmac_sha256};
use crate::{Case, Error, ErrorCode, Options, from_hex, padded_hex};

const ROUNDS: u8 = 10;
const LABEL: &[u8] = b"B32K";
const MAX_FIELD_BITS: usize = 256;
const MAX_UINT: u64 = (1 << 53) - 1;

/// A calendar date (proleptic Gregorian, no time zone), for `date` fields.
///
/// ```
/// # use base32_key::template::Date;
/// let date: Date = "2026-12-31".parse()?;
/// assert_eq!(date, Date::new(2026, 12, 31).unwrap());
/// assert_eq!(date.to_string(), "2026-12-31");
/// # Ok::<(), base32_key::Error>(())
/// ```
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Date {
    year: i32,
    month: u8,
    day: u8,
}

impl Date {
    /// The date, or `None` if it does not exist. Years 1 to 9999.
    pub fn new(year: i32, month: u8, day: u8) -> Option<Date> {
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
        let days_in_month = match month {
            1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
            4 | 6 | 9 | 11 => 30,
            2 if leap => 29,
            2 => 28,
            _ => return None,
        };
        ((1..=9999).contains(&year) && (1..=days_in_month).contains(&day)).then_some(Date { year, month, day })
    }

    /// Today's date in UTC.
    ///
    /// # Panics
    ///
    /// If the system clock is set past the year 9999.
    pub fn today_utc() -> Date {
        let seconds = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
        let days = i64::try_from(seconds / 86_400).unwrap_or(i64::MAX);
        Date::from_unix_days(days).expect("the system clock is before the year 10000")
    }

    /// The year.
    pub fn year(self) -> i32 {
        self.year
    }

    /// The month, 1 to 12.
    pub fn month(self) -> u8 {
        self.month
    }

    /// The day of the month, 1 to 31.
    pub fn day(self) -> u8 {
        self.day
    }

    /// Days since 1970-01-01.
    pub fn unix_days(self) -> i64 {
        // Howard Hinnant's days_from_civil.
        let y = i64::from(self.year) - i64::from(self.month <= 2);
        let era = y.div_euclid(400);
        let yoe = y - era * 400;
        let m = i64::from(self.month);
        let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + i64::from(self.day) - 1;
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
        era * 146_097 + doe - 719_468
    }

    /// The date `days` after 1970-01-01, or `None` outside years 1 to 9999.
    pub fn from_unix_days(days: i64) -> Option<Date> {
        let z = days.checked_add(719_468)?;
        let era = z.div_euclid(146_097);
        let doe = z - era * 146_097;
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
        let mp = (5 * doy + 2) / 153;
        let day = doy - (153 * mp + 2) / 5 + 1;
        let month = if mp < 10 { mp + 3 } else { mp - 9 };
        let year = yoe + era * 400 + i64::from(month <= 2);
        Date::new(i32::try_from(year).ok()?, u8::try_from(month).ok()?, u8::try_from(day).ok()?)
    }

    fn epoch() -> Date {
        Date { year: 2020, month: 1, day: 1 }
    }

    /// Days since 2020-01-01, the stored value of a date field.
    fn stored(self) -> i64 {
        self.unix_days() - Date::epoch().unix_days()
    }
}

impl FromStr for Date {
    type Err = Error;

    /// Parse `YYYY-MM-DD`.
    fn from_str(s: &str) -> Result<Date, Error> {
        let b = s.as_bytes();
        let digits = |r: std::ops::Range<usize>| b[r].iter().all(u8::is_ascii_digit);
        let shape = b.len() == 10 && b[4] == b'-' && b[7] == b'-' && digits(0..4) && digits(5..7) && digits(8..10);
        shape
            .then(|| Date::new(s[..4].parse().ok()?, s[5..7].parse().ok()?, s[8..].parse().ok()?))
            .flatten()
            .ok_or_else(|| Error::options(format!("expected a date \"YYYY-MM-DD\", got {s:?}")))
    }
}

impl fmt::Display for Date {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{:04}-{:02}-{:02}", self.year, self.month, self.day)
    }
}

#[cfg(feature = "serde")]
impl serde::Serialize for Date {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.collect_str(self)
    }
}

#[cfg(feature = "serde")]
impl<'de> serde::Deserialize<'de> for Date {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Date, D::Error> {
        let text = <std::borrow::Cow<'de, str>>::deserialize(deserializer)?;
        text.parse().map_err(serde::de::Error::custom)
    }
}

/// The value of a template field.
///
/// [`KeyTemplate::sign`] takes a [`Value::Uint`] for `uint` fields, a
/// [`Value::Date`] or a `"YYYY-MM-DD"` [`Value::Text`] for `date` fields, a
/// [`Value::Text`] for `enum` fields and a [`Value::Bool`] for `bool`
/// fields. [`KeyTemplate::verify`] returns dates as [`Value::Date`].
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]
#[cfg_attr(feature = "serde", serde(untagged))]
pub enum Value {
    /// A `uint` field.
    Uint(u64),
    /// A `bool` field.
    Bool(bool),
    /// An `enum` value, or a date as `"YYYY-MM-DD"`.
    Text(String),
    /// A `date` field.
    Date(Date),
}

impl fmt::Display for Value {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Value::Uint(n) => write!(f, "{n}"),
            Value::Bool(b) => write!(f, "{b}"),
            Value::Text(s) => f.write_str(s),
            Value::Date(d) => write!(f, "{d}"),
        }
    }
}

impl From<u64> for Value {
    fn from(n: u64) -> Value {
        Value::Uint(n)
    }
}

impl From<u32> for Value {
    fn from(n: u32) -> Value {
        Value::Uint(n.into())
    }
}

/// Negative numbers are stored as `u64::MAX`, which no field accepts.
impl From<i32> for Value {
    fn from(n: i32) -> Value {
        Value::Uint(u64::try_from(n).unwrap_or(u64::MAX))
    }
}

impl From<bool> for Value {
    fn from(b: bool) -> Value {
        Value::Bool(b)
    }
}

impl From<&str> for Value {
    fn from(s: &str) -> Value {
        Value::Text(s.to_owned())
    }
}

impl From<String> for Value {
    fn from(s: String) -> Value {
        Value::Text(s)
    }
}

impl From<Date> for Value {
    fn from(d: Date) -> Value {
        Value::Date(d)
    }
}

/// The type of a template field.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]
#[cfg_attr(feature = "serde", serde(rename_all = "lowercase"))]
pub enum FieldType {
    /// An unsigned integer of `bits` bits (1 to 48), stored divided by `unit`.
    Uint,
    /// A date from 2020-01-01, stored as days in `bits` bits (8 to 24,
    /// default 16, which reaches 2199-06-06).
    Date,
    /// One of 2 to 256 `values`.
    Enum,
    /// True or false, in 1 bit.
    Bool,
}

/// One field of a [`TemplateDefinition`].
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]
pub struct TemplateField {
    /// An identifier: letters, digits and `_`, not starting with a digit.
    pub name: String,
    /// The type.
    #[cfg_attr(feature = "serde", serde(rename = "type"))]
    pub kind: FieldType,
    /// The width of a `uint` (required) or a `date` (default 16).
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "Option::is_none"))]
    pub bits: Option<usize>,
    /// `uint` only: values are multiples of `unit` (default 1), stored
    /// divided by it, such as 1000 for amounts in dong.
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "Option::is_none"))]
    pub unit: Option<u64>,
    /// `enum` only: 2 to 256 distinct names.
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "Option::is_none"))]
    pub values: Option<Vec<String>>,
}

impl TemplateField {
    fn of(name: &str, kind: FieldType) -> TemplateField {
        TemplateField { name: name.to_owned(), kind, bits: None, unit: None, values: None }
    }

    /// A `uint` field of `bits` bits.
    pub fn uint(name: &str, bits: usize) -> TemplateField {
        TemplateField { bits: Some(bits), ..TemplateField::of(name, FieldType::Uint) }
    }

    /// A `date` field of 16 bits.
    pub fn date(name: &str) -> TemplateField {
        TemplateField::of(name, FieldType::Date)
    }

    /// An `enum` field.
    pub fn enumeration<S: AsRef<str>>(name: &str, values: &[S]) -> TemplateField {
        let values = values.iter().map(|v| v.as_ref().to_owned()).collect();
        TemplateField { values: Some(values), ..TemplateField::of(name, FieldType::Enum) }
    }

    /// A `bool` field.
    pub fn boolean(name: &str) -> TemplateField {
        TemplateField::of(name, FieldType::Bool)
    }

    /// Set the `unit` of a `uint` field.
    #[must_use]
    pub fn unit(mut self, unit: u64) -> TemplateField {
        self.unit = Some(unit);
        self
    }

    /// Set the width.
    #[must_use]
    pub fn bits(mut self, bits: usize) -> TemplateField {
        self.bits = Some(bits);
        self
    }
}

/// Describes a kind of key, in the same JSON as `defineKeyTemplate` in the
/// npm package (with the `serde` feature).
#[derive(Clone, Debug, Default, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]
#[cfg_attr(feature = "serde", serde(rename_all = "camelCase"))]
pub struct TemplateDefinition {
    /// 0 to 255; tells templates apart.
    pub id: u8,
    /// The fields, at most 256 bits in all.
    pub fields: Vec<TemplateField>,
    /// Names a date field: [`KeyTemplate::verify`] rejects the key after
    /// that date with [`ErrorCode::Expired`].
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "Option::is_none"))]
    pub expires: Option<String>,
    /// The signature length, 4 to 32 bytes (default 5). `Some(0)` means no
    /// signature, which needs `encrypt`.
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "Option::is_none"))]
    pub tag_bytes: Option<usize>,
    /// Scramble the fields with the secret, so serial numbers and amounts
    /// cannot be read or counted from the key.
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "std::ops::Not::not"))]
    pub encrypt: bool,
    /// Letters and digits put in front of every key.
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "Option::is_none"))]
    pub prefix: Option<String>,
    /// [`Case::Upper`] (default) or [`Case::Lower`].
    #[cfg_attr(feature = "serde", serde(default, skip_serializing_if = "Option::is_none"))]
    pub case: Option<Case>,
}

impl TemplateDefinition {
    /// Set the prefix.
    #[must_use]
    pub fn prefix(mut self, prefix: impl Into<String>) -> Self {
        self.prefix = Some(prefix.into());
        self
    }

    /// Set `encrypt`.
    #[must_use]
    pub fn encrypt(mut self, encrypt: bool) -> Self {
        self.encrypt = encrypt;
        self
    }

    /// Set the tag length.
    #[must_use]
    pub fn tag_bytes(mut self, tag_bytes: usize) -> Self {
        self.tag_bytes = Some(tag_bytes);
        self
    }

    /// Set the letter case.
    #[must_use]
    pub fn case(mut self, case: Case) -> Self {
        self.case = Some(case);
        self
    }
}

/// Ready-made definitions. Change the returned definition as needed, for
/// example `presets::voucher().prefix("LC").encrypt(true)`.
pub mod presets {
    use super::{TemplateDefinition, TemplateField};

    /// The names [`by_name`] knows.
    pub const NAMES: [&str; 3] = ["activation", "member", "voucher"];

    /// Id 1: `campaign` (12 bits), `expires`, `amount` (multiples of 1000,
    /// up to 65 535 000) and `serial` (20 bits).
    pub fn voucher() -> TemplateDefinition {
        TemplateDefinition {
            id: 1,
            fields: vec![
                TemplateField::uint("campaign", 12),
                TemplateField::date("expires"),
                TemplateField::uint("amount", 16).unit(1000),
                TemplateField::uint("serial", 20),
            ],
            expires: Some("expires".to_owned()),
            ..TemplateDefinition::default()
        }
    }

    /// Id 2: `product` (16 bits), `expires` and `serial` (24 bits).
    pub fn activation() -> TemplateDefinition {
        TemplateDefinition {
            id: 2,
            fields: vec![
                TemplateField::uint("product", 16),
                TemplateField::date("expires"),
                TemplateField::uint("serial", 24),
            ],
            expires: Some("expires".to_owned()),
            ..TemplateDefinition::default()
        }
    }

    /// Id 3: `member` (32 bits) and `tier` (standard, silver, gold, platinum).
    pub fn member() -> TemplateDefinition {
        TemplateDefinition {
            id: 3,
            fields: vec![
                TemplateField::uint("member", 32),
                TemplateField::enumeration("tier", &["standard", "silver", "gold", "platinum"]),
            ],
            ..TemplateDefinition::default()
        }
    }

    /// The preset called `name`: `"voucher"`, `"activation"` or `"member"`.
    pub fn by_name(name: &str) -> Option<TemplateDefinition> {
        match name {
            "voucher" => Some(voucher()),
            "activation" => Some(activation()),
            "member" => Some(member()),
            _ => None,
        }
    }
}

#[derive(Clone, Debug)]
enum Kind {
    Uint { unit: u64, limit: u64 },
    Date,
    Enum(Vec<String>),
    Bool,
}

#[derive(Clone, Debug)]
struct Field {
    name: String,
    width: usize,
    kind: Kind,
}

fn check_range(name: &str, value: usize, lo: usize, hi: usize) -> Result<usize, Error> {
    if (lo..=hi).contains(&value) {
        Ok(value)
    } else {
        Err(Error::options(format!("{name} must be an integer from {lo} to {hi}, got {value}")))
    }
}

fn is_identifier(name: &str) -> bool {
    let mut chars = name.chars();
    chars.next().is_some_and(|c| c.is_ascii_alphabetic() || c == '_')
        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
}

impl Field {
    fn new(spec: &TemplateField, index: usize) -> Result<Field, Error> {
        let name = &spec.name;
        if !is_identifier(name) {
            return Err(Error::options(format!("fields[{index}].name must be an identifier, got {name:?}")));
        }
        let (width, kind) = match spec.kind {
            FieldType::Uint => {
                let bits = spec.bits.ok_or_else(|| Error::options(format!("{name}.bits is required")))?;
                let bits = check_range(&format!("{name}.bits"), bits, 1, 48)?;
                let unit = spec.unit.unwrap_or(1);
                if !(1..=MAX_UINT).contains(&unit) {
                    return Err(Error::options(format!(
                        "{name}.unit must be an integer from 1 to {MAX_UINT}, got {unit}"
                    )));
                }
                let limit = ((1u64 << bits) - 1).saturating_mul(unit).min(MAX_UINT);
                (bits, Kind::Uint { unit, limit })
            }
            FieldType::Date => (check_range(&format!("{name}.bits"), spec.bits.unwrap_or(16), 8, 24)?, Kind::Date),
            FieldType::Enum => {
                let values = spec.values.clone().unwrap_or_default();
                let distinct = values.iter().enumerate().all(|(i, v)| !v.is_empty() && !values[..i].contains(v));
                if !(2..=256).contains(&values.len()) || !distinct {
                    return Err(Error::options(format!("{name}.values must be 2 to 256 distinct non-empty strings")));
                }
                let width = usize::BITS - (values.len() - 1).leading_zeros();
                (usize::try_from(width).unwrap_or(8), Kind::Enum(values))
            }
            FieldType::Bool => (1, Kind::Bool),
        };
        Ok(Field { name: name.clone(), width, kind })
    }

    fn encode(&self, value: &Value) -> Result<u64, Error> {
        let name = &self.name;
        match (&self.kind, value) {
            (Kind::Uint { unit, limit }, Value::Uint(n)) => {
                if n > limit {
                    return Err(Error::options(format!("{name} must be an integer from 0 to {limit}, got {n}")));
                }
                if n % unit != 0 {
                    return Err(Error::options(format!("{name} must be a multiple of {unit}, got {n}")));
                }
                Ok(n / unit)
            }
            (Kind::Uint { .. }, _) => {
                Err(Error::options(format!("{name} must be a non-negative integer, got {value}")))
            }
            (Kind::Date, Value::Date(_) | Value::Text(_)) => {
                let date = match value {
                    Value::Date(d) => *d,
                    _ => value
                        .to_string()
                        .parse()
                        .map_err(|_| Error::options(format!("{name} must be a date \"YYYY-MM-DD\", got {value:?}")))?,
                };
                let days = date.stored();
                let last = 1i64 << self.width;
                if !(0..last).contains(&days) {
                    let end = Date::from_unix_days(Date::epoch().unix_days() + last - 1).unwrap_or(date);
                    return Err(Error::options(format!("{name} must be from 2020-01-01 to {end}, got {date}")));
                }
                Ok(u64::try_from(days).unwrap_or_default())
            }
            (Kind::Date, _) => Err(Error::options(format!("{name} must be a date \"YYYY-MM-DD\", got {value}"))),
            (Kind::Enum(values), Value::Text(text)) if values.contains(text) => {
                Ok(values.iter().position(|v| v == text).unwrap_or_default() as u64)
            }
            (Kind::Enum(values), _) => {
                Err(Error::options(format!("{name} must be one of {}, got {value}", values.join(", "))))
            }
            (Kind::Bool, Value::Bool(b)) => Ok(u64::from(*b)),
            (Kind::Bool, _) => Err(Error::options(format!("{name} must be true or false, got {value}"))),
        }
    }

    /// `None` for an enum index past the list.
    fn decode(&self, stored: u64) -> Option<Value> {
        match &self.kind {
            Kind::Uint { unit, .. } => Some(Value::Uint(stored * unit)),
            Kind::Date => {
                Date::from_unix_days(Date::epoch().unix_days() + i64::try_from(stored).ok()?).map(Value::Date)
            }
            Kind::Enum(values) => values.get(usize::try_from(stored).ok()?).cloned().map(Value::Text),
            Kind::Bool => Some(Value::Bool(stored == 1)),
        }
    }
}

/// Options of [`KeyTemplate::verify`].
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct VerifyOptions {
    /// The date of the expiry check. `None` means the current UTC date:
    /// pass the local date where the key is redeemed.
    pub today: Option<Date>,
    /// Check the key exactly as typed, without ignoring spaces, hyphens
    /// and case.
    pub strict: bool,
}

/// Signs and verifies the keys of one [`TemplateDefinition`].
#[derive(Clone, Debug)]
pub struct KeyTemplate {
    definition: TemplateDefinition,
    groups: usize,
    fields: Vec<Field>,
    tag_bytes: usize,
    body_bits: usize,
    pad_bits: usize,
}

fn unknown(detail: &str) -> Error {
    Error::new(ErrorCode::UnknownTemplate, format!("Invalid key: {detail}"))
}

fn feistel(secret: &[u8], body: &Bits, decrypt: bool) -> Bits {
    let right_bits = body.len() / 2;
    let left_bits = body.len() - right_bits;
    let mut left = body.slice(0, left_bits);
    let mut right = body.slice(left_bits, body.len());
    for step in 0..ROUNDS {
        let r = if decrypt { ROUNDS - 1 - step } else { step };
        let (changed, from, width) =
            if r % 2 == 0 { (&mut left, &right, left_bits) } else { (&mut right, &left, right_bits) };
        let mac = hmac_sha256(secret, &[LABEL, &[r], &from.to_bytes()]);
        changed.xor(&Bits::from_bytes(&mac[..width.div_ceil(8)], width));
    }
    left.extend(&right);
    left
}

impl KeyTemplate {
    /// Check a definition and return its template.
    ///
    /// # Errors
    ///
    /// [`ErrorCode::InvalidOptions`] for an invalid definition.
    pub fn new(definition: TemplateDefinition) -> Result<KeyTemplate, Error> {
        let d = &definition;
        let tag_bytes = d.tag_bytes.unwrap_or(5);
        if !(tag_bytes == 0 && d.encrypt) {
            check_range("tagBytes", tag_bytes, 4, 32)?;
        }
        if d.case == Some(Case::Auto) {
            return Err(Error::options("Invalid case option: auto"));
        }
        Options { prefix: d.prefix.clone(), ..Options::default() }.checked_prefix()?;
        if d.fields.is_empty() {
            return Err(Error::options("fields must be a non-empty array"));
        }
        let fields = d.fields.iter().enumerate().map(|(i, f)| Field::new(f, i)).collect::<Result<Vec<_>, _>>()?;
        if fields.iter().enumerate().any(|(i, f)| fields[..i].iter().any(|g| g.name == f.name)) {
            return Err(Error::options("Field names must be unique"));
        }
        if let Some(expires) = &d.expires {
            if !d.fields.iter().any(|f| &f.name == expires && f.kind == FieldType::Date) {
                return Err(Error::options(format!("expires must name a date field, got {expires}")));
            }
        }
        let field_bits: usize = fields.iter().map(|f| f.width).sum();
        if field_bits > MAX_FIELD_BITS {
            return Err(Error::options(format!("The fields need {field_bits} bits, more than {MAX_FIELD_BITS}")));
        }
        let groups = (8 + field_bits + 8 * tag_bytes).div_ceil(20);
        let body_bits = groups * 20 - 8 * tag_bytes;
        Ok(KeyTemplate { groups, fields, tag_bytes, body_bits, pad_bits: body_bits - 8 - field_bits, definition })
    }

    /// The definition.
    pub fn definition(&self) -> &TemplateDefinition {
        &self.definition
    }

    /// The number of groups of every key.
    pub fn groups(&self) -> usize {
        self.groups
    }

    fn tag(&self, secret: &[u8], body: &Bits) -> Bits {
        let mut tag = Bits::new();
        if self.tag_bytes > 0 {
            let mac = hmac_sha256(secret, &[&body.to_bytes()]);
            tag = Bits::from_bytes(&mac[..self.tag_bytes], self.tag_bytes * 8);
        }
        tag
    }

    fn unpack(&self, body: &Bits) -> Result<BTreeMap<String, Value>, Error> {
        let id = body.slice(0, 8).to_uint();
        if id != u64::from(self.definition.id) || !body.slice(self.body_bits - self.pad_bits, self.body_bits).is_zero()
        {
            return Err(unknown(&format!("it was not made with template {}", self.definition.id)));
        }
        let mut out = BTreeMap::new();
        let mut at = 8;
        for field in &self.fields {
            let stored = body.slice(at, at + field.width).to_uint();
            at += field.width;
            let value = field.decode(stored).ok_or_else(|| unknown(&format!("{} is out of range", field.name)))?;
            out.insert(field.name.clone(), value);
        }
        Ok(out)
    }

    /// Make a key that carries `values`, signed with `secret`.
    ///
    /// `values` is any list of name and value pairs, such as an array of
    /// tuples or a `&BTreeMap<String, Value>`.
    ///
    /// # Errors
    ///
    /// [`ErrorCode::InvalidOptions`] for a missing, unknown or out of range
    /// value, or an empty secret.
    pub fn sign<I, K, V>(&self, values: I, secret: &[u8]) -> Result<String, Error>
    where
        I: IntoIterator<Item = (K, V)>,
        K: AsRef<str>,
        V: Borrow<Value>,
    {
        check_secret(secret)?;
        let mut given: BTreeMap<String, V> = BTreeMap::new();
        for (name, value) in values {
            let name = name.as_ref();
            if !self.fields.iter().any(|f| f.name == name) {
                return Err(Error::options(format!("Unknown field {name}")));
            }
            if given.insert(name.to_owned(), value).is_some() {
                return Err(Error::options(format!("Field {name} is given twice")));
            }
        }
        let mut body = Bits::new();
        body.push_uint(self.definition.id.into(), 8);
        for field in &self.fields {
            let value =
                given.get(&field.name).ok_or_else(|| Error::options(format!("Missing field {}", field.name)))?;
            body.push_uint(field.encode(value.borrow())?, field.width);
        }
        body.push_zeros(self.pad_bits);
        if self.definition.encrypt {
            body = feistel(secret, &body, false);
        }
        let mut all = body.clone();
        all.extend(&self.tag(secret, &body));
        from_hex(&all.to_hex(), &self.key_options())
    }

    fn key_options(&self) -> Options {
        Options {
            case: self.definition.case.unwrap_or_default(),
            prefix: self.definition.prefix.clone(),
            ..Options::default()
        }
    }

    /// Check a key and return its values, with dates as [`Value::Date`].
    ///
    /// # Errors
    ///
    /// The usual codes for a mistyped key (naming the groups with typos),
    /// [`ErrorCode::UnknownTemplate`] for a key of another template,
    /// [`ErrorCode::InvalidSignature`] for a key not signed with `secret`
    /// and [`ErrorCode::Expired`] after the `expires` date.
    pub fn verify(&self, key: &str, secret: &[u8], options: &VerifyOptions) -> Result<BTreeMap<String, Value>, Error> {
        check_secret(secret)?;
        let decode =
            Options { case: Case::Auto, normalize: !options.strict, groups: Some(self.groups), ..self.key_options() };
        let all = Bits::from_hex(&padded_hex(key, &decode)?);
        let mut body = all.slice(0, self.body_bits);
        if !self.definition.encrypt {
            self.unpack(&body)?;
        }
        if self.tag_bytes > 0 {
            let tag = all.slice(self.body_bits, all.len()).to_bytes();
            if !bool::from(tag.ct_eq(&self.tag(secret, &body).to_bytes())) {
                return Err(Error::new(ErrorCode::InvalidSignature, "Invalid key: the signature does not match"));
            }
        }
        if self.definition.encrypt {
            body = feistel(secret, &body, true);
        }
        let values = self.unpack(&body)?;
        if let Some(Value::Date(expires)) = self.definition.expires.as_ref().and_then(|name| values.get(name)) {
            let today = options.today.unwrap_or_else(Date::today_utc);
            if today > *expires {
                return Err(Error::new(ErrorCode::Expired, format!("Invalid key: it expired on {expires}")));
            }
        }
        Ok(values)
    }
}

/// Verify `key` against several templates and return the one that fits,
/// with the values.
///
/// # Errors
///
/// [`ErrorCode::InvalidSignature`] if a template fits but the signature
/// does not match, [`ErrorCode::UnknownTemplate`] if none fits, or the
/// first other error (a typo, an expired key).
pub fn verify_key_templates<'a>(
    templates: &'a [KeyTemplate],
    key: &str,
    secret: &[u8],
    options: &VerifyOptions,
) -> Result<(&'a KeyTemplate, BTreeMap<String, Value>), Error> {
    let mut signature_error = None;
    for template in templates {
        match template.verify(key, secret, options) {
            Ok(values) => return Ok((template, values)),
            Err(e) if e.code() == ErrorCode::InvalidSignature => signature_error = Some(e),
            Err(e)
                if matches!(e.code(), ErrorCode::UnknownTemplate | ErrorCode::InvalidPrefix)
                    || e.is_group_count_mismatch() => {}
            Err(e) => return Err(e),
        }
    }
    Err(signature_error.unwrap_or_else(|| unknown("it matches none of the templates")))
}
