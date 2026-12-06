using Base32Key.Tool;
using Xunit;

namespace Base32Key.Tests;

public class CliTests
{
    private static (int Code, string Out, string Err) Run(string[] args, string? stdin = null, string? secret = null)
    {
        var stdout = new StringWriter { NewLine = "\n" };
        var stderr = new StringWriter { NewLine = "\n" };
        var env = new Dictionary<string, string?> { [Cli.SecretEnv] = secret };
        var cli = new Cli(stdin is null ? null : new StringReader(stdin), stdout, stderr, name => env.GetValueOrDefault(name));
        return (cli.Run(args), stdout.ToString(), stderr.ToString());
    }

    [Fact]
    public void EncodeDecodeValidate()
    {
        Assert.Equal((0, "222ET-3ZZGN\n", ""), Run(["encode", "c0ffee"]));
        Assert.Equal((0, "nb99qj\n", ""), Run(["encode", "--case", "lower", "--ungrouped", "c0ffee"]));
        Assert.Equal((0, "C0FFEE\n", ""), Run(["decode", "--normalize", "--upper-hex", "222et 3zzgn"]));
        Assert.Equal((0, "c0ffee\n", ""), Run(["decode", "--case=auto", "aaan3-b99qw"]));
        Assert.Equal((0, "222ET-3ZZGN: valid\n", ""), Run(["validate", "222ET-3ZZGN"]));
        Assert.Equal((1, "222ET-3ZZGX: invalid (CHECKSUM_MISMATCH) in group 2\n", ""), Run(["validate", "222ET-3ZZGX"]));
        Assert.Equal((1, "222ET: invalid (INVALID_LENGTH) in groups 2, 3\n", ""), Run(["validate", "--groups", "3", "222ET"]));
    }

    [Fact]
    public void ReadsStandardInput()
    {
        Assert.Equal((0, "222ET-3ZZGN\n22237-22222\n", ""), Run(["encode"], "c0ffee\n\n 100000 \n"));
        var (code, _, err) = Run(["encode"]);
        Assert.Equal(2, code);
        Assert.Contains("No values given", err);
    }

    [Fact]
    public void Json()
    {
        Assert.Equal((0, "{\"input\":\"c0ffee\",\"key\":\"222ET-3ZZGN\"}\n", ""), Run(["encode", "--json", "c0ffee"]));
        Assert.Equal(
            (1, "{\"input\":\"222ET-3ZZGX\",\"valid\":false,\"invalidGroups\":[1],\"code\":\"CHECKSUM_MISMATCH\"}\n", ""),
            Run(["validate", "--json", "222ET-3ZZGX"]));
        Assert.Equal(
            (1, "{\"input\":\"zz\",\"error\":\"Invalid hex string: \\\"zz\\\"\",\"code\":\"INVALID_HEX\"}\n", ""),
            Run(["encode", "--json", "zz"]));
    }

    [Fact]
    public void Errors()
    {
        var (code, _, err) = Run(["decode", "222ET-3ZZGX"]);
        Assert.Equal(1, code);
        Assert.Equal("222ET-3ZZGX: Invalid key: group 2 has a check digit that does not match\n", err);
        Assert.Equal(2, Run(["frobnicate"]).Code);
        Assert.Equal(2, Run(["encode", "--case", "auto", "c0ffee"]).Code);
        Assert.Equal(2, Run(["encode", "--bogus", "c0ffee"]).Code);
        Assert.Equal(2, Run(["generate", "--count", "0"]).Code);
        Assert.Equal(2, Run([]).Code);
    }

    [Fact]
    public void HelpAndVersion()
    {
        Assert.StartsWith("Usage: base32-key", Run(["--help"]).Out);
        Assert.StartsWith("Usage: base32-key", Run(["-h"]).Out);
        Assert.Equal(Keys.Version + "\n", Run(["--version"]).Out);
        Assert.Equal(Keys.Version + "\n", Run(["-v"]).Out);
    }

    [Fact]
    public void Generate()
    {
        var (code, output, _) = Run(["generate", "--count", "3", "--groups", "2", "--lower"]);
        Assert.Equal(0, code);
        var keys = output.TrimEnd('\n').Split('\n');
        Assert.Equal(3, keys.Length);
        Assert.All(keys, k => Assert.True(Keys.Validate(k, new KeyOptions { Case = KeyCase.Lower, Groups = 2 }).Valid));
    }

