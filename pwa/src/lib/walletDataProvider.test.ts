// Runs the real WalletDataProvider and Workspace against the in-memory cloud,
// with the clock under test control.
import assert from 'node:assert/strict';
import { after, afterEach, beforeEach, mock, test } from 'node:test';

import type { LedgerSnapshot } from './ledgerTypes.ts';
import { startApp } from './testing/appHarness.mjs';
import { makeAccount, makeSnapshot, makeTx, usd } from './testing/fixtures.ts';
import { knownIssue } from './testing/knownIssue.ts';

const app = await startApp();
const { fake, firebase } = app;
const { createElement } = await import('react');
const { AuthProvider, useAuth } = await import('../context/AuthContext.tsx');
const { WalletDataProvider, useWalletData } = await import('../context/WalletDataContext.tsx');
const App = (await import('../App.tsx')).default;
const { readWallet, storedDocs, writeWallet } = await import('./testing/cloudWallet.ts');

const DEBOUNCE_MS = 1200;
const RETRY_MS = 15_000;
const tx = (id: string) => makeTx({ id, accountId: 'bank', name: id });
const wallet = (...ids: string[]): LedgerSnapshot =>
  makeSnapshot({ accounts: [makeAccount({ id: 'bank' })], transactions: ids.map(tx) });
const idsIn = (snapshot: LedgerSnapshot) => snapshot.transactions.map((t) => t.id);

let data: ReturnType<typeof useWalletData>;
function Probe() {
  // oxlint-disable-next-line react/globals
  data = useWalletData();
  return createElement('p', { role: 'status' }, data.error ?? '');
}
/** The provider on its own, keyed by user exactly as Workspace keys it. */
function Root() {
  const { user } = useAuth();
  // oxlint-disable-next-line react/no-children-prop
  return createElement(WalletDataProvider, { key: user?.uid ?? 'signed-out', children: createElement(Probe) });
}

const signIn = (uid: string | null) => app.settle(() => fake.signInAs(uid && firebase.fakeUser(uid)));
const advance = (ms: number) => app.settle(() => mock.timers.tick(ms));
const shown = () => [data.phase, idsIn(data.snapshot), data.hasUnsyncedChanges];

async function openWallet(uid = 'a') {
  await app.render(AuthProvider, { children: createElement(Root) });
  await signIn(uid);
}

/** Holds every `op` until the returned function is called. */
function hold(op: string): () => Promise<void> {
  let release = () => {};
  const gate = new Promise<void>((resolve) => (release = resolve));
  fake.before = (current) => (current === op ? gate : undefined);
  return () => app.settle(release);
}

const failWith = (op: string, message: string) => {
  fake.before = (current) => {
    if (current === op) throw new Error(message);
  };
};

beforeEach(async () => {
  await app.reset();
  mock.timers.enable({ apis: ['setTimeout', 'Date'], now: Date.parse('2026-03-10T12:00:00.000Z') });
});
afterEach(async () => {
  await app.unmount();
  mock.timers.reset();
});
after(() => app.close());

test('saving: quick edits wait for the debounce and go up together in one save', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  await app.settle(() => data.addTransaction(tx('one')));
  await advance(DEBOUNCE_MS - 1);
  await app.settle(() => data.addTransaction(tx('two')));
  await advance(DEBOUNCE_MS - 1);
  assert.deepEqual([fake.commits(), shown()], [0, ['idle', ['old', 'one', 'two'], true]]);
  await advance(1);
  assert.deepEqual([fake.commits(), shown()], [1, ['idle', ['old', 'one', 'two'], false]]);
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'one', 'two']);
});

test('saving: editing and deleting one transaction leaves the rest of the cloud wallet identical', async () => {
  const before = { ...wallet('keep', 'edit', 'drop'), extraRootKeys: { futureRoot: 1 } };
  await writeWallet('a', before);
  await openWallet();
  const loaded = structuredClone(data.snapshot);
  await app.settle(() => data.updateTransaction('edit', { notes: 'changed' }));
  await app.settle(() => data.deleteTransaction('drop'));
  await advance(DEBOUNCE_MS);
  assert.deepEqual(await readWallet('a'), {
    ...loaded,
    transactions: [loaded.transactions[0], { ...loaded.transactions[1], notes: 'changed' }],
  });
});

