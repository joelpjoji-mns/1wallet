import type { Account, Money } from './ledgerTypes.ts';
import { isValidCurrencyCode, majorToMinor, minorToMajorString } from './money.ts';

export interface AccountFormValue {
  id?: string;
  name: string;
  type: string;
  currency: string;
  openingBalanceMajor: string;
  institution: string;
  groupName: string;
  includeInTotals: boolean;
  includeInReports: boolean;
  includeInNetWorth: boolean;
  showOnHome: boolean;
}

export function accountToFormValue(a?: Account, defaultCurrency = 'USD'): AccountFormValue {
  if (!a) {
    const currency = isValidCurrencyCode(defaultCurrency) ? defaultCurrency.trim().toUpperCase() : 'USD';
    return {
      name: '',
      type: 'bank',
      currency,
      openingBalanceMajor: minorToMajorString(0, currency),
      institution: '',
      groupName: '',
      includeInTotals: true,
      includeInReports: true,
      includeInNetWorth: true,
      showOnHome: true,
    };
  }
  return {
    id: a.id,
    name: a.name,
    type: a.type,
    currency: a.currency.toUpperCase(),
    openingBalanceMajor: minorToMajorString(
      a.type === 'cash' ? cashPocketAmount(a, a.currency) : a.openingBalance.amountMinor,
      a.currency,
    ),
    institution: a.institution ?? '',
    groupName: a.groupName ?? '',
    includeInTotals: a.includeInTotals,
    includeInReports: a.includeInReports,
    includeInNetWorth: a.includeInNetWorth,
    showOnHome: a.showOnHome,
  };
}

/** The opening amounts of a cash account, one per currency, primary first. */
export function cashOpeningPockets(account: Account): Money[] {
  return account.openingBalances && account.openingBalances.length > 0
    ? account.openingBalances
    : [{ amountMinor: account.openingBalance.amountMinor, currency: account.currency }];
}

/** The opening amount of `account`'s `currency` pocket (0 when it has none). */
export function cashPocketAmount(account: Account, currency: string): number {
  const code = currency.trim().toUpperCase();
  return cashOpeningPockets(account).find((p) => p.currency.toUpperCase() === code)?.amountMinor ?? 0;
}

/**
 * Whether the currency field of a cash account picks which pocket the opening
 * balance field edits, instead of relabelling the account. It does once the
 * account has history or more than one pocket: like Flutter, a cash account
 * keeps each currency's money in its own pocket and its first pocket stays
 * its primary currency.
 */
export function editsCashPocket(
  stored: Pick<Account, 'type'> & Partial<Account>,
  nextType: string,
  hasHistory: boolean,
): boolean {
  if (stored.type !== 'cash' || nextType !== 'cash') return false;
  return hasHistory || cashOpeningPockets(stored as Account).length > 1;
}

/**
 * Whether the account's currency may change. Like Flutter `upsertAccount`, an
 * account with history only changes currency pocket by pocket, which needs it
 * to be a cash account before and after the edit.
 */
export function currencyIsLocked(storedType: string | undefined, nextType: string, hasHistory: boolean): boolean {
  return hasHistory && !(storedType === 'cash' && nextType === 'cash');
}

export type AccountPatchResult = { error: string } | { patch: Partial<Account> };

/**
 * Builds the account fields to save from the form. When editing, only the
 * fields the user changed (compared with `baseline`, the account as the form
 * was opened) are written, so a change made on another device meanwhile is
 * kept. A cash account's currency field selects a pocket: only that pocket's
 * opening amount changes, and only when its amount was edited.
 */
export function buildAccountPatch({
  value,
  existing,
  baseline,
  hasHistory,
}: {
  value: AccountFormValue;
  existing?: Account;
  baseline?: Account;
  hasHistory: boolean;
}): AccountPatchResult {
  const currency = value.currency.trim().toUpperCase();
  if (!isValidCurrencyCode(currency)) {
    return { error: 'Currency must be a 3-letter ISO code (for example USD, EUR, JPY, KWD).' };
  }
  const parsed = majorToMinor(value.openingBalanceMajor, currency);
  if ('error' in parsed) return { error: parsed.error };
  const { amountMinor } = parsed;

  if (!existing) {
    return {
      patch: {
        name: value.name.trim(),
        type: value.type,
        currency,
        openingBalance: { amountMinor, currency },
        institution: value.institution || null,
        groupName: value.groupName || null,
        includeInTotals: value.includeInTotals,
        includeInReports: value.includeInReports,
        includeInNetWorth: value.includeInNetWorth,
        showOnHome: value.showOnHome,
      },
    };
  }

  const before = baseline ?? existing;
  const shown = accountToFormValue(before);
  const patch: Partial<Account> = {};
  if (value.name.trim() !== shown.name) patch.name = value.name.trim();
  if (value.type !== shown.type) patch.type = value.type;
  if (value.institution !== shown.institution) patch.institution = value.institution || null;
  if (value.groupName !== shown.groupName) patch.groupName = value.groupName || null;
  for (const key of ['includeInTotals', 'includeInReports', 'includeInNetWorth', 'showOnHome'] as const) {
    if (value[key] !== shown[key]) patch[key] = value[key];
  }

  if (editsCashPocket(existing, value.type, hasHistory)) {
    if (amountMinor !== cashPocketAmount(before, currency)) {
      const pockets = cashOpeningPockets(existing);
      const index = pockets.findIndex((p) => p.currency.toUpperCase() === currency);
      const pocket = { amountMinor, currency: index >= 0 ? pockets[index]!.currency : currency };
      const next = index >= 0 ? pockets.map((p, i) => (i === index ? pocket : p)) : [...pockets, pocket];
      patch.openingBalances = next;
      if (index === 0) patch.openingBalance = pocket;
    }
    return { patch };
  }

  const shownMinor = majorToMinor(shown.openingBalanceMajor, shown.currency);
  const amountChanged = !('amountMinor' in shownMinor) || shownMinor.amountMinor !== amountMinor;
  const currencyChanged = currency !== shown.currency && currency !== existing.currency.toUpperCase();
  if (currencyChanged && currencyIsLocked(existing.type, value.type, hasHistory)) {
    return { error: 'Cannot change the currency of an account that already has transactions.' };
  }
  if (currencyChanged) patch.currency = currency;
  if (currencyChanged || amountChanged) {
    const openingBalance = { amountMinor, currency: currencyChanged ? currency : existing.currency };
    patch.openingBalance = openingBalance;
    // A cash account with a single pocket keeps it in step with its balance.
    if (value.type === 'cash' && existing.openingBalances && existing.openingBalances.length === 1) {
      patch.openingBalances = [openingBalance];
    }
  }
  return { patch };
}
