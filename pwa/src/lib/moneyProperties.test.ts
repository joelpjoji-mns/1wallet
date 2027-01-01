import assert from 'node:assert/strict';
import { test } from 'node:test';

import { convertMinor, formatMoney, majorToMinor, minorToMajorString } from './money.ts';
import { knownIssue } from './testing/knownIssue.ts';
import { forAll, type Random } from './testing/seededRandom.ts';

const DECIMALS = { JPY: 0, KRW: 0, USD: 2, INR: 2, KWD: 3, BHD: 3 } as const;
type Code = keyof typeof DECIMALS;
const CODES = Object.keys(DECIMALS) as Code[];

function parse(text: string, currency: string): number {
  const result = majorToMinor(text, currency);
  assert.ok('amountMinor' in result, `"${text}" must parse, got ${JSON.stringify(result)}`);
  return result.amountMinor;
}

const moneyOf = (random: Random) => ({
  currency: random.pick(CODES),
  amountMinor: random.int(-1, 1) * random.int(0, 10 ** random.int(1, 13)) + 0,
});

test('money: form text round-trips every amount exactly for 0, 2 and 3 decimals', () => {
  forAll({ seed: 1101, runs: 3000 }, moneyOf, ({ currency, amountMinor }) => {
    const text = minorToMajorString(amountMinor, currency);
    assert.equal(text.split('.')[1]?.length ?? 0, DECIMALS[currency]);
    assert.equal(parse(text, currency), amountMinor);
  });
});

test('money: US, European and Indian grouping all parse to the same amount', () => {
  const group = (digits: string, separator: string, indian: boolean) =>
    digits.replace(indian ? /\B(?=(\d{2})*\d{3}$)/g : /\B(?=(\d{3})+$)/g, separator);
  forAll(
    { seed: 1102, runs: 2000 },
    (random) => ({
      currency: random.pick(['USD', 'INR', 'KWD', 'BHD'] as const),
      whole: random.int(1000, 10 ** random.int(4, 11)),
      fraction: random.int(0, 99),
    }),
    ({ currency, whole, fraction }) => {
      const cents = String(fraction).padStart(DECIMALS[currency], '0');
      const expected = whole * 10 ** DECIMALS[currency] + fraction;
      assert.equal(parse(`${group(String(whole), ',', false)}.${cents}`, currency), expected, 'US');
      assert.equal(parse(`${group(String(whole), '.', false)},${cents}`, currency), expected, 'EU');
      assert.equal(parse(`${group(String(whole), ',', true)}.${cents}`, currency), expected, 'IN');
      assert.equal(parse(`${group(String(whole), ' ', false)}.${cents}`, currency), expected, 'SI');
    },
  );
});

test('money: extra digits round half away from zero, symmetrically for both signs', () => {
  forAll(
    { seed: 1103, runs: 2000 },
    (random) => ({
      currency: random.pick(CODES),
      kept: random.int(0, 10 ** random.int(1, 12)),
      extra: `${random.int(0, 9)}${random.pick(['', '0', '9', '49'])}`,
    }),
    ({ currency, kept, extra }) => {
      const exact = minorToMajorString(kept, currency);
      const text = `${exact}${DECIMALS[currency] === 0 ? '.' : ''}${extra}`;
      const expected = Number(extra[0]) >= 5 ? kept + 1 : kept;
      assert.equal(parse(text, currency), expected);
      assert.equal(parse(`-${text}`, currency), expected === 0 ? 0 : -expected);
    },
  );
});

test('KNOWN ISSUE (low): amounts above about 7e15 minor units lose their last digit in form text', () =>
  knownIssue('minorToMajorString divides as a double near MAX_SAFE_INTEGER', () => {
    for (const amountMinor of [Number.MAX_SAFE_INTEGER, Number.MAX_SAFE_INTEGER - 1]) {
      assert.equal(parse(minorToMajorString(amountMinor, 'USD'), 'USD'), amountMinor);
    }
  }));

