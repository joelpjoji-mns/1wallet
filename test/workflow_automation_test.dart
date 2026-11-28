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
        excludeKeywords: ['refund'],
        accountIds: ['acc-bank', 'acc-card'],
        excludeAccountIds: ['acc-cash'],
        categoryIds: ['cat-food', kAutomationUncategorized],
        excludeCategoryIds: ['cat-grocery'],
        anyTags: ['work'],
        excludeTags: ['done'],
        minAmountMinor: 5000,
        maxAmountMinor: 90000,
        addTags: ['big'],
        removeTags: ['todo'],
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

  group('automation scopes', () {
    final ride = _record('a', 'expense', notes: 'UBER trip to airport');
    const categories = [
      Category(id: 'p', name: 'Travel', kind: 'expense'),
      Category(id: 'c', name: 'Cabs', kind: 'expense', parentId: 'p'),
      Category(id: 'g', name: 'Airport', kind: 'expense', parentId: 'c'),
      Category(id: 'o', name: 'Food', kind: 'expense'),
    ];

    test('accounts match any selected and skip excluded ones', () {
      final rule = AutomationRule(
        id: 'r',
        name: 'Accounts',
        accountIds: [ride.accountId, 'acc-other'],
        addTags: const ['x'],
      );
      expect(automationRuleMatches(rule, ride), isTrue);
      expect(
        automationRuleMatches(
          rule.copyWith(accountIds: const ['acc-other']),
          ride,
        ),
        isFalse,
      );
      expect(
        automationRuleMatches(
          rule.copyWith(excludeAccountIds: [ride.accountId]),
          ride,
        ),
        isFalse,
      );
      final transfer = ride.copyWith(counterAccountId: 'acc-skip');
      expect(
        automationRuleMatches(
          rule.copyWith(excludeAccountIds: const ['acc-skip']),
          transfer,
        ),
        isFalse,
      );
    });

    test('categories cover every subcategory level and uncategorized', () {
      const rule = AutomationRule(
        id: 'r',
        name: 'Travel',
        categoryIds: ['p'],
        addTags: ['x'],
      );
      bool matches(AutomationRule rule, String? categoryId) =>
          automationRuleMatches(
            rule,
            ride.copyWith(categoryId: categoryId),
            categories: categories,
          );
      expect(matches(rule, 'g'), isTrue);
      expect(matches(rule, 'c'), isTrue);
      expect(matches(rule, 'o'), isFalse);
      expect(
        matches(rule.copyWith(excludeCategoryIds: const ['c']), 'g'),
        isFalse,
      );
      expect(
        matches(rule.copyWith(excludeCategoryIds: const ['c']), 'p'),
        isTrue,
      );
      const uncategorized = AutomationRule(
        id: 'u',
        name: 'Uncategorized',
        categoryIds: [kAutomationUncategorized],
        addTags: ['x'],
      );
      expect(
        automationRuleMatches(
          uncategorized,
          TransactionRecord(
            id: 'n',
            type: 'expense',
            status: 'cleared',
            source: 'manual',
            accountId: ride.accountId,
            amount: ride.amount,
            baseAmount: ride.baseAmount,
            occurredAt: ride.occurredAt,
          ),
          categories: categories,
        ),
        isTrue,
      );
      expect(matches(uncategorized, 'o'), isFalse);
      // A category that no longer exists (e.g. from an import) counts too.
      expect(matches(uncategorized, 'deleted-category'), isTrue);
    });

    test('tags, excluded keywords and a maximum amount narrow matches', () {
      final tagged = ride.copyWith(tags: const ['Work', 'todo']);
      const rule = AutomationRule(
        id: 'r',
        name: 'Work',
        anyTags: ['work'],
        addTags: ['x'],
      );
      expect(automationRuleMatches(rule, tagged), isTrue);
      expect(automationRuleMatches(rule, ride), isFalse);
      expect(
        automationRuleMatches(
          rule.copyWith(excludeTags: const ['TODO']),
          tagged,
        ),
        isFalse,
      );
      const keywords = AutomationRule(
        id: 'k',
        name: 'Uber',
        keywords: ['uber'],
        excludeKeywords: ['airport'],
        addTags: ['x'],
      );
      expect(automationRuleMatches(keywords, ride), isFalse);
      expect(
        automationRuleMatches(
          keywords.copyWith(excludeKeywords: const []),
          ride,
        ),
        isTrue,
      );
      final amount = ride.baseAmount.amountMinor.abs();
      const capped = AutomationRule(id: 'm', name: 'Small', addTags: ['x']);
      expect(
        automationRuleMatches(
          capped.copyWith(maxAmountMinor: amount - 1),
          ride,
        ),
        isFalse,
      );
      expect(
        automationRuleMatches(capped.copyWith(maxAmountMinor: amount), ride),
        isTrue,
      );
    });

    test('remove tags runs before add tags so a rule can swap tags', () {
      final state = sampleLedgerState();
      const rule = AutomationRule(
        id: 'r',
        name: 'Swap',
        anyTags: ['pending'],
        removeTags: ['PENDING'],
        addTags: ['done'],
      );
      final record = ride.copyWith(tags: const ['pending', 'work']);
      final next = applyAutomationActions(rule, record, state);
      expect(next.tags, ['work', 'done']);
      expect(automationRuleMatches(rule, next), isFalse);
      const untag = AutomationRule(
        id: 'u',
        name: 'Untag',
        anyTags: ['work'],
        removeTags: ['work'],
      );
      expect(untag.hasAction, isTrue);
      expect(applyAutomationActions(untag, record, state).tags, ['pending']);
    });

    test('rules saved with a single account load into the account list', () {
      final rule = AutomationRule.fromJson({
        'id': 'r',
        'name': 'Old',
        'accountId': 'acc-bank',
        'addTags': ['x'],
      })!;
      expect(rule.accountIds, ['acc-bank']);
      expect(rule.toJson().containsKey('accountId'), isFalse);
    });

    test('all-words and match styles compare keywords as chosen', () {
      final record = _record('k', 'expense', notes: 'Amazon Prime renewal');
      const rule = AutomationRule(
        id: 'r',
        name: 'Prime',
        keywords: ['amazon', 'prime'],
        keywordMode: AutomationKeywordMode.all,
        addTags: ['x'],
      );
      expect(automationRuleMatches(rule, record), isTrue);
      expect(
        automationRuleMatches(
          rule.copyWith(keywords: ['amazon', 'kindle']),
          record,
        ),
        isFalse,
      );
      final starts = rule.copyWith(
        keywords: ['amazon'],
        matchStyle: AutomationMatchStyle.startsWith,
      );
      expect(automationRuleMatches(starts, record), isTrue);
      expect(
        automationRuleMatches(starts.copyWith(keywords: ['prime']), record),
        isFalse,
      );
      final exact = rule.copyWith(
        keywords: ['amazon prime renewal'],
        matchStyle: AutomationMatchStyle.exact,
      );
      expect(automationRuleMatches(exact, record), isTrue);
      expect(
        automationRuleMatches(exact.copyWith(keywords: ['amazon']), record),
        isFalse,
      );
    });

    test(
      'source, weekday, date window and foreign currency narrow matches',
      () {
        final saturday = ride.copyWith(
          source: 'sms',
          occurredAt: DateTime(2025, 3, 8, 14),
        );
        const rule = AutomationRule(id: 'r', name: 'R', addTags: ['x']);
        expect(
          automationRuleMatches(
            rule.copyWith(sources: [AutomationSource.sms]),
            saturday,
          ),
          isTrue,
        );
        expect(
          automationRuleMatches(
            rule.copyWith(sources: [AutomationSource.manual]),
            saturday,
          ),
          isFalse,
        );
        expect(
          automationRuleMatches(rule.copyWith(weekdays: [6, 7]), saturday),
          isTrue,
        );
        expect(
          automationRuleMatches(rule.copyWith(weekdays: [1]), saturday),
          isFalse,
        );
        final window = rule.copyWith(
          activeFrom: DateTime(2025, 3, 1),
          activeUntil: DateTime(2025, 3, 8),
        );
        expect(automationRuleMatches(window, saturday), isTrue);
        expect(
          automationRuleMatches(
            window,
            saturday.copyWith(occurredAt: DateTime(2025, 3, 9, 0, 30)),
          ),
          isFalse,
        );
        final foreign = rule.copyWith(foreignCurrencyOnly: true);
        expect(automationRuleMatches(foreign, saturday), isFalse);
        expect(
          automationRuleMatches(
            foreign,
            saturday.copyWith(
              amount: const Money(amountMinor: 1000, currency: 'EUR'),
            ),
          ),
          isTrue,
        );
      },
    );

    test('append note adds once and stop rule halts later rules', () {
      final state = sampleLedgerState();
      const note = AutomationRule(
        id: 'n',
        name: 'Note',
        keywords: ['uber'],
        appendNote: 'Claim from office',
        stopProcessing: true,
      );
      const tag = AutomationRule(
        id: 't',
        name: 'Tag',
        keywords: ['uber'],
        addTags: ['travel'],
      );
      final once = applyAutomationRules([note, tag], ride, state);
      expect(once.notes, 'UBER trip to airport\nClaim from office');
      expect(once.tags, isEmpty);
      expect(
        identical(applyAutomationActions(note, once, state), once),
        isTrue,
      );
      // A rule that changes nothing does not stop the rules after it.
      expect(applyAutomationRules([note, tag], once, state).tags, ['travel']);
    });

    test('new fields survive a JSON round trip', () {
      final rule = AutomationRule(
        id: 'r',
        name: 'Trip',
        keywordMode: AutomationKeywordMode.all,
        matchStyle: AutomationMatchStyle.startsWith,
        sources: const [AutomationSource.import, AutomationSource.receipt],
        weekdays: const [6, 7],
        activeFrom: DateTime(2025, 1, 2),
        activeUntil: DateTime(2025, 1, 9),
        foreignCurrencyOnly: true,
        appendNote: 'Trip',
        stopProcessing: true,
      );
      final back = AutomationRule.fromJson(rule.toJson())!;
      expect(back.keywordMode, AutomationKeywordMode.all);
      expect(back.matchStyle, AutomationMatchStyle.startsWith);
      expect(back.sources, rule.sources);
      expect(back.weekdays, [6, 7]);
      expect(back.activeFrom, DateTime(2025, 1, 2));
      expect(back.activeUntil, DateTime(2025, 1, 9));
      expect(back.foreignCurrencyOnly, isTrue);
      expect(back.appendNote, 'Trip');
      expect(back.stopProcessing, isTrue);
      expect(
        AutomationRule.fromJson({'id': 'x', 'name': 'x'})!.toJson().keys,
        isNot(contains('sources')),
      );
    });

    test('every template builds a rule that is valid once completed', () {
      for (final template in WorkflowTemplate.values) {
        final rule = template.build('t');
        final completed = rule.copyWith(
          keywords: rule.hasCondition ? null : ['x'],
          addTags: rule.hasAction ? null : ['y'],
        );
        expect(completed.isValid, isTrue, reason: template.name);
      }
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

    test('rules can be reordered, duplicated and run together', () async {
      final controller = LedgerController(
        const LedgerRepository(),
        initialState: sampleLedgerState(),
      );
      addTearDown(controller.dispose);
      await controller.saveAutomationRule(
        const AutomationRule(
          id: 'a',
          name: 'Stop',
          keywords: ['metro'],
          addTags: ['first'],
          stopProcessing: true,
        ),
      );
      await controller.saveAutomationRule(
        const AutomationRule(
          id: 'b',
          name: 'Second',
          keywords: ['metro'],
          addTags: ['second'],
        ),
      );
      await controller.reorderAutomationRules(['b', 'missing', 'a']);
      expect(controller.state.preferences.automationRules.map((r) => r.id), [
        'b',
        'a',
      ]);

      final copy = await controller.duplicateAutomationRule('b', 'c');
      expect(copy!.enabled, isFalse);
      expect(copy.name, 'Second (copy)');
      expect(controller.state.preferences.automationRules.map((r) => r.id), [
        'b',
        'c',
        'a',
      ]);

      expect(await controller.runAutomationsOnExisting(), 1);
      expect(
        controller.state.transactions.firstWhere((t) => t.id == 'tx-ride').tags,
        containsAll(['second', 'first']),
      );
      expect(await controller.runAutomationsOnExisting(), 0);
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
