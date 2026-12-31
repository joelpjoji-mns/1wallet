import type { Account, LedgerSnapshot } from './ledgerTypes.ts';

/**
 * Applies an account edit to a snapshot. `encryptedDetails` is always kept
 * verbatim (device-encrypted secrets are never written from the web), and
 * archiving an account pauses every scheduled plan that touches it.
 */
export function applyAccountPatch(
  snapshot: LedgerSnapshot,
  id: string,
  patch: Partial<Account>,
): LedgerSnapshot {
  const existing = snapshot.accounts.find((a) => a.id === id);
  const safePatch = { ...patch };
  delete safePatch.encryptedDetails;
  delete safePatch.id;
  const newlyArchived = safePatch.isArchived === true && existing?.isArchived !== true;
  const accounts = snapshot.accounts.map((a) =>
    a.id === id
      ? {
          ...a,
          ...safePatch,
          ...(a.encryptedDetails !== undefined ? { encryptedDetails: a.encryptedDetails } : {}),
        }
      : a,
  );
  const transactions = newlyArchived
    ? snapshot.transactions.map((tx) =>
        tx.status === 'scheduled' && (tx.accountId === id || tx.counterAccountId === id)
          ? { ...tx, status: 'paused' }
          : tx,
      )
    : snapshot.transactions;
  return { ...snapshot, accounts, transactions };
}