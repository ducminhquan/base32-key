using System.Security.Cryptography;
using System.Text.Json;
using Xunit;

namespace Base32Key.Tests;

public class ApiTests
{
    private static readonly byte[] Secret = "s3cret"u8.ToArray();

    [Fact]
    public void ReadmeExamples()
    {
        Assert.Equal("222ET-3ZZGN", Keys.FromHex("c0ffee"));
        Assert.Equal("222ET-3ZZGN", Keys.FromHex("0xC0FFEE"));
        Assert.Equal("c0ffee", Keys.ToHex("222ET-3ZZGN"));
        Assert.Equal("nb99qj", Keys.FromHex("c0ffee", new KeyOptions { Grouped = false, Case = KeyCase.Lower }));
        Assert.Equal("2224C-229ZN", Keys.FromBytes([0x00, 0xff], withLength: true));
        Assert.Equal("LC-222ET-3ZZGN", Keys.FromHex("c0ffee", new KeyOptions { Prefix = "LC" }));
        Assert.Equal("c0ffee", Keys.ToHex("lc 222et 3zzgn", new KeyOptions { Prefix = "LC", Normalize = true }));
        var result = Keys.Validate("222ET", new KeyOptions { Groups = 4 });
        Assert.Equal([1, 2, 3], result.InvalidGroups);
        Assert.Equal(ErrorCodes.InvalidLength, result.Code);
        Assert.Equal("222ET-3ZZ", Keys.FormatInput("222et3zz"));
        Assert.Equal(["222ET-3ZZGN"], Keys.Suggest("222TE-3ZZGN"));
    }

    [Fact]
    public void ErrorMessages()
    {
        var e = Assert.Throws<Base32KeyException>(() => Keys.ToHex("222EX-3ZZGN-2222"));
        Assert.Equal("Invalid key: groups 1, 3 have a check digit that does not match", e.Message);
        e = Assert.Throws<Base32KeyException>(() => Keys.ToHex("222ET-3ZZG0"));
        Assert.Equal("Invalid key: group 2 has a character outside the alphabet", e.Message);
        e = Assert.Throws<Base32KeyException>(() => Keys.ToHex("222ET", new KeyOptions { Groups = 3 }));
        Assert.Equal("Invalid key: expected 3 groups, got 1", e.Message);
        Assert.Equal([1, 2], e.InvalidGroups);
        e = Assert.Throws<Base32KeyException>(() => Keys.FromHex("xyz"));
        Assert.Equal(ErrorCodes.InvalidHex, e.Code);
        Assert.Throws<Base32KeyException>(() => Keys.FromHex(""));
        Assert.IsAssignableFrom<FormatException>(e);
    }

    [Fact]
    public void BadOptions()
    {
        Assert.Throws<ArgumentException>(() => Keys.FromHex("c0ffee", new KeyOptions { Prefix = "L-C" }));
        Assert.Throws<ArgumentException>(() => Keys.FromHex("c0ffee", new KeyOptions { Case = KeyCase.Auto }));
        Assert.Throws<ArgumentException>(() => Keys.ToHex("222ET", new KeyOptions { Groups = -1 }));
        Assert.Throws<ArgumentException>(() => Keys.ToHex("222ET", new KeyOptions { Groups = 1, Grouped = false }));
        Assert.Throws<ArgumentException>(() => Keys.FromBytes([]));
        Assert.Throws<ArgumentException>(() => Keys.FromBytes([1], withLength: true, new KeyOptions { Grouped = false }));
        Assert.Throws<ArgumentOutOfRangeException>(() => Keys.SignKey([1], Secret, tagBytes: 3));
        Assert.Throws<ArgumentException>(() => Keys.SignKey([1], Array.Empty<byte>()));
        Assert.Throws<ArgumentException>(() => Keys.Generate(groups: 0));
    }

    [Fact]
    public void OptionsAreNotChanged()
    {
        var o = new KeyOptions { Case = KeyCase.Auto, Grouped = false };
        Keys.FormatInput("abc", o);
        Keys.Suggest("222TE", o);
        Keys.VerifyKey(Keys.SignKey([1], Secret), Secret, options: o);
        Assert.Equal(KeyCase.Auto, o.Case);
        Assert.False(o.Grouped);
        Assert.False(o.Normalize);
    }

    [Fact]
    public void BytesWithFixedLength()
    {
        Assert.Equal(new byte[] { 0, 0, 0xc0, 0xff, 0xee }, Keys.ToBytes("222ET-3ZZGN", 5));
        Assert.Equal(new byte[4], Keys.ToBytes("22222", 4));
        var e = Assert.Throws<Base32KeyException>(() => Keys.ToBytes("222ET-3ZZGN", 2));
        Assert.Equal(ErrorCodes.InvalidLength, e.Code);
        var cut = Keys.FromBytes([1, 2, 3, 4, 5, 6, 7, 8], withLength: true);
        e = Assert.Throws<Base32KeyException>(() => Keys.ToBytes(cut.Substring(0, cut.Length - 6), withLength: true));
        Assert.Equal(ErrorCodes.InvalidLength, e.Code);
    }

