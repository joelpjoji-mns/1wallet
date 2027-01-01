import { test, after, before } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { createServer } from 'node:net';
import { gzipSync, gunzipSync } from 'node:zlib';
import { initializeApp, deleteApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { Timestamp, getFirestore } from 'firebase-admin/firestore';

if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  throw new Error('Emulator integration tests require isolated Auth and Firestore emulators.');
}
const projectId = 'demo-1wallet-rules';
const app = initializeApp({ projectId }, 'deletion-tests');
const db = getFirestore(app);
const auth = getAuth(app);

// Runs the same HTTP entry point as `npm run start:http` against the emulators.
const freePort = () => new Promise((resolve, reject) => {
  const probe = createServer();
  probe.once('error', reject);
  probe.listen(0, '127.0.0.1', () => {
    const { port } = probe.address();
    probe.close(() => resolve(port));
  });
});
let base = '';
let host;
before(async () => {
  const port = await freePort();
  base = `http://127.0.0.1:${port}`;
  host = spawn(process.execPath, ['lib/src/cli.js', 'http'], {
    cwd: new URL('..', import.meta.url),
    env: {
      PATH: process.env.PATH,
      HOST: '127.0.0.1',
      PORT: String(port),
      FIREBASE_PROJECT_ID: projectId,
      FIRESTORE_EMULATOR_HOST: process.env.FIRESTORE_EMULATOR_HOST,
      FIREBASE_AUTH_EMULATOR_HOST: process.env.FIREBASE_AUTH_EMULATOR_HOST,
    },
    stdio: ['ignore', 'pipe', 'inherit'],
  });
  await new Promise((resolve, reject) => {
    host.once('exit', (code) => reject(new Error(`mcp-host exited early with ${code}`)));
    host.stdout.on('data', (chunk) => {
      if (String(chunk).includes('listening')) resolve();
    });
  });
});
after(async () => {
  host?.kill();
  await deleteApp(app);
});
const post = (name, body, token) => fetch(`${base}/${name}`, {
  method: 'POST', headers: { 'content-type': 'application/json',
    ...(token ? { Authorization: `Bearer ${token}` } : {}) },
  body: JSON.stringify(body),
});

test('unauthenticated requests cannot schedule deletion', async () => {
  const response = await post('requestAccountDeletion', {
    receipt: randomBytes(32).toString('base64url'), uid: 'another-owner',
  });
  assert.equal(response.status, 401);
});

