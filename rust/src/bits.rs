//! A big-endian bit string, for the key template layout and its cipher.

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct Bits(Vec<bool>);

impl Bits {
    pub(crate) fn new() -> Self {
        Bits(Vec::new())
    }

    pub(crate) fn len(&self) -> usize {
        self.0.len()
    }

    /// Append the low `width` bits of `value`, most significant first.
    pub(crate) fn push_uint(&mut self, value: u64, width: usize) {
        for i in (0..width).rev() {
            self.0.push(i < 64 && (value >> i) & 1 == 1);
        }
    }

    pub(crate) fn push_zeros(&mut self, width: usize) {
        self.0.resize(self.0.len() + width, false);
    }

    pub(crate) fn extend(&mut self, other: &Bits) {
        self.0.extend_from_slice(&other.0);
    }

    pub(crate) fn slice(&self, start: usize, end: usize) -> Bits {
        Bits(self.0[start..end].to_vec())
    }

    /// The bits as a number; at most 64 bits.
    pub(crate) fn to_uint(&self) -> u64 {
        self.0.iter().fold(0, |acc, &b| acc << 1 | u64::from(b))
    }

    pub(crate) fn is_zero(&self) -> bool {
        !self.0.contains(&true)
    }

    /// The low `width` bits of the big-endian number in `bytes`.
    pub(crate) fn from_bytes(bytes: &[u8], width: usize) -> Bits {
        let all: Vec<bool> = bytes.iter().flat_map(|&b| (0..8).rev().map(move |i| (b >> i) & 1 == 1)).collect();
        let mut out = Bits::new();
        out.push_zeros(width.saturating_sub(all.len()));
        out.0.extend_from_slice(&all[all.len().saturating_sub(width)..]);
        out
    }

    /// The bits as a big-endian number of `ceil(len / 8)` bytes.
    pub(crate) fn to_bytes(&self) -> Vec<u8> {
        let mut padded = vec![false; (8 - self.0.len() % 8) % 8];
        padded.extend_from_slice(&self.0);
        padded.chunks(8).map(|c| c.iter().fold(0u8, |acc, &b| acc << 1 | u8::from(b))).collect()
    }

    pub(crate) fn xor(&mut self, other: &Bits) {
        for (a, &b) in self.0.iter_mut().zip(&other.0) {
            *a ^= b;
        }
    }

    pub(crate) fn from_hex(hex: &str) -> Bits {
        let mut out = Bits::new();
        for c in hex.chars() {
            out.push_uint(u64::from(c.to_digit(16).unwrap_or_default()), 4);
        }
        out
    }

    /// The bits as hex; the length must be a multiple of 4.
    pub(crate) fn to_hex(&self) -> String {
        self.0
            .chunks(4)
            .map(|c| {
                let n = c.iter().fold(0u32, |acc, &b| acc << 1 | u32::from(b));
                char::from_digit(n, 16).unwrap_or('0')
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::Bits;

    #[test]
    fn round_trips() {
        let mut b = Bits::new();
        b.push_uint(0x1ff, 9);
        assert_eq!(b.to_bytes(), [1, 0xff]);
        assert_eq!(Bits::from_bytes(&[0xab, 0xcd], 12).to_uint(), 0xbcd);
        assert_eq!(Bits::from_bytes(&[0x01], 12).to_uint(), 1);
        assert_eq!(Bits::from_hex("0f3").to_hex(), "0f3");
        assert_eq!(Bits::from_hex("0f3").slice(4, 8).to_uint(), 15);
    }
}
