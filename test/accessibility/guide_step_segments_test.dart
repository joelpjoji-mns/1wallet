import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:one_wallet_flutter/src/features/onboarding/feature_guides_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import '../test_harness.dart';

/// A11Y-3: the guide's step segments were ~20dp tall, unlabeled gesture
/// areas. Each must be a labeled, 48dp tall button that reports selection.
void main() {
  testWidgets('guide step segments are labeled 48dp buttons with selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final handle = tester.ensureSemantics();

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
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (var i = 1; i <= 3; i++) {
      final segment = find.bySemanticsLabel('Step $i of 3');
      expect(segment, findsOneWidget, reason: 'segment $i');
      expect(
        tester.getSemantics(segment),
        isSemantics(
          label: 'Step $i of 3',
          isButton: true,
          hasSelectedState: true,
          isSelected: i == 1,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(segment).rect.height,
        greaterThanOrEqualTo(48),
      );
    }

    await tester.tap(find.bySemanticsLabel('Step 3 of 3'));
    await tester.pumpAndSettle();
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Step 3 of 3')),
      isSemantics(isSelected: true),
    );

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });
}