test('failure: a failed save keeps the edit, says so, warns on close and retries by itself', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  failWith('commit', 'permission-denied');
  await app.settle(() => data.addTransaction(tx('new')));
  await advance(DEBOUNCE_MS);
  assert.deepEqual(shown(), ['error', ['old', 'new'], true]);
  assert.match(app.text(), /Cloud sync permission was denied/);
  assert.deepEqual(idsIn(await readWallet('a')), ['old']);

  const closing = () => {
    const event = new app.window.Event('beforeunload', { cancelable: true });
    app.window.dispatchEvent(event);
    return event.defaultPrevented;
  };
  assert.equal(closing(), true);
  fake.before = null;
  await advance(RETRY_MS);
  assert.deepEqual(shown(), ['idle', ['old', 'new'], false]);
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'new']);
  assert.equal(closing(), false);
});

test('failure: an edit made offline is saved when the connection returns', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  await app.setOnline(false);
  failWith('transaction', 'unavailable');
  await app.settle(() => data.addTransaction(tx('offline')));
  await advance(DEBOUNCE_MS);
  assert.match(app.text(), /You appear to be offline. Your changes stay in this tab/);
  fake.before = null;
  await advance(RETRY_MS * 4);
  assert.deepEqual(idsIn(await readWallet('a')), ['old'], 'no retry while offline');
  await app.setOnline(true);
  assert.deepEqual(shown(), ['idle', ['old', 'offline'], false]);
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'offline']);
});

test('remote: a change from the phone appears by itself when nothing is unsaved here', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  await app.settle(() => writeWallet('a', wallet()));
  assert.deepEqual(shown(), ['idle', [], false], 'a deletion on the phone must arrive too');
  assert.equal(fake.commits(), 0);
});

/** Leaves the app in conflict: the phone added `phone`, this tab added `web`. */
async function reachConflict() {
  await writeWallet('a', wallet('old'));
  await openWallet();
  await app.settle(() => data.addTransaction(tx('web')));
  await app.settle(() => writeWallet('a', wallet('old', 'phone')));
  await advance(DEBOUNCE_MS);
  assert.deepEqual(shown(), ['conflict', ['old', 'web'], true]);
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'phone']);
}

test('conflict: nothing is written until the user decides, and later edits join the pending one', async () => {
  await reachConflict();
  const cloud = storedDocs('a');
  await app.settle(() => data.addTransaction(tx('later')));
  await advance(RETRY_MS * 4);
  await app.settle(() => app.window.dispatchEvent(new app.window.Event('focus')));
  await app.settle(() => data.refresh());
  assert.deepEqual(shown(), ['conflict', ['old', 'web', 'later'], true]);
  assert.deepEqual(storedDocs('a'), cloud);
});

test('conflict: merge keeps both sides, overwrite keeps this tab, discard keeps the cloud', async () => {
  const outcomes: [() => Promise<void>, string[]][] = [
    [() => data.mergeAndUpload(), ['old', 'phone', 'web']],
    [() => data.keepLocalAndOverwriteCloud(), ['old', 'web']],
    [() => data.discardConflictAndReload(), ['old', 'phone']],
  ];
  for (const [resolve, expected] of outcomes) {
    await app.reset();
    await reachConflict();
    await app.settle(resolve);
    assert.deepEqual([data.phase, data.hasUnsyncedChanges, data.conflictCloud], ['idle', false, null]);
    assert.deepEqual(idsIn(data.snapshot).sort(), expected);
    assert.deepEqual(idsIn(await readWallet('a')).sort(), expected);
  }
});

test('conflict: if resolving fails, the edit is still there and still unsaved', async () => {
  await reachConflict();
  const cloud = storedDocs('a');
  failWith('commit', 'unavailable');
  await app.settle(() => data.keepLocalAndOverwriteCloud());
  assert.deepEqual([idsIn(data.snapshot), data.hasUnsyncedChanges], [['old', 'web'], true]);
  assert.deepEqual(storedDocs('a'), cloud);
});

test('loading: edits are refused until the wallet has arrived', async () => {
  await writeWallet('a', wallet('old'));
  const release = hold('getDocs');
  await openWallet();
  await app.settle(() => assert.rejects(data.addTransaction(tx('early')), /Could not save transaction/));
  assert.match(app.text(), /still loading from the cloud/);
  await advance(RETRY_MS);
  await release();
  assert.deepEqual([fake.commits(), shown()], [0, ['idle', ['old'], false]]);
});

test('accounts: switching user drops the pending edit and never writes it anywhere', async () => {
  await writeWallet('a', wallet('a-old'));
  await writeWallet('b', wallet('b-old'));
  await openWallet('a');
  const before = [storedDocs('a'), storedDocs('b')];
  await app.settle(() => data.addTransaction(tx('a-secret')));
  await signIn('b');
  await advance(RETRY_MS);
  assert.deepEqual(shown(), ['idle', ['b-old'], false]);
  assert.deepEqual([storedDocs('a'), storedDocs('b')], before);
  assert.deepEqual(fake.listenerPaths(), ['accountDeletionJobs/b', 'users/b']);
});

