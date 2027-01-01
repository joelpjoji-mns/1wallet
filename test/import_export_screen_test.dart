import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/import_export/import_export_screen.dart';
import 'package:one_wallet_flutter/src/imports/picked_text_file.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

class _Picker extends FilePickerPlatform {
  Uint8List? bytes;
  Uri? result;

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
    this.bytes = bytes;
    return result;
  }
}

void main() {
  setUp(() => LedgerProvidersConfig.disableAutoBackup = true);

  Future<ProviderContainer> mount(WidgetTester tester) async {
    final seed = sampleLedgerState().copyWith(transactions: []);
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: seed),
    );
    addTearDown(container.dispose);
    await container.read(ledgerProvider.notifier).restoreLedgerState(seed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ImportExportScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets(
    'preview rejects bad dates and reimport skips rows without notes',
    (tester) async {
      final container = await mount(tester);
      const file = PickedTextFile(
        name: 'statement.csv',
        text: 'date,amount,type\n2026-03-01,4.50,expense\nsoon,3,expense\n',
      );
      final dynamic screen = tester.state(find.byType(ImportExportScreen));
      screen.debugFile = file;
      await tester.pumpAndSettle();
      expect(
        find.text('1 ready · 0 already in your wallet · 1 cannot be imported'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byKey(const Key('import-confirm')));
      await tester.tap(find.byKey(const Key('import-confirm')));
      await tester.pumpAndSettle();
      expect(container.read(ledgerProvider).transactions, hasLength(1));
      expect(find.textContaining('Imported 1. Skipped 0'), findsOneWidget);
      screen.debugFile = file;
      await tester.pumpAndSettle();
      expect(
        find.text('0 ready · 1 already in your wallet · 1 cannot be imported'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('import-confirm')))
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('settings entry opens the import export route', (tester) async {
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(),
    );
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    router.go('/settings');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final entry = find.text('Import & export');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ImportExportScreen), findsOneWidget);
    expect(tester.takeException(), isNull);

    router.go('/sync');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.ensureVisible(find.text('Import & export'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import & export'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ImportExportScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('export passes CSV to picker and reports cancel or save', (
    tester,
  ) async {
    final oldPicker = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = oldPicker);
    await mount(tester);
    final button = find.byKey(const Key('export-save'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(utf8.decode(picker.bytes!), contains('date'));
    expect(find.textContaining('Not saved.'), findsOneWidget);
    picker.result = Uri.file('transactions.csv');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('CSV saved.'), findsOneWidget);
  });

  testWidgets('reversed export dates are rejected before saving', (
    tester,
  ) async {
    final oldPicker = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = oldPicker);
    await mount(tester);

    Future<void> choose(String key, String date) async {
      final button = find.byKey(Key(key));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Switch to input'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), date);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    await choose('export-from', '12/31/2026');
    await choose('export-to', '01/01/2026');
    await tester.ensureVisible(find.byKey(const Key('export-save')));
    await tester.tap(find.byKey(const Key('export-save')));
    await tester.pumpAndSettle();
    expect(
      find.text('The start date must be before the end date.'),
      findsOneWidget,
    );
    expect(picker.bytes, isNull);
  });
}
