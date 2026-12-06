using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;

namespace Base32Key.Tool
{
    /// <summary>The base32-key command line, with the same commands and options as the npm package's CLI.</summary>
    internal sealed class Cli
    {
        public const string SecretEnv = "BASE32_KEY_SECRET";

        public const string Usage = @"Usage: base32-key <command> [options] [values...]

Commands:
  encode <hex...>       Encode hex strings as keys
  decode <key...>       Decode keys to hex strings
  validate <key...>     Check keys; exit code 1 if any is invalid
  generate              Generate random keys
  sign                  Make keys from a key template (vouchers, ...)
  verify <key...>       Check template keys and print their values

Values are read from standard input, one per line, when none are given.

Options:
  --case <case>         Alphabet: upper (default), lower, or auto when
                        decoding (tries both)
  --lower               Same as --case lower
  --ungrouped           Keys are not split into groups
  --unchecked           Keys have no check digits
  --groups <n>          generate: groups per key (default 4)
                        decode, validate: the key must have exactly n groups
  --normalize           decode: ignore whitespace, case and hyphen placement
  --strict              validate: check the key exactly as typed
  --upper-hex           decode: print uppercase hex
  --count <n>           generate, sign: number of keys (default 1)
  --template <file>     sign, verify: key template definition (JSON)
  --preset <name>       sign, verify: voucher, activation or member
  --prefix <text>       sign, verify: override the template's prefix
  --set <name=value>    sign: a field value (repeat for each field)
  --serial-from <n>     sign: number the keys from n in --serial-field
  --serial-field <name> sign: field that --serial-from fills (default serial)
  --csv                 sign: print CSV with a header: key and fields
  --today <YYYY-MM-DD>  verify: date for the expiry check (default: UTC today)
  --json                Print one JSON object per value
  -h, --help            Show this help
  -v, --version         Show the version

sign and verify read the secret from the BASE32_KEY_SECRET environment variable.";

        private static readonly HashSet<string> BoolOptions = new HashSet<string>(StringComparer.Ordinal)
        {
            "lower", "ungrouped", "unchecked", "normalize", "strict", "upper-hex", "json", "csv", "help", "version",
        };

        private static readonly HashSet<string> ValueOptions = new HashSet<string>(StringComparer.Ordinal)
        {
            "case", "groups", "count", "template", "preset", "prefix", "set", "serial-from", "serial-field", "today",
        };

        private static readonly JsonWriterOptions JsonOptions = new JsonWriterOptions
        {
            Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        };

        private readonly TextReader? _stdin;
        private readonly TextWriter _stdout;
        private readonly TextWriter _stderr;
        private readonly Func<string, string?> _getenv;
        private readonly Dictionary<string, List<string>> _values = new Dictionary<string, List<string>>(StringComparer.Ordinal);
        private readonly HashSet<string> _flags = new HashSet<string>(StringComparer.Ordinal);
        private readonly List<string> _positionals = new List<string>();

        /// <param name="stdin">Standard input, or <c>null</c> when it is a terminal.</param>
        public Cli(TextReader? stdin, TextWriter stdout, TextWriter stderr, Func<string, string?> getenv)
        {
            _stdin = stdin;
            _stdout = stdout;
            _stderr = stderr;
            _getenv = getenv;
        }

        private sealed class UsageException : Exception
        {
            public UsageException(string message)
                : base(message)
            {
            }
        }

        public int Run(IReadOnlyList<string> args)
        {
            var templateCommand = false;
            try
            {
                Parse(args);
                if (_flags.Contains("help"))
                {
                    _stdout.WriteLine(Usage);
                    return 0;
                }
                if (_flags.Contains("version"))
                {
                    _stdout.WriteLine(Keys.Version);
                    return 0;
                }
                if (_positionals.Count == 0)
                {
                    _stderr.WriteLine(Usage);
                    return 2;
                }
                var command = _positionals[0];
                _positionals.RemoveAt(0);
                templateCommand = command == "sign" || command == "verify";
                return command switch
                {
                    "encode" => Encode(),
                    "decode" => Decode(),
                    "validate" => ValidateKeys(),
                    "generate" => Generate(),
                    "sign" => Sign(),
                    "verify" => Verify(),
                    "help" => Help(),
                    "version" => PrintVersion(),
                    _ => throw new UsageException($"Unknown command \"{command}\""),
                };
            }
            catch (Exception e) when (e is UsageException || (templateCommand && (e is ArgumentException || e is JsonException || e is IOException)))
            {
                _stderr.WriteLine($"base32-key: {e.Message}");
                if (!templateCommand && e is UsageException)
                {
                    _stderr.WriteLine();
                    _stderr.WriteLine(Usage);
                }
                return 2;
            }
            catch (ArgumentException e)
            {
                _stderr.WriteLine($"base32-key: {e.Message}");
                return 2;
            }
        }

