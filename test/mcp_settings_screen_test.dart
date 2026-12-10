import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/features/settings/mcp_api.dart';
import 'package:one_wallet_flutter/src/features/settings/mcp_settings_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/settings_screen.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'test_harness.dart';

void main() {
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'McpTokenRecord.liveStatus evaluates expiry and revocation accurately',
    () {
      final base = DateTime(2026, 6, 1, 12, 0);
      final expiring = McpTokenRecord(
        id: 't1',
        name: 'Short Session',
        tokenPrefix: '1w_mcp_aaa...',
        scope: McpTokenScope.read,
        status: McpTokenStatus.active,
        createdAt: base.subtract(const Duration(hours: 1)),
        expiresAt: base.add(const Duration(hours: 12)),
      );
      expect(expiring.liveStatus(base), McpTokenStatus.active);
      expect(expiring.isExpiringSoon(base), isTrue);
      expect(
        expiring.liveStatus(base.add(const Duration(hours: 12))),
        McpTokenStatus.expired,
      );
      expect(
        expiring.liveStatus(base.add(const Duration(hours: 13))),
        McpTokenStatus.expired,
      );

      final revoked = McpTokenRecord(
        id: 't2',
        name: 'Revoked Token',
        tokenPrefix: '1w_mcp_bbb...',
        scope: McpTokenScope.write,
        status: McpTokenStatus.revoked,
        createdAt: base,
        expiresAt: base.add(const Duration(days: 30)),
        revokedAt: base.add(const Duration(minutes: 5)),
      );
      expect(revoked.liveStatus(base), McpTokenStatus.revoked);
      expect(revoked.isExpiringSoon(base), isFalse);
    },
  );

  testWidgets('McpSettingsScreen gates offline mode behind Google sign-in', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      AppModeStore.storageKey: AppMode.offline.name,
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [...authenticatedSampleOverrides(prefs: prefs)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            splashFactory: NoSplash.splashFactory,
          ),
          home: const McpSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sign in for MCP server access'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets(
    'McpSettingsScreen shows unavailable state when backend URL is missing',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final dio = Dio();
      addTearDown(dio.close);
      final container = ProviderContainer(
        overrides: [
          ...authenticatedSampleOverrides(prefs: prefs),
          mcpPreviewConnectedProvider.overrideWithValue(true),
          mcpTokensApiProvider.overrideWithValue(
            HttpMcpTokensApi(dio, baseUrlOverride: ''),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              splashFactory: NoSplash.splashFactory,
            ),
            home: const McpSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MCP backend unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'McpSettingsScreen supports creating, filtering, revoking, and deleting tokens at 320px width',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          ...authenticatedSampleOverrides(prefs: prefs),
          mcpPreviewConnectedProvider.overrideWithValue(true),
          mcpTokensApiProvider.overrideWithValue(PrototypeMcpTokensApi()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              splashFactory: NoSplash.splashFactory,
            ),
            home: const McpSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sample tokens & badges visible
      expect(find.text('Claude Desktop'), findsOneWidget);
      expect(find.text('Cursor Budget Agent'), findsOneWidget);
      expect(find.text('Temporary Audit'), findsOneWidget);
      expect(find.text('Old CLI Script'), findsOneWidget);
      expect(find.text('Expired'), findsOneWidget);
      expect(find.text('Revoked'), findsOneWidget);

      Future<void> scrollAndTap(Finder target) async {
        await Scrollable.ensureVisible(tester.element(target), alignment: 0.4);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      // Filter to Active only
      await scrollAndTap(find.text('Active (2)'));
      expect(find.text('Claude Desktop'), findsOneWidget);
      expect(find.text('Temporary Audit'), findsNothing);

      // Reset filter to All
      await scrollAndTap(find.text('All (4)'));

      // Open New token sheet
      await scrollAndTap(find.text('New token'));

      Finder inSheet(String label) => find.descendant(
        of: find.byType(AppSheetSurface),
        matching: find.text(label),
      );

      // Empty name validation
      await scrollAndTap(inSheet('Generate token'));
      expect(find.text('Enter a token name (1 to 60 chars).'), findsOneWidget);

      // Fill form: name + Read & write + 1 hour expiry
      final nameInput = find.descendant(
        of: find.byType(AppGlassTextField),
        matching: find.byType(EditableText),
      );
      await Scrollable.ensureVisible(tester.element(nameInput), alignment: 0.2);
      await tester.pumpAndSettle();
      await tester.enterText(nameInput, 'Research Agent');
      await scrollAndTap(inSheet('Read & write'));
      await scrollAndTap(inSheet('1 hour'));
      await scrollAndTap(inSheet('Generate token'));

      // One-time token reveal banner shown
      expect(find.text('Token ready · Copy once'), findsOneWidget);
      expect(find.text('Research Agent'), findsWidgets);
      expect(find.text('Copy token'), findsOneWidget);

      // Dismiss revealed token card
      await scrollAndTap(find.text('Dismiss'));
      expect(find.text('Token ready · Copy once'), findsNothing);

      // Revoke the new token
      await scrollAndTap(find.text('Revoke').first);
      await tester.tap(find.text('Revoke token'));
      await tester.pumpAndSettle();
      expect(find.text('Revoked'), findsNWidgets(2));

      // Clear inactive tokens removes expired + revoked tokens
      await scrollAndTap(find.text('Clear inactive'));
      await tester.tap(find.text('Clear inactive').last);
      await tester.pumpAndSettle();
      expect(find.text('Active (2)'), findsOneWidget);
      expect(find.text('Inactive (0)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('SettingsScreen displays the MCP server entry tile', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(prefs: prefs),
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            splashFactory: NoSplash.splashFactory,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const Key('settings-mcp-server-tile')),
    );
    expect(find.byKey(const Key('settings-mcp-server-tile')), findsOneWidget);
    expect(find.text('MCP server'), findsOneWidget);
  });
}
