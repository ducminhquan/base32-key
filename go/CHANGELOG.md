# Changelog

## v3.3.1 (2027-01-01)

- Released together with the npm package and the other ports, which all share this version. See the [release notes](https://github.com/ducminhquan/base32-key/releases/tag/v3.3.1).

## v3.3.0 (2026-12-06)

- Version jumps from v1.3.0 to v3.3.0. From this version on, the npm package and every port (Python, Go, Rust, Dart, Kotlin, .NET and Swift) share one version number, so the same version means the same features and keys everywhere.
- **The module path is now `github.com/ducminhquan/base32-key/go/v3`** (Go requires the major version in the path from v2 on). Change your imports once:

  ```sh
  go get github.com/ducminhquan/base32-key/go/v3@latest
  ```

  and replace `"github.com/ducminhquan/base32-key/go"` with `"github.com/ducminhquan/base32-key/go/v3"`. The command line tool is now `go install github.com/ducminhquan/base32-key/go/v3/cmd/base32key@latest`. No API change.

## v1.3.0 (2026-11-24)

- Key templates: `NewKeyTemplate`, `ParseKeyTemplate`, `KeyTemplate.Sign` and `Verify`, `VerifyKeyTemplates`, and the `VoucherPreset`, `ActivationPreset` and `MemberPreset` definitions. Keys carry typed fields (`uint`, `date`, `enum`, `bool`), are signed with HMAC-SHA256 and can be encrypted, for example order numbers that do not reveal a count. The same keys as `base32-key/template` in the npm package.
- New error codes `UNKNOWN_TEMPLATE` and `EXPIRED`.
- Command line: `sign` (with `-csv`, `-count` and `-serial-from` for batches) and `verify`. The secret is read from the `BASE32_KEY_SECRET` environment variable.

## v1.2.1 (2026-11-24)

- Normalized input is split into groups by character, not byte, so non-ASCII input no longer produces broken UTF-8 (found by fuzzing).
- `Suggest` with `Groups` no longer returns a key whose group count is still wrong.
- Fuzz tests (`FuzzBytesRoundTrip`, `FuzzDecode`) and runnable examples for pkg.go.dev.
- README: the signed-key example shows the right key.

## v1.2.0 (2026-11-23)

- `Options.Groups`: the key must have exactly that many groups; missing or extra ones give `INVALID_LENGTH` and are listed in `InvalidGroups`.
- `Options.AutoCase` when decoding tries both alphabets and keeps the one whose check digits match.
- `FormatInput`: formats what the user typed (case, hyphens, prefix, at most `Groups` groups).
- `Suggest`: "Did you mean" corrections for swapped neighbours and look-alike characters, the same suggestions as the npm package.
- `ToBytesLength`: decode to a fixed number of bytes, like the npm `length` option.
- Command line: `go install github.com/ducminhquan/base32-key/go/cmd/base32key@latest`, with `encode`, `decode`, `validate` and `generate`.

## v1.1.0 (2026-11-23)

- `GenerateKey`: random keys from crypto/rand, with `Groups`, `Filter` and `MaxAttempts`.
- `SignKey` / `VerifyKey`: HMAC-SHA256 signed keys, the same keys as `signKey` / `verifyKey` in the npm package. New error code `INVALID_SIGNATURE`.
- `Options.Prefix` (e.g. `LC-222ET-3ZZGN`), with the error code `INVALID_PREFIX`.
- `Options.Normalize` for decoding ignores spaces and hyphens and folds the case.

## v1.0.0 (2026-11-23)

First tagged release (`go/v1.0.0`): `FromHex`, `ToHex`, `Validate`, `FromBytes` and `ToBytes`, compatible with base32-key 3.0 on npm and tested against the shared test vectors.