        private int Help()
        {
            _stdout.WriteLine(Usage);
            return 0;
        }

        private int PrintVersion()
        {
            _stdout.WriteLine(Keys.Version);
            return 0;
        }

        private void Parse(IReadOnlyList<string> args)
        {
            for (var i = 0; i < args.Count; i++)
            {
                var arg = args[i];
                if (arg == "--")
                {
                    _positionals.AddRange(args.Skip(i + 1));
                    return;
                }
                if (arg == "-h")
                {
                    _flags.Add("help");
                    continue;
                }
                if (arg == "-v")
                {
                    _flags.Add("version");
                    continue;
                }
                if (!arg.StartsWith("--", StringComparison.Ordinal))
                {
                    _positionals.Add(arg);
                    continue;
                }
                var name = arg.Substring(2);
                string? value = null;
                var eq = name.IndexOf('=');
                if (eq >= 0)
                {
                    value = name.Substring(eq + 1);
                    name = name.Substring(0, eq);
                }
                if (BoolOptions.Contains(name))
                {
                    if (value != null)
                    {
                        throw new UsageException($"--{name} does not take a value");
                    }
                    _flags.Add(name);
                }
                else if (ValueOptions.Contains(name))
                {
                    if (value is null)
                    {
                        if (i + 1 >= args.Count)
                        {
                            throw new UsageException($"--{name} needs a value");
                        }
                        value = args[++i];
                    }
                    if (!_values.TryGetValue(name, out var list))
                    {
                        _values[name] = list = new List<string>();
                    }
                    list.Add(value);
                }
                else
                {
                    throw new UsageException($"Unknown option \"--{name}\"");
                }
            }
        }

        private string? Value(string name) => _values.TryGetValue(name, out var list) ? list[list.Count - 1] : null;

        private int? PositiveInteger(string name)
        {
            var raw = Value(name);
            if (raw is null)
            {
                return null;
            }
            if (!int.TryParse(raw, NumberStyles.None, CultureInfo.InvariantCulture, out var n) || n < 1)
            {
                throw new UsageException($"--{name} must be a positive integer");
            }
            return n;
        }

        private KeyCase ResolveCase()
        {
            var value = Value("case") ?? (_flags.Contains("lower") ? "lower" : "upper");
            return value switch
            {
                "upper" => KeyCase.Upper,
                "lower" => KeyCase.Lower,
                "auto" => KeyCase.Auto,
                _ => throw new UsageException("--case must be upper, lower or auto"),
            };
        }

        private KeyOptions DecodeOptions() => new KeyOptions
        {
            Grouped = !_flags.Contains("ungrouped"),
            Checked = !_flags.Contains("unchecked"),
            Case = ResolveCase(),
            Groups = PositiveInteger("groups") ?? 0,
        };

        private KeyOptions EncodeOptions()
        {
            var o = DecodeOptions();
            if (o.Case == KeyCase.Auto)
            {
                throw new UsageException("--case auto only applies when decoding");
            }
            o.Groups = 0;
            return o;
        }

        private bool Json => _flags.Contains("json");

        private List<string> ReadValues()
        {
            if (_positionals.Count > 0)
            {
                return _positionals;
            }
            if (_stdin is null)
            {
                throw new UsageException("No values given");
            }
            var values = new List<string>();
            string? line;
            while ((line = _stdin.ReadLine()) != null)
            {
                line = line.Trim();
                if (line.Length > 0)
                {
                    values.Add(line);
                }
            }
            return values;
        }

        private void Print(string text, IEnumerable<KeyValuePair<string, object?>> data)
        {
            _stdout.WriteLine(Json ? ToJson(data) : text);
        }

        private delegate (string Text, List<KeyValuePair<string, object?>> Data) Step(string value);

        private bool _failed;

        private int Each(Step step)
        {
            foreach (var value in ReadValues())
            {
                try
                {
                    var (text, data) = step(value);
                    data.Insert(0, Pair("input", value));
                    Print(text, data);
                }
                catch (Base32KeyException e)
                {
                    ReportFailure(value, e.Message, e.Code);
                }
            }
            return _failed ? 1 : 0;
        }

        private void ReportFailure(string value, string message, string? code)
        {
            _failed = true;
            if (Json)
            {
                _stdout.WriteLine(ToJson(new[] { Pair("input", value), Pair("error", message), Pair("code", code) }));
            }
            else
            {
                _stderr.WriteLine($"{value}: {message}");
            }
        }

