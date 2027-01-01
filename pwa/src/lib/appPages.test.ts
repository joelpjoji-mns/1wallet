// Drives the signed-in app the way a user does, against the in-memory cloud.
process.env.TZ = 'UTC';

import assert from 'node:assert/strict';
import { after, afterEach, beforeEach, mock, test } from 'node:test';

import type { LedgerSnapshot } from './ledgerTypes.ts';
import { startApp } from './testing/appHarness.mjs';
import { makeAccount, makeSnapshot, makeTx, usd } from './testing/fixtures.ts';

const app = await startApp();
const { fake, firebase } = app;
// Loaded up front so switching section never waits for a lazy import.
await import('../Workspace.tsx');
for (const page of ['Home', 'History', 'Calendar', 'Planner', 'Accounts', 'Settings']) {
  await import(`../pages/${page}Page.tsx`);
}
const App = (await import('../App.tsx')).default;
const { readWallet, storedDocs, writeWallet } = await import('./testing/cloudWallet.ts');

const NOW = Date.parse('2026-03-10T12:00:00.000Z');
const eur = (amountMinor: number) => ({ amountMinor, currency: 'EUR' });
const noNetwork = globalThis.fetch;

beforeEach(async () => {
  await app.reset();
  mock.timers.enable({ apis: ['setTimeout', 'Date'], now: NOW });
});
afterEach(async () => {
  globalThis.fetch = noNetwork;
  await app.unmount();
  mock.timers.reset();
});
after(() => app.close());

function sampleWallet(): LedgerSnapshot {
  return makeSnapshot({
    accounts: [
      makeAccount({ id: 'bank', name: 'Main bank', openingBalance: usd(1000_00) }),
      makeAccount({ id: 'savings', name: 'Savings' }),
      makeAccount({ id: 'euro', name: 'Euro account', currency: 'EUR' }),
    ],
    categories: [{ id: 'food', name: 'Groceries', kind: 'expense', isArchived: false, sortOrder: 0 }],
    transactions: [
      makeTx({ id: 't1', accountId: 'bank', name: 'Corner shop', categoryId: 'food', amount: usd(12_50), occurredAt: '2026-03-01T09:00:00.000Z' }),
      makeTx({ id: 't2', accountId: 'bank', name: 'Salary', type: 'income', amount: usd(2000_00), notes: 'March payslip', occurredAt: '2026-03-02T09:00:00.000Z' }),
      makeTx({ id: 't3', accountId: 'bank', counterAccountId: 'savings', counterAmount: usd(50_00), name: 'Set aside', type: 'transfer', amount: usd(50_00), tags: ['Rainy'], occurredAt: '2026-03-03T09:00:00.000Z' }),
    ],
  });
}

async function open(section: string, snapshot: LedgerSnapshot = sampleWallet()) {
  await writeWallet('a', snapshot);
  await app.render(App);
  await app.settle(() => fake.signInAs(firebase.fakeUser('a')));
  await go(section);
}
async function go(section: string) {
  const item = [...app.window.document.querySelectorAll('.sidebar .nav-item')].find((b) => b.textContent === section);
  await app.click(item);
}
const rows = () => app.texts('.transaction-row');
const names = () => app.texts('.transaction-row > div > div:first-child');
const openRow = (name: string) => app.click(app.button(new RegExp(`^${name}`)));
const save = () => app.click(app.button('Save'));
/** Lets the debounced save run, then returns what is in the cloud. */
async function synced() {
  await app.settle(() => mock.timers.tick(1200));
  return readWallet('a');
}

test('history: search matches name, notes, category and tags, and combines with the account filter', async () => {
  await open('History');
  assert.deepEqual(names(), ['Set aside', 'Salary', 'Corner shop']);
  const search = app.find('input[placeholder^="Search"]');
  const cases: [string, string[]][] = [
    ['CORNER', ['Corner shop']],
    ['payslip', ['Salary']],
    ['groceries', ['Corner shop']],
    [' rainy ', ['Set aside']],
    ['', ['Set aside', 'Salary', 'Corner shop']],
  ];
  for (const [term, expected] of cases) {
    await app.type(search, term);
    assert.deepEqual(names(), expected, term);
  }
  const filter = app.find('.section-panel select');
  await app.type(filter, 'savings');
  assert.deepEqual(names(), ['Set aside'], 'a transfer belongs to its destination too');
  await app.type(search, 'salary');
  assert.match(app.text(), /No transactions match\./);
});

