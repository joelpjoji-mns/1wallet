import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/utils/secure_clipboard.dart';

const _nativeChannel = MethodChannel('com.joelpjoji.one.wallet/sms');
const _secret = '4111111111111111';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String?> plainCopies;
  late List<String> logs;
  late DebugPrintCallback previousDebugPrint;

  setUp(() {
    plainCopies = [];
    logs = [];
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        plainCopies.add((call.arguments as Map)['text'] as String?);
      }
      return null;
    });
    previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
  });

  tearDown(() {
    debugPrint = previousDebugPrint;
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_nativeChannel, null);
    SecureClipboard.resetForTesting();
  });

  void mockNative(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(_nativeChannel, handler);
  }

  test('a failing native sensitive copy is logged and reported', () async {
    mockNative((call) async {
      throw PlatformException(code: 'clipboard', message: 'denied');
    });

    final result = await SecureClipboard.copySensitive(_secret);

    expect(result, SensitiveCopyResult.plainFallback);
    expect(plainCopies, [_secret]);
    expect(
      logs.where((line) => line.contains('Sensitive clipboard copy failed')),
      hasLength(1),
    );
    expect(logs.any((line) => line.contains(_secret)), isFalse);
  });

  test('a refused native sensitive copy is logged and reported', () async {
    mockNative((call) async => false);

    final result = await SecureClipboard.copySensitive(_secret);

    expect(result, SensitiveCopyResult.plainFallback);
    expect(plainCopies, [_secret]);
    expect(
      logs.where((line) => line.contains('Sensitive clipboard copy')),
      hasLength(1),
    );
  });

  test('a successful native copy stays off the plain clipboard', () async {
    mockNative((call) async => true);

    final result = await SecureClipboard.copySensitive(_secret);

    expect(result, SensitiveCopyResult.sensitive);
    expect(plainCopies, isEmpty);
    expect(logs, isEmpty);
  });

  test(
    'platforms without a sensitive flag copy plainly without a warning',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      final result = await SecureClipboard.copySensitive(_secret);

      expect(result, SensitiveCopyResult.plainUnsupported);
      expect(plainCopies, [_secret]);
      expect(logs, isEmpty);
    },
  );
}