test('verified owner deletion removes nested data and auth, with post-auth receipt status', async () => {
  const uid = `deletion-${randomUUID()}`;
  const other = `unrelated-${randomUUID()}`;
  const receipt = randomBytes(32).toString('base64url');
  const email = `${uid}@example.test`;
  await auth.createUser({ uid, email, password: 'SyntheticTestPassword123!' });
  await db.doc(`users/${uid}`).set({ email });
  await db.doc(`users/${uid}/unknown/nested/children/deep`).set({ dummy: true });
  await db.doc(`users/${other}`).set({ email: 'untouched@example.test' });
  const login = await fetch(
    `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
    { method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ email, password: 'SyntheticTestPassword123!', returnSecureToken: true }) },
  );
  const { idToken } = await login.json();
  assert.equal(typeof idToken, 'string');
  const response = await post('requestAccountDeletion', { receipt, uid: other }, idToken);
  assert.equal(response.status, 202, await response.text());
  let remoteComplete = false;
  for (let attempt = 0; attempt < 300 && !remoteComplete; attempt++) {
    const status = await post('accountDeletionStatus', { receipt });
    const body = await status.json();
    assert.notEqual(body.status, 'failed');
    remoteComplete = body.remoteComplete === true;
    if (!remoteComplete) await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.equal(remoteComplete, true);
  assert.equal((await db.doc(`users/${uid}`).get()).exists, false);
  assert.equal((await db.doc(`users/${uid}/unknown/nested/children/deep`).get()).exists, false);
  assert.equal((await db.doc(`users/${other}`).get()).exists, true);
  await assert.rejects(auth.getUser(uid), error => error.code === 'auth/user-not-found');
  const again = await post('accountDeletionStatus', { receipt });
  assert.deepEqual(await again.json(), { status: 'complete', remoteComplete: true });
  const wrong = await post('accountDeletionStatus', { receipt: randomBytes(32).toString('base64url') });
  assert.equal(wrong.status, 404);
  const job = await db.doc(`accountDeletionJobs/${uid}`).get();
  assert.equal(job.get('status'), 'complete');
  assert.equal(job.get('receipt'), undefined);
  await db.doc(`users/${other}`).delete();
});

test('MCP token lifecycle, expiry, scope enforcement, and gzip wallet sync in emulators', async () => {
  const uid = `mcp-${randomUUID()}`;
  const otherUid = `mcp-other-${randomUUID()}`;
  const email = `${uid}@example.test`;
  const otherEmail = `${otherUid}@example.test`;

  await auth.createUser({ uid, email, password: 'SyntheticTestPassword123!' });
  await auth.createUser({ uid: otherUid, email: otherEmail, password: 'SyntheticTestPassword123!' });

  const login = async (userEmail) => {
    const res = await fetch(
      `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
      {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          email: userEmail,
          password: 'SyntheticTestPassword123!',
          returnSecureToken: true,
        }),
      },
    );
    return (await res.json()).idToken;
  };
  const ownerIdToken = await login(email);
  const otherIdToken = await login(otherEmail);

  // Seed gzipped wallet backup matching Flutter cloud_sync_controller.dart
  const nowTs = Timestamp.fromMillis(Date.now());
  const snapshotPayload = {
    syncSettings: { syncIntervalHours: 12 },
    preferences: {
      baseCurrency: 'USD',
      displayCurrency: 'USD',
      enabledCurrencies: ['USD'],
      locale: 'en_US',
      startDayOfMonth: 1,
      hideSkippedInHistory: false,
    },
    accounts: [
      {
        id: 'acc-checking',
        name: 'Checking',
        type: 'bank',
        currency: 'USD',
        openingBalance: { amountMinor: 250000, currency: 'USD' },
        encryptedDetails: { accountNumber: 'secret-cipher' },
        includeInTotals: true,
        includeInReports: true,
        includeInNetWorth: true,
        showOnHome: true,
        isArchived: false,
        isDeleted: false,
        sortOrder: 0,
      },
    ],
    categories: [
      { id: 'cat-food', name: 'Food', kind: 'expense', isArchived: false, sortOrder: 0 },
    ],
    transactions: [],
    captureCandidates: [],
    importBatches: [],
    exchangeRates: [],
  };
  const compressed = gzipSync(Buffer.from(JSON.stringify(snapshotPayload), 'utf8'));
  await db.doc(`users/${uid}`).set({
    email,
    displayName: 'MCP Owner',
    authProvider: 'google',
    updatedAt: nowTs,
    lastWriterDeviceId: 'flutter-test',
    cloudRevision: 1,
  });
  await db.doc(`users/${uid}/wallet_backups/chunk_0`).set({
    index: 0,
    data: compressed,
    updatedAt: nowTs,
  });

  // 1. Create a read-only token via mcpTokens
  const createReadRes = await fetch(`${base}/mcpTokens`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      Authorization: `Bearer ${ownerIdToken}`,
    },
    body: JSON.stringify({ name: 'Read Client', scope: 'read', expiresInDays: 7 }),
  });
  assert.equal(createReadRes.status, 201);
  const { token: readRawToken, record: readRecord } = await createReadRes.json();
  assert.ok(readRawToken.startsWith('1w_mcp_'));
  assert.equal(readRecord.scope, 'read');

  // Ensure another user cannot revoke owner's token
  const crossRevoke = await fetch(`${base}/mcpTokens/${readRecord.id}/revoke`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${otherIdToken}` },
  });
  assert.equal(crossRevoke.status, 404);

  // 2. Call MCP initialize & tools/call read
  const initRpc = await fetch(`${base}/mcp`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      Authorization: `Bearer ${readRawToken}`,
    },
    body: JSON.stringify({
      jsonrpc: '2.0',
      id: 1,
      method: 'tools/call',
      params: { name: 'list_accounts', arguments: {} },
    }),
  });
  assert.equal(initRpc.status, 200);
  const initJson = await initRpc.json();
  assert.equal(initJson.result.structuredContent.accounts[0].balanceMinor, 250000);
  assert.equal(initJson.result.structuredContent.accounts[0].encryptedDetails, undefined);

  // Read token cannot call REST write endpoint
  const deniedWrite = await fetch(`${base}/mcp/v1/transactions`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      Authorization: `Bearer ${readRawToken}`,
    },
    body: JSON.stringify({ type: 'expense', accountId: 'acc-checking', amountMinor: 1000 }),
  });
  assert.equal(deniedWrite.status, 403);

  // 3. Create a write token & post a transaction
  const createWriteRes = await fetch(`${base}/mcpTokens`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      Authorization: `Bearer ${ownerIdToken}`,
    },
    body: JSON.stringify({ name: 'Write Client', scope: 'write', expiresInDays: 1 }),
  });
  assert.equal(createWriteRes.status, 201);
  const { token: writeRawToken, record: writeRecord } = await createWriteRes.json();

  const createTxRes = await fetch(`${base}/mcp/v1/transactions`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      Authorization: `Bearer ${writeRawToken}`,
    },
    body: JSON.stringify({
      type: 'expense',
      accountId: 'acc-checking',
      categoryId: 'cat-food',
      amountMinor: 4250,
      name: 'Groceries',
    }),
  });
  assert.equal(createTxRes.status, 201);
  const txBody = await createTxRes.json();
  assert.equal(txBody.cloudRevision, 2);

  // Verify Firestore snapshot was compressed & updated with encryptedDetails intact
  const updatedUser = await db.doc(`users/${uid}`).get();
  assert.equal(updatedUser.get('cloudRevision'), 2);
  const chunkSnap = await db.doc(`users/${uid}/wallet_backups/chunk_0`).get();
  const decodedAfter = JSON.parse(gunzipSync(chunkSnap.get('data')).toString('utf8'));
  assert.equal(decodedAfter.transactions.length, 1);
  assert.deepEqual(decodedAfter.accounts[0].encryptedDetails, { accountNumber: 'secret-cipher' });

  // 4. Verify real expiry enforcement in Firestore
  await db.doc(`mcpTokens/${writeRecord.id}`).update({
    expiresAt: Timestamp.fromMillis(Date.now() - 1000),
  });
  const expiredCall = await fetch(`${base}/mcp/v1/summary`, {
    headers: { Authorization: `Bearer ${writeRawToken}` },
  });
  assert.equal(expiredCall.status, 401);
  const expiredJson = await expiredCall.json();
  assert.equal(expiredJson.error.data.reason, 'token_expired');

  // 5. Verify revocation enforcement
  await fetch(`${base}/mcpTokens/${readRecord.id}/revoke`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${ownerIdToken}` },
  });
  const revokedCall = await fetch(`${base}/mcp/v1/summary`, {
    headers: { Authorization: `Bearer ${readRawToken}` },
  });
  assert.equal(revokedCall.status, 401);
  const revokedJson = await revokedCall.json();
  assert.equal(revokedJson.error.data.reason, 'token_revoked');

  await db.recursiveDelete(db.doc(`users/${uid}`));
  await db.doc(`mcpTokens/${readRecord.id}`).delete();
  await db.doc(`mcpTokens/${writeRecord.id}`).delete();
});
