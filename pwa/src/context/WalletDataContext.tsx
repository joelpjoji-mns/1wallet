import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react';
import { doc, onSnapshot } from 'firebase/firestore';
import { db } from '../lib/firestore';
import { useAuth } from './AuthContext';
import {
  claimAndWriteSnapshot,
  cloudMetaFromUserDoc,
  downloadSnapshot,
  readCloudMeta,
  WalletSyncConflictError,
  WalletSyncRevisionOverflowError,
  WalletSyncTooLargeError,
  WalletSyncUnstableError,
  type CloudMeta,
} from '../lib/walletSync';
import {
  friendlyWebSyncError,
  shouldAcceptCloudLoad,
  shouldAutoLoadOnRemoteChange,
  shouldRetryPendingSaveOnReconnect,
} from '../lib/walletSyncGuards';
import { PendingSaveGuard } from '../lib/pendingSaveGuard';
import {
  emptyLedgerSnapshot,
  type Account,
  type Category,
  type LedgerSnapshot,
  type TransactionRecord,
} from '../lib/ledgerTypes';

type SyncPhase = 'idle' | 'loading' | 'saving' | 'error' | 'conflict';

export interface ConflictCloudCopy {
  snapshot: LedgerSnapshot;
  meta: CloudMeta;
}

interface WalletDataContextValue {
  snapshot: LedgerSnapshot;
  phase: SyncPhase;
  error: string | null;
  lastSyncedAt: string | null;
  isOnline: boolean;
  isStale: boolean;
  hasUnsyncedChanges: boolean;
  conflictCloud: ConflictCloudCopy | null;
  refresh: () => Promise<void>;
  /**
   * Resolves a conflict by adopting the reloaded cloud baseline and retrying
   * the user's unsaved local edit via an atomic transaction.
   */
  keepLocalAndOverwriteCloud: () => Promise<void>;
  /**
   * The only safe, explicit way out of the `conflict` phase if discarding:
   * irrevocably discards the currently-held unsynced local edit — which exists
   * only in this tab's in-memory `snapshot` state, never written to durable
   * storage, so it's already one reload/tab-close away from being lost
   * unannounced — and loads the verified current cloud snapshot, exactly
   * like a normal load.
   */
  discardConflictAndReload: () => Promise<void>;
  addAccount: (account: Account) => Promise<void>;
  /** Never accepts `encryptedDetails` edits — those stay device-encrypted only. */
  updateAccount: (id: string, patch: Partial<Omit<Account, 'id' | 'encryptedDetails'>>) => Promise<void>;
  archiveAccount: (id: string, archived: boolean) => Promise<void>;
  addCategory: (category: Category) => Promise<void>;
  updateCategory: (id: string, patch: Partial<Omit<Category, 'id'>>) => Promise<void>;
  addTransaction: (transaction: TransactionRecord) => Promise<void>;
  updateTransaction: (id: string, patch: Partial<Omit<TransactionRecord, 'id'>>) => Promise<void>;
  deleteTransaction: (id: string) => Promise<void>;
}

const WalletDataContext = createContext<WalletDataContextValue | undefined>(undefined);

const SAVE_DEBOUNCE_MS = 1200;

const EMPTY_CLOUD_META: CloudMeta = {
  updatedAtToken: null,
  lastWriterDeviceId: null,
  cloudRevision: null,
  chunkCount: 0,
};

interface PendingSavePayload {
  snapshot: LedgerSnapshot;
  profile: { email: string | null; displayName: string | null };
}

