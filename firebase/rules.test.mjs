// Security-rules tests for firebase/firestore.rules, run against the
// Firebase Local Emulator Suite via `firebase emulators:exec`.
//
// Run locally from the repo root:
//   npm --prefix firebase install
//   firebase emulators:exec --only firestore --project demo-1wallet-rules \
//     "node --test firebase/rules.test.mjs"
//
// (Requires the Firebase CLI: `npm install -g firebase-tools`, or `npx
// firebase-tools`.) These tests never touch a real project — they run purely
// against the emulator using the `FIRESTORE_EMULATOR_HOST` env var the
// `emulators:exec` wrapper sets automatically.

import assert from 'node:assert/strict';
import { test, before, after, beforeEach } from 'node:test';
import { readFileSync } from 'node:fs';
import { gzipSync, gunzipSync } from 'node:zlib';
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from '@firebase/rules-unit-testing';
import { Bytes } from 'firebase/firestore';

const PROJECT_ID = 'demo-1wallet-rules';
const OWNER_UID = 'owner-uid';
const OTHER_UID = 'other-uid';

let testEnv;

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: readFileSync(new URL('./firestore.rules', import.meta.url), 'utf8'),
    },
  });
});

after(async () => {
  await testEnv?.cleanup();
});

beforeEach(async () => {
  await testEnv.clearFirestore();
});

function ownerDb() {
  return testEnv.authenticatedContext(OWNER_UID).firestore();
}

function otherDb() {
  return testEnv.authenticatedContext(OTHER_UID).firestore();
}

function anonDb() {
  return testEnv.unauthenticatedContext().firestore();
}

test('a deletion tombstone blocks stale owner reads and writes across wallet paths', async () => {
  await testEnv.withSecurityRulesDisabled(async ctx => {
    await ctx.firestore().doc(`accountDeletionJobs/${OWNER_UID}`).set({
      uid: OWNER_UID, status: 'queued', receiptHash: 'synthetic-hash',
    });
  });
  const owner = ownerDb();
  await assertSucceeds(owner.doc(`accountDeletionJobs/${OWNER_UID}`).get());
  await assertFails(otherDb().doc(`accountDeletionJobs/${OWNER_UID}`).get());
  await assertFails(owner.doc(`accountDeletionJobs/${OWNER_UID}`).update({ status: 'complete' }));
  await assertFails(owner.doc(`users/${OWNER_UID}`).set({ email: 'resurrection@example.test' }));
  await assertFails(owner.doc(`users/${OWNER_UID}/transactions/tx`).set({ amountMinor: 1 }));
  await assertFails(owner.doc(`users/${OWNER_UID}`).get());
});

test('owner can create their own user profile document', async () => {
  const db = ownerDb();
  await assertSucceeds(
    db.doc(`users/${OWNER_UID}`).set({
      email: 'owner@example.com',
      displayName: 'Owner',
      authProvider: 'google',
      lastWriterDeviceId: 'web-device-1',
    }),
  );
});

test('a different signed-in user cannot read or write another user profile', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(`users/${OWNER_UID}`).set({ email: 'owner@example.com' });
  });

  const other = otherDb();
  await assertFails(other.doc(`users/${OWNER_UID}`).get());
  await assertFails(
    other.doc(`users/${OWNER_UID}`).set({ email: 'hijacked@example.com' }, { merge: true }),
  );
});

test('discovery completion is owner-only and validates its schema', async () => {
  const path = `users/${OWNER_UID}/discovery/intro`;
  const owner = ownerDb();
  const other = otherDb();
  await assertSucceeds(owner.doc(path).set({
    completed: true,
    updatedAt: new Date(),
  }));
  await assertSucceeds(owner.doc(path).get());
  await assertFails(other.doc(path).get());
  await assertFails(other.doc(path).set({
    completed: true,
    updatedAt: new Date(),
  }));
  await assertFails(owner.collection(`users/${OWNER_UID}/discovery`).get());
  await assertFails(owner.doc(path).set({
    completed: false,
    updatedAt: new Date(),
  }));
  await assertFails(owner.doc(path).set({
    completed: true,
    updatedAt: new Date(),
    extra: 'unexpected',
  }));
  await assertFails(owner.doc(`users/${OWNER_UID}/discovery/other`).get());
  await assertFails(owner.doc(path).delete());
  const incompletePath = `users/${OWNER_UID}/discovery/intro`;
  const incompleteOwner = otherDb();
  await assertFails(incompleteOwner.doc(incompletePath).delete());
});

test('discovery/intro delete allowed only when completed is false', async () => {
  const path = `users/${OWNER_UID}/discovery/intro`;
  const owner = ownerDb();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(path).set({
      completed: false,
      updatedAt: new Date(),
    });
  });
  await assertSucceeds(owner.doc(path).delete());
  await assertFails(owner.doc(path).delete());
});

test('discovery progress is owner-only, bounded, and cannot undo completion', async () => {
  const path = `users/${OWNER_UID}/discovery/intro`;
  const progress = {
    completed: false, welcomeSeen: true, started: true, step: 2,
    completedSteps: [0], skippedSteps: [1],
    introduced: [
      'settings', 'review-inbox', 'planned-payments', 'loans', 'loan-forecast',
      'account-details', 'notification-capture', 'calendar-days',
      'home-widgets', 'personalization',
    ],
    updatedAt: new Date(),
  };
  await assertSucceeds(ownerDb().doc(path).set(progress));
  await assertSucceeds(ownerDb().doc(path).get());
  await assertFails(otherDb().doc(path).get());
  await assertFails(otherDb().doc(path).set(progress));
  await assertFails(ownerDb().doc(path).set({ ...progress, step: 6 }));
  await assertFails(ownerDb().doc(path).set({ ...progress, skippedSteps: [7] }));
  await assertFails(ownerDb().doc(path).set({ ...progress, completedSteps: [0, 0, 0, 0, 0, 0, 0] }));
  await assertFails(ownerDb().doc(path).set({ ...progress, introduced: ['unknown'] }));
  await assertSucceeds(ownerDb().doc(path).set({ ...progress, completed: true }));
  await assertFails(ownerDb().doc(path).set(progress));
  await assertFails(ownerDb().doc(path).set({ completed: true, updatedAt: new Date() }));
});

test('unauthenticated clients cannot read or write a user profile', async () => {
  const anon = anonDb();
  await assertFails(anon.doc(`users/${OWNER_UID}`).get());
  await assertFails(anon.doc(`users/${OWNER_UID}`).set({ email: 'x@example.com' }));
});

test('user profile accepts valid cloudRevision/ledgerVersion values', async () => {
  const db = ownerDb();
  await assertSucceeds(
    db.doc(`users/${OWNER_UID}`).set({
      email: 'owner@example.com',
      lastWriterDeviceId: 'web-device-1',
      cloudRevision: 0,
      ledgerVersion: 1,
    }),
  );
  await assertSucceeds(
    db.doc(`users/${OWNER_UID}`).set(
      { cloudRevision: 42, ledgerVersion: 7 },
      { merge: true },
    ),
  );
});

test('user profile rejects a non-integer cloudRevision', async () => {
  const db = ownerDb();
  await assertFails(
    db.doc(`users/${OWNER_UID}`).set({ email: 'owner@example.com', cloudRevision: 'not-a-number' }),
  );
});

test('user profile rejects a negative cloudRevision', async () => {
  const db = ownerDb();
  await assertFails(db.doc(`users/${OWNER_UID}`).set({ email: 'owner@example.com', cloudRevision: -1 }));
});

test('user profile rejects a cloudRevision above the int32 ceiling', async () => {
  const db = ownerDb();
  await assertFails(
    db.doc(`users/${OWNER_UID}`).set({ email: 'owner@example.com', cloudRevision: 2147483648 }),
  );
});

test('user profile rejects a non-integer ledgerVersion', async () => {
  const db = ownerDb();
  await assertFails(
    db.doc(`users/${OWNER_UID}`).set({ email: 'owner@example.com', ledgerVersion: { nested: true } }),
  );
});

test('user profile rejects a ledgerVersion of 0 (out of the 1..1000 range)', async () => {
  const db = ownerDb();
  await assertFails(db.doc(`users/${OWNER_UID}`).set({ email: 'owner@example.com', ledgerVersion: 0 }));
});

