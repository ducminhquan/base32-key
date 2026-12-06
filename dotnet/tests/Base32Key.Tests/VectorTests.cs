using System.Text;
using System.Text.Json;
using Xunit;

namespace Base32Key.Tests;

/// <summary>Checks every entry of the shared test-vectors.json.</summary>
public class VectorTests
{
    private static readonly JsonElement Vectors = JsonDocument.Parse(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "test-vectors.json"))).RootElement;

    private static IEnumerable<JsonElement> Entries(string name) => Vectors.GetProperty(name).EnumerateArray();

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static bool? Bool(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind is JsonValueKind.True or JsonValueKind.False ? v.GetBoolean() : null;

    private static int[] Ints(JsonElement e, string name) =>
        e.GetProperty(name).EnumerateArray().Select(x => x.GetInt32()).ToArray();

    private static KeyCase ParseCase(string? value) => value switch
    {
        "lower" => KeyCase.Lower,
        "auto" => KeyCase.Auto,
        _ => KeyCase.Upper,
    };

    private static KeyOptions Options(JsonElement e) => new()
    {
        Grouped = Bool(e, "grouped") ?? true,
        Checked = Bool(e, "checked") ?? true,
        Case = ParseCase(Str(e, "case")),
        Prefix = Str(e, "prefix") ?? "",
        Groups = e.TryGetProperty("groups", out var g) ? g.GetInt32() : 0,
    };

    private static Dictionary<string, object> Values(JsonElement e) =>
        e.EnumerateObject().ToDictionary(p => p.Name, p => (object)p.Value);

    private static string Plain(object value) => value switch
    {
        DateTime d => d.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture),
        bool b => b ? "true" : "false",
        _ => Convert.ToString(value, System.Globalization.CultureInfo.InvariantCulture)!,
    };

    [Fact]
    public void Valid()
    {
        foreach (var v in Entries("valid"))
        {
            var hex = v.GetProperty("hex").GetString()!;
            foreach (var keyCase in new[] { "upper", "lower" })
            {
                var keys = v.GetProperty(keyCase);
                var variants = new (string Name, bool Grouped, bool Checked)[]
                {
                    ("grouped", true, true),
                    ("ungrouped", false, true),
                    ("groupedUnchecked", true, false),
                    ("ungroupedUnchecked", false, false),
                };
                foreach (var (name, grouped, isChecked) in variants)
                {
                    var key = keys.GetProperty(name).GetString()!;
                    var o = new KeyOptions { Grouped = grouped, Checked = isChecked, Case = ParseCase(keyCase) };
                    Assert.Equal(key, Keys.FromHex(hex, o));
                    Assert.Equal(hex, Keys.ToHex(key, o));
                    Assert.True(Keys.Validate(key, o).Valid);
                    o.Case = KeyCase.Auto;
                    if (isChecked)
                    {
                        Assert.Equal(hex, Keys.ToHex(key, o));
                    }
                }
            }
        }
    }

    [Fact]
    public void Invalid()
    {
        foreach (var v in Entries("invalid"))
        {
            var key = v.GetProperty("key").GetString()!;
            var code = v.GetProperty("code").GetString();
            var groups = Ints(v, "invalidGroups");
            var e = Assert.Throws<Base32KeyException>(() => Keys.ToHex(key));
            Assert.Equal(code, e.Code);
            Assert.Equal(groups, e.InvalidGroups);
            var result = Keys.Validate(key);
            Assert.False(result.Valid);
            Assert.Equal(code, result.Code);
            Assert.Equal(groups, result.InvalidGroups);
        }
    }

    [Fact]
    public void BytesWithLength()
    {
        foreach (var v in Entries("bytes"))
        {
            var data = Convert.FromHexString(v.GetProperty("hex").GetString()!);
            var key = v.GetProperty("withLength").GetString()!;
            Assert.Equal(key, Keys.FromBytes(data, withLength: true));
            Assert.Equal(data, Keys.ToBytes(key, withLength: true));
        }
    }

    [Fact]
    public void Signed()
    {
        foreach (var v in Entries("signed"))
        {
            var payload = Convert.FromHexString(v.GetProperty("payloadHex").GetString()!);
            var secret = v.GetProperty("secret").GetString()!;
            var tagBytes = v.GetProperty("tagBytes").GetInt32();
            var key = v.GetProperty("key").GetString()!;
            var o = Options(v);
            Assert.Equal(key, Keys.SignKey(payload, secret, tagBytes, o));
            Assert.Equal(payload, Keys.VerifyKey(key, Encoding.UTF8.GetBytes(secret), tagBytes, o));
        }
        foreach (var v in Entries("invalidSigned"))
        {
            var e = Assert.Throws<Base32KeyException>(() => Keys.VerifyKey(
                v.GetProperty("key").GetString()!, v.GetProperty("secret").GetString()!, v.GetProperty("tagBytes").GetInt32()));
            Assert.Equal(v.GetProperty("code").GetString(), e.Code);
        }
    }

    [Fact]
    public void Prefixed()
    {
        foreach (var v in Entries("prefixed"))
        {
            var o = Options(v);
            var key = v.GetProperty("key").GetString()!;
            Assert.Equal(key, Keys.FromHex(v.GetProperty("hex").GetString()!, o));
            Assert.Equal(v.GetProperty("hex").GetString(), Keys.ToHex(key, o));
        }
        foreach (var v in Entries("invalidPrefixed"))
        {
            var e = Assert.Throws<Base32KeyException>(() => Keys.ToHex(v.GetProperty("key").GetString()!, Options(v)));
            Assert.Equal(v.GetProperty("code").GetString(), e.Code);
            Assert.Empty(e.InvalidGroups);
        }
    }

    [Fact]
    public void Normalized()
    {
        foreach (var v in Entries("normalized"))
        {
            var o = Options(v);
            o.Normalize = true;
            Assert.Equal(v.GetProperty("hex").GetString(), Keys.ToHex(v.GetProperty("input").GetString()!, o));
        }
    }

    [Fact]
    public void GroupCount()
    {
        foreach (var v in Entries("groupCount"))
        {
            var result = Keys.Validate(v.GetProperty("key").GetString()!, new KeyOptions { Groups = v.GetProperty("groups").GetInt32() });
            Assert.Equal(v.GetProperty("valid").GetBoolean(), result.Valid);
            Assert.Equal(Ints(v, "invalidGroups"), result.InvalidGroups);
            Assert.Equal(Str(v, "code"), result.Code);
        }
    }

    [Fact]
    public void AutoCase()
    {
        var o = new KeyOptions { Case = KeyCase.Auto };
        foreach (var v in Entries("autoCase"))
        {
            var key = v.GetProperty("key").GetString()!;
            if (Str(v, "hex") is { } hex)
            {
                Assert.Equal(hex, Keys.ToHex(key, o));
                continue;
            }
            var e = Assert.Throws<Base32KeyException>(() => Keys.ToHex(key, o));
            Assert.Equal(v.GetProperty("code").GetString(), e.Code);
            Assert.Equal(Ints(v, "invalidGroups"), e.InvalidGroups);
        }
    }

    [Fact]
    public void Formatted()
    {
        foreach (var v in Entries("formatted"))
        {
            var o = Options(v.GetProperty("options"));
            Assert.Equal(v.GetProperty("output").GetString(), Keys.FormatInput(v.GetProperty("input").GetString()!, o));
        }
    }

    [Fact]
    public void Suggestions()
    {
        foreach (var v in Entries("suggestions"))
        {
            var options = v.GetProperty("options");
            var limit = options.TryGetProperty("limit", out var l) ? l.GetInt32() : 5;
            var expected = v.GetProperty("suggestions").EnumerateArray().Select(x => x.GetString()!).ToArray();
            Assert.Equal(expected, Keys.Suggest(v.GetProperty("input").GetString()!, Options(options), limit));
        }
    }

    [Fact]
    public void Templates()
    {
        foreach (var v in Entries("templates"))
        {
            var template = KeyTemplate.Parse(v.GetProperty("definition").GetRawText());
            var secret = v.GetProperty("secret").GetString()!;
            var key = v.GetProperty("key").GetString()!;
            var values = v.GetProperty("values");
            Assert.Equal(key, template.Sign(Values(values), secret));
            var decoded = template.Verify(key, secret, today: new DateTime(2020, 1, 1));
            Assert.Equal(template.FieldNames, decoded.Keys);
            foreach (var p in values.EnumerateObject())
            {
                var expected = p.Value.ValueKind switch
                {
                    JsonValueKind.True => "true",
                    JsonValueKind.False => "false",
                    JsonValueKind.String => p.Value.GetString(),
                    _ => p.Value.GetRawText(),
                };
                Assert.Equal(expected, Plain(decoded[p.Name]));
            }
        }
    }

    [Fact]
    public void InvalidTemplates()
    {
        foreach (var v in Entries("invalidTemplates"))
        {
            var template = KeyTemplate.Parse(v.GetProperty("definition").GetRawText());
            DateTime? today = Str(v, "today") is { } t ? DateTime.Parse(t, System.Globalization.CultureInfo.InvariantCulture) : null;
            var e = Assert.Throws<Base32KeyException>(() =>
                template.Verify(v.GetProperty("key").GetString()!, v.GetProperty("secret").GetString()!, today));
            Assert.Equal(v.GetProperty("code").GetString(), e.Code);
        }
    }

    [Fact]
    public void EveryCategoryIsChecked()
    {
        var checkedNames = new[]
        {
            "$comment", "valid", "invalid", "bytes", "signed", "prefixed", "normalized", "invalidPrefixed",
            "invalidSigned", "groupCount", "autoCase", "formatted", "suggestions", "templates", "invalidTemplates",
        };
        Assert.Empty(Vectors.EnumerateObject().Select(p => p.Name).Except(checkedNames));
    }
}
