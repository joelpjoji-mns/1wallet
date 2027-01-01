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