test('user profile rejects a ledgerVersion above 1000', async () => {
  const db = ownerDb();
  await assertFails(db.doc(`users/${OWNER_UID}`).set({ email: 'owner@example.com', ledgerVersion: 1001 }));
});


test('owner can write a valid wallet_backups chunk document', async () => {
  const db = ownerDb();
  await assertSucceeds(
    db
      .doc(`users/${OWNER_UID}/wallet_backups/chunk_0`)
      .set({
        index: 0,
        data: Bytes.fromUint8Array(new TextEncoder().encode('gzip-bytes-placeholder')),
        updatedAt: new Date(),
      }),
  );
});

test('wallet_backups chunk write rejects unknown fields', async () => {
  const db = ownerDb();
  await assertFails(
    db
      .doc(`users/${OWNER_UID}/wallet_backups/chunk_0`)
      .set({
        index: 0,
        data: Bytes.fromUint8Array(new TextEncoder().encode('gzip-bytes-placeholder')),
        updatedAt: new Date(),
        extraField: 'not allowed',
      }),
  );
});

test('wallet_backups chunk write rejects an empty blob', async () => {
  const db = ownerDb();
  // Firestore's own per-field byte cap (~1,048,487 bytes) is actually
  // tighter than the rule's 1MB ceiling, so an "oversized" blob is rejected
  // by the transport layer before rules ever evaluate it. The empty-blob
  // case below is the boundary the rules layer itself actually enforces
  // (`data.data.size() > 0`).
  await assertFails(
    db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).set({
      index: 0,
      data: Bytes.fromUint8Array(new Uint8Array(0)),
      updatedAt: new Date(),
    }),
  );
});

test('another signed-in user cannot read or write into the owner wallet_backups collection', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx
      .firestore()
      .doc(`users/${OWNER_UID}/wallet_backups/chunk_0`)
      .set({
        index: 0,
        data: Bytes.fromUint8Array(new TextEncoder().encode('seed')),
        updatedAt: new Date(),
      });
  });

  const other = otherDb();
  await assertFails(other.collection(`users/${OWNER_UID}/wallet_backups`).get());
  await assertFails(
    other.doc(`users/${OWNER_UID}/wallet_backups/chunk_1`).set({
      index: 1,
      data: Bytes.fromUint8Array(new TextEncoder().encode('malicious')),
      updatedAt: new Date(),
    }),
  );
});

test('wallet_backups chunk write rejects a chunk missing required fields', async () => {
  const db = ownerDb();
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).set({ index: 0 }));
});