test('history: a new expense is listed at once and reaches the cloud with exactly what was typed', async () => {
  await open('History');
  const before = await readWallet('a');
  await app.click(app.button('Add transaction'));
  await app.type(app.field('Amount (USD)'), '7.25');
  await app.type(app.field('Name / payee'), 'Coffee');
  await app.type(app.field('Date & time'), '2026-03-09T08:30');
  await save();
  assert.equal(app.dialog(), null);
  assert.match(rows()[0]!, /^Coffee.*\$7\.25$/);
  const cloud = await synced();
  const added = cloud.transactions.at(-1)!;
  assert.deepEqual(
    [added.type, added.status, added.accountId, added.amount, added.baseAmount, added.name, added.occurredAt],
    ['expense', 'cleared', 'bank', usd(7_25), usd(7_25), 'Coffee', '2026-03-09T08:30:00.000Z'],
  );
  assert.deepEqual({ ...cloud, transactions: cloud.transactions.slice(0, -1) }, before);
});

test('history: an invalid form stays open, announces the problem and saves nothing', async () => {
  await open('History');
  const before = storedDocs('a');
  await app.click(app.button('Add transaction'));
  await save();
  assert.match(app.alerts().join(), /amount|number/i);
  await app.type(app.field('Amount (USD)'), '5');
  assert.deepEqual(app.alerts(), [], 'the message goes away once the field is edited');
  await app.click(app.button('Transfer'));
  await save();
  assert.deepEqual(app.alerts(), ['Please select a destination account.']);
  await app.type(app.field('To account'), 'euro');
  await save();
  assert.match(app.alerts().join(), /enter the destination amount \(EUR\)/);
  assert.deepEqual(app.dialog(), { title: 'Add transaction', modal: 'true' });
  await app.press('Escape');
  assert.equal(app.dialog(), null);
  await synced();
  assert.deepEqual(storedDocs('a'), before);
});

test('history: renaming or deleting a transaction changes only that transaction', async () => {
  await open('History');
  const before = await readWallet('a');
  await openRow('Salary');
  assert.deepEqual(app.dialog(), { title: 'Edit transaction', modal: 'true' });
  await app.type(app.field('Name / payee'), 'Payday');
  await save();
  await openRow('Corner shop');
  await app.click(app.button('Delete'));
  assert.deepEqual(names(), ['Set aside', 'Payday']);
  assert.deepEqual(await synced(), {
    ...before,
    transactions: [{ ...before.transactions[1], name: 'Payday' }, before.transactions[2]],
  });
});

