import assert from 'node:assert/strict';
import { test } from 'node:test';

import { decodeSnapshot, encodeSnapshot } from './ledgerCodec.ts';
import { accountBalanceMap } from './ledgerSelectors.ts';
import { convertMinor } from './money.ts';
import { deepFreeze, usd } from './testing/fixtures.ts';
import { knownIssue } from './testing/knownIssue.ts';

const wire = (value: unknown) => JSON.parse(JSON.stringify(value)) as Record<string, unknown>;
const roundTrip = (value: unknown) => wire(encodeSnapshot(decodeSnapshot(value)));

/** A wallet from a newer app: every object carries a field this client does not know. */
const NEWER_WALLET = deepFreeze({
  schemaVersion: 99,
  futureRoot: { list: [1, null, 'x'] },
  syncSettings: { enabled: true, futureSync: 1 },
  preferences: {
    baseCurrency: 'INR', displayCurrency: 'EUR', enabledCurrencies: ['INR', 'EUR'], locale: 'en_IN',
    startDayOfMonth: 5, homeWidgetOrder: ['a'], homeWidgetHidden: ['b'], homeWidgetSizes: { a: 'large' },
    homeWidgetFilters: { a: 'week' },
    homeWidgets: { order: ['a'], hidden: ['b'], sizes: { a: 'large' }, filters: { a: 'week' }, futureWidget: true },
    futureGenerationRules: [{ id: 'rule', futureRule: 1 }],
    hideSkippedInHistory: true, showExcludedAccounts: false, showArchivedAccounts: true,
    savedTags: ['trip'], futurePreference: { a: 1 },
  },
  accounts: [{
    id: 'loan', name: 'Loan', type: 'loan', currency: 'INR',
    openingBalance: { amountMinor: -500, currency: 'INR' }, openingBalances: [],
    color: 4294901760, institution: 'Bank', groupName: 'Debt',
    loanDetails: {
      loanKind: 'borrowed', principal: { amountMinor: 1000, currency: 'INR' }, repaymentAmount: null,
      interestRatePercent: 7.25, repaymentCount: 12, repaymentStartsOn: '2026-01-31T00:00:00.000',
      repaymentSourceAccountId: 'bank', recurrenceFrequency: 'monthly', recurrenceInterval: 1,
      recurrenceDaysOfWeek: null, recurrenceDaysOfMonth: [31], recurrenceEndDate: null,
      recurrenceLimit: 12, hideInterestInLedger: false, futureLoan: 'kept',
    },
    encryptedDetails: { iv: 'synthetic', data: 'opaque==' }, cardLast4: null, accountLast4: '0001',
    includeInTotals: false, includeInReports: false, includeInNetWorth: false, showOnHome: false,
    isArchived: true, sortOrder: 7, creditLimit: null, isDeleted: false, futureAccount: [{ x: 1 }],
  }],
  categories: [{
    id: 'cat', name: 'Food', kind: 'expense', color: '#FF00AA', parentId: 'root',
    isArchived: true, sortOrder: 3, futureCategory: 'kept',
  }],
  transactions: [{
    id: 'tx', type: 'future_type', status: 'future_status', source: 'sms', accountId: 'bank',
    counterAccountId: 'loan', amount: { amountMinor: 1, currency: 'USD' },
    baseAmount: { amountMinor: 83, currency: 'INR' }, counterAmount: { amountMinor: 2, currency: 'EUR' },
    originalAmount: { amountMinor: 3, currency: 'JPY' }, fxRate: 0.5, originalFxRate: 1.5,
    categoryId: 'cat', occurredAt: '2026-03-10T01:02:03.000456', locationLabel: 'Here',
    paymentMethod: 'upi', name: 'N', notes: '  spaced  ', importBatchId: 'b', recurrenceFrequency: 'weekly',
    recurrenceInterval: 2, recurrenceDaysOfWeek: [1], recurrenceDaysOfMonth: [], recurrenceLimit: 4,
    recurrenceEndDate: '2027-01-01T00:00:00.000Z',
    attachments: [{ id: 'a', source: 'camera', name: 'r', uri: 'file:///r', mimeType: null, futureAttachment: 1 }],
    tags: ['x'], isReimbursable: true, isTaxDeductible: true, isExcludedFromReports: true,
    sourceConfidence: 0.25, externalRef: 'e', originalTransactionId: 'o', postMode: 'auto', futureTx: { y: 2 },
  }],
  captureCandidates: [{ id: 'cap', futureCapture: 1 }],
  importBatches: [{ id: 'imp', futureImport: 1 }],
  exchangeRates: [{ base: 'USD', quote: 'INR', rate: 83, futureRate: 1 }],
});

test('codec: a wallet from a newer app survives a web save without losing a single field', () => {
  assert.deepEqual(roundTrip(NEWER_WALLET), wire(NEWER_WALLET));
});

test('codec: timestamps in every stored form become the same instant', () => {
  const instant = '2026-03-10T12:30:00.000Z';
  const millis = Date.parse(instant);
  const forms: [string, unknown, string][] = [
    ['UTC text', '2026-03-10T12:30:00Z', instant],
    ['offset text', '2026-03-10T18:00:00+05:30', instant],
    ['epoch millis', millis, instant],
    ['Firestore Timestamp', { toDate: () => new Date(millis) }, instant],
    ['millis-only Timestamp', { toMillis: () => millis }, instant],
    ['zone-less text', '2026-03-10T12:30:00.123456', '2026-03-10T12:30:00.123456'],
    ['missing', undefined, '1970-01-01T00:00:00.000Z'],
    ['garbage', 'yesterday', '1970-01-01T00:00:00.000Z'],
    ['impossible zone-less', '2026-99-99T12:30:00', '1970-01-01T00:00:00.000Z'],
    ['broken Timestamp', { toDate: () => new Date(NaN) }, '1970-01-01T00:00:00.000Z'],
  ];
  for (const [label, occurredAt, expected] of forms) {
    const { transactions } = decodeSnapshot({ transactions: [{ id: 't', amount: usd(1), occurredAt }] });
    assert.equal(transactions[0]!.occurredAt, expected, label);
  }
});

