# Base32Key for .NET

A C# port of [base32-key](https://github.com/ducminhquan/base32-key): human-friendly keys such as `222ET-3ZZGN` with no look-alike characters and a check digit in every group of five, so a typo points at the exact group. Same alphabets, same check digits, same keys as the npm package and the Python and Go ports. It is tested against the shared [test-vectors.json](https://github.com/ducminhquan/base32-key/blob/master/test-vectors.json), so a key made in JavaScript decodes in C# and the other way round.

```sh
dotnet add package Base32Key
```

Targets .NET Standard 2.0 (so .NET Framework 4.6.2+, Unity, Xamarin and every .NET Core / .NET) and .NET 10, where it is trimming and Native AOT compatible. The only dependency, on .NET Standard 2.0, is System.Text.Json.

```csharp
using Base32Key;

Keys.FromHex("c0ffee");                       // "222ET-3ZZGN"
Keys.ToHex("222ET-3ZZGN");                    // "c0ffee"
Keys.FromHex("c0ffee", new KeyOptions { Grouped = false, Case = KeyCase.Lower }); // "nb99qj"
Keys.FromBytes(new byte[] { 0x00, 0xff }, withLength: true);                     // "2224C-229ZN"
Keys.Validate("222ET-3ZZGX");                 // Valid = false, InvalidGroups = [1], Code = "CHECKSUM_MISMATCH"

try
{
    Keys.ToHex("222ET-3ZZGX");
}
catch (Base32KeyException e)
{
    Console.WriteLine($"{e.Code} {string.Join(",", e.InvalidGroups)}"); // CHECKSUM_MISMATCH 1
}
```

`Base32KeyException` (a `FormatException`) means the input is wrong: a mistyped, forged or expired key. Its `Code` is one of `ErrorCodes` and `InvalidGroups` holds 0-based group indexes. Wrong options and other programming errors throw `ArgumentException`.

### Random and signed keys

```csharp
Keys.Generate();                              // e.g. "K7RQX-2HMTD-9WCJA-PNE4F" (80 random bits)
Keys.Generate(groups: 3, new KeyOptions { Prefix = "LC" }, filter: key => !used.Contains(key));

var key = Keys.SignKey(new byte[] { 0, 0, 1, 0x2a }, "s3cret"); // "222BA-22222-22BCC-8255N-DK73S"
Keys.VerifyKey(key, "s3cret");                // { 0, 0, 1, 0x2a }
Keys.VerifyKey(key, "wrong");                 // throws Base32KeyException, Code "INVALID_SIGNATURE"
```

`Generate` uses a cryptographic random number generator. Signed keys are the same as `signKey` in the npm package: an HMAC-SHA256 tag of `tagBytes` bytes (4 to 32, default 5). Secrets are bytes, or strings read as UTF-8.

### Key templates: vouchers, activation codes, order numbers

