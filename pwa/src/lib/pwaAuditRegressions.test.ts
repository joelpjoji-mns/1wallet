import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { readOrCreateDeviceId } from './deviceId.ts';
import { decodeSnapshot, encodeSnapshot, isIncomingSnapshotSafer, preferencesFromJson, transactionFromJson } from './ledgerCodec.ts';
import {
  accountBalanceMap,
  cashCurrencyBalancesForAccount,
  convertForDisplayWithFallback,
  dailyCashflow,
  formatTransactionAmount,
  isPastLoan,
  parseLocalDateKey,
  shouldIncludeAccountInTotals,
  toLocalDateKey,
  transactionDisplayMeta,
  unconvertedCashPockets,
  upcomingTransactions,
} from './ledgerSelectors.ts';
import type { Account, TransactionRecord } from './ledgerTypes.ts';
import {
  convertMinor,
  currencyInputStep,
  formatMoney,
  isValidCurrencyCode,
  majorToMinor,
  minorToMajorString,
  minorUnitsForCurrency,
  normalizeLocale,
  sumMoney,
} from './money.ts';
import { buildTransactionPatch, transactionToFormValue } from './transactionEdit.ts';
import { applyAccountPatch } from './accountPatch.ts';
import { PendingSaveGuard } from './pendingSaveGuard.ts';
import { resolveOverwriteBaseline } from './conflictBaseline.ts';

