import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:one_wallet_flutter/src/app/one_wallet_app.dart'
    show BatteryPromptConfig;
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';

import 'test_harness.dart';

/// Text edges are drawn differently on each system and the baselines come from
/// Windows, so other systems render the widgets but do not compare the images.
/// The golden-images job in pr-validation.yml enforces them.
class _OtherPlatformGoldens extends GoldenFileComparator {
  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    debugPrint('Golden $golden is only compared on Windows.');
    return true;
  }

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) =>
      throw UnsupportedError('Update golden images on Windows.');
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isWindows) goldenFileComparator = _OtherPlatformGoldens();
  LedgerProvidersConfig.disableAutoBackup = true;
  BatteryPromptConfig.enabled = false;
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  harnessPrefs = await SharedPreferences.getInstance();
  setUp(() async => harnessPrefs = await SharedPreferences.getInstance());
  CaptureQueue.client = MemoryCaptureQueue();
  await LiquidGlassWidgets.initialize(
    enablePerformanceMonitor: false,
    warmUpMode: GlassWarmUpMode.never,
  );
  await testMain();
}
