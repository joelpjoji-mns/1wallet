import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:firebase_core/firebase_core.dart';
import 'package:archive/archive.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_controller.dart';
import '../config/firebase_env.dart';
import '../data/backup_codec.dart';
import '../data/ledger_codec.dart';
import '../data/ledger_merge.dart';
import '../data/ledger_models.dart';
import '../data/ledger_providers.dart';
import '../data/ledger_defaults.dart';
import '../features/settings/account_deletion_controller.dart';
import 'cloud_sync_metadata.dart';
import 'cloud_sync_write_guard.dart';

const uploadDebounceMs = 2500;
const uploadCircuitBreakerMs = 30000;
const uploadFailureCircuitBreakerThreshold = 5;
const cloudSyncReadTimeout = Duration(seconds: 30);

final cloudSyncControllerProvider =
    StateNotifierProvider<CloudSyncController, CloudSyncState>((ref) {
      return CloudSyncController(ref);
    });

/// True when the active session is an authenticated read-only Web viewer.
/// Offline-only browser wallets (`isLocalOnly`) remain locally editable.
final isReadOnlyWebProvider = Provider<bool>((ref) {
  final isReadOnlyPlatform =
      CloudSyncController.readOnlyModeOverrideForTesting ?? kIsWeb;
  if (!isReadOnlyPlatform) return false;
  final auth = ref.watch(authControllerProvider);
  return !auth.isLocalOnly && auth.isAuthenticated;
});

enum CloudSyncPhase { disabled, idle, checking, restoring, uploading, error }

@immutable
class CloudSyncState {
  const CloudSyncState({
    this.phase = CloudSyncPhase.disabled,
    this.error,
    this.errorDetails,
    this.disabledReason,
    this.metadata,
    this.pendingUpload = false,
    this.bootstrapComplete = false,
    this.bootstrappedUserId,
    this.progress,
    this.progressMessage,
    this.hasCloudWallet = false,
    this.cloudTransactionCount,
    this.cloudAccountCount,
    this.cloudLatestTransactionAt,
    this.verifiedCloudRevision,
    this.verifiedCloudUpdatedAt,
    this.verifiedCloudChunkCount,
    this.verifiedCloudTransactionCount,
    this.verifiedCloudAccountCount,
    this.isVerifyingCloud = false,
    this.cloudVerificationStatus,
    this.lastVerifiedAt,
    this.accountDeletionPending = false,
    this.isReadOnly = false,
    this.block,
    this.conflicts = const [],
  });

  final CloudSyncPhase phase;
  final String? error;
  final String? errorDetails;
  final String? disabledReason;
  final CloudSyncMetadata? metadata;
  final bool pendingUpload;
  final bool bootstrapComplete;
  final String? bootstrappedUserId;
  final double? progress;
  final String? progressMessage;
  final bool hasCloudWallet;
  final int? cloudTransactionCount;
  final int? cloudAccountCount;
  final DateTime? cloudLatestTransactionAt;
  final int? verifiedCloudRevision;
  final DateTime? verifiedCloudUpdatedAt;
  final int? verifiedCloudChunkCount;
  final int? verifiedCloudTransactionCount;
  final int? verifiedCloudAccountCount;
  final bool isVerifyingCloud;
  final String? cloudVerificationStatus;
  final DateTime? lastVerifiedAt;
  final bool accountDeletionPending;
  final bool isReadOnly;

  /// Why automatic sync is paused, if it is. Nothing is uploaded or merged
  /// while this is set.
  final CloudSyncBlock? block;

  /// Records both this device and the cloud changed, resolved during the
  /// last merge. Shown until the user dismisses them.
  final List<LedgerMergeConflict> conflicts;

  String? get blockedReason => block?.message;
  bool get isBlocked => block != null;

  bool get isChecking => phase == CloudSyncPhase.checking;
  bool get isRestoring => phase == CloudSyncPhase.restoring;
  bool get hasConflict =>
      !isReadOnly &&
      phase == CloudSyncPhase.error &&
      isCloudSyncConflictError(error);
  bool get isStale =>
      phase == CloudSyncPhase.error ||
      hasConflict ||
      (pendingUpload && error != null);
  DateTime? get lastSyncedAt => latestSyncTimestamp(
    lastPushedAt: metadata?.lastPushedAt,
    lastPulledAt: metadata?.lastPulledAt,
  );

  CloudSyncState copyWith({
    CloudSyncPhase? phase,
    Object? error = _unset,
    Object? errorDetails = _unset,
    Object? disabledReason = _unset,
    Object? metadata = _unset,
    bool? pendingUpload,
    bool? bootstrapComplete,
    Object? bootstrappedUserId = _unset,
    Object? progress = _unset,
    Object? progressMessage = _unset,
    bool? hasCloudWallet,
    Object? cloudTransactionCount = _unset,
    Object? cloudAccountCount = _unset,
    Object? cloudLatestTransactionAt = _unset,
    Object? verifiedCloudRevision = _unset,
    Object? verifiedCloudUpdatedAt = _unset,
    Object? verifiedCloudChunkCount = _unset,
    Object? verifiedCloudTransactionCount = _unset,
    Object? verifiedCloudAccountCount = _unset,
    bool? isVerifyingCloud,
    Object? cloudVerificationStatus = _unset,
    Object? lastVerifiedAt = _unset,
    bool? accountDeletionPending,
    bool? isReadOnly,
    Object? block = _unset,
    List<LedgerMergeConflict>? conflicts,
  }) {
    return CloudSyncState(
      phase: phase ?? this.phase,
      error: identical(error, _unset) ? this.error : error as String?,
      errorDetails: identical(errorDetails, _unset)
          ? (identical(error, _unset) ? this.errorDetails : null)
          : errorDetails as String?,
      disabledReason: identical(disabledReason, _unset)
          ? this.disabledReason
          : disabledReason as String?,
      metadata: identical(metadata, _unset)
          ? this.metadata
          : metadata as CloudSyncMetadata?,
      pendingUpload: pendingUpload ?? this.pendingUpload,
      bootstrapComplete: bootstrapComplete ?? this.bootstrapComplete,
      bootstrappedUserId: identical(bootstrappedUserId, _unset)
          ? this.bootstrappedUserId
          : bootstrappedUserId as String?,
      progress: identical(progress, _unset)
          ? this.progress
          : progress as double?,
      progressMessage: identical(progressMessage, _unset)
          ? this.progressMessage
          : progressMessage as String?,
      hasCloudWallet: hasCloudWallet ?? this.hasCloudWallet,
      cloudTransactionCount: identical(cloudTransactionCount, _unset)
          ? this.cloudTransactionCount
          : cloudTransactionCount as int?,
      cloudAccountCount: identical(cloudAccountCount, _unset)
          ? this.cloudAccountCount
          : cloudAccountCount as int?,
      cloudLatestTransactionAt: identical(cloudLatestTransactionAt, _unset)
          ? this.cloudLatestTransactionAt
          : cloudLatestTransactionAt as DateTime?,
      verifiedCloudRevision: identical(verifiedCloudRevision, _unset)
          ? this.verifiedCloudRevision
          : verifiedCloudRevision as int?,
      verifiedCloudUpdatedAt: identical(verifiedCloudUpdatedAt, _unset)
          ? this.verifiedCloudUpdatedAt
          : verifiedCloudUpdatedAt as DateTime?,
      verifiedCloudChunkCount: identical(verifiedCloudChunkCount, _unset)
          ? this.verifiedCloudChunkCount
          : verifiedCloudChunkCount as int?,
      verifiedCloudTransactionCount:
          identical(verifiedCloudTransactionCount, _unset)
          ? this.verifiedCloudTransactionCount
          : verifiedCloudTransactionCount as int?,
      verifiedCloudAccountCount: identical(verifiedCloudAccountCount, _unset)
          ? this.verifiedCloudAccountCount
          : verifiedCloudAccountCount as int?,
      isVerifyingCloud: isVerifyingCloud ?? this.isVerifyingCloud,
      cloudVerificationStatus: identical(cloudVerificationStatus, _unset)
          ? this.cloudVerificationStatus
          : cloudVerificationStatus as String?,
      lastVerifiedAt: identical(lastVerifiedAt, _unset)
          ? this.lastVerifiedAt
          : lastVerifiedAt as DateTime?,
      accountDeletionPending:
          accountDeletionPending ?? this.accountDeletionPending,
      isReadOnly: isReadOnly ?? this.isReadOnly,
      block: identical(block, _unset) ? this.block : block as CloudSyncBlock?,
      conflicts: conflicts ?? this.conflicts,
    );
  }
}

const _unset = Object();

enum CloudSyncBlockKind {
  /// The wallet on this device failed to load (corrupt file, downgrade).
  localWalletUnreadable,

  /// This device holds an empty wallet while the cloud has data.
  emptyLocalWallet,

  /// The upload would delete a large share of the cloud wallet's records.
  massDeletion,

  /// The cloud or local wallet was written by a newer app version.
  newerSchema,
}

@immutable
class CloudSyncBlock {
  const CloudSyncBlock(this.kind, this.message);

  final CloudSyncBlockKind kind;
  final String message;

  /// Whether the user may confirm the blocked upload from the Sync screen.
  bool get canConfirmUpload => kind == CloudSyncBlockKind.massDeletion;
}

const localWalletUnreadableSyncMessage =
    'Sync is paused because this device could not read its wallet. Nothing '
    'was uploaded or merged, so your cloud copy is safe. Retry, import a '
    'backup or reset the wallet on this device first.';

const emptyLocalWalletSyncMessage =
    'Sync is paused because this device has an empty wallet while your cloud '
    'wallet has data. Add your data or choose "Use cloud copy" to continue.';

enum CloudWriteOutcome { uploaded, deferred, unavailable, failed }

class CloudWriteResult {
  const CloudWriteResult(
    this.outcome, {
    this.localRevision,
    this.remoteRevision,
    this.message,
  });
  final CloudWriteOutcome outcome;
  final int? localRevision;
  final int? remoteRevision;
  final String? message;
}

class _ObsoleteSync implements Exception {
  const _ObsoleteSync();
}

/// Wait before automatic merge [attempt] (0-based): immediate, then doubling
/// from five seconds to about five minutes.
@visibleForTesting
Duration autoMergeDelay(int attempt) => attempt == 0
    ? Duration.zero
    : Duration(seconds: 5 * (1 << (attempt - 1).clamp(0, 6)));

class CloudSyncController extends StateNotifier<CloudSyncState> {
  CloudSyncController(this._ref) : super(const CloudSyncState()) {
    _init();
  }

  /// Test hook for exercising read-only Web pull behavior in VM unit tests.
  @visibleForTesting
  static bool? readOnlyModeOverrideForTesting;

  static const readOnlyWebUploadMessage =
      'Web app is read-only. Make edits in the Android app and tap Sync now.';

  final Ref _ref;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;
  LedgerController get _ledger => _ref.read(ledgerProvider.notifier);

  bool get isReadOnlyClient => readOnlyModeOverrideForTesting ?? kIsWeb;

  static const GetOptions _serverGetOptions = GetOptions(source: Source.server);

  Timer? _uploadTimer;
  Timer? _retryTimer;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _userDocSubscription;
  int _uploadFailureCount = 0;
  int _uploadCircuitOpenUntil = 0;
  int _bootstrapFailureCount = 0;
  int _autoMergeAttemptCount = 0;
  bool _localClearInProgress = false;

  /// The user whose session [handleSignOut] is tearing down while auth still
  /// reports them. Clearing their wallet must not re-bootstrap, re-download
  /// or re-upload it before auth signs out. Released when the auth user
  /// changes.
  String? _endingSessionUserId;
  bool _pendingRemotePull = false;
  int _syncEpoch = 0;
  Future<CloudWriteResult>? _uploadTask;
  Future<void>? _bootstrapTask;
  (String, int)? _bootstrapKey;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _deletionSubscription;
  String? _watchedDeletionOwner;
  int _deletionWatchGeneration = 0;
  bool get _deletionBackendEnabled =>
      FirebaseEnv.useFirebaseEmulator ||
      FirebaseEnv.accountDeletionBaseUrl != null;

  void _watchDeletion(String? uid) {
    if (_watchedDeletionOwner == uid && _deletionSubscription != null) return;
    final generation = ++_deletionWatchGeneration;
    _deletionSubscription?.cancel();
    _deletionSubscription = null;
    _watchedDeletionOwner = uid;
    if (uid == null) return;
    bool current() =>
        mounted &&
        generation == _deletionWatchGeneration &&
        _ref.read(authControllerProvider).user?.id == uid;
    _deletionSubscription = _firestore
        .doc('accountDeletionJobs/$uid')
        .snapshots()
        .listen(
          (snapshot) async {
            if (!current() ||
                !snapshot.exists ||
                snapshot.metadata.hasPendingWrites) {
              return;
            }
            try {
              if (!state.accountDeletionPending) {
                _syncEpoch++;
                _uploadTask = null;
                _cancelTimers();
                final previousSubscription = _userDocSubscription;
                _userDocSubscription = null;
                state = const CloudSyncState(
                  accountDeletionPending: true,
                  disabledReason: 'Account deletion is in progress.',
                );
                await previousSubscription?.cancel();
                if (!current()) return;
              }
              await _ledger.freezeForDeletion(uid);
              if (!current()) return;
              if (snapshot.data()?['status'] == 'complete' &&
                  !snapshot.metadata.isFromCache) {
                final user = _ref.read(authControllerProvider).user!;
                await _ref
                    .read(accountDeletionControllerProvider.notifier)
                    .observeCompletedDeletion(
                      LedgerUserIdentity(
                        userId: uid,
                        email: user.email,
                        displayName: user.displayName,
                      ),
                    );
              }
            } catch (error, stack) {
              if (!current()) return;
              developer.log(
                'Could not finish observed account deletion',
                error: error,
                stackTrace: stack,
              );
              state = state.copyWith(
                accountDeletionPending: true,
                error: 'Local deletion cleanup needs attention: $error',
              );
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!current()) return;
            developer.log(
              'Account deletion status listener failed',
              error: error,
              stackTrace: stack,
            );
            state = state.copyWith(
              phase: CloudSyncPhase.error,
              error: 'Could not verify account deletion status: $error',
            );
          },
        );
  }

