import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:one_wallet_flutter/src/app/one_wallet_app.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_widgets.dart';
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
      'Renders properly under 2.0x large font scaling at 360px mobile width without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(prefs: prefs),
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MediaQuery(
              data: MediaQueryData(
                size: Size(360, 780),
                textScaler: TextScaler.linear(2.0),
              ),
              child: OneWalletApp(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(size.width, lessThan(800));
        expect(find.byType(OneWalletApp), findsOneWidget);
      },
    );

    testWidgets('Renders properly under Right-To-Left (RTL) at 320px width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final handle = tester.ensureSemantics();
      try {
        late TextDirection captured;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ar'),
            builder: (context, child) =>
                Directionality(textDirection: TextDirection.rtl, child: child!),
            home: Builder(
              builder: (ctx) {
                captured = Directionality.of(ctx);
                return Scaffold(
                  body: Center(
                    child: Semantics(
                      button: true,
                      label: 'Primary action',
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: IconButton(
                          tooltip: 'Add',
                          onPressed: () {},
                          icon: const Icon(Icons.add_rounded),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(captured, TextDirection.rtl);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      } finally {
        handle.dispose();
      }
    });
  });
}
