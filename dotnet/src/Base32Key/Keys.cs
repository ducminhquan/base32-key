using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;

namespace Base32Key
{
    /// <summary>
    /// Encodes values as human-friendly Base32 keys with a check digit per group, such
    /// as <c>222ET-3ZZGN</c>. A port of the base32-key npm package, tested against the
    /// same test vectors, so keys are interchangeable.
    /// </summary>
    public static partial class Keys
    {
        /// <summary>The uppercase alphabet.</summary>
        public const string UpperAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";

        /// <summary>The lowercase alphabet.</summary>
        public const string LowerAlphabet = "abcdefghijkmnpqrstuvwxyz23456789";

        /// <summary>The largest byte length a <c>withLength</c> key can store.</summary>
        public const int MaxLengthPrefixedBytes = 0xfffff;

        private static readonly int[] Crc5Table =
        {
            0, 5, 10, 15, 20, 17, 30, 27, 13, 8, 7, 2, 25, 28, 19, 22,
            26, 31, 16, 21, 14, 11, 4, 1, 23, 18, 29, 24, 3, 6, 9, 12,
        };

        private static readonly Regex LeadingSeparators = new Regex(@"^[\s-]+", RegexOptions.CultureInvariant);
        private static readonly Regex Separators = new Regex(@"[\s-]+", RegexOptions.CultureInvariant);

        /// <summary>The version of this library, such as <c>1.0.0</c>.</summary>
        public static string Version { get; } = ReadVersion();

        private static string ReadVersion()
        {
            var info = typeof(Keys).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "0.0.0";
            var plus = info.IndexOf('+');
            return plus < 0 ? info : info.Substring(0, plus);
        }

        internal static int Crc5(IEnumerable<int> digits)
        {
            var crc = 0;
            foreach (var d in digits)
            {
                crc = Crc5Table[d ^ crc];
            }
            return crc;
        }

        internal static string AddPrefix(string key, string prefix) => prefix.Length == 0 ? key : prefix + "-" + key;

        internal static string RemoveSeparators(string text) => Separators.Replace(text, "");

        /// <summary>Splits text into code points, so that characters outside the BMP stay whole.</summary>
        internal static List<string> CodePoints(string text)
        {
            var result = new List<string>(text.Length);
            for (var i = 0; i < text.Length; i++)
            {
                if (char.IsHighSurrogate(text[i]) && i + 1 < text.Length && char.IsLowSurrogate(text[i + 1]))
                {
                    result.Add(text.Substring(i, 2));
                    i++;
                }
                else
                {
                    result.Add(text[i].ToString());
                }
            }
            return result;
        }

        // Removes the prefix from the front of key; returns null when the key does not start with it.
        internal static string? StripPrefix(string key, KeyOptions o)
        {
            var p = o.Prefix;
            if (p.Length == 0)
            {
                return key;
            }
            if (!o.Normalize)
            {
                return key.StartsWith(p + "-", StringComparison.Ordinal) ? key.Substring(p.Length + 1) : null;
            }
            var cleaned = LeadingSeparators.Replace(key, "");
            if (cleaned.Length >= p.Length && string.Equals(cleaned.Substring(0, p.Length), p, StringComparison.OrdinalIgnoreCase))
            {
                return cleaned.Substring(p.Length);
            }
            return null;
        }

        internal static List<string> SplitKey(string key, KeyOptions o)
        {
            if (!o.Normalize)
            {
                return key.Split('-').ToList();
            }
            var folded = RemoveSeparators(key);
            folded = o.Lower ? folded.ToLowerInvariant() : folded.ToUpperInvariant();
            if (!o.Grouped)
            {
                return new List<string> { folded };
            }
            var size = o.Checked ? 5 : 4;
            var chars = CodePoints(folded);
            var groups = new List<string>();
            for (var i = 0; i < chars.Count; i += size)
            {
                groups.Add(string.Concat(chars.Skip(i).Take(size)));
            }
            if (groups.Count == 0)
            {
                groups.Add("");
            }
            return groups;
        }

