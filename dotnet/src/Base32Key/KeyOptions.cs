using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace Base32Key
{
    /// <summary>The alphabet of a key.</summary>
    public enum KeyCase
    {
        /// <summary>The uppercase alphabet <c>23456789ABCDEFGHJKLMNPQRSTUVWXYZ</c> (default).</summary>
        Upper,

        /// <summary>The lowercase alphabet <c>abcdefghijkmnpqrstuvwxyz23456789</c>.</summary>
        Lower,

        /// <summary>
        /// Decoding only: try the uppercase alphabet, then the lowercase one, and keep
        /// the one whose check digits match. Like <c>case: 'auto'</c> in the npm package.
        /// </summary>
        Auto,
    }

    /// <summary>
    /// Options that control the key format. A new instance is the default:
    /// grouped, checked, uppercase keys.
    /// </summary>
    public sealed class KeyOptions
    {
        private static readonly Regex PrefixPattern = new Regex("^[A-Za-z0-9]*$", RegexOptions.CultureInvariant);

        /// <summary>Split the key into groups of 5 characters joined by hyphens. Default <c>true</c>.</summary>
        public bool Grouped { get; set; } = true;

        /// <summary>Add a check digit to every group (or to the whole key when ungrouped). Default <c>true</c>.</summary>
        public bool Checked { get; set; } = true;

        /// <summary>The alphabet. <see cref="KeyCase.Auto"/> is only allowed when decoding.</summary>
        public KeyCase Case { get; set; } = KeyCase.Upper;

        /// <summary>
        /// Letters and digits put in front of the key, as in <c>LC-222ET-3ZZGN</c>, and
        /// required when decoding. Empty means no prefix.
        /// </summary>
        public string Prefix { get; set; } = "";

        /// <summary>
        /// Decoding only: ignore spaces and hyphens and fold the case, so
        /// <c>"lc 222et 3zzgn"</c> reads as <c>"LC-222ET-3ZZGN"</c>.
        /// </summary>
        public bool Normalize { get; set; }

        /// <summary>
        /// Decoding only, grouped keys: the exact number of groups a key must have;
        /// missing or extra groups give <c>INVALID_LENGTH</c>. Zero means any number.
        /// <see cref="Keys.FormatInput"/> keeps at most this many groups.
        /// </summary>
        public int Groups { get; set; }

        internal bool Lower => Case == KeyCase.Lower;

        internal string Alphabet => Lower ? Keys.LowerAlphabet : Keys.UpperAlphabet;

        internal KeyOptions Clone() => (KeyOptions)MemberwiseClone();

        internal static KeyOptions Resolve(KeyOptions? options) => options?.Clone() ?? new KeyOptions();

        internal void CheckPrefix()
        {
            if (Prefix is null || !PrefixPattern.IsMatch(Prefix))
            {
                throw new ArgumentException($"prefix must contain only letters and digits, got \"{Prefix}\"");
            }
        }

        internal void CheckEncoding()
        {
            CheckPrefix();
            if (Case == KeyCase.Auto)
            {
                throw new ArgumentException("KeyCase.Auto only applies when decoding");
            }
        }

        internal void CheckGroups()
        {
            if (Groups < 0)
            {
                throw new ArgumentException($"groups must not be negative, got {Groups}");
            }
            if (Groups > 0 && !Grouped)
            {
                throw new ArgumentException("the Groups option requires grouped keys");
            }
        }
    }

    /// <summary>The outcome of <see cref="Keys.Validate"/>.</summary>
    public sealed class ValidationResult
    {
        internal ValidationResult(bool valid, IReadOnlyList<int> invalidGroups, string? code)
        {
            Valid = valid;
            InvalidGroups = invalidGroups;
            Code = code;
        }

        /// <summary>Whether the key is valid.</summary>
        public bool Valid { get; }

        /// <summary>The 0-based indexes of the invalid groups.</summary>
        public IReadOnlyList<int> InvalidGroups { get; }

        /// <summary>The first error code (see <see cref="ErrorCodes"/>), or <c>null</c> for a valid key.</summary>
        public string? Code { get; }
    }

    /// <summary>Error codes, the same as the npm package and the other ports.</summary>
    public static class ErrorCodes
    {
        /// <summary>The input is not a hex string.</summary>
        public const string InvalidHex = "INVALID_HEX";

        /// <summary>A group has a character outside the alphabet.</summary>
        public const string InvalidCharacter = "INVALID_CHARACTER";

        /// <summary>A group, or the key, has the wrong length.</summary>
        public const string InvalidLength = "INVALID_LENGTH";

        /// <summary>A check digit does not match.</summary>
        public const string ChecksumMismatch = "CHECKSUM_MISMATCH";

        /// <summary>The key does not start with the expected prefix.</summary>
        public const string InvalidPrefix = "INVALID_PREFIX";

        /// <summary>The key was not signed with the secret.</summary>
        public const string InvalidSignature = "INVALID_SIGNATURE";

        /// <summary>The filter rejected every generated candidate.</summary>
        public const string GenerationFailed = "GENERATION_FAILED";

        /// <summary>The key was not made with the key template.</summary>
        public const string UnknownTemplate = "UNKNOWN_TEMPLATE";

        /// <summary>The key template's expiry date has passed.</summary>
        public const string Expired = "EXPIRED";
    }

    /// <summary>
    /// Invalid input: a mistyped, forged or expired key. <see cref="Code"/> is one of
    /// <see cref="ErrorCodes"/> and <see cref="InvalidGroups"/> holds 0-based group indexes.
    /// Wrong options and other programming errors throw <see cref="ArgumentException"/>.
    /// </summary>
    public sealed class Base32KeyException : FormatException
    {
        /// <summary>Creates an exception.</summary>
        public Base32KeyException(string code, string message, IReadOnlyList<int>? invalidGroups = null)
            : base(message)
        {
            Code = code;
            InvalidGroups = invalidGroups ?? Array.Empty<int>();
        }

        /// <summary>The error code, one of <see cref="ErrorCodes"/>.</summary>
        public string Code { get; }

        /// <summary>The 0-based indexes of the invalid groups; empty when the error is not about a group.</summary>
        public IReadOnlyList<int> InvalidGroups { get; }
    }
}
