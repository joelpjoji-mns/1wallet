import 'package:flutter/material.dart';

import '../utils/secure_clipboard.dart';
import 'app_kit.dart';

/// Copies [text] with [SecureClipboard.copySensitive]. When the device could
/// not mark it as sensitive and fell back to an ordinary copy, tells the user
/// so they know clipboard previews and keyboards may show it.
Future<SensitiveCopyResult> copySensitiveWithNotice(
  BuildContext context,
  String text,
) async {
  final result = await SecureClipboard.copySensitive(text);
  if (result == SensitiveCopyResult.plainFallback && context.mounted) {
    await showAppConfirmDialog(
      context,
      title: 'Copied without protection',
      message:
          'This device could not mark the copied value as sensitive, so '
          'clipboard previews and keyboards may show it. 1Wallet still '
          'clears it from the clipboard after '
          '${SecureClipboard.defaultClearAfter.inSeconds} seconds.',
      confirmLabel: 'OK',
      showCancel: false,
      icon: Icons.content_paste_off_rounded,
    );
  }
  return result;
}