    [Fact]
    public void RandomRoundTrips()
    {
        var random = new Random(42);
        for (var i = 0; i < 500; i++)
        {
            var data = new byte[random.Next(0, 40)];
            random.NextBytes(data);
            var o = new KeyOptions { Case = random.Next(2) == 0 ? KeyCase.Upper : KeyCase.Lower, Prefix = random.Next(2) == 0 ? "" : "AB1" };
            var key = Keys.FromBytes(data, withLength: true, o);
            Assert.Equal(data, Keys.ToBytes(key, withLength: true, o));
            o.Case = KeyCase.Auto;
            o.Normalize = true;
            Assert.Equal(data, Keys.ToBytes(key.ToLowerInvariant().Replace("-", " "), withLength: true, o));
            if (data.Length > 0)
            {
                o = new KeyOptions { Grouped = random.Next(2) == 0, Checked = random.Next(2) == 0 };
                Assert.Equal(Convert.ToHexString(data).TrimStart('0').ToLowerInvariant().PadLeft(1, '0'), Keys.ToHex(Keys.FromBytes(data, false, o), o));
            }
        }
    }

    [Fact]
    public void EverySingleTypoInAGroupIsCaught()
    {
        const string key = "222ET-3ZZGN";
        for (var i = 0; i < key.Length; i++)
        {
            if (key[i] == '-')
            {
                continue;
            }
            foreach (var c in Keys.UpperAlphabet.Where(c => c != key[i]))
            {
                var typo = key.Substring(0, i) + c + key.Substring(i + 1);
                Assert.False(Keys.Validate(typo).Valid, typo);
            }
        }
    }

    [Fact]
    public void NonAsciiInputStaysWhole()
    {
        var o = new KeyOptions { Normalize = true };
        var result = Keys.Validate("😀222ET3ZZGN", o);
        Assert.False(result.Valid);
        Assert.Equal("😀222E-T3ZZG-N", Keys.FormatInput("😀222et3zzgn"));
    }

    private sealed class FixedRandom(byte value) : RandomNumberGenerator
    {
        public override void GetBytes(byte[] data) => Array.Fill(data, value);
    }

    [Fact]
    public void Generate()
    {
        var key = Keys.Generate();
        Assert.Matches("^([2-9A-HJ-NP-Z]{5}-){3}[2-9A-HJ-NP-Z]{5}$", key);
        Assert.True(Keys.Validate(key).Valid);
        Assert.Equal("22222-22222", Keys.Generate(2, random: new FixedRandom(0)));
        var lower = Keys.Generate(1, new KeyOptions { Prefix = "LC", Case = KeyCase.Lower }, random: new FixedRandom(0xff));
        Assert.StartsWith("LC-9999", lower);
        Assert.True(Keys.Validate(lower, new KeyOptions { Prefix = "LC", Case = KeyCase.Lower }).Valid);
        var e = Assert.Throws<Base32KeyException>(() => Keys.Generate(filter: _ => false, maxAttempts: 3));
        Assert.Equal(ErrorCodes.GenerationFailed, e.Code);
        var seen = new HashSet<string>();
        for (var i = 0; i < 100; i++)
        {
            Assert.True(seen.Add(Keys.Generate(1, filter: candidate => !seen.Contains(candidate))));
        }
    }

    [Fact]
    public void SignedKeys()
    {
        var key = Keys.SignKey([0, 0, 1, 0x2a], "s3cret");
        Assert.Equal("222BA-22222-22BCC-8255N-DK73S", key);
        Assert.Equal(new byte[] { 0, 0, 1, 0x2a }, Keys.VerifyKey(key, "s3cret"));
        Assert.Equal(new byte[] { 0, 0, 1, 0x2a }, Keys.VerifyKey(key.ToLowerInvariant(), "s3cret", options: new KeyOptions { Normalize = true }));
        var e = Assert.Throws<Base32KeyException>(() => Keys.VerifyKey(key, "wrong"));
        Assert.Equal(ErrorCodes.InvalidSignature, e.Code);
        e = Assert.Throws<Base32KeyException>(() => Keys.VerifyKey(Keys.FromBytes([1, 2], true), "s3cret"));
        Assert.Equal(ErrorCodes.InvalidSignature, e.Code);
    }

