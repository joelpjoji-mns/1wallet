import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud_sync/cloud_sync_controller.dart';
import '../cloud_sync/cloud_sync_metadata.dart';
import '../data/ledger_providers.dart';
import '../data/uncategorized_repair.dart';
import '../features/onboarding/onboarding_controller.dart';
import '../features/onboarding/discovery_controller.dart';
import '../services/notification_service.dart';
import 'app_mode.dart';
import '../features/settings/mcp_api.dart';
import '../features/settings/permission_setup_controller.dart';
import '../utils/secure_key_store.dart';
import 'auth_controller.dart';

import 'package:shared_preferences/shared_preferences.dart';

Future<void> _clearDeviceSessionArtifacts({
  required bool clearOfflineSetup,
}) async {
  try {
    NotificationService.pendingNotificationRoute = null;
    await NotificationService.cancelAll();
  } catch (e) {
    debugPrint('Notification teardown failed: $e');
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    for (final key in [
      'balance_trend_period',
      kUncategorizedRepairDoneKey,
      'one_wallet.device.privacy_mode.v1',
      if (clearOfflineSetup) ...[
        'one_wallet_flutter.onboarding.completed.$localOwnerId',
        'one_wallet_flutter.permissions_setup.completed.$localOwnerId',
        'last_active_user_id',
      ],
    ]) {
      if (!await prefs.remove(key)) {
        debugPrint('Session preference cleanup returned false for $key');
      }
    }
  } catch (e) {
    debugPrint('Session preference cleanup failed: ${e.runtimeType}');
  }
}

/// Signs out of offline mode. The device-only wallet has no other copy, so it
/// is permanently erased (callers must confirm first) before the device
/// returns to the sign-in screen. Throws, leaving offline mode active, when
/// the wallet could not be erased.
Future<void> signOutOfflineWallet(WidgetRef ref) async {
  if (!ref.read(authControllerProvider).isLocalOnly) return;
  // Read everything up front: erasing the wallet re-routes the app, which can
  // dispose the widget that owns [ref] before teardown finishes.
  final ledger = ref.read(ledgerProvider.notifier);
  final auth = ref.read(authControllerProvider.notifier);
  final onboarding = ref.read(onboardingControllerProvider.notifier);
  final permissions = ref.read(permissionSetupControllerProvider.notifier);
  final discovery = ref.read(
    discoveryControllerProvider(localOwnerId).notifier,
  );
  await ledger.purgeAllLocalData();
  await discovery.clearLocal();
  await _clearDeviceSessionArtifacts(clearOfflineSetup: true);
  try {
    await SecureKeyStore.clear(userId: localOwnerId);
  } catch (e) {
    debugPrint('Offline SecureKeyStore clear failed: ${e.runtimeType}');
    rethrow;
  }
  try {
    await CloudSyncMetadata.clear();
  } catch (e) {
    debugPrint('CloudSyncMetadata clear failed on offline sign-out: $e');
    rethrow;
  }
  await auth.leaveOfflineMode();
  onboarding.clear();
  permissions.clear();
  ref.invalidate(mcpTokensControllerProvider);
}

/// Thrown before any teardown when a sign-out that must keep a local copy of
/// unsynced edits could not write that backup. The session stays signed in.
class SignOutBackupException implements Exception {
  const SignOutBackupException(this.cause);
  final Object cause;
  @override
  String toString() => 'SignOutBackupException($cause)';
}

/// Safely tears down all session data, queues, sync subscriptions, and signs out.
/// Even if backup flush, sync detach, or remote sign out times out or throws,
/// the local session is guaranteed to be terminated cleanly and reliably.
/// Returns `false` if clearing local session data failed (in which case
/// `last_active_user_id` is retained so the next login/cold start wipes the
/// foreign wallet).
///
/// With [requireBackup] (unsynced edits the user chose to leave behind), the
/// device backup must be written first; otherwise [SignOutBackupException] is
/// thrown and nothing is torn down.
Future<bool> signOutAppSession(
  WidgetRef ref, {
  bool requireBackup = false,
}) async {
  if (ref.read(authControllerProvider).isLocalOnly) return true;
  // Read everything up front: sign-out re-routes the app, which can dispose
  // the widget that owns [ref] before teardown finishes.
  final ledger = ref.read(ledgerProvider.notifier);
  final cloudSync = ref.read(cloudSyncControllerProvider.notifier);
  final onboarding = ref.read(onboardingControllerProvider.notifier);
  final permissions = ref.read(permissionSetupControllerProvider.notifier);
  final auth = ref.read(authControllerProvider.notifier);
  final endingUserId = ref.read(authControllerProvider).user?.id;
  var localClearSucceeded = true;

  if (requireBackup) {
    try {
      await ledger.flushAutoBackupBeforeSignOut().timeout(
        const Duration(seconds: 30),
      );
    } catch (e) {
      debugPrint('Required pre-sign-out backup failed: ${e.runtimeType}');
      throw SignOutBackupException(e);
    }
  } else {
    try {
      await ledger.flushAutoBackupBeforeSignOut().timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          debugPrint('flushAutoBackupBeforeSignOut timed out');
          return false;
        },
      );
    } catch (e) {
      debugPrint('flushAutoBackupBeforeSignOut failed: $e');
    }
  }

  try {
    await cloudSync
        .handleSignOut(endingUserId: endingUserId)
        .timeout(
          const Duration(seconds: 4),
          onTimeout: () {
            debugPrint('handleSignOut timed out');
          },
        );
  } catch (e) {
    debugPrint('handleSignOut failed: $e');
  }

  try {
    await ledger.clearSessionOnSignOut().timeout(
      const Duration(seconds: 4),
      onTimeout: () {
        localClearSucceeded = false;
        debugPrint('clearSessionOnSignOut timed out');
      },
    );
  } catch (e) {
    localClearSucceeded = false;
    debugPrint('clearSessionOnSignOut failed: $e');
  }

  if (!localClearSucceeded) {
    try {
      await ledger.clearSessionOnSignOut().timeout(const Duration(seconds: 4));
      localClearSucceeded = true;
    } catch (retryError) {
      debugPrint('clearSessionOnSignOut retry failed: $retryError');
    }
  }

  try {
    SecureKeyStore.clearMemoryCache();
    await _clearDeviceSessionArtifacts(clearOfflineSetup: false);
    onboarding.clear();
    permissions.clear();
    ref.invalidate(mcpTokensControllerProvider);
  } catch (e) {
    debugPrint('clear onboarding/permissions failed: $e');
  }

  try {
    await auth.signOut().timeout(
      const Duration(seconds: 6),
      onTimeout: () {
        debugPrint('authController.signOut timed out');
      },
    );
  } catch (e) {
    debugPrint('authController.signOut failed: $e');
  }
  return localClearSucceeded;
}
