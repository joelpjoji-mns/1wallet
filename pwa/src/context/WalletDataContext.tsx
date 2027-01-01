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
  WalletSyncConflictError,
  WalletSyncRevisionOverflowError,
  WalletSyncTooLargeError,
  WalletSyncUnstableError,
  type CloudMeta,
} from '../lib/walletSync';
import {
  canMutateInPhase,
  friendlyWebSyncError,
  shouldAcceptCloudLoad,
  shouldAutoLoadOnRemoteChange,
  shouldRetryPendingSaveOnReconnect,
} from '../lib/walletSyncGuards';
import { PendingSaveGuard } from '../lib/pendingSaveGuard';
import { applyAccountPatch } from '../lib/accountPatch';
import { resolveOverwriteBaseline } from '../lib/conflictBaseline';
import { mergeSnapshots } from '../lib/mergeSnapshots';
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
   * Resolves a conflict by retrying the user's unsaved local edit against the
   * reloaded cloud baseline via an atomic transaction.
   */
  keepLocalAndOverwriteCloud: () => Promise<void>;
  /** Combines this tab's edit with the newer cloud wallet and uploads it. */
  mergeAndUpload: () => Promise<void>;
  /**
   * Discards the currently-held unsynced local edit (which exists only in
   * this tab's memory) and loads the verified current cloud snapshot.
   */
  discardConflictAndReload: () => Promise<void>;
  /**
   * Uploads any edit still waiting for the debounce (and waits for a save in
   * flight). Resolves `true` when nothing unsaved is left in this tab.
   */
  flushPendingSave: () => Promise<boolean>;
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
const VISIBILITY_RELOAD_DEDUPE_MS = 1500;

const EMPTY_CLOUD_META: CloudMeta = {
  updatedAtToken: null,
  lastWriterDeviceId: null,
  cloudRevision: null,
  chunkCount: 0,
  existingChunkIds: [],
};

interface PendingSavePayload {
  snapshot: LedgerSnapshot;
  profile: { email: string | null; displayName: string | null };
}

interface PersistOptions {
  expectedMetaOverride?: CloudMeta;
  lockAlreadyHeld?: boolean;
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

  const lastKnownMetaRef = useRef<CloudMeta>(EMPTY_CLOUD_META);
  const snapshotRef = useRef(snapshot);
  // The wallet as last seen in sync with the cloud, for three-way merging.
  const baseSnapshotRef = useRef(snapshot);
  const phaseRef = useRef<SyncPhase>(phase);
  const saveTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const retryTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const persistRef = useRef<
    (
      uid: string,
      next: LedgerSnapshot,
      profile: PendingSavePayload['profile'],
      options?: PersistOptions,
    ) => Promise<void>
  >(async () => {});
  const savingSelfRef = useRef(false);
  const inFlightSaveRef = useRef<Promise<void> | null>(null);
  // Edits are only allowed once this user's full wallet has been loaded, so a
  // failed first load can never lead to uploading a wallet with only the edit.
  const walletLoadedRef = useRef(false);
  const deletionPendingRef = useRef(false);
  const conflictGenerationRef = useRef(0);
  const lastVisibilityReloadRef = useRef(0);

  useEffect(() => {
    phaseRef.current = phase;
  }, [phase]);

  const saveGuardRef = useRef(new PendingSaveGuard<PendingSavePayload>());
  const loadGenerationRef = useRef(0);
  const activeUidRef = useRef<string | null>(null);

  const commitSnapshot = useCallback((next: LedgerSnapshot) => {
    snapshotRef.current = next;
    setSnapshot(next);
  }, []);