test('owner can delete their own trailing wallet_backups chunks (pruning)', async () => {
  const db = ownerDb();
  await assertSucceeds(
    db.doc(`users/${OWNER_UID}/wallet_backups/chunk_1`).set({
      index: 1,
      data: Bytes.fromUint8Array(new TextEncoder().encode('gzip-bytes')),
      updatedAt: new Date(),
    }),
  );
  await assertSucceeds(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_1`).delete());
});

test('owner can read, create, update, and delete their own transactions', async () => {
  const db = ownerDb();
  const ref = db.doc(`users/${OWNER_UID}/transactions/tx1`);
  await assertSucceeds(ref.set({ amountMinor: 1000, currency: 'USD' }));
  await assertSucceeds(ref.get());
  await assertSucceeds(ref.set({ amountMinor: 2000, currency: 'USD' }, { merge: true }));
  await assertSucceeds(ref.delete());
});

test('owner can delete their own user profile document, while others cannot', async () => {
  const db = ownerDb();
  await assertSucceeds(
    db.doc(`users/${OWNER_UID}`).set({
      email: 'owner@example.com',
      lastWriterDeviceId: 'web-device-1',
    }),
  );
  const other = otherDb();
  await assertFails(other.doc(`users/${OWNER_UID}`).delete());
  const anon = anonDb();
  await assertFails(anon.doc(`users/${OWNER_UID}`).delete());
  await assertSucceeds(db.doc(`users/${OWNER_UID}`).delete());
});

test('owner can delete their own metadata preferences document', async () => {
  const db = ownerDb();
  await assertSucceeds(
    db.doc(`users/${OWNER_UID}/metadata/preferences`).set({
      theme: 'dark',
    }),
  );
  const other = otherDb();
  await assertFails(other.doc(`users/${OWNER_UID}/metadata/preferences`).delete());
  await assertSucceeds(db.doc(`users/${OWNER_UID}/metadata/preferences`).delete());
});

// Deterministic regression for the atomic check-and-claim-and-write
// transaction `claimAndWriteSnapshot()` in `pwa/src/lib/walletSync.ts` uses
// to guard `users/{uid}` + chunk writes together. Mirrors its conflict logic
// (`hasWriteConflict()` in `pwa/src/lib/walletSyncGuards.ts`) exactly,
// including that it has **no exemption for a matching `lastWriterDeviceId`**
// — an earlier version of this check incorrectly skipped the conflict
// whenever the cloud's last writer matched the caller's own device id, which
// silently broke down for two browser *tabs* of the same device (they share
// one device id), letting the second tab's write through even though the
// first tab had already moved the cloud state forward.
function claimAndWriteSnapshotForTest(db, uid) {
  const ref = db.doc(`users/${uid}`);
  const chunkRef = db.doc(`users/${uid}/wallet_backups/chunk_0`);

  return async function claim(deviceId, expectedMeta, chunkContent) {
    await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const data = snap.exists ? snap.data() : {};
      const cloudUpdatedAt = data.updatedAt;
      const cloudUpdatedAtMs =
        cloudUpdatedAt && typeof cloudUpdatedAt.toMillis === 'function' ? cloudUpdatedAt.toMillis() : null;
      const cloudRevision = typeof data.cloudRevision === 'number' ? data.cloudRevision : null;

      const conflict =
        cloudRevision != null && expectedMeta.cloudRevision != null
          ? cloudRevision !== expectedMeta.cloudRevision
          : cloudUpdatedAtMs != null &&
            (expectedMeta.updatedAtMs == null || cloudUpdatedAtMs > expectedMeta.updatedAtMs);

      if (conflict) {
        throw new Error('WalletSyncConflictError: stale expectedMeta');
      }

      const nextRevision = (cloudRevision ?? 0) + 1;
      tx.set(
        ref,
        { updatedAt: new Date(), lastWriterDeviceId: deviceId, cloudRevision: nextRevision },
        { merge: true },
      );
      tx.set(chunkRef, {
        index: 0,
        data: Bytes.fromUint8Array(new TextEncoder().encode(chunkContent)),
        updatedAt: new Date(),
      });
    });
  };
}

test('optimistic-concurrency transaction rejects a different-device writer using a stale baseline', async () => {
  const db = ownerDb();
  const claim = claimAndWriteSnapshotForTest(db, OWNER_UID);
  const staleExpectedMeta = { updatedAtMs: null, cloudRevision: null };

  // Device A's baseline matches the (empty) current cloud state, so its
  // transaction succeeds and claims the write slot + writes its chunk.
  await assert.doesNotReject(claim('device-A', staleExpectedMeta, 'device-A-snapshot'));

  const metaAfterA = await db.doc(`users/${OWNER_UID}`).get();
  assert.equal(metaAfterA.data().lastWriterDeviceId, 'device-A');
  assert.equal(metaAfterA.data().cloudRevision, 1);

  // Device B raced using the *same* now-stale baseline captured before A's
  // write landed. Its transaction must see A's newer revision and reject
  // deterministically.
  await assert.rejects(
    claim('device-B', staleExpectedMeta, 'device-B-snapshot'),
    /WalletSyncConflictError/,
  );

  // Device B's rejected attempt must not have written anything at all —
  // neither the metadata NOR the chunk it tried to write alongside it.
  const metaAfterB = await db.doc(`users/${OWNER_UID}`).get();
  assert.equal(metaAfterB.data().lastWriterDeviceId, 'device-A');
  assert.equal(metaAfterB.data().cloudRevision, 1);
  const chunkAfterB = await db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).get();
  assert.equal(new TextDecoder().decode(chunkAfterB.data().data.toUint8Array()), 'device-A-snapshot');
});

// The actual bug this whole follow-up exists to fix: two browser *tabs* of
// the *same* device (and therefore the *same* `lastWriterDeviceId`) racing
// on a stale baseline. A `lastWriterDeviceId`-exempted check would let tab B
// through because "the last writer was me" — but tab B's in-memory baseline
// is just as stale as an entirely different device's would be, and must be
// rejected identically.
test('optimistic-concurrency transaction rejects a same-device second tab racing on a stale baseline', async () => {
  const db = ownerDb();
  const claim = claimAndWriteSnapshotForTest(db, OWNER_UID);
  const sharedDeviceId = 'shared-browser-profile-device-id';
  const staleExpectedMeta = { updatedAtMs: null, cloudRevision: null };

  // Tab A (this device) writes first and succeeds.
  await assert.doesNotReject(claim(sharedDeviceId, staleExpectedMeta, 'tab-A-snapshot'));

  const metaAfterTabA = await db.doc(`users/${OWNER_UID}`).get();
  assert.equal(metaAfterTabA.data().lastWriterDeviceId, sharedDeviceId);
  assert.equal(metaAfterTabA.data().cloudRevision, 1);

  // Tab B (same device, same deviceId) is still holding the *original*
  // stale baseline — it never saw tab A's write. Even though
  // `lastWriterDeviceId` on the cloud now matches *its own* device id too,
  // this must still be rejected: the conflict check no longer special-cases
  // "the last writer was this same device".
  await assert.rejects(
    claim(sharedDeviceId, staleExpectedMeta, 'tab-B-snapshot'),
    /WalletSyncConflictError/,
    'a same-device second tab racing on a stale baseline must be rejected, not silently allowed through',
  );

  // Confirm tab B's rejected attempt wrote nothing — tab A's data survives
  // untouched.
  const metaAfterTabB = await db.doc(`users/${OWNER_UID}`).get();
  assert.equal(metaAfterTabB.data().cloudRevision, 1);
  const chunkAfterTabB = await db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).get();
  assert.equal(new TextDecoder().decode(chunkAfterTabB.data().data.toUint8Array()), 'tab-A-snapshot');
});

test('optimistic-concurrency transaction: metadata and chunk writes commit atomically together', async () => {
  const db = ownerDb();
  const claim = claimAndWriteSnapshotForTest(db, OWNER_UID);

  await claim('device-A', { updatedAtMs: null, cloudRevision: null }, 'atomic-snapshot');

  // Both the meta bump and the chunk write must be visible together — this
  // is what replaces the old design's separate meta-transaction +
  // chunk-batch pair, which left a window where `updatedAt` claimed a new
  // snapshot existed before its chunks were actually written.
  const meta = await db.doc(`users/${OWNER_UID}`).get();
  const chunk = await db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).get();
  assert.ok(meta.exists);
  assert.ok(chunk.exists);
  assert.equal(meta.data().cloudRevision, 1);
  assert.equal(new TextDecoder().decode(chunk.data().data.toUint8Array()), 'atomic-snapshot');
});

test('appUpdates release docs are publicly gettable but not listable or writable', async () => {
  const validRelease = {
    id: 'r1',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.0',
    versionCode: 1,
    runtimeVersion: '1.0.0',
    releaseType: 'patch',
    mandatory: false,
    requirement: 'optional',
    minimumSupportedVersionCode: 0,
    publishedAt: new Date().toISOString(),
    changelog: { newFeatures: [], bugFixes: [], notes: [] },
    apk: {
      downloadUrl: 'https://example.com/app.apk',
      fileName: 'app.apk',
      sizeBytes: 12345,
      sha256: 'a'.repeat(64),
      architecture: 'universal',
    },
  };

  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc('appUpdates/android/releases/r1').set(validRelease);
  });

  const anon = anonDb();
  await assertSucceeds(anon.doc('appUpdates/android/releases/r1').get());
  await assertFails(anon.collection('appUpdates/android/releases').get());
  await assertFails(anon.doc('appUpdates/android/releases/r1').set(validRelease));
});

test('sanitized full-doc write heals legacy unallowed user fields while merge write is rejected', async () => {
  const createdAt = new Date('2026-01-15T10:00:00.000Z');
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(`users/${OWNER_UID}`).set({
      email: 'fictional-owner@example.test',
      displayName: 'Fictional Owner',
      authProvider: 'google',
      createdAt,
      updatedAt: new Date('2026-06-01T10:00:00.000Z'),
      cloudRevision: 3,
      ledgerVersion: 1,
      transactionCount: 120,
      accountCount: 4,
      latestTransactionAt: '2026-06-01T09:00:00.000Z',
    });
  });

  const db = ownerDb();
  const userRef = db.doc(`users/${OWNER_UID}`);

  // Merge leaves legacy unallowed keys in request.resource.data and is rejected by rules.
  await assertFails(
    userRef.set(
      {
        updatedAt: new Date(),
        lastWriterDeviceId: 'android-dev-1',
        cloudRevision: 4,
      },
      { merge: true },
    ),
  );

  // Full sanitized replacement removes legacy keys and preserves createdAt & ledgerVersion.
  const snap = await userRef.get();
  const live = snap.data();
  await assertSucceeds(
    userRef.set({
      email: 'fictional-owner@example.test',
      displayName: 'Fictional Owner',
      authProvider: 'google',
      createdAt: live.createdAt,
      ledgerVersion: live.ledgerVersion,
      updatedAt: new Date(),
      lastWriterDeviceId: 'android-dev-1',
      cloudRevision: 4,
    }),
  );

  const healed = (await userRef.get()).data();
  assert.equal(healed.cloudRevision, 4);
  assert.equal(healed.ledgerVersion, 1);
  assert.equal('transactionCount' in healed, false);
  assert.equal('accountCount' in healed, false);
  assert.equal('latestTransactionAt' in healed, false);
  assert.equal(healed.createdAt.toMillis(), createdAt.getTime());
});

test('cross-client GZip round-trip and concurrent stale-writer protection', async () => {
  const androidDb = ownerDb();
  const webDb = ownerDb();
  const userRef = (db) => db.doc(`users/${OWNER_UID}`);
  const chunkRef = (db) => db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`);

  const writeSnapshot = async (db, deviceId, expectedRevision, ledger) => {
    const gzBytes = Bytes.fromUint8Array(gzipSync(Buffer.from(JSON.stringify(ledger), 'utf8')));
    return db.runTransaction(async (tx) => {
      const snap = await tx.get(userRef(db));
      const live = snap.exists ? snap.data() : undefined;
      const liveRev = typeof live?.cloudRevision === 'number' ? live.cloudRevision : null;
      if (liveRev !== expectedRevision) {
        throw new Error(`WalletSyncConflictError: expected ${expectedRevision}, got ${liveRev}`);
      }
      const nextRev = (liveRev ?? 0) + 1;
      tx.set(userRef(db), {
        email: 'fictional-owner@example.test',
        displayName: 'Fictional Owner',
        authProvider: 'google',
        updatedAt: new Date(),
        lastWriterDeviceId: deviceId,
        cloudRevision: nextRev,
      });
      tx.set(chunkRef(db), {
        index: 0,
        data: gzBytes,
        updatedAt: new Date(),
      });
      return nextRev;
    });
  };

  // Step 1: Android writes rev 1 with INR + GBP accounts.
  const rev1Ledger = {
    accounts: [
      { id: 'acc-inr', name: 'Bank INR', currency: 'INR', openingBalance: { amountMinor: 250000, currency: 'INR' } },
      { id: 'acc-gbp', name: 'Bank GBP', currency: 'GBP', openingBalance: { amountMinor: 66211, currency: 'GBP' } },
    ],
    transactions: [],
  };
  const rev1 = await writeSnapshot(androidDb, 'android-device', null, rev1Ledger);
  assert.equal(rev1, 1);

  // Step 2: Web reads rev 1 and sees exact INR + GBP opening balances.
  const webMeta1 = (await userRef(webDb).get()).data();
  const webChunk1 = (await chunkRef(webDb).get()).data();
  const decodedRev1 = JSON.parse(gunzipSync(webChunk1.data.toUint8Array()).toString('utf8'));
  assert.equal(webMeta1.cloudRevision, 1);
  assert.equal(decodedRev1.accounts[0].openingBalance.amountMinor, 250000);
  assert.equal(decodedRev1.accounts[1].openingBalance.amountMinor, 66211);

  // Step 3: Web writes rev 2 with a new GBP transaction; stale Android baseline (rev 1) must reject.
  const rev2Ledger = {
    ...decodedRev1,
    transactions: [{ id: 'tx-web-1', accountId: 'acc-gbp', amount: { amountMinor: 1200, currency: 'GBP' } }],
  };
  const rev2 = await writeSnapshot(webDb, 'pwa-device', 1, rev2Ledger);
  assert.equal(rev2, 2);

  await assert.rejects(
    () => writeSnapshot(androidDb, 'android-device', 1, rev1Ledger),
    /WalletSyncConflictError/,
  );

  // Step 4: Android reloads rev 2 and sees the web transaction intact.
  const androidChunk2 = (await chunkRef(androidDb).get()).data();
  const decodedRev2 = JSON.parse(gunzipSync(androidChunk2.data.toUint8Array()).toString('utf8'));
  assert.equal(decodedRev2.transactions.length, 1);
  assert.equal(decodedRev2.transactions[0].id, 'tx-web-1');
});

