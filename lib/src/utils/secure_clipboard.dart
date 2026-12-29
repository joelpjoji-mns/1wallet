import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Copies sensitive secrets (PAN, CVV, PIN, MCP bearer tokens) with Android 13+
/// `ClipDescription.EXTRA_IS_SENSITIVE` protection and an app-scoped auto-clear
/// timer that survives navigating away from the originating screen.
abstract final class SecureClipboard {
  static const _channel = MethodChannel('com.joelpjoji.one.wallet/sms');
  static const Duration defaultClearAfter = Duration(seconds: 30);

  static Timer? _clearTimer;
  static String? _copiedHash;

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  static Future<void> copySensitive(
    String text, {
    Duration clearAfter = defaultClearAfter,
  }) async {
    if (text.isEmpty) return;
    var copiedViaNative = false;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        copiedViaNative =
            await _channel.invokeMethod<bool>('copySensitive', {
              'text': text,
            }) ??
            false;
      } catch (_) {
        copiedViaNative = false;
      }
    }
    if (!copiedViaNative) {
      await Clipboard.setData(ClipboardData(text: text));
    }

    _copiedHash = _hash(text);
    _clearTimer?.cancel();
    _clearTimer = Timer(clearAfter, () {
      unawaited(_clearIfUnchanged());
    });
  }

  static Future<void> _clearIfUnchanged() async {
    final expectedHash = _copiedHash;
    _copiedHash = null;
    _clearTimer = null;
    if (expectedHash == null) return;
    try {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      final currentText = current?.text;
      if (currentText == null || currentText.isEmpty) return;
      if (_hash(currentText) == expectedHash) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {
      // Never throw from an app-scoped background timer.
    }
  }

  @visibleForTesting
  static void resetForTesting() {
    _clearTimer?.cancel();
    _clearTimer = null;
    _copiedHash = null;
  }
}
