# 1Wallet MCP & Token API Host (Vercel / Standalone Node)

Free Firebase Spark–compatible Node.js host for 1Wallet's MCP Server (`POST /mcp`), Companion REST API (`/mcp/v1/*`), Per-User Token Management (`mcpTokens`), and Account Deletion (`POST /requestAccountDeletion`, `POST /accountDeletionStatus`). Connect directly to Cloud Firestore (`wallet-1a5af`) and Firebase Auth using Firebase Admin SDK without requiring Firebase Blaze billing or Cloud Tasks.

## Deploy free on Vercel (Hobby plan)

1. Import this GitHub repository (`joelpjoji-mns/1wallet`) in **Vercel** and set:
   - **Root Directory**: `mcp-host`
2. Add Environment Variables in Vercel Project Settings:
   - `FIREBASE_SERVICE_ACCOUNT_JSON`: Full JSON (or base64 JSON) of a service account for `wallet-1a5af` (Firebase Console → Project Settings → Service accounts → Generate new private key).
   - `CRON_SECRET` (required for cleanup): random string of at least 16 characters. Vercel Cron calls `GET /api/purgeExpiredDeletionJobs` daily (03:00 UTC, see `vercel.json`) with `Authorization: Bearer <CRON_SECRET>`; it deletes `accountDeletionJobs` tombstones that are `complete`, past their 30-day `expireAt`, and whose Firebase Auth user no longer exists, in small bounded batches. Pending, in-progress and failed jobs are never touched. Without the secret the route returns 401 and nothing is purged.
   - `APP_ORIGINS` (optional): `https://wallet-1a5af.web.app,https://wallet-1a5af.firebaseapp.com`
3. Deploy! Vercel automatically maps:
   - `https://<your-project>.vercel.app/mcp` (MCP Streamable HTTP + `/mcp/v1/*` REST API)
   - `https://<your-project>.vercel.app/mcpTokens` (Token management API)
   - `https://<your-project>.vercel.app/requestAccountDeletion` (Spark-compatible account deletion request + inline worker)
   - `https://<your-project>.vercel.app/accountDeletionStatus` (Account deletion receipt status check)
   - `https://<your-project>.vercel.app/health`
4. Set both `MCP_BASE_URL=https://<your-project>.vercel.app` and `ACCOUNT_DELETION_BASE_URL=https://<your-project>.vercel.app` in `config.env` (for local builds) and GitHub Actions Secrets, then rebuild Web (`.\scripts\build-web.ps1` + `firebase deploy --only hosting --project wallet-1a5af`) and Android.

## Local HTTP or `stdio` MCP Mode

```powershell
npm ci --prefix mcp-host
$env:FIREBASE_SERVICE_ACCOUNT_JSON = Get-Content path\to\service-account.json -Raw
npm --prefix mcp-host run start:http   # http://127.0.0.1:8787

# Or for Claude Desktop / Cursor / Antigravity stdio MCP:
$env:ONEWALLET_MCP_TOKEN = "1w_mcp_..."
npm --prefix mcp-host run start:stdio
```