test('codec: an early wallet with only the basic fields decodes to usable defaults', () => {
  const { accounts, categories, transactions, preferences } = decodeSnapshot({
    accounts: [{ id: 'bank', currency: ' eur ' }],
    categories: [{ id: 'cat' }],
    transactions: [{ id: 'tx', accountId: 'bank', amount: { amountMinor: '250', currency: 'eur' } }],
  });
  const account = accounts[0]!;
  assert.deepEqual(
    [account.currency, account.openingBalance, account.includeInTotals, account.showOnHome, account.isArchived],
    ['EUR', { amountMinor: 0, currency: 'EUR' }, true, true, false],
  );
  assert.deepEqual([categories[0]!.kind, categories[0]!.isArchived], ['expense', false]);
  const tx = transactions[0]!;
  assert.deepEqual(
    [tx.type, tx.status, tx.amount, tx.baseAmount, tx.recurrenceInterval, tx.attachments],
    ['expense', 'cleared', { amountMinor: 250, currency: 'EUR' }, { amountMinor: 250, currency: 'EUR' }, 1, []],
  );
  assert.equal(preferences.baseCurrency, 'USD');
  assert.equal(accountBalanceMap(accounts, transactions).get('bank')?.amountMinor, -250);
});

test('codec: collections of the wrong shape become empty instead of crashing the app', () => {
  for (const broken of [null, 'text', 5, {}, true]) {
    const decoded = decodeSnapshot({
      accounts: broken, categories: broken, transactions: broken,
      captureCandidates: broken, importBatches: broken, exchangeRates: broken,
    });
    assert.deepEqual(
      [decoded.accounts, decoded.categories, decoded.transactions, decoded.exchangeRates],
      [[], [], [], []],
    );
    assert.deepEqual(decodeSnapshot(broken).transactions, []);
  }
});

test('codec: unreadable money stops the load instead of becoming a wrong amount', () => {
  const amounts = [null, undefined, 'ten', [], { amountMinor: 1.5 }, { amountMinor: '1.5' }, { amountMinor: null },
    { amountMinor: 2 ** 53 }, { amountMinor: 1, currency: '' }, { amountMinor: 1, currency: 5 }];
  for (const amount of amounts) {
    assert.throws(
      () => decodeSnapshot({ transactions: [{ id: 'good', amount: usd(1) }, { id: 'bad', amount }] }),
      /Money/,
      JSON.stringify(amount),
    );
  }
});

test('codec: unusable exchange rates are kept on disk but never break a conversion', () => {
  const rates = [{ base: 'EUR', quote: 'USD', rate: 'n/a' }, { quote: 'USD', rate: 2 }, { base: 'EUR', quote: 'USD', rate: 1.5 }];
  const decoded = decodeSnapshot({ exchangeRates: rates });
  assert.equal(convertMinor(100, 'EUR', 'USD', decoded.exchangeRates), 150);
  assert.deepEqual(roundTrip({ exchangeRates: rates }).exchangeRates, rates);
});

test('codec: hostile keys cannot reach an object prototype at any level', () => {
  const evil = '"__proto__":{"polluted":true},"constructor":{"prototype":{"polluted":true}},"prototype":{"polluted":true}';
  const money = `{"amountMinor":1,"currency":"USD",${evil}}`;
  const json = `{${evil},
    "preferences":{${evil},"homeWidgetSizes":{${evil},"ok":"large"},"homeWidgets":{${evil}}},
    "accounts":[{"id":"a","openingBalance":${money},"loanDetails":{${evil},"loanKind":"lent"},"encryptedDetails":{"iv":"x"},${evil}}],
    "categories":[{"id":"c",${evil}}],
    "transactions":[{"id":"t","amount":${money},"attachments":[{"id":"f",${evil}}],${evil}}]}`;
  const decoded = decodeSnapshot(JSON.parse(json));
  const objects = [
    decoded, decoded.preferences, decoded.preferences.homeWidgetSizes, decoded.accounts[0], decoded.accounts[0]!.loanDetails,
    decoded.accounts[0]!.openingBalance, decoded.categories[0], decoded.transactions[0], decoded.transactions[0]!.attachments[0],
  ];
  for (const object of objects) {
    assert.equal(Object.getPrototypeOf(object), Object.prototype);
    assert.equal((object as unknown as Record<string, unknown>).polluted, undefined);
  }
  assert.equal(({} as Record<string, unknown>).polluted, undefined);
  assert.doesNotMatch(JSON.stringify(encodeSnapshot(decoded)), /polluted/);
});

test('KNOWN ISSUE (low): an empty exchange-rate entry crashes every conversion', () => {
  const { exchangeRates } = decodeSnapshot({ exchangeRates: [null, { base: 'EUR', quote: 'USD', rate: 2 }] });
  return knownIssue('decodeSnapshot keeps entries that are not objects and parseRateRecord reads them', () =>
    assert.doesNotThrow(() => convertMinor(100, 'EUR', 'USD', exchangeRates, 'USD')));
});