  const clearTimers = useCallback(() => {
    if (saveTimerRef.current) {
      clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    if (retryTimerRef.current) {
      clearTimeout(retryTimerRef.current);
      retryTimerRef.current = null;
    }
  }, []);

  const load = useCallback(
    async (uid: string, generation: number) => {
      if (deletionPendingRef.current) return;
      phaseRef.current = 'loading';
      setPhase('loading');
      setError(null);
      try {
        const downloaded = await downloadSnapshot(uid);
        if (loadGenerationRef.current !== generation || activeUidRef.current !== uid) {
          return;
        }
        const incoming = downloaded.snapshot;
        const hasUnsyncedLocalChanges = saveGuardRef.current.hasPending() || savingSelfRef.current;
        if (!shouldAcceptCloudLoad({ hasUnsyncedLocalChanges })) {
          setError(
            'Cloud sync conflict: local changes have not been uploaded yet. Local data kept; upload will retry automatically.',
          );
          setHasUnsyncedChanges(true);
          setPhase((prev) => (prev === 'conflict' ? prev : 'idle'));
          return;
        }
        commitSnapshot(incoming);
        walletLoadedRef.current = true;
        baseSnapshotRef.current = incoming;
        lastKnownMetaRef.current = downloaded.meta;
        conflictGenerationRef.current += 1;
        setConflictCloud(null);
        setHasUnsyncedChanges(false);
        setLastSyncedAt(new Date().toISOString());
        phaseRef.current = 'idle';
        setPhase('idle');
      } catch (e) {
        if (loadGenerationRef.current !== generation || activeUidRef.current !== uid) return;
        const msg =
          e instanceof WalletSyncUnstableError ? e.message : friendlyWebSyncError(e);
        setError(msg);
        phaseRef.current = 'error';
        setPhase('error');
      }
    },
    [commitSnapshot],
  );

  const startLoad = useCallback(
    (uid: string) => {
      loadGenerationRef.current += 1;
      void load(uid, loadGenerationRef.current);
    },
    [load],
  );

  useLayoutEffect(() => {
    loadGenerationRef.current += 1;
    conflictGenerationRef.current += 1;
    activeUidRef.current = user?.uid ?? null;
    savingSelfRef.current = false;
    inFlightSaveRef.current = null;
    walletLoadedRef.current = false;
    clearTimers();
    saveGuardRef.current.setActiveUid(user?.uid ?? null);

    // oxlint-disable-next-line react/set-state-in-effect
    commitSnapshot(emptyLedgerSnapshot());
    lastKnownMetaRef.current = EMPTY_CLOUD_META;
    setError(null);
    setLastSyncedAt(null);
    setHasUnsyncedChanges(false);
    setConflictCloud(null);

    if (!user) {
      phaseRef.current = 'idle';
      setPhase('idle');
      return;
    }
    startLoad(user.uid);
  }, [user, startLoad, commitSnapshot, clearTimers]);

  useEffect(
    () => () => {
      clearTimers();
      saveGuardRef.current.clear();
    },
    [clearTimers],
  );

  // Warn before closing/reloading tab when unsynced local changes exist in memory.
  useEffect(() => {
    if (!hasUnsyncedChanges) return;
    const handleBeforeUnload = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = '';
    };
    window.addEventListener('beforeunload', handleBeforeUnload);
    return () => window.removeEventListener('beforeunload', handleBeforeUnload);
  }, [hasUnsyncedChanges]);

  // Real-time listeners: accountDeletionJobs (enabled by default; firestore.rules
  // permits `get` on `accountDeletionJobs/{uid}`) and `users/{uid}`.
  useEffect(() => {
    deletionPendingRef.current = false;
    if (!user) return;
    const uid = user.uid;
    const deletionUnsub = onSnapshot(
      doc(db, 'accountDeletionJobs', uid),
      (job) => {
        if (activeUidRef.current !== uid || !job.exists() || job.metadata.hasPendingWrites) return;
        deletionPendingRef.current = true;
        loadGenerationRef.current += 1;
        conflictGenerationRef.current += 1;
        clearTimers();
        saveGuardRef.current.clear();
        lastKnownMetaRef.current = EMPTY_CLOUD_META;
        setConflictCloud(null);
        setHasUnsyncedChanges(false);
        commitSnapshot(emptyLedgerSnapshot());
        phaseRef.current = 'error';
        setPhase('error');
        setError('Account deletion is in progress. Wallet writes are disabled.');
      },
      (failure) => {
        if (activeUidRef.current !== uid || phaseRef.current === 'conflict') return;
        setError(`Could not check account deletion: ${friendlyWebSyncError(failure)}`);
      },
    );
    const unsub = onSnapshot(
      doc(db, 'users', uid),
      (snap) => {
        if (activeUidRef.current !== uid) return;
        if (!snap.exists()) return;
        if (phaseRef.current === 'conflict') return;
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
        if (phaseRef.current === 'conflict') return;
        setError(friendlyWebSyncError(failure));
        phaseRef.current = 'error';
        setPhase('error');
      },
    );
    return () => {
      deletionUnsub();
      unsub();
    };
  }, [user, startLoad, clearTimers, commitSnapshot]);

