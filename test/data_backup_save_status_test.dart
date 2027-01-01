import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/settings/data_backup_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

/// Save dialog stand-in: records what the app asked to save and answers with
/// [result] (null = the user cancelled).
class _FakeSaveDialog extends FilePickerPlatform {
  Uri? result;
  final saves = <({String fileName, String mimeType, Uint8List bytes})>[];

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    saves.add((fileName: fileName, mimeType: mimeType, bytes: bytes));
    return result;
  }
}

LedgerState _walletWithCardSecret(String cipher) {
  final base = sampleLedgerState();
  return base.copyWith(
    accounts: [
      for (final account in base.accounts)
        account.id == 'acc-card'
            ? account.copyWith(
                encryptedDetails: {
                  'number': cipher,
                  'lastStatementCurrency': 'INR',
                },
              )
            : account,
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  late FilePickerPlatform originalPicker;
  late _FakeSaveDialog saveDialog;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    docs = Directory.systemTemp.createTempSync('backup_status_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (call) async => docs.path);
    originalPicker = FilePickerPlatform.instance;
    saveDialog = _FakeSaveDialog();
    FilePickerPlatform.instance = saveDialog;
  });

  tearDown(() {
    FilePickerPlatform.instance = originalPicker;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    if (docs.existsSync()) docs.deleteSync(recursive: true);
  });

  List<File> filesOnDevice() =>
      docs.listSync(recursive: true).whereType<File>().toList();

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

  /// Lets real async work (isolates, key storage) run until [finder] shows.
  Future<bool> waitFor(
    WidgetTester tester,
    Finder finder, {
    int attempts = 100,
  }) async {
    for (var i = 0; i < attempts; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (finder.evaluate().isNotEmpty) return true;
    }
    return false;
  }

  Future<void> tapButton(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
  }

  Future<String?> status(WidgetTester tester, Pattern pattern) async {
    final found = find.textContaining(pattern);
    if (!await waitFor(tester, found, attempts: 300)) return null;
    return (found.evaluate().first.widget as Text).data;
  }

  Future<void> exportWithPassword(WidgetTester tester) async {
    await tapButton(tester, 'Export to file');
    expect(await waitFor(tester, find.text('Protect your backup')), isTrue);
    await tester.enterText(find.byType(AppGlassTextField).at(0), 'fixture-pw');
    await tester.enterText(find.byType(AppGlassTextField).at(1), 'fixture-pw');
    await tester.tap(find.text('Encrypt backup'));
    await tester.pump();
  }

  final exportOutcome = RegExp(
    r'^(Password-protected backup saved|Backup was)',
  );

  testWidgets(
    'HYG-5 Back up now on an empty wallet does not claim a backup was saved',
    (tester) async {
      await pumpScreen(tester, ledger: emptyLedgerState(userId: 'u1'));

      await tapButton(tester, 'Back up now');
      final text = await status(
        tester,
        RegExp(r'^(Auto-backup (saved|failed)|Nothing to back up)'),
      );

      expect(text, isNotNull);
      expect(text, isNot(contains('saved')));
      expect(text, startsWith('Nothing to back up'));
      expect(filesOnDevice(), isEmpty);
    },
  );

  testWidgets(
    'CORE-07 a cancelled save dialog writes nothing anywhere and says so',
    (tester) async {
      await pumpScreen(tester);

      await exportWithPassword(tester);
      final text = await status(tester, exportOutcome);

      expect(text, startsWith('Backup was not saved'));
      expect(saveDialog.saves, hasLength(1));
      expect(filesOnDevice(), isEmpty, reason: 'no fallback copy on disk');
      expect(find.byKey(DataBackupScreen.lastExportKey), findsOneWidget);
      expect(find.text('No password-protected export yet.'), findsOneWidget);
    },
  );

  testWidgets(
    'CORE-05 Export to file saves a password-protected backup where the '
    'user picked, with an impersonal name, and shows its date',
    (tester) async {
      final picked = File('${docs.path}/picked/1wallet_backup.onewallet');
      saveDialog.result = picked.uri;
      await pumpScreen(tester);

      await exportWithPassword(tester);
      final text = await status(tester, exportOutcome);

      expect(
        text,
        'Password-protected backup saved to ${picked.uri.toFilePath()}',
      );
      final save = saveDialog.saves.single;
      expect(
        save.fileName,
        matches(RegExp(r'^1wallet_backup_\d{4}-\d{2}-\d{2}\.onewallet$')),
      );
      final envelope = jsonDecode(utf8.decode(save.bytes)) as Map;
      expect(envelope['format'], 'onewallet.encrypted.backup');
      expect(filesOnDevice(), isEmpty, reason: 'only the dialog saves');
      expect(
        find.textContaining('Last password-protected export: '),
        findsOneWidget,
      );
    },
  );

  testWidgets('CORE-07 the unencrypted export is labelled, confirmed, picker '
      'only, and leaves secure details out', (tester) async {
    final picked = File('${docs.path}/picked/export.json');
    saveDialog.result = picked.uri;
    await pumpScreen(tester, ledger: _walletWithCardSecret('v2:fixture-only'));

    expect(find.text('Unencrypted export'), findsOneWidget);
    await tapButton(tester, 'Export JSON');
    expect(await waitFor(tester, find.text('Export unencrypted')), isTrue);
    await tester.tap(find.text('Export unencrypted'));
    final text = await status(
      tester,
      RegExp(r'^(Unencrypted export saved|Backup was)'),
    );

    expect(text, 'Unencrypted export saved to ${picked.uri.toFilePath()}');
    final save = saveDialog.saves.single;
    expect(
      save.fileName,
      matches(RegExp(r'^1wallet_unencrypted_export_\d{4}-\d{2}-\d{2}\.json$')),
    );
    expect(save.mimeType, 'application/json');
    final json = utf8.decode(save.bytes);
    expect(json, isNot(contains('v2:fixture-only')));
    expect(json, contains('lastStatementCurrency'));
    expect(filesOnDevice(), isEmpty);
  });

  testWidgets('CORE-05 export warns and names accounts whose secure details '
      'cannot be opened on this phone', (tester) async {
    await pumpScreen(tester, ledger: _walletWithCardSecret('v2:AAAA:BBBB'));

    await tapButton(tester, 'Export to file');
    final warning = find.text('Some secure details can\'t be exported');
    expect(await waitFor(tester, warning), isTrue);
    expect(find.textContaining('Axis Credit Card'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Protect your backup'), findsNothing);
    expect(saveDialog.saves, isEmpty);
  });
}
