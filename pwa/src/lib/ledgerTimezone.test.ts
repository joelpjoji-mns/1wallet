// Node runs each test file in its own process, so changing the process time
// zone here cannot affect any other file.
import assert from 'node:assert/strict';
import { after, test } from 'node:test';

import { decodeSnapshot, transactionFromJson } from './ledgerCodec.ts';
import { dailyCashflow, parseLocalDateKey, toLocalDateKey } from './ledgerSelectors.ts';
import { buildTransactionPatch } from './transactionEdit.ts';
import { startApp } from './testing/appHarness.mjs';
import { makeAccount, makeTx, usd } from './testing/fixtures.ts';
import { knownIssue } from './testing/knownIssue.ts';

/** Zone to its `getTimezoneOffset()` in January. */
const JANUARY_OFFSET: Record<string, number> = {
  UTC: 0,
  'America/Los_Angeles': 480,
  'America/New_York': 300,
  'Asia/Kolkata': -330,
  'Asia/Tokyo': -540,
  'Pacific/Kiritimati': -840,
};
const ZONES = Object.keys(JANUARY_OFFSET);
const originalZone = process.env.TZ;

function inZone<T>(zone: string, body: () => T): T {
  process.env.TZ = zone;
  if (new Date(2026, 0, 1).getTimezoneOffset() !== JANUARY_OFFSET[zone]) {
    throw new Error(`this machine did not switch to ${zone}`);
  }
  return body();
}

const app = await startApp();
const { transactionToFormValue } = await import('../components/TransactionModal.tsx');

after(async () => {
  if (originalZone === undefined) delete process.env.TZ;
  else process.env.TZ = originalZone;
  await app.close();
});

const expenseDays = (...occurredAt: string[]) => [
  ...dailyCashflow(occurredAt.map((at, i) => makeTx({ id: `tx-${i}`, accountId: 'bank', occurredAt: at }))),
].map(([day, bucket]) => [day, bucket.expenseMinor]);

test('cashflow: midnight splits days in the viewer\'s own time zone', () => {
  const lastMoment = '2026-03-10T14:59:59.999Z';
  const midnightInTokyo = '2026-03-10T15:00:00.000Z';
  inZone('Asia/Tokyo', () =>
    assert.deepEqual(expenseDays(lastMoment, midnightInTokyo), [['2026-03-10', 1000], ['2026-03-11', 1000]]));
  inZone('America/Los_Angeles', () =>
    assert.deepEqual(expenseDays(lastMoment, midnightInTokyo), [['2026-03-10', 2000]]));
});

test('cashflow: daylight-saving days hold 23 and 25 hours without losing or moving a transaction', () => {
  const hourly = (fromUtc: string, hours: number) =>
    Array.from({ length: hours }, (_, h) => new Date(Date.parse(fromUtc) + h * 3_600_000).toISOString());
  inZone('America/New_York', () => {
    // 2026-03-08 starts at 05:00Z (EST) and 2026-03-09 at 04:00Z (EDT).
    assert.deepEqual(expenseDays(...hourly('2026-03-08T05:00:00.000Z', 24)), [['2026-03-08', 23_000], ['2026-03-09', 1000]]);
    // 2026-11-01 starts at 04:00Z (EDT) and 2026-11-02 at 05:00Z (EST).
    assert.deepEqual(expenseDays(...hourly('2026-11-01T04:00:00.000Z', 26)), [['2026-11-01', 25_000], ['2026-11-02', 1000]]);
  });
});

test('dates: a calendar key opens the same day in every time zone', () => {
  for (const zone of ZONES) {
    inZone(zone, () => {
      for (const key of ['2026-01-01', '2026-03-08', '2026-11-01', '2028-02-29', '2026-12-31']) {
        assert.equal(toLocalDateKey(parseLocalDateKey(key).toISOString()), key, `${key} in ${zone}`);
      }
    });
  }
});

test('dates: a zone-less time from the phone stays verbatim and on its own day everywhere', () => {
  for (const zone of ZONES) {
    inZone(zone, () => {
      for (const occurredAt of ['2026-03-10T00:00:00.000', '2026-03-10T23:59:59.999999']) {
        const tx = transactionFromJson({ id: 'tx', amount: usd(1), occurredAt });
        assert.equal(tx.occurredAt, occurredAt);
        assert.equal(toLocalDateKey(tx.occurredAt), '2026-03-10', zone);
      }
    });
  }
});

test('KNOWN ISSUE (low): a date without a time moves to the day before, west of UTC', () =>
  knownIssue('isoDate reads a date-only string as UTC midnight; Flutter reads it as local midnight', () =>
    inZone('America/Los_Angeles', () => {
      const { transactions } = decodeSnapshot({
        transactions: [{ id: 'tx', amount: usd(1), occurredAt: '2026-03-10' }],
      });
      assert.equal(toLocalDateKey(transactions[0]!.occurredAt), '2026-03-10');
    })));

/** Saves `tx` through the real edit form after changing only its notes. */
function editNotes(occurredAt: string): string {
  const existing = makeTx({ id: 'tx', accountId: 'bank', occurredAt });
  const result = buildTransactionPatch({
    input: { ...transactionToFormValue(existing), notes: 'edited' },
    existing,
    accounts: [makeAccount({ id: 'bank' })],
    exchangeRates: [],
    baseCurrency: 'USD',
  });
  if (!('patch' in result)) throw new Error(JSON.stringify(result));
  return { ...existing, ...result.patch }.occurredAt;
}

test('editing: saving the form keeps the same minute in every time zone', () => {
  for (const zone of ZONES) {
    inZone(zone, () => {
      for (const at of ['2026-03-08T06:59:00.000Z', '2026-03-08T07:00:00.000Z', '2026-07-01T23:30:00.000Z']) {
        assert.equal(editNotes(at), at, zone);
      }
    });
  }
});

test('editing: a note edit keeps a time in the repeated autumn hour', () =>
  inZone('America/New_York', () => {
    // 01:30 happens twice that night; the form cannot tell them apart, so an
    // unchanged date must not be written back at all.
    assert.equal(editNotes('2026-11-01T06:30:00.000Z'), '2026-11-01T06:30:00.000Z');
    assert.equal(editNotes('2026-11-01T05:30:00.000Z'), '2026-11-01T05:30:00.000Z');
  }));