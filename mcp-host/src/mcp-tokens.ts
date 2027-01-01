import { createHash, randomBytes, timingSafeEqual } from "node:crypto";

export const MCP_TOKEN_PREFIX = "1w_mcp_";
export const MAX_ACTIVE_TOKENS_PER_USER = 20;
export const MAX_TOTAL_TOKENS_PER_USER = 50;
export const MAX_TOKEN_NAME_LENGTH = 60;
export const MAX_EXPIRY_DAYS = 365;
export const MIN_CUSTOM_EXPIRY_LEAD_MS = 60_000;

export type McpTokenScope = "read" | "write";
export type McpTokenStatus = "active" | "expired" | "revoked";

export interface StoredMcpTokenRecord {
  id: string;
  uid: string;
  name: string;
  tokenHash: string;
  tokenPrefix: string;
  scope: McpTokenScope;
  createdAtMs: number;
  expiresAtMs: number | null;
  revokedAtMs: number | null;
  lastUsedAtMs: number | null;
  usageCount: number;
}

export interface PublicMcpTokenRecord {
  id: string;
  name: string;
  tokenPrefix: string;
  scope: McpTokenScope;
  status: McpTokenStatus;
  createdAt: string;
  expiresAt: string | null;
  revokedAt: string | null;
  lastUsedAt: string | null;
  usageCount: number;
}

export interface GeneratedMcpToken {
  tokenId: string;
  rawToken: string;
  tokenHash: string;
  tokenPrefix: string;
}

export interface ParsedBearerToken {
  tokenId: string;
  rawToken: string;
  tokenHash: string;
}

export interface CreateTokenInput {
  name: unknown;
  scope: unknown;
  expiresInDays?: unknown;
  expiresInMinutes?: unknown;
  expiresAt?: unknown;
}

export interface ValidatedTokenCreation {
  name: string;
  scope: McpTokenScope;
  expiresAtMs: number | null;
}

export class McpHttpError extends Error {
  constructor(
    public readonly statusCode: number,
    public readonly code: string,
    message: string,
    public readonly details?: Record<string, unknown>,
  ) {
    super(message);
    this.name = "McpHttpError";
  }
}

export function sha256Hex(value: string): string {
  return createHash("sha256").update(value, "utf8").digest("hex");
}

export function generateMcpToken(): GeneratedMcpToken {
  const tokenId = randomBytes(12).toString("base64url");
  const secret = randomBytes(32).toString("base64url");
  const rawToken = `${MCP_TOKEN_PREFIX}${tokenId}.${secret}`;
  return {
    tokenId,
    rawToken,
    tokenHash: sha256Hex(rawToken),
    tokenPrefix: `${MCP_TOKEN_PREFIX}${tokenId.slice(0, 6)}...`,
  };
}

export function extractBearerToken(authorizationHeader: unknown): string | null {
  if (typeof authorizationHeader !== "string") return null;
  const match = /^Bearer\s+(.+)$/i.exec(authorizationHeader.trim());
  if (!match) return null;
  const token = match[1].trim();
  return token.length > 0 ? token : null;
}

export function parseMcpToken(rawToken: unknown): ParsedBearerToken | null {
  if (typeof rawToken !== "string") return null;
  const trimmed = rawToken.trim();
  if (!trimmed.startsWith(MCP_TOKEN_PREFIX)) return null;
  const body = trimmed.slice(MCP_TOKEN_PREFIX.length);
  const dotIndex = body.indexOf(".");
  if (dotIndex <= 0 || dotIndex === body.length - 1) return null;
  const tokenId = body.slice(0, dotIndex);
  const secret = body.slice(dotIndex + 1);
  if (!/^[A-Za-z0-9_-]{8,32}$/.test(tokenId)) return null;
  if (!/^[A-Za-z0-9_-]{24,128}$/.test(secret)) return null;
  return {
    tokenId,
    rawToken: trimmed,
    tokenHash: sha256Hex(trimmed),
  };
}