  bool _isCurrent(String uid, int epoch) =>
      mounted &&
      epoch == _syncEpoch &&
      uid != _endingSessionUserId &&
      _ref.read(authControllerProvider).user?.id == uid;

  void _ensureCurrent(String uid, int epoch) {
    if (!_isCurrent(uid, epoch)) throw const _ObsoleteSync();
  }

  /// Whether the wallet on this device failed to load. Its in-memory copy is
  /// then empty or partial, so merging or uploading it would delete cloud
  /// records.
  bool get _localWalletUnreadable =>
      _ref.read(ledgerLoadStateProvider).errorMessage != null;

  /// Pauses sync while the local wallet is unreadable. Returns whether it did.
  bool _pauseIfLocalWalletUnreadable() {
    if (!_localWalletUnreadable) return false;
    _cancelTimers();
    if (state.phase != CloudSyncPhase.disabled) {
      state = state.copyWith(
        phase: CloudSyncPhase.idle,
        error: null,
        progress: null,
        progressMessage: null,
        block: const CloudSyncBlock(
          CloudSyncBlockKind.localWalletUnreadable,
          localWalletUnreadableSyncMessage,
        ),
      );
    }
    return true;
  }

  /// Uploads the local wallet after the user confirmed a paused upload (for
  /// example one that deletes most of the cloud wallet).
  Future<CloudWriteResult> confirmBlockedUpload() {
    if (state.block?.canConfirmUpload != true) {
      return Future.value(
        CloudWriteResult(
          CloudWriteOutcome.unavailable,
          message: state.blockedReason,
        ),
      );
    }
    state = state.copyWith(block: null);
    return uploadSnapshot(reason: 'user-confirmed-deletions');
  }

  /// Hides the conflicts reported by the last merge.
  void dismissConflicts() {
    if (state.conflicts.isNotEmpty) state = state.copyWith(conflicts: const []);
  }

  void _init() {
    try {
      if (Firebase.apps.isEmpty) {
        _markOfflineModeIfActive();
        return;
      }
    } catch (_) {
      _markOfflineModeIfActive();
      return;
    }
    _ref.listen(ledgerLoadStateProvider, (previous, next) {
      if (!next.isReady) return;
      if (next.errorMessage != null) {
        _pauseIfLocalWalletUnreadable();
        return;
      }
      final auth = _ref.read(authControllerProvider);
      final user = auth.user;
      if (user == null || user.id == _endingSessionUserId) return;
      if (state.block?.kind == CloudSyncBlockKind.localWalletUnreadable) {
        // The wallet loaded after all (retry, import or reset): start over.
        state = state.copyWith(
          block: null,
          bootstrapComplete: false,
          bootstrappedUserId: null,
        );
      }
      if (state.bootstrappedUserId == user.id && state.bootstrapComplete) {
        return;
      }
      _bootstrap(user.id);
    });

    _ref.listen(authControllerProvider, (previous, next) {
      if (previous?.user?.id != next.user?.id) {
        _endingSessionUserId = null;
        _syncEpoch++;
        _uploadTask = null;
        _cancelTimers();
        state = const CloudSyncState();
      }
      _watchDeletion(_deletionBackendEnabled ? next.user?.id : null);
      if (next.user != null) {
        final loadState = _ref.read(ledgerLoadStateProvider);
        if (!loadState.isReady) {
          state = state.copyWith(
            phase: CloudSyncPhase.checking,
            error: null,
            disabledReason: null,
            bootstrapComplete: false,
            bootstrappedUserId: null,
          );
          return;
        }
        _bootstrap(next.user!.id);
      } else {
        if (previous?.user != null) {
          unawaited(handleSignOut());
        } else {
          _disableSync();
        }
      }
    });

    _ref.listen(ledgerProvider, (previous, next) {
      if (isReadOnlyClient) return;
      final user = _ref.read(authControllerProvider).user;
      if (user == null || user.id == _endingSessionUserId) return;
      if (_localClearInProgress) return;
      if (state.phase == CloudSyncPhase.restoring ||
          state.phase == CloudSyncPhase.checking) {
        return;
      }
      if (state.bootstrappedUserId != user.id) {
        state = state.copyWith(pendingUpload: true);
        if (_bootstrapTask == null) {
          unawaited(_bootstrap(user.id));
        }
        return;
      }

      unawaited(checkAndTriggerSync());
    });

    final initialUser = _ref.read(authControllerProvider).user;
    _watchDeletion(_deletionBackendEnabled ? initialUser?.id : null);
    final loadState = _ref.read(ledgerLoadStateProvider);
    if (initialUser != null) {
      if (loadState.isReady) {
        _bootstrap(initialUser.id);
      } else {
        state = state.copyWith(
          phase: CloudSyncPhase.checking,
          error: null,
          disabledReason: null,
          bootstrapComplete: false,
          bootstrappedUserId: null,
        );
      }
    } else {
      _disableSync();
    }
  }

  /// Whether this device holds edits that have not reached the cloud yet.
  /// Read-only and offline clients never upload, so they never report any.
  Future<bool> hasPendingLocalChanges() async {
    if (isReadOnlyClient || _isOfflineMode) return false;
    if (state.pendingUpload) return true;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('has_unsynced_changes') ?? false;
  }

