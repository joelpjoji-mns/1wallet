import type { IncomingMessage, ServerResponse } from "node:http";
import { FirestoreTokenStore, FirestoreWalletGateway } from "./mcp-firestore.js";
import { handleJsonRpcMessage, handleRestApiRequest } from "./mcp-server.js";
import {
  MAX_ACTIVE_TOKENS_PER_USER,
  MAX_TOTAL_TOKENS_PER_USER,
  McpHttpError,
  extractBearerToken,
} from "./mcp-tokens.js";
import { getFirebaseAdmin, isFirebaseConfigured } from "./firebase-app.js";

const DEFAULT_ALLOWED_ORIGINS = [
  "https://wallet-1a5af.web.app",
  "https://wallet-1a5af.firebaseapp.com",
];

// Lightweight per-token sliding-window limiter (best-effort per runtime instance).
const MCP_RATE_LIMIT_WINDOW_MS = 60_000;
const MCP_RATE_LIMIT_MAX_REQUESTS = 120;
const tokenRequestBuckets = new Map<string, number[]>();

function enforceTokenRateLimit(tokenId: string, nowMs = Date.now()): void {
  const cutoff = nowMs - MCP_RATE_LIMIT_WINDOW_MS;
  const timestamps = (tokenRequestBuckets.get(tokenId) ?? []).filter((t) => t > cutoff);
  if (timestamps.length >= MCP_RATE_LIMIT_MAX_REQUESTS) {
    tokenRequestBuckets.set(tokenId, timestamps);
    throw new McpHttpError(
      429,
      "rate_limited",
      `Rate limit exceeded (${MCP_RATE_LIMIT_MAX_REQUESTS} requests per minute per token). Please slow down and retry.`,
    );
  }
  timestamps.push(nowMs);
  tokenRequestBuckets.set(tokenId, timestamps);
  // Prevent unbounded growth on long-lived containers.
  if (tokenRequestBuckets.size > 5000) {
    for (const [key, list] of tokenRequestBuckets.entries()) {
      if (list.length === 0 || list[list.length - 1] <= cutoff) {
        tokenRequestBuckets.delete(key);
      }
    }
  }
}

export interface HttpReqLike extends IncomingMessage {
  body?: unknown;
  query?: Record<string, string | string[] | undefined>;
}

export interface HttpResLike extends ServerResponse {
  status?: (code: number) => HttpResLike;
  json?: (payload: unknown) => void;
}

const allowedUid = (uid: unknown): uid is string =>
  typeof uid === "string" && uid.length > 0 && uid.length <= 128 && !uid.includes("/");

function sendJson(res: HttpResLike, statusCode: number, payload: unknown): void {
  res.statusCode = statusCode;
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.end(JSON.stringify(payload));
}

function sendEmpty(res: HttpResLike, statusCode: number): void {
  res.statusCode = statusCode;
  res.end();
}

function resolveAllowedOrigins(): string[] {
  const configured = (process.env.APP_ORIGINS ?? "")
    .split(",")
    .map((o) => o.trim())
    .filter(Boolean);
  return configured.length > 0 ? configured : DEFAULT_ALLOWED_ORIGINS;
}

function applyTokenCors(req: HttpReqLike, res: HttpResLike): void {
  const originHeader = req.headers.origin;
  const origin = typeof originHeader === "string" ? originHeader.trim() : "";
  const allowed = resolveAllowedOrigins();
  const matched = allowed.find((candidate) => candidate === origin);
  const allowLocal =
    process.env.ALLOW_LOCAL_ORIGINS === "true" &&
    /^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/i.test(origin);

  if (matched) {
    res.setHeader("Access-Control-Allow-Origin", matched);
    res.setHeader("Vary", "Origin");
  } else if (allowLocal) {
    res.setHeader("Access-Control-Allow-Origin", origin);
    res.setHeader("Vary", "Origin");
  }
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Authorization, Content-Type");
}

function applyMcpCors(res: HttpResLike): void {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS");
  res.setHeader(
    "Access-Control-Allow-Headers",
    "Authorization, Content-Type, Accept, Mcp-Session-Id",
  );
}

async function readJsonBody(req: HttpReqLike, maxBytes: number): Promise<unknown> {
  if (req.body !== undefined) {
    const rawLength =
      typeof req.body === "string"
        ? Buffer.byteLength(req.body, "utf8")
        : Buffer.byteLength(JSON.stringify(req.body ?? {}), "utf8");
    if (rawLength > maxBytes) {
      throw new McpHttpError(413, "payload_too_large", "Request body exceeds size limit.");
    }
    if (typeof req.body === "string") {
      return req.body.trim() ? JSON.parse(req.body) : {};
    }
    return req.body;
  }

  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of req) {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    total += buf.length;
    if (total > maxBytes) {
      throw new McpHttpError(413, "payload_too_large", "Request body exceeds size limit.");
    }
    chunks.push(buf);
  }
  const text = Buffer.concat(chunks).toString("utf8").trim();
  if (!text) return undefined;
  return JSON.parse(text);
}