    [Fact]
    public void Templates()
    {
        var definition = KeyTemplatePresets.Voucher();
        definition.Prefix = "LC";
        var voucher = new KeyTemplate(definition);
        Assert.Equal(6, voucher.Groups);
        var values = new Dictionary<string, object>
        {
            ["campaign"] = 12,
            ["expires"] = new DateTime(2026, 12, 31, 15, 0, 0, DateTimeKind.Local),
            ["amount"] = 50000L,
            ["serial"] = 1u,
        };
        var key = voucher.Sign(values, "s3cret");
        Assert.Equal("LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ", key);
        values["expires"] = new DateOnly(2026, 12, 31);
        Assert.Equal(key, voucher.Sign(values, "s3cret"));
        values["expires"] = new DateTimeOffset(2026, 12, 31, 23, 0, 0, TimeSpan.FromHours(7));
        Assert.Equal(key, voucher.Sign(values, "s3cret"));

        var decoded = voucher.Verify("lc 262ec 39y2m 2ej2f 22a2w q352u durhq", "s3cret", new DateTime(2026, 12, 31));
        Assert.Equal(12UL, decoded["campaign"]);
        Assert.Equal(new DateTime(2026, 12, 31), decoded["expires"]);
        Assert.Equal(DateTimeKind.Utc, ((DateTime)decoded["expires"]).Kind);
        Assert.Equal(50000UL, decoded["amount"]);
        Assert.Equal(1UL, decoded["serial"]);

        Assert.Throws<Base32KeyException>(() => voucher.Verify("lc 262ec 39y2m 2ej2f 22a2w q352u durhq", "s3cret", new DateTime(2026, 12, 31), strict: true));
        var e = Assert.Throws<Base32KeyException>(() => voucher.Verify(key, "s3cret", new DateTime(2027, 1, 1)));
        Assert.Equal(ErrorCodes.Expired, e.Code);
        Assert.Equal("Invalid key: it expired on 2026-12-31", e.Message);
    }

    [Theory]
    [InlineData("amount", 50001, "amount must be a multiple of 1000, got 50001")]
    [InlineData("amount", 65536000, "amount must be an integer from 0 to 65535000, got 65536000")]
    [InlineData("amount", -1000, "amount must be a non-negative integer, got -1000")]
    [InlineData("amount", 1.5, "amount must be a non-negative integer, got 1.5")]
    [InlineData("expires", "2019-12-31", "expires must be from 2020-01-01 to 2199-06-06, got 2019-12-31")]
    [InlineData("expires", "2026-2-1", "expires must be a date \"YYYY-MM-DD\", got 2026-2-1")]
    [InlineData("serial", "1", "serial must be a non-negative integer, got 1")]
    public void BadTemplateValues(string name, object value, string message)
    {
        var voucher = new KeyTemplate(KeyTemplatePresets.Voucher());
        var values = new Dictionary<string, object> { ["campaign"] = 1, ["expires"] = "2026-12-31", ["amount"] = 1000, ["serial"] = 1 };
        values[name] = value;
        var e = Assert.Throws<ArgumentException>(() => voucher.Sign(values, Secret));
        Assert.Equal(message, e.Message);
    }

    [Fact]
    public void TemplateFieldChecks()
    {
        var member = new KeyTemplate(KeyTemplatePresets.Member());
        Assert.Equal("missing field tier", Assert.Throws<ArgumentException>(() => member.Sign(new Dictionary<string, object> { ["member"] = 1 }, Secret)).Message);
        Assert.Equal("unknown field x", Assert.Throws<ArgumentException>(() => member.Sign(new Dictionary<string, object> { ["member"] = 1, ["tier"] = "gold", ["x"] = 1 }, Secret)).Message);
        Assert.Equal("tier must be one of [standard silver gold platinum], got diamond", Assert.Throws<ArgumentException>(() => member.Sign(new Dictionary<string, object> { ["member"] = 1, ["tier"] = "diamond" }, Secret)).Message);
        var flags = KeyTemplate.Parse("""{"id":4,"fields":[{"name":"ok","type":"bool"}]}""");
        Assert.Equal("ok must be true or false, got 1", Assert.Throws<ArgumentException>(() => flags.Sign(new Dictionary<string, object> { ["ok"] = 1 }, Secret)).Message);
        Assert.Equal(true, flags.Verify(flags.Sign(new Dictionary<string, object> { ["ok"] = true }, Secret), Secret)["ok"]);
    }

