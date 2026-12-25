import { FieldValue, Firestore, Timestamp } from "firebase-admin/firestore";
import {
  McpHttpError,
  type McpTokenScope,
  type StoredMcpTokenRecord,
  assertTokenAccess,
  extractBearerToken,
  generateMcpToken,
  parseMcpToken,
  toPublicTokenRecord,
  validateTokenCreation,
  type CreateTokenInput,
  type PublicMcpTokenRecord,
} from "./mcp-tokens.js";
import type { WalletGateway, WalletReadResult } from "./mcp-server.js";
import {
  type CloudMeta,
  type LedgerSnapshot,
  MCP_DEVICE_ID,
  MAX_CLOUD_REVISION,
  WalletSyncConflictError,
  WalletValidationError,
  assertFitsInOneCommit,
  buildSanitizedUserDocument,
  decodeChunkedSnapshot,
  decodeSnapshot,
  encodeChunkedSnapshot,
  hasWriteConflict,
  isVersionStable,
  nextCloudRevision,
  timestampToMicros,
} from "./wallet-snapshot.js";

const MAX_READ_STABILITY_ATTEMPTS = 3;
const MAX_WRITE_CONFLICT_RETRIES = 3;
const DELETE_BATCH_SIZE = 450;

export function computeStaleChunkIds(
  meta: Pick<CloudMeta, "chunkCount" | "existingChunkIds">,
  newChunkCount: number,
): string[] {
  if (meta.existingChunkIds !== undefined) {
    const stale = new Set<string>();
    for (const id of meta.existingChunkIds) {
      const m = /^chunk_(\d+)$/.exec(id);
      if (!m) continue;
      const idx = Number(m[1]);
      if (!Number.isSafeInteger(idx) || idx >= newChunkCount || id !== `chunk_${idx}`) {
        stale.add(id);
      }
    }
    return Array.from(stale);
  }
  const stale: string[] = [];
  for (let i = newChunkCount; i < meta.chunkCount; i++) {
    stale.push(`chunk_${i}`);
  }
  return stale;
}

function assertValidTokenId(tokenId: string): void {
  if (
    !tokenId ||
    tokenId.includes("/") ||
    tokenId.includes("\\") ||
    tokenId.includes("..") ||
    tokenId.includes("\0")
  ) {
    throw new McpHttpError(400, "invalid_path_param", "Invalid tokenId path segment.");
  }
}

function toStoredTokenRecord(
  id: string,
  data: Record<string, unknown>,
): StoredMcpTokenRecord {
  const tsToMs = (val: unknown): number | null => {
    if (val instanceof Timestamp) return val.toMillis();
    if (val && typeof val === "object" && typeof (val as { toMillis?: unknown }).toMillis === "function") {
      return (val as { toMillis: () => number }).toMillis();
    }
    return null;
  };
  return {
    id,
    uid: typeof data.uid === "string" ? data.uid : "",
    name: typeof data.name === "string" ? data.name : "MCP Token",
    tokenHash: typeof data.tokenHash === "string" ? data.tokenHash : "",
    tokenPrefix: typeof data.tokenPrefix === "string" ? data.tokenPrefix : "1w_mcp_...",
    scope: data.scope === "write" ? "write" : "read",
    createdAtMs: tsToMs(data.createdAt) ?? 0,
    expiresAtMs: tsToMs(data.expiresAt),
    revokedAtMs: tsToMs(data.revokedAt),
    lastUsedAtMs: tsToMs(data.lastUsedAt),
    usageCount: typeof data.usageCount === "number" ? data.usageCount : 0,
  };
}

function cloudMetaFromUserDoc(
  data: Record<string, unknown> | undefined,
  chunkCount: number,
  existingChunkIds?: string[],
): CloudMeta {
  const updatedAtRaw = data?.updatedAt;
  const updatedAtToken =
    updatedAtRaw && typeof updatedAtRaw === "object"
      ? timestampToMicros(
          updatedAtRaw as { seconds: number; nanoseconds: number },
        )
      : null;
  const cloudRevision =
    typeof data?.cloudRevision === "number" &&
    Number.isInteger(data.cloudRevision) &&
    data.cloudRevision >= 0 &&
    data.cloudRevision <= MAX_CLOUD_REVISION
      ? data.cloudRevision
      : null;
  const lastWriterDeviceId =
    typeof data?.lastWriterDeviceId === "string" ? data.lastWriterDeviceId : null;
  return {
    updatedAtToken,
    lastWriterDeviceId,
    cloudRevision,
    chunkCount,
    ...(existingChunkIds !== undefined ? { existingChunkIds } : {}),
  };
}

export class FirestoreTokenStore {
  constructor(private readonly db: Firestore) {}