test('money: conversion is sign-symmetric and agrees with the same rate stored in reverse', () => {
  forAll(
    { seed: 1104, runs: 1500 },
    (random) => ({
      from: random.pick(CODES),
      to: random.pick(CODES),
      amountMinor: random.int(0, 10 ** random.int(1, 9)),
      exponent: random.int(-6, 6),
    }),
    ({ from, to, amountMinor, exponent }) => {
      // Powers of two invert exactly, so both directions must match to the unit.
      const rate = 2 ** exponent;
      const direct = [{ base: from, quote: to, rate }];
      const inverse = [{ base: to, quote: from, rate: 1 / rate }];
      const converted = convertMinor(amountMinor, from, to, direct);
      assert.ok(converted !== null && Number.isSafeInteger(converted));
      assert.equal(convertMinor(amountMinor, from, to, inverse), converted);
      assert.ok(convertMinor(-amountMinor, from, to, direct) === -converted);
    },
  );
});

test('money: an unusable newer rate never hides an older valid one', () => {
  const valid = { base: 'EUR', quote: 'USD', rate: 1.25, asOfDate: '2026-01-01T00:00:00.000Z' };
  for (const rate of [NaN, Infinity, -1, 0, '', 'abc', null, undefined, {}]) {
    const broken = { ...valid, rate, asOfDate: '2026-02-01T00:00:00.000Z' };
    assert.equal(convertMinor(1000, 'EUR', 'USD', [valid, broken]), 1250, `rate ${String(rate)}`);
    assert.equal(convertMinor(1000, 'EUR', 'USD', [broken]), null, `only rate ${String(rate)}`);
  }
});

test('money: a triangulated conversion needs both legs and gives null on overflow', () => {
  const legs = [
    { base: 'EUR', quote: 'USD', rate: 1.25 },
    { base: 'USD', quote: 'JPY', rate: 160 },
  ];
  assert.equal(convertMinor(1000, 'EUR', 'JPY', legs, 'USD'), 2000);
  assert.equal(convertMinor(1000, 'EUR', 'JPY', legs), null, 'no base currency to go through');
  assert.equal(convertMinor(1000, 'EUR', 'JPY', legs.slice(0, 1), 'USD'), null, 'one leg missing');
  const huge = [{ base: 'EUR', quote: 'USD', rate: 1e9 }];
  assert.equal(convertMinor(Number.MAX_SAFE_INTEGER, 'EUR', 'USD', huge), null);
  assert.equal(convertMinor(-Number.MAX_SAFE_INTEGER, 'EUR', 'USD', huge), null);
});

test('money: formatting never throws and never drops the currency of unusual codes', () => {
  const cases: [number, string, string, string][] = [
    [-123456, 'usd', 'en_US', '-$1,234.56'],
    [1234567, 'KWD', 'en-US', 'KWD 1,234.567'],
    [1234, 'JPY', 'en-US', '¥1,234'],
    [-5, 'POINTS', 'en-US', '-0.05 POINTS'],
    [123456, '€', 'en-US', '1234.56 €'],
    [150, '', 'en-US', '$1.50'],
    [150, 'USD', 'not a locale', '1.50 USD'],
  ];
  for (const [amountMinor, currency, locale, expected] of cases) {
    const text = formatMoney({ amountMinor, currency }, locale).replace(/\u00a0/g, ' ');
    assert.equal(text, expected);
  }
  assert.equal(formatMoney(null), '—');
});
test('a rate the user typed beats a newer fetched rate in either direction', () => {
  const manual = { base: 'USD', quote: 'EUR', rate: 2, updatedAt: '2026-01-01T00:00:00Z' };
  const fetchedInverse = {
    base: 'EUR',
    quote: 'USD',
    rate: 0.9,
    provider: 'frankfurter',
    updatedAt: '2026-06-01T00:00:00Z',
  };
  const fetchedDirect = { ...fetchedInverse, base: 'USD', quote: 'EUR', rate: 1.1 };
  assert.equal(convertMinor(10_000, 'USD', 'EUR', [manual, fetchedInverse]), 20_000);
  assert.equal(convertMinor(10_000, 'USD', 'EUR', [manual, fetchedDirect]), 20_000);
});
