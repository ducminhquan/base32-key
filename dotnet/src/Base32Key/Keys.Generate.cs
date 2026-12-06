using System;
using System.Security.Cryptography;
using System.Text;

namespace Base32Key
{
    public static partial class Keys
    {
        /// <summary>The signature length that <see cref="SignKey(byte[], byte[], int, KeyOptions?)"/> uses by default.</summary>
        public const int DefaultTagBytes = 5;

        /// <summary>
        /// Returns a random key, for example a product key or a voucher code, with
        /// <paramref name="groups"/> groups of 20 random bits each.
        /// </summary>
        /// <param name="groups">Groups of 20 random bits each (default 4, 80 bits).</param>
        /// <param name="options">Key format; <see cref="KeyOptions.Groups"/> and <see cref="KeyOptions.Normalize"/> are ignored.</param>
        /// <param name="filter">Rejects a candidate when it returns <c>false</c>, e.g. a key already in use.</param>
        /// <param name="maxAttempts">How many candidates to try.</param>
        /// <param name="random">The source of random bytes; <c>null</c> means a cryptographic generator.</param>
        /// <exception cref="Base32KeyException">With <c>GENERATION_FAILED</c> when the filter rejects every candidate.</exception>
        public static string Generate(
            int groups = 4,
            KeyOptions? options = null,
            Func<string, bool>? filter = null,
            int maxAttempts = 100,
            RandomNumberGenerator? random = null)
        {
            if (groups < 1 || maxAttempts < 1)
            {
                throw new ArgumentException($"groups and maxAttempts must be positive, got {groups} and {maxAttempts}");
            }
            var o = KeyOptions.Resolve(options);
            o.CheckEncoding();
            var buffer = new byte[groups * 4];
            var digits = new int[buffer.Length];
            var owned = random is null;
            var rng = random ?? RandomNumberGenerator.Create();
            try
            {
                for (var attempt = 0; attempt < maxAttempts; attempt++)
                {
                    rng.GetBytes(buffer);
                    // 256 is a multiple of 32, so masking keeps the digits uniform.
                    for (var i = 0; i < buffer.Length; i++)
                    {
                        digits[i] = buffer[i] & 31;
                    }
                    var key = EncodeDigits(digits, o, true);
                    if (filter is null || filter(key))
                    {
                        return key;
                    }
                }
            }
            finally
            {
                if (owned)
                {
                    rng.Dispose();
                }
            }
            throw new Base32KeyException(ErrorCodes.GenerationFailed, $"No key accepted by filter after {maxAttempts} attempts");
        }

        private static int CheckTagBytes(int tagBytes)
        {
            if (tagBytes < 4 || tagBytes > 32)
            {
                throw new ArgumentOutOfRangeException(nameof(tagBytes), $"tagBytes must be from 4 to 32, got {tagBytes}");
            }
            return tagBytes;
        }

        internal static byte[] Hmac(byte[] secret, params byte[][] parts)
        {
            if (secret is null || secret.Length == 0)
            {
                throw new ArgumentException("the signing secret must not be empty");
            }
            using var mac = new HMACSHA256(secret);
            for (var i = 0; i < parts.Length - 1; i++)
            {
                mac.TransformBlock(parts[i], 0, parts[i].Length, null, 0);
            }
            var last = parts.Length == 0 ? Array.Empty<byte>() : parts[parts.Length - 1];
            mac.TransformFinalBlock(last, 0, last.Length);
            return mac.Hash!;
        }

        internal static bool FixedTimeEquals(byte[] a, byte[] b)
        {
            if (a.Length != b.Length)
            {
                return false;
            }
            var diff = 0;
            for (var i = 0; i < a.Length; i++)
            {
                diff |= a[i] ^ b[i];
            }
            return diff == 0;
        }

        private static byte[] Tag(byte[] secret, byte[] payload, int n)
        {
            var full = Hmac(secret, payload);
            var tag = new byte[n];
            Buffer.BlockCopy(full, 0, tag, 0, n);
            return tag;
        }

        /// <summary>
        /// Makes a key that carries <paramref name="payload"/> and an HMAC-SHA256 tag of
        /// <paramref name="tagBytes"/> bytes, so only someone with the secret can make valid
        /// keys. The keys are the same as <c>signKey</c> in the npm package.
        /// <see cref="KeyOptions.Grouped"/> is ignored: signed keys are always grouped.
        /// </summary>
        public static string SignKey(byte[] payload, byte[] secret, int tagBytes = DefaultTagBytes, KeyOptions? options = null)
        {
            if (payload is null)
            {
                throw new ArgumentNullException(nameof(payload));
            }
            var n = CheckTagBytes(tagBytes);
            var tag = Tag(secret, payload, n);
            var o = KeyOptions.Resolve(options);
            o.Grouped = true;
            var signed = new byte[payload.Length + n];
            Buffer.BlockCopy(payload, 0, signed, 0, payload.Length);
            Buffer.BlockCopy(tag, 0, signed, payload.Length, n);
            return FromBytes(signed, true, o);
        }

        /// <summary>Same as <see cref="SignKey(byte[], byte[], int, KeyOptions?)"/> with a UTF-8 secret.</summary>
        public static string SignKey(byte[] payload, string secret, int tagBytes = DefaultTagBytes, KeyOptions? options = null) =>
            SignKey(payload, Utf8(secret), tagBytes, options);

        /// <summary>
        /// Checks a key made by <see cref="SignKey(byte[], byte[], int, KeyOptions?)"/> and
        /// returns its payload.
        /// </summary>
        /// <exception cref="Base32KeyException">
        /// The usual codes for a mistyped key, <c>INVALID_SIGNATURE</c> for a well-formed key
        /// that was not signed with the secret.
        /// </exception>
        public static byte[] VerifyKey(string key, byte[] secret, int tagBytes = DefaultTagBytes, KeyOptions? options = null)
        {
            var n = CheckTagBytes(tagBytes);
            var o = KeyOptions.Resolve(options);
            o.Grouped = true;
            var signed = ToBytes(key, true, o);
            if (signed.Length < n)
            {
                throw new Base32KeyException(ErrorCodes.InvalidSignature, "Invalid key: too short to carry a signature");
            }
            var payload = new byte[signed.Length - n];
            var got = new byte[n];
            Buffer.BlockCopy(signed, 0, payload, 0, payload.Length);
            Buffer.BlockCopy(signed, payload.Length, got, 0, n);
            if (!FixedTimeEquals(got, Tag(secret, payload, n)))
            {
                throw new Base32KeyException(ErrorCodes.InvalidSignature, "Invalid key: the signature does not match");
            }
            return payload;
        }

        /// <summary>Same as <see cref="VerifyKey(string, byte[], int, KeyOptions?)"/> with a UTF-8 secret.</summary>
        public static byte[] VerifyKey(string key, string secret, int tagBytes = DefaultTagBytes, KeyOptions? options = null) =>
            VerifyKey(key, Utf8(secret), tagBytes, options);

        internal static byte[] Utf8(string secret) =>
            Encoding.UTF8.GetBytes(secret ?? throw new ArgumentNullException(nameof(secret)));
    }
}
