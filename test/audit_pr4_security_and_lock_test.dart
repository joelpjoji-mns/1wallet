import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:one_wallet_flutter/src/features/common/route_scaffold.dart';
import 'package:one_wallet_flutter/src/security/app_lock.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuth implements AppAuthenticator {
  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> authenticate() async => true;
}

class _DraftCounter extends StatefulWidget {
  const _DraftCounter();

  @override
  State<_DraftCounter> createState() => _DraftCounterState();
}

class _DraftCounterState extends State<_DraftCounter> {
  int count = 0;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => setState(() => count++),
      child: Text('Draft:$count'),
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PR 4 security, lock gate & platform hardening regressions', () {
    test('P2-27: SecureKeyStore.decrypt throws FormatException on invalid legacy ciphertext', () async {
      await expectLater(
        () => SecureKeyStore.decrypt('not-valid-ciphertext'),
        throwsA(isA<FormatException>()),
      );
    });

    testWidgets(
      'P1-16: AppLockGate preserves child widget state across inactive lifecycle',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('one_wallet.device.app_lock.enabled.v1', true);
        final auth = _FakeAuth();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appLockProvider.overrideWith(
                (ref) => AppLockController(prefs, auth),
              ),
            ],
            child: const MaterialApp(home: AppLockGate(child: _DraftCounter())),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Draft:0'));
        await tester.pump();
        expect(find.text('Draft:1'), findsOneWidget);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(find.text('Draft:1'), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.text('Draft:1'), findsOneWidget);
      },
    );

    testWidgets(
      'P1-19: RouteScaffold renders fallback back button when non-drawer direct route cannot pop',
      (tester) async {
        final router = GoRouter(
          initialLocation: '/direct',
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: Text('Home')),
            ),
            GoRoute(
              path: '/direct',
              builder: (_, _) => const RouteScaffold(
                title: 'Direct Route',
                hasDrawer: false,
                child: Text('Body'),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        expect(find.byType(AppBackAction), findsOneWidget);
        await tester.tap(find.byType(AppBackAction));
        await tester.pumpAndSettle();
        expect(find.text('Home'), findsOneWidget);
      },
    );

    test('P1-14 / P1-15 / P1-17 / P1-18 / P2-29 / P2-31 source guards', () {
      final appSrc = File('lib/src/app/one_wallet_app.dart').readAsStringSync();
      expect(appSrc.contains('_lastPrivacyModeEnabled != privacyMode'), isTrue);
      expect(appSrc.contains('lock.locked'), isTrue);
      expect(appSrc.contains('Uri.decodeFull'), isTrue);

      final ktSrc = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      expect(ktSrc.contains('URLDecoder.decode'), isTrue);
      expect(ktSrc.contains('/account/[^/]+/secure'), isTrue);

      final notifSrc = File('lib/src/services/notification_service.dart')
          .readAsStringSync();
      expect(
        notifSrc.contains('AndroidScheduleMode.exactAllowWhileIdle'),
        isFalse,
      );
      expect(notifSrc.contains('NotificationVisibility.private'), isTrue);

      final updateSrc = File(
        'lib/src/features/updates/app_update_provider.dart',
      ).readAsStringSync();
      expect(
        updateSrc.contains(r"RegExp(r'^[A-Za-z0-9._-]{1,156}\.apk$')"),
        isTrue,
      );

      final rulesSrc = File('firebase/firestore.rules').readAsStringSync();
      expect(rulesSrc.contains(r"chunkId.matches('^chunk_[0-9]+$')"), isTrue);
      expect(rulesSrc.contains('resource.data.completed != true'), isTrue);
    });
  });
}
