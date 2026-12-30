import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/app_mode.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_user.dart';
import '../cloud_sync/cloud_sync_controller.dart';
import '../cloud_sync/cloud_sync_metadata.dart';
import '../cloud_sync/cloud_sync_write_guard.dart';
import '../data/ledger_merge.dart';
import '../data/ledger_providers.dart';
import '../features/onboarding/onboarding_controller.dart';
import '../features/settings/permission_setup_controller.dart';

/// Cloud reads/writes the offline → Google upgrade needs, behind an interface
/// so the migration can be verified without Firestore.
abstract interface class OfflineUpgradeCloudGateway {
  Future<CloudWalletProbe> probe(String userId);
  Future<CloudWalletSnapshot> fetchSnapshot(String userId);
  Future<void> primeOwner(String userId, {CloudWriteState? baseline});
}

class FirestoreOfflineUpgradeGateway implements OfflineUpgradeCloudGateway {
  const FirestoreOfflineUpgradeGateway();

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  @override
  Future<CloudWalletProbe> probe(String userId) =>
      probeCloudWallet(_firestore, userId);

  @override
  Future<CloudWalletSnapshot> fetchSnapshot(String userId) =>
      fetchCloudWalletSnapshot(_firestore, userId);

  @override
  Future<void> primeOwner(String userId, {CloudWriteState? baseline}) =>
      primeCloudSyncOwnerForUpgrade(userId, baseline: baseline);
}

final offlineUpgradeCloudGatewayProvider = Provider<OfflineUpgradeCloudGateway>(
  (ref) => const FirestoreOfflineUpgradeGateway(),
);

final offlineModeControllerProvider =
    StateNotifierProvider<OfflineModeController, OfflineModeState>(
      (ref) => OfflineModeController(ref),
    );

enum OfflineEntryResult { entered, walletBelongsToAccount, failed }

enum OfflineUpgradeStage {
  idle,
  signingIn,
  checkingCloud,
  awaitingChoice,
  migrating,
  completed,
}

/// What to do when the Google account already has a cloud wallet.
enum CloudWalletChoice {
  /// Upload this device's wallet and replace the cloud wallet.
  keepLocal,

  /// Use the cloud wallet; the offline wallet stays only in the on-device
  /// automatic backup.
  keepCloud,

  /// Combine both wallets and upload the result.
  merge,
}

@immutable
class OfflineModeState {
  const OfflineModeState({
    this.stage = OfflineUpgradeStage.idle,
    this.errorMessage,
    this.accountEmail,
    this.cloudAccountCount,
    this.cloudTransactionCount,
    this.cloudUpdatedAt,
    this.localAccountCount = 0,
    this.localTransactionCount = 0,
    this.resolvedChoice,
    this.completionAnnounced = false,
  });

  final OfflineUpgradeStage stage;
  final String? errorMessage;
  final String? accountEmail;
  final int? cloudAccountCount;
  final int? cloudTransactionCount;
  final DateTime? cloudUpdatedAt;
  final int localAccountCount;
  final int localTransactionCount;
  final CloudWalletChoice? resolvedChoice;

  /// Whether the app already confirmed a completed upgrade to the user.
  final bool completionAnnounced;

  bool get isBusy =>
      stage == OfflineUpgradeStage.signingIn ||
      stage == OfflineUpgradeStage.checkingCloud ||
      stage == OfflineUpgradeStage.migrating;
}

/// Orchestrates entering offline mode and the offline → Google upgrade.
///
/// Upgrade ordering (each step only starts after the previous succeeded):
/// 1. Google sign-in without publishing the account (session stays offline).
/// 2. Server-side probe of the account's cloud wallet; the user chooses
///    keep-local / keep-cloud / merge when both sides hold data.
/// 3. All remaining network reads (the cloud wallet for a merge).
/// 4. Record the account as sync owner with the cloud baseline to supersede.
/// 5. One serialized ledger mutation moves the wallet to the account.
/// 6. Persist online mode, then publish the account so the standard cloud
///    bootstrap uploads (keep-local/merge) or restores (keep-cloud).
/// Failing before step 5 leaves offline mode and the wallet untouched.
class OfflineModeController extends StateNotifier<OfflineModeState> {
  OfflineModeController(this._ref) : super(const OfflineModeState());

