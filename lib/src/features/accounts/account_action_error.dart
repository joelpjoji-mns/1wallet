import 'package:flutter/material.dart';

import '../../data/ledger_providers.dart';
import '../../widgets/app_kit.dart';

/// Tells the user an account action failed. The screen stays open, so
/// nothing they typed is lost and they can try again.
Future<void> showAccountActionError(
  BuildContext context, {
  required String title,
  required Object error,
  String fallback = 'Nothing was changed. Check your entries and try again.',
}) {
  final message = switch (error) {
    StaleLedgerSessionException() =>
      'You signed out or switched wallets, so nothing was changed.',
    StateError(:final message) => message,
    _ => fallback,
  };
  return showAppConfirmDialog(
    context,
    title: title,
    message: message,
    confirmLabel: 'OK',
    showCancel: false,
    icon: Icons.error_outline_rounded,
  );
}
