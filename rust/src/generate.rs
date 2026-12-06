/// A source of random bytes for [`GenerateOptions::random`].
pub type RandomFn<'a> = &'a dyn Fn(&mut [u8]);

use crate::{Error, ErrorCode, Options, add_prefix, encode_digits};

/// Options of [`generate_key`].
pub struct GenerateOptions<'a> {
    /// The key format. `normalize` and `groups` are ignored, and
    /// [`Case::Auto`](crate::Case::Auto) is rejected.
    pub options: Options,
    /// Groups per key, 20 random bits each (default 4, so 80 bits).
    pub groups: usize,
    /// Rejects candidates, such as keys already in use or on a blocklist.
    pub filter: Option<&'a dyn Fn(&str) -> bool>,
    /// How many candidates the filter may reject in a row (default 100).
    pub max_attempts: usize,
    /// Fills a buffer with random bytes. The default reads the operating
    /// system's secure random source; replace it only in tests.
    pub random: Option<RandomFn<'a>>,
}

impl Default for GenerateOptions<'_> {
    fn default() -> Self {
        GenerateOptions { options: Options::default(), groups: 4, filter: None, max_attempts: 100, random: None }
    }
}

impl std::fmt::Debug for GenerateOptions<'_> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("GenerateOptions")
            .field("options", &self.options)
            .field("groups", &self.groups)
            .field("filter", &self.filter.is_some())
            .field("max_attempts", &self.max_attempts)
            .field("random", &self.random.is_some())
            .finish()
    }
}

/// Generate a random key, such as `K7RQX-2HMTD-9WCJA-PNE4F`.
///
/// ```
/// # use base32_key::{generate_key, validate, GenerateOptions, Options};
/// let key = generate_key(&GenerateOptions::default())?;
/// assert!(validate(&key, &Options::default())?.valid);
///
/// let taken = ["K7RQX-2HMTD-9WCJA-PNE4F"];
/// let filter = |key: &str| !taken.contains(&key);
/// let key = generate_key(&GenerateOptions { filter: Some(&filter), ..Default::default() })?;
/// # Ok::<(), base32_key::Error>(())
/// ```
///
/// # Errors
///
/// [`ErrorCode::GenerationFailed`] when the filter rejects `max_attempts`
/// candidates in a row, and [`ErrorCode::InvalidOptions`] for bad options
/// or when the operating system has no random source.
pub fn generate_key(g: &GenerateOptions<'_>) -> Result<String, Error> {
    if g.groups == 0 {
        return Err(Error::options("groups must be a positive integer, got 0"));
    }
    if g.max_attempts == 0 {
        return Err(Error::options("max_attempts must be a positive integer, got 0"));
    }
    let alphabet = g.options.case.alphabet()?;
    let prefix = g.options.checked_prefix()?;
    let mut buffer = vec![0u8; g.groups * 4];
    for _ in 0..g.max_attempts {
        match g.random {
            Some(random) => random(&mut buffer),
            None => getrandom::fill(&mut buffer).map_err(|e| Error::options(format!("no random source: {e}")))?,
        }
        // 256 is a multiple of 32, so masking keeps the digits uniform.
        let digits: Vec<u8> = buffer.iter().map(|b| b & 31).collect();
        let key = add_prefix(encode_digits(&digits, alphabet, g.options.grouped, g.options.checked, true), prefix);
        if g.filter.is_none_or(|accept| accept(&key)) {
            return Ok(key);
        }
    }
    Err(Error::new(ErrorCode::GenerationFailed, format!("No key accepted by filter after {} attempts", g.max_attempts)))
}
