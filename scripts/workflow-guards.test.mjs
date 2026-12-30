import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const workflowsDir = join(dirname(fileURLToPath(import.meta.url)), '..', '.github', 'workflows');
const workflowFiles = readdirSync(workflowsDir).filter((name) => name.endsWith('.yml')).sort();
const readWorkflow = (name) => readFileSync(join(workflowsDir, name), 'utf8').replace(/\r\n/g, '\n');

function jobBlock(source, job) {
  const start = source.indexOf(`\n  ${job}:\n`);
  assert.notEqual(start, -1, `job ${job} missing`);
  const rest = source.slice(start + 1);
  const next = rest.slice(1).search(/\n {2}[A-Za-z0-9_-]+:\n/);
  return next === -1 ? rest : rest.slice(0, next + 1);
}

test('SEC-5: third-party actions are pinned to full commit SHAs', () => {
  const unpinned = [];
  for (const name of workflowFiles) {
    for (const match of readWorkflow(name).matchAll(/uses:\s*([^\s#]+)/g)) {
      const ref = match[1];
      if (/^(actions|github)\//.test(ref) || ref.startsWith('./')) continue;
      if (!/@[0-9a-f]{40}$/.test(ref)) unpinned.push(`${name}: ${ref}`);
    }
  }
  assert.deepEqual(unpinned, []);
  const dependabot = readFileSync(join(workflowsDir, '..', 'dependabot.yml'), 'utf8');
  assert.match(dependabot, /package-ecosystem:\s*"?github-actions"?/);
});

test('SEC-6: Play Store deploy is environment-gated and verify runs Kotlin unit tests', () => {
  const source = readWorkflow('play-store-publish.yml');
  assert.match(jobBlock(source, 'deploy'), /\n {4}environment:\s*production\n/);
  const verify = jobBlock(source, 'verify');
  assert.match(verify, /:app:testDebugUnitTest/);
  assert.match(verify, /# Must match android\/gradle\/gradle-daemon-jvm\.properties\.\n\s+java-version: 21\n/);
});

test('SEC-9: workflows AGENTS.md documents exactly the real workflow files', () => {
  const doc = readFileSync(join(workflowsDir, 'AGENTS.md'), 'utf8');
  const documented = [...doc.matchAll(/^\| `([^`]+\.yml)` \|/gm)].map((m) => m[1]).sort();
  assert.deepEqual(documented, workflowFiles);
});