test('clients cannot read, list, create, update, or delete mcpTokens directly', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc('mcpTokens/tok-1').set({
      uid: OWNER_UID,
      name: 'Claude Desktop',
      scope: 'read',
      tokenHash: 'a'.repeat(64),
    });
  });

  const anon = anonDb();
  const owner = ownerDb();
  const other = otherDb();

  await assertFails(anon.doc('mcpTokens/tok-1').get());
  await assertFails(owner.doc('mcpTokens/tok-1').get());
  await assertFails(other.doc('mcpTokens/tok-1').get());
  await assertFails(owner.collection('mcpTokens').get());
  await assertFails(
    owner.collection('mcpTokens').where('uid', '==', OWNER_UID).get(),
  );
  await assertFails(
    owner.doc('mcpTokens/tok-2').set({ uid: OWNER_UID, name: 'Spoof', scope: 'write' }),
  );
  await assertFails(owner.doc('mcpTokens/tok-1').update({ scope: 'write' }));
  await assertFails(owner.doc('mcpTokens/tok-1').delete());
});

const VALID_SNAPSHOT_ID = '20261225100000-abcdef12';
const VALID_CHECKSUM = 'fnv1a32:deadbeef';

function validSummary(overrides = {}) {
  return {
    accounts: 2,
    categories: 5,
    transactions: 10,
    transactionSplits: 1,
    captureCandidates: 0,
    importBatches: 1,
    plannedPayments: 2,
    loanAccounts: 0,
    budgets: 1,
    goals: 1,
    exchangeRates: 3,
    currencies: ['USD', 'EUR'],
    dateRange: { start: '2026-01-01T00:00:00Z', end: '2026-12-25T10:00:00Z' },
    ...overrides,
  };
}

function validWalletDoc(overrides = {}) {
  return {
    walletId: 'default',
    cloudRevision: 1,
    latestSnapshotId: VALID_SNAPSHOT_ID,
    latestSnapshotChecksum: VALID_CHECKSUM,
    latestSnapshotChunks: 1,
    latestSnapshotSize: 1024,
    ledgerStateVersion: 1,
    summary: validSummary(),
    lastWriterDeviceId: 'device-12345678',
    lastWriterAt: '2026-12-25T10:00:00.000Z',
    updatedAt: new Date(),
    ...overrides,
  };
}

function validSnapshotDoc(overrides = {}) {
  return {
    snapshotId: VALID_SNAPSHOT_ID,
    checksum: VALID_CHECKSUM,
    chunks: 1,
    size: 1024,
    reason: 'auto',
    ledgerStateVersion: 1,
    summary: validSummary(),
    writerDeviceId: 'device-12345678',
    createdAt: new Date(),
    ...overrides,
  };
}

function validIosRelease(overrides = {}) {
  return {
    id: 'ios-stable-1',
    platform: 'ios',
    channel: 'stable',
    status: 'published',
    versionName: '1.2.3',
    version: '1.2.3',
    versionCode: 10,
    runtimeVersion: '1.2.0',
    releaseType: 'patch',
    mandatory: false,
    requirement: 'optional',
    minimumSupportedVersionCode: 0,
    publishedAt: '2026-12-25T10:00:00Z',
    generatedAt: '2026-12-25T09:55:00Z',
    changelog: { newFeatures: ['Faster sync'], bugFixes: [], notes: [] },
    ios: {
      appStoreUrl: 'https://apps.apple.com/app/id1234567890',
      appStoreId: '1234567890',
      bundleIdentifier: 'com.joelpjoji.one.wallet',
      minimumOsVersion: '16.0',
    },
    ...overrides,
  };
}

function validChannelDoc(platform, channel, overrides = {}) {
  return {
    platform,
    channel,
    status: 'published',
    latestVersionCode: 10,
    latestReleaseId: `${channel}-10`,
    versionName: '1.2.3',
    latestVersionName: '1.2.3',
    updatedAt: '2026-12-25T10:00:00Z',
    ...overrides,
  };
}

test('wallets/default enforces schema, bounds, walletId, and owner isolation', async () => {
  const owner = ownerDb();
  const other = otherDb();
  const defaultRef = owner.doc(`users/${OWNER_UID}/wallets/default`);

  await assertSucceeds(defaultRef.set(validWalletDoc()));
  await assertSucceeds(defaultRef.get());
  await assertSucceeds(defaultRef.set(validWalletDoc({ cloudRevision: 2 })));

  // Cross-user read/create/update/delete denied
  await assertFails(other.doc(`users/${OWNER_UID}/wallets/default`).get());
  await assertFails(other.doc(`users/${OWNER_UID}/wallets/default`).set(validWalletDoc({ cloudRevision: 3 })));
  await assertFails(other.doc(`users/${OWNER_UID}/wallets/default`).delete());

  // Non-default walletId denied on read/create/update/delete
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(`users/${OWNER_UID}/wallets/other`).set(validWalletDoc({ walletId: 'other' }));
  });
  await assertFails(owner.doc(`users/${OWNER_UID}/wallets/other`).get());
  await assertFails(owner.doc(`users/${OWNER_UID}/wallets/other`).set(validWalletDoc({ walletId: 'other' })));
  await assertFails(owner.doc(`users/${OWNER_UID}/wallets/other`).delete());

  // Invalid checksum, cloudRevision overflow, oversized/empty lastWriterAt, missing required field
  await assertFails(defaultRef.set(validWalletDoc({ latestSnapshotChecksum: 'md5:bad' })));
  await assertFails(defaultRef.set(validWalletDoc({ cloudRevision: 2147483648 })));
  await assertFails(defaultRef.set(validWalletDoc({ lastWriterAt: '' })));
  await assertFails(defaultRef.set(validWalletDoc({ lastWriterAt: '2'.repeat(65) })));
  const missingWalletField = validWalletDoc();
  delete missingWalletField.lastWriterAt;
  await assertFails(defaultRef.set(missingWalletField));

  // Invalid summary variants (missing key, oversized dateRange, currencies list/element bounds)
  const missingSummaryKey = validSummary();
  delete missingSummaryKey.accounts;
  await assertFails(defaultRef.set(validWalletDoc({ summary: missingSummaryKey })));
  await assertFails(defaultRef.set(validWalletDoc({
    summary: validSummary({ dateRange: { start: 'x'.repeat(65), end: '2026-12-25T10:00:00Z' } }),
  })));
  await assertFails(defaultRef.set(validWalletDoc({
    summary: validSummary({ currencies: Array(33).fill('USD') }),
  })));
  await assertFails(defaultRef.set(validWalletDoc({
    summary: validSummary({ currencies: [123] }),
  })));
  await assertFails(defaultRef.set(validWalletDoc({
    summary: validSummary({ accounts: 2147483648 }),
  })));

  // Owner can delete wallets/default
  await assertSucceeds(defaultRef.delete());
});

