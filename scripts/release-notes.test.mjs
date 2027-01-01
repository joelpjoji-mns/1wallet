import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';

const repoFile = (name) => new URL(`../${name}`, import.meta.url);
const script = 'scripts/generate-play-store-release-notes.mjs';
const provider = 'lib/src/features/updates/app_update_provider.dart';
const playNotes = 'distribution/whatsnew/whatsnew-en-US';
const fastlane = 'android/fastlane/metadata/android/en-US/changelogs';

function generate(t, { pubspec, history, input = '' }) {
  const root = mkdtempSync(join(tmpdir(), 'wallet-release-notes-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const cli = join(root, script);
  const source = join(root, provider);
  mkdirSync(dirname(cli), { recursive: true });
  mkdirSync(dirname(source), { recursive: true });
  copyFileSync(repoFile(script), cli);
  writeFileSync(join(root, 'pubspec.yaml'), pubspec);
  writeFileSync(source, history);
  const result = spawnSync(process.execPath, [cli], {
    cwd: root,
    encoding: 'utf8',
    env: { SYSTEMROOT: process.env.SYSTEMROOT ?? '', RELEASE_NOTES: input },
  });
  assert.ifError(result.error);
  return { root, result };
}

function readArtifacts(root, build) {
  const notes = readFileSync(join(root, playNotes), 'utf8');
  assert.ok(notes.length > 0 && notes.length <= 500, `notes length: ${notes.length}`);
  assert.equal(readFileSync(join(root, fastlane, `${build}.txt`), 'utf8'), notes);
  assert.equal(readFileSync(join(root, fastlane, 'default.txt'), 'utf8'), notes);
  return notes;
}

test('current pubspec, MCP package, changelog and generated release notes agree', (t) => {
  const pubspec = readFileSync(repoFile('pubspec.yaml'), 'utf8');
  const version = pubspec.match(/^version:[ \t]*([^+\s]+)\+(\d+)[ \t]*$/m);
  assert.ok(version, 'pubspec must declare a release version and build number');
  const [, name, build] = version;
  const mcp = JSON.parse(readFileSync(repoFile('mcp-host/package.json'), 'utf8'));
  assert.equal(mcp.version, name);
  const changelog = readFileSync(repoFile('CHANGELOG.md'), 'utf8');
  assert.ok(changelog.split(/\r?\n/).some((line) => line.startsWith(`## [${name}] - `)),
    `changelog is missing release ${name}`);
  const { root, result } = generate(t, {
    pubspec,
    history: readFileSync(repoFile(provider), 'utf8'),
  });
  assert.equal(result.status, 0, result.stderr);
  assert.doesNotMatch(result.stdout, /Falling back to recent git commit messages/);
  readArtifacts(root, build);
});

const syntheticVersion = 'version: 7.8.09+98765\n';
const olderHistory = `const kBuiltInReleaseHistory = [
  AppUpdateRelease(versionName: '7.8.08', newFeatures: ['Older release']),
];`;

test('an explicit workflow note is capped at 500 characters in both artifact formats', (t) => {
  const { root, result } = generate(t, {
    pubspec: syntheticVersion,
    history: olderHistory,
    input: `* ${'a'.repeat(600)}\r\n- This second note cannot fit`,
  });
  assert.equal(result.status, 0, result.stderr);
  const notes = readArtifacts(root, '98765');
  assert.equal(notes.length, 500);
  assert.match(notes, /^- a+\.\.\.$/);
});

test('missing notes for a new version fail without producing upload artifacts', (t) => {
  const { root, result } = generate(t, {
    pubspec: syntheticVersion,
    history: olderHistory,
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Missing release notes in kBuiltInReleaseHistory for version 7\.8\.09/);
  assert.equal(existsSync(join(root, playNotes)), false);
  assert.equal(existsSync(join(root, fastlane)), false);
});
