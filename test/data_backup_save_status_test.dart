import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/data_backup_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import 'test_harness.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    docs = Directory.systemTemp.createTempSync('backup_status_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (call) async => docs.path);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    if (docs.existsSync()) docs.deleteSync(recursive: true);
  });

  Future<ProviderContainer> pumpScreen(
    WidgetTester tester, {
    LedgerState? ledger,
  }) async {
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: ledger),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const DataBackupScreen(),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    return container;
  }

  Future<String?> tapAndReadStatus(
    WidgetTester tester,
    String button,
    Pattern status,
  ) async {
    await tester.ensureVisible(find.text(button));
    await tester.pumpAndSettle();
    await tester.tap(find.text(button));
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      final found = find.textContaining(status);
      if (found.evaluate().isNotEmpty) {
        return (found.evaluate().first.widget as Text).data;
      }
    }
    return null;
  }

  Future<String?> exportStatus(WidgetTester tester) => tapAndReadStatus(
    tester,
    'Export to file',
    RegExp(r'^(Archive|Backup was)'),
  );

  testWidgets(
    'HYG-5 Back up now on an empty wallet does not claim a backup was saved',
    (tester) async {
      await pumpScreen(tester, ledger: emptyLedgerState(userId: 'u1'));

      final status = await tapAndReadStatus(
        tester,
        'Back up now',
        RegExp(r'^(Auto-backup (saved|failed)|Nothing to back up)'),
      );

      expect(status, isNotNull);
      expect(status, isNot(contains('saved')));
      expect(status, startsWith('Nothing to back up'));
      expect(
        Directory('${docs.path}/1Wallet').existsSync() &&
            Directory('${docs.path}/1Wallet').listSync().isNotEmpty,
        isFalse,
      );
    },
  );

  testWidgets(
    'HYG-5 a failed device write without a save dialog never reports the archive as saved',
    (tester) async {
      final container = await pumpScreen(tester);
      final fileName = container
          .read(ledgerProvider.notifier)
          .defaultManualBackupFileName();
      // A directory squatting on the target path makes the archive write fail.
      Directory('${docs.path}/1Wallet/$fileName').createSync(recursive: true);

      final status = await exportStatus(tester);

      expect(
        status,
        isNotNull,
        reason: 'the export must always report an outcome',
      );
      expect(status, isNot(startsWith('Archive saved')));
      expect(status, contains('not saved'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a successful device write reports the real archive path', (
    tester,
  ) async {
    final container = await pumpScreen(tester);
    final fileName = container
        .read(ledgerProvider.notifier)
        .defaultManualBackupFileName();

    final status = await exportStatus(tester);

    final saved = File('${docs.path}/1Wallet/$fileName');
    expect(status, 'Archive saved to ${saved.path}');
    expect(saved.existsSync(), isTrue);
    expect(saved.lengthSync(), greaterThan(0));
  });
}