test('wallets/default/snapshots enforces immutable creation, schema, walletId, and owner isolation', async () => {
  const owner = ownerDb();
  const other = otherDb();
  const snapPath = `users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}`;
  const snapRef = owner.doc(snapPath);

  await assertSucceeds(snapRef.set(validSnapshotDoc()));
  await assertSucceeds(snapRef.get());
  await assertFails(snapRef.set(validSnapshotDoc({ reason: 'seed' }))); // immutable (no update)

  // Invalid snapshotId and reason
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/bad-id`)
      .set(validSnapshotDoc({ snapshotId: 'bad-id' })),
  );
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/20261225100001-abcdef12`)
      .set(validSnapshotDoc({ snapshotId: '20261225100001-abcdef12', reason: 'manual' })),
  );
  const missingSnapField = validSnapshotDoc({ snapshotId: '20261225100002-abcdef12' });
  delete missingSnapField.checksum;
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/20261225100002-abcdef12`)
      .set(missingSnapField),
  );

  // Non-default walletId denied on delete as well
  const nonDefaultSnapPath = `users/${OWNER_UID}/wallets/other/snapshots/${VALID_SNAPSHOT_ID}`;
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(nonDefaultSnapPath).set(validSnapshotDoc());
  });
  await assertFails(owner.doc(nonDefaultSnapPath).delete());

  // Cross-user isolation
  await assertFails(other.doc(snapPath).get());
  await assertFails(other.doc(snapPath).delete());
  await assertFails(
    other.doc(`users/${OWNER_UID}/wallets/default/snapshots/20261225100003-abcdef12`)
      .set(validSnapshotDoc({ snapshotId: '20261225100003-abcdef12' })),
  );

  await assertSucceeds(snapRef.delete());
});

test('wallets/default/snapshots/.../chunks enforces immutable creation, bounds, walletId, and owner isolation', async () => {
  const owner = ownerDb();
  const other = otherDb();
  const chunkPath = `users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00000`;
  const chunkRef = owner.doc(chunkPath);

  await assertSucceeds(chunkRef.set({ index: 0, content: 'chunk-payload' }));
  await assertSucceeds(chunkRef.get());
  await assertFails(chunkRef.set({ index: 0, content: 'mutated-payload' })); // immutable (no update)

  // Invalid chunkId, index mismatch, empty content, oversized content, missing field
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/0`)
      .set({ index: 0, content: 'bad-id' }),
  );
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00005`)
      .set({ index: 4, content: 'mismatch' }),
  );
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00000`)
      .set({ index: 1, content: 'mismatch' }),
  );
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00009`)
      .set({ index: -1, content: 'neg-index' }),
  );
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/10000`)
      .set({ index: 100000, content: 'overflow-index' }),
  );
  for (const [id, index] of [
    ['00009', 9],
    ['00010', 10],
    ['00100', 100],
    ['01000', 1000],
    ['10000', 10000],
    ['99999', 99999],
  ]) {
    await assertSucceeds(
      owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/${id}`)
        .set({ index, content: `ok-${index}` }),
    );
  }
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00001`)
      .set({ index: 1, content: '' }),
  );
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00002`)
      .set({ index: 2, content: 'a'.repeat(524289) }),
  );
  await assertFails(
    owner.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00003`)
      .set({ index: 3 }),
  );

  // Non-default walletId denied on delete as well
  const nonDefaultChunkPath = `users/${OWNER_UID}/wallets/other/snapshots/${VALID_SNAPSHOT_ID}/chunks/00000`;
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(nonDefaultChunkPath).set({ index: 0, content: 'seed' });
  });
  await assertFails(owner.doc(nonDefaultChunkPath).delete());

  // Cross-user isolation
  await assertFails(other.doc(chunkPath).get());
  await assertFails(other.doc(chunkPath).delete());
  await assertFails(
    other.doc(`users/${OWNER_UID}/wallets/default/snapshots/${VALID_SNAPSHOT_ID}/chunks/00004`)
      .set({ index: 4, content: 'hijack' }),
  );

  await assertSucceeds(chunkRef.delete());
});

test('a rejected snapshot chunk leaves the prior wallet pointer and payload readable, then permits a valid retry', async () => {
  const owner = ownerDb();
  const wallet = owner.doc(`users/${OWNER_UID}/wallets/default`);
  const current = wallet.collection('snapshots').doc(VALID_SNAPSHOT_ID);
  const nextId = '20261225100001-abcdef12';
  const next = wallet.collection('snapshots').doc(nextId);
  const updatedAt = new Date('2026-12-25T10:00:00Z');

  const currentBatch = owner.batch();
  currentBatch.set(wallet, validWalletDoc({ updatedAt }));
  currentBatch.set(current, validSnapshotDoc({ createdAt: updatedAt }));
  currentBatch.set(current.collection('chunks').doc('00000'), { index: 0, content: 'original' });
  await assertSucceeds(currentBatch.commit());
  const originalPointer = (await wallet.get()).data();

  async function publish(index) {
    const batch = owner.batch();
    batch.set(wallet, validWalletDoc({ updatedAt, cloudRevision: 2, latestSnapshotId: nextId }));
    batch.set(next, validSnapshotDoc({ createdAt: updatedAt, snapshotId: nextId }));
    batch.set(next.collection('chunks').doc('00000'), { index, content: 'replacement' });
    return batch.commit();
  }
  await assert.rejects(publish(1), { code: 'permission-denied' });
  assert.deepEqual((await wallet.get()).data(), originalPointer);
  assert.equal((await next.get()).exists, false, 'rejected publication left a snapshot manifest');
  assert.equal((await next.collection('chunks').doc('00000').get()).exists, false);

  await assertSucceeds(publish(0));
  const pointer = (await wallet.get()).data();
  assert.equal(pointer.cloudRevision, 2);
  assert.equal(pointer.latestSnapshotId, nextId);
  assert.equal((await next.get()).data().snapshotId, nextId);
  assert.equal((await next.collection('chunks').doc('00000').get()).data().content, 'replacement');
  assert.equal((await current.collection('chunks').doc('00000').get()).data().content, 'original');
});

test('appUpdates/ios/releases validates schema, URL scheme, optional fields, and denies list/write', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const f = ctx.firestore();
    await f.doc('appUpdates/ios/releases/valid').set(validIosRelease());
    await f.doc('appUpdates/ios/releases/bad-url').set(
      validIosRelease({ ios: { appStoreUrl: 'http://apps.apple.com/insecure' } }),
    );
    await f.doc('appUpdates/ios/releases/bad-id').set(
      validIosRelease({ id: 'x'.repeat(121) }),
    );
    await f.doc('appUpdates/ios/releases/bad-version').set(
      validIosRelease({ version: 123 }),
    );
    await f.doc('appUpdates/ios/releases/bad-generated-at').set(
      validIosRelease({ generatedAt: 'x'.repeat(65) }),
    );
    await f.doc('appUpdates/ios/releases/missing-changelog-key').set(
      validIosRelease({ changelog: { newFeatures: [], bugFixes: [] } }),
    );
    await f.doc('appUpdates/android/releases/missing-apk').set({
      platform: 'android',
      channel: 'stable',
      status: 'published',
      versionName: '1.0.0',
      versionCode: 1,
      runtimeVersion: '1.0.0',
      releaseType: 'patch',
      mandatory: false,
      requirement: 'optional',
      minimumSupportedVersionCode: 0,
      publishedAt: '2026-12-25T10:00:00Z',
      changelog: { newFeatures: [], bugFixes: [], notes: [] },
    });
  });

  const anon = anonDb();
  await assertSucceeds(anon.doc('appUpdates/ios/releases/valid').get());
  await assertFails(anon.collection('appUpdates/ios/releases').get());
  await assertFails(anon.doc('appUpdates/ios/releases/valid').set(validIosRelease()));
  await assertFails(anon.doc('appUpdates/ios/releases/valid').delete());
  await assertFails(anon.doc('appUpdates/ios/releases/bad-url').get());
  await assertFails(anon.doc('appUpdates/ios/releases/bad-id').get());
  await assertFails(anon.doc('appUpdates/ios/releases/bad-version').get());
  await assertFails(anon.doc('appUpdates/ios/releases/bad-generated-at').get());
  await assertFails(anon.doc('appUpdates/ios/releases/missing-changelog-key').get());
  await assertFails(anon.doc('appUpdates/android/releases/missing-apk').get());
});