export function WalletDataProvider({ children }: { children: ReactNode }) {
  const { user } = useAuth();
  const [snapshot, setSnapshot] = useState<LedgerSnapshot>(emptyLedgerSnapshot());
  const [phase, setPhase] = useState<SyncPhase>('idle');
  const [error, setError] = useState<string | null>(null);
  const [lastSyncedAt, setLastSyncedAt] = useState<string | null>(null);
  const [isOnline, setIsOnline] = useState<boolean>(() =>
    typeof navigator !== 'undefined' ? navigator.onLine : true,
  );
  const [hasUnsyncedChanges, setHasUnsyncedChanges] = useState(false);
  const [conflictCloud, setConflictCloud] = useState<ConflictCloudCopy | null>(null);

  // Full baseline of what we last observed in the cloud (updatedAt,
  // cloudRevision, lastWriterDeviceId, and — crucially — the exact
  // wallet_backups chunk count from that same read), so a subsequent write's
  // atomic conflict check can compute an exact stale-chunk prune range
  // without needing a query inside the transaction. See `claimAndWriteSnapshot`
  // in `walletSync.ts` for why that matters.
  const lastKnownMetaRef = useRef<CloudMeta>(EMPTY_CLOUD_META);
  const snapshotRef = useRef(snapshot);
  const phaseRef = useRef<SyncPhase>(phase);
  const saveTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const retryTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const persistRef = useRef<
    (uid: string, next: LedgerSnapshot, profile: PendingSavePayload['profile']) => Promise<void>
  >(async () => {});
  const savingSelfRef = useRef(false);
  const deletionPendingRef = useRef(false);

  useEffect(() => {
    phaseRef.current = phase;
  }, [phase]);

  // Binds every debounced save to the uid that was active when it was
  // scheduled, so switching users (sign-out / sign-in as someone else)
  // before the debounce timer fires can never upload the new user's
  // snapshot to the old user's uid (or vice versa) — see
  // `pendingSaveGuard.test.ts` for the regression coverage.
  const saveGuardRef = useRef(new PendingSaveGuard<PendingSavePayload>());

  // Guards against a stale `load()` call (from a previous uid, or an older
  // realtime/refresh trigger for the *same* uid) applying its result after a
  // newer one has already started — classic "ignore out-of-order async
  // response" pattern.
  const loadGenerationRef = useRef(0);
  const activeUidRef = useRef<string | null>(null);

  const commitSnapshot = useCallback((next: LedgerSnapshot) => {
    snapshotRef.current = next;
    setSnapshot(next);
  }, []);

  const load = useCallback(async (uid: string, generation: number) => {
    setPhase('loading');
    setError(null);
    try {
      // `downloadSnapshot` returns `{ snapshot, meta }` captured
      // version-consistently in one call (see its doc comment) — no
      // separate `readCloudMeta()` call here. A previous version did
      // `Promise.all([downloadSnapshot(uid), readCloudMeta(uid)])`, two
      // independent round-trips that could straddle an atomic snapshot
      // write: the chunk query could return old content while the parallel
      // metadata read returned the new `cloudRevision`, poisoning the
      // baseline this provider would later trust for its own writes.
      const downloaded = await downloadSnapshot(uid);
      if (loadGenerationRef.current !== generation || activeUidRef.current !== uid) {
        // A newer load/uid-switch has started since this one began; this
        // result is stale and must never be applied.
        return;
      }
      const incoming = downloaded.snapshot;
      // `downloaded.snapshot` is already version-consistently verified (see
      // `downloadSnapshot`'s doc comment) to accurately describe one
      // specific cloud revision — it is the current cloud state by
      // definition, not a heuristic guess, so a legitimate cross-device
      // deletion (fewer transactions, or zero) must be allowed through. The
      // only thing left worth protecting is *this* client's own unsynced
      // local edits: a save that's still debounced/pending, or actively
      // mid-flight, hasn't reached the cloud yet, so blindly applying the
      // incoming snapshot here would silently discard it. `shouldAcceptCloudLoad()`
      // in `walletSyncGuards.ts` — mirroring the Flutter client's
      // `shouldAcceptCloudRestore()` byte-for-byte — replaces the previous
      // count/timestamp heuristic (`isIncomingSnapshotSafer()`, still kept
      // for a possible future local-backup-file restore path) with exactly
      // this version-aware check. See `walletSyncGuards.test.ts` for the
      // regression coverage, including the cross-device-deletion scenario
      // this replaced heuristic used to permanently block.
      const hasUnsyncedLocalChanges = saveGuardRef.current.hasPending() || savingSelfRef.current;
      if (!shouldAcceptCloudLoad({ hasUnsyncedLocalChanges })) {
        // Deliberately leave `snapshot` and `lastKnownMetaRef` untouched: the
        // stale baseline means the pending/in-flight save's own conflict
        // check (in `persist()`) will correctly detect it's out of date
        // against the live cloud state once it actually commits, and drive
        // the existing conflict-reload flow from there.
        setError(
          'Cloud sync conflict: local changes have not been uploaded yet. Local data kept; upload will retry automatically.',
        );
        setHasUnsyncedChanges(true);
        setPhase('idle');
        return;
      }
      commitSnapshot(incoming);
      lastKnownMetaRef.current = downloaded.meta;
      setConflictCloud(null);
      setHasUnsyncedChanges(false);
      setLastSyncedAt(new Date().toISOString());
      setPhase('idle');
    } catch (e) {
      if (loadGenerationRef.current !== generation || activeUidRef.current !== uid) return;
      if (e instanceof WalletSyncUnstableError) {
        setError(e.message);
        setPhase('error');
        return;
      }
      setError(friendlyWebSyncError(e));
      setPhase('error');
    }
  }, [commitSnapshot]);

  /** Bumps the load generation and starts a fresh load for `uid`, invalidating any in-flight one. */
  const startLoad = useCallback(
    (uid: string) => {
      loadGenerationRef.current += 1;
      void load(uid, loadGenerationRef.current);
    },
    [load],
  );

  useLayoutEffect(() => {
    // Any uid change — including signing out *and* a direct account switch
    // from one signed-in user straight to another — invalidates in-flight
    // loads and drops any debounced save queued for the previous user.
    //
    // Critically, this must *also* immediately clear `snapshot` and the
    // cloud-metadata baseline for a direct A→B switch, not just on sign-out.
    // Previously the reset only happened in the `!user` branch below, so a
    // direct switch left `snapshotRef.current` holding user A's transactions
    // while `load()` fetched user B's data — leaving user A's private
    // financial data visible on screen for the entire in-flight load (see
    // `uidSwitchRender.test.ts` for that regression). `load()`'s acceptance
    // check is now `shouldAcceptCloudLoad()` (version-aware, not
    // content-based — see its doc comment in `walletSyncGuards.ts`), so a
    // stale leftover snapshot from a previous user can no longer cause B's
    // load to be *rejected* the way the old content-heuristic could; this
    // reset is purely about the visual leak, not load acceptance — see
    // `uidSwitchGuard.test.ts` for that history and the current guard's
    // regression coverage.
    //
    // This is `useLayoutEffect` (not `useEffect`) as defense-in-depth: it
    // flushes synchronously after DOM mutations but *before* the browser
    // paints, so even if this provider were ever rendered without the
    // `key={user.uid}` remount guard in `Workspace.tsx` (the actual primary
    // fix — that guard makes this whole reset redundant for a
    // same-instance uid change, since a keyed remount can never observe the
    // old uid and new uid within one component instance), there would
    // still be no visible frame showing the new user alongside the
    // previous user's data. See `Workspace.tsx`'s `Workspace` component for
    // why keying is preferred over relying on effect timing alone, and
    // `uidSwitchGuard.test.ts` / `uidSwitchRender.test.ts` for the
    // regressions.
    loadGenerationRef.current += 1;
    activeUidRef.current = user?.uid ?? null;
    if (saveTimerRef.current) {
      clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    if (retryTimerRef.current) {
      clearTimeout(retryTimerRef.current);
      retryTimerRef.current = null;
    }
    saveGuardRef.current.setActiveUid(user?.uid ?? null);

    // oxlint-disable-next-line react/set-state-in-effect
    commitSnapshot(emptyLedgerSnapshot());
    lastKnownMetaRef.current = EMPTY_CLOUD_META;
    setError(null);
    setLastSyncedAt(null);
    setHasUnsyncedChanges(false);
    setConflictCloud(null);

    if (!user) {
      setPhase('idle');
      return;
    }
    startLoad(user.uid);
  }, [user, startLoad, commitSnapshot]);

  // Unmount: cancel any pending timer/save so nothing fires after teardown.
  useEffect(
    () => () => {
      if (saveTimerRef.current) clearTimeout(saveTimerRef.current);
      if (retryTimerRef.current) clearTimeout(retryTimerRef.current);
      saveGuardRef.current.clear();
    },
    [],
  );

  // Real-time: if another device pushes a newer snapshot, refresh ours —
  // unless we have our own unsynced local changes (a debounced-but-not-yet-
  // sent edit, or one actively mid-flight), in which case an auto-reload
  // here would race that edit and silently discard it before its own
  // `persist()`/conflict handling ever runs. See `shouldAutoLoadOnRemoteChange()`
  // in `walletSyncGuards.ts` and `pendingSaveRaceGuard.test.ts` for the
  // regression this specifically guards against.
  useEffect(() => {
    deletionPendingRef.current = false;
    if (!user) return;
    const uid = user.uid;
    const deletionUnsub = import.meta.env?.VITE_ACCOUNT_DELETION_ENABLED === 'true'
      ? onSnapshot(doc(db, 'accountDeletionJobs', uid), (job) => {
      if (activeUidRef.current !== uid || !job.exists() || job.metadata.hasPendingWrites) return;
      deletionPendingRef.current = true;
      loadGenerationRef.current++;
      if (saveTimerRef.current) clearTimeout(saveTimerRef.current);
      saveGuardRef.current.clear();
      const empty = emptyLedgerSnapshot();
      snapshotRef.current = empty;
      setSnapshot(empty);
      setPhase('error');
      setError('Account deletion is in progress. Wallet writes are disabled.');
    }, (failure) => {
      if (activeUidRef.current === uid) setError(`Could not check account deletion: ${failure.message}`);
    }) : () => {};
    const unsub = onSnapshot(
      doc(db, 'users', uid),
      (snap) => {
        if (activeUidRef.current !== uid) return; // stale listener from a previous user
        if (!snap.exists()) return;
        const data = snap.data();
        const cloud = cloudMetaFromUserDoc(data, lastKnownMetaRef.current.chunkCount);
        const hasUnsyncedLocalChanges = saveGuardRef.current.hasPending() || savingSelfRef.current;
        if (
          shouldAutoLoadOnRemoteChange({
            cloud,
            baseline: lastKnownMetaRef.current,
            hasUnsyncedLocalChanges,
          })
        ) {
          startLoad(uid);
        }
      },
      (failure) => {
        if (activeUidRef.current !== uid) return;
        setError(friendlyWebSyncError(failure));
        setPhase('error');
      },
    );
    return () => { deletionUnsub(); unsub(); };
  }, [user, startLoad]);

  const persist = useCallback(
    async (uid: string, next: LedgerSnapshot, profile: PendingSavePayload['profile']) => {
      if (deletionPendingRef.current) {
        setError('Account deletion is in progress. Wallet writes are disabled.');
        return;
      }
      if (retryTimerRef.current) {
        clearTimeout(retryTimerRef.current);
        retryTimerRef.current = null;
      }
      setPhase('saving');
      setError(null);
      try {
        savingSelfRef.current = true;
        const expectedMeta = lastKnownMetaRef.current;
        const meta = await claimAndWriteSnapshot(uid, next, profile, expectedMeta);
        if (activeUidRef.current === uid) {
          lastKnownMetaRef.current = meta;
          setConflictCloud(null);
          setHasUnsyncedChanges(saveGuardRef.current.hasPending());
          setLastSyncedAt(new Date().toISOString());
          setPhase('idle');
        }
      } catch (e) {
        if (activeUidRef.current !== uid) return; // user switched away mid-save; nothing to report
        if (e instanceof WalletSyncConflictError) {
          saveGuardRef.current.schedule(uid, { snapshot: next, profile });
          setHasUnsyncedChanges(true);
          setPhase('conflict');
          setError(
            'Your wallet changed on another device or tab. Your edit was not saved — it remains visible only in this browser tab (in memory, not saved to this device) and will be lost if you reload or close this tab before resolving. Choose "Discard unsaved edit and load cloud" to load the latest data (this discards your edit), then reapply it if still needed.',
          );
          // Reload the latest cloud copy read-only so the user can compare and
          // choose whether to keep their local edit or load the cloud copy.
          void downloadSnapshot(uid)
            .then((downloaded) => {
              if (activeUidRef.current === uid && phaseRef.current === 'conflict') {
                setConflictCloud({ snapshot: downloaded.snapshot, meta: downloaded.meta });
              }
            })
            .catch(() => {
              // Keep conflict banner usable even if preview fetch fails offline.
            });
          return;
        }
        // Always re-queue failed edits so offline/network failures never drop
        // user changes or let a subsequent onSnapshot silently overwrite them.
        saveGuardRef.current.schedule(uid, { snapshot: next, profile });
        setHasUnsyncedChanges(true);
        if (e instanceof WalletSyncTooLargeError || e instanceof WalletSyncRevisionOverflowError) {
          setPhase('error');
          setError(e.message);
          return;
        }
        setError(friendlyWebSyncError(e));
        setPhase('error');
        if (typeof navigator === 'undefined' || navigator.onLine) {
          retryTimerRef.current = setTimeout(() => {
            retryTimerRef.current = null;
            if (activeUidRef.current !== uid || savingSelfRef.current) return;
            if (phaseRef.current === 'conflict') return;
            const pending = saveGuardRef.current.take();
            if (!pending) return;
            void persistRef.current(pending.uid, pending.payload.snapshot, pending.payload.profile);
          }, 15_000);
        }
      } finally {
        savingSelfRef.current = false;
      }
    },
    [],
  );

  useEffect(() => {
    persistRef.current = persist;
  }, [persist]);

  // Sync on network reconnect and tab focus/visibility return.
  useEffect(() => {
    const handleOnline = () => {
      setIsOnline(true);
      if (!user || activeUidRef.current !== user.uid) return;
      if (savingSelfRef.current) return;
      if (
        shouldRetryPendingSaveOnReconnect({
          hasPendingLocalChanges: saveGuardRef.current.hasPending(),
          phase: phaseRef.current,
        })
      ) {
        if (saveTimerRef.current) {
          clearTimeout(saveTimerRef.current);
          saveTimerRef.current = null;
        }
        const pending = saveGuardRef.current.take();
        if (pending) {
          void persist(pending.uid, pending.payload.snapshot, pending.payload.profile);
        }
      } else if (!saveGuardRef.current.hasPending() && phaseRef.current !== 'conflict') {
        startLoad(user.uid);
      }
    };

    const handleOffline = () => {
      setIsOnline(false);
    };

    const handleVisible = () => {
      if (typeof document !== 'undefined' && document.visibilityState !== 'visible') return;
      if (!user || activeUidRef.current !== user.uid) return;
      if (savingSelfRef.current || phaseRef.current === 'loading') return;
      if (
        shouldRetryPendingSaveOnReconnect({
          hasPendingLocalChanges: saveGuardRef.current.hasPending(),
          phase: phaseRef.current,
        })
      ) {
        if (saveTimerRef.current) {
          clearTimeout(saveTimerRef.current);
          saveTimerRef.current = null;
        }
        const pending = saveGuardRef.current.take();
        if (pending) {
          void persist(pending.uid, pending.payload.snapshot, pending.payload.profile);
        }
      } else if (!saveGuardRef.current.hasPending() && phaseRef.current !== 'conflict') {
        startLoad(user.uid);
      }
    };

    window.addEventListener('online', handleOnline);
    window.addEventListener('offline', handleOffline);
    window.addEventListener('focus', handleVisible);
    document.addEventListener('visibilitychange', handleVisible);
    return () => {
      window.removeEventListener('online', handleOnline);
      window.removeEventListener('offline', handleOffline);
      window.removeEventListener('focus', handleVisible);
      document.removeEventListener('visibilitychange', handleVisible);
    };
  }, [user, persist, startLoad]);

  const scheduleSave = useCallback(
    (next: LedgerSnapshot) => {
      if (!user) return; // no signed-in user to bind this save to; drop it
      if (deletionPendingRef.current) {
        const message = 'Account deletion is in progress. Wallet writes are disabled.';
        setError(message);
        throw new Error(message);
      }
      commitSnapshot(next);
      setHasUnsyncedChanges(true);
      saveGuardRef.current.schedule(user.uid, {
        snapshot: next,
        profile: { email: user.email, displayName: user.displayName },
      });
      if (saveTimerRef.current) clearTimeout(saveTimerRef.current);
      saveTimerRef.current = setTimeout(() => {
        saveTimerRef.current = null;
        const pending = saveGuardRef.current.take();
        // `take()` returns null if the active uid changed since this save
        // was scheduled — e.g. the user signed out or switched accounts
        // before the debounce elapsed. Dropping it here (rather than firing
        // against whatever uid/snapshot happen to be current now) is exactly
        // the fix for the cross-user upload bug this guard exists for.
        if (!pending) return;
        void persist(pending.uid, pending.payload.snapshot, pending.payload.profile);
      }, SAVE_DEBOUNCE_MS);
    },
    [user, persist, commitSnapshot],
  );

  const addAccount = useCallback(
    async (account: Account) => {
      scheduleSave({ ...snapshotRef.current, accounts: [...snapshotRef.current.accounts, account] });
    },
    [scheduleSave],
  );

  const updateAccount = useCallback(
    async (id: string, patch: Partial<Omit<Account, 'id' | 'encryptedDetails'>>) => {
      const current = snapshotRef.current;
      scheduleSave({
        ...current,
        accounts: current.accounts.map((a) => (a.id === id ? { ...a, ...patch } : a)),
      });
    },
    [scheduleSave],
  );

  const archiveAccount = useCallback(
    async (id: string, archived: boolean) => {
      await updateAccount(id, { isArchived: archived });
    },
    [updateAccount],
  );

  const addCategory = useCallback(
    async (category: Category) => {
      scheduleSave({ ...snapshotRef.current, categories: [...snapshotRef.current.categories, category] });
    },
    [scheduleSave],
  );

  const updateCategory = useCallback(
    async (id: string, patch: Partial<Omit<Category, 'id'>>) => {
      const current = snapshotRef.current;
      scheduleSave({
        ...current,
        categories: current.categories.map((c) => (c.id === id ? { ...c, ...patch } : c)),
      });
    },
    [scheduleSave],
  );

  const addTransaction = useCallback(
    async (transaction: TransactionRecord) => {
      scheduleSave({
        ...snapshotRef.current,
        transactions: [...snapshotRef.current.transactions, transaction],
      });
    },
    [scheduleSave],
  );

  const updateTransaction = useCallback(
    async (id: string, patch: Partial<Omit<TransactionRecord, 'id'>>) => {
      const current = snapshotRef.current;
      scheduleSave({
        ...current,
        transactions: current.transactions.map((t) => (t.id === id ? { ...t, ...patch } : t)),
      });
    },
    [scheduleSave],
  );

  const deleteTransaction = useCallback(
    async (id: string) => {
      const current = snapshotRef.current;
      scheduleSave({
        ...current,
        transactions: current.transactions.filter((t) => t.id !== id),
      });
    },
    [scheduleSave],
  );

  const refresh = useCallback(async () => {
    if (!user || activeUidRef.current !== user.uid) return;
    if (savingSelfRef.current) return;
    if (saveGuardRef.current.hasPending() && phaseRef.current !== 'conflict') {
      if (saveTimerRef.current) {
        clearTimeout(saveTimerRef.current);
        saveTimerRef.current = null;
      }
      const pending = saveGuardRef.current.take();
      if (pending) {
        await persist(pending.uid, pending.payload.snapshot, pending.payload.profile);
      }
      return;
    }
    if (phaseRef.current !== 'conflict') {
      startLoad(user.uid);
    }
  }, [user, persist, startLoad]);

  const keepLocalAndOverwriteCloud = useCallback(async () => {
    if (!user || activeUidRef.current !== user.uid) return;
    if (savingSelfRef.current) return;
    const uid = user.uid;
    try {
      setPhase('saving');
      setError(null);
      const latestMeta = conflictCloud?.meta ?? (await readCloudMeta(uid));
      if (activeUidRef.current !== uid) return;
      lastKnownMetaRef.current = latestMeta;
      setConflictCloud(null);
      const pending = saveGuardRef.current.take();
      const targetSnapshot = pending?.payload.snapshot ?? snapshotRef.current;
      const targetProfile = pending?.payload.profile ?? {
        email: user.email,
        displayName: user.displayName,
      };
      await persist(uid, targetSnapshot, targetProfile);
    } catch (e) {
      if (activeUidRef.current !== uid) return;
      setError(friendlyWebSyncError(e));
      setPhase('error');
    }
  }, [user, conflictCloud, persist]);

  const discardConflictAndReload = useCallback(async () => {
    if (!user) return;
    const uid = user.uid;
    if (activeUidRef.current !== uid) return; // stale action from a previous user's UI
    saveGuardRef.current.clear();
    if (saveTimerRef.current) {
      clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    if (retryTimerRef.current) {
      clearTimeout(retryTimerRef.current);
      retryTimerRef.current = null;
    }
    setConflictCloud(null);
    setHasUnsyncedChanges(false);
    setError(null);
    startLoad(uid);
  }, [user, startLoad]);

  const isStale =
    phase === 'error' ||
    phase === 'conflict' ||
    !isOnline ||
    (hasUnsyncedChanges && phase !== 'saving');

  const value = useMemo<WalletDataContextValue>(
    () => ({
      snapshot,
      phase,
      error,
      lastSyncedAt,
      isOnline,
      isStale,
      hasUnsyncedChanges,
      conflictCloud,
      refresh,
      keepLocalAndOverwriteCloud,
      discardConflictAndReload,
      addAccount,
      updateAccount,
      archiveAccount,
      addCategory,
      updateCategory,
      addTransaction,
      updateTransaction,
      deleteTransaction,
    }),
    [
      snapshot,
      phase,
      error,
      lastSyncedAt,
      isOnline,
      isStale,
      hasUnsyncedChanges,
      conflictCloud,
      refresh,
      keepLocalAndOverwriteCloud,
      discardConflictAndReload,
      addAccount,
      updateAccount,
      archiveAccount,
      addCategory,
      updateCategory,
      addTransaction,
      updateTransaction,
      deleteTransaction,
    ],
  );

  return <WalletDataContext.Provider value={value}>{children}</WalletDataContext.Provider>;
}

// oxlint-disable-next-line react/only-export-components
export function useWalletData(): WalletDataContextValue {
  const ctx = useContext(WalletDataContext);
  if (!ctx) throw new Error('useWalletData must be used within WalletDataProvider');
  return ctx;
}
