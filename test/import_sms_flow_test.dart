import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'test_harness.dart';

const _sms =
    'HDFC Bank: INR 890.00 debited from card XX1234 at SWIGGY on 08-Jun.';

Future<(ProviderContainer, GoRouter)> _pumpApp(WidgetTester tester) async {
  await initializeDateFormatting('en_IN');
  await tester.binding.setSurfaceSize(const Size(1080, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer(
    overrides: authenticatedSampleOverrides(),
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerConfig: router,
        theme: AppTheme.light(),
        darkTheme: AppTheme.amoled(),
      ),
    ),
  );
  return (container, router);
}

/// AppGlassTextField renders a GlassTextField built on EditableText.
Finder _glassField(int index) => find.descendant(
  of: find.byType(AppGlassTextField).at(index),
  matching: find.byType(EditableText),
);

/// Confirming a capture opens the add-record form; Save posts it.
Future<void> _saveAddRecord(WidgetTester tester) async {
  await tester.pumpAndSettle();
  final save = find.byType(HeaderSaveAction);
  expect(save, findsOneWidget);
  await tester.tap(save);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('SMS capture "Test a message" previews and queues a candidate', (
    tester,
  ) async {
    final (container, router) = await _pumpApp(tester);
    router.go('/import-sms');
    await tester.pumpAndSettle();

    final smsField = find.descendant(
      of: find.widgetWithText(AppGlassTextField, 'SMS text'),
      matching: find.byType(EditableText),
    );
    await tester.dragUntilVisible(
      smsField,
      find.byType(Scrollable).first,
      const Offset(0, -200),
    );
    await tester.enterText(smsField, _sms);
    await tester.pumpAndSettle();
    expect(find.text('SWIGGY'), findsWidgets);
    expect(find.text('Expense'), findsWidgets);

    final beforeIds = container
        .read(ledgerProvider)
        .captureCandidates
        .map((c) => c.id)
        .toSet();
    final add = find.text('Add to review');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();

    final added = container
        .read(ledgerProvider)
        .captureCandidates
        .where((c) => !beforeIds.contains(c.id))
        .single;
    expect(added.merchant, 'SWIGGY');
    expect(added.parsedAmount?.amountMinor, 89000);
    expect(added.status, 'pending');
  });

  testWidgets('Review queue Confirm opens the form and Save posts the SMS', (
    tester,
  ) async {
    final (container, router) = await _pumpApp(tester);
    final candidate = await container
        .read(ledgerProvider.notifier)
        .importSmsMessage(_sms);
    // Only the imported SMS may offer "Confirm", whatever the time of day.
    for (final other in container.read(ledgerProvider).captureCandidates) {
      if (other.id == candidate!.id) continue;
      await container
          .read(ledgerProvider.notifier)
          .updateCaptureCandidateStatus(other.id, 'dismissed');
    }
    final before = container.read(ledgerProvider).transactions.length;

    router.go('/review');
    await tester.pumpAndSettle();
    final confirm = find.text('Confirm').first;
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await _saveAddRecord(tester);

    final state = container.read(ledgerProvider);
    expect(state.transactions.length, before + 1);
    final posted = state.transactions.firstWhere((t) => t.name == 'SWIGGY');
    expect(posted.source, 'sms');
    expect(posted.amount.amountMinor, 89000);
    expect(
      state.captureCandidates.firstWhere((c) => c.id == candidate!.id).status,
      'approved',
    );
  });

  testWidgets('Capture detail edits parsed fields before confirming', (
    tester,
  ) async {
    final (container, router) = await _pumpApp(tester);
    final candidate = await container
        .read(ledgerProvider.notifier)
        .importSmsMessage(_sms);
    final before = container.read(ledgerProvider).transactions.length;

    router.go('/capture/${candidate!.id}');
    await tester.pumpAndSettle();

    // Parsed fields: amount first, then merchant / notes.
    await tester.enterText(_glassField(0), '1234');
    await tester.enterText(_glassField(1), 'Edited merchant');
    final confirm = find.text('Confirm');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await _saveAddRecord(tester);

    final state = container.read(ledgerProvider);
    expect(state.transactions.length, before + 1);
    final posted = state.transactions.firstWhere(
      (t) => t.name == 'Edited merchant',
    );
    expect(posted.amount.amountMinor, 123400);
    expect(
      state.captureCandidates.firstWhere((c) => c.id == candidate.id).status,
      'approved',
    );
  });
}
