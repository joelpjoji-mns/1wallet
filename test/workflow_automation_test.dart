import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/workflows/workflow_editor_screen.dart';
import 'package:one_wallet_flutter/src/features/workflows/workflow_templates.dart';
import 'package:one_wallet_flutter/src/features/workflows/workflows_screen.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

TransactionRecord _record(String id, String type, {String? notes}) =>
    sampleLedgerState().transactions
        .firstWhere((t) => t.type == type)
        .copyWith(id: id, name: notes, notes: notes, tags: const []);

void main() {
  setUp(() {
    LedgerProvidersConfig.disableAutoBackup = true;
    SharedPreferences.setMockInitialValues({});
  });

  group('automation matching', () {
    final ride = _record('a', 'expense', notes: 'UBER trip to airport');

    test('splits comma lists and drops case-insensitive duplicates', () {
      expect(splitAutomationList(' Uber, ola ,,uber,  Rapido  bike '), [
        'Uber',
        'ola',
        'Rapido bike',
      ]);
    });

    test('keywords match case-insensitively unless match case is on', () {
      const rule = AutomationRule(
        id: 'r',
        name: 'Rides',
        keywords: ['uber', 'ola'],
        addTags: ['travel'],
      );
      expect(automationRuleMatches(rule, ride), isTrue);
      expect(
        automationRuleMatches(rule.copyWith(caseSensitive: true), ride),
        isFalse,
      );
    });

    test('whole words only skips partial matches', () {
      const rule = AutomationRule(
        id: 'r',
        name: 'Gas',
        keywords: ['gas'],
        wholeWord: true,
        addTags: ['fuel'],
      );
      expect(
        automationRuleMatches(rule, _record('b', 'expense', notes: 'Vegas')),
        isFalse,
      );
      expect(
        automationRuleMatches(
          rule,
          _record('c', 'expense', notes: 'Gas, station 4'),
        ),
        isTrue,
      );
    });

    test('type, minimum amount and plan status narrow matches', () {
      const rule = AutomationRule(
        id: 'r',
        name: 'Rides',
        keywords: ['uber'],
        typeFilter: AutomationTypeFilter.income,
        addTags: ['x'],
      );
      expect(automationRuleMatches(rule, ride), isFalse);
      final big = rule.copyWith(
        typeFilter: AutomationTypeFilter.expense,
        minAmountMinor: ride.baseAmount.amountMinor.abs() + 1,
      );
      expect(automationRuleMatches(big, ride), isFalse);
      final any = big.copyWith(clearMinAmount: true);
      expect(automationRuleMatches(any, ride), isTrue);
      expect(
        automationRuleMatches(any, ride.copyWith(status: 'scheduled')),
        isFalse,
      );
    });

    test('actions add tags once and only set a category of the same kind', () {
      final state = sampleLedgerState();
      const rule = AutomationRule(
        id: 'r',
        name: 'Rides',
        keywords: ['uber'],
        addTags: ['Travel', 'work'],
        categoryId: 'cat-salary',
        markReimbursable: true,
      );
      final tagged = applyAutomationActions(
        rule,
        ride.copyWith(tags: const ['travel']),
        state,
      );
      expect(tagged.tags, ['travel', 'work']);
      expect(tagged.categoryId, ride.categoryId);
      expect(tagged.isReimbursable, isTrue);
      expect(
        identical(applyAutomationActions(rule, tagged, state), tagged),
        isTrue,
      );
    });

    test('rules survive a codec round trip', () {
      const rule = AutomationRule(
        id: 'r',
        name: 'Large',
        enabled: false,
        keywords: ['a'],
        wholeWord: true,
        matchField: AutomationMatchField.notes,
        typeFilter: AutomationTypeFilter.expense,
        accountId: 'acc-bank',
        minAmountMinor: 5000,
        addTags: ['big'],
        categoryId: 'cat-food',
        renameTo: 'Food',
        excludeFromReports: true,
        markTaxDeductible: true,
      );
      final state = sampleLedgerState();
      final restored = decodeLedgerState(
        encodeLedgerState(
          state.copyWith(
            preferences: state.preferences.copyWith(automationRules: [rule]),
          ),
        ),
      );
      expect(
        restored.preferences.automationRules.single.toJson(),
        rule.toJson(),
      );
    });
  });

  group('LedgerController automations', () {
    test(
      'new records are changed but edits to existing ones are not',
      () async {
        final controller = LedgerController(
          const LedgerRepository(),
          initialState: sampleLedgerState(),
        );
        addTearDown(controller.dispose);
        await controller.saveAutomationRule(
          const AutomationRule(
            id: 'r',
            name: 'Coffee',
            keywords: ['coffee'],
            addTags: ['cafe'],
          ),
        );

        final added = await controller.upsertTransaction(
          type: 'expense',
          accountId: 'acc-cash',
          amountMinor: 25000,
          name: 'Morning COFFEE',
        );
        final stored = controller.state.transactions.firstWhere(
          (t) => t.id == added.id,
        );
        expect(stored.tags, contains('cafe'));

        await controller.upsertTransaction(
          id: added.id,
          type: 'expense',
          accountId: 'acc-cash',
          amountMinor: 25000,
          name: 'Morning COFFEE',
          tags: const [],
        );
        expect(
          controller.state.transactions
              .firstWhere((t) => t.id == added.id)
              .tags,
          isEmpty,
        );

        await controller.setAutomationRuleEnabled('r', false);
        final paused = await controller.upsertTransaction(
          type: 'expense',
          accountId: 'acc-cash',
          amountMinor: 25000,
          name: 'Coffee again',
        );
        expect(
          controller.state.transactions
              .firstWhere((t) => t.id == paused.id)
              .tags,
          isEmpty,
        );
      },
    );

    test('saving with applyToExisting updates matching history', () async {
      final controller = LedgerController(
        const LedgerRepository(),
        initialState: sampleLedgerState(),
      );
      addTearDown(controller.dispose);
      final changed = await controller.saveAutomationRule(
        const AutomationRule(
          id: 'r',
          name: 'Transit',
          keywords: ['metro'],
          addTags: ['transit'],
        ),
        applyToExisting: true,
      );
      expect(changed, 1);
      expect(
        controller.state.transactions.firstWhere((t) => t.id == 'tx-ride').tags,
        contains('transit'),
      );
      expect(
        await controller.saveAutomationRule(
          controller.state.preferences.automationRules.single,
          applyToExisting: true,
        ),
        0,
      );

      await controller.deleteAutomationRule('r');
      expect(controller.state.preferences.automationRules, isEmpty);
    });

    test(
      'purgeAccount removes a deleted account and all its records',
      () async {
        final controller = LedgerController(
          const LedgerRepository(),
          initialState: sampleLedgerState(),
        );
        addTearDown(controller.dispose);
        bool touchesBank(TransactionRecord t) =>
            t.accountId == 'acc-bank' || t.counterAccountId == 'acc-bank';
        final otherCount = controller.state.transactions
            .where((t) => !touchesBank(t))
            .length;

        expect(await controller.purgeAccount('acc-bank'), 0);
        expect(accountById(controller.state, 'acc-bank'), isNotNull);

        await controller.deleteAccount('acc-bank');
        expect(await controller.purgeAccount('acc-bank'), greaterThan(0));
        expect(accountById(controller.state, 'acc-bank'), isNull);
        expect(controller.state.transactions.where(touchesBank), isEmpty);
        expect(controller.state.transactions.length, otherCount);
      },
    );
  });

  group('Workflows screens', () {
    Future<ProviderContainer> pumpWorkflows(
      WidgetTester tester, {
      String initial = '/workflows',
    }) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final base = sampleLedgerState();
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(base);
      final router = GoRouter(
        initialLocation: initial,
        routes: [
          GoRoute(
            path: '/workflows',
            builder: (context, state) => const WorkflowsScreen(),
          ),
          GoRoute(
            path: '/workflows/new',
            builder: (context, state) => WorkflowEditorScreen(
              template: WorkflowTemplate.fromName(
                state.uri.queryParameters['template'],
              ),
            ),
          ),
          GoRoute(
            path: '/workflows/:id',
            builder: (context, state) =>
                WorkflowEditorScreen(ruleId: state.pathParameters['id']),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('creates a keyword tag rule from a template at 320px', (
      tester,
    ) async {
      final container = await pumpWorkflows(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Put routine edits on autopilot'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workflow-template-tag')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.enterText(
        find.byKey(const ValueKey('workflow-keywords')),
        'metro, ola',
      );
      await tester.enterText(
        find.byKey(const ValueKey('workflow-tags')),
        '#transit',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 existing record would change'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.check_rounded));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final state = container.read(ledgerProvider);
      final rule = state.preferences.automationRules.single;
      expect(rule.keywords, ['metro', 'ola']);
      expect(rule.addTags, ['transit']);
      expect(
        state.transactions.firstWhere((t) => t.id == 'tx-ride').tags,
        contains('transit'),
      );
      expect(find.byKey(ValueKey('workflow-rule-${rule.id}')), findsOneWidget);
    });

    testWidgets('editor refuses to save a rule without an action', (
      tester,
    ) async {
      final container = await pumpWorkflows(tester, initial: '/workflows/new');
      await tester.enterText(
        find.byKey(const ValueKey('workflow-name')),
        'Empty',
      );
      await tester.enterText(
        find.byKey(const ValueKey('workflow-keywords')),
        'metro',
      );
      await tester.tap(find.byIcon(Icons.check_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Choose at least one thing to do.'), findsOneWidget);
      expect(
        container.read(ledgerProvider).preferences.automationRules,
        isEmpty,
      );
    });
  });
}
