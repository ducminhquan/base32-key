# Releasing

**One version for everything.** The npm package and every port (Python, Go, Rust, Dart, Kotlin, .NET and Swift) share one version number, the `version` in `package.json`. One bump updates all of them, one release publishes all of them, and CI fails if any port's version differs (`node scripts/versions.mjs check`). The files are listed in [`scripts/versions.mjs`](../scripts/versions.mjs).

Releases are automated by [`.github/workflows/release.yml`](workflows/release.yml). The workflow tags the version, runs the tests on Node 22, 24 and 26, uploads the package to npm as a [staged package](https://docs.npmjs.com/staged-publishing), and creates a GitHub release whose notes come from `CHANGELOG.md`.

A staged package is **not installable until a maintainer approves it** on the npm website with two-factor authentication. CI can never put a version live on its own.

The workflow authenticates with [npm trusted publishing](https://docs.npmjs.com/trusted-publishers) (OpenID Connect). No npm token is stored in GitHub, and the package carries a [provenance statement](https://docs.npmjs.com/generating-provenance-statements).

## One-time setup on the npm website

1. Sign in, open the [base32-key package settings](https://www.npmjs.com/package/base32-key/access) and find **Trusted publishing**.
2. Click **Add trusted publisher**, choose **GitHub Actions** and fill in (fields are case sensitive):
   - Organization or user: `ducminhquan`
   - Repository: `base32-key`
   - Workflow filename: `release.yml`
   - Environment name: `npm`
   - Allowed actions: do not tick **npm publish** or **npm dist-tag**. `npm stage publish` is always allowed, and stage-only is what npm recommends.
3. Save. npm does not check the values when saving, so a typo only shows up as an `ENEEDAUTH` error when the workflow runs. An existing trusted publisher cannot be edited; delete it and add it again to change it.
4. Run the first release within 2 days. A new trusted publisher that has not completed a publish within 2 days expires and has to be added again.
5. After the first release is live, harden the package: under **Publishing access**, choose **Require two-factor authentication and disallow tokens**. Trusted publishing keeps working.
6. Delete any old `NPM_TOKEN` / `npm_token` secret from the GitHub repository settings and revoke that token on npm. It is no longer used.

Nothing needs to be configured in GitHub. The `npm` environment is created on the first run. The tag and the GitHub release are created with the built-in `GITHUB_TOKEN`.

## Cutting a release

1. Bump the version on `master`. Run `git fetch --tags origin` first, so the bump starts from the latest tag. `npm run bump` (commit-and-tag-version, configured in `.versionrc.mjs`) picks the next version from the commit messages and writes it into `package.json`, `package-lock.json`, every port's version file, `CHANGELOG.md` and each port's `CHANGELOG.md`, then commits the result. In a port's changelog, a `## Unreleased` section becomes that version; a port without one gets a short section that links to the release notes. Merge that commit to `master` (directly or through a pull request).
2. Start the release, either way:
   - **From GitHub:** _Actions → Release → Run workflow_, branch `master`, leave the tag empty and keep **Also release every port** ticked. The workflow creates the tag `vX.Y.Z` from `package.json` on the latest `master` commit.
   - **From a terminal:** `npm run release` bumps, tags and pushes in one step; the tag push starts the workflow.
3. Approve the staged npm version: on the npm website open your account settings, **Staged Packages**, review `base32-key`, click **Approve** and confirm with 2FA. From a terminal the same is `npm stage list base32-key` then `npm stage approve <stage-id>` (npm 11.15.0 or later). To discard it instead, use **Reject** or `npm stage reject <stage-id>`.
4. When npm is staged, the Release workflow starts **Release ports** with target `all` and the same tag. It checks that every version file at that tag matches, then tests, tags (`python/vX.Y.Z`, `go/vX.Y.Z`, `rust/vX.Y.Z`, `dart/vX.Y.Z`, `kotlin/vX.Y.Z`, `dotnet/vX.Y.Z`) and publishes each port from the commit of `vX.Y.Z`. Approve each registry upload on that run (see [Approving the ports](#approving-the-ports)). Swift needs nothing: Swift Package Manager reads the `vX.Y.Z` tag.

To force a specific bump, use `npm run bump -- --release-as minor` (or `major`, `patch`, or an exact version). A change that only touches one port still bumps every package, so all of them keep the same version.

## Safety checks

- Running the workflow on `master` fails if the tag for the `package.json` version already exists on another commit, so a forgotten version bump cannot overwrite a release.
- The workflow fails if the tag does not match the `version` in `package.json`.
- If that version is already live on npm, the staging step is skipped. Staging a version that is already waiting for approval fails; approve or reject the pending one first.
- If a GitHub release for the tag already exists, it is left untouched.
- To stage an existing tag again (for example after a rejected version or a trusted publisher fix), run the workflow and enter the tag.
- Staged publishing needs npm 11.15.0 or later and a GitHub-hosted runner. The publish job uses Node 24 and upgrades npm if it is older.

## Ports

[`.github/workflows/release-ports.yml`](workflows/release-ports.yml) releases the ports in `python/`, `go/`, `rust/`, `dart/`, `kotlin/` and `dotnet/` at the npm version. The Release workflow starts it for you. To run it by hand, for example to retry one port after fixing its registry setup: _Actions → Release ports → Run workflow_, branch `master`, pick the target and enter the tag (`vX.Y.Z`; empty means the `package.json` version on `master`). Each port is built and tagged from the commit of that tag, never from a newer `master`. A version that is already on its registry is skipped, and a port tag that already points at that commit is reused, so running it again is safe.

Tags before `v3.3.0` cannot be used: until then the ports had their own versions (Python and Go up to 1.3.0, Rust and Dart 1.0.0) and were released separately.

### One-time setup on PyPI

1. Sign in to [pypi.org](https://pypi.org) (turn on two-factor authentication if it is not on yet).
2. Open [Your projects → Publishing](https://pypi.org/manage/account/publishing/) and fill in **Add a new pending publisher**, tab **GitHub**:
   - PyPI Project Name: `base32-key`
   - Owner: `ducminhquan`
   - Repository name: `base32-key`
   - Workflow name: `release-ports.yml`
   - Environment name: `pypi`
3. Click **Add**. The project `base32-key` is created on the first upload. A pending publisher does not reserve the name, so run the first release soon.
4. Recommended, so that every upload waits for you like a staged npm package: in GitHub, _Settings → Environments → pypi_ (it appears after the first run, or create it with **New environment**), tick **Required reviewers** and add yourself. You may also set **Deployment branches and tags** to `master` only.

Go needs no setup: a Go module is published by pushing a tag, and the Go module proxy picks it up.

### One-time setup on crates.io

crates.io only allows trusted publishing for a crate that already exists, so the first version (`base32-key` 1.0.0) is published with an API token, once:

1. Sign in to [crates.io](https://crates.io) with GitHub and verify your email address under _Account Settings_ (crates.io refuses uploads without it).
2. Open [API Tokens](https://crates.io/settings/tokens) → **New Token**: name `base32-key first publish`, expiration 7 days, scopes **publish-new** and **publish-update**, crate `base32-key`. Copy the token.
3. In GitHub, _Settings → Environments → New environment_ `crates-io`. Tick **Required reviewers** and add yourself, and set **Deployment branches and tags** to `master` (the workflow runs from `master`). Under **Environment secrets** add `CRATES_IO_FIRST_PUBLISH_TOKEN` with the token.
4. Run **Release ports** with target `rust` and approve the **rust-publish** job (already done: 1.0.0 was published this way).
5. Once 1.0.0 is on crates.io: open the [crate settings](https://crates.io/crates/base32-key/settings) → **Trusted Publishing** → **Add**, GitHub, owner `ducminhquan`, repository `base32-key`, workflow `release-ports.yml`, environment `crates-io`. Then delete the `CRATES_IO_FIRST_PUBLISH_TOKEN` secret and revoke the token on crates.io. Optionally tick _Require trusted publishing_ in the crate settings so tokens can no longer publish.

Later releases get a 30-minute token from [rust-lang/crates-io-auth-action](https://github.com/rust-lang/crates-io-auth-action), and nothing is stored in GitHub.

### One-time setup on pub.dev (Dart)

pub.dev only automates publishing for a package that already exists, so the first version is uploaded by hand.

1. Publish 1.0.0 from a computer with the Dart SDK, signed in with the Google account that should own the package: `cd dart && dart pub publish`. Optionally move the package to a [verified publisher](https://dart.dev/tools/pub/verified-publishers) afterwards.
2. On [pub.dev/packages/base32_key/admin](https://pub.dev/packages/base32_key/admin), under **Automated publishing**, tick **Enable publishing from GitHub Actions** and fill in:
   - Repository: `ducminhquan/base32-key`
   - Tag pattern: `dart/v{{version}}`
   - Tick **Enable publishing from push events** and **Enable publishing from workflow_dispatch events** (the release workflow starts the upload with a dispatch on the tag).
   - Tick **Require GitHub Actions environment**, environment `pub.dev`.
3. In GitHub, _Settings → Environments → New environment_ `pub.dev`, tick **Required reviewers** and add yourself, so every upload waits for your approval. You may also limit **Deployment branches and tags** to tags matching `dart/v*`.

### Approving the ports

Every upload job waits in its GitHub environment until you approve it on the **Release ports** run page:

- **python-publish** (`pypi`): uploads to PyPI with attestations.
- **rust-publish** (`crates-io`): publishes to crates.io; docs.rs builds the documentation a few minutes later. A published version cannot be replaced, only yanked.
- **Publish to pub.dev** (`pub.dev`): the dart job tags `dart/vX.Y.Z` and starts **Publish Dart package** on that tag; approve it on that run. Pushing a `dart/v*` tag by hand also starts the upload.
- **kotlin-publish** (`maven-central`): signs and uploads to Maven Central (details below).
- **dotnet-publish** (`nuget`): pushes Base32Key and Base32Key.Tool to nuget.org.
- Go needs no approval: the workflow tags `go/vX.Y.Z` and asks proxy.golang.org to fetch it, and it shows on [pkg.go.dev](https://pkg.go.dev/github.com/ducminhquan/base32-key/go/v3) within a few minutes.

A port whose registry is not set up yet (no trusted publisher or secrets) fails only its own upload job; reject it, finish the setup below, and run **Release ports** again with that target and tag. Every registry keeps versions forever: a version cannot be replaced, only followed by a new one.

The Go module path is `github.com/ducminhquan/base32-key/go/v3`, because Go puts the major version in the module path from v2 on. A new npm major version (4.0.0) therefore also needs the Go module path changed to `/v4` (in `go/go.mod`, the imports in `go/` and the docs) in the same release.

### Kotlin: one-time setup on Maven Central

The Kotlin port is published as `io.github.ducminhquan:base32-key` through the [Central Portal](https://central.sonatype.com). Maven Central needs a verified namespace, a GPG signature on every file and a token for the upload.

1. Sign in to [central.sonatype.com](https://central.sonatype.com) **with GitHub** (as `ducminhquan`). The namespace `io.github.ducminhquan` is then created and verified for you; check it under _Publishing → Namespaces_. (With an email sign-in, add the namespace yourself and verify it by creating the temporary public repository the portal names.)
2. Make a user token: _avatar → View Account → Generate User Token_. Copy the username and the password it shows; they are shown only once.
3. Make a GPG key for signing, on your own computer:

   ```sh
   gpg --quick-gen-key "base32-key release <you@example.com>" ed25519 sign 3y
   gpg --list-secret-keys --keyid-format long          # note the key id after "ed25519/"
   gpg --keyserver keyserver.ubuntu.com --send-keys <KEY_ID>
   gpg --keyserver keys.openpgp.org --send-keys <KEY_ID>
   gpg --armor --export-secret-keys <KEY_ID> > signing-key.asc
   ```

   Maven Central looks the public key up on these key servers, so the upload fails until it is there. keys.openpgp.org also sends a mail to confirm the address.

4. In GitHub, _Settings → Environments → New environment_ `maven-central`. Tick **Required reviewers** and add yourself, and set **Deployment branches and tags** to `master` only. Then add these **environment secrets** (not repository secrets, so they are only readable after you approve):
   - `MAVEN_CENTRAL_USERNAME`: the token username from step 2
   - `MAVEN_CENTRAL_PASSWORD`: the token password from step 2
   - `SIGNING_KEY`: the whole content of `signing-key.asc`, including the `-----BEGIN PGP PRIVATE KEY BLOCK-----` lines
   - `SIGNING_KEY_PASSWORD`: the key passphrase (leave it out if the key has none)
5. Delete `signing-key.asc` from disk, and keep a backup of the key somewhere safe.

### Kotlin: after the upload

The version shows on [central.sonatype.com](https://central.sonatype.com/artifact/io.github.ducminhquan/base32-key) right away and is downloadable within about 30 minutes. If the upload fails validation, the deployment is listed under _Publishing → Deployments_ on the portal with the reason; drop it there and run **Release ports** again with target `kotlin`.

## Swift package

The Swift package in `swift/` has no release step of its own. Its manifest, `Package.swift`, is at the repository root, and Swift Package Manager reads versions from the npm release tags (`vX.Y.Z`), so every npm release is also a Swift release from the same commit. It ignores the `python/`, `go/`, `rust/`, `dart/`, `kotlin/` and `dotnet/` tags. Releases before 3.3.0 have no `Package.swift`.

Swift changes therefore ship with the next release, like every other port. Use `feat`/`fix` commit messages for them as usual, so `npm run bump` picks the right version.

## .NET port

`release-ports.yml` with target `dotnet` releases the packages in `dotnet/`: [Base32Key](https://www.nuget.org/packages/Base32Key) (the library) and [Base32Key.Tool](https://www.nuget.org/packages/Base32Key.Tool) (the `base32-key` dotnet tool). Their version is `<Version>` in `dotnet/Directory.Build.props`, kept equal to the npm version by `npm run bump`, and the tags are `dotnet/vX.Y.Z`.

The workflow pushes with [nuget.org trusted publishing](https://learn.microsoft.com/nuget/nuget-org/trusted-publishing): GitHub's OIDC token is exchanged for an API key that lives one hour, so no NuGet API key is stored in GitHub.

### One-time setup on nuget.org

1. Sign in to [nuget.org](https://www.nuget.org) (with a Microsoft account; turn on two-factor authentication). Note your **username** (profile name, not the email), shown top right.
2. Click your username → **Trusted Publishing** → **Create**, and fill in:
   - Policy name: `base32-key`
   - Package owner: yourself
   - Repository Owner: `ducminhquan`
   - Repository: `base32-key`
   - Workflow File: `release-ports.yml` (the file name only)
   - Environment: `nuget`
3. In GitHub, _Settings → Secrets and variables → Actions → New repository secret_: name `NUGET_USER`, value your nuget.org username from step 1.
4. In GitHub, _Settings → Environments → New environment_ `nuget`: tick **Required reviewers** and add yourself, so every push waits for your approval. You may also set **Deployment branches and tags** to `master` only.

The **dotnet-publish** job pushes both packages and their symbol packages after your approval. nuget.org validates and indexes a new version within a few minutes.

nuget.org versions cannot be deleted, only unlisted, so a broken version is followed by a new one.
