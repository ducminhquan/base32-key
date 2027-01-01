# Changelog

## v3.3.1 (2027-01-01)

- Security: the .NET Standard 2.0 build now depends on System.Text.Json 10.0.16 or later, which fixes [GHSA-mr7c-36pq-2g89](https://github.com/advisories/GHSA-mr7c-36pq-2g89) and [GHSA-jhxf-6qff-p2jg](https://github.com/advisories/GHSA-jhxf-6qff-p2jg). Version 3.3.0 allowed the affected 10.0.15. The .NET 10 build uses the System.Text.Json of the runtime, so keep the runtime up to date.
- No API change.

## v3.3.0 (2026-12-06)

First release of the .NET port, at version 3.3.0 like the npm package and every other port (they all share one version number from now on), with the same features as the npm package (except the browser helpers) and the Python and Go ports:

- `Keys.FromHex`, `ToHex`, `FromBytes`, `ToBytes` (with `withLength` or a fixed `length`) and `Validate`, with per-group errors (`Base32KeyException.Code` and `InvalidGroups`).
- `KeyOptions`: `Grouped`, `Checked`, `Case` (`Upper`, `Lower`, `Auto` when decoding), `Prefix`, `Normalize` and `Groups`.
- `Keys.FormatInput` and `Keys.Suggest` for input fields.
- `Keys.Generate` (random keys with an optional filter), `Keys.SignKey` and `Keys.VerifyKey` (HMAC-SHA256).
- Key templates: `KeyTemplate`, `KeyTemplate.Parse`, `Sign`, `Verify`, `VerifyAny` and `KeyTemplatePresets` (`Voucher`, `Activation`, `Member`), including encrypted keys.
- Targets .NET Standard 2.0 and .NET 10 (trimming and Native AOT compatible).
- Command line tool `Base32Key.Tool` (`base32-key`): `encode`, `decode`, `validate`, `generate`, `sign` and `verify`.