        private static KeyValuePair<string, object?> Pair(string name, object? value) => new KeyValuePair<string, object?>(name, value);

        private int Encode()
        {
            var o = EncodeOptions();
            return Each(hex =>
            {
                var key = Keys.FromHex(hex, o);
                return (key, new List<KeyValuePair<string, object?>> { Pair("key", key) });
            });
        }

        private int Decode()
        {
            var o = DecodeOptions();
            o.Normalize = _flags.Contains("normalize");
            var upperHex = _flags.Contains("upper-hex");
            return Each(key =>
            {
                var hex = Keys.ToHex(key, o);
                if (upperHex)
                {
                    hex = hex.ToUpperInvariant();
                }
                return (hex, new List<KeyValuePair<string, object?>> { Pair("hex", hex) });
            });
        }

        private int ValidateKeys()
        {
            var o = DecodeOptions();
            o.Normalize = !_flags.Contains("strict");
            return Each(key =>
            {
                var result = Keys.Validate(key, o);
                var data = new List<KeyValuePair<string, object?>>
                {
                    Pair("valid", result.Valid),
                    Pair("invalidGroups", result.InvalidGroups),
                };
                if (result.Valid)
                {
                    return ($"{key}: valid", data);
                }
                _failed = true;
                data.Add(Pair("code", result.Code));
                var where = string.Join(", ", result.InvalidGroups.Select(g => (g + 1).ToString(CultureInfo.InvariantCulture)));
                var noun = result.InvalidGroups.Count == 1 ? "group" : "groups";
                return ($"{key}: invalid ({result.Code}) in {noun} {where}", data);
            });
        }

        private int Generate()
        {
            var o = EncodeOptions();
            var groups = PositiveInteger("groups") ?? 4;
            var count = PositiveInteger("count") ?? 1;
            for (var i = 0; i < count; i++)
            {
                var key = Keys.Generate(groups, o);
                Print(key, new[] { Pair("key", key) });
            }
            return 0;
        }

        private KeyTemplate LoadTemplate()
        {
            var file = Value("template");
            var preset = Value("preset");
            TemplateDefinition definition;
            if (file != null && preset != null)
            {
                throw new UsageException("Use --template or --preset, not both");
            }
            if (file != null)
            {
                definition = KeyTemplate.Parse(File.ReadAllText(file)).Definition;
            }
            else if (preset != null)
            {
                if (!KeyTemplatePresets.ByName.TryGetValue(preset, out var make))
                {
                    throw new UsageException("--preset must be " + string.Join(", ", KeyTemplatePresets.ByName.Keys));
                }
                definition = make();
            }
            else
            {
                throw new UsageException("sign and verify need --template or --preset");
            }
            if (Value("prefix") is { } prefix)
            {
                definition.Prefix = prefix;
            }
            return new KeyTemplate(definition);
        }

        private string ReadSecret()
        {
            var secret = _getenv(SecretEnv);
            if (string.IsNullOrEmpty(secret))
            {
                throw new UsageException($"Set the signing secret in the {SecretEnv} environment variable");
            }
            return secret!;
        }

        private static string Plain(object? value) => value switch
        {
            null => "",
            DateTime d => d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
            bool b => b ? "true" : "false",
            IFormattable f => f.ToString(null, CultureInfo.InvariantCulture),
            _ => value.ToString() ?? "",
        };

        // Turns --set name=value into typed values for the template's fields.
        private static Dictionary<string, object> ParseValues(TemplateDefinition definition, IEnumerable<string> assignments)
        {
            var values = new Dictionary<string, object>(StringComparer.Ordinal);
            foreach (var assignment in assignments)
            {
                var eq = assignment.IndexOf('=');
                if (eq < 1)
                {
                    throw new UsageException($"--set takes name=value, got {assignment}");
                }
                var name = assignment.Substring(0, eq);
                var raw = assignment.Substring(eq + 1);
                var field = definition.Fields.FirstOrDefault(f => f.Name == name)
                    ?? throw new UsageException($"Unknown field {name}");
                object value = raw;
                if (field.Type == "uint" && ulong.TryParse(raw, NumberStyles.None, CultureInfo.InvariantCulture, out var n))
                {
                    value = n;
                }
                else if (field.Type == "bool" && (raw == "true" || raw == "false"))
                {
                    value = raw == "true";
                }
                values[name] = value;
            }
            return values;
        }

        private static readonly char[] CsvSpecial = { '"', ',', '\n', '\r' };

