import type { LedgerSnapshot } from './ledgerTypes.ts';

type Row = Record<string, unknown>;

function canonical(value: unknown): string {
  return JSON.stringify(value, (_key, v: unknown) =>
    v !== null && typeof v === 'object' && !Array.isArray(v)
      ? Object.fromEntries(Object.entries(v).sort(([a], [b]) => (a < b ? -1 : 1)))
      : v,
  );
}

/** Merges two record lists by id; the first copy of a duplicated id wins. */
function mergeRecords<T>(base: T[], cloud: T[], local: T[], idOf: (item: T) => string): T[] {
  const before = new Map<string, string>();
  for (const item of base) if (!before.has(idOf(item))) before.set(idOf(item), canonical(item));
  const unchanged = (item: T) => before.get(idOf(item)) === canonical(item);
  const mine = new Map<string, T>();
  for (const item of local) if (!mine.has(idOf(item))) mine.set(idOf(item), item);
  const seen = new Set<string>();
  const result: T[] = [];
  for (const item of cloud) {
    const id = idOf(item);
    if (seen.has(id)) continue;
    seen.add(id);
    const other = mine.get(id);
    // A record missing here but unchanged in the cloud was deleted here.
    if (other !== undefined) result.push(unchanged(other) ? item : other);
    else if (!unchanged(item)) result.push(item);
  }
  for (const item of local) {
    const id = idOf(item);
    if (seen.has(id)) continue;
    seen.add(id);
    if (!unchanged(item)) result.push(item);
  }
  return result;
}

const isRow = (value: unknown): value is Row =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

type Element = [key: string, value: unknown];

/** Map entries by key; list items by their `id`, or by the value itself. */
function elements(value: unknown): Element[] {
  if (Array.isArray(value)) {
    return value.map((item): Element => [
      isRow(item) ? (item.id == null ? canonical(item) : String(item.id)) : String(item),
      item,
    ]);
  }
  return isRow(value) ? Object.entries(value) : [];
}

/**
 * Mirrors `_mergePreferences` in ledger_merge.dart: the side that changed
 * wins, and when both changed a map or list, their entries are merged one by
 * one so an addition on either side is never lost.
 */
function mergeValues(base: unknown, cloud: unknown, local: unknown): unknown {
  const before = canonical(base);
  if (canonical(local) === before) return cloud;
  if (canonical(cloud) === before || canonical(cloud) === canonical(local)) return local;
  if (Array.isArray(cloud) || Array.isArray(local) || isRow(cloud) || isRow(local)) {
    const merged = mergeRecords(elements(base), elements(cloud), elements(local), ([key]) => key);
    return isRow(cloud) || isRow(local)
      ? Object.fromEntries(merged)
      : merged.map(([, value]) => value);
  }
  return local;
}

function mergeObjects(base: Row, cloud: Row, local: Row): Row {
  const merged: Row = {};
  for (const key of new Set([...Object.keys(cloud), ...Object.keys(local)])) {
    const value = mergeValues(base[key], cloud[key], local[key]);
    if (value !== undefined) merged[key] = value;
  }
  return merged;
}

const byId = (item: unknown) => String((item as Row).id);
const byRate = (item: unknown) => {
  const rate = item as Row;
  return `${String(rate.base).toUpperCase()}|${String(rate.quote).toUpperCase()}|${String(rate.asOfDate)}`;
};

/**
 * Three-way merge matching the Flutter app's `mergeLedgerStates`: only the side
 * that changed since `base` wins, deletions are kept, and when both changed the
 * same record this device's copy wins.
 */
export function mergeSnapshots(
  base: LedgerSnapshot,
  cloud: LedgerSnapshot,
  local: LedgerSnapshot,
): LedgerSnapshot {
  const preferences = mergeObjects(
    base.preferences as unknown as Row,
    cloud.preferences as unknown as Row,
    local.preferences as unknown as Row,
  ) as unknown as LedgerSnapshot['preferences'];
  const accounts = mergeRecords(base.accounts, cloud.accounts, local.accounts, byId);
  preferences.enabledCurrencies = [
    ...new Set(
      [...(preferences.enabledCurrencies ?? []), ...accounts.map((a) => a.currency)].map((c) =>
        c.toUpperCase(),
      ),
    ),
  ].sort();
  return {
    syncSettings: mergeValues(base.syncSettings, cloud.syncSettings, local.syncSettings) as LedgerSnapshot['syncSettings'],
    preferences,
    accounts,
    categories: mergeRecords(base.categories, cloud.categories, local.categories, byId),
    transactions: mergeRecords(base.transactions, cloud.transactions, local.transactions, byId),
    captureCandidates: mergeRecords(base.captureCandidates, cloud.captureCandidates, local.captureCandidates, byId),
    importBatches: mergeRecords(base.importBatches, cloud.importBatches, local.importBatches, byId),
    exchangeRates: mergeRecords(base.exchangeRates, cloud.exchangeRates, local.exchangeRates, byRate),
    extraRootKeys: mergeObjects(base.extraRootKeys ?? {}, cloud.extraRootKeys ?? {}, local.extraRootKeys ?? {}),
  };
}
