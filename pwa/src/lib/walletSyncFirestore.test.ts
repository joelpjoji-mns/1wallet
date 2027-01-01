import assert from 'node:assert/strict';
import { after, beforeEach, test } from 'node:test';
import { gzip } from 'pako';

import type { LedgerSnapshot } from './ledgerTypes.ts';
import { startApp } from './testing/appHarness.mjs';
import { makeAccount, makeSnapshot, makeTx, usd } from './testing/fixtures.ts';
import { seededRandom } from './testing/seededRandom.ts';

const app = await startApp();
const { fake, firebase } = app;
const sync = await import('./walletSync.ts');
const { readWallet, storedDocs, writeWallet } = await import('./testing/cloudWallet.ts');

beforeEach(() => app.reset());
after(() => app.close());

const PROFILE = { email: 'a@example.test', displayName: 'User a' };
const CHUNKS = 'users/a/wallet_backups';

const walletWith = (...names: string[]): LedgerSnapshot =>
  makeSnapshot({
    accounts: [makeAccount({ id: 'bank' })],
    transactions: names.map((name) => makeTx({ id: name, accountId: 'bank', name })),
  });
const namesIn = (snapshot: LedgerSnapshot) => snapshot.transactions.map((t) => t.name);

/** A wallet whose text barely compresses, so its stored size is predictable. */
function bulkyWallet(characters: number): LedgerSnapshot {
  const random = seededRandom(5101);
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const codes = new Uint8Array(characters);
  for (let i = 0; i < characters; i++) codes[i] = alphabet.charCodeAt(random.int(0, 63));
  const snapshot = walletWith('big');
  snapshot.transactions[0]!.notes = new TextDecoder().decode(codes);
  return snapshot;
}

const chunk = (index: unknown, data: Uint8Array | undefined) => ({
  index,
  ...(data ? { data: firebase.Bytes.fromUint8Array(data) } : {}),
});

test('sync: a large wallet is split, read back whole, and shrinking it removes the old chunks', async () => {
  const big = bulkyWallet(3_000_000);
  await writeWallet('b', walletWith('other user'));
  const otherUser = storedDocs('b');

  const first = await sync.claimAndWriteSnapshot('a', big, PROFILE, await sync.readCloudMeta('a'));
  assert.deepEqual(fake.ids(CHUNKS), ['chunk_0', 'chunk_1', 'chunk_2']);
  assert.equal(first.chunkCount, 3);
  const { snapshot, meta } = await sync.downloadSnapshot('a');
  assert.ok(snapshot.transactions[0]!.notes === big.transactions[0]!.notes, 'notes must be identical');
  assert.deepEqual(meta, first, 'the writer and the reader must agree on the version');

  const second = await sync.claimAndWriteSnapshot('a', walletWith('small'), PROFILE, meta);
  assert.deepEqual(fake.ids(CHUNKS), ['chunk_0']);
  assert.equal(second.cloudRevision, first.cloudRevision! + 1);
  assert.deepEqual(namesIn(await readWallet('a')), ['small']);
  assert.deepEqual(storedDocs('b'), otherUser);
});

test('sync: a damaged backup fails to load instead of showing a partial or empty wallet', async () => {
  const whole = gzip(new TextEncoder().encode(JSON.stringify({ accounts: [], transactions: [] })));
  const half = Math.floor(whole.length / 2);
  const flipped = whole.slice();
  flipped[whole.length - 6]! ^= 0xff;
  const cases: [string, Record<string, unknown>][] = [
    ['first chunk missing', { chunk_1: chunk(1, whole) }],
    ['middle chunk missing', { chunk_0: chunk(0, whole.slice(0, half)), chunk_2: chunk(2, whole.slice(half)) }],
    ['last chunk missing', { chunk_0: chunk(0, whole.slice(0, half)) }],
    ['last byte missing', { chunk_0: chunk(0, whole.slice(0, -1)) }],
    ['checksum wrong', { chunk_0: chunk(0, flipped) }],
    ['not gzip', { chunk_0: chunk(0, new TextEncoder().encode('{"accounts":[]}')) }],
    ['index is text', { chunk_0: chunk('0', whole) }],
    ['same index twice', { chunk_0: chunk(0, whole.slice(0, half)), chunk_1: chunk(0, whole.slice(half)) }],
    ['no data', { chunk_0: chunk(0, undefined) }],
    ['empty data', { chunk_0: chunk(0, new Uint8Array()) }],
    ['not JSON', { chunk_0: chunk(0, gzip(new TextEncoder().encode('{"accounts":['))) }],
  ];
  for (const [label, chunks] of cases) {
    fake.reset();
    // A legacy record that must not be shown as a substitute.
    fake.write({ 'users/a/transactions/old': { id: 'old', amount: usd(1) } });
    fake.write(Object.fromEntries(Object.entries(chunks).map(([id, data]) => [`${CHUNKS}/${id}`, data as never])));
    await assert.rejects(sync.downloadSnapshot('a'), Error, label);
  }
});

