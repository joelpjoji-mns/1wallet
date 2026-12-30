import { randomUUID } from "node:crypto";
import { initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { getFunctions } from "firebase-admin/functions";
import { onRequest } from "firebase-functions/v2/https";
import { onTaskDispatched } from "firebase-functions/v2/tasks";
import { logger } from "firebase-functions";
import {
  canClaimDeletion,
  completedJobExpiryMillis,
  executeDeletion,
  isRecentAuthentication,
  receiptHash,
  releaseOwnedLease,
  sameReceipt,
} from "./deletion-job.js";
import { FirestoreTokenStore, FirestoreWalletGateway } from "./mcp-firestore.js";
import { handleJsonRpcMessage, handleRestApiRequest } from "./mcp-server.js";
import {
  MAX_ACTIVE_TOKENS_PER_USER,
  MAX_TOTAL_TOKENS_PER_USER,
  McpHttpError,
  SlidingWindowRateLimiter,
  decodeSafePathId,
  extractBearerToken,
  extractClientIp,
} from "./mcp-tokens.js";

const DEFAULT_ALLOWED_ORIGINS = [
  "https://wallet-1a5af.web.app",
  "https://wallet-1a5af.firebaseapp.com",
];

const MCP_RATE_LIMIT_WINDOW_MS = 60_000;
const MCP_TOKEN_RATE_LIMIT_MAX_REQUESTS = 120;
const MCP_IP_RATE_LIMIT_MAX_REQUESTS = 240;

const tokenRateLimiter = new SlidingWindowRateLimiter({
  windowMs: MCP_RATE_LIMIT_WINDOW_MS,
  maxRequests: MCP_TOKEN_RATE_LIMIT_MAX_REQUESTS,
  maxBuckets: 5000,
  errorMessage: `Rate limit exceeded (${MCP_TOKEN_RATE_LIMIT_MAX_REQUESTS} requests per minute per token). Please slow down and retry.`,
});

const ipRateLimiter = new SlidingWindowRateLimiter({
  windowMs: MCP_RATE_LIMIT_WINDOW_MS,
  maxRequests: MCP_IP_RATE_LIMIT_MAX_REQUESTS,
  maxBuckets: 5000,
  errorMessage: `Rate limit exceeded (${MCP_IP_RATE_LIMIT_MAX_REQUESTS} requests per minute per IP). Please slow down and retry.`,
});

const deletionRateLimiter = new SlidingWindowRateLimiter({
  windowMs: 60_000,
  maxRequests: 20,
  maxBuckets: 5000,
  errorMessage: "Too many account deletion requests. Please wait a minute and retry.",
});

function applySecurityHeaders(response: {
  setHeader(name: string, value: string): unknown;
}): void {
  response.setHeader("Cache-Control", "no-store");
  response.setHeader("X-Content-Type-Options", "nosniff");
  response.setHeader("X-Frame-Options", "DENY");
  response.setHeader("Referrer-Policy", "no-referrer");
}

function safeErrorCode(error: unknown): string {
  if (
    error &&
    typeof error === "object" &&
    "code" in error &&
    typeof (error as { code?: unknown }).code === "string"
  ) {
    return (error as { code: string }).code;
  }
  if (error instanceof Error && error.name) return error.name;
  return "internal_error";
}

function setWwwAuthenticate(
  response: { setHeader(name: string, value: string): unknown },
  error: McpHttpError,
): void {
  const safeCode = error.code.replace(/[\r\n"]/g, "");
  const safeDescription = error.message.replace(/[\r\n]+/g, " ").replace(/"/g, "'");
  response.setHeader(
    "WWW-Authenticate",
    `Bearer realm="1wallet-mcp", error="${safeCode}", error_description="${safeDescription}"`,
  );
}

initializeApp();
const db = getFirestore();
const region = process.env.FUNCTIONS_REGION ||
  (process.env.FUNCTIONS_EMULATOR === "true" ? "us-central1" : undefined);
if (!region) throw new Error("FUNCTIONS_REGION must be configured before deployment.");
const configuredOrigins = (process.env.APP_ORIGINS ?? "")
  .split(",")
  .map((o) => o.trim())
  .filter(Boolean);
const cors = process.env.FUNCTIONS_EMULATOR === "true"
  ? true
  : configuredOrigins.length > 0
    ? configuredOrigins
    : DEFAULT_ALLOWED_ORIGINS;
function serviceIdentity(key: string): string | undefined {
  const identity = process.env[key];
  const isolated = process.env.FUNCTIONS_EMULATOR === "true" &&
    process.env.GCLOUD_PROJECT?.startsWith("demo-");
  if (!identity && !isolated) throw new Error(`${key} must be configured before deployment.`);
  return identity;
}
const requestIdentity = serviceIdentity("FUNCTIONS_REQUEST_SERVICE_ACCOUNT");
const statusIdentity = serviceIdentity("FUNCTIONS_STATUS_SERVICE_ACCOUNT");
const workerIdentity = serviceIdentity("FUNCTIONS_WORKER_SERVICE_ACCOUNT");
const mcpIdentity = process.env.FUNCTIONS_MCP_SERVICE_ACCOUNT || undefined;
const jobs = db.collection("accountDeletionJobs");
const tokenStore = new FirestoreTokenStore(db);
const walletGateway = new FirestoreWalletGateway(db);
const allowedUid = (uid: unknown): uid is string =>
  typeof uid === "string" &&
  uid.length > 0 &&
  uid.length <= 128 &&
  !uid.includes("/") &&
  !uid.includes("\\") &&
  !uid.includes("..") &&
  !uid.includes("\0");

export const requestAccountDeletion = onRequest(
  { region, cors, maxInstances: 5, serviceAccount: requestIdentity },
  async (request, response) => {
    applySecurityHeaders(response);
    if (request.method !== "POST") { response.sendStatus(405); return; }
    if ((request.rawBody?.length ?? 0) > 4096) { response.sendStatus(413); return; }
    try {
      deletionRateLimiter.consume(`del-req:${extractClientIp(request)}`, 1);
      const token = extractBearerToken(request.headers.authorization);
      if (!token) { response.status(401).json({ error: "authentication-required" }); return; }
      const auth = await getAuth().verifyIdToken(token, true);
      if (!allowedUid(auth.uid) || !isRecentAuthentication(auth.auth_time, Date.now())) {
        response.status(401).json({ error: "recent-authentication-required" }); return;
      }
      const hash = receiptHash(request.body?.receipt);
      const ref = jobs.doc(auth.uid);
      const complete = await db.runTransaction(async (transaction) => {
        const existing = await transaction.get(ref);
        if (existing.exists) {
          if (!sameReceipt(String(existing.get("receiptHash")), hash)) {
            throw new Error("deletion-already-requested");
          }
          if (existing.get("status") === "failed") {
            transaction.update(ref, { status: "queued", updatedAt: Timestamp.now() });
          }
          return existing.get("status") === "complete";
        }
        transaction.create(ref, {
          uid: auth.uid, receiptHash: hash, status: "queued", attempts: 0,
          requestedAt: Timestamp.now(), updatedAt: Timestamp.now(),
        });
        return false;
      });
      if (!complete) {
        if (process.env.FUNCTIONS_EMULATOR === "true" &&
            (!process.env.GCLOUD_PROJECT?.startsWith("demo-") ||
             !process.env.CLOUD_TASKS_EMULATOR_HOST)) {
          throw new Error("isolated-task-emulator-required");
        }
        await getFunctions().taskQueue(
          `locations/${region}/functions/deleteAccountWorker`,
        ).enqueue({ uid: auth.uid });
      }
      response.status(202).json({ status: complete ? "complete" : "queued" });
    } catch (error) {
      if (error instanceof McpHttpError && error.statusCode === 429) {
        response.setHeader("Retry-After", "60");
        response.status(429).json({ error: "rate_limit_exceeded" });
        return;
      }
      const code = error && typeof error === "object" && "code" in error
        ? String(error.code) : error instanceof Error &&
          ["deletion-already-requested", "invalid-receipt"].includes(error.message)
          ? error.message : "request-failed";
      logger.error("Account deletion request failed", { code });
      const conflict = code === "deletion-already-requested";
      response.status(conflict ? 409 : code.startsWith("auth/") ? 401 : code === "invalid-receipt" ? 400 : 503)
        .json({ error: conflict ? code : "deletion-request-failed" });
    }
  },
);

export const accountDeletionStatus = onRequest(
  { region, cors, maxInstances: 5, serviceAccount: statusIdentity },
  async (request, response) => {
    applySecurityHeaders(response);
    if (request.method !== "POST") { response.sendStatus(405); return; }
    if ((request.rawBody?.length ?? 0) > 4096) { response.sendStatus(413); return; }
    try {
      deletionRateLimiter.consume(`del-status:${extractClientIp(request)}`, 1);
      const hash = receiptHash(request.body?.receipt);
      const matches = await jobs.where("receiptHash", "==", hash).limit(1).get();
      const job = matches.docs[0];
      if (!job || !sameReceipt(String(job.get("receiptHash")), hash)) {
        response.status(404).json({ error: "operation-not-found" }); return;
      }
      response.json({ status: job.get("status"), remoteComplete: job.get("status") === "complete" });
    } catch (error) {
      if (error instanceof McpHttpError && error.statusCode === 429) {
        response.setHeader("Retry-After", "60");
        response.status(429).json({ error: "rate_limit_exceeded" });
        return;
      }
      logger.warn("Deletion status unavailable", {
        code: safeErrorCode(error),
      });
      response.status(400).json({ error: "status-unavailable" });
    }
  },
);

export const deleteAccountWorker = onTaskDispatched(
  { region, timeoutSeconds: 540, serviceAccount: workerIdentity,
    retryConfig: { maxAttempts: 8, minBackoffSeconds: 600 },
    rateLimits: { maxConcurrentDispatches: 2 } },
  async (request) => {
    const uid: unknown = request.data?.uid;
    if (!allowedUid(uid)) throw new Error("invalid-job");
    const ref = jobs.doc(uid);
    const lease = randomUUID();
    const claimed = await db.runTransaction(async (transaction) => {
      const snap = await transaction.get(ref);
      if (!snap.exists) return false;
      if (snap.get("uid") !== uid) throw new Error("job-owner-mismatch");
      const until: unknown = snap.get("leaseUntil");
      if (!canClaimDeletion(snap.get("status"),
        until instanceof Timestamp ? until.toMillis() : 0, Date.now())) return false;
      transaction.update(ref, {
        lease, leaseUntil: Timestamp.fromMillis(Date.now() + 600000),
        attempts: Number(snap.get("attempts") ?? 0) + 1, updatedAt: Timestamp.now(),
      });
      return true;
    });
    if (!claimed) return;
    const stage = async (value: string) => {
      await db.runTransaction(async (transaction) => {
        const snap = await transaction.get(ref);
        if (snap.get("lease") !== lease) throw new Error("job-lease-lost");
        transaction.update(ref, {
          status: value,
          updatedAt: Timestamp.now(),
          ...(value === "complete"
            ? { expireAt: Timestamp.fromMillis(completedJobExpiryMillis(Date.now())) }
            : {}),
        });
      });
    };
    const release = (fields: Record<string, unknown>) =>
      releaseOwnedLease((fn) => db.runTransaction(fn), ref, lease, fields);
    try {
      await executeDeletion({
        stage,
        removeWallet: async () => {
          await db.recursiveDelete(db.collection("users").doc(uid));
          await tokenStore.deleteAllForUser(uid);
        },
        removeAuth: async () => {
          try { await getAuth().deleteUser(uid); }
          catch (error) {
            if (!(error && typeof error === "object" && "code" in error &&
                error.code === "auth/user-not-found")) throw error;
          }
        },
      });
      await release({ leaseUntil: Timestamp.fromMillis(0), lastErrorCode: null });
    } catch (error) {
      logger.error("Account deletion task failed", {
        code: safeErrorCode(error),
      });
      try {
        await stage("failed");
      } catch (stageError) {
        logger.error("Account deletion failed-stage update skipped", {
          code: safeErrorCode(stageError),
        });
      }
      try {
        await release({
          leaseUntil: Timestamp.fromMillis(0),
          lastErrorCode: "worker-failed",
        });
      } catch (releaseError) {
        logger.error("Account deletion lease release skipped", {
          code: safeErrorCode(releaseError),
        });
      }
      throw error;
    }
  },
);

function normalizeFunctionPath(rawPath: string | undefined, fnName: string): string {
  const path = (rawPath ?? "/").replace(/\/+$/, "") || "/";
  const prefix = `/${fnName}`;
  if (path === prefix) return "/";
  if (path.startsWith(`${prefix}/`)) return path.slice(prefix.length) || "/";
  return path;
}

export const mcpTokens = onRequest(
  { region, cors, maxInstances: 10, serviceAccount: mcpIdentity },
  async (request, response) => {
    applySecurityHeaders(response);
    if ((request.rawBody?.length ?? 0) > 32_768) {
      response.status(413).json({ error: "payload_too_large" });
      return;
    }
    try {
      ipRateLimiter.consume(`tokens-ip:${extractClientIp(request)}`, 1);

      const idToken = extractBearerToken(request.headers.authorization);
      if (!idToken) {
        response.status(401).json({
          error: "authentication_required",
          message: "Missing Firebase Auth ID token.",
        });
        return;
      }
      const auth = await getAuth().verifyIdToken(idToken, true);
      if (!allowedUid(auth.uid)) {
        response.status(401).json({ error: "invalid_uid" });
        return;
      }

      const path = normalizeFunctionPath(request.path, "mcpTokens");
      const method = request.method.toUpperCase();

      if (method === "GET" && path === "/") {
        const tokens = await tokenStore.listForUser(auth.uid);
        response.json({
          tokens,
          maxActiveTokens: MAX_ACTIVE_TOKENS_PER_USER,
          maxTotalTokens: MAX_TOTAL_TOKENS_PER_USER,
        });
        return;
      }

      if (method === "POST" && path === "/") {
        const body =
          request.body &&
          typeof request.body === "object" &&
          !Array.isArray(request.body)
            ? request.body
            : {};
        const requestedScope = body.scope === "write" ? "write" : "read";
        const hasExplicitExpiry =
          (typeof body.expiresAt === "string" && body.expiresAt.length > 0) ||
          typeof body.expiresInDays === "number" ||
          typeof body.expiresInMinutes === "number";
        if (requestedScope === "write" || !hasExplicitExpiry) {
          const authTimeSec = typeof auth.auth_time === "number" ? auth.auth_time : 0;
          const ageSec = Math.floor(Date.now() / 1000) - authTimeSec;
          if (!authTimeSec || ageSec > 900) {
            response.status(401).json({
              error: "recent_auth_required",
              message: "Sign in again within the last 15 minutes to create write or non-expiring tokens.",
            });
            return;
          }
        }
        const created = await tokenStore.createForUser(auth.uid, {
          name: body.name,
          scope: body.scope,
          expiresInDays: body.expiresInDays,
          expiresInMinutes: body.expiresInMinutes,
          expiresAt: body.expiresAt,
        });
        response.status(201).json(created);
        return;
      }

      if (method === "POST" && path === "/cleanup") {
        const removed = await tokenStore.cleanupInactiveForUser(auth.uid);
        response.json({ removed });
        return;
      }

      const revokeMatch = /^\/([^/]+)\/revoke$/.exec(path);
      if (method === "POST" && revokeMatch) {
        const tokenId = decodeSafePathId(revokeMatch[1], "tokenId");
        const record = await tokenStore.revokeForUser(auth.uid, tokenId);
        response.json({ record });
        return;
      }

      const itemMatch = /^\/([^/]+)$/.exec(path);
      if (itemMatch) {
        const tokenId = decodeSafePathId(itemMatch[1], "tokenId");
        if (method === "PATCH") {
          const action = request.body?.action;
          if (action !== "revoke") {
            response.status(400).json({ error: "invalid_action" });
            return;
          }
          const record = await tokenStore.revokeForUser(auth.uid, tokenId);
          response.json({ record });
          return;
        }
        if (method === "DELETE") {
          await tokenStore.deleteForUser(auth.uid, tokenId);
          response.json({ deleted: true, id: tokenId });
          return;
        }
      }

      response.status(404).json({ error: "not_found" });
    } catch (error) {
      if (error instanceof McpHttpError) {
        if (error.statusCode === 429) {
          response.setHeader("Retry-After", "60");
        }
        response.status(error.statusCode).json({
          error: error.code,
          message: error.message,
          ...(error.details ? { details: error.details } : {}),
        });
        return;
      }
      const code = safeErrorCode(error);
      logger.error("mcpTokens request failed", { code });
      response.status(code.startsWith("auth/") ? 401 : 500).json({
        error: code.startsWith("auth/") ? "invalid_auth_token" : "mcp_tokens_error",
      });
    }
  },
);

export const mcp = onRequest(
  { region, cors: true, maxInstances: 20, serviceAccount: mcpIdentity },
  async (request, response) => {
    applySecurityHeaders(response);
    if ((request.rawBody?.length ?? 0) > 1_048_576) {
      response.status(413).json({ error: "payload_too_large" });
      return;
    }
    const method = request.method.toUpperCase();
    const path = normalizeFunctionPath(request.path, "mcp");

    try {
      ipRateLimiter.consume(`mcp-ip:${extractClientIp(request)}`, 1);

      const isRestRoute = path === "/v1" || path.startsWith("/v1/");
      const requiredScope =
        isRestRoute && ["POST", "PATCH", "PUT", "DELETE"].includes(method)
          ? "write"
          : "read";
      const tokenRecord = await tokenStore.authenticateBearer(
        request.headers.authorization,
        requiredScope,
      );
      tokenRateLimiter.consume(tokenRecord.id, 1);

      if (isRestRoute) {
        const DANGEROUS_QUERY_KEYS = new Set([
          "__path",
          "__proto__",
          "constructor",
          "prototype",
        ]);
        const safeQuery: Record<string, unknown> = Object.create(null);
        const rawQuery =
          request.query &&
          typeof request.query === "object" &&
          !Array.isArray(request.query)
            ? (request.query as Record<string, unknown>)
            : {};
        for (const [k, v] of Object.entries(rawQuery)) {
          if (DANGEROUS_QUERY_KEYS.has(k)) continue;
          safeQuery[k] = v;
        }
        const result = await handleRestApiRequest(
          {
            method,
            path,
            query: safeQuery,
            body: request.body,
          },
          walletGateway,
          { token: tokenRecord },
        );
        response.status(result.status).json(result.body);
        return;
      }

      if (path !== "/") {
        response.status(404).json({
          error: "not_found",
          message: `Unknown path "${path}". Use POST / for MCP Streamable HTTP or /v1/* for REST API.`,
        });
        return;
      }

      if (method === "GET") {
        response.setHeader("Allow", "POST, OPTIONS");
        response.status(405).json({
          error: "method_not_allowed",
          message:
            "This stateless 1Wallet MCP endpoint accepts JSON-RPC 2.0 over POST with Authorization: Bearer <token>.",
          token: {
            id: tokenRecord.id,
            name: tokenRecord.name,
            scope: tokenRecord.scope,
          },
        });
        return;
      }

      if (method !== "POST") {
        response.setHeader("Allow", "POST, OPTIONS");
        response.sendStatus(405);
        return;
      }

      const payload: unknown = request.body;
      if (Array.isArray(payload)) {
        if (payload.length === 0 || payload.length > 25) {
          response.status(400).json({
            jsonrpc: "2.0",
            id: null,
            error: { code: -32600, message: "Invalid JSON-RPC batch size." },
          });
          return;
        }
        if (payload.length > 1) {
          ipRateLimiter.consume(
            `mcp-ip:${extractClientIp(request)}`,
            payload.length - 1,
          );
          tokenRateLimiter.consume(tokenRecord.id, payload.length - 1);
        }
        // Execute sequentially to avoid parallel write conflicts/retry storms.
        const results: Array<Record<string, unknown> | null> = [];
        for (const item of payload) {
          results.push(
            await handleJsonRpcMessage(item, walletGateway, { token: tokenRecord }),
          );
        }
        const nonNull = results.filter(
          (item): item is Record<string, unknown> => item !== null,
        );
        if (nonNull.length === 0) {
          response.sendStatus(202);
          return;
        }
        response.status(200).json(nonNull);
        return;
      }

      const rpcResponse = await handleJsonRpcMessage(
        payload,
        walletGateway,
        { token: tokenRecord },
      );
      if (rpcResponse === null) {
        response.sendStatus(202);
        return;
      }
      response.status(200).json(rpcResponse);
    } catch (error) {
      if (error instanceof McpHttpError) {
        if (error.statusCode === 429) {
          response.setHeader("Retry-After", "60");
        }
        if (error.statusCode === 401) {
          setWwwAuthenticate(response, error);
        }
        response.status(error.statusCode).json({
          jsonrpc: "2.0",
          id: null,
          error: {
            code: error.statusCode === 401 ? -32001 : error.statusCode === 403 ? -32003 : -32000,
            message: error.message,
            data: {
              reason: error.code,
              ...(error.details ?? {}),
            },
          },
        });
        return;
      }

      logger.error("MCP request failed", { code: safeErrorCode(error) });
      response.status(500).json({
        jsonrpc: "2.0",
        id: null,
        error: { code: -32603, message: "Internal MCP server error." },
      });
    }
  },
);
