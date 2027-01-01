import type { LedgerSnapshot } from './ledgerTypes.ts';

type Row = Record<string, unknown>;

function canonical(value: unknown): string {
  return JSON.stringify(value, (_key, v: unknown) =>
    v !== null && typeof v === 'object' && !Array.isArray(v)
      ? Object.fromEntries(Object.entries(v).sort(([a], [b]) => (a < b ? -1 : 1)))
      : v,
  );
}

function mergeRecords<T>(base: T[], cloud: T[], local: T[], idOf: (item: T) => string): T[] {
  const before = new Map(base.map((item) => [idOf(item), canonical(item)]));
  const unchanged = (item: T) => before.get(idOf(item)) === canonical(item);
  const mine = new Map(local.map((item) => [idOf(item), item]));
  const cloudIds = new Set(cloud.map(idOf));
  const result: T[] = [];
  for (const item of cloud) {
    const other = mine.get(idOf(item));
    // A record missing here but unchanged in the cloud was deleted here.
    if (other !== undefined) result.push(unchanged(other) ? item : other);
    else if (!unchanged(item)) result.push(item);
  }
  for (const item of local) {
    if (!cloudIds.has(idOf(item)) && !unchanged(item)) result.push(item);
  }
  return result;
}

function mergeValues(base: unknown, cloud: unknown, local: unknown): unknown {
  if (canonical(local) === canonical(base)) return cloud;
  if (canonical(cloud) === canonical(base)) return local;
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
