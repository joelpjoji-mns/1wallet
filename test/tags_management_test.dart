import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/automation_rules.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/tags_screen.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('savedTags codec & merge', () {
    test('round-trips savedTags and defaults cleanly for legacy snapshots', () {
      final base = sampleLedgerState();
      final withTags = base.copyWith(
        preferences: base.preferences.copyWith(savedTags: ['Travel', 'Work']),
      );
      final decoded = decodeLedgerState(encodeLedgerState(withTags));
      expect(decoded.preferences.savedTags, ['Travel', 'Work']);

      final legacyMap =
          jsonDecode(encodeLedgerState(base)) as Map<String, dynamic>;
      (legacyMap['preferences'] as Map<String, dynamic>).remove('savedTags');
      final legacyDecoded = decodeLedgerState(jsonEncode(legacyMap));
      expect(legacyDecoded.preferences.savedTags, isEmpty);
    });

    test('mergeLedgerStates unions savedTags case-insensitively', () {
      final base = sampleLedgerState();
      final cloud = base.copyWith(
        preferences: base.preferences.copyWith(savedTags: ['Travel', 'Work']),
      );
      final local = base.copyWith(
        preferences: base.preferences.copyWith(
          savedTags: ['work', 'Groceries', '#Tax'],
        ),
      );
      final merged = mergeLedgerStates(cloud: cloud, local: local);
      expect(merged.preferences.savedTags, [
        'Groceries',
        'Tax',
        'Travel',
        'Work',
      ]);
    });
  });

  group('LedgerController tag CRUD', () {
    test('addTag normalizes, persists, and rejects empty/duplicates', () async {
      final base = sampleLedgerState();
      final container = ProviderContainer(
        overrides: [...authenticatedSampleOverrides(ledger: base)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(ledgerProvider.notifier);
      await notifier.addTag('  #Work  ');

      final stateAfterAdd = container.read(ledgerProvider);
      expect(stateAfterAdd.preferences.savedTags, ['Work']);
      expect(collectLedgerTags(stateAfterAdd), contains('Work'));

      await expectLater(notifier.addTag('   '), throwsArgumentError);
      await expectLater(notifier.addTag('work'), throwsArgumentError);
    });

    test(
      'renameTag propagates across saved tags, transactions, and automation rules',
      () async {
        final base = sampleLedgerState();
        final sampleTx = base.transactions.first;
        final tx1 = sampleTx.copyWith(id: 'tx-1', tags: ['Work', 'Trip']);
        final tx2 = sampleTx.copyWith(id: 'tx-2', tags: ['work', 'Personal']);
        final rule = AutomationRule(
          id: 'rule-1',
          name: 'Auto tag work',
          anyTags: const ['Work'],
          excludeTags: const ['Personal'],
          addTags: const ['work'],
          removeTags: const ['Trip'],
        );
        final initial = base.copyWith(
          transactions: [...base.transactions, tx1, tx2],
          preferences: base.preferences.copyWith(
            savedTags: const ['Work', 'Standalone'],
            automationRules: [rule],
          ),
        );

        final container = ProviderContainer(
          overrides: [...authenticatedSampleOverrides(ledger: initial)],
        );
        addTearDown(container.dispose);

        final notifier = container.read(ledgerProvider.notifier);
        await notifier.renameTag('Work', '#Office');

        final updated = container.read(ledgerProvider);
        expect(updated.preferences.savedTags, ['Office', 'Standalone']);
        expect(updated.transactions.firstWhere((t) => t.id == 'tx-1').tags, [
          'Office',
          'Trip',
        ]);
        expect(updated.transactions.firstWhere((t) => t.id == 'tx-2').tags, [
          'Office',
          'Personal',
        ]);
        final updatedRule = updated.preferences.automationRules.single;
        expect(updatedRule.anyTags, ['Office']);
        expect(updatedRule.addTags, ['Office']);
        expect(updatedRule.excludeTags, ['Personal']);
        expect(updatedRule.removeTags, ['Trip']);

        // Casing-only rename succeeds
        await notifier.renameTag('Office', 'OFFICE');
        expect(container.read(ledgerProvider).preferences.savedTags, [
          'OFFICE',
          'Standalone',
        ]);
      },
    );

    test(
      'deleteTag removes tag from saved tags, transactions, and automation rules',
      () async {
        final base = sampleLedgerState();
        final sampleTx = base.transactions.first;
        final tx1 = sampleTx.copyWith(id: 'tx-1', tags: ['Work', 'Keep']);
        final rule = AutomationRule(
          id: 'rule-1',
          name: 'Auto tag work',
          anyTags: const ['Work', 'Keep'],
          addTags: const ['work'],
        );
        final initial = base.copyWith(
          transactions: [...base.transactions, tx1],
          preferences: base.preferences.copyWith(
            savedTags: const ['Work', 'Keep'],
            automationRules: [rule],
          ),
        );

        final container = ProviderContainer(
          overrides: [...authenticatedSampleOverrides(ledger: initial)],
        );
        addTearDown(container.dispose);

        final notifier = container.read(ledgerProvider.notifier);
        await notifier.deleteTag('Work');

        final updated = container.read(ledgerProvider);
        expect(updated.preferences.savedTags, ['Keep']);
        expect(updated.transactions.firstWhere((t) => t.id == 'tx-1').tags, [
          'Keep',
        ]);
        final updatedRule = updated.preferences.automationRules.single;
        expect(updatedRule.anyTags, ['Keep']);
        expect(updatedRule.addTags, isEmpty);
      },
    );
  });

  group('TagsScreen widget tests', () {
    testWidgets('empty state shows Add tag and creates a standalone tag', (
      tester,
    ) async {
      final base = sampleLedgerState();
      final emptyTagsState = base.copyWith(
        transactions: [
          for (final tx in base.transactions) tx.copyWith(tags: const []),
        ],
        preferences: base.preferences.copyWith(savedTags: const []),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [...authenticatedSampleOverrides(ledger: emptyTagsState)],
          child: const MaterialApp(home: TagsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No tags yet'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tags-add-button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('tag-editor-name-field')),
        '  #Vacation  ',
      );
      await tester.tap(find.byKey(const Key('tag-editor-save-button')));
      await tester.pumpAndSettle();

      expect(find.text('Vacation'), findsOneWidget);
      expect(find.text('Not used yet'), findsOneWidget);
    });

    testWidgets('renames and deletes a tag and handles 320px width cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final base = sampleLedgerState();
      final tx = base.transactions.first.copyWith(
        id: 'tx-tagged',
        tags: const ['Groceries'],
      );
      final initial = base.copyWith(
        transactions: [...base.transactions, tx],
        preferences: base.preferences.copyWith(savedTags: const ['Groceries']),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [...authenticatedSampleOverrides(ledger: initial)],
          child: const MaterialApp(home: TagsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('1 transaction'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Rename Groceries -> Food
      await tester.tap(find.byTooltip('Rename Groceries'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tag-editor-name-field')),
        'Food',
      );
      await tester.tap(find.byKey(const Key('tag-editor-save-button')));
      await tester.pumpAndSettle();

      expect(find.text('Food'), findsOneWidget);
      expect(find.text('Groceries'), findsNothing);

      // Delete Food
      await tester.tap(find.byTooltip('Delete Food'));
      await tester.pumpAndSettle();
      expect(find.text('Delete tag "Food"?'), findsOneWidget);
      await tester.tap(find.text('Delete tag'));
      await tester.pumpAndSettle();

      expect(find.text('Food'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