    [Theory]
    [InlineData("""{"id":256,"fields":[{"name":"a","type":"bool"}]}""", "id must be an integer from 0 to 255, got 256")]
    [InlineData("""{"id":1,"fields":[]}""", "fields must be a non-empty array")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"bool"}],"tagBytes":0}""", "tagBytes must be an integer from 4 to 32, got 0")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"bool"}],"tagBytes":33}""", "tagBytes must be an integer from 4 to 32, got 33")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"bool"}],"case":"title"}""", "invalid case option: title")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"bool"}],"prefix":"L-C"}""", "prefix must contain only letters and digits, got \"L-C\"")]
    [InlineData("""{"id":1,"fields":[{"name":"1a","type":"bool"}]}""", "fields[0].name must be an identifier, got \"1a\"")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"bool"},{"name":"a","type":"bool"}]}""", "field names must be unique")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"uint","bits":49}]}""", "a.bits must be an integer from 1 to 48, got 49")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"uint"}]}""", "a.bits must be an integer from 1 to 48, got 0")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"uint","bits":8,"unit":0}]}""", "a.unit must be an integer from 1 to 9007199254740991, got 0")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"date","bits":7}]}""", "a.bits must be an integer from 8 to 24, got 7")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"enum","values":["x"]}]}""", "a.values must be 2 to 256 distinct non-empty strings")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"enum","values":["x","x"]}]}""", "a.values must be 2 to 256 distinct non-empty strings")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"text"}]}""", "fields[0].type must be uint, date, enum or bool, got \"text\"")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"bool"}],"expires":"a"}""", "expires must name a date field, got a")]
    [InlineData("""{"id":1,"fields":[{"name":"a","type":"uint","bits":48},{"name":"b","type":"uint","bits":48},{"name":"c","type":"uint","bits":48},{"name":"d","type":"uint","bits":48},{"name":"e","type":"uint","bits":48},{"name":"f","type":"uint","bits":48}]}""", "the fields need 288 bits, more than 256")]
    public void BadDefinitions(string json, string message)
    {
        Assert.Equal(message, Assert.Throws<ArgumentException>(() => KeyTemplate.Parse(json)).Message);
    }

    [Fact]
    public void ParseRejectsBadJson()
    {
        Assert.ThrowsAny<JsonException>(() => KeyTemplate.Parse("{"));
        Assert.ThrowsAny<JsonException>(() => KeyTemplate.Parse("""{"id":"one","fields":[]}"""));
    }

    [Fact]
    public void VerifyAny()
    {
        var voucher = new KeyTemplate(KeyTemplatePresets.Voucher());
        var activation = new KeyTemplate(KeyTemplatePresets.Activation());
        var member = new KeyTemplate(KeyTemplatePresets.Member());
        var templates = new[] { voucher, activation, member };
        var key = activation.Sign(new Dictionary<string, object> { ["product"] = 7, ["expires"] = "2030-01-01", ["serial"] = 99 }, Secret);
        var match = KeyTemplate.VerifyAny(templates, key, Secret, new DateTime(2026, 1, 1));
        Assert.Same(activation, match.Template);
        Assert.Equal(99UL, match.Values["serial"]);

        var e = Assert.Throws<Base32KeyException>(() => KeyTemplate.VerifyAny(templates, key, "wrong"u8.ToArray()));
        Assert.Equal(ErrorCodes.InvalidSignature, e.Code);
        e = Assert.Throws<Base32KeyException>(() => KeyTemplate.VerifyAny(templates, "222ET-3ZZGN", Secret));
        Assert.Equal(ErrorCodes.UnknownTemplate, e.Code);
        e = Assert.Throws<Base32KeyException>(() => KeyTemplate.VerifyAny(templates, key.Substring(0, 9) + "X" + key.Substring(10), Secret));
        Assert.Equal(ErrorCodes.ChecksumMismatch, e.Code);
    }

    [Fact]
    public void EncryptedOrderNumbersAreDistinctAndRoundTrip()
    {
        var order = KeyTemplate.Parse("""{"id":9,"fields":[{"name":"order","type":"uint","bits":40}],"encrypt":true,"tagBytes":0,"prefix":"DH"}""");
        var keys = new HashSet<string>();
        for (var n = 0; n < 300; n++)
        {
            var key = order.Sign(new Dictionary<string, object> { ["order"] = n }, Secret);
            Assert.True(keys.Add(key));
            Assert.Equal((ulong)n, order.Verify(key, Secret)["order"]);
        }
    }

    [Fact]
    public void DefinitionIsCopied()
    {
        var definition = KeyTemplatePresets.Member();
        var member = new KeyTemplate(definition);
        definition.Fields[0].Bits = 8;
        definition.Prefix = "X";
        Assert.Equal(32, member.Definition.Fields[0].Bits);
        Assert.Null(member.Definition.Prefix);
        Assert.Equal(["member", "tier"], member.FieldNames);
        Assert.Equal(["activation", "member", "voucher"], KeyTemplatePresets.ByName.Keys.OrderBy(k => k));
    }

    [Fact]
    public void VersionMatchesProps()
    {
        Assert.Matches(@"^\d+\.\d+\.\d+$", Keys.Version);
    }
}