export function verifyTokenHash(presentedHash: string, storedHash: string): boolean {
  if (!/^[0-9a-f]{64}$/i.test(presentedHash) || !/^[0-9a-f]{64}$/i.test(storedHash)) {
    return false;
  }
  const left = Buffer.from(presentedHash.toLowerCase(), "utf8");
  const right = Buffer.from(storedHash.toLowerCase(), "utf8");
  return left.length === right.length && timingSafeEqual(left, right);
}

export function computeTokenStatus(
  record: Pick<StoredMcpTokenRecord, "expiresAtMs" | "revokedAtMs">,
  nowMs: number = Date.now(),
): McpTokenStatus {
  if (record.revokedAtMs != null) return "revoked";
  if (record.expiresAtMs != null && nowMs >= record.expiresAtMs) return "expired";
  return "active";
}

export function toPublicTokenRecord(
  record: StoredMcpTokenRecord,
  nowMs: number = Date.now(),
): PublicMcpTokenRecord {
  return {
    id: record.id,
    name: record.name,
    tokenPrefix: record.tokenPrefix,
    scope: record.scope,
    status: computeTokenStatus(record, nowMs),
    createdAt: new Date(record.createdAtMs).toISOString(),
    expiresAt: record.expiresAtMs != null ? new Date(record.expiresAtMs).toISOString() : null,
    revokedAt: record.revokedAtMs != null ? new Date(record.revokedAtMs).toISOString() : null,
    lastUsedAt: record.lastUsedAtMs != null ? new Date(record.lastUsedAtMs).toISOString() : null,
    usageCount: record.usageCount,
  };
}

export function validateTokenCreation(
  input: CreateTokenInput,
  nowMs: number = Date.now(),
  existingRecords: readonly StoredMcpTokenRecord[] = [],
): ValidatedTokenCreation {
  const activeCount = existingRecords.filter(
    (item) => computeTokenStatus(item, nowMs) === "active",
  ).length;
  if (activeCount >= MAX_ACTIVE_TOKENS_PER_USER) {
    throw new McpHttpError(
      400,
      "token_limit_reached",
      `You can have at most ${MAX_ACTIVE_TOKENS_PER_USER} active MCP tokens. Revoke or delete unused tokens first.`,
    );
  }
  if (existingRecords.length >= MAX_TOTAL_TOKENS_PER_USER) {
    throw new McpHttpError(
      400,
      "total_token_limit_reached",
      `Maximum stored token history (${MAX_TOTAL_TOKENS_PER_USER}) reached. Delete old expired or revoked tokens first.`,
    );
  }

  if (typeof input.name !== "string") {
    throw new McpHttpError(400, "invalid_name", "Token name is required.");
  }
  const name = input.name.replace(/\s+/g, " ").trim();
  if (name.length < 1 || name.length > MAX_TOKEN_NAME_LENGTH) {
    throw new McpHttpError(
      400,
      "invalid_name",
      `Token name must be between 1 and ${MAX_TOKEN_NAME_LENGTH} characters.`,
    );
  }

  if (input.scope !== "read" && input.scope !== "write") {
    throw new McpHttpError(
      400,
      "invalid_scope",
      'Token scope must be either "read" or "write".',
    );
  }
  const scope: McpTokenScope = input.scope;

  const expiresAtMs = resolveExpiryTimestamp(input, nowMs);
  return { name, scope, expiresAtMs };
}

