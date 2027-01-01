import assert from 'node:assert/strict';
import test from 'node:test';
import { emptyLedgerSnapshot, type LedgerSnapshot } from './ledgerTypes.ts';
import { mergeSnapshots } from './mergeSnapshots.ts';
import { requestAccountDeletion } from './accountDeletion.ts';

function wallet(rows: Record<string, number>): LedgerSnapshot {
  return {
    ...emptyLedgerSnapshot(),
    transactions: Object.entries(rows).map(([id, amountMinor]) => ({ id, amountMinor })) as never,
  };
}

test('PWA-1: conflict merge keeps both sides, edits and deletions', () => {
  const base = wallet({ keep: 1, editedHere: 1, deletedHere: 1, deletedThere: 1 });
  const cloud = wallet({ keep: 1, editedHere: 1, deletedHere: 1, addedThere: 5 });
  const local = wallet({ keep: 1, editedHere: 2, deletedThere: 1, addedHere: 7 });
  const merged = mergeSnapshots(base, cloud, local);
  assert.deepEqual(
    Object.fromEntries(merged.transactions.map((t) => [t.id, t.amountMinor])),
    { keep: 1, editedHere: 2, addedThere: 5, addedHere: 7 },
  );
});

test('PWA-06: merge combines tags, merchant rules and newer-app lists changed on both sides', () => {
  const withPrefs = (prefs: Record<string, unknown>, budgets: unknown[]): LedgerSnapshot => {
    const snapshot = emptyLedgerSnapshot();
    return {
      ...snapshot,
      preferences: { ...snapshot.preferences, ...prefs },
      extraRootKeys: { budgets },
    };
  };
  const base = withPrefs(
    { savedTags: ['trip', 'old'], merchantCategoryRules: { shop: 'food' }, locale: 'en_US' },
    [{ id: 'b1', limit: 100 }],
  );
  const phone = withPrefs(
    { savedTags: ['trip', 'old', 'phone'], merchantCategoryRules: { shop: 'food', taxi: 'transport' }, locale: 'en_GB' },
    [{ id: 'b1', limit: 100 }, { id: 'b2', limit: 50 }],
  );
  const web = withPrefs(
    { savedTags: ['trip', 'web'], merchantCategoryRules: { shop: 'groceries', cafe: 'food' }, locale: 'de_DE' },
    [{ id: 'b1', limit: 500 }],
  );
  const merged = mergeSnapshots(base, phone, web);
  const prefs = merged.preferences as unknown as Record<string, unknown>;
  assert.deepEqual(prefs.savedTags, ['trip', 'phone', 'web'], 'a tag deleted here stays deleted');
  assert.deepEqual(prefs.merchantCategoryRules, { shop: 'groceries', taxi: 'transport', cafe: 'food' });
  assert.equal(prefs.locale, 'de_DE', 'a value changed on both sides keeps this device\'s copy');
  assert.deepEqual(merged.extraRootKeys?.budgets, [{ id: 'b1', limit: 500 }, { id: 'b2', limit: 50 }]);
});

test('PWA-07: merge keeps one copy of a record whose id is duplicated', () => {
  const rows = (...pairs: [string, number][]) =>
    ({ ...emptyLedgerSnapshot(), transactions: pairs.map(([id, amountMinor]) => ({ id, amountMinor })) as never });
  const base = rows(['a', 1]);
  const cloud = rows(['a', 1], ['dup', 1], ['dup', 2]);
  const local = rows(['a', 1], ['mine', 3], ['mine', 4]);
  const merged = mergeSnapshots(base, cloud, local);
  assert.deepEqual(
    merged.transactions.map((t) => [t.id, (t as unknown as { amountMinor: number }).amountMinor]),
    [['a', 1], ['dup', 1], ['mine', 3]],
  );
});

test('PWA-2: account deletion reuses its receipt until the server confirms', async () => {
  const store = new Map<string, string>();
  const storage = {
    getItem: (k: string) => store.get(k) ?? null,
    setItem: (k: string, v: string) => void store.set(k, v),
    removeItem: (k: string) => void store.delete(k),
  };
  const receipts: string[] = [];
  let status = 500;
  const original = globalThis.fetch;
  globalThis.fetch = (async (_url: string, init: RequestInit) => {
    receipts.push(JSON.parse(init.body as string).receipt);
    return new Response(null, { status });
  }) as typeof fetch;
  try {
    await assert.rejects(requestAccountDeletion('u', 't', storage, 'https://example.test'));
    status = 202;
    await requestAccountDeletion('u', 't', storage, 'https://example.test');
  } finally {
    globalThis.fetch = original;
  }
  assert.equal(receipts[0], receipts[1]);
  assert.match(receipts[0], /^[A-Za-z0-9_-]{43}$/);
  assert.equal(store.size, 0);
});