function extractSubpath(req: HttpReqLike, prefixes: readonly string[]): string {
  const rewriteParam = req.query?.__path;
  if (typeof rewriteParam === "string" && rewriteParam.trim()) {
    const normalized = `/${rewriteParam.replace(/^\/+|\/+$/g, "")}`;
    return normalized || "/";
  }
  if (Array.isArray(rewriteParam) && rewriteParam.length > 0) {
    const normalized = `/${rewriteParam.join("/").replace(/^\/+|\/+$/g, "")}`;
    return normalized || "/";
  }

  const rawUrl = req.url ?? "/";
  const pathname = new URL(rawUrl, "http://localhost").pathname.replace(/\/+$/, "") || "/";
  for (const prefix of prefixes) {
    if (pathname === prefix) return "/";
    if (pathname.startsWith(`${prefix}/`)) {
      return pathname.slice(prefix.length) || "/";
    }
  }
  return pathname;
}

export async function handleHealthRequest(req: HttpReqLike, res: HttpResLike): Promise<void> {
  applyMcpCors(res);
  if ((req.method ?? "GET").toUpperCase() === "OPTIONS") {
    sendEmpty(res, 204);
    return;
  }
  sendJson(res, 200, {
    ok: true,
    service: "1wallet-mcp-host",
    firebaseConfigured: isFirebaseConfigured(),
    serverTime: new Date().toISOString(),
  });
}

export async function handleMcpTokensHttp(req: HttpReqLike, res: HttpResLike): Promise<void> {
  applyTokenCors(req, res);
  const method = (req.method ?? "GET").toUpperCase();
  if (method === "OPTIONS") {
    sendEmpty(res, 204);
    return;
  }

  try {
    const { auth: adminAuth, db } = getFirebaseAdmin();
    const tokenStore = new FirestoreTokenStore(db);
    const idToken = extractBearerToken(req.headers.authorization);
    if (!idToken) {
      sendJson(res, 401, {
        error: "authentication_required",
        message: "Missing Firebase Auth ID token.",
      });
      return;
    }

    const decoded = await adminAuth.verifyIdToken(idToken, true);
    if (!allowedUid(decoded.uid)) {
      sendJson(res, 401, { error: "invalid_uid" });
      return;
    }

    const path = extractSubpath(req, ["/api/mcpTokens", "/mcpTokens"]);
    const bodyRaw = method === "GET" || method === "DELETE"
      ? undefined
      : await readJsonBody(req, 32_768);
    const body =
      bodyRaw && typeof bodyRaw === "object" && !Array.isArray(bodyRaw)
        ? (bodyRaw as Record<string, unknown>)
        : {};

    if (method === "GET" && path === "/") {
      const tokens = await tokenStore.listForUser(decoded.uid);
      sendJson(res, 200, {
        tokens,
        maxActiveTokens: MAX_ACTIVE_TOKENS_PER_USER,
        maxTotalTokens: MAX_TOTAL_TOKENS_PER_USER,
      });
      return;
    }

    if (method === "POST" && path === "/") {
      const created = await tokenStore.createForUser(decoded.uid, {
        name: body.name,
        scope: body.scope,
        expiresInDays: body.expiresInDays,
        expiresInMinutes: body.expiresInMinutes,
        expiresAt: body.expiresAt,
      });
      sendJson(res, 201, created);
      return;
    }

    if (method === "POST" && path === "/cleanup") {
      const removed = await tokenStore.cleanupInactiveForUser(decoded.uid);
      sendJson(res, 200, { removed });
      return;
    }

    const revokeMatch = /^\/([^/]+)\/revoke$/.exec(path);
    if (method === "POST" && revokeMatch) {
      const tokenId = decodeURIComponent(revokeMatch[1]);
      const record = await tokenStore.revokeForUser(decoded.uid, tokenId);
      sendJson(res, 200, { record });
      return;
    }

    const itemMatch = /^\/([^/]+)$/.exec(path);
    if (itemMatch) {
      const tokenId = decodeURIComponent(itemMatch[1]);
      if (method === "PATCH") {
        if (body.action !== "revoke") {
          sendJson(res, 400, { error: "invalid_action" });
          return;
        }
        const record = await tokenStore.revokeForUser(decoded.uid, tokenId);
        sendJson(res, 200, { record });
        return;
      }
      if (method === "DELETE") {
        await tokenStore.deleteForUser(decoded.uid, tokenId);
        sendJson(res, 200, { deleted: true, id: tokenId });
        return;
      }
    }

    sendJson(res, 404, { error: "not_found" });
  } catch (error) {
    if (error instanceof McpHttpError) {
      sendJson(res, error.statusCode, {
        error: error.code,
        message: error.message,
        ...(error.details ? { details: error.details } : {}),
      });
      return;
    }
    const code =
      error && typeof error === "object" && "code" in error
        ? String(error.code)
        : "internal_error";
    console.error("mcpTokens request failed:", code);
    sendJson(res, code.startsWith("auth/") ? 401 : 500, {
      error: code.startsWith("auth/") ? "invalid_auth_token" : "mcp_tokens_error",
    });
  }
}