        private static string CsvCell(string text) =>
            text.IndexOfAny(CsvSpecial) >= 0 ? "\"" + text.Replace("\"", "\"\"") + "\"" : text;

        private int Sign()
        {
            var template = LoadTemplate();
            var secret = ReadSecret();
            var fields = template.FieldNames;
            var values = ParseValues(template.Definition, _values.TryGetValue("set", out var set) ? set : new List<string>());
            var count = PositiveInteger("count") ?? 1;
            long? serialFrom = null;
            if (Value("serial-from") is { } raw)
            {
                if (!long.TryParse(raw, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var start))
                {
                    throw new UsageException("--serial-from must be an integer");
                }
                serialFrom = start;
            }
            if (count > 1 && serialFrom is null)
            {
                throw new UsageException("--count needs --serial-from, so that every key is different");
            }
            var serialField = Value("serial-field") ?? "serial";
            var csv = _flags.Contains("csv");
            if (csv)
            {
                _stdout.WriteLine(string.Join(",", fields.Prepend("key").Select(CsvCell)));
            }
            for (var i = 0; i < count; i++)
            {
                var v = new Dictionary<string, object>(values, StringComparer.Ordinal);
                if (serialFrom is { } from)
                {
                    v[serialField] = from + i;
                }
                var key = template.Sign(v, secret);
                if (csv)
                {
                    _stdout.WriteLine(string.Join(",", new[] { key }.Concat(fields.Select(f => Plain(v[f]))).Select(CsvCell)));
                }
                else if (Json)
                {
                    var plain = fields.Select(f => Pair(f, v[f])).ToList();
                    _stdout.WriteLine(ToJson(new[] { Pair("key", key), Pair("values", plain) }));
                }
                else
                {
                    _stdout.WriteLine(key);
                }
            }
            return 0;
        }

        private int Verify()
        {
            var template = LoadTemplate();
            var secret = ReadSecret();
            DateTime? today = null;
            if (Value("today") is { } raw)
            {
                if (!DateTime.TryParseExact(raw, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var parsed))
                {
                    throw new UsageException($"--today must be a date \"YYYY-MM-DD\", got {raw}");
                }
                today = parsed;
            }
            foreach (var key in ReadValues())
            {
                try
                {
                    var values = template.Verify(key, secret, today);
                    if (Json)
                    {
                        var plain = values.Select(p => Pair(p.Key, p.Value)).ToList();
                        _stdout.WriteLine(ToJson(new[] { Pair("input", key), Pair("values", plain) }));
                    }
                    else
                    {
                        _stdout.WriteLine($"{key}: valid " + string.Join(" ", values.Select(p => $"{p.Key}={Plain(p.Value)}")));
                    }
                }
                catch (Base32KeyException e)
                {
                    ReportFailure(key, e.Message, e.Code);
                }
            }
            return _failed ? 1 : 0;
        }

        private static string ToJson(IEnumerable<KeyValuePair<string, object?>> data)
        {
            using var stream = new MemoryStream();
            using (var writer = new Utf8JsonWriter(stream, JsonOptions))
            {
                WriteObject(writer, data);
            }
            return Encoding.UTF8.GetString(stream.ToArray());
        }

        private static void WriteObject(Utf8JsonWriter writer, IEnumerable<KeyValuePair<string, object?>> data)
        {
            writer.WriteStartObject();
            foreach (var pair in data)
            {
                writer.WritePropertyName(pair.Key);
                WriteValue(writer, pair.Value);
            }
            writer.WriteEndObject();
        }

        private static void WriteValue(Utf8JsonWriter writer, object? value)
        {
            switch (value)
            {
                case null:
                    writer.WriteNullValue();
                    break;
                case string s:
                    writer.WriteStringValue(s);
                    break;
                case bool b:
                    writer.WriteBooleanValue(b);
                    break;
                case int n:
                    writer.WriteNumberValue(n);
                    break;
                case long n:
                    writer.WriteNumberValue(n);
                    break;
                case ulong n:
                    writer.WriteNumberValue(n);
                    break;
                case DateTime d:
                    writer.WriteStringValue(Plain(d));
                    break;
                case IEnumerable<KeyValuePair<string, object?>> obj:
                    WriteObject(writer, obj);
                    break;
                case IEnumerable list:
                    writer.WriteStartArray();
                    foreach (var item in list)
                    {
                        WriteValue(writer, item);
                    }
                    writer.WriteEndArray();
                    break;
                default:
                    writer.WriteStringValue(Plain(value));
                    break;
            }
        }
    }
}
