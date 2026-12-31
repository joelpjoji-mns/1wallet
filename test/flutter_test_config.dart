import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:one_wallet_flutter/src/app/one_wallet_app.dart'
    show BatteryPromptConfig;
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';

import 'test_harness.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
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
