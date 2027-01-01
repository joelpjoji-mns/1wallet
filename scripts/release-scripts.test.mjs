import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  copyFileSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { knownIssue } from '../firebase/functions/test/support/known-issue.mjs';

const repo = join(dirname(fileURLToPath(import.meta.url)), '..');
const PROVIDER = 'lib/src/features/updates/app_update_provider.dart';
const PLAY_NOTES = 'distribution/whatsnew/whatsnew-en-US';
const FASTLANE = 'android/fastlane/metadata/android/en-US/changelogs';
const VERSION = 'version: 1.2.3+9\n';

/** A throwaway project under the ignored build/ folder holding only the script and its inputs. */
function project(t, script, files = {}) {
  mkdirSync(join(repo, 'build'), { recursive: true });
  const root = mkdtempSync(join(repo, 'build', 'release-scripts-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(root, 'scripts'));
  copyFileSync(join(repo, 'scripts', script), join(root, 'scripts', script));
  for (const [name, text] of Object.entries(files)) {
    mkdirSync(dirname(join(root, name)), { recursive: true });
    writeFileSync(join(root, name), text);
  }
  const list = () =>
    readdirSync(root, { recursive: true, withFileTypes: true })
      .filter((entry) => entry.isFile())
      .map((entry) => join(entry.parentPath, entry.name).slice(root.length + 1).replaceAll('\\', '/'))
      .sort();
  const before = list();
  return {
    read: (name) => readFileSync(join(root, name), 'utf8'),
    written: () => list().filter((name) => !before.includes(name)),
    run(args = [], env = {}) {
      const result = spawnSync(process.execPath, [join(root, 'scripts', script), ...args], {
        cwd: root,
        encoding: 'utf8',
        env: { SYSTEMROOT: process.env.SYSTEMROOT ?? '', ...env },
      });
      assert.ifError(result.error);
      return result;
    },
  };
}

const playProject = (t, current, pubspec = VERSION) =>
  project(t, 'generate-play-store-release-notes.mjs', {
    'pubspec.yaml': pubspec,
    [PROVIDER]: `const kBuiltInReleaseHistory = [
  AppUpdateRelease(versionName: '1.2.30', newFeatures: ['Similar version']),
  AppUpdateRelease(versionName: '1.2.3', ${current}),
  AppUpdateRelease(versionName: '1.2.2', bugFixes: ['Older fix'], notes: ['Older note']),
];`,
  });

test('Play notes contain only the released version, in feature, fix, note order', (t) => {
  const { run, read, written } = playProject(
    t,
    `
    notes: ['Three (and [more])'],
    bugFixes: ["Two's fixed"],
    newFeatures: [
      // See issue [12]
      'One isn\\'t last',
    ]`,
  );
  const { status, stderr } = run();
  assert.equal(status, 0, stderr);
  assert.equal(read(PLAY_NOTES), "- One isn't last\n- Two's fixed\n- Three (and [more])");
  assert.deepEqual(written(), [`${FASTLANE}/9.txt`, `${FASTLANE}/default.txt`, PLAY_NOTES].sort());
});

test('Play notes drop whole bullets that do not fit instead of cutting them', (t) => {
  for (const [second, kept] of [[246, 2], [247, 1]]) {
    const { run, read } = playProject(t, `newFeatures: ['${'é'.repeat(249)}', '${'b'.repeat(second)}', 'c']`);
    assert.equal(run().status, 0);
    const lines = read(PLAY_NOTES).split('\n');
    assert.equal(lines.length, kept, `second bullet of ${second} characters`);
    assert.ok(lines.every((line) => /^- (é{249}|b{246})$/.test(line)));
    assert.ok(read(PLAY_NOTES).length <= 500);
  }
});

test('a malformed pubspec version stops the Play notes before anything is written', (t) => {
  for (const pubspec of ['name: one_wallet\n', 'version: 1.2.3\n', 'version:\n', 'version: 1.2.3+beta\n', '# version: 1.2.3+9\n']) {
    const { run, written } = playProject(t, `newFeatures: ['One']`, pubspec);
    const { status, stderr } = run();
    assert.notEqual(status, 0, pubspec);
    assert.match(stderr, /Could not parse version from pubspec\.yaml/, pubspec);
    assert.deepEqual(written(), [], pubspec);
  }
});

knownIssue(
  'shortening a long Play note never cuts an emoji in half',
  'generate-play-store-release-notes.mjs buildPlayStoreWhatsNew slices UTF-16 units, so the upload contains U+FFFD',
  (t) => {
    const { run, read } = playProject(t, `newFeatures: ['One']`);
    const { status } = run([], { RELEASE_NOTES: `${'a'.repeat(494)}${'😀'.repeat(10)}` });
    assert.equal(status, 0);
    assert.doesNotMatch(read(PLAY_NOTES), /\uFFFD/);
  },
);

knownIssue(
  'an apostrophe in a Dart comment does not change the Play notes',
  "generate-play-store-release-notes.mjs reads // Don't as an opening quote, drops the list and publishes an older release's notes",
  (t) => {
    const { run, read } = playProject(
      t,
      `
    newFeatures: [
      // Don't mention the beta
      'One',
    ],
    bugFixes: ['Two']`,
    );
    assert.equal(run().status, 0);
    assert.equal(read(PLAY_NOTES), '- One\n- Two');
  },
);

function values(text) {
  return Object.fromEntries(text.trim().split('\n').map((line) => line.split(/=(.*)/s).slice(0, 2)));
}

test('mobile release info derives consistent names and appends to the output file', (t) => {
  const { run, read, written } = project(t, 'mobile-release-info.mjs', { 'pubspec.yaml': VERSION });
  for (const [args, versionName, versionCode] of [
    [[], '1.2.03', '2101203'],
    [['--run-number', '155'], '1.2.03', '2101203'],
    [['--run-number', '1'], '1.2.03', '2101203'],
    [['--run-number', '160'], '1.2.08', '2101208'],
    [['--run-number', '252'], '1.3.00', '2101300'],
    [['--run-number', '12', '--start-run', '10'], '1.2.05', '2101205'],
  ]) {
    const { status, stdout } = run(args);
    assert.equal(status, 0);
    assert.deepEqual(values(stdout), {
      versionName,
      versionCode,
      apkFileName: `1wallet-arm64-v8a-${versionName}-stable.apk`,
      tag: `android-${versionName}`,
      releaseTitle: `1Wallet Android ${versionName}`,
      prerelease: 'false',
      channel: 'stable',
      manifestFileName: `mobile-update-${versionName}-stable.json`,
    });
  }
  assert.deepEqual(written(), []);
  const env = { GITHUB_OUTPUT: 'github-output.txt' };
  assert.equal(run([], env).status, 0);
  assert.equal(run([], env).status, 0);
  assert.equal(read('github-output.txt').match(/^versionName=1\.2\.03$/gm).length, 2);
});

test('mobile release info fails on a malformed pubspec without writing outputs', (t) => {
  for (const pubspec of ['name: x\n', 'version: 1.2.3\n', 'version: 1.2.3+\n']) {
    const { run, written } = project(t, 'mobile-release-info.mjs', { 'pubspec.yaml': pubspec });
    const { status, stderr } = run(['--output', 'out.txt']);
    assert.equal(status, 1, pubspec);
    assert.match(stderr, /Unable to read/);
    assert.deepEqual(written(), []);
  }
});

knownIssue(
  'mobile release info refuses a run number that is not a number',
  'mobile-release-info.mjs exits 0 with versionName=NaN.NaN.NaN and versionCode=NaN',
  (t) => {
    const { run } = project(t, 'mobile-release-info.mjs', { 'pubspec.yaml': VERSION });
    const { status, stdout } = run(['--run-number', 'abc']);
    assert.ok(status !== 0 || !stdout.includes('NaN'), stdout);
  },
);

test('mobile release notes sort, clean and deduplicate entries from every source', (t) => {
  const { run, read, written } = project(t, 'mobile-release-notes.mjs', {
    'pr.json': JSON.stringify([
      {
        number: 7,
        title: 'Synthetic',
        url: 'https://example.test/pull/7',
        body: '### New Features\n- From PR\n### Bug Fixes\n- Fixed in PR\n### Checklist\n- Not a note',
      },
    ]),
    'commits.txt': 'feat(sync): from commit\nfix: fixed in PR\nchore: tidy\n- none\n',
  });
  const { status, stderr } = run([
    '--pr-json', 'pr.json', '--commit-log', 'commits.txt', '--version', '1.2.3', '--version-code', '9',
    '--require-changelog', 'true', '--feature', '- From PR\n* From flag', '--note', '-',
    '--output', 'out/notes.json', '--markdown', 'out/notes.md',
  ]);
  assert.equal(status, 0, stderr);
  assert.deepEqual(written(), ['out/notes.json', 'out/notes.md']);
  const notes = JSON.parse(read('out/notes.json'));
  assert.equal(notes.version, '1.2.3');
  assert.equal(notes.versionCode, 9);
  assert.equal(notes.source.pullRequest, 7);
  assert.deepEqual(notes.changelog.newFeatures, ['From PR', 'From flag', 'Sync: From commit']);
  assert.deepEqual(notes.changelog.bugFixes, ['Fixed in PR']);
  assert.deepEqual(notes.changelog.notes, ['Tidy']);
  assert.doesNotMatch(read('out/notes.md'), /none|Not a note/);
});

test('mobile release notes fail when a changelog is required and only placeholders exist', (t) => {
  const { run, written } = project(t, 'mobile-release-notes.mjs', {
    'commits.txt': '- todo\n- n/a\n',
    'pr.json': JSON.stringify([{ body: '### New Features\n-\n### Checklist\n- Ran tests' }]),
  });
  const { status, stderr } = run([
    '--pr-json', 'pr.json', '--commit-log', 'commits.txt', '--require-changelog', 'true', '--fix', 'none',
  ]);
  assert.equal(status, 1);
  assert.match(stderr, /require at least one/);
  assert.deepEqual(written(), []);
});

knownIssue(
  'mobile release notes ignore placeholder bullets in the pull request body',
  'mobile-release-notes.mjs extractSection tests the line with its dash, so "- TODO" is published and satisfies --require-changelog',
  (t) => {
    const { run } = project(t, 'mobile-release-notes.mjs', {
      'pr.json': JSON.stringify([{ body: '### New Features\n- TODO\n### Notes\n- n/a' }]),
    });
    assert.equal(run(['--pr-json', 'pr.json', '--require-changelog', 'true']).status, 1);
  },
);

knownIssue(
  'mobile release notes refuse a version code that is not a number',
  'mobile-release-notes.mjs exits 0 and writes "versionCode": null',
  (t) => {
    const { run, read } = project(t, 'mobile-release-notes.mjs');
    const { status } = run(['--feature', 'One', '--version-code', 'abc']);
    assert.ok(status !== 0 || JSON.parse(read('.tmp-release-notes.json')).versionCode !== null);
  },
);

const template = readFileSync(join(repo, '.github', 'pull_request_template.md'), 'utf8');

test('pull request release notes are required unless the PR opts out', (t) => {
  const notes = (text) => `## Release Notes\n\n${text}\n\n## Verification\n\n- ran tests`;
  const cases = [
    ['the untouched template', { body: template }, 1],
    ['the template with one entry', { body: template.replace('### Bug Fixes\n\n-', '### Bug Fixes\n\n- Fixed it').replace('### Bug Fixes\r\n\r\n-', '### Bug Fixes\r\n\r\n- Fixed it') }, 0],
    ['no body', { body: null }, 1],
    ['placeholders only', { body: notes('### New Features\n- TODO\n### Bug Fixes\n* N/A\n### Notes\n- none') }, 1],
    ['a bullet outside the sections', { body: notes('### Other\n- Something') }, 1],
    ['a lower-case heading', { body: notes('### new features\n- Something') }, 0],
    ['CRLF line endings', { body: notes('### Notes\r\n- Something').replaceAll(/\r?\n/g, '\r\n') }, 0],
    ['the skip-release label', { body: '', labels: [{ name: 'Skip-Release' }] }, 0],
    ['an unrelated label', { body: '', labels: [{ name: 'bug' }] }, 1],
  ];
  for (const [label, pull_request, expected] of cases) {
    const { run, written } = project(t, 'validate-pr-release-notes.mjs', {
      'event.json': JSON.stringify({ pull_request }),
    });
    const { status, stderr } = run([], { GITHUB_EVENT_PATH: 'event.json' });
    assert.equal(status, expected, `${label}: ${stderr}`);
    if (expected === 1) assert.match(stderr, /Release notes are required/, label);
    assert.deepEqual(written(), [], label);
  }
});

test('release-note validation skips other events but not an unreadable payload', (t) => {
  const { run } = project(t, 'validate-pr-release-notes.mjs', {
    'push.json': '{"ref":"refs/heads/main"}',
    'broken.json': '{"pull_request":',
  });
  assert.equal(run().status, 0);
  assert.equal(run([], { GITHUB_EVENT_PATH: 'absent.json' }).status, 0);
  assert.equal(run([], { GITHUB_EVENT_PATH: 'push.json' }).status, 0);
  assert.notEqual(run([], { GITHUB_EVENT_PATH: 'broken.json' }).status, 0);
});