  /// Uploads pending edits before sign-out so the session teardown does not
  /// discard them. Returns `true` only when nothing is left to upload.
  Future<bool> uploadPendingChangesBeforeSignOut({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!await hasPendingLocalChanges()) return true;
      if (state.phase == CloudSyncPhase.checking ||
          state.phase == CloudSyncPhase.restoring) {
        return false;
      }
      try {
        await _ledger.flushPendingWrites();
        final result = await uploadSnapshot(reason: 'sign-out')
            .timeout(timeout);
        if (result.outcome != CloudWriteOutcome.uploaded) return false;
      } catch (error) {
        debugPrint('Pre-sign-out upload failed: ${error.runtimeType}');
        return false;
      }
    }
    return !await hasPendingLocalChanges();
  }

  /// Detaches sync and clears sync bookkeeping. Pass [endingUserId] when that
  /// user's session is being torn down while auth still reports them, so the
  /// wallet clear that follows cannot re-attach sync to the departing account.
  Future<void> handleSignOut({String? endingUserId}) async {
    if (endingUserId != null) _endingSessionUserId = endingUserId;
    final epoch = ++_syncEpoch;
    _localClearInProgress = true;
    _cancelTimers();
    _disableSync();
    try {
      await _userDocSubscription?.cancel();
      _userDocSubscription = null;
      if (!mounted || epoch != _syncEpoch) return;
      _cancelTimers();
      _uploadFailureCount = 0;
      _uploadCircuitOpenUntil = 0;
      _bootstrapFailureCount = 0;
      _autoMergeAttemptCount = 0;
      _pendingRemotePull = false;
      await CloudSyncMetadata.clear();
      if (!mounted || epoch != _syncEpoch) return;
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || epoch != _syncEpoch) return;
      if (!await prefs.remove('has_unsynced_changes')) {
        throw StateError('Could not clear unsynced flag.');
      }
      if (!mounted || epoch != _syncEpoch) return;
      if (!await prefs.remove('last_local_modified_at')) {
        throw StateError('Could not clear local modified timestamp.');
      }
      if (!mounted || epoch != _syncEpoch) return;
      _disableSync();
    } finally {
      _localClearInProgress = false;
    }
  }

  void _disableSync() {
    _userDocSubscription?.cancel();
    _userDocSubscription = null;
    _cancelTimers();
    state = CloudSyncState(
      isReadOnly: isReadOnlyClient,
      disabledReason: _isOfflineMode
          ? offlineModeSyncDisabledReason
          : 'Sign in with Google to enable sync.',
    );
  }

  bool get _isOfflineMode {
    try {
      return _ref.read(authControllerProvider).isLocalOnly;
    } catch (_) {
      return false;
    }
  }

  /// Offline mode keeps sync permanently disabled with a user-facing reason,
  /// even on builds where Firebase is not configured at all.
  void _markOfflineModeIfActive() {
    if (_isOfflineMode) {
      state = const CloudSyncState(
        disabledReason: offlineModeSyncDisabledReason,
      );
    }
  }

  void _cancelTimers() {
    _uploadTimer?.cancel();
    _uploadTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  Future<void> updateSyncInterval(int? hours) async {
    if (isReadOnlyClient) return;
    final user = _ref.read(authControllerProvider).user;
    if (user == null) {
      state = state.copyWith(
        error: 'Sign in before changing cloud sync settings.',
      );
      return;
    }
    if (state.phase == CloudSyncPhase.restoring ||
        state.phase == CloudSyncPhase.checking) {
      state = state.copyWith(
        error: 'Wait for wallet restoration before changing sync settings.',
      );
      return;
    }
    final epoch = _syncEpoch;
    try {
      var metadata = state.metadata ?? await CloudSyncMetadata.load();
      _ensureCurrent(user.id, epoch);
      metadata = metadata.copyWith(syncIntervalHours: hours);
      state = state.copyWith(metadata: metadata, pendingUpload: true);
      await _ledger.markSyncSettingsChanged();
      _ensureCurrent(user.id, epoch);
      await metadata.save();
      _ensureCurrent(user.id, epoch);
      unawaited(checkAndTriggerSync());
    } catch (error) {
      if (!_isCurrent(user.id, epoch)) return;
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        pendingUpload: true,
        error: 'Could not save cloud sync settings: $error',
      );
    }
  }

  Future<void> checkAndTriggerSync({
    bool fromResume = false,
    bool fromScreen = false,
  }) async {
    final user = _ref.read(authControllerProvider).user;
    if (user == null || state.phase == CloudSyncPhase.disabled) return;
    final epoch = _syncEpoch;
    if (_localClearInProgress) return;
    if (_pauseIfLocalWalletUnreadable()) return;
    if (state.phase == CloudSyncPhase.restoring ||
        state.phase == CloudSyncPhase.checking ||
        state.phase == CloudSyncPhase.uploading) {
      if (isReadOnlyClient) {
        _pendingRemotePull = true;
      }
      return;
    }

    if (state.bootstrappedUserId != user.id || !state.bootstrapComplete) {
      unawaited(_bootstrap(user.id));
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrent(user.id, epoch)) return;
    if (isReadOnlyClient) {
      if (!await prefs.remove('has_unsynced_changes') ||
          !await prefs.remove('last_local_modified_at')) {
        throw StateError('Could not clear stale read-only sync flags.');
      }
      if (!_isCurrent(user.id, epoch)) return;
      if (state.pendingUpload || !state.isReadOnly) {
        state = state.copyWith(pendingUpload: false, isReadOnly: true);
      }
      if (fromResume || fromScreen) {
        unawaited(fullSync(reason: fromResume ? 'resume' : 'screen'));
      }
      return;
    }
    final hasUnsynced = prefs.getBool('has_unsynced_changes') ?? false;
    final isPending = hasUnsynced || state.pendingUpload;

    if (state.pendingUpload != isPending) {
      state = state.copyWith(pendingUpload: isPending);
    }

    if (!isPending) {
      if (state.block?.kind == CloudSyncBlockKind.emptyLocalWallet ||
          state.block?.kind == CloudSyncBlockKind.massDeletion) {
        state = state.copyWith(block: null);
      }
      await CloudSyncMetadata.adoptBaseIfMissing(
        metadata: state.metadata,
        ledger: _ref.read(ledgerProvider),
      );
      if (!_isCurrent(user.id, epoch)) return;
      if (fromResume || fromScreen) {
        unawaited(fullSync(reason: fromResume ? 'resume' : 'screen'));
      }
      return;
    }

    if (fromResume || fromScreen) {
      _uploadCircuitOpenUntil = 0;
      _autoMergeAttemptCount = 0;
      _scheduleUpload(immediate: true);
      return;
    }

    final interval = state.metadata?.syncIntervalHours;
    if (interval == null || interval <= 0) {
      _scheduleUpload();
      return;
    }

    final lastSyncStr = state.metadata?.lastPushedAt;
    if (lastSyncStr == null) {
      _scheduleUpload();
      return;
    }

    final lastSyncDate = DateTime.tryParse(lastSyncStr);
    if (lastSyncDate == null) {
      _scheduleUpload();
      return;
    }
    final remaining =
        Duration(hours: interval) - DateTime.now().difference(lastSyncDate);
    _scheduleUpload(delay: remaining > Duration.zero ? remaining : null);
  }

  Future<void> fullSync({required String reason}) async {
    if (state.accountDeletionPending) return;
    final user = _ref.read(authControllerProvider).user;
    if (user == null) return;
    if (_pauseIfLocalWalletUnreadable()) return;
    final epoch = _syncEpoch;
    if (state.phase == CloudSyncPhase.checking ||
        state.phase == CloudSyncPhase.restoring ||
        state.phase == CloudSyncPhase.uploading) {
      return;
    }

    try {
      state = state.copyWith(phase: CloudSyncPhase.checking, error: null);

      final metadata = state.metadata ?? await CloudSyncMetadata.load();
      _ensureCurrent(user.id, epoch);

      final userDoc = await _firestore
          .doc('users/${user.id}')
          .get(_serverGetOptions)
          .timeout(cloudSyncReadTimeout);
      _ensureCurrent(user.id, epoch);

      final cloudState = _cloudWriteStateFromDocData(userDoc.data());
      final lastWriterDeviceId = cloudState.lastWriterDeviceId;
      final cloudUpdatedAt = cloudState.updatedAt;
      final cloudRevision = cloudState.cloudRevision;

      final localLedger = _ref.read(ledgerProvider);
      final localLatestTx = getLatestTransactionDate(localLedger);
      final prefs = await SharedPreferences.getInstance();
      _ensureCurrent(user.id, epoch);
      if (isReadOnlyClient) {
        if (!await prefs.remove('has_unsynced_changes') ||
            !await prefs.remove('last_local_modified_at')) {
          throw StateError('Could not clear stale read-only sync flags.');
        }
        _ensureCurrent(user.id, epoch);
        state = state.copyWith(
          isReadOnly: true,
          pendingUpload: false,
          cloudTransactionCount: cloudState.transactionCount,
          cloudAccountCount: cloudState.accountCount,
          cloudLatestTransactionAt: cloudState.latestTransactionAt,
        );
        if (!userDoc.exists) {
          state = state.copyWith(
            phase: CloudSyncPhase.idle,
            error: null,
            pendingUpload: false,
          );
          return;
        }
        final forcePull =
            reason.startsWith('manual') ||
            reason == 'sync_screen' ||
            reason == 'screen' ||
            reason == 'resume' ||
            reason == 'remote_change';
        final shouldPull =
            forcePull ||
            shouldPullCloudSnapshot(
              hasLocalUserData: _walletHasUserData(localLedger),
              hasUnsyncedLocalChanges: false,
              cloudUpdatedAt: cloudUpdatedAt,
              localModifiedAt: null,
              cloudRevision: cloudRevision,
              lastKnownCloudRevision: metadata.lastCloudRevision,
              cloudLastWriterDeviceId: lastWriterDeviceId,
              localDeviceId: metadata.deviceId,
              localLatestTransactionAt: localLatestTx,
              cloudLatestTransactionAt: cloudState.latestTransactionAt,
            );
        if (shouldPull) {
          await _restoreFromCloud(user.id, metadata);
        } else {
          state = state.copyWith(
            phase: CloudSyncPhase.idle,
            error: null,
            pendingUpload: false,
          );
        }
        return;
      }
      final hasUnsyncedChanges = prefs.getBool('has_unsynced_changes') ?? false;
      final localModifiedAtStr = prefs.getString('last_local_modified_at');
      final localModifiedAt = localModifiedAtStr != null
          ? DateTime.tryParse(localModifiedAtStr)
          : null;

      state = state.copyWith(
        cloudTransactionCount: cloudState.transactionCount,
        cloudAccountCount: cloudState.accountCount,
        cloudLatestTransactionAt: cloudState.latestTransactionAt,
      );

      final bool shouldPull;
      if (!userDoc.exists) {
        final legacyPrefs = await _firestore
            .doc('users/${user.id}/metadata/preferences')
            .get(_serverGetOptions)
            .timeout(cloudSyncReadTimeout);
        _ensureCurrent(user.id, epoch);
        shouldPull = hasCloudWalletData(
          userDocExists: false,
          legacyPreferencesDocExists: legacyPrefs.exists,
        );
      } else {
        shouldPull = shouldPullCloudSnapshot(
          hasLocalUserData: _walletHasUserData(localLedger),
          hasUnsyncedLocalChanges: hasUnsyncedChanges,
          cloudUpdatedAt: cloudUpdatedAt,
          localModifiedAt: localModifiedAt,
          cloudRevision: cloudRevision,
          lastKnownCloudRevision: metadata.lastCloudRevision,
          cloudLastWriterDeviceId: lastWriterDeviceId,
          localDeviceId: metadata.deviceId,
          localLatestTransactionAt: localLatestTx,
          cloudLatestTransactionAt: cloudState.latestTransactionAt,
        );
      }

      if (shouldPull) {
        await _restoreFromCloud(user.id, metadata);
      } else if (hasUnsyncedChanges ||
          !userDoc.exists ||
          reason.startsWith('manual')) {
        await uploadSnapshot(reason: reason);
      } else {
        // Nothing unsynced locally and cloud is not ahead — avoid a redundant
        // upload (and unnecessary cloudRevision bump / "Syncing..." churn)
        // when opening the Sync screen or resuming the app.
        state = state.copyWith(
          phase: CloudSyncPhase.idle,
          error: null,
          pendingUpload: false,
        );
      }
      if (_pendingRemotePull &&
          _isCurrent(user.id, epoch) &&
          state.phase == CloudSyncPhase.idle) {
        _pendingRemotePull = false;
        unawaited(fullSync(reason: 'remote_change'));
      }
    } catch (e) {
      if (!_isCurrent(user.id, epoch)) return;
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        error: friendlyCloudSyncError(e),
        errorDetails: '$e',
      );
    }
  }

  /// Explicitly replace the cloud wallet with this device's current ledger.
  ///
  /// The caller must obtain confirmation before invoking this method. We
  /// adopt a fresh cloud baseline here, then `uploadSnapshot` checks that
  /// baseline again inside its Firestore transaction so a write racing this
  /// read is still reported as a conflict instead of being overwritten.
  Future<CloudWriteResult> overwriteCloudWithLocal() async {
    if (state.accountDeletionPending) {
      return const CloudWriteResult(
        CloudWriteOutcome.unavailable,
        message: 'Account deletion is in progress.',
      );
    }
    if (isReadOnlyClient) {
      return const CloudWriteResult(
        CloudWriteOutcome.unavailable,
        message: readOnlyWebUploadMessage,
      );
    }
    if (_pauseIfLocalWalletUnreadable()) {
      return const CloudWriteResult(
        CloudWriteOutcome.unavailable,
        message: localWalletUnreadableSyncMessage,
      );
    }
    final user = _ref.read(authControllerProvider).user;
    if (user == null || state.phase == CloudSyncPhase.disabled) {
      return const CloudWriteResult(CloudWriteOutcome.unavailable);
    }
    final epoch = _syncEpoch;
    if (state.phase == CloudSyncPhase.checking ||
        state.phase == CloudSyncPhase.restoring ||
        state.phase == CloudSyncPhase.uploading) {
      return const CloudWriteResult(CloudWriteOutcome.deferred);
    }

    try {
      state = state.copyWith(
        phase: CloudSyncPhase.checking,
        error: null,
        pendingUpload: true,
      );
      final doc = await _firestore
          .doc('users/${user.id}')
          .get(const GetOptions(source: Source.server))
          .timeout(cloudSyncReadTimeout);
      _ensureCurrent(user.id, epoch);
      final live = _cloudWriteStateFromDocData(doc.data());
      final metadata = state.metadata ?? await CloudSyncMetadata.load();
      _ensureCurrent(user.id, epoch);
      final previousMetadata = state.metadata;
      final adopted = metadata.copyWith(
        lastCloudRevision: live.cloudRevision,
        lastObservedCloudUpdatedAt: live.updatedAt?.toUtc().toIso8601String(),
      );
      // Keep the local replacement protected if the transactional write
      // discovers that another device wrote after the fresh server read.
      final prefs = await SharedPreferences.getInstance();
      _ensureCurrent(user.id, epoch);
      if (!await prefs.setBool('has_unsynced_changes', true)) {
        throw StateError('Could not mark local changes unsynced.');
      }
      _ensureCurrent(user.id, epoch);
      state = state.copyWith(metadata: adopted, phase: CloudSyncPhase.idle);
      final result = await uploadSnapshot(reason: 'user-overwrite');
      if (result.outcome != CloudWriteOutcome.uploaded &&
          _isCurrent(user.id, epoch)) {
        state = state.copyWith(metadata: previousMetadata ?? metadata);
      }
      return result;
    } catch (error) {
      if (!_isCurrent(user.id, epoch)) {
        return const CloudWriteResult(
          CloudWriteOutcome.deferred,
          message: 'Session changed.',
        );
      }
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        pendingUpload: true,
        error: 'Could not prepare the cloud overwrite: $error',
      );
      return CloudWriteResult(CloudWriteOutcome.failed, message: '$error');
    }
  }

  /// Merge the latest version-consistent cloud wallet with unsynced local edits
  /// so no records from either side are lost, then upload the merged snapshot.
  Future<CloudWriteResult> mergeWithCloud() async {
    if (state.accountDeletionPending) {
      return const CloudWriteResult(
        CloudWriteOutcome.unavailable,
        message: 'Account deletion is in progress.',
      );
    }
    if (isReadOnlyClient) {
      return const CloudWriteResult(
        CloudWriteOutcome.unavailable,
        message: readOnlyWebUploadMessage,
      );
    }
    if (_pauseIfLocalWalletUnreadable()) {
      return const CloudWriteResult(
        CloudWriteOutcome.unavailable,
        message: localWalletUnreadableSyncMessage,
      );
    }
    final user = _ref.read(authControllerProvider).user;
    if (user == null || state.phase == CloudSyncPhase.disabled) {
      return const CloudWriteResult(CloudWriteOutcome.unavailable);
    }
    final epoch = _syncEpoch;
    if (state.phase == CloudSyncPhase.checking ||
        state.phase == CloudSyncPhase.restoring ||
        state.phase == CloudSyncPhase.uploading) {
      return const CloudWriteResult(CloudWriteOutcome.deferred);
    }

    try {
      final metadata = state.metadata ?? await CloudSyncMetadata.load();
      _ensureCurrent(user.id, epoch);
      state = state.copyWith(phase: CloudSyncPhase.restoring, error: null);
      final (
        restoreData,
        verifiedVersion,
      ) = await readCloudSyncVersionConsistent<Map<String, dynamic>>(
        readVersionToken: () async {
          final snap = await _firestore
              .doc('users/${user.id}')
              .get(_serverGetOptions)
              .timeout(cloudSyncReadTimeout);
          return _cloudWriteStateFromDocData(snap.data());
        },
        fetchPayload: () =>
            _fetchCloudRestoreData(user.id, options: _serverGetOptions),
      );
      _ensureCurrent(user.id, epoch);
      final cloudLedger = await compute(_parseCloudRestoreData, restoreData);
      _ensureCurrent(user.id, epoch);
      final merged = await _applyMergeWithCloud(
        userId: user.id,
        epoch: epoch,
        currentMetadata: metadata,
        cloudLedger: cloudLedger,
        verifiedVersion: verifiedVersion,
        restoreData: restoreData,
      );
      if (!merged) {
        return CloudWriteResult(CloudWriteOutcome.failed, message: state.error);
      }
      return await uploadSnapshot(reason: 'auto-merge');
    } catch (error, stack) {
      if (!_isCurrent(user.id, epoch)) {
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      developer.log('Cloud merge failed', error: error, stackTrace: stack);
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        pendingUpload: true,
        error: 'Could not merge local and cloud changes: $error',
      );
      return CloudWriteResult(CloudWriteOutcome.failed, message: '$error');
    }
  }

  Future<bool> _applyMergeWithCloud({
    required String userId,
    required int epoch,
    required CloudSyncMetadata currentMetadata,
    required LedgerState cloudLedger,
    required CloudWriteState verifiedVersion,
    required Map<String, dynamic> restoreData,
    int? expectedLocalRevision,
  }) async {
    // Retry up to 3 times if a background notification/SMS capture updates
    // the local wallet while we are merging with the cloud snapshot.
    for (var attempt = 0; attempt < 3; attempt++) {
      final localLedger = _ref.read(ledgerProvider);
      final localRevision = attempt == 0 && expectedLocalRevision != null
          ? expectedLocalRevision
          : localLedger.localRevision;
      final localOwner = localLedger.userId.trim();
      final alignedLocal = localLedger.userId == userId
          ? localLedger
          : (localOwner.isEmpty || localOwner == 'local-user')
          ? await rekeyLedgerForOwner(localLedger, userId)
          : localLedger.copyWith(userId: userId);
      _ensureCurrent(userId, epoch);
      final alignedCloud = cloudLedger.userId == userId
          ? cloudLedger
          : cloudLedger.copyWith(userId: userId);

      final differing = detectLedgerMergeConflicts(
        cloud: alignedCloud,
        local: alignedLocal,
      );
      if (differing.isNotEmpty) {
        debugPrint('Merging ${differing.length} differing record(s).');
      }

      final base = await CloudSyncMetadata.loadBase(userId);
      _ensureCurrent(userId, epoch);
      if (_localWalletUnreadable) {
        throw StateError(localWalletUnreadableSyncMessage);
      }
      final mergedLedger = normalizeLedgerState(
        mergeLedgerStates(
          cloud: alignedCloud,
          local: alignedLocal,
          base: base,
          preferLocal: true,
        ),
        forceFullCategoryReferenceScan: true,
      );
      _ensureCurrent(userId, epoch);

      try {
        await _ledger.restoreLedgerState(
          mergedLedger,
          expectedUserId: userId,
          expectedLocalRevision: localRevision,
          allowUnsyncedMerge: true,
        );
        break;
      } on StateError catch (e) {
        if (attempt == 2 || !e.message.contains('local wallet changed')) {
          rethrow;
        }
        debugPrint(
          '_applyMergeWithCloud: local wallet changed mid-merge (attempt ${attempt + 1}), re-merging live state',
        );
      }
    }
    _ensureCurrent(userId, epoch);

    final prefs = await SharedPreferences.getInstance();
    _ensureCurrent(userId, epoch);
    if (!await prefs.setBool('has_unsynced_changes', true)) {
      throw StateError('Could not mark merged changes unsynced.');
    }
    if (!await prefs.setString(
      'last_local_modified_at',
      DateTime.now().toUtc().toIso8601String(),
    )) {
      throw StateError('Could not record merge modification timestamp.');
    }
    _ensureCurrent(userId, epoch);

    final syncSettings = restoreData['syncSettings'] as Map<String, dynamic>?;
    int? restoredInterval = currentMetadata.syncIntervalHours;
    if (syncSettings != null && syncSettings.containsKey('syncIntervalHours')) {
      restoredInterval = syncSettings['syncIntervalHours'] as int?;
    }

    final newMetadata = currentMetadata.copyWith(
      userId: userId,
      lastPulledAt: DateTime.now().toIso8601String(),
      lastCloudRevision:
          verifiedVersion.cloudRevision ?? currentMetadata.lastCloudRevision,
      lastObservedCloudUpdatedAt: verifiedVersion.updatedAt != null
          ? verifiedVersion.updatedAt!.toUtc().toIso8601String()
          : currentMetadata.lastObservedCloudUpdatedAt,
      syncIntervalHours: restoredInterval,
    );
    await newMetadata.save();
    _ensureCurrent(userId, epoch);
    await CloudSyncMetadata.saveBase(
      userId,
      await compute(ledgerFingerprint, cloudLedger.copyWith(userId: userId)),
    );
    _ensureCurrent(userId, epoch);

    state = state.copyWith(
      phase: CloudSyncPhase.idle,
      metadata: newMetadata,
      progress: 1.0,
      error: null,
      hasCloudWallet: true,
      pendingUpload: true,
      cloudTransactionCount: cloudLedger.transactions.length,
      cloudAccountCount: cloudLedger.accounts.length,
      cloudLatestTransactionAt: getLatestTransactionDate(cloudLedger),
    );
    return true;
  }

  /// Explicitly discard local unsynced changes and restore the current cloud
  /// snapshot. The caller must obtain confirmation before invoking this.
  Future<void> useCloudCopy() async {
    if (state.accountDeletionPending) return;
    final user = _ref.read(authControllerProvider).user;
    if (user == null || state.phase == CloudSyncPhase.disabled) return;
    final epoch = _syncEpoch;
    final expectedRevision = _ledger.changeVersion;
    if (state.phase == CloudSyncPhase.checking ||
        state.phase == CloudSyncPhase.restoring ||
        state.phase == CloudSyncPhase.uploading) {
      return;
    }
    try {
      final metadata = state.metadata ?? await CloudSyncMetadata.load();
      _ensureCurrent(user.id, epoch);
      await _ledger.prepareCloudReplacement(expectedRevision, user.id);
      _ensureCurrent(user.id, epoch);
      final replaced = await _restoreFromCloud(
        user.id,
        metadata,
        expectedLocalRevision: expectedRevision,
        discardLocalChanges: true,
      );
      if (!replaced && _isCurrent(user.id, epoch) && !isReadOnlyClient) {
        // The unsynced flag is only cleared once the cloud copy is applied,
        // so any local edits are still waiting to be uploaded.
        final prefs = await SharedPreferences.getInstance();
        if (_isCurrent(user.id, epoch)) {
          state = state.copyWith(
            pendingUpload: prefs.getBool('has_unsynced_changes') ?? false,
          );
        }
      }
    } catch (error, stack) {
      if (!_isCurrent(user.id, epoch)) return;
      developer.log(
        'Cloud replacement failed',
        error: error,
        stackTrace: stack,
      );
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        pendingUpload: !isReadOnlyClient,
        error: 'Could not replace the local wallet: $error',
      );
    }
  }

  /// Queries Google Cloud Firestore directly from the server (bypassing local cache)
  /// to verify the live backup status, cloud revision, chunk count, and transaction count.
  Future<void> verifyCloudBackup() async {
    final user = _ref.read(authControllerProvider).user;
    if (user == null) {
      state = state.copyWith(
        cloudVerificationStatus: 'Please sign in to verify your cloud backup.',
      );
      return;
    }

    final epoch = _syncEpoch;
    state = state.copyWith(
      isVerifyingCloud: true,
      cloudVerificationStatus: 'Contacting Google Cloud Firestore…',
    );

    try {
      final userDoc = await _firestore
          .doc('users/${user.id}')
          .get(const GetOptions(source: Source.server))
          .timeout(cloudSyncReadTimeout);
      _ensureCurrent(user.id, epoch);

      if (!userDoc.exists) {
        state = state.copyWith(
          isVerifyingCloud: false,
          cloudVerificationStatus:
              'No cloud wallet found in Firebase for this account.',
        );
        return;
      }

      final userData = userDoc.data() ?? {};
      final preCloudState = _cloudWriteStateFromDocData(userDoc.data());
      final cloudRevision = userData['cloudRevision'] as int?;
      DateTime? cloudUpdatedAt;
      final rawUpdated = userData['updatedAt'];
      if (rawUpdated is Timestamp) {
        cloudUpdatedAt = rawUpdated.toDate().toLocal();
      } else if (rawUpdated is String) {
        cloudUpdatedAt = DateTime.tryParse(rawUpdated)?.toLocal();
      }

      final chunksSnap = await _firestore
          .collection('users/${user.id}/wallet_backups')
          .get(const GetOptions(source: Source.server))
          .timeout(cloudSyncReadTimeout);
      _ensureCurrent(user.id, epoch);

      if (chunksSnap.docs.isEmpty) {
        state = state.copyWith(
          isVerifyingCloud: false,
          verifiedCloudRevision: cloudRevision,
          verifiedCloudUpdatedAt: cloudUpdatedAt,
          verifiedCloudChunkCount: 0,
          cloudVerificationStatus:
              'User record exists (rev #$cloudRevision), but no backup chunks found.',
        );
        return;
      }

      final sortedDocs = chunksSnap.docs.toList()
        ..sort((a, b) {
          final rawA = a.data()['index'];
          final rawB = b.data()['index'];
          final idxA = rawA is int ? rawA : -1;
          final idxB = rawB is int ? rawB : -1;
          return idxA.compareTo(idxB);
        });

      final compressedBytes = <int>[];
      for (
        var expectedIndex = 0;
        expectedIndex < sortedDocs.length;
        expectedIndex++
      ) {
        final doc = sortedDocs[expectedIndex];
        final data = doc.data();
        final idx = data['index'];
        final blob = data['data'];
        if (idx is! int ||
            idx != expectedIndex ||
            blob is! Blob ||
            blob.bytes.isEmpty) {
          throw FormatException(
            'Cloud backup chunk sequence is corrupt or incomplete at index $expectedIndex (doc ${doc.id}).',
          );
        }
        compressedBytes.addAll(blob.bytes);
      }

      final decompressedBytes = _decodeGzipBytes(compressedBytes);
      _ensureCurrent(user.id, epoch);
      final postUserDoc = await _firestore
          .doc('users/${user.id}')
          .get(const GetOptions(source: Source.server))
          .timeout(cloudSyncReadTimeout);
      _ensureCurrent(user.id, epoch);
      final postCloudState = _cloudWriteStateFromDocData(postUserDoc.data());
      if (!isCloudSyncVersionStable(
        before: preCloudState,
        after: postCloudState,
      )) {
        state = state.copyWith(
          isVerifyingCloud: false,
          cloudVerificationStatus:
              'Cloud wallet updated while verifying. Please verify again.',
        );
        return;
      }
      final jsonPayload = utf8.decode(decompressedBytes);
      final data = jsonDecode(jsonPayload) as Map<String, dynamic>;

      final cloudTxList = (data['transactions'] as List?) ?? const [];
      final cloudAccList = (data['accounts'] as List?) ?? const [];
      final cloudTxCount = cloudTxList.length;
      final cloudAccCount = cloudAccList.length;
      final localLedger = _ref.read(ledgerProvider);
      final localTxCount = localLedger.transactions.length;

      final isMatched = (cloudTxCount == localTxCount);
      final status = isMatched
          ? 'Verified on Firebase: $cloudTxCount transactions and $cloudAccCount accounts matched.'
          : 'Verified on Firebase: $cloudTxCount transactions (Device has $localTxCount).';

      state = state.copyWith(
        isVerifyingCloud: false,
        verifiedCloudRevision: cloudRevision,
        verifiedCloudUpdatedAt: cloudUpdatedAt,
        verifiedCloudChunkCount: sortedDocs.length,
        verifiedCloudTransactionCount: cloudTxCount,
        verifiedCloudAccountCount: cloudAccCount,
        cloudVerificationStatus: status,
        lastVerifiedAt: DateTime.now(),
      );
    } catch (e) {
      if (!_isCurrent(user.id, epoch)) return;
      if (kDebugMode) {
        debugPrint('verifyCloudBackup error: ${e.runtimeType}: $e');
      }
      state = state.copyWith(
        isVerifyingCloud: false,
        cloudVerificationStatus:
            'Verification failed. Check your connection and try again.',
      );
    }
  }

  Future<void> _bootstrap(String userId) {
    if (!mounted) return Future<void>.value();
    if (state.accountDeletionPending) return Future<void>.value();
    if (userId == _endingSessionUserId) return Future<void>.value();
    if (!_ref.read(ledgerLoadStateProvider).isReady) {
      // The load-state listener bootstraps once the wallet has opened.
      return Future<void>.value();
    }
    if (_pauseIfLocalWalletUnreadable()) {
      // Keep the recovery screen: never read, merge or replace the cloud
      // wallet from a device whose own wallet could not be opened.
      state = state.copyWith(
        bootstrapComplete: false,
        bootstrappedUserId: null,
      );
      return Future<void>.value();
    }
    final key = (userId, _syncEpoch);
    if (_bootstrapKey == key && _bootstrapTask != null) return _bootstrapTask!;
    final task = _bootstrapForUser(userId, key.$2);
    _bootstrapKey = key;
    _bootstrapTask = task;
    return task.whenComplete(() {
      if (identical(_bootstrapTask, task)) {
        _bootstrapTask = null;
        _bootstrapKey = null;
      }
    });
  }

  Future<void> _bootstrapForUser(String userId, int epoch) async {
    if (state.bootstrappedUserId == userId) return;
    try {
      _ensureCurrent(userId, epoch);
      state = state.copyWith(
        phase: CloudSyncPhase.checking,
        error: null,
        bootstrappedUserId: null,
        bootstrapComplete: false,
        isReadOnly: isReadOnlyClient,
        pendingUpload: isReadOnlyClient ? false : state.pendingUpload,
        block: null,
      );

      await _userDocSubscription?.cancel();
      _ensureCurrent(userId, epoch);
      _userDocSubscription = null;

      var metadata = await CloudSyncMetadata.load();
      _ensureCurrent(userId, epoch);
      final authUser = _ref.read(authControllerProvider).user!;
      await _ledger.setActiveUser(
        LedgerUserIdentity(
          userId: userId,
          email: authUser.email,
          displayName: authUser.displayName,
        ),
      );
      _ensureCurrent(userId, epoch);
      if (_pauseIfLocalWalletUnreadable()) {
        state = state.copyWith(
          bootstrapComplete: false,
          bootstrappedUserId: null,
        );
        return;
      }
      final initialLedger = _ref.read(ledgerProvider);
      final hasDifferentPreviousUser =
          (metadata.userId != null && metadata.userId != userId) ||
          (initialLedger.userId != 'local-user' &&
              initialLedger.userId != userId);
      if (hasDifferentPreviousUser) {
        debugPrint(
          'CloudSync _bootstrap: switching from previous user (${metadata.userId ?? initialLedger.userId}) to $userId. Resetting local session and sync metadata.',
        );
        _localClearInProgress = true;
        try {
          await _ledger.clearLocalWallet(userId: userId);
          _ensureCurrent(userId, epoch);
          final prefs = await SharedPreferences.getInstance();
          _ensureCurrent(userId, epoch);
          if (!await prefs.remove('has_unsynced_changes') ||
              !await prefs.remove('last_local_modified_at')) {
            throw StateError('Could not clear unsynced sync flags.');
          }
        } finally {
          _localClearInProgress = false;
        }
        metadata = CloudSyncMetadata(
          deviceId: metadata.deviceId,
          userId: userId,
        );
        await metadata.save();
        _ensureCurrent(userId, epoch);
      } else if (metadata.userId != userId) {
        metadata = metadata.copyWith(userId: userId);
        await metadata.save();
        _ensureCurrent(userId, epoch);
      }
      state = state.copyWith(metadata: metadata);

      final docs = await Future.wait([
        _firestore
            .doc('users/$userId/metadata/preferences')
            .get(_serverGetOptions)
            .timeout(cloudSyncReadTimeout),
        _firestore
            .doc('users/$userId')
            .get(_serverGetOptions)
            .timeout(cloudSyncReadTimeout),
      ]);
      _ensureCurrent(userId, epoch);
      final prefsDoc = docs[0];
      final userDoc = docs[1];

      // `metadata/preferences` is a legacy, pre-chunked-backup marker that
      // neither the current Flutter client nor the PWA writes anymore — the
      // PWA in particular only ever writes `users/{uid}` and
      // `wallet_backups/chunk_N`. Gating on `prefsDoc.exists` alone would
      // make Flutter blind to any PWA-created (or modern Flutter-created)
      // wallet: an empty local ledger would wrongly fall into the
      // "no cloud data" seed/idle path instead of pulling it, and a
      // non-empty local ledger could seed right over it. `userDoc.exists`
      // is written by every client on every successful upload (chunked or
      // legacy), so it's a strictly more complete "has this account ever
      // synced" signal; `prefsDoc.exists` is kept only as a belt-and-braces
      // fallback for the (practically unreachable today) case of an
      // ancient account that has legacy per-document data but somehow never
      // wrote `users/{uid}` either.
      var walletDataExists = hasCloudWalletData(
        userDocExists: userDoc.exists,
        legacyPreferencesDocExists: prefsDoc.exists,
      );
      final observedCloud = _cloudWriteStateFromDocData(userDoc.data());
      if (userDoc.exists &&
          !prefsDoc.exists &&
          (observedCloud.cloudRevision == null ||
              observedCloud.cloudRevision == 0)) {
        final presence = await Future.wait([
          _firestore
              .collection('users/$userId/wallet_backups')
              .limit(1)
              .get(_serverGetOptions),
          _firestore
              .collection('users/$userId/accounts')
              .limit(1)
              .get(_serverGetOptions),
          _firestore
              .collection('users/$userId/transactions')
              .limit(1)
              .get(_serverGetOptions),
        ]).timeout(cloudSyncReadTimeout);
        _ensureCurrent(userId, epoch);
        walletDataExists = presence.any((snapshot) => snapshot.docs.isNotEmpty);
        if (!walletDataExists) {
          metadata = metadata.copyWith(
            lastCloudRevision: observedCloud.cloudRevision,
            lastObservedCloudUpdatedAt: observedCloud.updatedAt
                ?.toUtc()
                .toIso8601String(),
          );
          await metadata.save();
          _ensureCurrent(userId, epoch);
          state = state.copyWith(metadata: metadata);
        }
      }

      state = state.copyWith(hasCloudWallet: walletDataExists);

      if (isReadOnlyClient) {
        final prefs = await SharedPreferences.getInstance();
        _ensureCurrent(userId, epoch);
        if (!await prefs.remove('has_unsynced_changes') ||
            !await prefs.remove('last_local_modified_at')) {
          throw StateError('Could not clear stale read-only sync flags.');
        }
        _ensureCurrent(userId, epoch);
        state = state.copyWith(isReadOnly: true, pendingUpload: false);
      }

      if (walletDataExists) {
        final cloudState = _cloudWriteStateFromDocData(userDoc.data());
        final lastWriterDeviceId = cloudState.lastWriterDeviceId;
        final cloudUpdatedAt = cloudState.updatedAt;
        final cloudRevision = cloudState.cloudRevision;

        final localLedger = _ref.read(ledgerProvider);
        final hasUserData = _walletHasUserData(localLedger);
        final localLatestTx = getLatestTransactionDate(localLedger);
        final prefs = await SharedPreferences.getInstance();
        _ensureCurrent(userId, epoch);
        final hasUnsyncedChanges = isReadOnlyClient
            ? false
            : (prefs.getBool('has_unsynced_changes') ?? false);
        final localModifiedAtStr = isReadOnlyClient
            ? null
            : prefs.getString('last_local_modified_at');
        final localModifiedAt = localModifiedAtStr != null
            ? DateTime.tryParse(localModifiedAtStr)
            : null;

        state = state.copyWith(
          cloudTransactionCount: cloudState.transactionCount,
          cloudAccountCount: cloudState.accountCount,
          cloudLatestTransactionAt: cloudState.latestTransactionAt,
        );

        debugPrint(
          'CloudSync _bootstrap: userDoc.exists=${userDoc.exists}, lastWriterDeviceId=$lastWriterDeviceId, metadata.deviceId=${metadata.deviceId}, hasUserData=$hasUserData, hasUnsyncedChanges=$hasUnsyncedChanges, localModifiedAt=$localModifiedAt, cloudUpdatedAt=$cloudUpdatedAt, localLatestTx=$localLatestTx, cloudLatestTx=${cloudState.latestTransactionAt}',
        );

        final bool shouldPull = isReadOnlyClient
            ? true
            : shouldPullCloudSnapshot(
                hasLocalUserData: hasUserData,
                hasUnsyncedLocalChanges: hasUnsyncedChanges,
                cloudUpdatedAt: cloudUpdatedAt,
                localModifiedAt: localModifiedAt,
                cloudRevision: cloudRevision,
                lastKnownCloudRevision: metadata.lastCloudRevision,
                cloudLastWriterDeviceId: lastWriterDeviceId,
                localDeviceId: metadata.deviceId,
                localLatestTransactionAt: localLatestTx,
                cloudLatestTransactionAt: cloudState.latestTransactionAt,
              );

        if (shouldPull) {
          // We have cloud data (chunked, via `userDoc`/`wallet_backups`, or
          // the ancient legacy per-document fallback via `prefsDoc` alone —
          // `_restoreFromCloud` itself already handles that fallback
          // regardless of whether `userDoc` exists). Restore it locally.
          await _restoreFromCloud(userId, metadata);
          _ensureCurrent(userId, epoch);
        }

        if (!isReadOnlyClient && !shouldPull && !hasUnsyncedChanges) {
          await CloudSyncMetadata.adoptBaseIfMissing(
            metadata: metadata,
            ledger: localLedger,
          );
          _ensureCurrent(userId, epoch);
        }

        if (!isReadOnlyClient && !shouldPull && hasUnsyncedChanges) {
          state = state.copyWith(
            phase: CloudSyncPhase.idle,
            pendingUpload: true,
          );
        }
      } else {
        // No cloud wallet data of any kind (neither the modern chunked
        // backup nor the legacy per-document collections) — a genuinely
        // fresh account.
        final localNow = _ref.read(ledgerProvider);
        if (!isReadOnlyClient &&
            _walletHasUserData(localNow) &&
            (localNow.userId == userId || localNow.userId == 'local-user')) {
          // No cloud data, but we have local data. Push local to cloud.
          await uploadSnapshot(reason: 'seed');
          _ensureCurrent(userId, epoch);
        } else {
          state = state.copyWith(
            phase: CloudSyncPhase.idle,
            pendingUpload: false,
          );
        }
      }

      _ensureCurrent(userId, epoch);
      state = state.copyWith(
        phase: state.phase == CloudSyncPhase.checking
            ? CloudSyncPhase.idle
            : state.phase,
        bootstrappedUserId: userId,
        bootstrapComplete: true,
      );

      _userDocSubscription = _firestore
          .doc('users/$userId')
          .snapshots()
          .skip(1)
          .listen(
            (snapshot) {
              _handleCloudUpdate(snapshot);
            },
            onError: (e) {
              debugPrint('CloudSync userDoc subscription error: $e');
            },
          );

      unawaited(checkAndTriggerSync());
    } on TimeoutException catch (e) {
      if (!_isCurrent(userId, epoch)) return;
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        error: friendlyCloudSyncError(e),
        errorDetails: '$e',
        bootstrappedUserId: null,
      );
      _scheduleBootstrapRetry(userId, epoch);
    } catch (e) {
      if (!_isCurrent(userId, epoch)) return;
      debugPrint('Cloud sync bootstrap error: $e');
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        error: friendlyCloudSyncError(e),
        errorDetails: '$e',
        bootstrappedUserId: null,
      );
      _scheduleBootstrapRetry(userId, epoch);
    }
  }

  void _scheduleUpload({bool immediate = false, Duration? delay}) {
    if (isReadOnlyClient) {
      state = state.copyWith(pendingUpload: false, isReadOnly: true);
      return;
    }
    state = state.copyWith(pendingUpload: true);
    // A scheduled auto-merge would upload these changes too; keep it.
    if (delay == null) {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
    _uploadTimer?.cancel();
    _uploadTimer = Timer(
      immediate
          ? Duration.zero
          : delay ?? const Duration(milliseconds: uploadDebounceMs),
      () {
        _uploadTimer = null;
        uploadSnapshot(reason: immediate ? 'resume' : 'auto');
      },
    );
  }

  void _scheduleBootstrapRetry(String userId, int epoch) {
    _bootstrapFailureCount++;
    final shift = (_bootstrapFailureCount - 1).clamp(0, 4);
    final delay = Duration(seconds: 15 * (1 << shift));
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!_isCurrent(userId, epoch)) return;
      if (state.phase == CloudSyncPhase.disabled) return;
      if (state.bootstrappedUserId == userId && state.bootstrapComplete) {
        _bootstrapFailureCount = 0;
        return;
      }
      unawaited(_bootstrap(userId));
    });
  }

  void _scheduleUploadRetry(
    String userId,
    int epoch, [
    Duration delay = const Duration(seconds: 15),
  ]) {
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!_isCurrent(userId, epoch)) return;
      if (state.phase == CloudSyncPhase.disabled) return;
      if (!state.pendingUpload) return;
      unawaited(uploadSnapshot(reason: 'retry'));
    });
  }

  Future<CloudWriteResult> uploadSnapshot({required String reason}) {
    if (isReadOnlyClient) {
      if (state.pendingUpload) {
        state = state.copyWith(pendingUpload: false, isReadOnly: true);
      }
      return Future.value(
        const CloudWriteResult(
          CloudWriteOutcome.unavailable,
          message: readOnlyWebUploadMessage,
        ),
      );
    }
    if (state.accountDeletionPending) {
      return Future.value(
        const CloudWriteResult(
          CloudWriteOutcome.unavailable,
          message: 'Account deletion is in progress.',
        ),
      );
    }
    if (_pauseIfLocalWalletUnreadable()) {
      return Future.value(
        const CloudWriteResult(
          CloudWriteOutcome.unavailable,
          message: localWalletUnreadableSyncMessage,
        ),
      );
    }
    final auth = _ref.read(authControllerProvider);
    if (auth.user != null && auth.user!.id == _endingSessionUserId) {
      return Future.value(
        const CloudWriteResult(
          CloudWriteOutcome.unavailable,
          message: 'Signing out.',
        ),
      );
    }
    if (!cloudWritesAllowed(
      localOnlyMode: auth.isLocalOnly,
      signedInUserId: auth.user?.id,
      readOnlyClient: isReadOnlyClient,
    )) {
      return Future.value(
        CloudWriteResult(
          CloudWriteOutcome.unavailable,
          message: auth.isLocalOnly ? offlineModeSyncDisabledReason : null,
        ),
      );
    }
    final running = _uploadTask;
    if (running != null) {
      if (reason != 'user-overwrite') return running;
      return running.then((_) {
        if (!mounted || state.accountDeletionPending) {
          return const CloudWriteResult(CloudWriteOutcome.unavailable);
        }
        return uploadSnapshot(reason: reason);
      });
    }
    final task = _uploadSnapshot(reason: reason);
    _uploadTask = task;
    return task.whenComplete(() {
      if (identical(_uploadTask, task)) _uploadTask = null;
    });
  }

  Future<CloudWriteResult> _uploadSnapshot({required String reason}) async {
    final user = _ref.read(authControllerProvider).user;
    if (user == null) {
      return const CloudWriteResult(CloudWriteOutcome.unavailable);
    }
    if (_pauseIfLocalWalletUnreadable()) {
      return const CloudWriteResult(
        CloudWriteOutcome.unavailable,
        message: localWalletUnreadableSyncMessage,
      );
    }
    final epoch = _syncEpoch;

    // Safety guard against clobbering an existing cloud wallet from onboarding / seed
    if ((reason == 'onboarding' || reason == 'seed') && state.hasCloudWallet) {
      debugPrint(
        'uploadSnapshot: blocked $reason from overwriting existing cloud wallet',
      );
      state = state.copyWith(phase: CloudSyncPhase.idle);
      unawaited(fullSync(reason: 'cloud_wallet_protection'));
      return const CloudWriteResult(CloudWriteOutcome.deferred);
    }

    final currentLedger = _ref.read(ledgerProvider);
    final isLocalEmpty = !hasWalletUserData(currentLedger);
    final metadataBaseline = state.metadata;
    final knownEmptyMutation = canUploadEmptyCloudSnapshot(
      bootstrappedForUser:
          state.bootstrapComplete &&
          state.bootstrappedUserId == user.id &&
          currentLedger.userId == user.id &&
          metadataBaseline?.userId == user.id,
      hasCloudBaseline:
          metadataBaseline?.lastCloudRevision != null ||
          DateTime.tryParse(
                metadataBaseline?.lastObservedCloudUpdatedAt ?? '',
              ) !=
              null,
      localRevision: currentLedger.localRevision,
      hasAuthoritativeEmptyWallet: currentLedger.hasAuthoritativeEmptyWallet,
    );
    if (isLocalEmpty &&
        !currentLedger.hasAuthoritativeEmptyWallet &&
        reason != 'user-overwrite') {
      state = state.copyWith(
        pendingUpload: true,
        block: state.hasCloudWallet
            ? const CloudSyncBlock(
                CloudSyncBlockKind.emptyLocalWallet,
                emptyLocalWalletSyncMessage,
              )
            : state.block,
      );
      return const CloudWriteResult(
        CloudWriteOutcome.deferred,
        message: 'Finish wallet setup or explicitly confirm an empty cloud replacement.',
      );
    }
    if (isLocalEmpty &&
        state.hasCloudWallet &&
        reason != 'user-overwrite' &&
        !knownEmptyMutation) {
      debugPrint(
        'uploadSnapshot: blocked $reason because local ledger is empty while cloud wallet exists',
      );
      state = state.copyWith(
        phase: CloudSyncPhase.idle,
        pendingUpload: true,
        block: const CloudSyncBlock(
          CloudSyncBlockKind.emptyLocalWallet,
          emptyLocalWalletSyncMessage,
        ),
      );
      return const CloudWriteResult(
        CloudWriteOutcome.deferred,
        message: emptyLocalWalletSyncMessage,
      );
    }

    if (reason == 'auto' || reason == 'retry') {
      if (state.phase == CloudSyncPhase.checking ||
          state.phase == CloudSyncPhase.restoring) {
        state = state.copyWith(pendingUpload: true);
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (nowMs < _uploadCircuitOpenUntil) {
        state = state.copyWith(pendingUpload: true);
        _scheduleUploadRetry(
          user.id,
          epoch,
          Duration(milliseconds: _uploadCircuitOpenUntil - nowMs + 250),
        );
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
    }

    try {
      final currentLedger = _ref.read(ledgerProvider);
      var metadata = state.metadata ?? await CloudSyncMetadata.load();
      _ensureCurrent(user.id, epoch);
      if (currentLedger.userId != user.id) {
        state = state.copyWith(
          phase: CloudSyncPhase.error,
          pendingUpload: true,
          error: 'The wallet owner changed before upload. Nothing was sent.',
        );
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      final uploadedRevision = currentLedger.localRevision;

      final uploadedFingerprint = await compute(
        ledgerFingerprint,
        currentLedger,
      );
      _ensureCurrent(user.id, epoch);
      if (reason != 'user-overwrite' && reason != 'user-confirmed-deletions') {
        final base = await CloudSyncMetadata.loadBase(user.id);
        _ensureCurrent(user.id, epoch);
        if (base != null) {
          final removed = countDeletedMoneyRecords(base, uploadedFingerprint);
          if (isMassDeletion(deleted: removed.deleted, total: removed.total)) {
            final message =
                'Sync is paused because this upload would delete '
                '${removed.deleted} of ${removed.total} accounts and entries '
                'from your cloud wallet. Confirm the upload on the Sync '
                'screen if you meant to delete them, or use the cloud copy.';
            state = state.copyWith(
              phase: CloudSyncPhase.idle,
              pendingUpload: true,
              block: CloudSyncBlock(CloudSyncBlockKind.massDeletion, message),
            );
            return CloudWriteResult(
              CloudWriteOutcome.deferred,
              message: message,
            );
          }
        }
      }

      state = state.copyWith(
        pendingUpload: false,
        phase: CloudSyncPhase.uploading,
        error: null,
      );

      final userRef = _firestore.doc('users/${user.id}');

      // Baseline for the conflict check: what this device's *in-memory
      // ledger* (about to be serialized below) is actually known to be
      // consistent with — i.e. the cloud state observed at the last
      // successful push or pull — not a value read fresh right before this
      // write attempt. A fresh pre-write read would reflect any remote
      // write that landed between this ledger being loaded and this upload
      // starting, and comparing against *that* would make the conflict
      // check see "no change" even though this ledger doesn't actually
      // contain whatever just landed remotely, silently clobbering it.
      final expectedState = CloudWriteState(
        cloudRevision: metadata.lastCloudRevision,
        updatedAt: metadata.lastObservedCloudUpdatedAt != null
            ? DateTime.tryParse(metadata.lastObservedCloudUpdatedAt!)?.toUtc()
            : null,
      );

      final encodedData = await compute(_encodeCloudSnapshotData, (
        currentLedger,
        {'syncIntervalHours': metadata.syncIntervalHours},
      ));
      _ensureCurrent(user.id, epoch);

      final jsonStr = jsonEncode(encodedData);
      final bytes = utf8.encode(jsonStr);
      final compressedBytes = const GZipEncoder().encode(bytes);

      const chunkSize = 900 * 1024; // 900 KB limit for Firestore Blobs
      final chunks = <Uint8List>[];
      for (var i = 0; i < compressedBytes.length; i += chunkSize) {
        final end = (i + chunkSize < compressedBytes.length)
            ? i + chunkSize
            : compressedBytes.length;
        chunks.add(Uint8List.fromList(compressedBytes.sublist(i, end)));
      }

      // Discover existing trailing chunks to prune *before* the transaction
      // (Firestore transactions can't run collection queries, only get()
      // individual doc refs) so we can enforce the write-count ceiling up
      // front and pass exact doc refs into the transaction to delete.
      final existingChunksSnapshot = await _firestore
          .collection('users/${user.id}/wallet_backups')
          .get(_serverGetOptions);
      _ensureCurrent(user.id, epoch);
      final existingChunkIndices = <int>[];
      for (final doc in existingChunksSnapshot.docs) {
        final match = RegExp(r'^chunk_(\d+)$').firstMatch(doc.id);
        final index = match != null ? int.tryParse(match.group(1)!) : null;
        if (index != null) existingChunkIndices.add(index);
      }
      final staleChunkIndices = staleCloudSyncChunkIndices(
        existingChunkIndices: existingChunkIndices,
        newChunkCount: chunks.length,
      );

      ensureWithinCloudSyncWriteBudget(
        newChunkCount: chunks.length,
        staleChunkCount: staleChunkIndices.length,
        totalBytes: compressedBytes.length,
      );

      // Captured once, client-side, right before the transaction — and
      // written verbatim as `users/{uid}.updatedAt` below — instead of
      // `FieldValue.serverTimestamp()`. A server timestamp resolves lazily
      // on the server and is never visible to this client, so persisting
      // "now" as an approximation of it after commit would always be a
      // slightly different value than what actually landed; since the
      // conflict/version-stability checks now compare `updatedAt` for
      // *exact* equality even when `cloudRevision` matches (to catch an old
      // client bumping only `updatedAt`), that mismatch would make this
      // device's own next upload look like a conflict against itself. Using
      // one concrete `Timestamp` for both the write and the persisted
      // baseline makes the round trip exact, so a genuine self-comparison
      // never false-positives.
      //
      // Normalized to millisecond precision — `DateTime.now()` (and
      // `Timestamp.now()`, which derives from it) carries microsecond
      // precision on Dart, but the PWA's Firestore JS SDK `Timestamp.now()`
      // is built from `Date.now()`, which is millisecond-only. Writing a
      // sub-millisecond-precision value here would make an old
      // `FieldValue.serverTimestamp()` write from another client (which
      // Firestore *does* resolve with full precision server-side) merely
      // *coincidentally* line up with a microsecond-truncated comparison,
      // while making it impossible for the two clients to ever agree
      // bit-for-bit on a value either of them captured client-side.
      // Truncating to milliseconds on both sides keeps "exact equality"
      // well-defined across clients, and any other writer's timestamp
      // landing at a different moment (even a different millisecond) is
      // still observably different, so the conflict check still fires.
      final writeTimestamp = Timestamp.fromMillisecondsSinceEpoch(
        DateTime.now().millisecondsSinceEpoch,
      );

      final nextRevision = await _firestore
          .runTransaction<int>((transaction) async {
            _ensureCurrent(user.id, epoch);
            final liveSnap = await transaction.get(userRef);
            _ensureCurrent(user.id, epoch);
            final liveState = _cloudWriteStateFromDocData(liveSnap.data());

            if (hasCloudSyncConflict(
              expected: expectedState,
              live: liveState,
            )) {
              throw CloudSyncConflictException(
                'Wallet changed during overwrite. Nothing was replaced. '
                'Review the latest cloud state and try again.',
                expectedState,
                liveState,
              );
            }

            final revision = nextCloudRevision(liveState.cloudRevision);
            final userDocPayload = buildSanitizedUserDocument(
              liveData: liveSnap.data(),
              email: user.email,
              displayName: user.displayName,
              updatedAt: writeTimestamp,
              deviceId: metadata.deviceId,
              cloudRevision: revision,
              isValidTimestamp: (value) => value is Timestamp,
            );

            transaction.set(userRef, userDocPayload);

            for (var i = 0; i < chunks.length; i++) {
              transaction.set(
                _firestore.doc('users/${user.id}/wallet_backups/chunk_$i'),
                {
                  'index': i,
                  'data': Blob(chunks[i]),
                  'updatedAt': FieldValue.serverTimestamp(),
                },
              );
            }
            for (final index in staleChunkIndices) {
              transaction.delete(
                _firestore.doc('users/${user.id}/wallet_backups/chunk_$index'),
              );
            }

            return revision;
          })
          .timeout(cloudSyncReadTimeout);
      _ensureCurrent(user.id, epoch);
      final clean = await _ledger.acknowledgeUploadedVersion(uploadedRevision);
      _ensureCurrent(user.id, epoch);

      final now = DateTime.now().toIso8601String();
      metadata = metadata.copyWith(
        userId: user.id,
        lastPushedAt: now,
        lastCloudRevision: nextRevision,
        // The exact same millisecond-precision `Timestamp` just committed as
        // `users/{uid}.updatedAt` (converted through `.toDate().toUtc()` the
        // same way `_cloudWriteStateFromDocData` does when reading it back),
        // not a separately-captured `DateTime.now()` approximation — see the
        // comment above `writeTimestamp` for why an approximation, or a
        // sub-millisecond-precision value, would make this device's own next
        // upload falsely conflict with itself (or with a PWA-written
        // timestamp of matching millisecond but no finer precision).
        lastObservedCloudUpdatedAt: writeTimestamp
            .toDate()
            .toUtc()
            .toIso8601String(),
        syncIntervalHours: state.metadata == null
            ? metadata.syncIntervalHours
            : state.metadata!.syncIntervalHours,
      );
      await metadata.save();
      _ensureCurrent(user.id, epoch);
      await CloudSyncMetadata.saveBase(user.id, uploadedFingerprint);
      _ensureCurrent(user.id, epoch);

      _uploadFailureCount = 0;
      _uploadCircuitOpenUntil = 0;
      _bootstrapFailureCount = 0;
      _autoMergeAttemptCount = 0;
      state = state.copyWith(
        phase: CloudSyncPhase.idle,
        metadata: metadata,
        pendingUpload: !clean,
        block: null,
      );
      unawaited(checkAndTriggerSync());
      debugPrint(
        'uploadSnapshot: completed successfully! revision=$nextRevision',
      );
      return CloudWriteResult(
        CloudWriteOutcome.uploaded,
        localRevision: uploadedRevision,
        remoteRevision: nextRevision,
      );
    } on CloudSyncConflictException catch (e) {
      if (!_isCurrent(user.id, epoch)) {
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      debugPrint(
        'uploadSnapshot: conflict detected ($e), resolving without blind retry',
      );
      // Never blindly retry the same stale write — see
      // `CloudSyncConflictResolution`'s doc comment in
      // `cloud_sync_write_guard.dart` for why the previous
      // `unawaited(fullSync(reason: 'conflict-recheck'))` here could recurse
      // indefinitely. `_resolveUploadConflict` below merges or pulls first,
      // with backoff, instead of re-sending the same snapshot.
      if (reason == 'user-overwrite') {
        state = state.copyWith(
          pendingUpload: true,
          phase: CloudSyncPhase.error,
          error: e.message,
          errorDetails: e.technicalDetails,
        );
      } else {
        state = state.copyWith(
          pendingUpload: true,
          phase: CloudSyncPhase.idle,
          error: null,
        );
        unawaited(_resolveUploadConflict(user.id));
        return CloudWriteResult(CloudWriteOutcome.failed, message: e.message);
      }
    } on CloudSyncOversizeException catch (e) {
      if (!_isCurrent(user.id, epoch)) {
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      debugPrint('uploadSnapshot: oversize snapshot ($e)');
      // Retrying automatically cannot fix this; surface it distinctly and
      // don't schedule another attempt until the underlying data shrinks.
      state = state.copyWith(
        pendingUpload: false,
        phase: CloudSyncPhase.error,
        error: '$e',
      );
    } on CloudSyncRevisionOverflowException catch (e) {
      if (!_isCurrent(user.id, epoch)) {
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      debugPrint('uploadSnapshot: cloudRevision overflow ($e)');
      // Practically unreachable (2^31-1 successful syncs), but retrying
      // automatically cannot fix this either — surface it distinctly rather
      // than let it hit Firestore rules' int32 bound and come back as an
      // opaque permission-denied rejection.
      state = state.copyWith(
        pendingUpload: false,
        phase: CloudSyncPhase.error,
        error: '$e',
      );
    } on TimeoutException catch (e) {
      if (!_isCurrent(user.id, epoch)) {
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      debugPrint('uploadSnapshot: timeout exception, fetching actual error...');
      _uploadFailureCount++;
      if (_uploadFailureCount >= uploadFailureCircuitBreakerThreshold) {
        final shift =
            (_uploadFailureCount - uploadFailureCircuitBreakerThreshold).clamp(
              0,
              4,
            );
        _uploadCircuitOpenUntil =
            DateTime.now().millisecondsSinceEpoch +
            (uploadCircuitBreakerMs * (1 << shift));
      }
      state = state.copyWith(
        pendingUpload: true,
        phase: CloudSyncPhase.error,
        error: friendlyCloudSyncError(e),
        errorDetails: '$e',
      );
      _scheduleUploadRetry(user.id, epoch);
    } catch (e) {
      if (!_isCurrent(user.id, epoch)) {
        return const CloudWriteResult(CloudWriteOutcome.deferred);
      }
      debugPrint('uploadSnapshot: caught error $e');
      _uploadFailureCount++;
      if (_uploadFailureCount >= uploadFailureCircuitBreakerThreshold) {
        final shift =
            (_uploadFailureCount - uploadFailureCircuitBreakerThreshold).clamp(
              0,
              4,
            );
        _uploadCircuitOpenUntil =
            DateTime.now().millisecondsSinceEpoch +
            (uploadCircuitBreakerMs * (1 << shift));
      }
      state = state.copyWith(
        pendingUpload: true,
        phase: CloudSyncPhase.error,
        error: friendlyCloudSyncError(e),
        errorDetails: '$e',
      );
      _scheduleUploadRetry(user.id, epoch);
    }
    return CloudWriteResult(CloudWriteOutcome.failed, message: state.error);
  }

  /// Resolves an `uploadSnapshot()` conflict without ever blindly retrying
  /// the same stale write and without ever pulling over unsynced local
  /// edits — see the comment above [CloudSyncConflictResolution].
  ///
  /// Re-reads the live cloud state fresh (the conflict may already be
  /// resolved, or superseded again, by the time this runs), feeds it
  /// through the same [shouldPullCloudSnapshot] signal `fullSync`/
  /// `_bootstrap` use, then [resolveCloudSyncConflict] to decide what to do.
  /// That decision has no "push again" outcome, so this method can never
  /// recurse back into `uploadSnapshot()`.
  Future<void> _resolveUploadConflict(String userId) async {
    final epoch = _syncEpoch;
    try {
      final metadata = state.metadata ?? await CloudSyncMetadata.load();
      _ensureCurrent(userId, epoch);

      final userDoc = await _firestore
          .doc('users/$userId')
          .get(_serverGetOptions)
          .timeout(cloudSyncReadTimeout);
      _ensureCurrent(userId, epoch);
      final cloudState = _cloudWriteStateFromDocData(userDoc.data());

      final localLedger = _ref.read(ledgerProvider);
      final localLatestTx = getLatestTransactionDate(localLedger);
      final prefs = await SharedPreferences.getInstance();
      _ensureCurrent(userId, epoch);
      final hasUnsyncedChanges = prefs.getBool('has_unsynced_changes') ?? false;
      final localModifiedAtStr = prefs.getString('last_local_modified_at');
      final localModifiedAt = localModifiedAtStr != null
          ? DateTime.tryParse(localModifiedAtStr)
          : null;

      state = state.copyWith(
        cloudTransactionCount: cloudState.transactionCount,
        cloudAccountCount: cloudState.accountCount,
        cloudLatestTransactionAt: cloudState.latestTransactionAt,
      );

      final shouldPull =
          userDoc.exists &&
          shouldPullCloudSnapshot(
            hasLocalUserData: _walletHasUserData(localLedger),
            hasUnsyncedLocalChanges: hasUnsyncedChanges,
            cloudUpdatedAt: cloudState.updatedAt,
            localModifiedAt: localModifiedAt,
            cloudRevision: cloudState.cloudRevision,
            lastKnownCloudRevision: metadata.lastCloudRevision,
            cloudLastWriterDeviceId: cloudState.lastWriterDeviceId,
            localDeviceId: metadata.deviceId,
            localLatestTransactionAt: localLatestTx,
            cloudLatestTransactionAt: cloudState.latestTransactionAt,
          );

      final resolution = resolveCloudSyncConflict(
        hasUnsyncedLocalChanges: hasUnsyncedChanges,
        shouldPull: shouldPull,
      );

      // Wait for the enclosing uploadSnapshot task to clear `_uploadTask`.
      try {
        await _uploadTask;
      } catch (error) {
        debugPrint('Upload failed before auto-resolve: ${error.runtimeType}');
      }
      _ensureCurrent(userId, epoch);

      if (resolution ==
          CloudSyncConflictResolution.preserveLocalAndSurfaceConflict) {
        _scheduleAutoMerge(userId, epoch);
      } else if (userDoc.exists) {
        // Nothing local to lose, so adopt the newer cloud copy.
        await _restoreFromCloud(userId, metadata);
      }
    } catch (e) {
      if (!_isCurrent(userId, epoch)) return;
      debugPrint('_resolveUploadConflict: re-check failed ($e)');
      _scheduleAutoMerge(userId, epoch);
    }
  }

  /// Merges and uploads again, backing off from immediately to five minutes
  /// while conflicts or failures continue. A successful upload resets it.
  void _scheduleAutoMerge(String userId, int epoch) {
    if (isReadOnlyClient) return;
    final attempt = _autoMergeAttemptCount++;
    final delay = autoMergeDelay(attempt);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () async {
      _retryTimer = null;
      if (!_isCurrent(userId, epoch)) return;
      if (state.phase == CloudSyncPhase.disabled) return;
      debugPrint('Auto-merging local and cloud changes (attempt $attempt)');
      final result = await mergeWithCloud();
      if (!_isCurrent(userId, epoch)) return;
      if (result.outcome != CloudWriteOutcome.uploaded && _retryTimer == null) {
        _scheduleAutoMerge(userId, epoch);
      }
    });
  }

  /// Downloads the cloud wallet and applies it, merging when this device has
  /// unsynced edits unless [discardLocalChanges] (the user chose the cloud
  /// copy). Returns whether the cloud copy was applied.
  Future<bool> _restoreFromCloud(
    String userId,
    CloudSyncMetadata currentMetadata, {
    int? expectedLocalRevision,
    bool discardLocalChanges = false,
  }) async {
    if (!discardLocalChanges && _pauseIfLocalWalletUnreadable()) {
      return false;
    }
    final epoch = _syncEpoch;
    final localRevision =
        expectedLocalRevision ?? _ref.read(ledgerProvider).localRevision;
    state = state.copyWith(phase: CloudSyncPhase.restoring, error: null);
    try {
      // Bracket the bulk chunk/legacy-collection download with two cheap
      // `users/{uid}` version reads, retrying the whole cycle if they
      // disagree — otherwise, if another atomic snapshot write lands while
      // the download is in flight, the downloaded content and the
      // `cloudRevision`/`updatedAt` we'd record as "what we just synced to"
      // could describe two different versions (e.g. we download the OLD
      // chunks but record the NEW cloudRevision, or vice versa).
      final (
        restoreData,
        verifiedVersion,
      ) = await readCloudSyncVersionConsistent<Map<String, dynamic>>(
        readVersionToken: () async {
          final snap = await _firestore
              .doc('users/$userId')
              .get(_serverGetOptions)
              .timeout(cloudSyncReadTimeout);
          return _cloudWriteStateFromDocData(snap.data());
        },
        fetchPayload: () =>
            _fetchCloudRestoreData(userId, options: _serverGetOptions),
      );
      _ensureCurrent(userId, epoch);
      final cloudUpdatedAt = verifiedVersion.updatedAt;
      final cloudRevision = verifiedVersion.cloudRevision;

      state = state.copyWith(
        progressMessage: 'Loading transactions...',
        progress: 0.95,
      );
      final ledger = await compute(_parseCloudRestoreData, restoreData);
      _ensureCurrent(userId, epoch);

      final prefs = await SharedPreferences.getInstance();
      _ensureCurrent(userId, epoch);
      if (isReadOnlyClient) {
        if (!await prefs.remove('has_unsynced_changes') ||
            !await prefs.remove('last_local_modified_at')) {
          throw StateError('Could not clear stale read-only sync flags.');
        }
        _ensureCurrent(userId, epoch);
      }
      final hasUnsyncedChanges = isReadOnlyClient || discardLocalChanges
          ? false
          : (prefs.getBool('has_unsynced_changes') ?? false);

      // `readCloudSyncVersionConsistent` above already positively verified
      // `ledger` accurately reflects this specific cloud revision — it is
      // not a heuristic guess, it *is* the current cloud state. The only
      // thing left worth protecting is this device's own unsynced edits: a
      // legitimate deletion (or an emptied wallet) must be allowed through
      // even though it has fewer transactions than local — the previous
      // count/timestamp heuristic (`LedgerState.isIncomingLedgerSafer`)
      // rejected exactly that case, permanently preventing deletions from
      // ever syncing down to this device.
      if (!shouldAcceptCloudRestore(
        hasUnsyncedLocalChanges: hasUnsyncedChanges,
      )) {
        debugPrint(
          '_restoreFromCloud: unsynced local changes present; auto-merging with cloud snapshot',
        );
        final merged = await _applyMergeWithCloud(
          userId: userId,
          epoch: epoch,
          currentMetadata: currentMetadata,
          cloudLedger: ledger,
          verifiedVersion: verifiedVersion,
          restoreData: restoreData,
          expectedLocalRevision: localRevision,
        );
        if (merged) {
          unawaited(
            Future<void>.delayed(Duration.zero, () async {
              if (!_isCurrent(userId, epoch)) return;
              await uploadSnapshot(reason: 'auto-merge');
            }),
          );
        }
        return merged;
      }

      final incomingLatest = getLatestTransactionDate(ledger);
      _ensureCurrent(userId, epoch);
      final appliedRevision = await _ledger.restoreLedgerState(
        ledger,
        expectedUserId: userId,
        expectedLocalRevision: localRevision,
        allowUnsyncedMerge: discardLocalChanges,
      );
      _ensureCurrent(userId, epoch);
      final clean = await _ledger.acknowledgeUploadedVersion(appliedRevision);
      _ensureCurrent(userId, epoch);

      final syncSettings = restoreData['syncSettings'] as Map<String, dynamic>?;
      int? restoredInterval = currentMetadata.syncIntervalHours;
      if (syncSettings != null &&
          syncSettings.containsKey('syncIntervalHours')) {
        restoredInterval = syncSettings['syncIntervalHours'] as int?;
      }

      final newMetadata = currentMetadata.copyWith(
        userId: userId,
        lastPulledAt: DateTime.now().toIso8601String(),
        lastCloudRevision: cloudRevision ?? currentMetadata.lastCloudRevision,
        lastObservedCloudUpdatedAt: cloudUpdatedAt != null
            ? cloudUpdatedAt.toUtc().toIso8601String()
            : currentMetadata.lastObservedCloudUpdatedAt,
        syncIntervalHours: restoredInterval,
      );
      _ensureCurrent(userId, epoch);
      await newMetadata.save();
      _ensureCurrent(userId, epoch);
      if (!isReadOnlyClient) {
        await CloudSyncMetadata.saveBase(
          userId,
          await compute(ledgerFingerprint, ledger.copyWith(userId: userId)),
        );
        _ensureCurrent(userId, epoch);
      }

      state = state.copyWith(
        phase: CloudSyncPhase.idle,
        metadata: newMetadata,
        progress: 1.0,
        error: null,
        hasCloudWallet: true,
        pendingUpload: isReadOnlyClient ? false : !clean,
        isReadOnly: isReadOnlyClient,
        cloudTransactionCount: ledger.transactions.length,
        cloudAccountCount: ledger.accounts.length,
        cloudLatestTransactionAt: incomingLatest,
        block: null,
      );
      if (_pendingRemotePull &&
          _isCurrent(userId, epoch) &&
          state.phase == CloudSyncPhase.idle) {
        _pendingRemotePull = false;
        unawaited(fullSync(reason: 'remote_change'));
      }
      if (!isReadOnlyClient) {
        unawaited(checkAndTriggerSync());
      }
      return true;
    } on CloudSyncUnstableException catch (e) {
      if (!_isCurrent(userId, epoch)) return false;
      developer.log('Firebase restore unstable', error: e);
      state = state.copyWith(phase: CloudSyncPhase.error, error: '$e');
    } catch (e, st) {
      if (!_isCurrent(userId, epoch)) return false;
      developer.log('Firebase restore failed', error: e, stackTrace: st);
      state = state.copyWith(
        phase: CloudSyncPhase.error,
        error: 'Failed to restore your wallet data.',
        errorDetails: '$e',
      );
    }
    return false;
  }

  /// Downloads and decodes the chunked wallet snapshot
  /// (`users/{uid}/wallet_backups/chunk_N`). Missing, partial or damaged
  /// chunks are an error, never an empty or older restore.
  Future<Map<String, dynamic>> _fetchCloudRestoreData(
    String userId, {
    GetOptions? options,
  }) {
    final epoch = _syncEpoch;
    return _fetchCloudRestoreDataFrom(
      _firestore,
      userId,
      ensureCurrent: () => _ensureCurrent(userId, epoch),
      isCurrent: () => _isCurrent(userId, epoch),
      onProgress: (message, progress) {
        state = state.copyWith(progressMessage: message, progress: progress);
      },
      options: options,
    );
  }

  void skipBootstrap() {
    final user = _ref.read(authControllerProvider).user;
    if (user == null) return;

    state = state.copyWith(
      phase: CloudSyncPhase.idle,
      bootstrapComplete: true,
      bootstrappedUserId: user.id,
      hasCloudWallet: false,
      error: 'Restoration skipped. You are working with local data.',
    );
  }

  void retryBootstrap() {
    _syncEpoch++;
    _cancelTimers();
    _uploadFailureCount = 0;
    _uploadCircuitOpenUntil = 0;

    final user = _ref.read(authControllerProvider).user;
    if (user == null) {
      _disableSync();
      return;
    }

    state = state.copyWith(
      phase: CloudSyncPhase.checking,
      error: null,
      disabledReason: null,
      pendingUpload: false,
      bootstrapComplete: false,
      bootstrappedUserId: null,
    );

    final loadState = _ref.read(ledgerLoadStateProvider);
    if (loadState.isReady) {
      _bootstrap(user.id);
    }
  }

  bool _walletHasUserData(LedgerState ledger) => hasWalletUserData(ledger);

  Future<void> _handleCloudUpdate(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) async {
    final user = _ref.read(authControllerProvider).user;
    if (user == null || state.phase == CloudSyncPhase.disabled) return;
    final epoch = _syncEpoch;
    if (snapshot.id != user.id) return;
    if (_localClearInProgress) return;
    if (state.phase == CloudSyncPhase.restoring ||
        state.phase == CloudSyncPhase.checking ||
        state.phase == CloudSyncPhase.uploading) {
      if (isReadOnlyClient) {
        _pendingRemotePull = true;
      }
      return;
    }
    if (!snapshot.exists) return;

    // Reuse the exact same `shouldPullCloudSnapshot()` decision
    // `fullSync()`/`_bootstrap()`/`_resolveUploadConflict()` use, instead of
    // a hand-rolled duplicate — an earlier version of this handler computed
    // its own `isCloudNewer`/`shouldPull` inline and, in doing so, silently
    // dropped the `cloudRevision`-ahead signal entirely (relying on
    // `updatedAt` alone, which clock skew can make an unreliable proxy for
    // "the cloud actually moved forward"). Note this is only the "is it
    // worth checking" decision: the actual apply is still independently
    // gated by `shouldAcceptCloudRestore()` inside `_restoreFromCloud()`,
    // which refuses to overwrite unsynced local edits regardless of what
    // triggered the call.
    final cloudState = _cloudWriteStateFromDocData(snapshot.data());
    if (cloudState.updatedAt == null && cloudState.cloudRevision == null) {
      return;
    }

    final metadata = state.metadata ?? await CloudSyncMetadata.load();
    if (!_isCurrent(user.id, epoch)) return;
    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrent(user.id, epoch)) return;
    if (isReadOnlyClient) {
      if (!await prefs.remove('has_unsynced_changes') ||
          !await prefs.remove('last_local_modified_at')) {
        throw StateError('Could not clear stale read-only sync flags.');
      }
      if (!_isCurrent(user.id, epoch)) return;
    }
    final hasUnsyncedChanges = isReadOnlyClient
        ? false
        : (prefs.getBool('has_unsynced_changes') ?? false);
    final localModifiedAtStr = isReadOnlyClient
        ? null
        : prefs.getString('last_local_modified_at');
    final localModifiedAt = localModifiedAtStr != null
        ? DateTime.tryParse(localModifiedAtStr)
        : null;

    final shouldPull = shouldPullCloudSnapshot(
      hasLocalUserData: _walletHasUserData(_ref.read(ledgerProvider)),
      hasUnsyncedLocalChanges: hasUnsyncedChanges,
      cloudUpdatedAt: cloudState.updatedAt,
      localModifiedAt: localModifiedAt,
      cloudRevision: cloudState.cloudRevision,
      lastKnownCloudRevision: metadata.lastCloudRevision,
      cloudLastWriterDeviceId: cloudState.lastWriterDeviceId,
      localDeviceId: metadata.deviceId,
    );

    if (shouldPull) {
      debugPrint('Real-time sync: Cloud update detected. Pulling changes...');
      await _restoreFromCloud(user.id, metadata);
    }
  }

  @override
  void dispose() {
    _syncEpoch++;
    _deletionWatchGeneration++;
    _deletionSubscription?.cancel();
    _userDocSubscription?.cancel();
    _cancelTimers();
    super.dispose();
  }
}

/// Builds a [CloudWriteState] from a `users/{uid}` document's raw data,
/// tolerating both the legacy string-encoded `updatedAt` and the current
/// server [Timestamp], and a missing/absent `cloudRevision` (old clients).
CloudWriteState _cloudWriteStateFromDocData(Map<String, dynamic>? data) {
  if (data == null) return CloudWriteState.unknown;

  DateTime? updatedAt;
  final updatedAtRaw = data['updatedAt'];
  if (updatedAtRaw is Timestamp) {
    updatedAt = updatedAtRaw.toDate().toUtc();
  } else if (updatedAtRaw is String) {
    updatedAt = DateTime.tryParse(updatedAtRaw)?.toUtc();
  }

  // `transactionCount`, `accountCount`, and `latestTransactionAt` are
  // disallowed on `users/{uid}` by `firestore.rules` and stripped by
  // `buildSanitizedUserDocument`, so do not read them here.
  return CloudWriteState(
    cloudRevision: data['cloudRevision'] as int?,
    updatedAt: updatedAt,
    lastWriterDeviceId: data['lastWriterDeviceId'] as String?,
  );
}

LedgerState _parseCloudRestoreData(Map<String, dynamic> data) {
  final userId = data['userId'] as String;
  final prefsData = data['preferences'] as Map<String, dynamic>?;
  final accountsData = data['accounts'] as List;
  final categoriesData = data['categories'] as List;
  final transactionsData = data['transactions'] as List;
  final captureData = data['captureCandidates'] as List?;
  final importsData = data['importBatches'] as List?;
  final exchangeRatesData = data['exchangeRates'] as List?;

  return normalizeLedgerState(
    emptyLedgerState(userId: userId).copyWith(
      preferences: prefsData != null
          ? preferencesFromJson(prefsData)
          : const LedgerPreferences(),
      accounts: accountsData
          .map((d) => accountFromJson(d as Map<String, dynamic>))
          .toList(),
      categories: categoriesData
          .map((d) => categoryFromJson(d as Map<String, dynamic>))
          .toList(),
      transactions: transactionsData
          .map((d) => transactionFromJson(d as Map<String, dynamic>))
          .toList(),

      captureCandidates:
          captureData
              ?.map((d) => captureCandidateFromJson(d as Map<String, dynamic>))
              .toList() ??
          [],
      importBatches:
          importsData
              ?.map((d) => importBatchFromJson(d as Map<String, dynamic>))
              .toList() ??
          [],
      exchangeRates:
          exchangeRatesData
              ?.map((d) => exchangeRateFromJson(d as Map<String, dynamic>))
              .toList() ??
          [],
    ),
    // Cloud snapshots can arrive from a peer (another device, or the PWA)
    // whose own local state has since diverged — e.g. a category deleted on
    // one device after this snapshot's transactions last referenced it — so
    // orphaned category references can't be assumed absent the way they can
    // for `_commit()`'s own incrementally-maintained local state. Force the
    // full scan here; `_commit()` itself keeps the default fast no-op path
    // since its state is already known-consistent incrementally.
    forceFullCategoryReferenceScan: true,
  );
}

/// Test-only public alias for [_parseCloudRestoreData]. Dart's privacy is
/// per-library (per-file, since this file has no `part`/`part of`), so a
/// `test/`-side test can't otherwise call this file-private top-level
/// function directly to verify it passes `forceFullCategoryReferenceScan:
/// true` to [normalizeLedgerState]. Behaves identically to the private
/// function — this only widens visibility for testing.
@visibleForTesting
LedgerState parseCloudRestoreDataForTesting(Map<String, dynamic> data) =>
    _parseCloudRestoreData(data);

/// Test-only public alias for [_encodeCloudSnapshotData].
@visibleForTesting
Map<String, dynamic> encodeCloudSnapshotDataForTesting(
  LedgerState ledger, {
  Map<String, dynamic>? syncSettings,
}) => _encodeCloudSnapshotData((ledger, syncSettings));

Map<String, dynamic> _encodeCloudSnapshotData(
  (LedgerState, Map<String, dynamic>?) input,
) {
  final ledger = input.$1;
  final syncSettings = input.$2;
  return {
    'syncSettings': syncSettings,
    'preferences': preferencesToJson(ledger.preferences)
        .cast<String, dynamic>(),
    'accounts': ledger.accounts
        .map((a) => accountToJson(a).cast<String, dynamic>())
        .toList(),
    'categories': ledger.categories
        .map((c) => categoryToJson(c).cast<String, dynamic>())
        .toList(),
    'transactions': ledger.transactions
        .map((t) => transactionToJson(t).cast<String, dynamic>())
        .toList(),

    'captureCandidates': ledger.captureCandidates
        .map((c) => captureCandidateToJson(c).cast<String, dynamic>())
        .toList(),
    'importBatches': ledger.importBatches
        .map((i) => importBatchToJson(i).cast<String, dynamic>())
        .toList(),
    'exchangeRates': ledger.exchangeRates
        .map((r) => exchangeRateToJson(r).cast<String, dynamic>())
        .toList(),
  };
}

const int _kMaxCloudBackupBytes = 64 * 1024 * 1024;

List<int> _decodeGzipBytes(List<int> bytes) {
  final output = OutputMemoryStream();
  final ok = const GZipDecoder().decodeStream(
    InputMemoryStream(bytes),
    output,
    maxOutputSize: _kMaxCloudBackupBytes,
  );
  if (!ok) {
    throw const FormatException(
      'Cloud backup is corrupt or exceeds maximum safe uncompressed size (64 MiB).',
    );
  }
  final decoded = output.getBytes();
  if (decoded.length > _kMaxCloudBackupBytes) {
    throw const FormatException(
      'Cloud backup exceeds maximum allowed uncompressed size (64 MiB).',
    );
  }
  return decoded;
}

Future<Map<String, dynamic>> _fetchCloudRestoreDataFrom(
  FirebaseFirestore firestore,
  String userId, {
  void Function()? ensureCurrent,
  bool Function()? isCurrent,
  void Function(String message, double progress)? onProgress,
  GetOptions? options,
}) async {
  final backupQuery = await firestore
      .collection('users/$userId/wallet_backups')
      .orderBy('index')
      .get(options)
      .timeout(cloudSyncReadTimeout);
  ensureCurrent?.call();

  Map<String, dynamic>? chunkedData;

  if (backupQuery.docs.isNotEmpty) {
    onProgress?.call('Downloading backup...', 0.1);
    final compressedBytes = <int>[];
    int processedChunks = 0;
    final totalChunks = backupQuery.docs.length;

    for (
      var expectedIndex = 0;
      expectedIndex < backupQuery.docs.length;
      expectedIndex++
    ) {
      final doc = backupQuery.docs[expectedIndex];
      final data = doc.data();
      final idx = data['index'];
      final blob = data['data'];
      if (idx is! int ||
          idx != expectedIndex ||
          blob is! Blob ||
          blob.bytes.isEmpty) {
        throw FormatException(
          'Cloud backup chunk sequence is corrupt or incomplete at index $expectedIndex (doc ${doc.id}).',
        );
      }
      compressedBytes.addAll(blob.bytes);
      processedChunks++;
      onProgress?.call(
        'Downloading chunk $processedChunks of $totalChunks...',
        0.1 + (0.7 * (processedChunks / totalChunks)),
      );
    }

    onProgress?.call('Extracting data...', 0.85);
    // Using compute for heavy unzipping
    final bytes = await compute(_decodeGzipBytes, compressedBytes);
    ensureCurrent?.call();
    final jsonStr = await compute(utf8.decode, bytes);
    ensureCurrent?.call();
    chunkedData = await compute(jsonDecode, jsonStr) as Map<String, dynamic>;
    ensureCurrent?.call();
    chunkedData['userId'] = userId;

    return chunkedData;
  }

  // Tier 2: Fallback to legacy uncompressed collections if no compressed backup exists,
  // OR if the chunked backup was empty (e.g. from an erroneous empty snapshot).
  onProgress?.call('Checking legacy collections...', 0.5);
  try {
    final results = await Future.wait([
      firestore.collection('users/$userId/accounts').get(options),
      firestore.collection('users/$userId/categories').get(options),
      firestore.collection('users/$userId/transactions').get(options),
      firestore.collection('users/$userId/captureCandidates').get(options),
      firestore.collection('users/$userId/importBatches').get(options),
      firestore.doc('users/$userId/metadata/preferences').get(options),
    ]).timeout(const Duration(seconds: 45));
    ensureCurrent?.call();

    final accountsQuery = results[0] as QuerySnapshot<Map<String, dynamic>>;
    final categoriesQuery = results[1] as QuerySnapshot<Map<String, dynamic>>;
    final txnsQuery = results[2] as QuerySnapshot<Map<String, dynamic>>;
    final captureQuery = results[3] as QuerySnapshot<Map<String, dynamic>>;
    final importsQuery = results[4] as QuerySnapshot<Map<String, dynamic>>;
    final prefsDoc = results[5] as DocumentSnapshot<Map<String, dynamic>>;

    if (accountsQuery.docs.isNotEmpty || txnsQuery.docs.isNotEmpty) {
      debugPrint(
        'CloudSync _fetchCloudRestoreData: recovered ${accountsQuery.docs.length} accounts and ${txnsQuery.docs.length} transactions from legacy collections!',
      );
      return {
        'userId': userId,
        'preferences': prefsDoc.exists ? prefsDoc.data() : null,
        'accounts': accountsQuery.docs.map((d) => d.data()).toList(),
        'categories': categoriesQuery.docs.map((d) => d.data()).toList(),
        'transactions': txnsQuery.docs.map((d) => d.data()).toList(),
        'captureCandidates': captureQuery.docs.map((d) => d.data()).toList(),
        'importBatches': importsQuery.docs.map((d) => d.data()).toList(),
        '_healedFromLegacyOrBackup': true,
      };
    }
  } catch (e) {
    if (!(isCurrent?.call() ?? true)) rethrow;
    debugPrint('CloudSync _fetchCloudRestoreData legacy fetch error: $e');
    rethrow;
  }

  throw StateError(
    'No valid cloud snapshot was found. Restore a backup explicitly.',
  );
}

/// Read-only summary of a Google account's cloud wallet, used by the offline
/// → Google upgrade to decide whether the user must pick which wallet to keep.
@immutable
class CloudWalletProbe {
  const CloudWalletProbe({required this.exists, required this.live});

  final bool exists;

  /// The live `users/{uid}` version observed by the probe.
  final CloudWriteState live;
}

/// A cloud wallet together with the exact cloud version it was read at.
@immutable
class CloudWalletSnapshot {
  const CloudWalletSnapshot({required this.ledger, required this.version});

  final LedgerState ledger;
  final CloudWriteState version;
}

/// Checks (from the server, never the local cache) whether [userId] already
/// has a cloud wallet, using the same presence rules as `_bootstrap`.
Future<CloudWalletProbe> probeCloudWallet(
  FirebaseFirestore firestore,
  String userId,
) async {
  const server = GetOptions(source: Source.server);
  final docs = await Future.wait([
    firestore.doc('users/$userId/metadata/preferences').get(server),
    firestore.doc('users/$userId').get(server),
  ]).timeout(cloudSyncReadTimeout);
  final prefsDoc = docs[0];
  final userDoc = docs[1];
  var exists = hasCloudWalletData(
    userDocExists: userDoc.exists,
    legacyPreferencesDocExists: prefsDoc.exists,
  );
  final live = _cloudWriteStateFromDocData(userDoc.data());
  if (userDoc.exists &&
      !prefsDoc.exists &&
      (live.cloudRevision == null || live.cloudRevision == 0)) {
    final presence = await Future.wait([
      firestore.collection('users/$userId/wallet_backups').limit(1).get(server),
      firestore.collection('users/$userId/accounts').limit(1).get(server),
      firestore.collection('users/$userId/transactions').limit(1).get(server),
    ]).timeout(cloudSyncReadTimeout);
    exists = presence.any((snapshot) => snapshot.docs.isNotEmpty);
  }
  return CloudWalletProbe(exists: exists, live: live);
}

/// Downloads [userId]'s cloud wallet bracketed by version reads, so the
/// returned [CloudWalletSnapshot.version] describes exactly the returned
/// ledger. Used to merge an offline wallet into an existing cloud wallet.
Future<CloudWalletSnapshot> fetchCloudWalletSnapshot(
  FirebaseFirestore firestore,
  String userId,
) async {
  const server = GetOptions(source: Source.server);
  final (
    data,
    version,
  ) = await readCloudSyncVersionConsistent<Map<String, dynamic>>(
    readVersionToken: () async {
      final snap = await firestore
          .doc('users/$userId')
          .get(server)
          .timeout(cloudSyncReadTimeout);
      return _cloudWriteStateFromDocData(snap.data());
    },
    fetchPayload: () =>
        _fetchCloudRestoreDataFrom(firestore, userId, options: server),
  );
  final ledger = await compute(_parseCloudRestoreData, data);
  return CloudWalletSnapshot(ledger: ledger, version: version);
}

/// Records [userId] as this device's sync owner before an offline → Google
/// upgrade publishes the account, so `_bootstrap` never treats the migrated
/// wallet as a previous user's leftovers. [baseline] is the cloud version the
/// migrated wallet is known to supersede (keep-this-device / merge); the
/// first upload then replaces exactly that version and any newer cloud write
/// is still caught by the transactional conflict check.
Future<void> primeCloudSyncOwnerForUpgrade(
  String userId, {
  CloudWriteState? baseline,
}) async {
  final existing = await CloudSyncMetadata.load();
  await CloudSyncMetadata(
    deviceId: existing.deviceId,
    userId: userId,
    lastCloudRevision: baseline?.cloudRevision,
    lastObservedCloudUpdatedAt: baseline?.updatedAt?.toUtc().toIso8601String(),
  ).save();
}