  private collection() {
    return this.db.collection("mcpTokens");
  }

  async hasDeletionTombstone(uid: string): Promise<boolean> {
    const snap = await this.db.collection("accountDeletionJobs").doc(uid).get();
    return snap.exists;
  }

  async listForUser(uid: string, nowMs = Date.now()): Promise<PublicMcpTokenRecord[]> {
    const snap = await this.collection().where("uid", "==", uid).get();
    const records = snap.docs
      .map((d) => toStoredTokenRecord(d.id, d.data()))
      .sort((a, b) => b.createdAtMs - a.createdAtMs);
    return records.map((r) => toPublicTokenRecord(r, nowMs));
  }

  async createForUser(
    uid: string,
    input: CreateTokenInput,
    nowMs = Date.now(),
  ): Promise<{ token: string; record: PublicMcpTokenRecord }> {
    const generated = generateMcpToken();
    const tombstoneRef = this.db.collection("accountDeletionJobs").doc(uid);
    const userTokensQuery = this.collection().where("uid", "==", uid);
    const tokenRef = this.collection().doc(generated.tokenId);

    const stored = await this.db.runTransaction(async (tx) => {
      const tombstoneSnap = await tx.get(tombstoneRef);
      if (tombstoneSnap.exists) {
        throw new McpHttpError(
          403,
          "account_deletion_in_progress",
          "Cannot create MCP tokens while account deletion is in progress.",
        );
      }

      const existingSnap = await tx.get(userTokensQuery);
      const existingRecords = existingSnap.docs.map((d) =>
        toStoredTokenRecord(d.id, d.data()),
      );
      const validated = validateTokenCreation(input, nowMs, existingRecords);

      const docPayload = {
        uid,
        name: validated.name,
        tokenHash: generated.tokenHash,
        tokenPrefix: generated.tokenPrefix,
        scope: validated.scope,
        createdAt: Timestamp.fromMillis(nowMs),
        expiresAt:
          validated.expiresAtMs != null
            ? Timestamp.fromMillis(validated.expiresAtMs)
            : null,
        revokedAt: null,
        lastUsedAt: null,
        usageCount: 0,
      };

      tx.create(tokenRef, docPayload);

      return {
        id: generated.tokenId,
        uid,
        name: validated.name,
        tokenHash: generated.tokenHash,
        tokenPrefix: generated.tokenPrefix,
        scope: validated.scope,
        createdAtMs: nowMs,
        expiresAtMs: validated.expiresAtMs,
        revokedAtMs: null,
        lastUsedAtMs: null,
        usageCount: 0,
      } satisfies StoredMcpTokenRecord;
    });

    return {
      token: generated.rawToken,
      record: toPublicTokenRecord(stored, nowMs),
    };
  }

  async revokeForUser(
    uid: string,
    tokenId: string,
    nowMs = Date.now(),
  ): Promise<PublicMcpTokenRecord> {
    assertValidTokenId(tokenId);
    const ref = this.collection().doc(tokenId);
    const snap = await ref.get();
    if (!snap.exists || snap.get("uid") !== uid) {
      throw new McpHttpError(404, "token_not_found", "MCP token not found.");
    }
    const current = toStoredTokenRecord(snap.id, snap.data() ?? {});
    if (current.revokedAtMs == null) {
      await ref.update({ revokedAt: Timestamp.fromMillis(nowMs) });
      current.revokedAtMs = nowMs;
    }
    return toPublicTokenRecord(current, nowMs);
  }

  async deleteForUser(uid: string, tokenId: string): Promise<void> {
    assertValidTokenId(tokenId);
    const ref = this.collection().doc(tokenId);
    const snap = await ref.get();
    if (!snap.exists || snap.get("uid") !== uid) {
      throw new McpHttpError(404, "token_not_found", "MCP token not found.");
    }
    await ref.delete();
  }

  async cleanupInactiveForUser(uid: string, nowMs = Date.now()): Promise<number> {
    const snap = await this.collection().where("uid", "==", uid).get();
    const toDelete = snap.docs
      .filter((doc) => {
        const record = toStoredTokenRecord(doc.id, doc.data());
        const expired = record.expiresAtMs != null && nowMs >= record.expiresAtMs;
        return record.revokedAtMs != null || expired;
      })
      .map((doc) => doc.ref);
    for (let i = 0; i < toDelete.length; i += DELETE_BATCH_SIZE) {
      const batch = this.db.batch();
      for (const ref of toDelete.slice(i, i + DELETE_BATCH_SIZE)) {
        batch.delete(ref);
      }
      await batch.commit();
    }
    return toDelete.length;
  }

