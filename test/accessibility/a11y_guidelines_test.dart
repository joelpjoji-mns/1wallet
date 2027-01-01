import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_widgets.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import '../test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Automated Accessibility (a11y) & WCAG Guidelines', () {
    testWidgets(
      'Real HeaderIconButton and AddRecordCalcKey meet Android 48x48dp tap target guidelines',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HeaderIconButton(
                        icon: Icons.notifications_outlined,
                        semanticLabel: 'Notifications',
                        tooltip: 'Notifications',
                        onPressed: () {},
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: 72,
                        height: 56,
                        child: AddRecordCalcKey(
                          label: '⌫',
                          backgroundColor: Colors.grey.shade200,
                          foregroundColor: Colors.black,
                          onTap: () {},
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'HeaderIconButton properly exposes semantic labels and tooltip for screen readers',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                appBar: AppBar(
                  actions: [
                    HeaderIconButton(
                      icon: Icons.notifications,
                      tooltip: 'Notifications',
                      semanticLabel: 'Notifications',
                      badge: 3,
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Screen reader announces description with badge count
          expect(
            find.bySemanticsLabel(RegExp(r'Notifications.*3 pending')),
            findsOneWidget,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'Main routes meet the tap-target and labeled-target guidelines',
      (tester) async {
        final handle = tester.ensureSemantics();
        final router = await _pumpApp(tester, const Size(390, 844));
        final failures = <String>[];
        for (final route in _a11yRoutes) {
          await _goTo(tester, router, route);
          for (final guideline in [
            androidTapTargetGuideline,
            labeledTapTargetGuideline,
          ]) {
            final result = await guideline.evaluate(tester);
            if (result.passed) continue;
            for (final line in result.reason!.split('\n')) {
              if (!line.contains('expected')) continue;
              final name =
                  _violationName.firstMatch(line)?.group(2) ?? 'unlabeled';
              final entry = '$route | $name';
              if (_knownViolations.contains(entry)) continue;
              // Calendar day cells (calendar_screen.dart grid) are ~44dp at
              // 390px; their labels are date-dependent, so match by shape.
              if (route == '#tab2' && _calendarDay.hasMatch(name)) continue;
              failures.add(entry);
            }
          }
        }
        _expectNoErrors(tester);
        handle.dispose();
        final unexpected = failures.toSet();
        expect(unexpected, isEmpty, reason: unexpected.join('\n'));
      },
    );

    testWidgets('Main routes lay out at 2.0x text scale without errors', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final router = await _pumpApp(tester, const Size(360, 780));
      for (final route in ['/', '#tab1', '/settings/tags', '/calendar']) {
        await _goTo(tester, router, route);
        _expectNoErrors(tester, route: route);
      }
      for (final route in ['/', '#tab1', '/accounts', '/guides']) {
        tester.view.physicalSize = const Size(320, 700);
        await _goTo(tester, router, route);
        _expectNoErrors(tester, route: '$route at 320');
      }
    });

    testWidgets('/settings lays out at 360px and 2.0x text without overflow', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final router = await _pumpApp(tester, const Size(360, 780));
      await _goTo(tester, router, '/settings');
      final scrollable = find.byType(Scrollable).first;
      for (var i = 0; i < 12; i++) {
        _expectNoErrors(tester, route: '/settings');
        await tester.drag(scrollable, const Offset(0, -500));
        await tester.pumpAndSettle();
      }
      _expectNoErrors(tester, route: '/settings');
    });

    testWidgets('RTL mirrors the real app header at 320px width', (
      tester,
    ) async {
      double menuCenterX() => tester
          .getCenter(
            find
                .byWidgetPredicate(
                  (w) => w is AppMenuAction || w is AppBackAction,
                )
                .first,
          )
          .dx;

      final handle = tester.ensureSemantics();
      await _pumpApp(tester, const Size(320, 640));
      expect(menuCenterX(), lessThan(160));

      await _pumpApp(
        tester,
        const Size(320, 640),
        textDirection: TextDirection.rtl,
      );
      expect(menuCenterX(), greaterThan(160));
      _expectNoErrors(tester);
      // Flush Riverpod's zero-duration dispose timers from the replaced tree.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      handle.dispose();
    });
  });
}

final _violationName = RegExp(r'(label|tooltip): "([^"]*)"');

/// Known violations, reported in the a11y audit and not yet fixed.
/// Each entry is `route | label`. Remove entries as they are fixed.
const _knownViolations = <String>{
  // Home card period pickers/filters (home_widgets.dart ~547 and card
  // headers), scaled down inside a FittedBox.
  '/ | Previous period',
  '/ | Next period',
  '/ | This month',
  '/ | This week',
  '/ | USD',
  '/ | Manage',
  // liquid_glass_widgets exposes only the text line as the field's semantics
  // node. Taps on the rest of the 48dp box still focus it (PremiumSearchInput).
  '#tab1 | Search records',
  '/accounts | Search accounts...',
  '/guides | Search guides (bills, loans, SMS, backup...)',
};

final _calendarDay = RegExp(r'^[A-Z][a-z]+day, ');

/// Representative routes for the guideline sweep (`#tabN` = main shell tab).
const _a11yRoutes = [
  '/',
  '#tab1',
  '#tab2',
  '/settings',
  '/guides',
  '/guides/getting-started',
  '/transaction/tx-salary',
  '/settings/tags',
  '/settings/deleted-accounts',
  '/accounts',
];

const _nativeCaptureChannel = MethodChannel('com.joelpjoji.one.wallet/sms');

Future<void> _settle(WidgetTester tester) async {
  // Glass shaders and charts keep scheduling frames; pump a bounded number.
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<GoRouter> _pumpApp(
  WidgetTester tester,
  Size size, {
  TextDirection textDirection = TextDirection.ltr,
}) async {
  await initializeDateFormatting('en_IN');
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_nativeCaptureChannel, (call) async => null);
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_nativeCaptureChannel, null),
  );
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: authenticatedSampleOverrides(prefs: prefs),
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: AppTheme.light(),
        routerConfig: router,
        builder: (context, child) =>
            Directionality(textDirection: textDirection, child: child!),
      ),
    ),
  );
  await _settle(tester);
  return router;
}

Future<void> _goTo(WidgetTester tester, GoRouter router, String route) async {
  if (route.startsWith('#tab')) {
    router.go('/');
    await _settle(tester);
    tester
        .widget<PageView>(find.byType(PageView).first)
        .controller!
        .jumpToPage(int.parse(route.substring(4)));
  } else {
    router.go(route);
  }
  await _settle(tester);
}

/// Fails on any framework error except the known harness-only
/// `semantics.parentDataDirty` assertion (see ui_route_matrix_test.dart).
void _expectNoErrors(WidgetTester tester, {String route = ''}) {
  Object? error;
  while ((error = tester.takeException()) != null) {
    if (error.toString().contains('semantics.parentDataDirty')) continue;
    fail('$route: ${error is FlutterError ? error.toStringDeep() : error}');
  }
}