        internal static string EncodeDigits(IList<int> digits, KeyOptions o, bool keepLeadingZeros)
        {
            var alphabet = o.Alphabet;
            if (o.Grouped)
            {
                var groups = new List<string>(digits.Count / 4);
                for (var i = 0; i < digits.Count; i += 4)
                {
                    var group = new List<int> { digits[i], digits[i + 1], digits[i + 2], digits[i + 3] };
                    if (o.Checked)
                    {
                        group.Add(Crc5(group));
                    }
                    groups.Add(ToAlphabet(group, alphabet));
                }
                return AddPrefix(string.Join("-", groups), o.Prefix);
            }
            var all = new List<int>(digits);
            if (o.Checked)
            {
                all.Add(Crc5(all));
            }
            var start = 0;
            while (!keepLeadingZeros && start + 1 < all.Count && all[start] == 0)
            {
                start++;
            }
            return AddPrefix(ToAlphabet(all.Skip(start), alphabet), o.Prefix);
        }

        private static string ToAlphabet(IEnumerable<int> digits, string alphabet)
        {
            var sb = new StringBuilder();
            foreach (var d in digits)
            {
                sb.Append(alphabet[d]);
            }
            return sb.ToString();
        }

        private static bool IsHex(string h)
        {
            foreach (var c in h)
            {
                if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')))
                {
                    return false;
                }
            }
            return true;
        }