    [Fact]
    public void SignAndVerify()
    {
        string[] voucher = ["--preset", "voucher", "--prefix", "LC"];
        string[] values = ["--set", "campaign=12", "--set", "expires=2026-12-31", "--set", "amount=50000"];
        Assert.Equal(
            (0, "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ\n", ""),
            Run(["sign", .. voucher, .. values, "--set", "serial=1"], secret: "s3cret"));

        var (code, csv, _) = Run(["sign", .. voucher, .. values, "--serial-from", "1", "--count", "2", "--csv"], secret: "s3cret");
        Assert.Equal(0, code);
        var lines = csv.TrimEnd('\n').Split('\n');
        Assert.Equal("key,campaign,expires,amount,serial", lines[0]);
        Assert.Equal("LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ,12,2026-12-31,50000,1", lines[1]);
        Assert.EndsWith(",12,2026-12-31,50000,2", lines[2]);

        Assert.Equal(
            (0, "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ: valid campaign=12 expires=2026-12-31 amount=50000 serial=1\n", ""),
            Run(["verify", .. voucher, "--today", "2026-12-01", "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"], secret: "s3cret"));
        Assert.Equal(
            (0, "{\"input\":\"LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ\",\"values\":{\"campaign\":12,\"expires\":\"2026-12-31\",\"amount\":50000,\"serial\":1}}\n", ""),
            Run(["verify", .. voucher, "--json", "--today", "2026-12-01", "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"], secret: "s3cret"));
        Assert.Equal(
            (1, "{\"input\":\"LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ\",\"error\":\"Invalid key: it expired on 2026-12-31\",\"code\":\"EXPIRED\"}\n", ""),
            Run(["verify", .. voucher, "--json", "--today", "2027-01-01", "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"], secret: "s3cret"));
        var wrong = Run(["verify", .. voucher, "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"], secret: "wrong");
        Assert.Equal(1, wrong.Code);
        Assert.Contains("signature does not match", wrong.Err);
    }

    [Fact]
    public void SignFromTemplateFile()
    {
        var file = Path.GetTempFileName();
        try
        {
            File.WriteAllText(file, """{"id":9,"fields":[{"name":"order","type":"uint","bits":40}],"encrypt":true,"tagBytes":0,"prefix":"DH"}""");
            Assert.Equal((0, "DH-TPV5H-CLKPF-GL6QP\n", ""), Run(["sign", "--template", file, "--set", "order=12345"], secret: "s3cret"));
            Assert.Equal(
                (0, "{\"key\":\"DH-TPV5H-CLKPF-GL6QP\",\"values\":{\"order\":12345}}\n", ""),
                Run(["sign", "--template", file, "--set", "order=12345", "--json"], secret: "s3cret"));
        }
        finally
        {
            File.Delete(file);
        }
    }

    [Theory]
    [InlineData(null, new[] { "sign", "--preset", "member" }, "BASE32_KEY_SECRET")]
    [InlineData("s", new[] { "sign" }, "need --template or --preset")]
    [InlineData("s", new[] { "sign", "--preset", "gift" }, "--preset must be")]
    [InlineData("s", new[] { "sign", "--preset", "member", "--set", "tier" }, "--set takes name=value")]
    [InlineData("s", new[] { "sign", "--preset", "member", "--set", "x=1" }, "Unknown field x")]
    [InlineData("s", new[] { "sign", "--preset", "member", "--set", "member=1", "--set", "tier=gold", "--count", "2" }, "--count needs --serial-from")]
    [InlineData("s", new[] { "sign", "--preset", "member", "--set", "member=-1", "--set", "tier=gold" }, "member must be a non-negative integer")]
    [InlineData("s", new[] { "verify", "--preset", "member", "--today", "tomorrow", "x" }, "--today must be a date")]
    [InlineData("s", new[] { "sign", "--template", "/nonexistent/t.json" }, "t.json")]
    public void TemplateUsageErrors(string? secret, string[] args, string message)
    {
        var (code, _, err) = Run(args, secret: secret);
        Assert.Equal(2, code);
        Assert.Contains(message, err);
        Assert.DoesNotContain("Usage:", err);
    }
}