  async deleteAllForUser(uid: string): Promise<void> {
    const snap = await this.collection().where("uid", "==", uid).get();
    if (snap.empty) return;
    for (let i = 0; i < snap.docs.length; i += DELETE_BATCH_SIZE) {
      const batch = this.db.batch();
      for (const doc of snap.docs.slice(i, i + DELETE_BATCH_SIZE)) {
        batch.delete(doc.ref);
      }
      await batch.commit();
    }
  }

  async authenticateBearer(
    authorizationHeader: unknown,
    requiredScope: McpTokenScope,
    nowMs = Date.now(),
  ): Promise<StoredMcpTokenRecord> {
    const raw = extractBearerToken(authorizationHeader);
    if (!raw) {
      throw new McpHttpError(
        401,
        "missing_token",
        "Missing Authorization: Bearer <token> header.",
      );
    }
    const parsed = parseMcpToken(raw);
    if (!parsed) {
      throw new McpHttpError(
        401,
        "invalid_token",
        "Malformed MCP API token. Expected format starting with 1w_mcp_.",
      );
    }

    const docRef = this.collection().doc(parsed.tokenId);
    const docSnap = await docRef.get();
    const record = docSnap.exists
      ? toStoredTokenRecord(docSnap.id, docSnap.data() ?? {})
      : null;

    const deletionInProgress = record
      ? await this.hasDeletionTombstone(record.uid)
      : false;

    const authenticated = assertTokenAccess(record, parsed.tokenHash, {
      deletionInProgress,
      requiredScope,
      nowMs,
    });

    // Await best-effort usage telemetry (non-fatal) so serverless runtimes do not drop it.
    await docRef
      .update({
        lastUsedAt: Timestamp.fromMillis(nowMs),
        usageCount: FieldValue.increment(1),
      })
      .catch(() => undefined);

    return authenticated;
  }
}

export class FirestoreWalletGateway implements WalletGateway {
  constructor(private readonly db: Firestore) {}

  private userRef(uid: string) {
    return this.db.collection("users").doc(uid);
  }

  private backupsCollection(uid: string) {
    return this.userRef(uid).collection("wallet_backups");
  }

  async readWallet(uid: string): Promise<WalletReadResult> {
    for (let attempt = 0; attempt < MAX_READ_STABILITY_ATTEMPTS; attempt++) {
      const beforeDoc = await this.userRef(uid).get();
      const beforeMeta = cloudMetaFromUserDoc(beforeDoc.data(), 0);

      const chunksSnap = await this.backupsCollection(uid).orderBy("index").get();
      let snapshot: LedgerSnapshot | null = null;
      let hasCloudBackup = false;
      const existingChunkIds: string[] = [];

      if (!chunksSnap.empty) {
        const parts: Uint8Array[] = [];
        for (let expectedIndex = 0; expectedIndex < chunksSnap.docs.length; expectedIndex++) {
          const chunkDoc = chunksSnap.docs[expectedIndex];
          if (/^chunk_\d+$/.test(chunkDoc.id)) {
            existingChunkIds.push(chunkDoc.id);
          }
          const idx = chunkDoc.get("index");
          const raw = chunkDoc.get("data");
          let bytes: Uint8Array | null = null;
          if (raw instanceof Uint8Array || Buffer.isBuffer(raw)) {
            bytes = raw;
          } else if (
            raw &&
            typeof raw === "object" &&
            typeof (raw as { toUint8Array?: unknown }).toUint8Array === "function"
          ) {
            bytes = (raw as { toUint8Array: () => Uint8Array }).toUint8Array();
          }
          if (
            typeof idx !== "number" ||
            !Number.isInteger(idx) ||
            idx !== expectedIndex ||
            !bytes ||
            bytes.byteLength === 0
          ) {
            throw new WalletValidationError(
              "corrupt_backup_chunks",
              `Cloud backup chunk sequence is corrupt or incomplete at index ${expectedIndex} (doc ${chunkDoc.id}).`,
            );
          }
          parts.push(bytes);
        }
        snapshot = decodeChunkedSnapshot(parts);
        hasCloudBackup = true;
      } else {
        const legacy = await this.readLegacyWallet(uid);
        if (legacy) {
          snapshot = legacy;
          hasCloudBackup = true;
        }
      }

      const afterDoc = await this.userRef(uid).get();
      const afterMeta = cloudMetaFromUserDoc(
        afterDoc.data(),
        chunksSnap.size,
        existingChunkIds,
      );
      if (isVersionStable(beforeMeta, afterMeta)) {
        return {
          hasCloudBackup,
          snapshot,
          meta: afterMeta,
        };
      }
    }

    throw new WalletValidationError(
      "wallet_unstable",
      "Wallet cloud state kept changing while reading. Please retry shortly.",
    );
  }

