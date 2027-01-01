import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, join, posix } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';


const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const read = (name) => readFileSync(join(root, name), 'utf8').replace(/\r\n/g, '\n');
const json = (name) => JSON.parse(read(name));

const workflows = Object.fromEntries(
  readdirSync(join(root, '.github', 'workflows'))
    .filter((name) => name.endsWith('.yml'))
    .map((name) => [name, parseWorkflow(read(`.github/workflows/${name}`))]),
);

/** Reads the parts of a workflow these guards need; the files use one consistent indentation. */
function parseWorkflow(source) {
  const [head, body = ''] = source.split(/^jobs:\n/m);
  const jobs = {};
  for (const block of body.split(/^(?= {2}[\w-]+:\n)/m).filter((text) => /^ {2}[\w-]+:/.test(text))) {
    const [, id] = block.match(/^ {2}([\w-]+):/);
    const needs = block.match(/^ {4}needs:\s*(.+)$/m)?.[1] ?? '';
    const steps = block
      .split(/^(?= {6}- )/m)
      .slice(1)
      .map((text) => ({
        text,
        name: text.match(/- name:\s*(.+)/)?.[1] ?? text.trim().split('\n')[0],
        dir: text.match(/^ {8}working-directory:\s*(\S+)/m)?.[1] ?? '.',
        run: runScript(text),
      }));
    jobs[id] = { text: block, needs: needs.match(/[\w-]+/g) ?? [], steps };
  }
  return { head, jobs };
}

function runScript(step) {
  const inline = step.match(/^ {6}(?:- | {2})run:[ \t]*([^|>\s].*)$/m);
  if (inline) return inline[1];
  const block = step.match(/^ {6}(?:- | {2})run:[ \t]*[|>]-?\n((?: {10}.*\n|[ \t]*\n)+)/m);
  return block ? block[1].replace(/^ {10}/gm, '') : '';
}

const allSteps = (pick = () => true) =>
  Object.entries(workflows)
    .filter(([name, workflow]) => pick(name, workflow))
    .flatMap(([workflow, { jobs }]) =>
      Object.entries(jobs).flatMap(([job, { steps }]) =>
        steps.map((step) => ({ ...step, label: `${workflow} ${job} "${step.name}"` })),
      ),
    );

const pullRequestSteps = allSteps((_name, { head }) => /^ {2}pull_request:/m.test(head));

const repoFiles = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard'], {
  cwd: root,
  encoding: 'utf8',
  maxBuffer: 64 * 1024 * 1024,
})
  .split('\0')
  .filter((name) => name && existsSync(join(root, name)));

const globToRegExp = (glob) =>
  new RegExp(`^${glob.replace(/[.+^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '[^/]*')}$`);