  final Ref _ref;
  AuthUser? _pendingUser;
  CloudWalletProbe? _pendingProbe;
  // The cloud wallet already downloaded to count it for the choice sheet; a
  // merge reuses it (its version is the primed baseline, so later cloud
  // writes still surface as a conflict) instead of downloading it again.
  CloudWalletSnapshot? _pendingSnapshot;
  int _upgradeGeneration = 0;

  /// Enters offline mode from the signed-out entry screen.
  Future<OfflineEntryResult> enterOfflineMode() async {
    final auth = _ref.read(authControllerProvider);
    final ledger = _ref.read(ledgerProvider.notifier);
    if (auth.isLocalOnly) {
      try {
        if (!await ledger.claimForLocalOwner()) {
          return OfflineEntryResult.walletBelongsToAccount;
        }
        return OfflineEntryResult.entered;
      } catch (error, stack) {
        debugPrint('Could not claim offline wallet: $error');
        debugPrintStack(stackTrace: stack);
        return OfflineEntryResult.failed;
      }
    }
    if (auth.isAuthenticated || auth.isSigningIn) {
      return OfflineEntryResult.failed;
    }
    try {
      if (!await ledger.claimForLocalOwner()) {
        return OfflineEntryResult.walletBelongsToAccount;
      }
      final entered = await _ref
          .read(authControllerProvider.notifier)
          .continueOffline();
      if (!entered) {
        await ledger.releaseLocalOwner();
        return OfflineEntryResult.failed;
      }
      return OfflineEntryResult.entered;
    } catch (error, stack) {
      debugPrint('Could not enter offline mode: $error');
      debugPrintStack(stackTrace: stack);
      return OfflineEntryResult.failed;
    }
  }

  Future<void> startGoogleUpgrade() async {
    if (state.isBusy || state.stage == OfflineUpgradeStage.awaitingChoice) {
      return;
    }
    if (!_ref.read(authControllerProvider).isLocalOnly) {
      state = const OfflineModeState(
        errorMessage: 'Offline mode is not active on this device.',
      );
      return;
    }
    final gen = ++_upgradeGeneration;
    state = const OfflineModeState(stage: OfflineUpgradeStage.signingIn);

    final AuthUser user;
    try {
      user = await _ref
          .read(authControllerProvider.notifier)
          .signInWithGoogleForUpgrade();
    } catch (error) {
      if (!mounted || gen != _upgradeGeneration) return;
      state = OfflineModeState(errorMessage: _describe(error));
      return;
    }
    if (!mounted || gen != _upgradeGeneration) return;
    _pendingUser = user;
    _pendingSnapshot = null;
    state = OfflineModeState(
      stage: OfflineUpgradeStage.checkingCloud,
      accountEmail: user.email,
    );

    final gateway = _ref.read(offlineUpgradeCloudGatewayProvider);
    try {
      await _ref.read(ledgerProvider.notifier).flushPendingWrites();
    } catch (error) {
      if (!mounted || gen != _upgradeGeneration) return;
      debugPrint('Could not flush pending local writes before upgrade: $error');
      await _abandon(
        'Could not finish saving your local wallet before connecting Google. '
        'Nothing was changed. Please try again.',
      );
      return;
    }
    if (!mounted || gen != _upgradeGeneration) return;

    final CloudWalletProbe probe;
    try {
      probe = await gateway.probe(user.id);
    } catch (error) {
      if (!mounted || gen != _upgradeGeneration) return;
      debugPrint('Cloud wallet probe failed: $error');
      await _abandon(
        'Could not check your Google account for an existing wallet. '
        'Check your connection and try again. Nothing was changed.',
      );
      return;
    }
    if (!mounted || gen != _upgradeGeneration) return;

    final local = _ref.read(ledgerProvider);
    if (!probe.exists) {
      await _migrate(user, CloudWalletChoice.keepLocal, probe);
      return;
    }
    if (!hasWalletUserData(local)) {
      await _migrate(user, CloudWalletChoice.keepCloud, probe);
      return;
    }
    var cloudAccountCount = probe.live.accountCount;
    var cloudTransactionCount = probe.live.transactionCount;
    if (probe.exists &&
        (cloudAccountCount == null || cloudTransactionCount == null)) {
      try {
        final cloud = await gateway.fetchSnapshot(user.id);
        if (!mounted || gen != _upgradeGeneration) return;
        _pendingSnapshot = cloud;
        cloudAccountCount = cloud.ledger.accounts.length;
        cloudTransactionCount = cloud.ledger.transactions.length;
      } catch (error) {
        if (!mounted || gen != _upgradeGeneration) return;
        debugPrint(
          'Could not load cloud wallet counts for choice sheet: $error',
        );
      }
    }
    if (!mounted || gen != _upgradeGeneration) return;
    _pendingProbe = probe;
    state = OfflineModeState(
      stage: OfflineUpgradeStage.awaitingChoice,
      accountEmail: user.email,
      cloudAccountCount: cloudAccountCount,
      cloudTransactionCount: cloudTransactionCount,
      cloudUpdatedAt: probe.live.updatedAt,
      localAccountCount: local.accounts.length,
      localTransactionCount: local.transactions.length,
    );
  }