  private async readLegacyWallet(uid: string): Promise<LedgerSnapshot | null> {
    const userRef = this.userRef(uid);
    const [accountsSnap, categoriesSnap, transactionsSnap, captureSnap, importSnap, prefsSnap] =
      await Promise.all([
        userRef.collection("accounts").get(),
        userRef.collection("categories").get(),
        userRef.collection("transactions").get(),
        userRef.collection("captureCandidates").get(),
        userRef.collection("importBatches").get(),
        userRef.collection("metadata").doc("preferences").get(),
      ]);

    if (
      accountsSnap.empty &&
      categoriesSnap.empty &&
      transactionsSnap.empty &&
      !prefsSnap.exists
    ) {
      return null;
    }

    return decodeSnapshot({
      preferences: prefsSnap.exists ? prefsSnap.data() : undefined,
      accounts: accountsSnap.docs.map((d) => ({ ...d.data(), id: d.id })),
      categories: categoriesSnap.docs.map((d) => ({ ...d.data(), id: d.id })),
      transactions: transactionsSnap.docs.map((d) => ({ ...d.data(), id: d.id })),
      captureCandidates: captureSnap.docs.map((d) => ({ ...d.data(), id: d.id })),
      importBatches: importSnap.docs.map((d) => ({ ...d.data(), id: d.id })),
      exchangeRates: [],
    });
  }

  async mutateWallet<T>(
    uid: string,
    mutator: (current: LedgerSnapshot) => { nextSnapshot: LedgerSnapshot; result: T },
  ): Promise<{ result: T; meta: CloudMeta }> {
    for (let attempt = 0; attempt < MAX_WRITE_CONFLICT_RETRIES; attempt++) {
      const read = await this.readWallet(uid);
      if (!read.hasCloudBackup || !read.snapshot) {
        throw new WalletValidationError(
          "no_cloud_backup",
          "No synced cloud backup exists for this user yet. Open 1Wallet on your device and tap Settings -> Sync now first.",
        );
      }

      const { nextSnapshot, result } = mutator(read.snapshot);
      const chunks = encodeChunkedSnapshot(nextSnapshot);
      const totalBytes = chunks.reduce((sum, c) => sum + c.length, 0);
      const staleChunkIds = computeStaleChunkIds(read.meta, chunks.length);

      assertFitsInOneCommit({
        newChunkCount: chunks.length,
        staleChunkCount: staleChunkIds.length,
        totalBytes,
      });

      const writeTimestamp = Timestamp.fromMillis(Date.now());
      const userRef = this.userRef(uid);

      try {
        const nextMeta = await this.db.runTransaction(async (tx) => {
          const liveSnap = await tx.get(userRef);
          const deletionSnap = await tx.get(
            this.db.collection("accountDeletionJobs").doc(uid),
          );
          if (deletionSnap.exists) {
            throw new WalletValidationError(
              "account_deletion_in_progress",
              "Wallet writes are disabled while account deletion is in progress.",
            );
          }

          const liveMeta = cloudMetaFromUserDoc(
            liveSnap.data(),
            read.meta.chunkCount,
          );
          if (hasWriteConflict(liveMeta, read.meta)) {
            throw new WalletSyncConflictError();
          }

          const nextRevision = nextCloudRevision(liveMeta.cloudRevision);
          const sanitizedUserDoc = buildSanitizedUserDocument({
            liveData: liveSnap.data(),
            updatedAt: writeTimestamp,
            deviceId: MCP_DEVICE_ID,
            cloudRevision: nextRevision,
          });
          tx.set(userRef, sanitizedUserDoc);

          for (let i = 0; i < chunks.length; i++) {
            tx.set(this.backupsCollection(uid).doc(`chunk_${i}`), {
              index: i,
              data: Buffer.from(chunks[i]),
              updatedAt: writeTimestamp,
            });
          }

          for (const staleId of staleChunkIds) {
            tx.delete(this.backupsCollection(uid).doc(staleId));
          }

          return {
            updatedAtToken: timestampToMicros(writeTimestamp),
            lastWriterDeviceId: MCP_DEVICE_ID,
            cloudRevision: nextRevision,
            chunkCount: chunks.length,
            existingChunkIds: chunks.map((_, i) => `chunk_${i}`),
          } satisfies CloudMeta;
        });

        return { result, meta: nextMeta };
      } catch (error) {
        if (
          error instanceof WalletSyncConflictError &&
          attempt + 1 < MAX_WRITE_CONFLICT_RETRIES
        ) {
          continue;
        }
        throw error;
      }
    }

    throw new WalletSyncConflictError();
  }
}