test('sync: a tiny backup that unpacks to more than 64 MiB is refused', async () => {
  const bomb = gzip(new Uint8Array(65 * 1024 * 1024));
  assert.ok(bomb.length < 1_000_000);
  fake.write({ [`${CHUNKS}/chunk_0`]: chunk(0, bomb) });
  await assert.rejects(sync.downloadSnapshot('a'), /64 MiB/);
});

test('sync: a wallet too big for one commit is refused before anything is written', async () => {
  await writeWallet('a', walletWith('safe'));
  const before = storedDocs('a');
  const huge = bulkyWallet(13_000_000);
  await assert.rejects(
    sync.claimAndWriteSnapshot('a', huge, PROFILE, await sync.readCloudMeta('a')),
    sync.WalletSyncTooLargeError,
  );
  assert.deepEqual(storedDocs('a'), before);
});

test('sync: a save landing in the middle of a download is never mixed into it', async () => {
  await writeWallet('a', walletWith('old'));
  let raced = false;
  fake.before = async (op, path) => {
    if (op !== 'getDocs' || path !== CHUNKS || raced) return;
    raced = true;
    await writeWallet('a', walletWith('new'));
  };
  const { snapshot, meta } = await sync.downloadSnapshot('a');
  fake.before = null;
  assert.ok(raced);
  assert.deepEqual(namesIn(snapshot), ['new']);
  assert.deepEqual(meta.cloudRevision, 2);
});

test('sync: a cloud that changes on every attempt gives up with a clear error', async () => {
  await writeWallet('a', walletWith('v0'));
  let writes = 0;
  fake.before = async (op) => {
    if (op === 'getDocs') await writeWallet('a', walletWith(`v${++writes}`));
  };
  await assert.rejects(sync.downloadSnapshot('a'), sync.WalletSyncUnstableError);
  assert.equal(writes, 3);
});

test('sync: a stale baseline is refused and the newer wallet stays byte for byte', async () => {
  await writeWallet('a', walletWith('v1'));
  const stale = await sync.readCloudMeta('a');
  await writeWallet('a', walletWith('v2'));
  const newer = storedDocs('a');
  const neverLoaded = { ...stale, updatedAtToken: null, cloudRevision: null, chunkCount: 0 };
  for (const baseline of [stale, neverLoaded]) {
    await assert.rejects(
      sync.claimAndWriteSnapshot('a', walletWith('mine'), PROFILE, baseline),
      sync.WalletSyncConflictError,
    );
    assert.deepEqual(storedDocs('a'), newer);
  }
});

test('sync: a save that lands between the check and the commit is not overwritten', async () => {
  await writeWallet('a', walletWith('v1'));
  const baseline = await sync.readCloudMeta('a');
  let raced = false;
  fake.before = async (op) => {
    if (op !== 'commit' || raced) return;
    raced = true;
    await writeWallet('a', walletWith('phone'));
  };
  await assert.rejects(
    sync.claimAndWriteSnapshot('a', walletWith('web'), PROFILE, baseline),
    sync.WalletSyncConflictError,
  );
  fake.before = null;
  assert.deepEqual(namesIn(await readWallet('a')), ['phone']);
});

test('sync: a wallet from before compressed backups loads, and the first save moves it over', async () => {
  const at = new firebase.Timestamp(Date.parse('2024-05-06T07:08:09.000Z') / 1000, 0);
  const legacy = {
    'users/a/accounts/bank': { name: 'Old bank', currency: 'USD', openingBalance: usd(500) },
    'users/a/categories/food': { id: 'food', name: 'Food', kind: 'expense' },
    'users/a/transactions/doc-id': { id: ' ', accountId: 'bank', amount: usd(25), occurredAt: at, name: 'Old lunch' },
    'users/a/captureCandidates/cap': { raw: 'synthetic' },
    'users/a/importBatches/imp': { rows: 3 },
    'users/a/metadata/preferences': { baseCurrency: 'INR' },
  };
  fake.write(legacy);
  const { snapshot, meta } = await sync.downloadSnapshot('a');
  assert.equal(snapshot.preferences.baseCurrency, 'INR');
  assert.deepEqual(snapshot.accounts.map((a) => [a.id, a.name]), [['bank', 'Old bank']]);
  assert.deepEqual(snapshot.categories.map((c) => c.id), ['food']);
  assert.deepEqual(
    snapshot.transactions.map((t) => [t.id, t.occurredAt, t.amount]),
    [['doc-id', '2024-05-06T07:08:09.000Z', usd(25)]],
  );
  assert.deepEqual([snapshot.captureCandidates[0]!.id, snapshot.importBatches[0]!.id], ['cap', 'imp']);

  await sync.claimAndWriteSnapshot('a', snapshot, PROFILE, meta);
  for (const [path, data] of Object.entries(legacy)) assert.deepEqual(fake.read(path), data, path);
  fake.log.length = 0;
  assert.deepEqual((await sync.downloadSnapshot('a')).snapshot, snapshot);
  assert.ok(!fake.log.some((entry) => entry.includes('users/a/transactions')));
});