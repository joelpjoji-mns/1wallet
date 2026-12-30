import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How [SecureClipboard.copySensitive] placed a value on the clipboard.
enum SensitiveCopyResult {
  /// Nothing was copied because the text was empty.
  skipped,

  /// The system clipboard marked the value as sensitive (Android).
  sensitive,

  /// This platform has no sensitive-clipboard flag, so the value was copied
  /// as plain text.
  plainUnsupported,

  /// The sensitive copy failed, so the value fell back to a plain copy that
  /// clipboard previews and keyboards can show.
  plainFallback,
}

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

  static Future<SensitiveCopyResult> copySensitive(
    String text, {
    Duration clearAfter = defaultClearAfter,
  }) async {
    if (text.isEmpty) return SensitiveCopyResult.skipped;
    var result = SensitiveCopyResult.plainUnsupported;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final copied = await _channel.invokeMethod<bool>('copySensitive', {
          'text': text,
        });
        if (copied == true) {
          result = SensitiveCopyResult.sensitive;
        } else {
          debugPrint(
            'Sensitive clipboard copy was refused; using a plain copy.',
          );
          result = SensitiveCopyResult.plainFallback;
        }
      } catch (error) {
        // Never log the copied text; the error type is enough to diagnose.
        debugPrint(
          'Sensitive clipboard copy failed (${error.runtimeType}); '
          'using a plain copy.',
        );
        result = SensitiveCopyResult.plainFallback;
      }
    }
    if (result != SensitiveCopyResult.sensitive) {
      await Clipboard.setData(ClipboardData(text: text));
    }

    _copiedHash = _hash(text);
    _clearTimer?.cancel();
    _clearTimer = Timer(clearAfter, () {
      unawaited(_clearIfUnchanged());
    });
    return result;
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
    } catch (error) {
      // Never throw from an app-scoped background timer, but record that the
      // secret may still be on the clipboard.
      debugPrint('Clipboard auto-clear failed (${error.runtimeType}).');
    }
  }

  @visibleForTesting
  static void resetForTesting() {
    _clearTimer?.cancel();
    _clearTimer = null;
    _copiedHash = null;
  }
}
