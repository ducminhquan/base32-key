use hmac::{Hmac, KeyInit, Mac};
use sha2::Sha256;
use subtle::ConstantTimeEq;

use crate::{Error, ErrorCode, Options, from_bytes, to_bytes};

/// The tag length of [`sign_key`] and [`verify_key`]: 5 bytes, so a forger
/// has one chance in 2^40 per guess.
pub const DEFAULT_TAG_BYTES: usize = 5;

pub(crate) fn hmac_sha256(secret: &[u8], parts: &[&[u8]]) -> [u8; 32] {
    let mut mac =
        <Hmac<Sha256> as KeyInit>::new_from_slice(secret).unwrap_or_else(|_| unreachable!("HMAC takes any key length"));
    for part in parts {
        mac.update(part);
    }
    mac.finalize().into_bytes().into()
}

pub(crate) fn check_secret(secret: &[u8]) -> Result<(), Error> {
    if secret.is_empty() {
        return Err(Error::options("the signing secret must not be empty"));
    }
    Ok(())
}

fn check_tag_bytes(tag_bytes: usize) -> Result<(), Error> {
    if !(4..=32).contains(&tag_bytes) {
        return Err(Error::options(format!("tag_bytes must be an integer from 4 to 32, got {tag_bytes}")));
    }
    Ok(())
}

/// Make a key that carries `payload` and an HMAC-SHA256 tag of
/// [`DEFAULT_TAG_BYTES`], so only someone who knows `secret` can make valid
/// keys. The same keys as `signKey` in the npm package.
///
/// ```
/// # use base32_key::{sign_key, verify_key, Options};
/// let key = sign_key(&[0, 0, 42], b"s3cret", &Options::default())?;
/// assert_eq!(key, "222AF-22222-223CQ-C3JCL-3HCR4");
/// assert_eq!(verify_key(&key, b"s3cret", &Options::default())?, [0, 0, 42]);
/// # Ok::<(), base32_key::Error>(())
/// ```
///
/// # Errors
///
/// [`ErrorCode::InvalidOptions`] for an empty secret or bad options.
pub fn sign_key(payload: &[u8], secret: &[u8], options: &Options) -> Result<String, Error> {
    sign_key_with_tag(payload, secret, DEFAULT_TAG_BYTES, options)
}

/// [`sign_key`] with a tag of `tag_bytes` bytes (4 to 32).
///
/// # Errors
///
/// [`ErrorCode::InvalidOptions`] for an empty secret, a tag length out of
/// range or bad options.
pub fn sign_key_with_tag(payload: &[u8], secret: &[u8], tag_bytes: usize, options: &Options) -> Result<String, Error> {
    check_tag_bytes(tag_bytes)?;
    check_secret(secret)?;
    let tag = hmac_sha256(secret, &[payload]);
    let mut signed = payload.to_vec();
    signed.extend_from_slice(&tag[..tag_bytes]);
    from_bytes(&signed, true, &Options { grouped: true, ..options.clone() })
}

/// Check a key made by [`sign_key`] and return its payload.
///
/// # Errors
///
/// The errors of [`to_bytes`] for a mistyped key, naming the groups with
/// typos, or [`ErrorCode::InvalidSignature`] when the key was not signed
/// with `secret`.
pub fn verify_key(key: &str, secret: &[u8], options: &Options) -> Result<Vec<u8>, Error> {
    verify_key_with_tag(key, secret, DEFAULT_TAG_BYTES, options)
}

/// [`verify_key`] for keys signed with a tag of `tag_bytes` bytes.
///
/// # Errors
///
/// See [`verify_key`].
pub fn verify_key_with_tag(key: &str, secret: &[u8], tag_bytes: usize, options: &Options) -> Result<Vec<u8>, Error> {
    check_tag_bytes(tag_bytes)?;
    check_secret(secret)?;
    let mut signed = to_bytes(key, true, &Options { grouped: true, ..options.clone() })?;
    if signed.len() < tag_bytes {
        return Err(Error::new(ErrorCode::InvalidSignature, "Invalid key: too short to carry a signature"));
    }
    let tag = signed.split_off(signed.len() - tag_bytes);
    let expected = hmac_sha256(secret, &[&signed]);
    if !bool::from(tag.ct_eq(&expected[..tag_bytes])) {
        return Err(Error::new(ErrorCode::InvalidSignature, "Invalid key: the signature does not match"));
    }
    Ok(signed)
}
