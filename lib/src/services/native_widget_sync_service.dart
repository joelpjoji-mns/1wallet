import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/ledger_models.dart';
import 'native_widget_snapshot.dart';

/// Publishes one atomic offline snapshot; Android renders real RemoteViews.
class NativeWidgetSyncService {
  NativeWidgetSyncService._();

  static const _channel = MethodChannel('onewallet.native_widgets');
  static Future<void> _writes = Future<void>.value();
  static int _generation = 0;

  static Future<void> _saveSnapshot(Map<String, Object?> snapshot) async {
    await _channel.invokeMethod<void>('publish', jsonEncode(snapshot));
  }

  static Future<void> syncWidgets(
    LedgerState state, {
    NativeWidgetAvailability availability = NativeWidgetAvailability.ready,
    Map<String, Object>? appearance,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    final generation = ++_generation;
    if (availability == NativeWidgetAvailability.ready &&
        !state.preferences.privacyModeEnabled) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (generation != _generation) return;
    _writes = _writes
        .catchError((Object error, StackTrace stack) {
          debugPrint('Previous native widget publication failed: $error');
          debugPrintStack(stackTrace: stack);
        })
        .then((_) async {
          if (generation != _generation) return;
          try {
            final snapshot = buildNativeWidgetSnapshot(
              state,
              now: DateTime.now(),
              availability: availability,
              appearance: appearance,
            );
            await _saveSnapshot(snapshot);
          } catch (error, stack) {
            debugPrint('Native widgets could not update: $error');
            debugPrintStack(stackTrace: stack);
            // Replace obsolete sensitive data with an explicit error, not zeros.
            await _saveSnapshot({
              'version': 2,
              'availability': 'error',
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
              'appearance': ?appearance,
            });
          }
        });
    await _writes;
  }
}