function readSource(relativePath: string): string {
  return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

function makeAccount(overrides: Partial<Account> & Pick<Account, 'id' | 'name'>): Account {
  const currency = overrides.currency ?? 'USD';
  return {
    type: 'bank',
    currency,
    openingBalance: { amountMinor: 0, currency },
    includeInTotals: true,
    includeInReports: true,
    includeInNetWorth: true,
    showOnHome: true,
    isArchived: false,
    sortOrder: 0,
    ...overrides,
  };
}

function makeTx(
  overrides: Partial<TransactionRecord> & Pick<TransactionRecord, 'id' | 'accountId'>,
): TransactionRecord {
  const amount = overrides.amount ?? { amountMinor: 1000, currency: 'USD' };
  return {
    type: 'expense',
    status: 'cleared',
    source: 'manual',
    amount,
    baseAmount: overrides.baseAmount ?? amount,
    occurredAt: '2026-12-10T12:00:00.000Z',
    recurrenceInterval: 1,
    attachments: [],
    isReimbursable: false,
    isTaxDeductible: false,
    isExcludedFromReports: false,
    ...overrides,
  };
}

test('money.ts: minor units, input steps, formatting, and locale normalization for 0/2/3-decimal currencies', () => {
  assert.equal(normalizeLocale('en_US'), 'en-US');
  assert.equal(normalizeLocale('  '), 'en-US');

  assert.equal(minorUnitsForCurrency('jpy'), 0);
  assert.equal(minorUnitsForCurrency('KRW'), 0);
  assert.equal(minorUnitsForCurrency('VND'), 0);
  assert.equal(minorUnitsForCurrency('USD'), 2);
  assert.equal(minorUnitsForCurrency('KWD'), 3);
  assert.equal(minorUnitsForCurrency('BHD'), 3);
  assert.equal(minorUnitsForCurrency('OMR'), 3);

  assert.equal(currencyInputStep('JPY'), '1');
  assert.equal(currencyInputStep('USD'), '0.01');
  assert.equal(currencyInputStep('KWD'), '0.001');

  assert.equal(minorToMajorString(1234, 'JPY'), '1234');
  assert.equal(minorToMajorString(1234, 'USD'), '12.34');
  assert.equal(minorToMajorString(1234, 'KWD'), '1.234');

  assert.deepEqual(majorToMinor('1500', 'JPY'), { amountMinor: 1500 });
  assert.deepEqual(majorToMinor('12.34', 'USD'), { amountMinor: 1234 });
  assert.deepEqual(majorToMinor('1.234', 'KWD'), { amountMinor: 1234 });
  assert.deepEqual(majorToMinor('-4.5', 'USD'), { amountMinor: -450 });

  assert.match(formatMoney({ amountMinor: 1500, currency: 'JPY' }, 'en_US'), /1,500/);
  assert.match(formatMoney({ amountMinor: 1234, currency: 'USD' }, 'en_US'), /12\.34/);
  assert.match(formatMoney({ amountMinor: 1234, currency: 'KWD' }, 'en_US'), /1\.234/);
  assert.equal(sumMoney([{ amountMinor: 100, currency: 'usd' }, { amountMinor: 250, currency: 'USD' }], 'usd'), 350);
});

test('money.ts: strict validation rejects NaN, Infinity, garbage strings, unsafe integers, and invalid currencies', () => {
  for (const bad of ['', '   ', 'NaN', 'Infinity', '12abc', '99999999999999999999']) {
    const res = majorToMinor(bad, 'USD');
    assert.ok('error' in res, `expected error for input "${bad}"`);
  }
  assert.equal(isValidCurrencyCode('USD'), true);
  assert.equal(isValidCurrencyCode('jpy'), true);
  assert.equal(isValidCurrencyCode('US'), false);
  assert.equal(isValidCurrencyCode('123'), false);
});

test('money.ts: convertMinor picks latest rate, supports aliases, triangulation, cross-decimals, and rejects bad rates', () => {
  const rates = [
    { base: 'USD', quote: 'EUR', rate: 0.8, asOfDate: '2026-01-01T00:00:00.000Z' },
    { baseCurrency: 'usd', quoteCurrency: 'eur', rate: 0.9, asOfDate: '2026-06-01T00:00:00.000Z' },
    { fromCurrency: 'USD', toCurrency: 'JPY', rate: '150', asOfDate: '2026-06-01T00:00:00.000Z' },
    { base: 'USD', quote: 'GBP', rate: 0, asOfDate: '2026-06-01T00:00:00.000Z' },
    { base: 'USD', quote: 'CAD', rate: Number.NaN, asOfDate: '2026-06-01T00:00:00.000Z' },
  ];
  assert.equal(convertMinor(1000, 'usd', 'eur', rates), 900);
  // 10.00 USD -> 1500 JPY (0-decimal currency!)
  assert.equal(convertMinor(1000, 'USD', 'JPY', rates), 1500);
  // Triangulate EUR -> JPY via USD base currency: (1000 / 100) / 0.9 * 150 = 1667 JPY
  assert.equal(convertMinor(1000, 'EUR', 'JPY', rates, 'USD'), 1667);
  // Bad rates return null instead of NaN / Infinity
  assert.equal(convertMinor(1000, 'USD', 'GBP', rates), null);
  assert.equal(convertMinor(1000, 'USD', 'CAD', rates), null);
  assert.equal(convertMinor(1000, 'USD', 'CHF', rates), null);
});

test('ledgerSelectors: cash multi-currency openingBalances pockets convert via FX and flag unconverted pockets', () => {
  const cash = makeAccount({
    id: 'cash-1',
    name: 'Travel Cash',
    type: 'cash',
    currency: 'USD',
    openingBalance: { amountMinor: 5000, currency: 'USD' },
    openingBalances: [
      { amountMinor: 5000, currency: 'USD' },
      { amountMinor: 10000, currency: 'EUR' },
      { amountMinor: 3000, currency: 'JPY' },
    ],
  });
  const tx = makeTx({
    id: 'tx-eur',
    accountId: 'cash-1',
    type: 'expense',
    amount: { amountMinor: 2500, currency: 'EUR' },
    baseAmount: { amountMinor: 2750, currency: 'USD' },
  });
  const rates = [{ base: 'EUR', quote: 'USD', rate: 1.1, asOfDate: '2026-12-01T00:00:00.000Z' }];

  const pockets = cashCurrencyBalancesForAccount(cash, [tx]);
  assert.deepEqual(pockets, [
    { amountMinor: 5000, currency: 'USD' },
    { amountMinor: 7500, currency: 'EUR' },
    { amountMinor: 3000, currency: 'JPY' },
  ]);

  const balances = accountBalanceMap([cash], [tx], rates, 'USD');
  // 50.00 USD + (75.00 EUR * 1.1 = 82.50 USD) = 132.50 USD (JPY excluded from raw sum since no rate)
  assert.equal(balances.get('cash-1')?.amountMinor, 13250);
  const unconverted = unconvertedCashPockets(cash, [tx], rates, 'USD');
  assert.deepEqual(unconverted, [{ amountMinor: 3000, currency: 'JPY' }]);
});

test('ledgerSelectors: shouldIncludeAccountInTotals, transaction sign/color, and convertForDisplayWithFallback', () => {
  assert.equal(shouldIncludeAccountInTotals(makeAccount({ id: 'a', name: 'A' })), true);
  assert.equal(shouldIncludeAccountInTotals(makeAccount({ id: 'b', name: 'B', isArchived: true })), false);
  assert.equal(shouldIncludeAccountInTotals(makeAccount({ id: 'c', name: 'C', isDeleted: true })), false);
  assert.equal(shouldIncludeAccountInTotals(makeAccount({ id: 'd', name: 'D', includeInTotals: false })), false);

  assert.equal(transactionDisplayMeta(makeTx({ id: '1', accountId: 'a', type: 'refund' })).sign, '+');
  assert.equal(transactionDisplayMeta(makeTx({ id: '2', accountId: 'a', type: 'loan_repayment' })).sign, '-');
  assert.equal(transactionDisplayMeta(makeTx({ id: '3', accountId: 'a', type: 'transfer' })).sign, '');
  assert.equal(
    transactionDisplayMeta(makeTx({ id: '4', accountId: 'a', type: 'adjustment', amount: { amountMinor: -500, currency: 'USD' } })).sign,
    '-',
  );
  assert.match(formatTransactionAmount(makeTx({ id: '5', accountId: 'a', type: 'expense', amount: { amountMinor: 1200, currency: 'USD' } }), 'en_US'), /^-\$12\.00$/);

  assert.equal(
    convertForDisplayWithFallback(
      { amountMinor: 1000, currency: 'EUR' },
      'USD',
      [],
      'USD',
      { amountMinor: 1120, currency: 'USD' },
    ),
    1120,
  );
  assert.equal(
    convertForDisplayWithFallback({ amountMinor: 1000, currency: 'EUR' }, 'USD', [], 'USD', null),
    null,
  );
});

test('ledgerSelectors: Calendar local date keys, FX dailyCashflow, and upcomingTransactions parity', () => {
  const local = parseLocalDateKey('2026-12-01');
  assert.equal(local.getFullYear(), 2026);
  assert.equal(local.getMonth(), 11);
  assert.equal(local.getDate(), 1);
  assert.equal(toLocalDateKey(local.toISOString()), '2026-12-01');

  const noon = new Date(2026, 11, 5, 12, 0, 0).toISOString();
  const txs: TransactionRecord[] = [
    makeTx({ id: 'inc-eur', accountId: 'a', type: 'income', amount: { amountMinor: 1000, currency: 'EUR' }, occurredAt: noon }),
    makeTx({ id: 'exp-chf', accountId: 'a', type: 'expense', amount: { amountMinor: 500, currency: 'CHF' }, baseAmount: { amountMinor: 500, currency: 'CHF' }, occurredAt: noon }),
  ];
  const rates = [{ base: 'EUR', quote: 'USD', rate: 1.2, asOfDate: '2026-12-01T00:00:00.000Z' }];
  const cf = dailyCashflow(txs, rates, 'USD', 'USD');
  const bucket = cf.get('2026-12-05');
  assert.ok(bucket);
  assert.equal(bucket.incomeMinor, 1200);
  assert.equal(bucket.expenseMinor, 0);
  assert.deepEqual(bucket.unconvertedCurrencies, ['CHF']);

  const liveAcc = makeAccount({ id: 'acc-live', name: 'Checking' });
  const deletedAcc = makeAccount({ id: 'acc-del', name: 'Old', isDeleted: true });
  const paidLoan = makeAccount({
    id: 'loan-paid',
    name: 'Paid Loan',
    type: 'loan',
    openingBalance: { amountMinor: 0, currency: 'USD' },
    loanDetails: { principal: { amountMinor: 10000, currency: 'USD' } },
  });
  const soon = '2026-12-15T10:00:00.000Z';
  const upcoming = upcomingTransactions(
    [
      makeTx({ id: 'u1', accountId: 'acc-live', status: 'scheduled', occurredAt: soon }),
      makeTx({ id: 'u2', accountId: 'acc-live', status: 'paused', occurredAt: soon }),
      makeTx({ id: 'u3', accountId: 'acc-del', status: 'scheduled', occurredAt: soon }),
      makeTx({ id: 'u4', accountId: 'acc-live', counterAccountId: 'loan-paid', type: 'loan_repayment', status: 'scheduled', occurredAt: soon }),
    ],
    '2026-12-10T00:00:00.000Z',
    30,
    [liveAcc, deletedAcc, paidLoan],
  );
  assert.deepEqual(
    upcoming.map((t) => t.id),
    ['u1', 'u2'],
  );
});

test('ledgerCodec: round-trips extraRootKeys, hex colors, string numbers, legacy homeWidgets, creditLimit currency, tags, and defaults', () => {
  const decoded = decodeSnapshot({
    futureTopLevelField: { v: 99 },
    preferences: {
      baseCurrency: 'eur',
      displayCurrency: 'jpy',
      enabledCurrencies: ['eur', 'jpy'],
      homeWidgets: {
        order: ['balance', 'recent'],
        hidden: ['loans'],
        sizes: { balance: 'wide' },
        filters: { recent: 'month' },
        customWidgetMeta: 'preserve-me',
      },
      futureGenerationRules: [{ id: 'r1' }, 'bad-entry', 42],
    },
    accounts: [
      {
        id: '   ',
        name: 'Card',
        type: 'credit_card',
        currency: 'gbp',
        color: '#3b82f6',
        openingBalance: { amountMinor: 0 },
        creditLimit: { amountMinor: 500000 },
        loanDetails: {
          interestRatePercent: '6.5',
          repaymentCount: '24',
          recurrenceLimit: '12.6',
          recurrenceInterval: 0,
          recurrenceDaysOfWeek: [],
          recurrenceDaysOfMonth: [1.4, 15.6],
        },
      },
    ],
    categories: [
      {
        id: 'cat-1',
        name: 'Travel',
        kind: 'expense',
        color: '#ff112233',
      },
    ],
    transactions: [
      {
        id: 'tx-1',
        accountId: 'acc-1',
        amount: { amountMinor: 1000, currency: 'eur' },
        fxRate: '1.12',
        originalFxRate: '1.08',
        sourceConfidence: '0.95',
        recurrenceLimit: '5',
        recurrenceInterval: -3,
        recurrenceDaysOfWeek: [],
        attachments: [{ id: '', uri: 'file://receipt.pdf' }],
        tags: ['work', 'reimburse'],
      },
    ],
  });

  assert.deepEqual(decoded.extraRootKeys, { futureTopLevelField: { v: 99 } });
  assert.equal(decoded.preferences.baseCurrency, 'EUR');
  assert.equal(decoded.preferences.displayCurrency, 'JPY');
  assert.deepEqual(decoded.preferences.homeWidgetOrder, ['balance', 'recent']);
  assert.deepEqual(decoded.preferences.homeWidgetHidden, ['loans']);
  assert.deepEqual(decoded.preferences.homeWidgetSizes, { balance: 'wide' });
  assert.deepEqual(decoded.preferences.homeWidgetFilters, { recent: 'month' });
  assert.deepEqual(decoded.preferences.futureGenerationRules, [{ id: 'r1' }]);

  const acc = decoded.accounts[0]!;
  assert.ok(acc.id.startsWith('acc_'), 'blank id must be replaced by generated id');
  assert.equal(acc.currency, 'GBP');
  assert.equal(acc.color, '#3b82f6');
  assert.equal(acc.creditLimit?.currency, 'GBP');
  assert.equal(acc.loanDetails?.interestRatePercent, 6.5);
  assert.equal(acc.loanDetails?.repaymentCount, 24);
  assert.equal(acc.loanDetails?.recurrenceLimit, 13);
  assert.equal(acc.loanDetails?.recurrenceInterval, 1);
  assert.deepEqual(acc.loanDetails?.recurrenceDaysOfWeek, []);
  assert.deepEqual(acc.loanDetails?.recurrenceDaysOfMonth, [1, 16]);

  assert.equal(decoded.categories[0]?.color, '#ff112233');

  const tx = decoded.transactions[0]!;
  assert.equal(tx.amount.currency, 'EUR');
  assert.equal(tx.fxRate, 1.12);
  assert.equal(tx.originalFxRate, 1.08);
  assert.equal(tx.sourceConfidence, 0.95);
  assert.equal(tx.recurrenceLimit, 5);
  assert.equal(tx.recurrenceInterval, 1);
  assert.deepEqual(tx.recurrenceDaysOfWeek, []);
  assert.equal(tx.attachments[0]?.source, 'file');
  assert.equal(tx.attachments[0]?.name, 'Attachment');
  assert.deepEqual(tx.tags, ['work', 'reimburse']);

  const encoded = encodeSnapshot(decoded) as {
    futureTopLevelField?: unknown;
    preferences: { homeWidgets: Record<string, unknown> };
    transactions: Array<{ tags?: string[] }>;
  };
  assert.deepEqual(encoded.futureTopLevelField, { v: 99 });
  assert.equal(encoded.preferences.homeWidgets.customWidgetMeta, 'preserve-me');
  assert.deepEqual(encoded.transactions[0]?.tags, ['work', 'reimburse']);

  // Empty string numbers stay null rather than coercing to 0.
  const blankNums = transactionFromJson({
    id: 'tx-2',
    accountId: 'a',
    amount: { amountMinor: 10, currency: 'USD' },
    fxRate: '   ',
    recurrenceLimit: '',
  });
  assert.equal(blankNums.fxRate, null);
  assert.equal(blankNums.recurrenceLimit, null);

  const prefs = preferencesFromJson({ showArchivedAccounts: true, showExcludedAccounts: false });
  assert.equal(prefs.showArchivedAccounts, true);
  assert.equal(prefs.showExcludedAccounts, false);
});

test('deviceId: caps stored id length at <= 80 and caches ephemeral fallback when storage throws', () => {
  const store = new Map<string, string>();
  const mockStorage = {
    getItem: (k: string) => store.get(k) ?? null,
    setItem: (k: string, v: string) => {
      store.set(k, v);
    },
  };
  store.set('1wallet:web-device-id', 'x'.repeat(120));
  const regenerated = readOrCreateDeviceId(mockStorage);
  assert.ok(regenerated.length >= 8 && regenerated.length <= 80);
  assert.equal(readOrCreateDeviceId(mockStorage), regenerated);

  const throwingStorage = {
    getItem: () => {
      throw new Error('blocked');
    },
    setItem: () => {
      throw new Error('blocked');
    },
  };
  const firstFallback = readOrCreateDeviceId(throwingStorage);
  const secondFallback = readOrCreateDeviceId(throwingStorage);
  assert.equal(firstFallback, secondFallback);
  assert.ok(firstFallback.length >= 8 && firstFallback.length <= 80);
});

test('transactionEdit: preserves baseAmount, counterAccountId for transfer/card_payment/loan_repayment, handles FX/cross-currency, and rejects invalid inputs', () => {
  const usdBank = makeAccount({ id: 'usd', name: 'USD Bank', currency: 'USD' });
  const usdCard = makeAccount({ id: 'card', name: 'USD Card', type: 'credit_card', currency: 'USD' });
  const usdLoan = makeAccount({ id: 'loan', name: 'USD Loan', type: 'loan', currency: 'USD' });
  const eurBank = makeAccount({ id: 'eur', name: 'EUR Bank', currency: 'EUR' });
  const jpyBank = makeAccount({ id: 'jpy', name: 'JPY Bank', currency: 'JPY' });
  const accounts = [usdBank, usdCard, usdLoan, eurBank, jpyBank];
  const rates = [{ base: 'EUR', quote: 'USD', rate: 1.15, asOfDate: '2026-12-01T00:00:00.000Z' }];

  // Editing note on FX expense preserves existing baseAmount verbatim (even if rate changed).
  const existingFx = makeTx({
    id: 'tx-fx',
    accountId: 'eur',
    amount: { amountMinor: 1000, currency: 'EUR' },
    baseAmount: { amountMinor: 1100, currency: 'USD' },
  });
  const keepBase = buildTransactionPatch({
    input: {
      id: 'tx-fx',
      type: 'expense',
      status: 'cleared',
      accountId: 'eur',
      counterAccountId: '',
      categoryId: 'cat-1',
      amountMajor: '10.00',
      counterAmountMajor: '',
      currency: 'EUR',
      occurredAt: '2026-12-10T12:00',
      name: 'Updated note',
      notes: '',
      recurrenceFrequency: '',
    },
    existing: existingFx,
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('patch' in keepBase);
  assert.equal('baseAmount' in keepBase.patch, false);
  assert.deepEqual({ ...existingFx, ...keepBase.patch }.baseAmount, { amountMinor: 1100, currency: 'USD' });
  assert.equal(keepBase.notice, null);

  // Changing amount on FX expense recomputes baseAmount when FX rate exists.
  const recomputed = buildTransactionPatch({
    input: {
      id: 'tx-fx',
      type: 'expense',
      status: 'cleared',
      accountId: 'eur',
      counterAccountId: '',
      categoryId: 'cat-1',
      amountMajor: '20.00',
      counterAmountMajor: '',
      currency: 'EUR',
      occurredAt: '2026-12-10T12:00',
      name: 'Doubled',
      notes: '',
      recurrenceFrequency: '',
    },
    existing: existingFx,
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('patch' in recomputed);
  assert.deepEqual(recomputed.patch.baseAmount, { amountMinor: 2300, currency: 'USD' });

  // Changing amount with no stored FX rate converts at the rate the record
  // was saved at (JPY 1000 = USD 6.50), like Flutter.
  const noRate = buildTransactionPatch({
    input: {
      id: 'tx-jpy',
      type: 'expense',
      status: 'cleared',
      accountId: 'jpy',
      counterAccountId: '',
      categoryId: '',
      amountMajor: '2000',
      counterAmountMajor: '',
      currency: 'JPY',
      occurredAt: '2026-12-10T12:00',
      name: 'Ramen',
      notes: '',
      recurrenceFrequency: '',
    },
    existing: makeTx({
      id: 'tx-jpy',
      accountId: 'jpy',
      amount: { amountMinor: 1000, currency: 'JPY' },
      baseAmount: { amountMinor: 650, currency: 'USD' },
    }),
    accounts,
    exchangeRates: [],
    baseCurrency: 'USD',
  });
  assert.ok('patch' in noRate);
  assert.deepEqual(noRate.patch.amount, { amountMinor: 2000, currency: 'JPY' });
  assert.deepEqual(noRate.patch.baseAmount, { amountMinor: 1300, currency: 'USD' });
  assert.equal(noRate.notice, null);

  // With no rate at all, the existing baseAmount is kept and a notice warns.
  const unrated = makeTx({
    id: 'tx-jpy',
    accountId: 'jpy',
    amount: { amountMinor: 1000, currency: 'JPY' },
    baseAmount: { amountMinor: 1000, currency: 'JPY' },
  });
  const noRateAtAll = buildTransactionPatch({
    input: { ...transactionToFormValue(unrated), amountMajor: '2000' },
    existing: unrated,
    accounts,
    exchangeRates: [],
    baseCurrency: 'USD',
  });
  assert.ok('patch' in noRateAtAll);
  assert.deepEqual(noRateAtAll.patch, { amount: { amountMinor: 2000, currency: 'JPY' } });
  assert.ok(noRateAtAll.notice);

  // Same-currency card_payment and loan_repayment preserve counterAccountId & update counterAmount.
  for (const [txType, counterId] of [
    ['transfer', 'card'],
    ['card_payment', 'card'],
    ['loan_repayment', 'loan'],
  ] as const) {
    const res = buildTransactionPatch({
      input: {
        id: `tx-${txType}`,
        type: txType,
        status: 'cleared',
        accountId: 'usd',
        counterAccountId: counterId,
        categoryId: 'cat-stale',
        amountMajor: '250.00',
        counterAmountMajor: '',
        currency: 'USD',
        occurredAt: '2026-12-10T12:00',
        name: txType,
        notes: '',
        recurrenceFrequency: '',
      },
      existing: makeTx({
        id: `tx-${txType}`,
        type: txType,
        accountId: 'usd',
        counterAccountId: counterId,
        amount: { amountMinor: 10000, currency: 'USD' },
        counterAmount: { amountMinor: 10000, currency: 'USD' },
      }),
      accounts,
      exchangeRates: rates,
      baseCurrency: 'USD',
    });
    assert.ok('patch' in res);
    assert.equal(res.patch.counterAccountId, counterId);
    assert.deepEqual(res.patch.counterAmount, { amountMinor: 25000, currency: 'USD' });
    if (txType === 'transfer' || txType === 'card_payment') {
      assert.equal(res.patch.categoryId, null);
    } else {
      assert.equal(res.patch.categoryId, 'cat-stale');
    }
  }

  // Non-counter type clears counterAccountId and counterAmount.
  const expenseClear = buildTransactionPatch({
    input: {
      type: 'expense',
      status: 'cleared',
      accountId: 'usd',
      counterAccountId: 'card',
      categoryId: 'cat-1',
      amountMajor: '10.00',
      counterAmountMajor: '',
      currency: 'USD',
      occurredAt: '2026-12-10T12:00',
      name: 'Coffee',
      notes: '',
      recurrenceFrequency: '',
    },
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('patch' in expenseClear);
  assert.equal(expenseClear.patch.counterAccountId, null);
  assert.equal(expenseClear.patch.counterAmount, null);

  // Cross-currency transfer requires counterAmount when amount changed and blank.
  const crossMissing = buildTransactionPatch({
    input: {
      id: 'tx-cross',
      type: 'transfer',
      status: 'cleared',
      accountId: 'usd',
      counterAccountId: 'eur',
      categoryId: '',
      amountMajor: '200.00',
      counterAmountMajor: '',
      currency: 'USD',
      occurredAt: '2026-12-10T12:00',
      name: 'FX transfer',
      notes: '',
      recurrenceFrequency: '',
    },
    existing: makeTx({
      id: 'tx-cross',
      type: 'transfer',
      accountId: 'usd',
      counterAccountId: 'eur',
      amount: { amountMinor: 10000, currency: 'USD' },
      counterAmount: { amountMinor: 9000, currency: 'EUR' },
    }),
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('error' in crossMissing);

  // LED-5: a counter-type record without a destination is one-legged money.
  const oneLeggedInput = {
    type: 'transfer',
    status: 'cleared',
    accountId: 'usd',
    counterAccountId: '',
    categoryId: '',
    amountMajor: '50.00',
    counterAmountMajor: '',
    currency: 'USD',
    occurredAt: '2026-12-10T12:00',
    name: 'No destination',
    notes: '',
    recurrenceFrequency: '',
  } as const;
  for (const type of ['transfer', 'card_payment', 'loan_repayment'] as const) {
    const created = buildTransactionPatch({
      input: { ...oneLeggedInput, type },
      accounts,
      exchangeRates: rates,
      baseCurrency: 'USD',
    });
    assert.deepEqual(created, { error: 'Please select a destination account.' }, type);
    const unknownDestination = buildTransactionPatch({
      input: { ...oneLeggedInput, type, counterAccountId: 'gone' },
      accounts,
      exchangeRates: rates,
      baseCurrency: 'USD',
    });
    assert.ok('error' in unknownDestination, `${type} with unknown destination`);
  }
  const droppedDestination = buildTransactionPatch({
    input: { ...oneLeggedInput, id: 'tx-two-legged' },
    existing: makeTx({ id: 'tx-two-legged', type: 'transfer', accountId: 'usd', counterAccountId: 'card' }),
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('error' in droppedDestination);
  const legacyOneLegged = buildTransactionPatch({
    input: { ...oneLeggedInput, id: 'tx-legacy' },
    existing: makeTx({ id: 'tx-legacy', type: 'transfer', accountId: 'usd', counterAccountId: null }),
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('patch' in legacyOneLegged, 'legacy one-legged records stay editable');

  // Negative adjustment is allowed; invalid date and NaN amount are rejected.
  const adj = buildTransactionPatch({
    input: {
      type: 'adjustment',
      status: 'cleared',
      accountId: 'usd',
      counterAccountId: '',
      categoryId: '',
      amountMajor: '-15.25',
      counterAmountMajor: '',
      currency: 'USD',
      occurredAt: '2026-12-10T12:00',
      name: 'Balance adj',
      notes: '',
      recurrenceFrequency: '',
    },
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('patch' in adj);
  assert.deepEqual(adj.patch.amount, { amountMinor: -1525, currency: 'USD' });

  const badDate = buildTransactionPatch({
    input: {
      type: 'expense',
      status: 'cleared',
      accountId: 'usd',
      counterAccountId: '',
      categoryId: '',
      amountMajor: '10',
      counterAmountMajor: '',
      currency: 'USD',
      occurredAt: 'not-a-date',
      name: '',
      notes: '',
      recurrenceFrequency: '',
    },
    accounts,
    exchangeRates: rates,
    baseCurrency: 'USD',
  });
  assert.ok('error' in badDate);
});

test('PWA source guards: HomePage, HistoryPage, PlannerPage, TransactionModal, AccountModal, Workspace, WalletDataContext, App, and sw.js', () => {
  const home = readSource('../pages/HomePage.tsx');
  // Behaviour of shouldIncludeAccountInTotals is covered in the ledgerSelectors test; Home must filter with it.
  assert.match(home, /accounts\.filter\(\(a\) => shouldIncludeAccountInTotals\(a\)\)/);
  assert.doesNotMatch(home, /a\.isDeleted \|\| a\.includeInTotals/);
  assert.match(home, /key=\{category\?\.id \?\? categoryId\}/);
  assert.match(home, /setMonthStart/);
  assert.match(home, /visibilitychange/);
  assert.match(home, /INCOME_TYPES\.has/);
  assert.match(home, /rootCategoryFor/);
  assert.match(home, /Account groups/);
  assert.match(home, /var\(--positive\)/);
  assert.match(home, /var\(--negative\)/);

  const history = readSource('../pages/HistoryPage.tsx');
  assert.match(history, /hideSkippedInHistory/);
  assert.match(history, /buildTransactionPatch/);

  const planner = readSource('../pages/PlannerPage.tsx');
  assert.match(planner, /!a\.isArchived && !a\.isDeleted && a\.loanDetails/);
  assert.match(planner, /EXPENSE_TYPES\.has/);
  assert.match(planner, /setNowIso/);
  assert.match(planner, /visibilitychange/);

  const txModal = readSource('../components/TransactionModal.tsx');
  assert.doesNotMatch(txModal, /value="planned"/);
  assert.match(txModal, /aria-labelledby=/);
  assert.match(txModal, /e\.key === 'Escape'/);
  assert.match(txModal, /INCOME_TYPES\.has/);

  const accModal = readSource('../components/AccountModal.tsx');
  assert.match(accModal, /'credit_card'/);
  assert.match(accModal, /isValidCurrencyCode/);
  assert.match(accModal, /aria-labelledby=/);
  assert.match(accModal, /e\.key === 'Escape'/);

  const workspace = readSource('../Workspace.tsx');
  assert.match(workspace, /<MobileTopBar/);
  assert.match(workspace, /<HomeBottomIsland activeSection=\{activeSection\} onSectionChange=\{setActiveSection\} \/>/);

  const context = readSource('../context/WalletDataContext.tsx');
  assert.doesNotMatch(context, /VITE_ACCOUNT_DELETION_ENABLED/);
  assert.match(context, /beforeunload/);
  assert.match(context, /canMutateInPhase/);
  assert.match(context, /conflictGenerationRef/);

  const app = readSource('../App.tsx');
  assert.match(app, /class ErrorBoundary/);
  assert.match(app, /firebaseConfigured/);

  const sw = readSource('../../public/sw.js');
  assert.match(sw, /response\.type === 'basic'/);
  assert.match(sw, /text\/html/);
  assert.match(sw, /config\.env/);
  assert.match(sw, /\.catch\(\(\) => \{\}\)/);
});

test('F-08/F-11/F-18/F-19: PWA user-data check, currency boundaries, cash counter legs, and conflict guard', async () => {
  const withTags = decodeSnapshot({
    preferences: { savedTags: ['trip'] },
    accounts: [],
    categories: [],
    transactions: [],
  });
  const empty = decodeSnapshot({});
  assert.equal(isIncomingSnapshotSafer(withTags, empty), false);

  const usdBank = makeAccount({ id: 'usd', name: 'USD', openingBalance: { amountMinor: 1000, currency: 'USD' } });
  const cash = makeAccount({
    id: 'cash',
    name: 'Cash',
    type: 'cash',
    openingBalance: { amountMinor: 1000, currency: 'USD' },
    openingBalances: [{ amountMinor: 1000, currency: 'USD' }],
  });
  const txs = [
    makeTx({ id: 'fx-mismatch', accountId: 'usd', amount: { amountMinor: 500, currency: 'EUR' } }),
    makeTx({ id: 'neg-income', accountId: 'cash', type: 'income', amount: { amountMinor: -200, currency: 'USD' } }),
    makeTx({
      id: 'repay-cash',
      accountId: 'usd',
      counterAccountId: 'cash',
      type: 'loan_repayment',
      amount: { amountMinor: 300, currency: 'USD' },
      counterAmount: { amountMinor: 300, currency: 'USD' },
    }),
  ];
  const balances = accountBalanceMap([usdBank, cash], txs);
  assert.equal(balances.get('usd')?.amountMinor, 700);
  const cashPockets = cashCurrencyBalancesForAccount(cash, txs);
  assert.equal(cashPockets.find((m) => m.currency === 'USD')?.amountMinor, 1100);

  // A failed save is re-queued, but never over a newer pending edit.
  const guard = new PendingSaveGuard<string>();
  guard.setActiveUid('u1');
  assert.equal(guard.requeueIfIdle('u1', 'failed-save'), true);
  assert.equal(guard.take()?.payload, 'failed-save');
  guard.schedule('u1', 'newer-edit');
  assert.equal(guard.requeueIfIdle('u1', 'failed-save'), false);
  assert.equal(guard.take()?.payload, 'newer-edit');

  // Archiving an account pauses its scheduled plans and keeps encryptedDetails.
  const secured = makeAccount({ id: 'sec', name: 'Sec', encryptedDetails: { pin: 'cipher' } });
  const snapshot = {
    ...decodeSnapshot({}),
    accounts: [secured, usdBank],
    transactions: [
      makeTx({ id: 'plan-src', accountId: 'sec', status: 'scheduled' }),
      makeTx({ id: 'plan-dst', accountId: 'usd', counterAccountId: 'sec', type: 'transfer', status: 'scheduled' }),
      makeTx({ id: 'other-plan', accountId: 'usd', status: 'scheduled' }),
      makeTx({ id: 'cleared', accountId: 'sec' }),
    ],
  };
  const archived = applyAccountPatch(snapshot, 'sec', { isArchived: true, encryptedDetails: { pin: 'leak' } });
  assert.deepEqual(
    archived.transactions.map((tx) => [tx.id, tx.status]),
    [['plan-src', 'paused'], ['plan-dst', 'paused'], ['other-plan', 'scheduled'], ['cleared', 'cleared']],
  );
  assert.deepEqual(archived.accounts[0].encryptedDetails, { pin: 'cipher' });
  assert.equal(archived.accounts[0].isArchived, true);
  const renamed = applyAccountPatch(snapshot, 'sec', { name: 'Renamed' });
  assert.equal(renamed.transactions, snapshot.transactions);

  // The conflict overwrite baseline comes from a full download (with existingChunkIds) unless a preview exists.
  const downloads: string[] = [];
  const download = async () => {
    downloads.push('full');
    return { meta: { revision: 7, existingChunkIds: ['c0', 'c3'] } };
  };
  assert.deepEqual(await resolveOverwriteBaseline(undefined, download), { revision: 7, existingChunkIds: ['c0', 'c3'] });
  assert.deepEqual(downloads, ['full']);
  const preview = { revision: 9, existingChunkIds: ['c0'] };
  assert.equal(await resolveOverwriteBaseline(preview, download), preview);
  assert.deepEqual(downloads, ['full']);
});

test('F-26/F-34: transactionDisplayMeta uses CSS tokens and isPastLoan requires positive principal for lent loans', () => {
  const incomeMeta = transactionDisplayMeta(makeTx({ id: 'inc', type: 'income' }));
  const expenseMeta = transactionDisplayMeta(makeTx({ id: 'exp', type: 'expense' }));
  assert.equal(incomeMeta.color, 'var(--positive, #8ED99F)');
  assert.equal(expenseMeta.color, 'var(--negative, #FFB4AB)');

  const zeroLentLoan = makeAccount({
    id: 'lent-zero',
    name: 'Lent Zero',
    type: 'loan',
    openingBalance: { amountMinor: 0, currency: 'USD' },
    loanDetails: { loanKind: 'lent', principal: { amountMinor: 0, currency: 'USD' } },
  });
  const activeLentLoan = makeAccount({
    id: 'lent-active',
    name: 'Lent Active',
    type: 'loan',
    openingBalance: { amountMinor: 5000, currency: 'USD' },
    loanDetails: { loanKind: 'lent', principal: { amountMinor: 5000, currency: 'USD' } },
  });
  const repaidBalances = new Map([
    [zeroLentLoan.id, { amountMinor: 0, currency: 'USD' }],
    [activeLentLoan.id, { amountMinor: 0, currency: 'USD' }],
  ]);
  assert.equal(isPastLoan(zeroLentLoan, repaidBalances), false);
  assert.equal(isPastLoan(activeLentLoan, repaidBalances), true);
});

test('LED-3: upcomingTransactions hides repayment plans of a settled lent loan', () => {
  const bank = makeAccount({ id: 'bank', name: 'Bank' });
  const lent = makeAccount({
    id: 'lent',
    name: 'Loan to Sam',
    type: 'loan',
    openingBalance: { amountMinor: 5000, currency: 'USD' },
    loanDetails: { loanKind: 'lent', principal: { amountMinor: 5000, currency: 'USD' } },
  });
  const plan = makeTx({
    id: 'plan',
    type: 'transfer',
    status: 'scheduled',
    accountId: 'lent',
    counterAccountId: 'bank',
    amount: { amountMinor: 2500, currency: 'USD' },
    counterAmount: { amountMinor: 2500, currency: 'USD' },
    occurredAt: '2026-12-12T12:00:00.000Z',
  });
  const received = makeTx({
    id: 'received',
    type: 'transfer',
    accountId: 'lent',
    counterAccountId: 'bank',
    amount: { amountMinor: 5000, currency: 'USD' },
    counterAmount: { amountMinor: 5000, currency: 'USD' },
  });
  const from = '2026-12-11T00:00:00.000Z';
  assert.deepEqual(
    upcomingTransactions([plan], from, 30, [bank, lent]).map((t) => t.id),
    ['plan'],
  );
  assert.deepEqual(upcomingTransactions([plan, received], from, 30, [bank, lent]), []);
});
