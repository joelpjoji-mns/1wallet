import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  COMPLETED_DELETION_JOB_TTL_MS,
  canClaimDeletion,
  completedJobExpiryMillis,
  executeDeletion,
  isRecentAuthentication,
  purgeExpiredDeletionJobs,
  receiptHash,
  releaseOwnedLease,
  sameReceipt,
} from '../lib/deletion-job.js';

function fakeJobStore(fields) {
  const doc = { ...fields };
  return {
    doc,
    runTransaction: async (fn) => fn({
      get: async () => ({ get: (key) => doc[key] }),
      update: (_ref, data) => Object.assign(doc, data),
    }),
  };
}

test('auth is removed only after recursive wallet deletion succeeds', async () => {
  const seen = [];
  await executeDeletion({
    stage: async value => { seen.push(value); },
    removeWallet: async () => { seen.push('wallet-removed'); },
    removeAuth: async () => { seen.push('auth-removed'); },
  });
  assert.deepEqual(seen, ['firestore', 'wallet-removed', 'auth', 'auth-removed', 'complete']);
});

test('a wallet deletion failure cannot remove credentials or report completion', async () => {
  const seen = [];
  await assert.rejects(executeDeletion({
    stage: async value => { seen.push(value); },
    removeWallet: async () => { throw new Error('injected-storage-failure'); },
    removeAuth: async () => { seen.push('auth-removed'); },
  }), /injected-storage-failure/);
  assert.deepEqual(seen, ['firestore']);
});

test('receipt validation and comparison do not accept malformed capabilities', () => {
  assert.throws(() => receiptHash('short'), /invalid-receipt/);
  const hash = receiptHash('A'.repeat(43));
  assert.equal(hash.length, 64);
  assert.equal(sameReceipt(hash, hash), true);
  assert.equal(sameReceipt(hash, receiptHash('B'.repeat(43))), false);
});

test('active leases cannot be stolen, expired work resumes, and completion is terminal', () => {
  assert.throws(() => canClaimDeletion('firestore', 101, 100), /already-running/);
  assert.equal(canClaimDeletion('firestore', 100, 100), true);
  assert.equal(canClaimDeletion('failed', 0, 100), true);
  assert.equal(canClaimDeletion('complete', 0, 100), false);
  assert.throws(() => canClaimDeletion('unknown', 0, 100), /invalid-job-stage/);
});

test('credential deletion failure never publishes completion and can be retried idempotently', async () => {
  const stages = [];
  let fail = true;
  const effects = {
    stage: async value => { stages.push(value); },
    removeWallet: async () => {},
    removeAuth: async () => { if (fail) throw new Error('injected-auth-failure'); },
  };
  await assert.rejects(executeDeletion(effects), /injected-auth-failure/);
  assert.deepEqual(stages, ['firestore', 'auth']);
  fail = false;
  await executeDeletion(effects);
  assert.equal(stages.at(-1), 'complete');
});

test('SEC-3: only the worker that still owns the lease can release it', async () => {
  const store = fakeJobStore({ lease: 'worker-b', leaseUntil: 999, lastErrorCode: null });
  assert.equal(await releaseOwnedLease(store.runTransaction, 'job', 'worker-a', { leaseUntil: 0, lastErrorCode: 'worker-failed' }), false);
  assert.deepEqual(store.doc, { lease: 'worker-b', leaseUntil: 999, lastErrorCode: null });
  assert.equal(await releaseOwnedLease(store.runTransaction, 'job', 'worker-b', { leaseUntil: 0, lastErrorCode: null }), true);
  assert.equal(store.doc.leaseUntil, 0);

  // Both worker paths in index.ts release through the owner-checked helper.
  const index = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  assert.doesNotMatch(index, /ref\.update\(/);
  assert.match(index, /releaseOwnedLease\(\(fn\) => db\.runTransaction\(fn\), ref, lease, fields\)/);
  assert.match(index, /await release\(\{ leaseUntil: Timestamp\.fromMillis\(0\), lastErrorCode: null \}\)/);
  assert.match(index, /await release\(\{\s*leaseUntil: Timestamp\.fromMillis\(0\),\s*lastErrorCode: "worker-failed",/);
});

test('SEC-4: a token without auth_time is never a recent authentication', () => {
  const now = 1_800_000_000_000;
  assert.equal(isRecentAuthentication(undefined, now), false);
  assert.equal(isRecentAuthentication(null, now), false);
  assert.equal(isRecentAuthentication('1799999990', now), false);
  assert.equal(isRecentAuthentication(Number.NaN, now), false);
  assert.equal(isRecentAuthentication(now / 1000 - 301, now), false);
  assert.equal(isRecentAuthentication(now / 1000 - 10, now), true);
  const index = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  assert.match(index, /!isRecentAuthentication\(auth\.auth_time, Date\.now\(\)\)/);
  assert.doesNotMatch(index, /auth\.auth_time >/);
});

test('SEC-11: completed deletion jobs expire 30 days after completion', () => {
  const now = Date.UTC(2026, 11, 30);
  assert.equal(completedJobExpiryMillis(now) - now, 30 * 24 * 60 * 60 * 1000);
  assert.equal(COMPLETED_DELETION_JOB_TTL_MS, 2_592_000_000);
  const index = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  assert.match(index, /value === "complete"\s*\?\s*\{ expireAt: Timestamp\.fromMillis\(completedJobExpiryMillis\(Date\.now\(\)\)\) \}/);
  const firebaseJson = JSON.parse(readFileSync(new URL('../../../firebase.json', import.meta.url), 'utf8'));
  assert.equal(firebaseJson.firestore.indexes, undefined, 'TTL policies need Blaze; expiry runs on the Vercel cron');
});

test('SEC-11: Spark-safe purge deletes only expired completed jobs whose Auth user is gone', async () => {
  const now = Date.UTC(2026, 11, 30);
  const ts = (ms) => ({ toMillis: () => ms });
  const job = (id, status, expireAt) => ({ id, ref: id, get: (k) => (k === 'status' ? status : expireAt) });
  const deleted = [];
  const result = await purgeExpiredDeletionJobs({
    listExpired: async () => [
      job('gone', 'complete', ts(now - 1)),
      job('alive', 'complete', ts(now - 1)),
      job('pending', 'pending', ts(now - 1)),
      job('future', 'complete', ts(now + 1)),
    ],
    existingAuthUids: async (uids) => new Set(uids.filter((u) => u === 'alive')),
    deleteIfPurgeable: async (ref) => { deleted.push(ref); return true; },
  }, now);
  assert.deepEqual(deleted, ['gone']);
  assert.deepEqual(result, { scanned: 4, deleted: 1, kept: 3 });
});