export async function handleMcpHttp(req: HttpReqLike, res: HttpResLike): Promise<void> {
  applyMcpCors(res);
  const method = (req.method ?? "GET").toUpperCase();
  if (method === "OPTIONS") {
    sendEmpty(res, 204);
    return;
  }

  try {
    const { db } = getFirebaseAdmin();
    const tokenStore = new FirestoreTokenStore(db);
    const walletGateway = new FirestoreWalletGateway(db);

    const path = extractSubpath(req, ["/api/mcp", "/mcp"]);
    const isRestRoute = path === "/v1" || path.startsWith("/v1/");
    const requiredScope =
      isRestRoute && ["POST", "PATCH", "PUT", "DELETE"].includes(method)
        ? "write"
        : "read";

    const tokenRecord = await tokenStore.authenticateBearer(
      req.headers.authorization,
      requiredScope,
    );
    enforceTokenRateLimit(tokenRecord.id);

    if (isRestRoute) {
      const parsedUrl = new URL(req.url ?? "/", "http://localhost");
      const query: Record<string, unknown> = {};
      for (const [k, v] of parsedUrl.searchParams.entries()) {
        if (k !== "__path") query[k] = v;
      }
      const body =
        method === "GET" || method === "DELETE"
          ? undefined
          : await readJsonBody(req, 1_048_576);
      const result = await handleRestApiRequest(
        { method, path, query, body },
        walletGateway,
        { token: tokenRecord },
      );
      sendJson(res, result.status, result.body);
      return;
    }

    if (path !== "/") {
      sendJson(res, 404, {
        error: "not_found",
        message: `Unknown path "${path}". Use POST / for MCP Streamable HTTP or /v1/* for REST API.`,
      });
      return;
    }

    if (method === "GET") {
      res.setHeader("Allow", "POST, OPTIONS");
      sendJson(res, 405, {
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
      res.setHeader("Allow", "POST, OPTIONS");
      sendEmpty(res, 405);
      return;
    }

    const payload = await readJsonBody(req, 1_048_576);
    if (Array.isArray(payload)) {
      if (payload.length === 0 || payload.length > 25) {
        sendJson(res, 400, {
          jsonrpc: "2.0",
          id: null,
          error: { code: -32600, message: "Invalid JSON-RPC batch size." },
        });
        return;
      }
      const results = await Promise.all(
        payload.map((item) =>
          handleJsonRpcMessage(item, walletGateway, { token: tokenRecord }),
        ),
      );
      const nonNull = results.filter(
        (item): item is Record<string, unknown> => item !== null,
      );
      if (nonNull.length === 0) {
        sendEmpty(res, 202);
        return;
      }
      sendJson(res, 200, nonNull);
      return;
    }

    const rpcResponse = await handleJsonRpcMessage(
      payload,
      walletGateway,
      { token: tokenRecord },
    );
    if (rpcResponse === null) {
      sendEmpty(res, 202);
      return;
    }
    sendJson(res, 200, rpcResponse);
  } catch (error) {
    if (error instanceof McpHttpError) {
      if (error.statusCode === 429) {
        res.setHeader("Retry-After", "60");
      }
      if (error.statusCode === 401) {
        res.setHeader(
          "WWW-Authenticate",
          `Bearer realm="1wallet-mcp", error="${error.code}", error_description="${error.message.replace(/"/g, "'")}"`,
        );
      }
      sendJson(res, error.statusCode, {
        jsonrpc: "2.0",
        id: null,
        error: {
          code: error.statusCode === 401 ? -32001 : error.statusCode === 403 ? -32003 : -32000,
          message: error.message,
          data: { reason: error.code, ...(error.details ?? {}) },
        },
      });
      return;
    }
    if (error instanceof SyntaxError) {
      sendJson(res, 400, {
        jsonrpc: "2.0",
        id: null,
        error: { code: -32700, message: "Invalid JSON payload." },
      });
      return;
    }
    console.error("MCP request failed:", error instanceof Error ? error.message : "unknown");
    sendJson(res, 500, {
      jsonrpc: "2.0",
      id: null,
      error: { code: -32603, message: "Internal MCP server error." },
    });
  }
}
