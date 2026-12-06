// One version for every port: the npm package.json version.
//
// `npm run bump` (commit-and-tag-version, configured in .versionrc.mjs) uses
// the list below to write the new version into every port and to date the
// "## Unreleased" section of each port's CHANGELOG.md.
//
//   node scripts/versions.mjs              check that every port matches
//                                          package.json (CI runs this)
//   node scripts/versions.mjs check 3.3.0  check against a given version
//   node scripts/versions.mjs set 3.3.0    write a version everywhere (the
//                                          bump does this for you)

import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');

// Each pattern has three groups: before the version, the version, after it.
// Only the first match is read and replaced.
export const versionFiles = [
  { file: 'python/pyproject.toml', pattern: /^(version = ")([^"]+)(")/m },
  {
    file: 'python/src/base32_key/__init__.py',
    pattern: /^(__version__ = ")([^"]+)(")/m,
  },
  { file: 'go/version.go', pattern: /^(const Version = ")([^"]+)(")/m },
  { file: 'rust/Cargo.toml', pattern: /^(version = ")([^"]+)(")/m },
  {
    file: 'rust/Cargo.lock',
    pattern: /^(name = "base32-key"\r?\nversion = ")([^"]+)(")/m,
  },
  { file: 'dart/pubspec.yaml', pattern: /^(version: )(\S+)()/m },
  {
    file: 'dart/lib/src/version.dart',
    pattern: /^(const String packageVersion = ')([^']+)(')/m,
  },
  { file: 'kotlin/gradle.properties', pattern: /^(VERSION_NAME=)(\S+)()/m },
  {
    file: 'kotlin/src/main/kotlin/io/github/ducminhquan/base32key/Base32Key.kt',
    pattern: /(const val VERSION: String = ")([^"]+)(")/,
  },
  {
    file: 'dotnet/Directory.Build.props',
    pattern: /(<Version>)([^<]+)(<\/Version>)/,
  },
];

// Port changelogs. On a bump, a "## Unreleased" heading becomes
// "## <version> (<date>)"; without one, a short section pointing to the
// root CHANGELOG.md is added, so every published package lists its version.
export const changelogFiles = [
  { file: 'python/CHANGELOG.md' },
  { file: 'go/CHANGELOG.md', prefix: 'v' },
  { file: 'rust/CHANGELOG.md', prefix: 'v' },
  { file: 'dart/CHANGELOG.md' },
  { file: 'kotlin/CHANGELOG.md' },
  { file: 'dotnet/CHANGELOG.md', prefix: 'v' },
];

export function readVersion(entry, contents) {
  const match = entry.pattern.exec(contents);
  if (!match) throw new Error(`No version found in ${entry.file}`);
  return match[2];
}

export function writeVersion(entry, contents, version) {
  readVersion(entry, contents); // throws when the pattern is missing
  return contents.replace(entry.pattern, (_, a, _old, c) => a + version + c);
}

const heading = /^## +(?:\[)?v?(\d+\.\d+\.\d+[^\s\]]*)/m;

export function readChangelogVersion(contents) {
  const match = heading.exec(contents);
  return match ? match[1] : '0.0.0';
}

export function writeChangelogVersion(entry, contents, version, date) {
  const title = `## ${entry.prefix ?? ''}${version} (${date})`;
  const unreleased = /^## +Unreleased *$/im;
  if (unreleased.test(contents)) return contents.replace(unreleased, title);
  const existing = new RegExp(
    `^## +v?${version.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?:\\s|$)`,
    'm'
  );
  if (existing.test(contents)) return contents;
  const section =
    `${title}\n\n` +
    `- Released together with the npm package and the other ports, which all share this version. ` +
    `See the [release notes](https://github.com/ducminhquan/base32-key/releases/tag/v${version}).\n\n`;
  const first = contents.search(/^## /m);
  return first === -1
    ? `${contents.trimEnd()}\n\n${section}`
    : contents.slice(0, first) + section + contents.slice(first);
}

function today() {
  return new Date().toISOString().slice(0, 10);
}

// Updaters in the format commit-and-tag-version expects in `bumpFiles`.
export function bumpFiles() {
  return [
    ...versionFiles.map((entry) => ({
      filename: entry.file,
      updater: {
        readVersion: (contents) => readVersion(entry, contents),
        writeVersion: (contents, version) =>
          writeVersion(entry, contents, version),
      },
    })),
    ...changelogFiles.map((entry) => ({
      filename: entry.file,
      updater: {
        readVersion: readChangelogVersion,
        writeVersion: (contents, version) =>
          writeChangelogVersion(entry, contents, version, today()),
      },
    })),
  ];
}

function packageVersion() {
  return JSON.parse(readFileSync(resolve(root, 'package.json'), 'utf8'))
    .version;
}

function check(expected) {
  const wrong = [];
  for (const entry of versionFiles) {
    const path = resolve(root, entry.file);
    if (!existsSync(path)) {
      wrong.push(`${entry.file}: missing`);
      continue;
    }
    const found = readVersion(entry, readFileSync(path, 'utf8'));
    if (found !== expected) wrong.push(`${entry.file}: ${found}`);
  }
  const pkg = packageVersion();
  if (pkg !== expected) wrong.push(`package.json: ${pkg}`);
  if (wrong.length) {
    console.error(`These files are not at version ${expected}:`);
    for (const line of wrong) console.error(`  ${line}`);
    console.error(
      'Every port shares the npm version. Run `npm run bump`, or `node scripts/versions.mjs set <version>`.'
    );
    process.exit(1);
  }
  console.log(
    `All ${versionFiles.length + 1} version files are at ${expected}.`
  );
}

function set(version) {
  if (!/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(version)) {
    console.error(`Not a version: ${version}`);
    process.exit(2);
  }
  for (const entry of versionFiles) {
    const path = resolve(root, entry.file);
    writeFileSync(
      path,
      writeVersion(entry, readFileSync(path, 'utf8'), version)
    );
  }
  console.log(
    `Set ${versionFiles.length} port files to ${version}. package.json is left to npm.`
  );
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [command = 'check', version] = process.argv.slice(2);
  if (command === 'check') check(version ?? packageVersion());
  else if (command === 'set' && version) set(version);
  else {
    console.error(
      'Usage: node scripts/versions.mjs [check [version] | set <version>]'
    );
    process.exit(2);
  }
}
