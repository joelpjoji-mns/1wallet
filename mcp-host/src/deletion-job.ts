import { createHash, timingSafeEqual } from "node:crypto";

export function receiptHash(receipt: unknown): string {
  if (typeof receipt !== "string" || !/^[A-Za-z0-9_-]{43}$/.test(receipt)) {
    throw new Error("invalid-receipt");
  }
  return createHash("sha256").update(receipt).digest("hex");
}

export function sameReceipt(a: string, b: string): boolean {
  return a.length === b.length && timingSafeEqual(Buffer.from(a), Buffer.from(b));
}

export type DeletionStage = "queued" | "firestore" | "auth" | "complete" | "failed";
export function canClaimDeletion(status: unknown, leaseUntil: number, now: number): boolean {
  if (status === "complete") return false;
  if (!["queued", "firestore", "auth", "failed"].includes(String(status))) {
    throw new Error("invalid-job-stage");
  }
  if (leaseUntil > now) throw new Error("job-already-running");
  return true;
}
export interface DeletionEffects {
  removeWallet(): Promise<void>;
  removeAuth(): Promise<void>;
  stage(value: DeletionStage): Promise<void>;
}

/** Completed jobs are removed by the Firestore TTL policy on accountDeletionJobs.expireAt. */
export const COMPLETED_DELETION_JOB_TTL_MS = 30 * 24 * 60 * 60 * 1000;
export function completedJobExpiryMillis(now: number): number {
  return now + COMPLETED_DELETION_JOB_TTL_MS;
}

/** A missing or non-numeric auth_time is never treated as a recent sign-in. */
export function isRecentAuthentication(authTime: unknown, nowMs: number, maxAgeSeconds = 300): boolean {
  if (typeof authTime !== "number" || !Number.isFinite(authTime) || authTime <= 0) return false;
  return nowMs / 1000 - authTime <= maxAgeSeconds;
}

export interface LeaseSnapshotLike { get(field: string): unknown; }
export interface LeaseTransactionLike<Ref> {
  get(ref: Ref): Promise<LeaseSnapshotLike>;
  update(ref: Ref, data: Record<string, unknown>): unknown;
}

/** Applies `fields` only while `lease` still owns the job; returns whether it did. */
export async function releaseOwnedLease<Ref>(
  runTransaction: (fn: (transaction: LeaseTransactionLike<Ref>) => Promise<boolean>) => Promise<boolean>,
  ref: Ref,
  lease: string,
  fields: Record<string, unknown>,
): Promise<boolean> {
  return runTransaction(async (transaction) => {
    const snap = await transaction.get(ref);
    if (snap.get("lease") !== lease) return false;
    transaction.update(ref, fields);
    return true;
  });
}

export async function executeDeletion(effects: DeletionEffects): Promise<void> {
  await effects.stage("firestore");
  await effects.removeWallet();
  await effects.stage("auth");
  await effects.removeAuth();
  await effects.stage("complete");
}

/** A complete deletion job whose `expireAt` has passed may be purged; anything else is kept. */
export function isPurgeableDeletionJob(status: unknown, expireAt: unknown, nowMs: number): boolean {
  const toMillis = (expireAt as { toMillis?: unknown } | null | undefined)?.toMillis;
  const millis = typeof toMillis === "function" ? Number(toMillis.call(expireAt)) : Number.NaN;
  return status === "complete" && Number.isFinite(millis) && millis <= nowMs;
}

export interface ExpiredDeletionJobCandidate<Ref> {
  id: string;
  ref: Ref;
  get(field: string): unknown;
}

export interface DeletionJobPurgeStore<Ref> {
  /** Up to `limit` jobs with `expireAt <= nowMs` (single-field range; no composite index). */
  listExpired(nowMs: number, limit: number): Promise<ExpiredDeletionJobCandidate<Ref>[]>;
  /** The subset of `uids` that still have a Firebase Auth account. */
  existingAuthUids(uids: string[]): Promise<Set<string>>;
  /** Transactionally deletes `ref` only if it is still complete and expired. */
  deleteIfPurgeable(ref: Ref, nowMs: number): Promise<boolean>;
}

/**
 * Deletes completed, expired deletion tombstones in small bounded batches.
 * Pending/in-progress/failed jobs are never touched, and a tombstone whose
 * Auth user still exists is kept so Firestore writes are never reopened.
 */
export async function purgeExpiredDeletionJobs<Ref>(
  store: DeletionJobPurgeStore<Ref>,
  nowMs: number,
  { limit = 50, batchSize = 10 }: { limit?: number; batchSize?: number } = {},
): Promise<{ scanned: number; deleted: number; kept: number }> {
  const listed = await store.listExpired(nowMs, Math.max(1, Math.min(limit, 200)));
  const candidates = listed.filter((job) =>
    isPurgeableDeletionJob(job.get("status"), job.get("expireAt"), nowMs),
  );
  const size = Math.max(1, Math.min(batchSize, 100));
  let deleted = 0;
  for (let i = 0; i < candidates.length; i += size) {
    const chunk = candidates.slice(i, i + size);
    const alive = await store.existingAuthUids(chunk.map((job) => job.id));
    const results = await Promise.all(
      chunk.map((job) => (alive.has(job.id) ? false : store.deleteIfPurgeable(job.ref, nowMs))),
    );
    deleted += results.filter(Boolean).length;
  }
  return { scanned: listed.length, deleted, kept: listed.length - deleted };
}