  /// Applies the user's explicit choice when both wallets hold data.
  Future<void> resolveCloudWalletChoice(CloudWalletChoice choice) async {
    final user = _pendingUser;
    final probe = _pendingProbe;
    if (state.stage != OfflineUpgradeStage.awaitingChoice ||
        user == null ||
        probe == null) {
      return;
    }
    await _migrate(user, choice, probe);
  }

  /// Abandons an upgrade that has not started moving the wallet yet.
  Future<void> cancelUpgrade() async {
    if (state.stage == OfflineUpgradeStage.migrating ||
        state.stage == OfflineUpgradeStage.completed) {
      return;
    }
    _upgradeGeneration++;
    if (_pendingUser == null) {
      state = const OfflineModeState();
      return;
    }
    await _abandon(null);
  }

  /// Clears a finished or failed upgrade so the next attempt starts fresh.
  void acknowledge() {
    if (state.isBusy || state.stage == OfflineUpgradeStage.awaitingChoice) {
      return;
    }
    state = const OfflineModeState();
  }

  void markAnnounced() {
    if (state.stage != OfflineUpgradeStage.completed) return;
    state = OfflineModeState(
      stage: OfflineUpgradeStage.completed,
      accountEmail: state.accountEmail,
      resolvedChoice: state.resolvedChoice,
      completionAnnounced: true,
    );
  }

  Future<void> _abandon(String? message) async {
    _upgradeGeneration++;
    _pendingUser = null;
    _pendingProbe = null;
    _pendingSnapshot = null;
    await _ref.read(authControllerProvider.notifier).discardUpgradeSession();
    if (!mounted) return;
    state = OfflineModeState(errorMessage: message);
  }

