import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/design/tokens.dart';
import 'package:one_wallet_flutter/src/features/home/home_components.dart';
import 'package:one_wallet_flutter/src/features/home/home_screen.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/features/home/home_widget_card.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';
import 'package:one_wallet_flutter/src/widgets/privacy_text.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

/// Regression coverage for a fixed-height overflow in the "All accounts"
/// grid tile: it used to size its content box with a hard `height: 60`,
/// which clips/overflows once accessibility text scaling makes the
/// name/balance/currency rows taller than that. It now uses a `minHeight`
/// constraint so the tile can grow instead.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(ensureInterFontLoadedForTests);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('dashboard cards have room between them on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: _ledger()),
        child: MaterialApp(
          home: HomeScreen(onMenuPressed: () {}, onTabSelected: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final balance = tester.getRect(find.byType(BalanceHomeWidget));
    final accounts = tester.getRect(find.byType(AccountGridHomeWidget));
    expect(accounts.top - balance.bottom, greaterThanOrEqualTo(AppSpacing.sm));
  });

  testWidgets('dashboard card headings wrap beside trailing controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: _ledger()),
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                child: HomeWidgetCard(
                  title: 'Recent records',
                  subtitle: 'Select an account to filter',
                  icon: Icons.receipt_long,
                  headerTrailing: SizedBox(width: 120),
                  child: SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.text('Select an account to filter'),
          )
          .didExceedMaxLines,
      isFalse,
    );
    expect(
      tester
          .renderObject<RenderParagraph>(find.text('Recent records'))
          .didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('card header action button is 25% shorter (36px)', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: _ledger()),
        child: MaterialApp(
          home: Scaffold(
            body: HomeWidgetCard(
              title: 'All accounts',
              icon: Icons.grid_view_rounded,
              actionLabel: 'Manage',
              onAction: () {},
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(AppActionButton)).height, 36);
  });

  testWidgets('compact cards keep the date pill on the title line', (
    tester,
  ) async {
    Future<void> pumpCard(double width) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: authenticatedSampleOverrides(ledger: _ledger()),
          child: MaterialApp(
            // Real glyph metrics: the test font makes every word ~1em/char.
            theme: ThemeData(fontFamily: 'Inter'),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: HomeWidgetCard(
                    title: 'Tag breakdown',
                    icon: Icons.label_outline_rounded,
                    dateFilter: 'This month',
                    onDateFilterChanged: (_) {},
                    child: const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final width in [288.0, 358.0]) {
      await pumpCard(width);
      final title = tester.getRect(find.text('Tag breakdown'));
      final pill = tester.getRect(find.byType(GlassDropdownPill<String>));
      final card = tester.getRect(find.byType(HomeWidgetCard));
      expect(pill.top, lessThan(title.bottom));
      expect(pill.left, greaterThan(title.right));
      expect(pill.right, lessThanOrEqualTo(card.right));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('metric tile amounts stay on one line at 320px and 2x text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const amount = '₹12,34,56,789.00';
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(
          body: Row(
            children: [
              Expanded(
                child: HomeMetricTile(
                  label: 'Spent',
                  value: amount,
                  icon: Icons.south_west_rounded,
                ),
              ),
              Expanded(
                child: HomeMetricTile(
                  label: 'Earned',
                  value: amount,
                  icon: Icons.north_east_rounded,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final element in find.text(amount).evaluate()) {
      final paragraph = element.renderObject! as RenderParagraph;
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(paragraph.maxLines, 1);
    }
  });

  testWidgets('card titles never break inside a word at 320px and 2x text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: _ledger()),
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          theme: ThemeData(fontFamily: 'Inter'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: HomeWidgetCard(
                title: 'All accounts',
                icon: Icons.grid_view_rounded,
                actionLabel: 'Select an account',
                onAction: () {},
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    const title = 'All accounts';
    final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
    expect(paragraph.didExceedMaxLines, isFalse);
    var lastTop = paragraph
        .getOffsetForCaret(const TextPosition(offset: 0), Rect.zero)
        .dy;
    for (var i = 1; i < title.length; i++) {
      final top = paragraph
          .getOffsetForCaret(TextPosition(offset: i), Rect.zero)
          .dy;
      if (top > lastTop) {
        expect(title[i - 1], ' ', reason: 'title wrapped mid-word at $i');
      }
      lastTop = top;
    }
  });

  testWidgets('balance currency breakdown remains visible at large text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _ledger();
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: state),
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: BalanceHomeWidget(state: state, onTabSelected: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final amount = find.byWidgetPredicate(
      (widget) => widget is PrivacyText && widget.text.startsWith('USD '),
    );
    expect(amount, findsOneWidget);
    final label = find.descendant(of: amount, matching: find.byType(Text));
    final scroll = find
        .ancestor(of: amount, matching: find.byType(SingleChildScrollView))
        .first;
    expect(
      tester.getRect(scroll).contains(tester.getRect(label).topLeft),
      isTrue,
    );
    expect(
      tester.getRect(scroll).contains(tester.getRect(label).bottomLeft),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('currency breakdown preserves a negative account balance', (
    tester,
  ) async {
    final state = _ledger().copyWith(
      preferences: const LedgerPreferences(
        baseCurrency: 'USD',
        displayCurrency: 'USD',
      ),
      accounts: const [
        Account(
          id: 'debt',
          name: 'Debt',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: -50025, currency: 'USD'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: state),
        child: MaterialApp(
          home: Scaffold(
            body: BalanceHomeWidget(state: state, onTabSelected: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate(
        (widget) => widget is PrivacyText && widget.text == 'USD -\$500.25',
      ),
      findsOneWidget,
    );
  });

  testWidgets('income and expense amounts remain readable at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = sampleLedgerState();
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: state),
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: BalanceHomeWidget(state: state, onTabSelected: (_) {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final panels = find.byType(HomeFlowPanel);
    expect(panels, findsNWidgets(2));
    final income = tester.getRect(panels.first);
    final expense = tester.getRect(panels.last);
    expect(expense.top, greaterThanOrEqualTo(income.bottom));
    for (final panel in [panels.first, panels.last]) {
      final amount = find.descendant(
        of: panel,
        matching: find.byType(PrivacyText),
      );
      final text = find.descendant(of: amount, matching: find.byType(Text));
      expect(
        tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
        isFalse,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('account tiles keep one-line names and a uniform height', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const longName = 'Household Emergency Savings Account';
    final base = _ledger();
    final state = base.copyWith(
      accounts: [
        ...base.accounts,
        const Account(
          id: 'long',
          name: longName,
          type: 'bank',
          currency: 'INR',
          openingBalance: Money(amountMinor: 100, currency: 'INR'),
          showOnHome: true,
          sortOrder: 3,
        ),
        const Account(
          id: 'plain',
          name: 'Plain',
          type: 'bank',
          currency: 'INR',
          openingBalance: Money(amountMinor: 100, currency: 'INR'),
          showOnHome: true,
          sortOrder: 4,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: state),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AccountGridHomeWidget(state: state, onTabSelected: (_) {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final semantics = tester.ensureSemantics();
    final longNameSemanticsFinder = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == longName,
    );
    expect(longNameSemanticsFinder, findsOneWidget);
    expect(
      find.descendant(
        of: longNameSemanticsFinder,
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );

    final tileFinders = [
      for (final account in ['Foreign Wallet', 'Cash Purse', 'Plain'])
        find
            .ancestor(
              of: _nameSemantics(account),
              matching: find.byType(InkWell),
            )
            .first,
      find
          .ancestor(of: longNameSemanticsFinder, matching: find.byType(InkWell))
          .first,
    ];
    final tileNode = tester.getSemantics(tileFinders.last);
    final tileSemantics = tileNode.getSemanticsData();
    expect(tileSemantics.label, contains(longName));
    expect(tileSemantics.hasAction(SemanticsAction.tap), isTrue);
    final heights = {
      for (final tile in tileFinders) tester.getSize(tile).height,
    };
    expect(heights, hasLength(1), reason: 'all tiles share one height');
    tester
        .renderObject(tileFinders.last)
        .owner!
        .semanticsOwner!
        .performAction(tileNode.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(
      ProviderScope.containerOf(tester.element(tileFinders.last))
          .read(homeSelectedAccountProvider),
      'long',
    );
    semantics.dispose();
  });

  testWidgets('long account names paint exactly two trailing dots', (
    tester,
  ) async {
    const name = 'Household Emergency Savings Account';
    const account = Account(
      id: 'long',
      name: name,
      type: 'bank',
      currency: 'INR',
      openingBalance: Money(amountMinor: 100, currency: 'INR'),
      color: Color(0xFF203040),
      showOnHome: true,
    );
    final theme = ThemeData.light();
    final state = _ledger().copyWith(accounts: [account]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: state),
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: AccountGridHomeWidget(state: state, onTabSelected: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final namePaint = find.descendant(
      of: _nameSemantics(name),
      matching: find.byType(CustomPaint),
    );
    final painter = tester.widget<CustomPaint>(namePaint).painter!;
    final height = tester.getSize(namePaint).height;
    final style = Theme.of(tester.element(namePaint)).textTheme.labelSmall!
        .copyWith(
          color: Colors.white,
          height: 1.1,
          fontWeight: FontWeight.w900,
        );
    final measurement = TextPainter(
      text: TextSpan(text: name, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '..',
    )..layout(maxWidth: 100);
    expect(measurement.didExceedMaxLines, isTrue);
    measurement.dispose();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              for (final (key, namePainter) in [
                ('actual', painter),
                ('two-dots', _ExpectedNamePainter(name, style, '..')),
                ('three-dots', _ExpectedNamePainter(name, style, '...')),
              ])
                RepaintBoundary(
                  key: ValueKey(key),
                  child: SizedBox(
                    width: 100,
                    height: height,
                    child: CustomPaint(painter: namePainter),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<List<int>> pixels(String key) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(ValueKey(key)),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final pixels = data.buffer.asUint8List().toList();
        image.dispose();
        return pixels;
      }))!;
    }

    final actual = await pixels('actual');
    expect(actual, orderedEquals(await pixels('two-dots')));
    expect(actual, isNot(orderedEquals(await pixels('three-dots'))));
  });

  testWidgets(
    'account tiles do not overflow under a large accessibility text scale',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final state = _ledger();

      await tester.pumpWidget(
        ProviderScope(
          overrides: authenticatedSampleOverrides(ledger: state),
          child: MaterialApp(
            // Simulate a large system accessibility text-scale setting
            // (well beyond typical "Largest" presets) applied app-wide.
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(3.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: AccountGridHomeWidget(
                  state: state,
                  onTabSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final semantics = tester.ensureSemantics();
      expect(_nameSemantics('Foreign Wallet'), findsOneWidget);
      expect(_nameSemantics('Cash Purse'), findsOneWidget);
      await tester.ensureVisible(_nameSemantics('Cash Purse'));
      expect(tester.takeException(), isNull);
      for (final name in ['Foreign Wallet', 'Cash Purse']) {
        final tile = find
            .ancestor(of: _nameSemantics(name), matching: find.byType(InkWell))
            .first;
        expect(
          tester.getSemantics(tile).getSemanticsData().label,
          contains(name),
        );
        expect(
          find.descendant(
            of: _nameSemantics(name),
            matching: find.byType(CustomPaint),
          ),
          findsOneWidget,
        );
      }
      final amounts = find.byType(PrivacyText);
      for (final text in tester.widgetList<Text>(
        find.descendant(of: amounts, matching: find.byType(Text)),
      )) {
        expect(
          tester
              .renderObject<RenderParagraph>(find.byWidget(text))
              .didExceedMaxLines,
          isFalse,
        );
      }
      semantics.dispose();
    },
  );

  testWidgets('single-currency cash tile shows its balance once', (
    tester,
  ) async {
    final base = _ledger();
    final state = base.copyWith(
      preferences: base.preferences.copyWith(displayCurrency: 'INR'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: state),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AccountGridHomeWidget(state: state, onTabSelected: (_) {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find
        .ancestor(
          of: _nameSemantics('Cash Purse'),
          matching: find.byType(InkWell),
        )
        .first;
    expect(
      find.descendant(of: tile, matching: find.textContaining('2,500')),
      findsOneWidget,
    );
  });
}

class _ExpectedNamePainter extends CustomPainter {
  const _ExpectedNamePainter(this.name, this.style, this.ellipsis);

  final String name;
  final TextStyle style;
  final String ellipsis;

  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: TextSpan(text: name, style: style),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
      maxLines: 1,
      ellipsis: ellipsis,
    )..layout(maxWidth: size.width);
    painter.paint(canvas, Offset.zero);
    painter.dispose();
  }

  @override
  bool shouldRepaint(_ExpectedNamePainter oldDelegate) => false;
}

LedgerState _ledger() {
  return const LedgerState(
    version: currentLedgerStateVersion,
    userId: 'test-user',
    preferences: LedgerPreferences(baseCurrency: 'INR'),
    accounts: [
      Account(
        id: 'foreign',
        name: 'Foreign Wallet',
        type: 'bank',
        currency: 'USD',
        openingBalance: Money(amountMinor: 543210, currency: 'USD'),
        showOnHome: true,
        sortOrder: 1,
      ),
      Account(
        id: 'cash',
        name: 'Cash Purse',
        type: 'cash',
        currency: 'INR',
        openingBalance: Money(amountMinor: 250000, currency: 'INR'),
        showOnHome: true,
        sortOrder: 2,
      ),
    ],
    categories: [],
    transactions: [],
    captureCandidates: [],
  );
}

Finder _nameSemantics(String name) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.label == name,
);