test('appUpdates channels allow valid public get, validate optional fields, and deny list/write', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const f = ctx.firestore();
    await f.doc('appUpdates/android/channels/stable').set(validChannelDoc('android', 'stable'));
    await f.doc('appUpdates/ios/channels/stable').set(validChannelDoc('ios', 'stable'));
    await f.doc('appUpdates/android/channels/bad-release-id').set(
      validChannelDoc('android', 'bad-release-id', { latestReleaseId: 999 }),
    );
    await f.doc('appUpdates/android/channels/bad-version-name').set(
      validChannelDoc('android', 'bad-version-name', { versionName: 'v'.repeat(65) }),
    );
    await f.doc('appUpdates/ios/channels/bad-latest-name').set(
      validChannelDoc('ios', 'bad-latest-name', { latestVersionName: { nested: true } }),
    );
    await f.doc('appUpdates/android/channels/missing-updated-at').set({
      channel: 'missing-updated-at',
      latestVersionCode: 10,
    });
  });

  const anon = anonDb();
  await assertSucceeds(anon.doc('appUpdates/android/channels/stable').get());
  await assertSucceeds(anon.doc('appUpdates/ios/channels/stable').get());
  await assertFails(anon.collection('appUpdates/android/channels').get());
  await assertFails(anon.collection('appUpdates/ios/channels').get());
  await assertFails(anon.doc('appUpdates/android/channels/stable').set(validChannelDoc('android', 'stable')));
  await assertFails(anon.doc('appUpdates/android/channels/bad-release-id').get());
  await assertFails(anon.doc('appUpdates/android/channels/bad-version-name').get());
  await assertFails(anon.doc('appUpdates/ios/channels/bad-latest-name').get());
  await assertFails(anon.doc('appUpdates/android/channels/missing-updated-at').get());
});

test('metadata only allows preferences doc for owner and bounds key count', async () => {
  const owner = ownerDb();
  const other = otherDb();
  const prefsRef = owner.doc(`users/${OWNER_UID}/metadata/preferences`);
  const otherMetaRef = owner.doc(`users/${OWNER_UID}/metadata/other`);

  await assertSucceeds(prefsRef.set({ theme: 'dark', locale: 'en-US' }));
  await assertSucceeds(prefsRef.get());
  await assertSucceeds(prefsRef.set({ theme: 'light' }, { merge: true }));
  await assertFails(other.doc(`users/${OWNER_UID}/metadata/preferences`).get());
  await assertFails(other.doc(`users/${OWNER_UID}/metadata/preferences`).set({ theme: 'hack' }));
  await assertFails(other.doc(`users/${OWNER_UID}/metadata/preferences`).delete());

  const tooManyKeys = Object.fromEntries(Array.from({ length: 51 }, (_, i) => [`k${i}`, i]));
  await assertFails(prefsRef.set(tooManyKeys));

  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(`users/${OWNER_UID}/metadata/other`).set({ foo: 'bar' });
  });
  await assertFails(otherMetaRef.get());
  await assertFails(otherMetaRef.set({ foo: 'baz' }));
  await assertFails(otherMetaRef.update({ foo: 'qux' }));
  await assertFails(otherMetaRef.delete());

  await assertSucceeds(prefsRef.delete());
});

test('user profile rejects non-google authProvider and oversized string fields', async () => {
  const db = ownerDb();
  const ref = db.doc(`users/${OWNER_UID}`);

  await assertFails(ref.set({ authProvider: 'password' }));
  await assertFails(ref.set({ email: `${'a'.repeat(309)}@example.com` })); // 321 chars
  await assertFails(ref.set({ displayName: 'D'.repeat(201) }));
  await assertFails(ref.set({ lastWriterDeviceId: 'd'.repeat(81) }));

  // Exact upper bounds and nulls remain valid
  await assertSucceeds(ref.set({
    email: `${'a'.repeat(308)}@example.com`, // 320 chars
    displayName: 'D'.repeat(200),
    lastWriterDeviceId: 'd'.repeat(80),
    authProvider: 'google',
  }));
  await assertSucceeds(ref.set({
    email: null,
    displayName: null,
    lastWriterDeviceId: null,
  }));
});

test('cross-user and unauthenticated access is denied across all 7 legacy collections', async () => {
  const collections = [
    'accounts',
    'categories',
    'transactions',
    'budgets',
    'goals',
    'captureCandidates',
    'importBatches',
  ];
  const owner = ownerDb();
  const other = otherDb();
  const anon = anonDb();

  for (const col of collections) {
    const path = `users/${OWNER_UID}/${col}/doc1`;
    await assertSucceeds(owner.doc(path).set({ id: 'doc1', label: 'seed' }));
    await assertSucceeds(owner.doc(path).get());

    await assertFails(other.doc(path).get());
    await assertFails(other.collection(`users/${OWNER_UID}/${col}`).get());
    await assertFails(other.doc(`users/${OWNER_UID}/${col}/doc2`).set({ id: 'doc2' }));
    await assertFails(other.doc(path).update({ label: 'hijack' }));
    await assertFails(other.doc(path).delete());

    await assertFails(anon.doc(path).get());
    await assertFails(anon.doc(path).set({ id: 'doc1' }));
  }
});

test('wallet_backups chunk missing data field returns clean permission-denied', async () => {
  const db = ownerDb();
  let caught;
  try {
    await db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).set({
      index: 0,
      updatedAt: new Date(),
    });
  } catch (err) {
    caught = err;
  }
  assert.ok(caught, 'expected write missing data field to be rejected');
  assert.equal(caught.code, 'permission-denied');
});

test('wallet_backups chunk accepts payload up to 983040 bytes and rejects 983041 bytes with permission-denied', async () => {
  const db = ownerDb();
  const ref = db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`);

  await assertSucceeds(
    ref.set({
      index: 0,
      data: Bytes.fromUint8Array(new Uint8Array(983040)),
      updatedAt: new Date(),
    }),
  );

  let caught;
  try {
    await ref.set({
      index: 0,
      data: Bytes.fromUint8Array(new Uint8Array(983041)),
      updatedAt: new Date(),
    });
  } catch (err) {
    caught = err;
  }
  assert.ok(caught, 'expected write exceeding 983040 bytes to be rejected');
  assert.equal(caught.code, 'permission-denied');
});

test('wallet_backups rejects non-canonical chunk IDs and index mismatches', async () => {
  const db = ownerDb();
  const payload = (index) => ({
    index,
    data: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
    updatedAt: new Date(),
  });
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_max`).set(payload(0)));
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_00`).set(payload(0)));
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_01`).set(payload(1)));
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_5`).set(payload(0)));
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).set(payload(1)));
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_0`).set(payload(-1)));
  await assertFails(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_10000`).set(payload(10000)));
  await assertSucceeds(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_1`).set(payload(1)));
  await assertSucceeds(db.doc(`users/${OWNER_UID}/wallet_backups/chunk_9999`).set(payload(9999)));
});