test('accounts: encrypted details are never on any screen and survive an edit unchanged', async () => {
  const secret = { cardNumber: 'SYNTHETIC-CIPHER-1', cvv: 'SYNTHETIC-CIPHER-2' };
  const wallet = sampleWallet();
  wallet.accounts[0] = { ...wallet.accounts[0]!, encryptedDetails: secret };
  await open('Home', wallet);
  const assertHidden = () =>
    assert.doesNotMatch(app.window.document.documentElement.outerHTML, /SYNTHETIC-CIPHER|cvv/);
  for (const section of ['Home', 'History', 'Calendar', 'Planner', 'Settings', 'Accounts']) {
    await go(section);
    assertHidden();
  }
  await openRow('Main bank');
  assertHidden();
  assert.match(app.text(), /device-encrypted details .* can't be read or edited from the web/);
  await app.type(app.field('Name'), 'Renamed bank');
  await save();
  const [renamed, ...others] = (await synced()).accounts;
  assert.deepEqual([renamed!.name, renamed!.encryptedDetails], ['Renamed bank', secret]);
  assert.deepEqual(others.map((a) => a.name), ['Savings', 'Euro account']);
});

test('accounts: archived accounts hide until asked for and deleted ones never show', async () => {
  const wallet = sampleWallet();
  wallet.accounts[1] = { ...wallet.accounts[1]!, isArchived: true };
  wallet.accounts[2] = { ...wallet.accounts[2]!, isDeleted: true };
  await open('Accounts', wallet);
  const cards = () => app.texts('.account-card h3');
  assert.deepEqual(cards(), ['Main bank']);
  assert.match(app.texts('.account-card')[0]!, /\$2,937\.50/);
  await app.click(app.button('Show archived'));
  assert.deepEqual(cards(), ['Main bank', 'Savings']);
});

test('accounts: the currency is locked once an account has history, and bad input is explained', async () => {
  await open('Accounts');
  await openRow('Main bank');
  assert.equal(app.field('Currency (locked: has history)').disabled, true);
  await app.type(app.field('Name'), '   ');
  await save();
  assert.deepEqual(app.alerts(), ['Account name is required.']);
  await app.click(app.button('Cancel'));
  await app.click(app.button('Add account'));
  await app.type(app.field('Name'), 'Travel');
  await app.type(app.field('Currency'), 'E1');
  await save();
  assert.match(app.alerts().join(), /3-letter ISO code/);
  assert.equal(fake.commits(), 0);
});

test('accounts: editing a cash opening balance changes that currency and keeps the other pockets', async () => {
  const wallet = makeSnapshot({
    accounts: [makeAccount({ id: 'cash', name: 'Wallet', type: 'cash', openingBalance: usd(20_00), openingBalances: [usd(20_00), eur(30_00)] })],
  });
  await open('Accounts', wallet);
  await openRow('Wallet');
  await app.type(app.field('Opening balance (USD)'), '25');
  await save();
  assert.match(app.texts('.account-card')[0]!, /\$25\.00.*€30\.00.*no FX rate/);
  const [cash] = (await synced()).accounts;
  assert.deepEqual([cash!.openingBalance, cash!.openingBalances], [usd(25_00), [usd(25_00), eur(30_00)]]);
});

test('accounts: turning a bank account with history into cash cannot relabel its money', async () => {
  // PWA-01: the lock used to follow the form's new type instead of the stored one.
  await open('Accounts');
  await openRow('Main bank');
  await app.type(app.field('Type'), 'cash');
  assert.equal(app.field('Currency (locked: has history)').disabled, true);
  // Even a value forced into the locked field is refused when saving.
  await app.type(app.field('Currency (locked: has history)'), 'EUR');
  await save();
  assert.deepEqual(app.alerts(), ['Cannot change the currency of an account that already has transactions.']);
  await app.type(app.field('Currency (locked: has history)'), 'USD');
  await save();
  assert.deepEqual(app.alerts(), []);
  const bank = (await synced()).accounts.find((a) => a.id === 'bank')!;
  assert.deepEqual([bank.type, bank.currency, bank.openingBalance], ['cash', 'USD', usd(1000_00)]);
});

test('accounts: the currency of a cash account picks a pocket and never relabels or drops the others', async () => {
  const pockets = [usd(20_00), eur(30_00)];
  const wallet = makeSnapshot({
    accounts: [makeAccount({ id: 'cash', name: 'Wallet', type: 'cash', openingBalance: usd(20_00), openingBalances: pockets })],
    transactions: [makeTx({ id: 'coffee', accountId: 'cash', amount: usd(3_00) })],
  });
  await open('Accounts', wallet);
  const cloudCash = async () => (await synced()).accounts[0]!;

  // PWA-02: picking EUR shows the EUR pocket; saving it untouched loses nothing.
  await openRow('Wallet');
  await app.type(app.field('Currency pocket'), 'EUR');
  assert.equal(app.field('Opening balance (EUR)').value, '30.00');
  await save();
  let cash = await cloudCash();
  assert.deepEqual([cash.currency, cash.openingBalance, cash.openingBalances], ['USD', usd(20_00), pockets]);

  // PWA-03: a new currency with no amount adds no phantom pocket and keeps USD primary.
  await openRow('Wallet');
  await app.type(app.field('Currency pocket'), 'GBP');
  assert.equal(app.field('Opening balance (GBP)').value, '0.00');
  await save();
  cash = await cloudCash();
  assert.deepEqual([cash.currency, cash.openingBalance, cash.openingBalances], ['USD', usd(20_00), pockets]);

  // Editing a pocket's amount changes that pocket only; a new one goes last.
  await openRow('Wallet');
  await app.type(app.field('Currency pocket'), 'EUR');
  await app.type(app.field('Opening balance (EUR)'), '35');
  await save();
  await openRow('Wallet');
  await app.type(app.field('Currency pocket'), 'GBP');
  await app.type(app.field('Opening balance (GBP)'), '5');
  await save();
  cash = await cloudCash();
  assert.deepEqual(
    [cash.currency, cash.openingBalance, cash.openingBalances],
    ['USD', usd(20_00), [usd(20_00), eur(35_00), { amountMinor: 5_00, currency: 'GBP' }]],
  );
});

test('home: totals follow the wallet and are marked stale while offline', async () => {
  await open('Home');
  assert.match(app.text(), /Total Balance ?\$2,987\.50/);
  assert.match(app.text(), /Income \(this month\)\+\$2,000\.00/);
  assert.match(app.text(), /Expense \(this month\)-\$12\.50/);
  assert.doesNotMatch(app.text(), /Stale/);
  await app.setOnline(false);
  assert.match(app.text(), /Stale — offline/);
});

test('calendar: month totals, day details and month navigation agree with the transactions', async () => {
  await open('Calendar');
  assert.match(app.text(), /March 2026/);
  assert.match(app.text(), /Income\$2,000\.00Expense\$12\.50Net\$1,987\.50/);
  await app.click(app.button(/^1-1[23]$/));
  assert.match(app.text(), /Sunday, March 1, 2026/);
  assert.match(rows().join(), /^Corner shop.*\$12\.50$/);
  await app.click(app.button('Previous month'));
  assert.match(app.text(), /February 2026/);
  assert.match(app.text(), /Income\$0\.00Expense\$0\.00/);
});

test('planner: counts active outgoings due in 30 days and lists paused ones separately', async () => {
  const plan = (id: string, amount: number, day: string, status = 'scheduled') =>
    makeTx({ id, name: id, accountId: 'bank', status, amount: usd(amount), occurredAt: `${day}T12:00:00.000Z` });
  const wallet = sampleWallet();
  wallet.transactions = [
    plan('Rent', 800_00, '2026-04-01'), plan('Gym', 30_00, '2026-03-20', 'paused'), plan('Insurance', 99_00, '2026-05-01'),
  ];
  wallet.accounts.push(makeAccount({
    id: 'loan', name: 'Car loan', type: 'loan', loanDetails: { repaymentCount: 24, repaymentAmount: usd(210_00) },
  }));
  await open('Planner', wallet);
  assert.match(app.text(), /scheduled outgoings ?\$800\.00/);
  assert.deepEqual(names(), ['Gym (paused)', 'Rent', 'Car loan']);
  assert.match(rows()[2]!, /24 payments.*\$210\.00/);
});

test('conflict: declining a confirmation changes nothing, and merging keeps both edits', async () => {
  await open('History');
  await openRow('Salary');
  await app.type(app.field('Name / payee'), 'Web rename');
  await save();
  const phone = sampleWallet();
  phone.transactions.push(makeTx({ id: 't4', accountId: 'bank', name: 'Phone taxi' }));
  await app.settle(() => writeWallet('a', phone));
  await app.settle(() => mock.timers.tick(1200));
  const cloud = storedDocs('a');
  assert.match(app.alerts().join(), /Your wallet changed on another device or tab/);

  await app.click(app.button('Keep my edit & overwrite cloud'));
  await app.click(app.button('Discard unsaved edit and load cloud'));
  assert.equal(app.confirmMessages.length, 2);
  assert.deepEqual(storedDocs('a'), cloud);
  assert.ok(names().includes('Web rename'));

  await app.click(app.button('Merge both'));
  assert.deepEqual(app.alerts(), []);
  const merged = (await readWallet('a')).transactions.map((t) => t.name).sort();
  assert.deepEqual(merged, ['Corner shop', 'Phone taxi', 'Set aside', 'Web rename']);
});

test('settings: declining the account deletion does nothing at all', async () => {
  await open('Settings');
  const before = storedDocs('a');
  const logged = fake.log.length;
  await app.click(app.button('Delete account'));
  assert.match(app.confirmMessages.join(), /Permanently delete your account and cloud wallet/);
  assert.deepEqual(fake.log.slice(logged), []);
  assert.deepEqual(storedDocs('a'), before);
  assert.equal(app.button('Delete account').disabled, false);
});

test('settings: deletion signs in again before asking the server, then signs out', async () => {
  await open('Settings');
  const requests: { url: string; authorization: string; signedInAgain: boolean }[] = [];
  globalThis.fetch = (async (url: string, init: RequestInit) => {
    requests.push({
      url: String(url),
      authorization: new Headers(init.headers).get('authorization') ?? '',
      signedInAgain: fake.log.includes('reauthenticate a'),
    });
    return new Response('{}', { status: 202, headers: { 'content-type': 'application/json' } });
  }) as typeof fetch;
  app.answerConfirm(true);
  await app.click(app.button('Delete account'));
  assert.deepEqual(requests, [{
    url: 'https://deletion.test.invalid/requestAccountDeletion',
    authorization: 'Bearer token-a',
    signedInAgain: true,
  }]);
  assert.ok(app.hasButton('Continue with Google'));
});

test('settings: a failed deletion is announced, keeps the user signed in and can be retried', async () => {
  await open('Settings');
  app.answerConfirm(true);
  let calls = 0;
  globalThis.fetch = (async () => {
    calls += 1;
    return new Response('', { status: 500 });
  }) as typeof fetch;
  await app.click(app.button('Delete account'));
  assert.match(app.alerts().join(), /Account deletion failed/);
  assert.equal(app.button('Delete account').disabled, false);

  fake.before = (op) => {
    if (op === 'reauthenticate') throw new Error('auth/popup-closed-by-user');
  };
  await app.click(app.button('Delete account'));
  assert.equal(calls, 1, 'without a fresh sign-in the server is not asked');
  assert.ok(!fake.log.includes('signOut'));
});

const signOutButtons = () => [...app.window.document.querySelectorAll<HTMLButtonElement>('button[aria-label="Sign out"]')];

test('sign-out: a record added just before signing out reaches the cloud first', async () => {
  for (const button of [0, 1]) {
    await app.reset();
    await open('History');
    await app.click(app.button('Add transaction'));
    await app.type(app.field('Amount (USD)'), '7.25');
    await app.type(app.field('Name / payee'), 'Coffee');
    await save();
    await app.click(signOutButtons()[button]!);
    assert.ok(app.hasButton('Continue with Google'), 'signed out');
    assert.deepEqual(app.confirmMessages, []);
    assert.equal((await readWallet('a')).transactions.at(-1)!.name, 'Coffee');
  }
});

test('sign-out: when the last edit cannot be saved the user is asked before it is lost', async () => {
  await open('History');
  const before = storedDocs('a');
  fake.before = (op) => {
    if (op === 'commit') throw new Error('permission-denied');
  };
  await app.click(app.button('Add transaction'));
  await app.type(app.field('Amount (USD)'), '7.25');
  await app.type(app.field('Name / payee'), 'Coffee');
  await save();
  await app.click(signOutButtons()[0]!);
  assert.match(app.confirmMessages.join(), /have not been saved to the cloud/);
  assert.ok(!app.hasButton('Continue with Google'), 'declining keeps the user signed in');
  assert.match(rows()[0]!, /^Coffee/);
  assert.deepEqual(storedDocs('a'), before);

  app.answerConfirm(true);
  await app.click(signOutButtons()[0]!);
  assert.ok(app.hasButton('Continue with Google'));
});

test('history: saving an open form keeps a change the phone made meanwhile', async () => {
  await open('History');
  await openRow('Corner shop');
  const phone = sampleWallet();
  phone.transactions[0]!.amount = usd(99_00);
  phone.transactions[0]!.baseAmount = usd(99_00);
  await app.settle(() => writeWallet('a', phone));
  await app.type(app.field('Notes'), 'with receipt');
  await save();
  const [edited] = (await synced()).transactions;
  assert.deepEqual([edited!.notes, edited!.amount, edited!.baseAmount], ['with receipt', usd(99_00), usd(99_00)]);
});

test('history: a note edit keeps split lines and wallet data from a newer phone app', async () => {
  const wallet = sampleWallet();
  const splitLines = [
    { id: 'l1', categoryId: 'food', amount: usd(10_00) },
    { id: 'l2', categoryId: 'home', amount: usd(2_50), note: 'soap' },
  ];
  wallet.transactions[0] = { ...wallet.transactions[0]!, splitLines };
  wallet.extraRootKeys = { budgets: [{ id: 'b1', limit: usd(300_00) }], goals: [{ id: 'g1' }] };
  await open('History', wallet);
  const before = (await readWallet('a')).transactions.find((t) => t.id === 't1')!;
  assert.deepEqual(before.splitLines, splitLines);
  await openRow('Corner shop');
  await app.type(app.field('Notes'), 'split receipt');
  await save();
  const cloud = await synced();
  const edited = cloud.transactions.find((t) => t.id === 't1')!;
  assert.deepEqual(edited, { ...before, notes: 'split receipt' });
  assert.deepEqual(cloud.extraRootKeys, wallet.extraRootKeys);
});

test('history: a one-sided transfer from an old wallet can still be edited', async () => {
  const wallet = sampleWallet();
  wallet.transactions = [makeTx({ id: 'old', accountId: 'bank', type: 'transfer', name: 'Old transfer', counterAccountId: null })];
  await open('History', wallet);
  await openRow('Old transfer');
  await app.type(app.field('Notes'), 'edited');
  await save();
  assert.deepEqual(app.alerts(), []);
  const [edited] = (await synced()).transactions;
  assert.deepEqual([edited!.notes, edited!.counterAccountId], ['edited', null]);
});

test('history: retrying a refused form creates the new category only once', async () => {
  const wallet = sampleWallet();
  wallet.transactions = [makeTx({
    id: 'emi', name: 'EMI', type: 'loan_repayment', accountId: 'bank', counterAccountId: 'euro', amount: usd(10_00), counterAmount: eur(9_00),
  })];
  await open('History', wallet);
  await openRow('EMI');
  await app.type(app.field('Destination amount (EUR)'), '');
  await app.type(app.field('Amount (USD)'), '20');
  await app.type(app.find('input[placeholder^="Or create"]'), 'Car');
  await save();
  assert.match(app.alerts().join(), /enter the destination amount/);
  await app.type(app.field('Destination amount (EUR)'), '18');
  await save();
  const cloud = await synced();
  const created = cloud.categories.filter((c) => c.name === 'Car');
  assert.equal(created.length, 1);
  assert.equal(cloud.transactions[0]!.categoryId, created[0]!.id);
});

test('history: a dialog receives focus and traps Tab inside it', async () => {
  await open('History');
  await app.click(app.button('Add transaction'));
  const dialog = app.find('[role="dialog"]');
  assert.ok(dialog.contains(app.window.document.activeElement));
  const buttons = dialog.querySelectorAll('button');
  const last = buttons[buttons.length - 1]!;
  last.focus();
  last.dispatchEvent(new app.window.KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true }));
  assert.ok(dialog.contains(app.window.document.activeElement));
  assert.notEqual(app.window.document.activeElement, last);
});