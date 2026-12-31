/**
 * Baseline meta for "keep local and overwrite cloud". Prefer the conflict
 * preview's meta; otherwise do a full download (never a bare meta read) so
 * `existingChunkIds` is populated for safe non-contiguous chunk pruning.
 */
export async function resolveOverwriteBaseline<M>(
  conflictMeta: M | null | undefined,
  download: () => Promise<{ meta: M }>,
): Promise<M> {
  return conflictMeta ?? (await download()).meta;
}