  const persistOnce = useCallback(
    async (
      uid: string,
      next: LedgerSnapshot,
      profile: PendingSavePayload['profile'],
      options?: PersistOptions,
    ): Promise<boolean> => {
      if (deletionPendingRef.current) {
        setError('Account deletion is in progress. Wallet writes are disabled.');
        if (options?.lockAlreadyHeld) savingSelfRef.current = false;
        return false;
      }
      if (retryTimerRef.current) {
        clearTimeout(retryTimerRef.current);
        retryTimerRef.current = null;
      }
      phaseRef.current = 'saving';
      setPhase('saving');
      setError(null);
      savingSelfRef.current = true;
      try {
        const expectedMeta = options?.expectedMetaOverride ?? lastKnownMetaRef.current;
        const meta = await claimAndWriteSnapshot(uid, next, profile, expectedMeta);
        if (activeUidRef.current === uid) {
          lastKnownMetaRef.current = meta;
          baseSnapshotRef.current = next;
          conflictGenerationRef.current += 1;
          setConflictCloud(null);
          setHasUnsyncedChanges(saveGuardRef.current.hasPending());
          setLastSyncedAt(new Date().toISOString());
          phaseRef.current = 'idle';
          setPhase('idle');
        }
        return true;
      } catch (e) {
        if (activeUidRef.current !== uid) return false;
        if (e instanceof WalletSyncConflictError) {
          // Never overwrite a newer edit queued while this persist() was in flight.
          saveGuardRef.current.requeueIfIdle(uid, { snapshot: next, profile });
          conflictGenerationRef.current += 1;
          const myConflictGen = conflictGenerationRef.current;
          setHasUnsyncedChanges(true);
          phaseRef.current = 'conflict';
          setPhase('conflict');
          setError(
            'Your wallet changed on another device or tab. Your edit was not saved — it remains visible only in this browser tab (in memory, not saved to this device) and will be lost if you reload or close this tab before resolving. Choose "Discard unsaved edit and load cloud" to load the latest data (this discards your edit), then reapply it if still needed.',
          );
          void downloadSnapshot(uid)
            .then((downloaded) => {
              if (
                activeUidRef.current === uid &&
                phaseRef.current === 'conflict' &&
                conflictGenerationRef.current === myConflictGen
              ) {
                setConflictCloud({ snapshot: downloaded.snapshot, meta: downloaded.meta });
              }
            })
            .catch(() => {
              // Keep conflict banner usable even if preview fetch fails offline.
            });
          return false;
        }
        saveGuardRef.current.requeueIfIdle(uid, { snapshot: next, profile });
        setHasUnsyncedChanges(true);
        if (e instanceof WalletSyncTooLargeError || e instanceof WalletSyncRevisionOverflowError) {
          phaseRef.current = 'error';
          setPhase('error');
          setError(e.message);
          return false;
        }
        setError(friendlyWebSyncError(e));
        phaseRef.current = 'error';
        setPhase('error');
        if (typeof navigator === 'undefined' || navigator.onLine) {
          retryTimerRef.current = setTimeout(() => {
            retryTimerRef.current = null;
            if (activeUidRef.current !== uid || savingSelfRef.current) return;
            if (phaseRef.current === 'conflict' || phaseRef.current === 'loading') return;
            const pending = saveGuardRef.current.take();
            if (!pending) return;
            void persistRef.current(pending.uid, pending.payload.snapshot, pending.payload.profile);
          }, 15_000);
        }
        return false;
      } finally {
        savingSelfRef.current = false;
      }
    },
    [],
  );

  const persist = useCallback(
    (
      uid: string,
      next: LedgerSnapshot,
      profile: PendingSavePayload['profile'],
      options?: PersistOptions,
    ): Promise<void> => {
      const run = (async () => {
        let saved = await persistOnce(uid, next, profile, options);
        // An edit made while this save was running was held back so it could
        // not race this save; upload it now against the new cloud revision.
        while (saved && activeUidRef.current === uid && !saveTimerRef.current) {
          const pending = saveGuardRef.current.take();
          if (!pending) break;
          saved = await persistOnce(pending.uid, pending.payload.snapshot, pending.payload.profile);
        }
      })();
      inFlightSaveRef.current = run;
      return run.finally(() => {
        if (inFlightSaveRef.current === run) inFlightSaveRef.current = null;
      });
    },
    [persistOnce],
  );

  useEffect(() => {
    persistRef.current = persist;
  }, [persist]);

