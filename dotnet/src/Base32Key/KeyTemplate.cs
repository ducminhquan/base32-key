using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Numerics;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Base32Key
{
    /// <summary>
    /// Signs and verifies keys of one <see cref="TemplateDefinition"/>: a voucher with its
    /// campaign, expiry date and amount, or an order number that should not be guessable.
    /// The layout and the keys are the same as <c>base32-key/template</c> in the npm package.
    /// </summary>
    public sealed class KeyTemplate
    {
        private const int MaxFieldBits = 256;
        private const ulong MaxUint = (1UL << 53) - 1;
        private const int FeistelRounds = 10;
        private const string DateFormat = "yyyy-MM-dd";

        private static readonly Regex FieldName = new Regex("^[A-Za-z_][A-Za-z0-9_]*$", RegexOptions.CultureInvariant);
        private static readonly DateTime Epoch = new DateTime(2020, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        private static readonly byte[] FeistelLabel = Encoding.ASCII.GetBytes("B32K");

        private readonly List<Field> _fields = new List<Field>();
        private readonly TemplateDefinition _definition;
        private readonly int _tagBytes;
        private readonly int _bodyBits;
        private readonly int _pad;

        /// <summary>Checks a definition and creates its template.</summary>
        /// <exception cref="ArgumentException">The definition is invalid.</exception>
        public KeyTemplate(TemplateDefinition definition)
        {
            if (definition is null)
            {
                throw new ArgumentNullException(nameof(definition));
            }
            var d = definition.Copy();
            if (d.Id < 0 || d.Id > 255)
            {
                throw new ArgumentException($"id must be an integer from 0 to 255, got {d.Id}");
            }
            var tagBytes = d.TagBytes ?? 5;
            if (!(tagBytes == 0 && d.Encrypt) && (tagBytes < 4 || tagBytes > 32))
            {
                throw new ArgumentException($"tagBytes must be an integer from 4 to 32, got {tagBytes}");
            }
            if (d.Case != null && d.Case != "upper" && d.Case != "lower")
            {
                throw new ArgumentException($"invalid case option: {d.Case}");
            }
            new KeyOptions { Prefix = d.Prefix ?? "" }.CheckPrefix();
            if (d.Fields is null || d.Fields.Count == 0)
            {
                throw new ArgumentException("fields must be a non-empty array");
            }
            var names = new HashSet<string>(StringComparer.Ordinal);
            var total = 0;
            for (var i = 0; i < d.Fields.Count; i++)
            {
                var f = new Field(d.Fields[i], i);
                if (!names.Add(f.Name))
                {
                    throw new ArgumentException("field names must be unique");
                }
                total += f.Width;
                _fields.Add(f);
            }
            if (d.Expires != null && !_fields.Any(f => f.Name == d.Expires && f.Type == "date"))
            {
                throw new ArgumentException($"expires must name a date field, got {d.Expires}");
            }
            if (total > MaxFieldBits)
            {
                throw new ArgumentException($"the fields need {total} bits, more than {MaxFieldBits}");
            }
            _definition = d;
            _tagBytes = tagBytes;
            Groups = (8 + total + 8 * tagBytes + 19) / 20;
            _bodyBits = 20 * Groups - 8 * tagBytes;
            _pad = _bodyBits - 8 - total;
        }

        /// <summary>Reads a JSON definition and creates its template.</summary>
        /// <exception cref="JsonException">The JSON cannot be read.</exception>
        /// <exception cref="ArgumentException">The definition is invalid.</exception>
        public static KeyTemplate Parse(string json)
        {
            if (json is null)
            {
                throw new ArgumentNullException(nameof(json));
            }
            var d = JsonSerializer.Deserialize(json, TemplateJsonContext.Default.TemplateDefinition)
                ?? throw new ArgumentException("the template definition must be a JSON object");
            return new KeyTemplate(d);
        }

        /// <summary>A copy of the definition.</summary>
        public TemplateDefinition Definition => _definition.Copy();

        /// <summary>The number of groups of every key.</summary>
        public int Groups { get; }

        /// <summary>The field names in definition order.</summary>
        public IReadOnlyList<string> FieldNames => _fields.Select(f => f.Name).ToList().AsReadOnly();

        private KeyOptions Options() => new KeyOptions
        {
            Case = _definition.Case == "lower" ? KeyCase.Lower : KeyCase.Upper,
            Prefix = _definition.Prefix ?? "",
        };

        /// <summary>
        /// Makes a key that carries <paramref name="values"/>, one per field: an integer for
        /// a <c>uint</c>, a <see cref="DateTime"/>, <see cref="DateTimeOffset"/> or
        /// <c>"YYYY-MM-DD"</c> string for a <c>date</c>, a string for an <c>enum</c> and a
        /// bool for a <c>bool</c>. <see cref="JsonElement"/> values are accepted too.
        /// </summary>
        /// <exception cref="ArgumentException">A value is missing, unknown or out of range, or the secret is empty.</exception>
        public string Sign(IReadOnlyDictionary<string, object> values, byte[] secret)
        {
            if (values is null)
            {
                throw new ArgumentNullException(nameof(values));
            }
            if (secret is null || secret.Length == 0)
            {
                throw new ArgumentException("the signing secret must not be empty");
            }
            foreach (var name in values.Keys)
            {
                if (!_fields.Any(f => f.Name == name))
                {
                    throw new ArgumentException($"unknown field {name}");
                }
            }
            var body = new BigInteger(_definition.Id);
            foreach (var f in _fields)
            {
                if (!values.TryGetValue(f.Name, out var value))
                {
                    throw new ArgumentException($"missing field {f.Name}");
                }
                body = (body << f.Width) | f.Encode(value);
            }
            body <<= _pad;
            if (_definition.Encrypt)
            {
                body = Feistel(secret, body, _bodyBits, false);
            }
            var key = (body << (8 * _tagBytes)) | Big.FromBytes(Tag(secret, body));
            var hex = Hex.Encode(Big.ToBytes(key, 20 * Groups));
            return Keys.FromHex(hex.Substring(hex.Length - 5 * Groups), Options());
        }

        /// <summary>Same as <see cref="Sign(IReadOnlyDictionary{string, object}, byte[])"/> with a UTF-8 secret.</summary>
        public string Sign(IReadOnlyDictionary<string, object> values, string secret) => Sign(values, Keys.Utf8(secret));

        /// <summary>
        /// Checks a key and returns its values in definition order: <see cref="ulong"/> for a
        /// <c>uint</c>, a UTC <see cref="DateTime"/> for a <c>date</c>, a string for an
        /// <c>enum</c> and a bool for a <c>bool</c>.
        /// </summary>
        /// <param name="key">The key, as typed: spaces, hyphens and case are ignored unless <paramref name="strict"/>.</param>
        /// <param name="secret">The secret the key was signed with.</param>
        /// <param name="today">The date of the expiry check; only the date counts. <c>null</c> means the current UTC date: pass the local date where the key is redeemed.</param>
        /// <param name="strict">Check the key exactly as typed.</param>
        /// <exception cref="Base32KeyException">
        /// The usual codes for a mistyped key; <c>UNKNOWN_TEMPLATE</c> for a key of another
        /// template, <c>INVALID_SIGNATURE</c> for one not signed with the secret and
        /// <c>EXPIRED</c> for one past its expiry date.
        /// </exception>
        public IReadOnlyDictionary<string, object> Verify(string key, byte[] secret, DateTime? today = null, bool strict = false)
        {
            var opts = Options();
            opts.Case = KeyCase.Auto;
            opts.Normalize = !strict;
            opts.Groups = Groups;
            var h = Keys.PaddedHex(key, opts);
            var value = Big.FromBytes(Hex.Decode(h.Length % 2 == 1 ? "0" + h : h));
            var body = value >> (8 * _tagBytes);
            if (!_definition.Encrypt)
            {
                Unpack(body);
            }
            if (secret is null || secret.Length == 0)
            {
                throw new ArgumentException("the signing secret must not be empty");
            }
            if (_tagBytes > 0)
            {
                var got = Big.ToBytes(value & Big.Mask(8 * _tagBytes), 8 * _tagBytes);
                if (!Keys.FixedTimeEquals(got, Tag(secret, body)))
                {
                    throw new Base32KeyException(ErrorCodes.InvalidSignature, "Invalid key: the signature does not match");
                }
            }
            if (_definition.Encrypt)
            {
                body = Feistel(secret, body, _bodyBits, true);
            }
            var values = Unpack(body);
            if (_definition.Expires != null)
            {
                var date = (today ?? DateTime.UtcNow).Date;
                var expires = (DateTime)values[_definition.Expires];
                if (date > expires)
                {
                    throw new Base32KeyException(ErrorCodes.Expired, "Invalid key: it expired on " + expires.ToString(DateFormat, CultureInfo.InvariantCulture));
                }
            }
            return values;
        }

        /// <summary>Same as <see cref="Verify(string, byte[], DateTime?, bool)"/> with a UTF-8 secret.</summary>
        public IReadOnlyDictionary<string, object> Verify(string key, string secret, DateTime? today = null, bool strict = false) =>
            Verify(key, Keys.Utf8(secret), today, strict);

        /// <summary>
        /// Checks a key against several templates and returns the one that fits, with the
        /// key's values. If none fits it throws the <c>INVALID_SIGNATURE</c> error of a
        /// template whose layout fits, or else <c>UNKNOWN_TEMPLATE</c>.
        /// </summary>
        public static TemplateMatch VerifyAny(IEnumerable<KeyTemplate> templates, string key, byte[] secret, DateTime? today = null, bool strict = false)
        {
            if (templates is null)
            {
                throw new ArgumentNullException(nameof(templates));
            }
            Base32KeyException? signatureError = null;
            foreach (var t in templates)
            {
                try
                {
                    return new TemplateMatch(t, t.Verify(key, secret, today, strict));
                }
                catch (Base32KeyException e) when (e.Code == ErrorCodes.InvalidSignature)
                {
                    signatureError = e;
                }
                catch (Base32KeyException e) when (
                    e.Code == ErrorCodes.UnknownTemplate ||
                    e.Code == ErrorCodes.InvalidPrefix ||
                    (e.Code == ErrorCodes.InvalidLength && e.Message.Contains(" groups, got ")))
                {
                    // Another layout: try the next template.
                }
            }
            throw signatureError ?? UnknownTemplate("it matches none of the templates");
        }

        /// <summary>Same as <see cref="VerifyAny(IEnumerable{KeyTemplate}, string, byte[], DateTime?, bool)"/> with a UTF-8 secret.</summary>
        public static TemplateMatch VerifyAny(IEnumerable<KeyTemplate> templates, string key, string secret, DateTime? today = null, bool strict = false) =>
            VerifyAny(templates, key, Keys.Utf8(secret), today, strict);

        private static Base32KeyException UnknownTemplate(string detail) =>
            new Base32KeyException(ErrorCodes.UnknownTemplate, "Invalid key: " + detail);

        private Dictionary<string, object> Unpack(BigInteger body)
        {
            var id = body >> (_bodyBits - 8);
            if (id != _definition.Id || !(body & Big.Mask(_pad)).IsZero)
            {
                throw UnknownTemplate($"it was not made with template {_definition.Id}");
            }
            var rest = body >> _pad;
            var stored = new ulong[_fields.Count];
            for (var i = _fields.Count - 1; i >= 0; i--)
            {
                stored[i] = (ulong)(rest & Big.Mask(_fields[i].Width));
                rest >>= _fields[i].Width;
            }
            var values = new Dictionary<string, object>(StringComparer.Ordinal);
            for (var i = 0; i < _fields.Count; i++)
            {
                values[_fields[i].Name] = _fields[i].Decode(stored[i]) ?? throw UnknownTemplate(_fields[i].Name + " is out of range");
            }
            return values;
        }

        private byte[] Tag(byte[] secret, BigInteger body)
        {
            var full = Keys.Hmac(secret, Big.ToBytes(body, _bodyBits));
            var tag = new byte[_tagBytes];
            Buffer.BlockCopy(full, 0, tag, 0, _tagBytes);
            return tag;
        }

        private static BigInteger RoundValue(byte[] secret, int round, BigInteger x, int xBits, int width)
        {
            var mac = Keys.Hmac(secret, FeistelLabel, new[] { (byte)round }, Big.ToBytes(x, xBits));
            var head = new byte[(width + 7) / 8];
            Buffer.BlockCopy(mac, 0, head, 0, head.Length);
            return Big.FromBytes(head) & Big.Mask(width);
        }

        private static BigInteger Feistel(byte[] secret, BigInteger value, int n, bool decrypt)
        {
            var rightBits = n / 2;
            var leftBits = n - rightBits;
            var left = value >> rightBits;
            var right = value & Big.Mask(rightBits);
            for (var step = 0; step < FeistelRounds; step++)
            {
                var r = decrypt ? FeistelRounds - 1 - step : step;
                if (r % 2 == 0)
                {
                    left ^= RoundValue(secret, r, right, rightBits, leftBits);
                }
                else
                {
                    right ^= RoundValue(secret, r, left, leftBits, rightBits);
                }
            }
            return (left << rightBits) | right;
        }

        private sealed class Field
        {
            public Field(TemplateField spec, int index)
            {
                if (spec is null)
                {
                    throw new ArgumentException($"fields[{index}] must be an object");
                }
                Name = spec.Name ?? "";
                Type = spec.Type ?? "";
                if (!FieldName.IsMatch(Name))
                {
                    throw new ArgumentException($"fields[{index}].name must be an identifier, got \"{Name}\"");
                }
                switch (Type)
                {
                    case "uint":
                        Bits = spec.Bits ?? 0;
                        if (Bits < 1 || Bits > 48)
                        {
                            throw new ArgumentException($"{Name}.bits must be an integer from 1 to 48, got {Bits}");
                        }
                        Unit = spec.Unit ?? 1;
                        if (Unit < 1 || Unit > MaxUint)
                        {
                            throw new ArgumentException($"{Name}.unit must be an integer from 1 to {MaxUint}, got {Unit}");
                        }
                        Width = Bits;
                        var limit = new BigInteger((1UL << Bits) - 1) * Unit;
                        Limit = limit < MaxUint ? (ulong)limit : MaxUint;
                        break;
                    case "date":
                        Bits = spec.Bits ?? 16;
                        if (Bits < 8 || Bits > 24)
                        {
                            throw new ArgumentException($"{Name}.bits must be an integer from 8 to 24, got {Bits}");
                        }
                        Width = Bits;
                        break;
                    case "enum":
                        var list = spec.Values;
                        if (list is null || list.Count < 2 || list.Count > 256 ||
                            list.Any(string.IsNullOrEmpty) || list.Distinct(StringComparer.Ordinal).Count() != list.Count)
                        {
                            throw new ArgumentException($"{Name}.values must be 2 to 256 distinct non-empty strings");
                        }
                        Values = new List<string>(list);
                        Width = BitLength((uint)(list.Count - 1));
                        break;
                    case "bool":
                        Width = 1;
                        break;
                    default:
                        throw new ArgumentException($"fields[{index}].type must be uint, date, enum or bool, got \"{Type}\"");
                }
            }

            public string Name { get; }
            public string Type { get; }
            public int Bits { get; }
            public ulong Unit { get; } = 1;
            public ulong Limit { get; }
            public List<string> Values { get; } = new List<string>();
            public int Width { get; }

            private static int BitLength(uint n)
            {
                var bits = 0;
                while (n > 0)
                {
                    bits++;
                    n >>= 1;
                }
                return bits;
            }

            public BigInteger Encode(object? value)
            {
                value = Unwrap(value);
                switch (Type)
                {
                    case "uint":
                        var n = ToUint(value);
                        if (n > Limit)
                        {
                            throw new ArgumentException($"{Name} must be an integer from 0 to {Limit}, got {n}");
                        }
                        if (n % Unit != 0)
                        {
                            throw new ArgumentException($"{Name} must be a multiple of {Unit}, got {n}");
                        }
                        return n / Unit;
                    case "date":
                        var days = Days(value);
                        if (days < 0 || days >= 1L << Bits)
                        {
                            var last = Epoch.AddDays((1L << Bits) - 1).ToString(DateFormat, CultureInfo.InvariantCulture);
                            throw new ArgumentException($"{Name} must be from 2020-01-01 to {last}, got {Format(value)}");
                        }
                        return days;
                    case "enum":
                        var index = value is string s ? Values.IndexOf(s) : -1;
                        if (index < 0)
                        {
                            throw new ArgumentException($"{Name} must be one of [{string.Join(" ", Values)}], got {Format(value)}");
                        }
                        return index;
                    default:
                        if (value is bool b)
                        {
                            return b ? 1 : 0;
                        }
                        throw new ArgumentException($"{Name} must be true or false, got {Format(value)}");
                }
            }

            // Returns null for an enum index past the list.
            public object? Decode(ulong stored) => Type switch
            {
                "uint" => stored * Unit,
                "date" => Epoch.AddDays(stored),
                "enum" => stored < (ulong)Values.Count ? Values[(int)stored] : null,
                _ => stored == 1,
            };

            private static object? Unwrap(object? value)
            {
                if (value is JsonElement e)
                {
                    switch (e.ValueKind)
                    {
                        case JsonValueKind.Number:
                            return e.TryGetUInt64(out var u) ? u : (object)e.GetDouble();
                        case JsonValueKind.String:
                            return e.GetString();
                        case JsonValueKind.True:
                            return true;
                        case JsonValueKind.False:
                            return false;
                    }
                }
                return value;
            }

            private static string Format(object? value) => value switch
            {
                null => "null",
                DateTime d => d.ToString(DateFormat, CultureInfo.InvariantCulture),
                IFormattable f => f.ToString(null, CultureInfo.InvariantCulture),
                _ => value.ToString() ?? "",
            };

            private ulong ToUint(object? value)
            {
                switch (value)
                {
                    case byte v: return v;
                    case ushort v: return v;
                    case uint v: return v;
                    case ulong v: return v;
                    case sbyte v when v >= 0: return (ulong)v;
                    case short v when v >= 0: return (ulong)v;
                    case int v when v >= 0: return (ulong)v;
                    case long v when v >= 0: return (ulong)v;
                    case double v when v >= 0 && v <= MaxUint && v == Math.Floor(v): return (ulong)v;
                    case float v when v >= 0 && v <= MaxUint && v == Math.Floor(v): return (ulong)v;
                    case decimal v when v >= 0 && v <= MaxUint && v == decimal.Floor(v): return (ulong)v;
                }
                throw new ArgumentException($"{Name} must be a non-negative integer, got {Format(value)}");
            }

            private long Days(object? value)
            {
                DateTime date;
                switch (value)
                {
                    case DateTime d:
                        date = d.Date;
                        break;
                    case DateTimeOffset d:
                        date = d.Date;
                        break;
#if NET6_0_OR_GREATER
                    case DateOnly d:
                        date = d.ToDateTime(TimeOnly.MinValue);
                        break;
#else
                    // DateOnly from a newer runtime, seen through the netstandard2.0 build.
                    case IFormattable d when d.GetType().FullName == "System.DateOnly":
                        date = DateTime.ParseExact(d.ToString(DateFormat, CultureInfo.InvariantCulture), DateFormat, CultureInfo.InvariantCulture);
                        break;
#endif
                    case string s when DateTime.TryParseExact(s, DateFormat, CultureInfo.InvariantCulture, DateTimeStyles.None, out var parsed):
                        date = parsed;
                        break;
                    default:
                        throw new ArgumentException($"{Name} must be a date \"YYYY-MM-DD\", got {Format(value)}");
                }
                return (long)(DateTime.SpecifyKind(date, DateTimeKind.Utc) - Epoch).TotalDays;
            }
        }
    }

    /// <summary>The result of <see cref="KeyTemplate.VerifyAny(IEnumerable{KeyTemplate}, string, byte[], DateTime?, bool)"/>.</summary>
    public sealed class TemplateMatch
    {
        internal TemplateMatch(KeyTemplate template, IReadOnlyDictionary<string, object> values)
        {
            Template = template;
            Values = values;
        }

        /// <summary>The template that fits the key.</summary>
        public KeyTemplate Template { get; }

        /// <summary>The key's values.</summary>
        public IReadOnlyDictionary<string, object> Values { get; }
    }

    internal static class Big
    {
        public static BigInteger Mask(int bits) => (BigInteger.One << bits) - 1;

        // Reads big-endian unsigned bytes.
        public static BigInteger FromBytes(byte[] bytes)
        {
            var le = new byte[bytes.Length + 1];
            for (var i = 0; i < bytes.Length; i++)
            {
                le[i] = bytes[bytes.Length - 1 - i];
            }
            return new BigInteger(le);
        }

        // Writes a non-negative value below 2^bits as ceil(bits / 8) big-endian bytes.
        public static byte[] ToBytes(BigInteger value, int bits)
        {
            var n = (bits + 7) / 8;
            var le = value.ToByteArray();
            var result = new byte[n];
            for (var i = 0; i < n && i < le.Length; i++)
            {
                result[n - 1 - i] = le[i];
            }
            return result;
        }
    }
}