  Future<void> _migrate(
    AuthUser user,
    CloudWalletChoice choice,
    CloudWalletProbe probe,
  ) async {
    state = OfflineModeState(
      stage: OfflineUpgradeStage.migrating,
      accountEmail: user.email,
      resolvedChoice: choice,
    );
    final gateway = _ref.read(offlineUpgradeCloudGatewayProvider);
    final ledger = _ref.read(ledgerProvider.notifier);
    final owner = LedgerUserIdentity(
      userId: user.id,
      displayName: user.displayName,
      email: user.email,
    );
    CloudSyncMetadata? previousMetadata;
    var metadataPrimed = false;
    var walletCommitted = false;
    final startedAsSameOwner =
        _ref.read(ledgerProvider).userId.trim() == user.id;
    try {
      if (!_ref.read(authControllerProvider).isLocalOnly) {
        throw StateError('Offline mode ended during the upgrade.');
      }
      final currentOwner = _ref.read(ledgerProvider).userId.trim();
      final isLocalOrEmpty =
          currentOwner.isEmpty || currentOwner == localOwnerId;
      if (!isLocalOrEmpty && currentOwner != user.id) {
        throw StateError(
          'This device holds a wallet linked to a different Google account. '
          'Sign in with that account from the sign-in screen to open it.',
        );
      }
      previousMetadata = await CloudSyncMetadata.load();
      final cloud = choice == CloudWalletChoice.merge
          ? _pendingSnapshot ?? await gateway.fetchSnapshot(user.id)
          : null;
      final hasLiveBaseline =
          probe.exists ||
          probe.live.cloudRevision != null ||
          probe.live.updatedAt != null;
      final baseline = switch (choice) {
        CloudWalletChoice.keepLocal => hasLiveBaseline ? probe.live : null,
        CloudWalletChoice.merge => cloud!.version,
        CloudWalletChoice.keepCloud => null,
      };
      await gateway.primeOwner(user.id, baseline: baseline);
      metadataPrimed = true;
      switch (choice) {
        case CloudWalletChoice.keepCloud:
          await ledger.resetLocalWalletForCloudOwner(
            owner,
            allowUnclaimedLocal: true,
          );
        case CloudWalletChoice.keepLocal:
          await ledger.adoptLocalWalletForOwner(
            owner,
            allowUnclaimedLocal: true,
          );
        case CloudWalletChoice.merge:
          final cloudLedger = cloud!.ledger.copyWith(userId: user.id);
          await ledger.adoptLocalWalletForOwner(
            owner,
            allowUnclaimedLocal: true,
            transform: (rekeyed) =>
                mergeLedgerStates(cloud: cloudLedger, local: rekeyed),
          );
      }
      walletCommitted = true;
      try {
        await _carryOverSetupFlags(user.id);
      } catch (flagError) {
        debugPrint(
          'Ignoring setup flag carry-over error after commit: ${flagError.runtimeType}',
        );
      }
    } catch (error, stack) {
      debugPrint('Offline upgrade migration failed: ${error.runtimeType}');
      debugPrintStack(stackTrace: stack);
      // The wallet move is a single serialized mutation: unless it already
      // committed, offline mode and the local wallet are exactly as before.
      if (!walletCommitted &&
          (_ref.read(ledgerProvider).userId.trim() != user.id.trim() ||
              startedAsSameOwner)) {
        if (metadataPrimed && previousMetadata != null) {
          try {
            await previousMetadata.save();
          } catch (restoreError) {
            debugPrint(
              'Could not restore sync metadata after failed upgrade: $restoreError',
            );
          }
        }
        await _abandon(
          'Could not move your wallet to Google. Your offline wallet is '
          'unchanged. ${_describe(error)}',
        );
        return;
      }
    }

    try {
      await _ref
          .read(authControllerProvider.notifier)
          .completeOfflineUpgrade(user);
    } catch (error) {
      debugPrint('Could not publish the upgraded account: $error');
      if (!mounted) return;
      // The wallet already belongs to the account; startup finishes the
      // upgrade on the next launch (AuthController.verifyLocalOwnership).
      state = const OfflineModeState(
        errorMessage:
            'Your wallet was moved to your Google account. Restart 1Wallet '
            'to finish turning on sync.',
      );
      return;
    }
    _pendingUser = null;
    _pendingProbe = null;
    _pendingSnapshot = null;
    if (!mounted) return;
    state = OfflineModeState(
      stage: OfflineUpgradeStage.completed,
      accountEmail: user.email,
      resolvedChoice: choice,
    );
  }

  /// Carries the finished permission/onboarding setup of the offline owner
  /// over to the account so the upgrade does not replay first-run screens.
  Future<void> _carryOverSetupFlags(String userId) async {
    await PermissionSetupController.copyCompletion(
      from: localOwnerId,
      to: userId,
    );
    await OnboardingController.copyCompletion(from: localOwnerId, to: userId);
  }
}

String _describe(Object error) {
  if (error is AuthFailure) return error.message;
  if (error is StateError) return error.message;
  return kDebugMode ? '$error' : 'Please try again.';
}
