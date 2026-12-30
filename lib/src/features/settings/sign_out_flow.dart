import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/auth_session_teardown.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../widgets/app_kit.dart';

/// Keys for the unsynced-changes sign-out prompt.
abstract final class SignOutFlowKeys {
  static const stay = Key('sign-out-unsynced-stay');
  static const signOutAnyway = Key('sign-out-unsynced-confirm');
}

bool _googleSignOutInFlight = false;

/// Signs out of a Google session without silently discarding edits that have
/// not reached the cloud yet. Pending edits are uploaded first; if that fails
/// the user must confirm, and a device backup must then be written before the
/// wallet is cleared. Returns `true` when the session was signed out.
Future<bool> confirmGoogleSignOut(BuildContext context, WidgetRef ref) async {
  if (_googleSignOutInFlight) return false;
  _googleSignOutInFlight = true;
  try {
    return await _confirmGoogleSignOut(context, ref);
  } finally {
    _googleSignOutInFlight = false;
  }
}

Future<bool> _confirmGoogleSignOut(BuildContext context, WidgetRef ref) async {
  final cloudSync = ref.read(cloudSyncControllerProvider.notifier);
  var requireBackup = false;
  if (await cloudSync.hasPendingLocalChanges()) {
    if (!context.mounted) return false;
    final synced = await _withProgress(
      context,
      'Syncing your latest changes…',
      cloudSync.uploadPendingChangesBeforeSignOut(),
    );
    if (!synced) {
      if (!context.mounted) return false;
      final proceed = await showAppConfirmDialog(
        context,
        title: 'Changes not synced',
        message:
            'Some changes on this device have not reached your Google '
            'account yet. Signing out removes them from this device and they '
            'will not appear on your other devices. A backup copy is saved '
            'on this device first, which you can import from Data backup.',
        confirmLabel: 'Sign out anyway',
        cancelLabel: 'Stay signed in',
        destructive: true,
        icon: Icons.cloud_off_outlined,
        confirmKey: SignOutFlowKeys.signOutAnyway,
        cancelKey: SignOutFlowKeys.stay,
      );
      if (!proceed || !context.mounted) return false;
      requireBackup = true;
    }
  }
  // [ref] belongs to the same element as [context]; it is unusable once the
  // caller has been disposed.
  if (!context.mounted) return false;
  try {
    await signOutAppSession(ref, requireBackup: requireBackup);
  } on SignOutBackupException {
    if (context.mounted) {
      await showAppConfirmDialog(
        context,
        title: 'Could not save a backup',
        message:
            'Your unsynced changes could not be backed up on this device, so '
            'you are still signed in. Connect to the internet to sync them, '
            'or export a backup from Data backup, then try again.',
        confirmLabel: 'OK',
        showCancel: false,
        icon: Icons.error_outline_rounded,
      );
    }
    return false;
  }
  return true;
}

Future<T> _withProgress<T>(
  BuildContext context,
  String message,
  Future<T> work,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => PopScope(
        canPop: false,
        child: Dialog(child: AppLoadingState(message: message)),
      ),
    ).whenComplete(() => open = false),
  );
  try {
    return await work;
  } finally {
    if (open && navigator.mounted) navigator.pop();
  }
}