test('legacy collections enforce basic schema, size, type, and id pinning while preserving reads and deletes', async () => {
  const collections = [
    'accounts',
    'categories',
    'transactions',
    'budgets',
    'goals',
    'captureCandidates',
    'importBatches',
  ];
  const owner = ownerDb();

  // Exact 60-key payload and valid common optional fields succeed across all 7 collections.
  const sixtyKeys = Object.fromEntries(Array.from({ length: 60 }, (_, i) => [`k${i}`, i]));
  const sixtyOneKeys = { ...sixtyKeys, k60: 60 };

  for (const col of collections) {
    const validRef = owner.doc(`users/${OWNER_UID}/${col}/valid-1`);
    await assertSucceeds(validRef.set({
      id: 'valid-1',
      name: 'Valid Item',
      label: null,
      notes: 'Small note',
      currency: 'USD',
      type: 'expense',
      kind: 'expense',
      status: 'cleared',
      source: 'manual',
      merchant: 'Acme',
      rawText: 'Paid $10',
      amountMinor: -1000,
      occurredAt: '2026-12-25T10:00:00Z',
      createdAt: new Date(),
      updatedAt: new Date(),
      tags: ['food'],
      attachments: [{ id: 'a1' }],
    }));
    await assertSucceeds(validRef.set({ notes: 'Updated note' }, { merge: true }));

    // Update bypass attempts must fail validation too.
    await assertFails(validRef.set({ notes: 'x'.repeat(4001) }, { merge: true }));
    await assertFails(validRef.set({ id: 'spoofed' }, { merge: true }));
    await assertFails(validRef.set({ amountMinor: '1000' }, { merge: true }));
    await assertFails(validRef.set(sixtyOneKeys));

    // Create validation boundaries.
    await assertSucceeds(owner.doc(`users/${OWNER_UID}/${col}/keys-60`).set(sixtyKeys));
    await assertFails(owner.doc(`users/${OWNER_UID}/${col}/keys-61`).set(sixtyOneKeys));
    await assertFails(owner.doc(`users/${OWNER_UID}/${col}/empty-doc`).set({}));
    await assertFails(owner.doc(`users/${OWNER_UID}/${col}/bad-id`).set({ id: 'other-id', label: 'x' }));
    await assertFails(owner.doc(`users/${OWNER_UID}/${col}/num-id`).set({ id: 123, label: 'x' }));
    await assertFails(owner.doc(`users/${OWNER_UID}/${col}/${'d'.repeat(201)}`).set({ label: 'x' }));

    // Pre-existing oversized/mismatched legacy doc remains readable and deletable by owner.
    const legacyPath = `users/${OWNER_UID}/${col}/legacy-preexisting`;
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await ctx.firestore().doc(legacyPath).set({ ...sixtyOneKeys, id: 'mismatched-legacy' });
    });
    await assertSucceeds(owner.doc(legacyPath).get());
    await assertSucceeds(owner.doc(legacyPath).delete());
  }

  // Representative field type and size bounds on transactions.
  const txCol = `users/${OWNER_UID}/transactions`;
  await assertFails(owner.doc(`${txCol}/bad-name`).set({ name: 'n'.repeat(201) }));
  await assertFails(owner.doc(`${txCol}/bad-name-type`).set({ name: 42 }));
  await assertFails(owner.doc(`${txCol}/bad-label`).set({ label: 'l'.repeat(201) }));
  await assertFails(owner.doc(`${txCol}/bad-merchant`).set({ merchant: 'm'.repeat(201) }));
  await assertFails(owner.doc(`${txCol}/bad-raw`).set({ rawText: 'r'.repeat(4001) }));
  await assertFails(owner.doc(`${txCol}/bad-currency`).set({ currency: 'C'.repeat(17) }));
  await assertFails(owner.doc(`${txCol}/bad-type`).set({ type: 't'.repeat(65) }));
  await assertFails(owner.doc(`${txCol}/bad-amount-float`).set({ amountMinor: 12.5 }));
  await assertFails(owner.doc(`${txCol}/bad-occurred`).set({ occurredAt: 12345 }));
  await assertFails(owner.doc(`${txCol}/bad-created`).set({ createdAt: 'x'.repeat(65) }));
  await assertFails(owner.doc(`${txCol}/bad-tags-type`).set({ tags: 'food' }));
  await assertFails(owner.doc(`${txCol}/bad-tags-len`).set({ tags: Array(51).fill('a') }));
  await assertFails(owner.doc(`${txCol}/bad-tags-elem`).set({ tags: [123] }));
  await assertFails(owner.doc(`${txCol}/bad-tags-elem-len`).set({ tags: ['t'.repeat(65)] }));
  await assertFails(owner.doc(`${txCol}/bad-attachments-len`).set({ attachments: Array(21).fill({}) }));
  await assertFails(owner.doc(`${txCol}/bad-attachments-type`).set({ attachments: {} }));
});

test('appUpdates rules validate URL authority, list items, apk fileName, and minimumSupportedVersionCode', async () => {
  const baseUpdate = {
    id: 'u1',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.86',
    versionCode: 86,
    runtimeVersion: '2.1.0',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 80,
    publishedAt: new Date().toISOString(),
    changelog: {
      newFeatures: ['Valid note'],
      bugFixes: [],
      notes: [],
    },
    apk: {
      downloadUrl: 'https://example.com:443/releases/app-release.apk?sig=abc#top',
      fileName: 'app-release.apk',
      sizeBytes: 1024,
      sha256: 'a'.repeat(64),
      architecture: 'universal',
    },
  };
  const badUrls = [
    'https:///evil.apk',
    'https://?foo=1',
    'https://#frag',
    'https://:443/a.apk',
    'https://user:pass@example.com/a.apk',
    'https://example.com/a b.apk',
  ];
  const badNames = ['../evil.apk', '.apk', 'app..apk', 'app.exe', `${'a'.repeat(157)}.apk`];
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const f = ctx.firestore();
    await f.doc('appUpdates/android/releases/r_valid').set(baseUpdate);
    for (let i = 0; i < badUrls.length; i++) {
      await f.doc(`appUpdates/android/releases/r_bad_url_${i}`).set({
        ...baseUpdate,
        apk: { ...baseUpdate.apk, downloadUrl: badUrls[i] },
      });
    }
    for (let i = 0; i < badNames.length; i++) {
      await f.doc(`appUpdates/android/releases/r_bad_name_${i}`).set({
        ...baseUpdate,
        apk: { ...baseUpdate.apk, fileName: badNames[i] },
      });
    }
    await f.doc('appUpdates/android/releases/r_bad_min').set({
      ...baseUpdate,
      minimumSupportedVersionCode: 87,
    });
    await f.doc('appUpdates/android/releases/r_bad_list').set({
      ...baseUpdate,
      changelog: { ...baseUpdate.changelog, newFeatures: ['x'.repeat(501)] },
    });
  });

  const anon = anonDb();
  await assertSucceeds(anon.doc('appUpdates/android/releases/r_valid').get());
  for (let i = 0; i < badUrls.length; i++) {
    await assertFails(anon.doc(`appUpdates/android/releases/r_bad_url_${i}`).get());
  }
  for (let i = 0; i < badNames.length; i++) {
    await assertFails(anon.doc(`appUpdates/android/releases/r_bad_name_${i}`).get());
  }
  await assertFails(anon.doc('appUpdates/android/releases/r_bad_min').get());
  await assertFails(anon.doc('appUpdates/android/releases/r_bad_list').get());
});

const ALL_OPS = ['get', 'list', 'create', 'update', 'delete'];

const WALLET = `users/${OWNER_UID}/wallets/default`;
const SNAPSHOT = `${WALLET}/snapshots/${VALID_SNAPSHOT_ID}`;