test('accounts: a save for the old user that finishes late does not touch the new user', async () => {
  await writeWallet('a', wallet('a-old'));
  await writeWallet('b', wallet('b-old'));
  await openWallet('a');
  const release = hold('commit');
  await app.settle(() => data.addTransaction(tx('a-new')));
  await advance(DEBOUNCE_MS);
  const beforeB = storedDocs('b');
  await signIn('b');
  await release();
  assert.deepEqual(shown(), ['idle', ['b-old'], false]);
  assert.deepEqual(storedDocs('b'), beforeB);
  assert.deepEqual(idsIn(await readWallet('a')), ['a-old', 'a-new']);
});

test('sign-out: the pending save is cancelled and every listener is removed', async () => {
  await writeWallet('a', wallet('old'));
  await app.render(App);
  await signIn('a');
  await signIn(null);
  await advance(RETRY_MS);
  assert.equal(fake.commits(), 0);
  assert.deepEqual(fake.listenerPaths(), []);
  assert.ok(app.hasButton('Continue with Google'));
});

test('deletion: a deletion job clears the wallet, cancels the pending save and blocks new ones', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  const cloud = storedDocs('a');
  await app.settle(() => data.addTransaction(tx('pending')));
  await app.settle(() => fake.write({ 'accountDeletionJobs/a': { status: 'queued' } }));
  await app.settle(() => assert.rejects(data.addTransaction(tx('late'))));
  await advance(RETRY_MS);
  assert.deepEqual(shown(), ['error', [], false]);
  assert.match(app.text(), /Account deletion is in progress/);
  assert.deepEqual(storedDocs('a'), cloud);
});

test('saving: an edit made during a slow save is uploaded after it, without a conflict', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  const release = hold('commit');
  await app.settle(() => data.addTransaction(tx('one')));
  await advance(DEBOUNCE_MS);
  await app.settle(() => data.addTransaction(tx('two')));
  await advance(DEBOUNCE_MS);
  assert.equal(fake.commits(), 1, 'the second save waits for the first');
  fake.before = null;
  await release();
  await advance(RETRY_MS);
  assert.equal(fake.commits(), 2);
  assert.deepEqual(shown(), ['idle', ['old', 'one', 'two'], false]);
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'one', 'two']);
});

test('loading: after a failed first load no edit is written until the wallet has arrived', async () => {
  fake.write({
    'users/a/accounts/bank': { id: 'bank', currency: 'USD' },
    'users/a/transactions/old': { id: 'old', accountId: 'bank', amount: usd(5) },
  });
  failWith('getDocs', 'unavailable');
  await openWallet();
  assert.equal(data.phase, 'error');
  fake.before = null;
  await app.settle(() => assert.rejects(data.addTransaction(tx('new')), /Could not save transaction/));
  await advance(RETRY_MS);
  assert.equal(fake.commits(), 0);
  assert.match(app.text(), /could not be loaded from the cloud yet/);
  assert.deepEqual(idsIn(await readWallet('a')), ['old']);

  await app.settle(() => data.refresh());
  await app.settle(() => data.addTransaction(tx('new')));
  await advance(DEBOUNCE_MS);
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'new']);
});

test('saving: hiding or closing the tab uploads a waiting edit at once', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  await app.settle(() => data.addTransaction(tx('closed')));
  await app.settle(() => app.window.dispatchEvent(new app.window.Event('pagehide')));
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'closed']);

  const { document } = app.window;
  await app.settle(() => data.addTransaction(tx('hidden')));
  Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
  try {
    await app.settle(() => document.dispatchEvent(new app.window.Event('visibilitychange')));
  } finally {
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'visible' });
  }
  assert.deepEqual(fake.commits(), 2);
  assert.deepEqual(shown(), ['idle', ['old', 'closed', 'hidden'], false]);
  assert.deepEqual(idsIn(await readWallet('a')), ['old', 'closed', 'hidden']);
});

test('KNOWN ISSUE (medium): returning to the tab brings a wallet under deletion back on screen', async () => {
  await writeWallet('a', wallet('old'));
  await openWallet();
  await app.settle(() => fake.write({ 'accountDeletionJobs/a': { status: 'queued' } }));
  await app.settle(() => app.window.dispatchEvent(new app.window.Event('focus')));
  await knownIssue('reload paths do not check for a pending deletion', () => {
    assert.deepEqual(idsIn(data.snapshot), []);
  });
});