A key template packs typed fields into a signed key, so a voucher carries its campaign, expiry date and amount and a shop can check it offline. The definitions, layout and keys are the same as `base32-key/template` in the npm package (see [SPEC.md](https://github.com/ducminhquan/base32-key/blob/master/SPEC.md#key-templates)).

```csharp
var definition = KeyTemplatePresets.Voucher();
definition.Prefix = "LC";
var voucher = new KeyTemplate(definition);

var key = voucher.Sign(new Dictionary<string, object>
{
    ["campaign"] = 12,
    ["expires"] = "2026-12-31",
    ["amount"] = 50000,
    ["serial"] = 1,
}, "s3cret");
// "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"

var values = voucher.Verify(key, "s3cret");
// campaign = 12UL, expires = 2026-12-31 (DateTime, UTC), amount = 50000UL, serial = 1UL

// Order numbers that do not reveal how many orders there are: encrypted, no tag.
var order = KeyTemplate.Parse("""
    { "id": 9, "fields": [{ "name": "order", "type": "uint", "bits": 40 }],
      "encrypt": true, "tagBytes": 0, "prefix": "DH" }
    """);
order.Sign(new Dictionary<string, object> { ["order"] = 12345 }, "s3cret"); // "DH-TPV5H-CLKPF-GL6QP"
```

- Fields are `uint` (`bits` 1 to 48, optional `unit` such as 1000 for amounts in dong), `date` (16 bits by default, up to 2199), `enum` (a list of strings) and `bool`. `Sign` takes any integer type for a `uint`; a `DateTime`, `DateTimeOffset`, `DateOnly` or `"YYYY-MM-DD"` string for a `date`; a string for an `enum`; a bool for a `bool`; and `JsonElement` values. `Verify` returns `ulong`, UTC `DateTime`, `string` and `bool`, in definition order.
- `Verify` throws `Base32KeyException` with `INVALID_SIGNATURE` for a forged key, `UNKNOWN_TEMPLATE` for a key of another template and `EXPIRED` after the `expires` field's date. Pass `today:` with the local date where the key is redeemed; the default is the current UTC date. Input is normalized unless `strict: true`.
- `KeyTemplate.VerifyAny(templates, key, secret)` checks a key against several templates and returns the template that fits with the values.
- The presets are `KeyTemplatePresets.Voucher()`, `Activation()` and `Member()`; each call returns a new `TemplateDefinition` to change before use, for example `Encrypt = true` or `TagBytes = 8`.

### Options

`KeyOptions` has the same defaults as the npm package:

- `Grouped`, `Checked`, `Case` (`KeyCase.Upper` or `KeyCase.Lower`; decoding also takes `KeyCase.Auto`, which tries both): the key format.
- `Prefix`: letters and digits put in front, e.g. `Keys.FromHex("c0ffee", new KeyOptions { Prefix = "LC" })` gives `"LC-222ET-3ZZGN"`. Decoding requires it and throws `INVALID_PREFIX` otherwise.
- `Normalize` (decoding only): ignore spaces and hyphens and fold the case, so `"lc 222et 3zzgn"` with `Prefix = "LC"` decodes to `"c0ffee"`.
- `Groups` (decoding): the key must have exactly that many groups, e.g. `Keys.Validate("222ET", new KeyOptions { Groups = 4 })` gives `InvalidGroups = [1, 2, 3]` and `INVALID_LENGTH`.
- `Keys.ToBytes(key, length)` left-pads the result with zero bytes to that size.

### Input fields

```csharp
Keys.FormatInput("222et3zz");                 // "222ET-3ZZ", while the user types
Keys.FormatInput("222et3zzgn22", new KeyOptions { Groups = 2 }); // "222ET-3ZZGN"
Keys.Suggest("222TE-3ZZGN");                  // ["222ET-3ZZGN"]: "Did you mean ...?"
```

`Suggest` repairs each invalid group by swapping two neighbouring characters or replacing a look-alike (2/Z, 5/S, 8/B, U/V/Y, 0/O/D/Q …), and returns at most `limit` keys (default 5).

### Command line

```sh
dotnet tool install -g Base32Key.Tool

base32-key encode c0ffee                      # 222ET-3ZZGN
base32-key decode --normalize "222et 3zzgn"  # c0ffee
base32-key validate --groups 4 K7RQX-2HMTD-9WCJA-PNE4F
base32-key generate --count 5
BASE32_KEY_SECRET=... base32-key sign --preset voucher --set campaign=12 \
  --set expires=2026-12-31 --set amount=50000 --serial-from 1 --count 1000 --csv
BASE32_KEY_SECRET=... base32-key verify --preset voucher LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ
```

The commands and options are the same as the npm package's CLI (`base32-key --help`). Values are read from standard input, one per line, when none are given, and `--json` prints one JSON object per value. The signing secret is only read from the `BASE32_KEY_SECRET` environment variable.

## Versions

The .NET packages share their version with the npm package and every other port, starting at 3.3.0; see [CHANGELOG.md](https://github.com/ducminhquan/base32-key/blob/master/dotnet/CHANGELOG.md). Releases are tagged `dotnet/vX.Y.Z`.

## License

MIT
