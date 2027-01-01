# Account deletion backend

The server-side deletion protocol runs in this package on Vercel
(`src/handlers.ts`, `src/deletion-job.ts`). There are no Firebase Cloud
Functions: 1Wallet stays on the free Spark plan.

## API and ownership

- `requestAccountDeletion`: POST with a recently authenticated Firebase bearer
  ID token and a client-generated 256-bit base64url `receipt`. The server derives
  the target UID from the verified token; a caller-supplied UID is never trusted.
  Authentication must be fresh within five minutes. The handler leases the
  owner job, recursively removes `users/{uid}` and the user's MCP tokens, then
  removes Firebase Auth. Retries are idempotent and only `auth/user-not-found`
  is accepted as an already-completed credential deletion.
- `accountDeletionStatus`: POST with that receipt. It exposes only operation
  status and `remoteComplete`; it neither returns wallet data nor authorizes
  additional deletion. The job stores a SHA-256 receipt hash, never the secret.

Jobs live at `accountDeletionJobs/{uid}`, outside the erased subtree. Rules
prevent wallet reads/writes while the tombstone exists, including from old
clients with cached tokens. Clients cannot create/update/delete job documents.
Do not delete tombstones while outstanding ID tokens may remain valid.

The client saves the receipt before requesting deletion and retains it until
both remote erasure and this device's cleanup are confirmed. Network loss, auth
loss, receipt corruption, and local purge failure are not completion. An opaque
receipt allows status recovery after credentials are gone. It is not a recovery
key for financial data.

Disconnected devices and user-exported copies cannot be remotely guaranteed
erased. Minimal job/tombstone metadata remains after financial data deletion.

Completed jobs get `expireAt` 30 days after completion. No Firestore TTL policy is
used (TTL needs Blaze): a daily Vercel Cron (`/api/purgeExpiredDeletionJobs`,
authorised by `CRON_SECRET`) deletes only `complete` jobs past `expireAt` whose
Firebase Auth user is gone, so pending receipts are never stranded and the
write tombstone never reopens for a live user.

## Local verification

From the repository root, after installing locked dependencies:

```powershell
npm ci --prefix mcp-host
npm --prefix mcp-host test
npm ci --prefix firebase
```

Set Java 21+ in this process only, check that emulator ports are free, and use a
demo project:

```powershell
$env:JAVA_HOME = 'C:\Program Files\Android\Android Studio\jbr'
$env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
npx firebase-tools@15.19.0 emulators:exec --only auth,firestore --project demo-1wallet-rules "npm --prefix mcp-host run test:emulator && npm --prefix firebase test"
```

`test/emulator.test.mjs` starts `lib/src/cli.js http` on a free local port
against the emulators, with synthetic accounts only. It refuses to run without
the emulator host variables, so it never contacts production.

For manual testing, `npm run start:http` serves the same routes on
`http://127.0.0.1:8787`; on an Android emulator use host `10.0.2.2`. Set
Flutter's `MCP_BASE_URL` (or `ACCOUNT_DELETION_BASE_URL`) and
`FIREBASE_USE_EMULATOR` accordingly. Do not put an ID token, receipt, password,
or service-account key in configuration files. Release configuration requires
HTTPS and rejects emulator mode.

## Production checklist

Deployment is a separate operator action.

1. Set `FIREBASE_SERVICE_ACCOUNT_JSON`, `APP_ORIGINS` and `CRON_SECRET` on the
   Vercel project (Production). The service account needs only Firestore and
   Firebase Auth user deletion privileges.
2. Deploy `firebase/firestore.rules` before enabling clients that rely on them.
3. Exercise a synthetic account: cross-UID rejection, duplicate requests,
   interruption and retry, nested data removal, post-auth status, and a client
   local-cleanup failure.
4. Monitor failed jobs without logging receipts, tokens, or ledger contents.
   Retrying a failed job must preserve its original owner and receipt hash.

## Failure and rollback handling

- Never restore the former best-effort client deletion path as a rollback.
- Stop new requests/disable client activation if the backend is unavailable;
  retain durable jobs and let them be retried.
- Do not remove deletion fences or recreate an erased user's wallet.
- An expired lease can be reclaimed; active leases must not be bypassed.
- A missing/corrupt client receipt requires an operator-assisted status review.
  Do not reset recovery state merely to make the UI show success.
- A remote-complete/local-failed operation remains retryable on that device.
  Do not erase its receipt or claim that inaccessible/unverified local files
  were removed.