function resolveExpiryTimestamp(input: CreateTokenInput, nowMs: number): number | null {
  const maxExpiryMs = nowMs + MAX_EXPIRY_DAYS * 86_400_000;

  if (input.expiresAt !== undefined && input.expiresAt !== null && input.expiresAt !== "") {
    if (typeof input.expiresAt !== "string") {
      throw new McpHttpError(400, "invalid_expiry", "expiresAt must be an ISO-8601 timestamp string.");
    }
    const parsed = Date.parse(input.expiresAt);
    if (!Number.isFinite(parsed)) {
      throw new McpHttpError(400, "invalid_expiry", "expiresAt must be a valid ISO-8601 date string.");
    }
    if (parsed < nowMs + MIN_CUSTOM_EXPIRY_LEAD_MS) {
      throw new McpHttpError(
        400,
        "expiry_in_past",
        "Expiry timestamp must be at least 1 minute in the future.",
      );
    }
    if (parsed > maxExpiryMs) {
      throw new McpHttpError(
        400,
        "expiry_too_far",
        `Expiry cannot exceed ${MAX_EXPIRY_DAYS} days from creation.`,
      );
    }
    return parsed;
  }

  if (input.expiresInMinutes !== undefined && input.expiresInMinutes !== null) {
    const minutes = typeof input.expiresInMinutes === "number" ? input.expiresInMinutes : NaN;
    if (!Number.isFinite(minutes) || minutes < 1 || minutes > MAX_EXPIRY_DAYS * 1440) {
      throw new McpHttpError(
        400,
        "invalid_expiry",
        `expiresInMinutes must be between 1 and ${MAX_EXPIRY_DAYS * 1440}.`,
      );
    }
    return nowMs + Math.round(minutes * 60_000);
  }

  if (input.expiresInDays !== undefined && input.expiresInDays !== null) {
    const days = typeof input.expiresInDays === "number" ? input.expiresInDays : NaN;
    if (!Number.isInteger(days) || days <= 0 || days > MAX_EXPIRY_DAYS) {
      throw new McpHttpError(
        400,
        "invalid_expiry",
        `expiresInDays must be an integer between 1 and ${MAX_EXPIRY_DAYS} days, or null for no expiry.`,
      );
    }
    return nowMs + days * 86_400_000;
  }

  // Explicit `null` (never expires) or omitted -> null means no expiry.
  return null;
}

export interface AccessEvaluationOptions {
  deletionInProgress: boolean;
  requiredScope: McpTokenScope;
  nowMs?: number;
}

export function assertTokenAccess(
  record: StoredMcpTokenRecord | null,
  presentedHash: string,
  options: AccessEvaluationOptions,
): StoredMcpTokenRecord {
  const nowMs = options.nowMs ?? Date.now();
  if (!record || !verifyTokenHash(presentedHash, record.tokenHash)) {
    throw new McpHttpError(401, "invalid_token", "Invalid or unrecognized MCP API token.");
  }
  if (record.revokedAtMs != null) {
    throw new McpHttpError(
      401,
      "token_revoked",
      "This MCP API token has been revoked. Create a new token in 1Wallet Settings -> MCP server.",
      { revokedAt: new Date(record.revokedAtMs).toISOString() },
    );
  }
  if (record.expiresAtMs != null && nowMs >= record.expiresAtMs) {
    throw new McpHttpError(
      401,
      "token_expired",
      `This MCP API token expired at ${new Date(record.expiresAtMs).toISOString()}. Generate a new token in 1Wallet Settings -> MCP server.`,
      { expiresAt: new Date(record.expiresAtMs).toISOString() },
    );
  }
  if (options.deletionInProgress) {
    throw new McpHttpError(
      403,
      "account_deletion_in_progress",
      "Wallet access is disabled while account deletion is in progress.",
    );
  }
  if (options.requiredScope === "write" && record.scope !== "write") {
    throw new McpHttpError(
      403,
      "insufficient_scope",
      'This token has "read" access only. Generate a token with "Read & write" access in 1Wallet Settings -> MCP server to modify wallet data.',
      { tokenScope: record.scope, requiredScope: "write" },
    );
  }
  return record;
}

