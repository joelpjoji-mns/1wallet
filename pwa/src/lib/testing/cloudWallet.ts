// Reads and writes whole wallets in the fake cloud through the real
// `walletSync.ts`. Import it dynamically, after `startApp()` has installed the
// module hooks.

import type { LedgerSnapshot } from '../ledgerTypes.ts';
import { claimAndWriteSnapshot, downloadSnapshot, readCloudMeta } from '../walletSync.ts';
import { fake } from './fakeFirebase.ts';

/** Runs `action` without triggering `fake.before` or leaving entries in `fake.log`. */
async function asOtherClient<T>(action: () => Promise<T>): Promise<T> {
  const { before } = fake;
  const logged = fake.log.length;
  fake.before = null;
  try {
    return await action();
  } finally {
    fake.before = before;
    fake.log.length = logged;
  }
}

/** Saves `snapshot` on top of whatever `uid` has, as another device would. */
export function writeWallet(uid: string, snapshot: LedgerSnapshot) {
  return asOtherClient(async () =>
    claimAndWriteSnapshot(uid, snapshot, { email: null, displayName: null }, await readCloudMeta(uid)));
}

export function readWallet(uid: string): Promise<LedgerSnapshot> {
  return asOtherClient(async () => (await downloadSnapshot(uid)).snapshot);
}

/** Every stored document of `uid`, for asserting that nothing was written. */
export function storedDocs(uid: string): Record<string, unknown> {
  return Object.fromEntries(
    [`users/${uid}`, ...fake.ids(`users/${uid}/wallet_backups`).map((id) => `users/${uid}/wallet_backups/${id}`)]
      .map((path) => [path, fake.read(path)]),
  );
}