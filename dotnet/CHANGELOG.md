# Changelog

## v3.3.0 (2026-12-06)

First release of the .NET port, at version 3.3.0 like the npm package and every other port (they all share one version number from now on), with the same features as the npm package (except the browser helpers) and the Python and Go ports:

- `Keys.FromHex`, `ToHex`, `FromBytes`, `ToBytes` (with `withLength` or a fixed `length`) and `Validate`, with per-group errors (`Base32KeyException.Code` and `InvalidGroups`).
- `KeyOptions`: `Grouped`, `Checked`, `Case` (`Upper`, `Lower`, `Auto` when decoding), `Prefix`, `Normalize` and `Groups`.
- `Keys.FormatInput` and `Keys.Suggest` for input fields.
- `Keys.Generate` (random keys with an optional filter), `Keys.SignKey` and `Keys.VerifyKey` (HMAC-SHA256).
- Key templates: `KeyTemplate`, `KeyTemplate.Parse`, `Sign`, `Verify`, `VerifyAny` and `KeyTemplatePresets` (`Voucher`, `Activation`, `Member`), including encrypted keys.
- Targets .NET Standard 2.0 and .NET 10 (trimming and Native AOT compatible).
- Command line tool `Base32Key.Tool` (`base32-key`): `encode`, `decode`, `validate`, `generate`, `sign` and `verify`.