export function decodeSafePathId(raw: string, field = "id"): string {
  let decoded: string;
  try {
    decoded = decodeURIComponent(raw);
  } catch {
    throw new McpHttpError(
      400,
      "invalid_path_param",
      `Malformed URL-encoded ${field}.`,
    );
  }
  if (
    !decoded ||
    decoded.includes("/") ||
    decoded.includes("\\") ||
    decoded.includes("..") ||
    decoded.includes("\0")
  ) {
    throw new McpHttpError(
      400,
      "invalid_path_param",
      `Invalid ${field} path segment.`,
    );
  }
  return decoded;
}

export function extractClientIp(req: {
  ip?: unknown;
  headers?: Record<string, string | string[] | undefined>;
  socket?: { remoteAddress?: string };
}): string {
  const clean = (value: unknown): string | null => {
    if (typeof value !== "string") return null;
    const trimmed = value.replace(/[\r\n]/g, "").trim();
    return trimmed ? trimmed.slice(0, 64) : null;
  };
  const forwarded = req.headers?.["x-forwarded-for"];
  const lastForwarded =
    typeof forwarded === "string"
      ? forwarded
          .split(",")
          .map((part) => part.trim())
          .filter(Boolean)
          .pop()
      : undefined;
  return (
    clean(req.ip) ??
    clean(lastForwarded) ??
    clean(req.socket?.remoteAddress) ??
    "unknown"
  );
}

interface RateBucketEntry {
  ts: number;
  weight: number;
}

export interface RateLimiterOptions {
  windowMs: number;
  maxRequests: number;
  maxBuckets?: number;
  errorMessage?: string;
}

export class SlidingWindowRateLimiter {
  private readonly windowMs: number;
  private readonly maxRequests: number;
  private readonly maxBuckets: number;
  private readonly errorMessage: string;
  private readonly buckets = new Map<string, RateBucketEntry[]>();

  constructor(options: RateLimiterOptions) {
    this.windowMs = options.windowMs;
    this.maxRequests = options.maxRequests;
    this.maxBuckets = options.maxBuckets ?? 5000;
    this.errorMessage =
      options.errorMessage ??
      `Rate limit exceeded (${options.maxRequests} requests per ${Math.round(options.windowMs / 1000)}s). Please slow down and retry.`;
  }

  consume(key: string, cost = 1, nowMs = Date.now()): void {
    const safeCost = Math.max(1, Math.trunc(cost));
    const cutoff = nowMs - this.windowMs;
    const existing = this.buckets.get(key);
    const active = existing ? existing.filter((e) => e.ts > cutoff) : [];
    const currentTotal = active.reduce((sum, e) => sum + e.weight, 0);

    if (currentTotal + safeCost > this.maxRequests) {
      if (active.length > 0) {
        this.buckets.set(key, active);
      } else {
        this.buckets.delete(key);
      }
      throw new McpHttpError(429, "rate_limited", this.errorMessage);
    }

    if (!this.buckets.has(key) && this.buckets.size >= this.maxBuckets) {
      for (const [bucketKey, list] of this.buckets.entries()) {
        if (list.length === 0 || list[list.length - 1].ts <= cutoff) {
          this.buckets.delete(bucketKey);
        }
      }
      // Evict the oldest keys that still have headroom. A key at its limit is
      // never evicted, or flooding the map with new keys would unblock it; if
      // every key is blocked the map may briefly exceed maxBuckets.
      for (const [bucketKey, list] of this.buckets.entries()) {
        if (this.buckets.size < this.maxBuckets) break;
        const weight = list.reduce((sum, e) => (e.ts > cutoff ? sum + e.weight : sum), 0);
        if (weight < this.maxRequests) {
          this.buckets.delete(bucketKey);
        }
      }
    }

    active.push({ ts: nowMs, weight: safeCost });
    this.buckets.set(key, active);
  }

  get bucketCount(): number {
    return this.buckets.size;
  }

  clear(): void {
    this.buckets.clear();
  }
}
