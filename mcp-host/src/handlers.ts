import type { IncomingMessage, ServerResponse } from "node:http";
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
import { getFirebaseAdmin, isFirebaseConfigured } from "./firebase-app.js";

const DEFAULT_ALLOWED_ORIGINS = [
  "https://wallet-1a5af.web.app",
  "https://wallet-1a5af.firebaseapp.com",
];

const DANGEROUS_KEYS = new Set(["__proto__", "constructor", "prototype"]);

// Best-effort sliding-window limiters per runtime instance (bounded memory).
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

export function resetRateLimitersForTest(): void {
  tokenRateLimiter.clear();
  ipRateLimiter.clear();
}

export function enforceTokenRateLimitForTest(tokenId: string, cost = 1, nowMs = Date.now()): void {
  tokenRateLimiter.consume(tokenId, cost, nowMs);
}

export interface HttpReqLike extends IncomingMessage {
  body?: unknown;
  query?: Record<string, string | string[] | undefined>;
  ip?: string;
}

export interface HttpResLike extends ServerResponse {
  status?: (code: number) => HttpResLike;
  json?: (payload: unknown) => void;
}

const allowedUid = (uid: unknown): uid is string =>
  typeof uid === "string" &&
  uid.length > 0 &&
  uid.length <= 128 &&
  !uid.includes("/") &&
  !uid.includes("\\") &&
  !uid.includes("..") &&
  !uid.includes("\0");

export function applySecurityHeaders(res: HttpResLike): void {
  res.setHeader("Cache-Control", "no-store");
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("X-Frame-Options", "DENY");
  res.setHeader("Referrer-Policy", "no-referrer");
}

function sendJson(res: HttpResLike, statusCode: number, payload: unknown): void {
  res.statusCode = statusCode;
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.end(JSON.stringify(payload));
}

function sendEmpty(res: HttpResLike, statusCode: number): void {
  res.statusCode = statusCode;
  res.end();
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

function setWwwAuthenticate(res: HttpResLike, error: McpHttpError): void {
  const safeCode = error.code.replace(/[\r\n"]/g, "");
  const safeDescription = error.message.replace(/[\r\n]+/g, " ").replace(/"/g, "'");
  res.setHeader(
    "WWW-Authenticate",
    `Bearer realm="1wallet-mcp", error="${safeCode}", error_description="${safeDescription}"`,
  );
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

export async function readJsonBody(req: HttpReqLike, maxBytes: number): Promise<unknown> {
  if (req.body !== undefined) {
    if (Buffer.isBuffer(req.body) || req.body instanceof Uint8Array) {
      const buf = Buffer.isBuffer(req.body) ? req.body : Buffer.from(req.body);
      if (buf.byteLength > maxBytes) {
        throw new McpHttpError(413, "payload_too_large", "Request body exceeds size limit.");
      }
      const text = buf.toString("utf8").trim();
      return text ? JSON.parse(text) : undefined;
    }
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
  applySecurityHeaders(res);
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
  applySecurityHeaders(res);
  applyTokenCors(req, res);
  const method = (req.method ?? "GET").toUpperCase();
  if (method === "OPTIONS") {
    sendEmpty(res, 204);
    return;
  }

  try {
    ipRateLimiter.consume(`tokens-ip:${extractClientIp(req)}`, 1);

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
      const requestedScope = body.scope === "write" ? "write" : "read";
      const hasExplicitExpiry =
        (typeof body.expiresAt === "string" && body.expiresAt.length > 0) ||
        typeof body.expiresInDays === "number" ||
        typeof body.expiresInMinutes === "number";
      if (requestedScope === "write" || !hasExplicitExpiry) {
        const authTimeSec = typeof decoded.auth_time === "number" ? decoded.auth_time : 0;
        const ageSec = Math.floor(Date.now() / 1000) - authTimeSec;
        if (!authTimeSec || ageSec > 900) {
          sendJson(res, 401, {
            error: "recent_auth_required",
            message: "Sign in again within the last 15 minutes to create write or non-expiring tokens.",
          });
          return;
        }
      }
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
      const tokenId = decodeSafePathId(revokeMatch[1], "tokenId");
      const record = await tokenStore.revokeForUser(decoded.uid, tokenId);
      sendJson(res, 200, { record });
      return;
    }

    const itemMatch = /^\/([^/]+)$/.exec(path);
    if (itemMatch) {
      const tokenId = decodeSafePathId(itemMatch[1], "tokenId");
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
      if (error.statusCode === 429) {
        res.setHeader("Retry-After", "60");
      }
      sendJson(res, error.statusCode, {
        error: error.code,
        message: error.message,
        ...(error.details ? { details: error.details } : {}),
      });
      return;
    }
    if (error instanceof SyntaxError) {
      sendJson(res, 400, {
        error: "invalid_json",
        message: "Invalid JSON payload.",
      });
      return;
    }
    const code = safeErrorCode(error);
    console.error("mcpTokens request failed:", code);
    sendJson(res, code.startsWith("auth/") ? 401 : 500, {
      error: code.startsWith("auth/") ? "invalid_auth_token" : "mcp_tokens_error",
    });
  }
}

export async function handleMcpHttp(req: HttpReqLike, res: HttpResLike): Promise<void> {
  applySecurityHeaders(res);
  applyMcpCors(res);
  const method = (req.method ?? "GET").toUpperCase();
  if (method === "OPTIONS") {
    sendEmpty(res, 204);
    return;
  }

  try {
    const clientIp = extractClientIp(req);
    ipRateLimiter.consume(`mcp-ip:${clientIp}`, 1);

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
    tokenRateLimiter.consume(tokenRecord.id, 1);

    if (isRestRoute) {
      const parsedUrl = new URL(req.url ?? "/", "http://localhost");
      const query: Record<string, unknown> = {};
      for (const [k, v] of parsedUrl.searchParams.entries()) {
        if (k === "__path" || DANGEROUS_KEYS.has(k)) continue;
        query[k] = v;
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
      if (payload.length > 1) {
        ipRateLimiter.consume(`mcp-ip:${clientIp}`, payload.length - 1);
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
        setWwwAuthenticate(res, error);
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
    console.error("MCP request failed:", safeErrorCode(error));
    sendJson(res, 500, {
      jsonrpc: "2.0",
      id: null,
      error: { code: -32603, message: "Internal MCP server error." },
    });
  }
}
