import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/features/accounts/accounts_screen.dart';
import 'package:one_wallet_flutter/src/features/onboarding/feature_guide_content.dart';
import 'package:one_wallet_flutter/src/features/onboarding/feature_guide_stage.dart';
import 'package:one_wallet_flutter/src/features/onboarding/feature_guides_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await initializeDateFormatting('en_IN');
  });

  group('Compact account cards', () {
    testWidgets('compact PremiumRow reduces vertical height vs standard row', (
      tester,
    ) async {
      Future<double> measureHeight({required bool compact}) async {
        final key = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 358,
                    child: PremiumRow(
                      key: key,
                      compact: compact,
                      icon: Icons.account_balance_outlined,
                      title: 'Everyday Bank',
                      subtitle: 'Bank · INR · Everyday',
                      meta: '₹1,42,350.00',
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester.getSize(find.byKey(key)).height;
      }

      final standardHeight = await measureHeight(compact: false);
      final compactHeight = await measureHeight(compact: true);

      expect(
        compactHeight,
        lessThan(standardHeight - 12),
        reason: 'Compact account rows must reduce top/bottom vertical padding meaningfully.',
      );
    });

    testWidgets(
      'AccountsScreen renders compact rows with non-overlapping drag handles',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: authenticatedSampleOverrides(prefs: prefs),
            child: MaterialApp(
              theme: AppTheme.amoled(),
              home: const Scaffold(body: AccountsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rows = find.byType(PremiumRow);
        expect(rows, findsWidgets);

        final firstRow = tester.widget<PremiumRow>(rows.first);
        expect(firstRow.compact, isTrue);
        expect(firstRow.showDisclosure, isFalse);
        expect(firstRow.endTrailing, isNotNull);

        // Ensure default ReorderableListView handles are disabled so they do
        // not overlap the row trailing icon.
        final reorderable = tester.widget<ReorderableListView>(
          find.byType(ReorderableListView),
        );
        expect(reorderable.buildDefaultDragHandles, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Feature guides & workflows redesign', () {
    test('every catalog entry has valid beginner steps and unique IDs', () {
      final ids = <String>{};
      for (final guide in featureGuideCatalog) {
        expect(ids.add(guide.id), isTrue, reason: 'Duplicate id ${guide.id}');
        expect(guide.steps, isNotEmpty, reason: '${guide.id} has no steps');
        expect(guide.summary, isNotEmpty);
        expect(guide.whereLabel, isNotEmpty);
        for (final step in guide.steps) {
          expect(step.title, isNotEmpty);
          expect(step.whereToGo, isNotEmpty);
          expect(step.whereSteps, isNotEmpty);
          expect(step.explanation, isNotEmpty);
          expect(step.whatToDo, isNotEmpty);
          expect(step.calloutLabel, isNotEmpty);
          expect(step.durationSeconds, greaterThan(0));
        }
      }
      expect(featureGuideEntryById('getting-started'), isNotNull);
      expect(featureGuideEntryById('workflows'), isNotNull);
      expect(featureGuideEntryById('notification-capture'), isNotNull);
    });

    testWidgets(
      'FeatureGuidesScreen displays welcome hero, search, and grouped play buttons without overflow at 320px',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final router = GoRouter(
          initialLocation: '/guides',
          routes: [
            GoRoute(
              path: '/guides',
              builder: (_, _) => const FeatureGuidesScreen(),
            ),
            GoRoute(
              path: '/guides/:guideId',
              builder: (_, state) => FeatureGuideDetailScreen(
                guideId: state.pathParameters['guideId'] ?? '',
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('New to 1Wallet?'), findsOneWidget);
        expect(find.text('Start from the beginning'), findsOneWidget);
        expect(find.text('Start here'), findsOneWidget);
        expect(find.text('Welcome & where everything is'), findsOneWidget);

        // Search input may sit just below the fold on 320x568; scroll into view.
        final searchField = find.byType(PremiumSearchInput);
        await tester.ensureVisible(searchField);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(of: searchField, matching: find.byType(EditableText)),
          'workflow',
        );
        await tester.pumpAndSettle();
        expect(find.text('Workflows & automations'), findsOneWidget);
        expect(find.text('New to 1Wallet?'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'FeatureGuideDetailScreen renders phone stage, breadcrumbs, checklist, and step navigation without overflow at 320px',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.view.reset);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final router = GoRouter(
          initialLocation: '/guides/getting-started',
          routes: [
            GoRoute(
              path: '/guides/:guideId',
              builder: (_, state) => FeatureGuideDetailScreen(
                guideId: state.pathParameters['guideId'] ?? '',
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: authenticatedSampleOverrides(prefs: prefs),
            child: MaterialApp.router(
              theme: AppTheme.amoled(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FeatureGuidePhoneStage), findsOneWidget);
        expect(find.text('Step 1 of 3'), findsOneWidget);
        expect(find.text('1Wallet'), findsWidgets);

        await tester.scrollUntilVisible(
          find.text('Go to Home'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Bottom bar'), findsWidgets);
        expect(find.text('What to do'), findsOneWidget);
        expect(find.text('Go to Home'), findsOneWidget);

        // Scroll back to transport controls and advance to step 2.
        await tester.scrollUntilVisible(
          find.byTooltip('Next step'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Next step'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Step 2 of 3'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Step 2 of 3'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Switch screens with the bottom bar'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Switch screens with the bottom bar'), findsWidgets);

        expect(tester.takeException(), isNull);
      },
    );
  });
}
