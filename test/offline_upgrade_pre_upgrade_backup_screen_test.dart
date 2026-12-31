import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_write_guard.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/data_backup_screen.dart';
import 'package:one_wallet_flutter/src/offline_mode/offline_mode_controller.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';

import 'fixtures/sample_ledger.dart';
import 'offline_mode_fakes.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await SecureKeyStore.clear();
    docs = Directory.systemTemp.createTempSync('pre_upgrade_screen_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (_) async => docs.path);
  });

  tearDown(() {
    LedgerProvidersConfig.disableAutoBackup = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    if (docs.existsSync()) docs.deleteSync(recursive: true);
  });

  testWidgets(
    'Data backup offers the offline wallet set aside by keep cloud (SYN-4)',
    (tester) async {
      final container = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({
          AppModeStore.storageKey: AppMode.offline.name,
        });
        final prefs = await SharedPreferences.getInstance();
        final gateway = FakeUpgradeGateway()
          ..probeResult = const CloudWalletProbe(
            exists: true,
            live: CloudWriteState(cloudRevision: 7),
          );
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            authRepositoryProvider.overrideWithValue(
              FakeAuthRepository(
                signInUser: const AuthUser(
                  id: 'google-uid-1',
                  email: 'owner@example.com',
                  displayName: 'Owner',
                  provider: 'google.com',
                ),
              ),
            ),
            ledgerRepositoryProvider.overrideWithValue(
              MemoryLedgerRepository(sampleLedgerState()),
            ),
            offlineUpgradeCloudGatewayProvider.overrideWithValue(gateway),
          ],
        );
        await container.read(ledgerProvider.notifier).flushPendingWrites();
        final offline = container.read(offlineModeControllerProvider.notifier);
        await offline.startGoogleUpgrade();
        LedgerProvidersConfig.disableAutoBackup = false;
        await offline.resolveCloudWalletChoice(CloudWalletChoice.keepCloud);
        return container;
      }))!;
      addTearDown(container.dispose);
      expect(container.read(ledgerProvider).transactions, isEmpty);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const DataBackupScreen(),
          ),
        ),
      );
      final restore = find.text('Restore offline wallet');
      for (var i = 0; i < 100 && restore.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(find.text('Offline wallet before sign-in'), findsOneWidget);
      expect(restore, findsOneWidget);
    },
  );
}