function filesRunByNodeTest(command, dir) {
  const files = new Set();
  for (const [, args] of command.matchAll(/node --test ([^&|;"\n]+)/g)) {
    for (const arg of args.trim().split(/\s+/).filter((value) => !value.startsWith('-'))) {
      const pattern = globToRegExp(posix.normalize(posix.join(dir, arg)));
      repoFiles.filter((name) => pattern.test(name)).forEach((name) => files.add(name));
    }
  }
  // A *.suite.mjs file registers its tests in whichever executed file imports it.
  for (const file of files) {
    for (const [, target] of read(file).matchAll(/^import [^;]*?["'](\.{1,2}\/[^"']+\.suite\.mjs)["'];/gm)) {
      files.add(posix.normalize(posix.join(posix.dirname(file), target)));
    }
  }
  return files;
}

function filesRunByPullRequests() {
  const covered = new Set();
  const cover = (pattern) => repoFiles.filter((n) => pattern.test(n)).forEach((n) => covered.add(n));
  for (const { run, dir } of pullRequestSteps) {
    if (/^\s*flutter test\s*$/m.test(run)) cover(/^test\/.*_test\.dart$/);
    if (/gradlew\b.*:app:testDebugUnitTest/.test(run)) cover(/^android\/app\/src\/test\//);
    if (/\bdart test\s*$/m.test(run)) cover(new RegExp(`^${dir}/test/.*_test\\.dart$`));
    filesRunByNodeTest(run, dir).forEach((name) => covered.add(name));
    for (const [, prefix, script] of run.matchAll(/\bnpm (?:--prefix (\S+) )?(?:run )?(test(?::\w+)?)\b/g)) {
      const project = prefix ?? dir;
      const command = json(`${project}/package.json`).scripts?.[script];
      assert.ok(command, `${project} has no npm script "${script}"`);
      filesRunByNodeTest(command, project).forEach((name) => covered.add(name));
    }
  }
  return covered;
}

const NOT_RUN_BY_CI = [
  [/^integration_test\//, 'needs a disposable device; run by hand as described in docs/engineering/HANDBOOK.md'],
  [/^test_driver\//, 'driver entry point for integration_test'],
  [/^packages\/g1455\//, 'vendored upstream package with its own suite'],
  [/^(ios|macos)\/RunnerTests\//, 'empty Flutter template; no macOS test job'],
];

const isTestFile = (name) =>
  /(_test\.dart|\.(test|suite)\.(mjs|cjs|js|ts|tsx)|RunnerTests\.swift)$/.test(name) ||
  (/^android\/.*\.(kt|java)$/.test(name) && /@Test\b/.test(read(name)));

test('every test file in the repository runs on pull requests', () => {
  const covered = filesRunByPullRequests();
  const tests = repoFiles.filter(isTestFile);
  assert.ok(tests.length > 200, `only ${tests.length} test files found`);
  const orphans = tests.filter(
    (name) => !covered.has(name) && !NOT_RUN_BY_CI.some(([pattern]) => pattern.test(name)),
  );
  assert.deepEqual(
    orphans,
    [],
    'No pull request job runs these. Add them to the package.json test script, import *.suite.mjs files from a listed test, or document an exception in NOT_RUN_BY_CI.',
  );
  for (const [pattern, reason] of NOT_RUN_BY_CI) {
    assert.ok(tests.some((name) => pattern.test(name)) || pattern.test('test_driver/'), `stale exception: ${reason}`);
  }
});

test('the iOS and macOS runner tests are still the empty templates they are excused as', () => {
  for (const name of ['ios/RunnerTests/RunnerTests.swift', 'macos/RunnerTests/RunnerTests.swift']) {
    assert.doesNotMatch(read(name), /XCTAssert|XCTFail/, `${name} now has real tests; run them in CI`);
  }
});

test('every golden image is compared on Windows, where the baselines are rendered', () => {
  const { text, steps } = workflows['pr-validation.yml'].jobs['golden-images'];
  assert.match(text, /^ {4}runs-on: windows-/m);
  const command = steps.map(({ run }) => run).find((run) => run.startsWith('flutter test'));
  const golden = repoFiles.filter(
    (name) => /^test\/.*_test\.dart$/.test(name) && read(name).includes('matchesGoldenFile('),
  );
  assert.ok(golden.length > 0, 'no golden tests found');
  assert.deepEqual(command.split(/\s+/).slice(2).sort(), golden.sort());
});

test('store releases run the suites that guard pull requests', () => {
  const runs = (name) =>
    workflows[name].jobs.verify.steps.map(({ dir, run }) => `${dir}: ${run}`).join('\n');
  const flutter = [/^\.: flutter test$/m];
  const backend = [
    /:app:testDebugUnitTest/,
    /^pwa: .*npm test/m,
    /^mcp-host: .*npm test/m,
    /^firebase\/functions: .*npm test/m,
    /node --test scripts\/\*\.test\.mjs/,
    /emulators:exec .*test:emulator.*npm --prefix firebase test/,
  ];
  for (const suite of [...flutter, ...backend]) assert.match(runs('play-store-publish.yml'), suite);
  for (const suite of flutter) assert.match(runs('ios-release.yml'), suite);
});

test('workflow steps and CODEOWNERS only point at paths that exist', () => {
  const missing = [];
  for (const [name, { jobs }] of Object.entries(workflows)) {
    for (const [id, { steps }] of Object.entries(jobs)) {
      for (const step of steps) {
        if (!existsSync(join(root, step.dir))) missing.push(`${name} ${id} "${step.name}": ${step.dir}`);
      }
    }
  }
  for (const [, path] of read('.github/CODEOWNERS').matchAll(/^\/(\S+)/gm)) {
    if (!existsSync(join(root, path))) missing.push(`CODEOWNERS: /${path}`);
  }
  assert.deepEqual(missing, []);
});

test('Dart files with a main() under test/ have the _test.dart name flutter test looks for', () => {
  const ignored = repoFiles.filter(
    (name) =>
      /^test\/.*\.dart$/.test(name) &&
      !name.endsWith('_test.dart') &&
      /^(void|Future<void>) main\(/m.test(read(name)),
  );
  assert.deepEqual(ignored, []);
});

const GATE = /\b(flutter (test|analyze)|dart (test|format)|npm (--prefix \S+ )?(run )?(test|lint|build|audit)|gradlew\b.*[tT]est|node --test|oxlint|tsc|emulators:exec|validate-[\w-]+\.mjs)\b/;

test('no test, lint or audit step can hide its own failure', () => {
  const gates = allSteps().filter(({ run }) => GATE.test(run));
  assert.ok(gates.length >= 20, `only ${gates.length} gate steps recognised`);
  for (const { label, text, run } of gates) {
    assert.doesNotMatch(text, /continue-on-error:\s*(?!false)\S/, `${label} ignores failures`);
    for (const line of run.split('\n').filter((value) => GATE.test(value))) {
      assert.doesNotMatch(line, /\|\|/, `${label} replaces a failing exit code: ${line.trim()}`);
      assert.doesNotMatch(line, /;\s*(true|:|exit 0)\b/, `${label} discards the exit code: ${line.trim()}`);
      // Steps run under `bash -e`, without pipefail, so a pipe reports the last command.
      if (/[^|]\|[^|]/.test(line)) assert.match(run, /pipefail/, `${label} pipes without pipefail`);
    }
    assert.doesNotMatch(run, /set \+e/, `${label} turns off exit-on-error`);
  }
  for (const [name, { jobs }] of Object.entries(workflows)) {
    for (const [id, { text }] of Object.entries(jobs)) {
      assert.doesNotMatch(text, /^ {4}continue-on-error:/m, `${name} ${id} ignores failures`);
    }
  }
});

test('pull request gates are never skipped by a condition', () => {
  for (const { label, text, run } of pullRequestSteps.filter((step) => GATE.test(step.run))) {
    assert.doesNotMatch(text, /^ {8}if:/m, `${label} is conditional: ${run.trim()}`);
  }
});

function ancestors(jobs, id, seen = new Set()) {
  for (const parent of jobs[id].needs) {
    if (!seen.has(parent)) {
      seen.add(parent);
      ancestors(jobs, parent, seen);
    }
  }
  return seen;
}

const PUBLISHES = /uses:\s*r0adkll\/upload-google-play|name:\s*Upload to App Store Connect/;
const publishers = Object.entries(workflows).flatMap(([name, { jobs }]) =>
  Object.keys(jobs)
    .filter((id) => PUBLISHES.test(jobs[id].text))
    .map((id) => ({ name, id, jobs })),
);

test('store uploads happen only after a job that analyzes and tests the app', () => {
  assert.deepEqual(
    publishers.map(({ name, id }) => `${name} ${id}`).sort(),
    ['ios-release.yml release-ios', 'play-store-publish.yml deploy'],
  );
  for (const { name, id, jobs } of publishers) {
    const before = [...ancestors(jobs, id)].flatMap((job) => jobs[job].steps.map((step) => step.run));
    assert.ok(before.some((run) => /^flutter analyze/m.test(run)), `${name} ${id} skips analysis`);
    assert.ok(before.some((run) => /^flutter test/m.test(run)), `${name} ${id} skips tests`);
  }
});

test('a failed Play Store verification blocks the build; only skip_tests may bypass it', () => {
  const { verify, build, deploy } = workflows['play-store-publish.yml'].jobs;
  assert.match(verify.text, /^ {4}if: \$\{\{ !inputs\.skip_tests \}\}$/m);
  const condition = build.text.match(/^ {4}if: \$\{\{ (.+) \}\}$/m)[1];
  const evaluate = (verifyResult, preflightResult = 'success') =>
    new Function('needs', 'cancelled', `return ${condition};`)(
      { preflight: { result: preflightResult }, verify: { result: verifyResult } },
      () => false,
    );
  assert.equal(evaluate('success'), true);
  assert.equal(evaluate('skipped'), true);
  assert.equal(evaluate('failure'), false);
  assert.equal(evaluate('cancelled'), false);
  assert.equal(evaluate('skipped', 'failure'), false);
  // Without an `if`, deploy runs only when preflight and build both succeeded.
  assert.doesNotMatch(deploy.text, /^ {4}if:/m);
});

test('pull request suites cancel stale runs and the Play Store release never overlaps', () => {
  for (const name of ['pr-validation.yml', 'full-bdd-suite.yml']) {
    assert.match(
      workflows[name].head,
      /^concurrency:\n {2}group: [\w-]+-\$\{\{ github\.ref \}\}\n {2}cancel-in-progress: true$/m,
      name,
    );
  }
  assert.match(
    workflows['play-store-publish.yml'].head,
    /^concurrency:\n {2}group: play-store-publish\n {2}cancel-in-progress: false$/m,
  );
});

test('every workflow that publishes or writes to the repository sets a concurrency group', () => {
  const unguarded = Object.entries(workflows)
    .filter(
      ([name, { head, jobs }]) =>
        /contents: write/.test(head) ||
        publishers.some((entry) => entry.name === name) ||
        Object.values(jobs).some(({ text }) => /contents: write/.test(text)),
    )
    .filter(([, { head }]) => !/^concurrency:/m.test(head))
    .map(([name]) => name);
  assert.deepEqual(unguarded, []);
});

test('pull requests are checked for release notes, also after the description is edited', () => {
  const { head } = workflows['pr-release-notes.yml'];
  assert.match(head, /types: \[.*\bedited\b.*\]/);
  assert.ok(
    pullRequestSteps.some(({ run }) => run.includes('validate-pr-release-notes.mjs')),
    'no pull request step runs validate-pr-release-notes.mjs',
  );
});

test('npm lockfiles match their package.json', () => {
  for (const dir of ['mcp-host', 'pwa', 'firebase', 'firebase/functions']) {
    const manifest = json(`${dir}/package.json`);
    const lock = json(`${dir}/package-lock.json`);
    const locked = lock.packages[''];
    assert.equal(lock.version, manifest.version, `${dir} lock version`);
    for (const field of ['name', 'version', 'engines', 'dependencies', 'devDependencies', 'optionalDependencies']) {
      assert.deepEqual(locked[field], manifest[field], `${dir} ${field}`);
    }
    for (const name of Object.keys({ ...manifest.dependencies, ...manifest.devDependencies })) {
      assert.ok(lock.packages[`node_modules/${name}`]?.version, `${dir} lock does not resolve ${name}`);
    }
  }
});

test('the changelog lists releases newest first, ending at the version being shipped', () => {
  const headings = [...read('CHANGELOG.md').matchAll(/^## \[([^\]]+)\](?: - (\d{4}-\d{2}-\d{2}))?/gm)];
  assert.equal(headings[0][1], 'Unreleased');
  const releases = headings.slice(1).map(([, version, date]) => ({ version, date }));
  const [, current] = read('pubspec.yaml').match(/^version:\s*([^+\s]+)\+\d+\s*$/m);
  assert.equal(releases[0].version, current);
  assert.equal(new Set(releases.map((r) => r.version)).size, releases.length, 'duplicate release heading');
  for (const { version, date } of releases.slice(0, 10)) assert.ok(date, `${version} has no date`);
});