  // Sync on network reconnect and tab focus/visibility return.
  useEffect(() => {
    const syncOnReturn = (dedupe: boolean) => {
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
        if (dedupe) {
          const now = Date.now();
          if (now - lastVisibilityReloadRef.current < VISIBILITY_RELOAD_DEDUPE_MS) return;
          lastVisibilityReloadRef.current = now;
        }
        startLoad(user.uid);
      }
    };

    const handleOnline = () => {
      setIsOnline(true);
      syncOnReturn(false);
    };

    const handleOffline = () => {
      setIsOnline(false);
    };

    const handleVisible = () => {
      if (typeof document !== 'undefined' && document.visibilityState !== 'visible') return;
      syncOnReturn(true);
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
    (next: LedgerSnapshot): boolean => {
      if (!user) return false;
      if (deletionPendingRef.current) {
        setError('Account deletion is in progress. Wallet writes are disabled.');
        return false;
      }
      if (!canMutateInPhase(phaseRef.current)) {
        setError('Wallet is still loading from the cloud. Please wait a moment before making changes.');
        return false;
      }
      if (!walletLoadedRef.current) {
        setError('Your wallet could not be loaded from the cloud yet. Sync again before making changes.');
        return false;
      }
      commitSnapshot(next);
      setHasUnsyncedChanges(true);
      saveGuardRef.current.schedule(user.uid, {
        snapshot: next,
        profile: { email: user.email, displayName: user.displayName },
      });
      // While resolving a conflict, keep ConflictBanner mounted and wait for
      // explicit user action instead of firing another doomed debounced write.
      if (phaseRef.current === 'conflict') {
        if (saveTimerRef.current) {
          clearTimeout(saveTimerRef.current);
          saveTimerRef.current = null;
        }
        return true;
      }
      if (saveTimerRef.current) clearTimeout(saveTimerRef.current);
      saveTimerRef.current = setTimeout(() => {
        saveTimerRef.current = null;
        if (phaseRef.current === 'conflict' || phaseRef.current === 'loading') return;
        // The running save uploads this edit as soon as it has finished.
        if (savingSelfRef.current) return;
        const pending = saveGuardRef.current.take();
        if (!pending) return;
        void persist(pending.uid, pending.payload.snapshot, pending.payload.profile);
      }, SAVE_DEBOUNCE_MS);
      return true;
    },
    [user, persist, commitSnapshot],
  );

  const addAccount = useCallback(
    async (account: Account) => {
      if (!scheduleSave({ ...snapshotRef.current, accounts: [...snapshotRef.current.accounts, account] })) {
        throw new Error('Could not save account right now.');
      }
    },
    [scheduleSave],
  );

  const updateAccount = useCallback(
    async (id: string, patch: Partial<Omit<Account, 'id' | 'encryptedDetails'>>) => {
      // Strip encryptedDetails at runtime too so device-encrypted secrets are always preserved verbatim.
      if (!scheduleSave(applyAccountPatch(snapshotRef.current, id, patch as Partial<Account>))) {
        throw new Error('Could not update account right now.');
      }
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
      if (!scheduleSave({ ...snapshotRef.current, categories: [...snapshotRef.current.categories, category] })) {
        throw new Error('Could not save category right now.');
      }
    },
    [scheduleSave],
  );

  const updateCategory = useCallback(
    async (id: string, patch: Partial<Omit<Category, 'id'>>) => {
      const current = snapshotRef.current;
      if (!scheduleSave({
        ...current,
        categories: current.categories.map((c) => (c.id === id ? { ...c, ...patch } : c)),
      })) {
        throw new Error('Could not update category right now.');
      }
    },
    [scheduleSave],
  );

  const addTransaction = useCallback(
    async (transaction: TransactionRecord) => {
      if (!scheduleSave({
        ...snapshotRef.current,
        transactions: [...snapshotRef.current.transactions, transaction],
      })) {
        throw new Error('Could not save transaction right now.');
      }
    },
    [scheduleSave],
  );

  const updateTransaction = useCallback(
    async (id: string, patch: Partial<Omit<TransactionRecord, 'id'>>) => {
      const current = snapshotRef.current;
      if (!scheduleSave({
        ...current,
        transactions: current.transactions.map((t) => (t.id === id ? { ...t, ...patch } : t)),
      })) {
        throw new Error('Could not update transaction right now.');
      }
    },
    [scheduleSave],
  );

  const deleteTransaction = useCallback(
    async (id: string) => {
      const current = snapshotRef.current;
      if (!scheduleSave({
        ...current,
        transactions: current.transactions.filter((t) => t.id !== id),
      })) {
        throw new Error('Could not delete transaction right now.');
      }
    },
    [scheduleSave],
  );

  const refresh = useCallback(async () => {
    if (!user || activeUidRef.current !== user.uid) return;
    if (savingSelfRef.current || phaseRef.current === 'loading') return;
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

  const flushPendingSave = useCallback(async (): Promise<boolean> => {
    if (!user || activeUidRef.current !== user.uid) return true;
    if (deletionPendingRef.current) return true;
    for (;;) {
      if (inFlightSaveRef.current) {
        await inFlightSaveRef.current;
        continue;
      }
      if (savingSelfRef.current || phaseRef.current === 'conflict') break;
      if (saveTimerRef.current) {
        clearTimeout(saveTimerRef.current);
        saveTimerRef.current = null;
      }
      const pending = saveGuardRef.current.take();
      if (!pending) break;
      await persist(pending.uid, pending.payload.snapshot, pending.payload.profile);
      if (saveGuardRef.current.hasPending()) break;
    }
    return !saveGuardRef.current.hasPending() && !savingSelfRef.current && phaseRef.current !== 'conflict';
  }, [user, persist]);

  // Upload a waiting edit straight away when the tab is hidden or closed
  // instead of leaving it to a debounce timer that may never fire.
  useEffect(() => {
    const flushNow = () => {
      if (saveGuardRef.current.hasPending()) void flushPendingSave();
    };
    const flushWhenHidden = () => {
      if (document.visibilityState === 'hidden') flushNow();
    };
    window.addEventListener('pagehide', flushNow);
    document.addEventListener('visibilitychange', flushWhenHidden);
    return () => {
      window.removeEventListener('pagehide', flushNow);
      document.removeEventListener('visibilitychange', flushWhenHidden);
    };
  }, [flushPendingSave]);

  const resolveByUpload = useCallback(async (mode: 'overwrite' | 'merge') => {
    if (!user || activeUidRef.current !== user.uid) return;
    if (savingSelfRef.current) return;
    if (deletionPendingRef.current) {
      setError('Account deletion is in progress. Wallet writes are disabled.');
      return;
    }
    const uid = user.uid;
    savingSelfRef.current = true;
    conflictGenerationRef.current += 1;
    phaseRef.current = 'saving';
    setPhase('saving');
    setError(null);
    try {
      // Do NOT overwrite lastKnownMetaRef before persist() actually succeeds.
      const cloudCopy = mode === 'merge' ? (conflictCloud ?? (await downloadSnapshot(uid))) : null;
      const latestMeta =
        cloudCopy?.meta ?? (await resolveOverwriteBaseline(conflictCloud?.meta, () => downloadSnapshot(uid)));
      if (activeUidRef.current !== uid) {
        savingSelfRef.current = false;
        return;
      }
      const pending = saveGuardRef.current.take();
      let targetSnapshot = pending?.payload.snapshot ?? snapshotRef.current;
      if (cloudCopy) {
        targetSnapshot = mergeSnapshots(baseSnapshotRef.current, cloudCopy.snapshot, targetSnapshot);
        commitSnapshot(targetSnapshot);
      }
      const targetProfile = pending?.payload.profile ?? {
        email: user.email,
        displayName: user.displayName,
      };
      await persist(uid, targetSnapshot, targetProfile, {
        expectedMetaOverride: latestMeta,
        lockAlreadyHeld: true,
      });
    } catch (e) {
      savingSelfRef.current = false;
      if (activeUidRef.current !== uid) return;
      setError(friendlyWebSyncError(e));
      phaseRef.current = 'conflict';
      setPhase('conflict');
    }
  }, [user, conflictCloud, persist, commitSnapshot]);

  const keepLocalAndOverwriteCloud = useCallback(() => resolveByUpload('overwrite'), [resolveByUpload]);
  const mergeAndUpload = useCallback(() => resolveByUpload('merge'), [resolveByUpload]);

  const discardConflictAndReload = useCallback(async () => {
    if (!user) return;
    const uid = user.uid;
    if (activeUidRef.current !== uid || savingSelfRef.current) return;
    conflictGenerationRef.current += 1;
    saveGuardRef.current.clear();
    clearTimers();
    setConflictCloud(null);
    setHasUnsyncedChanges(false);
    setError(null);
    startLoad(uid);
  }, [user, startLoad, clearTimers]);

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
      mergeAndUpload,
      discardConflictAndReload,
      flushPendingSave,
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
      mergeAndUpload,
      discardConflictAndReload,
      flushPendingSave,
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
