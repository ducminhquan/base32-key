use std::fmt;

/// Why a key or an option was rejected. [`ErrorCode::as_str`] gives the
/// same codes as the npm package and the other ports.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[non_exhaustive]
pub enum ErrorCode {
    /// `INVALID_HEX`: the input of [`from_hex`](crate::from_hex) is not hex.
    InvalidHex,
    /// `INVALID_CHARACTER`: a character outside the alphabet.
    InvalidCharacter,
    /// `INVALID_LENGTH`: a group, or the whole key, has the wrong length.
    InvalidLength,
    /// `CHECKSUM_MISMATCH`: a check digit does not match.
    ChecksumMismatch,
    /// `INVALID_PREFIX`: the key does not start with the expected prefix.
    InvalidPrefix,
    /// `INVALID_SIGNATURE`: the key was not signed with this secret.
    InvalidSignature,
    /// `GENERATION_FAILED`: the filter rejected every generated key.
    GenerationFailed,
    /// `UNKNOWN_TEMPLATE`: the key was made with another key template.
    UnknownTemplate,
    /// `EXPIRED`: the key's expiry date has passed.
    Expired,
    /// `INVALID_OPTIONS`: an option, a template definition or a template
    /// value is wrong. This is a mistake in the calling code, not in the
    /// key; the npm package throws a `TypeError` or `RangeError` for it.
    InvalidOptions,
}

impl ErrorCode {
    /// The code as a string, such as `"CHECKSUM_MISMATCH"`.
    pub const fn as_str(self) -> &'static str {
        match self {
            ErrorCode::InvalidHex => "INVALID_HEX",
            ErrorCode::InvalidCharacter => "INVALID_CHARACTER",
            ErrorCode::InvalidLength => "INVALID_LENGTH",
            ErrorCode::ChecksumMismatch => "CHECKSUM_MISMATCH",
            ErrorCode::InvalidPrefix => "INVALID_PREFIX",
            ErrorCode::InvalidSignature => "INVALID_SIGNATURE",
            ErrorCode::GenerationFailed => "GENERATION_FAILED",
            ErrorCode::UnknownTemplate => "UNKNOWN_TEMPLATE",
            ErrorCode::Expired => "EXPIRED",
            ErrorCode::InvalidOptions => "INVALID_OPTIONS",
        }
    }
}

impl fmt::Display for ErrorCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// An invalid key or invalid options.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Error {
    code: ErrorCode,
    message: String,
    invalid_groups: Vec<usize>,
    group_count: bool,
}

impl Error {
    pub(crate) fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Error { code, message: message.into(), invalid_groups: Vec::new(), group_count: false }
    }

    pub(crate) fn with_groups(code: ErrorCode, message: impl Into<String>, invalid_groups: Vec<usize>) -> Self {
        Error { code, message: message.into(), invalid_groups, group_count: false }
    }

    pub(crate) fn options(message: impl Into<String>) -> Self {
        Error::new(ErrorCode::InvalidOptions, message)
    }

    /// Mark an `INVALID_LENGTH` error that comes from the `groups` option.
    pub(crate) fn group_count_mismatch(mut self) -> Self {
        self.group_count = true;
        self
    }

    pub(crate) fn is_group_count_mismatch(&self) -> bool {
        self.group_count
    }

    /// Why the key was rejected.
    pub fn code(&self) -> ErrorCode {
        self.code
    }

    /// The message, such as `"Invalid key: group 2 has a check digit that
    /// does not match"`.
    pub fn message(&self) -> &str {
        &self.message
    }

    /// The 0-based indexes of the groups that failed, when the error points
    /// at groups.
    pub fn invalid_groups(&self) -> &[usize] {
        &self.invalid_groups
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for Error {}