        /// <summary>Encodes a hex string (an optional <c>0x</c> prefix is allowed) as a key.</summary>
        /// <exception cref="Base32KeyException">With <c>INVALID_HEX</c> when <paramref name="hex"/> is not a hex string.</exception>
        public static string FromHex(string hex, KeyOptions? options = null)
        {
            if (hex is null)
            {
                throw new ArgumentNullException(nameof(hex));
            }
            var o = KeyOptions.Resolve(options);
            o.CheckEncoding();
            var h = hex;
            if (h.StartsWith("0x", StringComparison.Ordinal) || h.StartsWith("0X", StringComparison.Ordinal))
            {
                h = h.Substring(2);
            }
            h = h.ToLowerInvariant();
            if (h.Length == 0 || !IsHex(h))
            {
                throw new Base32KeyException(ErrorCodes.InvalidHex, $"Invalid hex string: \"{hex}\"");
            }
            if (h.Length % 5 != 0)
            {
                h = new string('0', 5 - h.Length % 5) + h;
            }
            var digits = new List<int>(h.Length / 5 * 4);
            for (var i = 0; i < h.Length; i += 5)
            {
                var word = int.Parse(h.Substring(i, 5), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
                digits.Add((word >> 15) & 31);
                digits.Add((word >> 10) & 31);
                digits.Add((word >> 5) & 31);
                digits.Add(word & 31);
            }
            return EncodeDigits(digits, o, false);
        }

        // Decodes one group to hex; returns the error code, or null when the group is valid.
        private static string? DecodeGroup(string group, KeyOptions o, StringBuilder output)
        {
            var alphabet = o.Alphabet;
            var digits = new List<int>(group.Length + 3);
            foreach (var c in group)
            {
                var d = alphabet.IndexOf(c);
                if (d < 0)
                {
                    return ErrorCodes.InvalidCharacter;
                }
                digits.Add(d);
            }
            var size = o.Checked ? 5 : 4;
            if (digits.Count == 0 || (o.Grouped && digits.Count != size))
            {
                return ErrorCodes.InvalidLength;
            }
            if (o.Checked)
            {
                var check = digits[digits.Count - 1];
                digits.RemoveAt(digits.Count - 1);
                if (Crc5(digits) != check)
                {
                    return ErrorCodes.ChecksumMismatch;
                }
            }
            while (digits.Count % 4 != 0)
            {
                digits.Insert(0, 0);
            }
            for (var i = 0; i < digits.Count; i += 4)
            {
                var word = (digits[i] << 15) | (digits[i + 1] << 10) | (digits[i + 2] << 5) | digits[i + 3];
                output.Append(word.ToString("x5", CultureInfo.InvariantCulture));
            }
            return null;
        }

        internal sealed class Analysis
        {
            public string Hex = "";
            public string? Code;
            public List<int> InvalidGroups = new List<int>();
            public int ExpectedGroups;
            public int ActualGroups;

            public bool Valid => Code is null;
        }

        private static Analysis AnalyzeWith(string key, KeyOptions o)
        {
            var result = new Analysis();
            var body = StripPrefix(key, o);
            if (body is null)
            {
                result.Code = ErrorCodes.InvalidPrefix;
                return result;
            }
            var hex = new StringBuilder();
            var groups = SplitKey(body, o);
            for (var i = 0; i < groups.Count; i++)
            {
                var code = DecodeGroup(groups[i], o, hex);
                if (code != null)
                {
                    result.InvalidGroups.Add(i);
                    result.Code ??= code;
                }
            }
            var want = o.Groups;
            if (want > 0 && o.Grouped && groups.Count != want)
            {
                // Flag the missing groups, or the extra ones.
                var lo = Math.Min(groups.Count, want);
                var hi = Math.Max(groups.Count, want);
                for (var i = lo; i < hi; i++)
                {
                    result.InvalidGroups.Add(i);
                }
                result.InvalidGroups.Sort();
                result.Code ??= ErrorCodes.InvalidLength;
                result.ExpectedGroups = want;
                result.ActualGroups = groups.Count;
            }
            result.Hex = hex.ToString();
            return result;
        }

        internal static Analysis Analyze(string key, KeyOptions o)
        {
            if (o.Case != KeyCase.Auto)
            {
                return AnalyzeWith(key, o);
            }
            var upper = o.Clone();
            upper.Case = KeyCase.Upper;
            var first = AnalyzeWith(key, upper);
            if (first.Valid)
            {
                return first;
            }
            var lower = o.Clone();
            lower.Case = KeyCase.Lower;
            var second = AnalyzeWith(key, lower);
            return second.Valid || second.InvalidGroups.Count < first.InvalidGroups.Count ? second : first;
        }

        /// <summary>
        /// Checks a key without throwing. <see cref="KeyOptions.Groups"/> is ignored when it
        /// is negative or the key is not grouped (<see cref="ToHex"/> reports those as errors).
        /// </summary>
        public static ValidationResult Validate(string key, KeyOptions? options = null)
        {
            if (key is null)
            {
                throw new ArgumentNullException(nameof(key));
            }
            var o = KeyOptions.Resolve(options);
            var a = Analyze(key, o);
            return new ValidationResult(a.Valid, a.InvalidGroups.AsReadOnly(), a.Code);
        }

        private static string Describe(string code) => code switch
        {
            ErrorCodes.InvalidCharacter => "a character outside the alphabet",
            ErrorCodes.InvalidLength => "the wrong length",
            _ => "a check digit that does not match",
        };

        internal static string PaddedHex(string key, KeyOptions o)
        {
            if (key is null)
            {
                throw new ArgumentNullException(nameof(key));
            }
            o.CheckPrefix();
            o.CheckGroups();
            var a = Analyze(key, o);
            if (a.Valid)
            {
                return a.Hex;
            }
            if (a.Code == ErrorCodes.InvalidPrefix)
            {
                throw new Base32KeyException(ErrorCodes.InvalidPrefix, $"Invalid key: expected the prefix \"{o.Prefix}\"");
            }
            var groups = a.InvalidGroups.AsReadOnly();
            if (a.ExpectedGroups > 0)
            {
                throw new Base32KeyException(ErrorCodes.InvalidLength, $"Invalid key: expected {a.ExpectedGroups} groups, got {a.ActualGroups}", groups);
            }
            var where = a.InvalidGroups.Count == 1
                ? $"group {a.InvalidGroups[0] + 1} has"
                : "groups " + string.Join(", ", a.InvalidGroups.Select(g => (g + 1).ToString(CultureInfo.InvariantCulture))) + " have";
            throw new Base32KeyException(a.Code!, $"Invalid key: {where} {Describe(a.Code!)}", groups);
        }

        /// <summary>Decodes a key to a lowercase hex string without leading zeros.</summary>
        /// <exception cref="Base32KeyException">The key is invalid; see <see cref="Base32KeyException.InvalidGroups"/>.</exception>
        public static string ToHex(string key, KeyOptions? options = null)
        {
            var h = PaddedHex(key, KeyOptions.Resolve(options)).TrimStart('0');
            return h.Length == 0 ? "0" : h;
        }

        /// <summary>
        /// Encodes bytes. With <paramref name="withLength"/> the first group stores the
        /// byte count, so leading zero bytes survive and cut keys are detected.
        /// </summary>
        public static string FromBytes(byte[] data, bool withLength = false, KeyOptions? options = null)
        {
            if (data is null)
            {
                throw new ArgumentNullException(nameof(data));
            }
            var o = KeyOptions.Resolve(options);
            var h = Hex.Encode(data);
            if (!withLength)
            {
                if (data.Length == 0)
                {
                    throw new ArgumentException("cannot encode empty bytes without withLength");
                }
                return FromHex(h, o);
            }
            if (!o.Grouped)
            {
                throw new ArgumentException("withLength requires grouped keys");
            }
            if (data.Length > MaxLengthPrefixedBytes)
            {
                throw new ArgumentException($"withLength supports at most {MaxLengthPrefixedBytes} bytes");
            }
            if (h.Length % 5 != 0)
            {
                h = new string('0', 5 - h.Length % 5) + h;
            }
            return FromHex(data.Length.ToString("x5", CultureInfo.InvariantCulture) + h, o);
        }

        /// <summary>Decodes a key made by <see cref="FromBytes"/>.</summary>
        /// <exception cref="Base32KeyException">The key is invalid, or (with <paramref name="withLength"/>) cut short or too long.</exception>
        public static byte[] ToBytes(string key, bool withLength = false, KeyOptions? options = null)
        {
            var o = KeyOptions.Resolve(options);
            if (!withLength)
            {
                var hex = ToHex(key, o);
                return Hex.Decode(hex.Length % 2 == 1 ? "0" + hex : hex);
            }
            if (!o.Grouped)
            {
                throw new ArgumentException("withLength requires grouped keys");
            }
            var h = PaddedHex(key, o);
            var n = int.Parse(h.Substring(0, 5), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
            var data = h.Substring(5);
            var expected = (n * 2 + 4) / 5 * 5;
            if (data.Length != expected || data.Substring(0, expected - n * 2).Trim('0').Length != 0)
            {
                throw new Base32KeyException(
                    ErrorCodes.InvalidLength,
                    $"Invalid key: a {n}-byte value needs {expected / 5 + 1} groups, got {h.Length / 5}");
            }
            return Hex.Decode(data.Substring(expected - n * 2));
        }

        /// <summary>
        /// Decodes a key made by <see cref="FromBytes"/> without <c>withLength</c> and
        /// left-pads the result with zero bytes to <paramref name="length"/> bytes, like the
        /// npm package's <c>length</c> option.
        /// </summary>
        /// <exception cref="Base32KeyException">With <c>INVALID_LENGTH</c> when the value needs more bytes.</exception>
        public static byte[] ToBytes(string key, int length, KeyOptions? options = null)
        {
            if (length < 0)
            {
                throw new ArgumentOutOfRangeException(nameof(length), $"length must not be negative, got {length}");
            }
            var data = ToBytes(key, false, options);
            if (data.Length == 1 && data[0] == 0)
            {
                data = Array.Empty<byte>();
            }
            if (data.Length > length)
            {
                throw new Base32KeyException(ErrorCodes.InvalidLength, $"Invalid key: the value needs {data.Length} bytes, more than {length}");
            }
            var result = new byte[length];
            Buffer.BlockCopy(data, 0, result, length - data.Length, data.Length);
            return result;
        }
    }

    internal static class Hex
    {
        public static string Encode(byte[] data)
        {
            var sb = new StringBuilder(data.Length * 2);
            foreach (var b in data)
            {
                sb.Append(b.ToString("x2", CultureInfo.InvariantCulture));
            }
            return sb.ToString();
        }

        public static byte[] Decode(string hex)
        {
            var result = new byte[hex.Length / 2];
            for (var i = 0; i < result.Length; i++)
            {
                result[i] = byte.Parse(hex.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
            }
            return result;
        }
    }
}