// Every `match` block in firestore.rules, what its owner may do, and what anyone may do.
const ACCESS = [
  {
    rule: 'accountDeletionJobs/{userId}',
    path: `accountDeletionJobs/${OWNER_UID}`,
    data: () => ({ uid: OWNER_UID, status: 'queued' }),
    owner: ['get'],
  },
  {
    rule: 'mcpTokens/{tokenId}',
    path: 'mcpTokens/token-hash',
    data: () => ({ uid: OWNER_UID, scope: 'write' }),
    owner: [],
  },
  {
    rule: 'appUpdates/{platform}/releases/{releaseId}',
    path: 'appUpdates/ios/releases/ios-stable-1',
    data: () => validIosRelease(),
    owner: ['get'],
    public: ['get'],
  },
  {
    rule: 'appUpdates/{platform}/channels/{channel}',
    path: 'appUpdates/android/channels/stable',
    data: () => validChannelDoc('android', 'stable'),
    owner: ['get'],
    public: ['get'],
  },
  {
    rule: 'users/{userId}',
    path: `users/${OWNER_UID}`,
    data: () => ({ email: 'owner@example.com' }),
    owner: ['get', 'create', 'update', 'delete'],
  },
  {
    rule: 'users/{userId}/discovery/{documentId}',
    path: `users/${OWNER_UID}/discovery/intro`,
    data: () => ({ completed: true, updatedAt: new Date() }),
    owner: ['get', 'create', 'update'],
  },
  {
    rule: 'users/{userId}/metadata/{metadataId}',
    path: `users/${OWNER_UID}/metadata/preferences`,
    data: () => ({ theme: 'dark' }),
    owner: ['get', 'create', 'update', 'delete'],
  },
  ...[
    'accounts',
    'categories',
    'transactions',
    'budgets',
    'goals',
    'captureCandidates',
    'importBatches',
  ].map((name) => ({
    rule: `users/{userId}/${name}/{documentId}`,
    path: `users/${OWNER_UID}/${name}/doc-1`,
    data: () => ({ id: 'doc-1', name: 'Synthetic' }),
    owner: ALL_OPS,
  })),
  {
    rule: 'users/{userId}/wallet_backups/{chunkId}',
    path: `users/${OWNER_UID}/wallet_backups/chunk_0`,
    data: () => ({
      index: 0,
      data: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      updatedAt: new Date(),
    }),
    owner: ALL_OPS,
  },
  {
    rule: 'users/{userId}/wallets/{walletId}',
    path: WALLET,
    data: () => validWalletDoc(),
    owner: ['get', 'create', 'update', 'delete'],
  },
  {
    rule: 'users/{userId}/wallets/{walletId}/snapshots/{snapshotId}',
    path: SNAPSHOT,
    data: () => validSnapshotDoc(),
    owner: ['get', 'list', 'create', 'delete'],
  },
  {
    rule: 'users/{userId}/wallets/{walletId}/snapshots/{snapshotId}/chunks/{chunkId}',
    path: `${SNAPSHOT}/chunks/00000`,
    data: () => ({ index: 0, content: 'chunk-payload' }),
    owner: ['get', 'list', 'create', 'delete'],
  },
];

function rulePaths() {
  const source = readFileSync(new URL('./firestore.rules', import.meta.url), 'utf8').replace(
    /\/\/.*$/gm,
    '',
  );
  const paths = [];
  const open = [];
  let depth = 0;
  for (const line of source.split('\n')) {
    const match = line.match(/^\s*match\s+(\/\S+)\s*\{\s*$/);
    if (match) open.push({ depth, path: match[1] });
    depth += (line.match(/\{/g) ?? []).length - (line.match(/\}/g) ?? []).length;
    while (open.length && depth <= open.at(-1).depth) open.pop();
    if (match) paths.push(open.slice(1).map((entry) => entry.path).join('').slice(1));
  }
  return paths.filter(Boolean);
}

async function asAdmin(run) {
  let result;
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    result = await run(ctx.firestore());
  });
  return result;
}

function attempt(db, op, path, data) {
  const ref = db.doc(path);
  switch (op) {
    case 'get':
      return ref.get();
    case 'list':
      return ref.parent.get();
    case 'delete':
      return ref.delete();
    default:
      return ref.set(data);
  }
}

/** Puts `path` in the state `op` needs, runs it, and checks the outcome and the stored document. */
async function checkAccess(admin, db, op, { path, data }, allowed, label) {
  const stored = async () => (await admin.doc(path).get()).data();
  await (op === 'create' ? admin.doc(path).delete() : admin.doc(path).set(data()));
  const before = JSON.stringify(await stored());
  const request = attempt(db, op, path, data());
  try {
    await (allowed ? assertSucceeds(request) : assertFails(request));
  } catch (error) {
    throw new Error(`${label}: ${op} ${path} should be ${allowed ? 'allowed' : 'denied'}`, {
      cause: error,
    });
  }
  const after = await stored();
  if (!allowed) assert.equal(JSON.stringify(after), before, `${label}: ${op} ${path} changed data`);
  else if (op === 'delete') assert.equal(after, undefined, `${label}: ${path} still exists`);
}

const STRANGERS = [
  ['signed out', () => anonDb()],
  ['another user', () => otherDb()],
  [
    'an anonymous-auth user',
    () =>
      testEnv
        .authenticatedContext('anonymous-uid', { firebase: { sign_in_provider: 'anonymous' } })
        .firestore(),
  ],
  [
    "a user claiming admin rights and the owner's address",
    () =>
      testEnv
        .authenticatedContext('spoof-uid', {
          admin: true,
          email: 'owner@example.com',
          email_verified: false,
          user_id: OWNER_UID,
        })
        .firestore(),
  ],
];

test('the access matrix covers every path in firestore.rules', () => {
  assert.deepEqual(
    rulePaths().sort(),
    ACCESS.map((entry) => entry.rule).sort(),
    'Add new firestore.rules paths to ACCESS so their access is checked.',
  );
});

for (const entry of ACCESS) {
  test(`access matrix: ${entry.rule}`, () =>
    asAdmin(async (admin) => {
      const owner = ownerDb();
      const strangers = STRANGERS.map(([who, db]) => [who, db()]);
      for (const op of ALL_OPS) {
        await checkAccess(admin, owner, op, entry, entry.owner.includes(op), 'owner');
        for (const [who, db] of strangers) {
          await checkAccess(admin, db, op, entry, (entry.public ?? []).includes(op), who);
        }
      }
    }));
}

test('a deletion tombstone blocks every operation on every user path, for that user only', () =>
  asAdmin(async (admin) => {
    const owner = ownerDb();
    const userPaths = ACCESS.filter((entry) => entry.path.startsWith('users/'));
    const tombstone = (uid) => admin.doc(`accountDeletionJobs/${uid}`).set({ uid });

    await tombstone(OTHER_UID);
    for (const entry of userPaths) {
      await checkAccess(admin, owner, 'get', entry, true, "owner beside another user's tombstone");
    }

    await tombstone(OWNER_UID);
    for (const entry of userPaths) {
      for (const op of ALL_OPS) {
        await checkAccess(admin, owner, op, entry, false, 'owner being deleted');
      }
    }
  }));

test('paths without a rule are denied to everyone', async () => {
  const user = `users/${OWNER_UID}`;
  const paths = [
    'unknownCollection/doc',
    'appUpdates/android',
    'appUpdates/android/drafts/next',
    'mcpTokens/token/usage/today',
    `accountDeletionJobs/${OWNER_UID}/log/1`,
    `${user}/unknownCollection/doc`,
    `${user}/transactions/tx/splits/1`,
    `${user}/wallet_backups/chunk_0/copies/1`,
    `${user}/metadata/other`,
    `${user}/discovery/other`,
    `${user}/wallets/second`,
    `${user}/wallets/second/snapshots/${VALID_SNAPSHOT_ID}`,
    `${WALLET}/unknownCollection/doc`,
    `${SNAPSHOT}/chunks/0/parts/1`,
  ];
  const owner = ownerDb();
  const anon = anonDb();
  await asAdmin(async (admin) => {
    for (const path of paths) {
      const entry = { path, data: () => ({ name: 'Synthetic' }) };
      for (const op of ALL_OPS) {
        await checkAccess(admin, owner, op, entry, false, 'owner');
        await checkAccess(admin, anon, op, entry, false, 'signed out');
      }
    }
  });
});

test('collection group queries cannot reach across users', async () => {
  const names = new Set();
  for (const entry of ACCESS) {
    await asAdmin((admin) => admin.doc(entry.path).set(entry.data()));
    names.add(entry.path.split('/').at(-2));
  }
  for (const name of names) {
    for (const db of [ownerDb(), otherDb(), anonDb()]) {
      await assertFails(db.collectionGroup(name).get());
      await assertFails(db.collectionGroup(name).limit(1).get());
    }
  }
});

test('reading a missing document does not reveal to strangers whether it exists', async () => {
  for (const { path } of ACCESS) {
    await assertFails(otherDb().doc(path).get());
    await assertFails(anonDb().doc(path).get());
  }
});

test("a batch that touches another user's wallet fails as a whole", async () => {
  const other = otherDb();
  const batch = other.batch();
  batch.set(other.doc(`users/${OTHER_UID}/transactions/mine`), { amountMinor: 1 });
  batch.set(other.doc(`users/${OWNER_UID}/transactions/theirs`), { amountMinor: 1 });
  await assertFails(batch.commit());
  assert.equal(
    await asAdmin(async (admin) => (await admin.doc(`users/${OTHER_UID}/transactions/mine`).get()).exists),
    false,
  );
});
