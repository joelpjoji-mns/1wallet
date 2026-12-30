import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/data/backup_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_archive.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/account_deletion_controller.dart';
import 'package:one_wallet_flutter/src/features/settings/glass_effect_screen.dart';
import 'package:one_wallet_flutter/src/security/app_lock.dart';
import 'package:one_wallet_flutter/src/startup/startup_state.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';

import 'offline_mode_fakes.dart';

class _CompletableAuth implements AppAuthenticator {
  Completer<bool>? pending;

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> authenticate() {
    pending = Completer<bool>();
    return pending!.future;
  }
}

class _StaticAuthNotifier extends AuthController {
  _StaticAuthNotifier(AuthState initial) : super(FakeAuthRepository()) {
    state = initial;
  }
}

class _LoadedThemeController extends ThemeController {
  _LoadedThemeController() : super(null) {
    state = const AppThemeState(isLoaded: true);
  }
}

class _SeededLedgerController extends LedgerController {
  _SeededLedgerController(LedgerState initial)
    : super(
        MemoryLedgerRepository(initial),
        initialState: initial,
        initialUser: const LedgerUserIdentity(userId: 'local-user'),
        isPreview: true,
      );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('P2/P3 audit regressions', () {
    test(
      'F-31: SecureKeyStore refuses hardcoded legacy key unless opted in',
      () async {
        final legacyCipher = enc.Encrypter(
          enc.AES(
            enc.Key.fromUtf8('my32lengthsupersecretkey12345678'),
            mode: enc.AESMode.sic,
          ),
        ).encrypt('legacy-secret', iv: enc.IV(Uint8List(16))).base64;

        await expectLater(
          () => SecureKeyStore.decrypt(legacyCipher),
          throwsA(isA<FormatException>()),
        );
        expect(
          await SecureKeyStore.decrypt(
            legacyCipher,
            allowLegacyMigration: true,
          ),
          'legacy-secret',
        );
      },
    );

    test(
      'F-31: archive and backup decoders reject excessively nested JSON',
      () async {
        final deep = '${'[' * 80}1${']' * 80}';
        expect(
          () => ensureSupportedJsonNestingDepth(deep),
          throwsA(isA<FormatException>()),
        );
        expect(
          () => decodeLedgerArchive(deep),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          () =>
              decodeBackup(deep, targetUserId: 'local-user', allowLegacy: true),
          throwsA(isA<FormatException>()),
        );

        // Braces/brackets inside JSON strings must not trip depth tracking.
        expect(
          () => ensureSupportedJsonNestingDepth(
            jsonEncode({'note': '[' * 120 + '{' * 120}),
          ),
          returnsNormally,
        );
      },
    );

    test('F-29: backgrounding during AppLockController.disable() locks immediately', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('one_wallet.device.app_lock.enabled.v1', true);
      final auth = _CompletableAuth();
      final controller = AppLockController(prefs, auth);
      addTearDown(controller.dispose);

      // Simulate already-unlocked state before user starts disable().
      final unlockFuture = controller.unlockAtLaunch();
      await Future<void>.delayed(Duration.zero);
      auth.pending!.complete(true);
      await unlockFuture;
      expect(controller.state.locked, isFalse);

      final disableFuture = controller.disable();
      await Future<void>.delayed(Duration.zero);
      expect(auth.pending, isNotNull);

      controller.lockForBackground();
      expect(controller.state.locked, isTrue);

      auth.pending!.complete(true);
      await disableFuture;
      expect(controller.state.enabled, isTrue);
      expect(controller.state.locked, isTrue);
    });

    test('F-29: startup_state fails closed when SharedPreferences throws before ownership check', () {
      final seeded = emptyLedgerState(userId: 'local-user').copyWith(
        accounts: [
          const Account(
            id: 'a1',
            name: 'Checking',
            type: 'bank',
            currency: 'USD',
            openingBalance: Money(amountMinor: 1000, currency: 'USD'),
          ),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith(
            (ref) => throw StateError('prefs unavailable'),
          ),
          themeControllerProvider.overrideWith(
            (ref) => _LoadedThemeController(),
          ),
          accountDeletionControllerProvider.overrideWith(
            (ref) => AccountDeletionController(ref, pending: false),
          ),
          ledgerProvider.overrideWith((ref) => _SeededLedgerController(seeded)),
          ledgerLoadStateProvider.overrideWith(
            (ref) => const LedgerLoadState.ready(hasPersistedLedger: true),
          ),
          authControllerProvider.overrideWith(
            (ref) => _StaticAuthNotifier(
              const AuthState(
                phase: AuthPhase.localOnly,
                googleSignInAvailable: false,
                localOwnershipVerified: false,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final state = container.read(startupStateProvider);
      expect(state.isPending, isTrue);
      expect(state.destination, isNot(StartupDestination.home));
    });

    test('F-34: AutomationRule.fromJson and ledger_codec reject fractional and non-finite ints', () {
      final rule = AutomationRule.fromJson({
        'id': 'r1',
        'name': 'Rule',
        'keywords': ['coffee'],
        'minAmountMinor': 10.5,
        'maxAmountMinor': 250.0,
      });
      expect(rule, isNotNull);
      expect(rule!.minAmountMinor, isNull);
      expect(rule.maxAmountMinor, 250);

      expect(
        () => decodeLedgerState(
          jsonEncode({
            ...jsonDecode(encodeLedgerState(emptyLedgerState(userId: 'u1')))
                as Map<String, dynamic>,
            'transactions': [
              {
                'id': 't1',
                'type': 'expense',
                'status': 'cleared',
                'accountId': 'a1',
                'amount': {'amountMinor': 10.75, 'currency': 'USD'},
                'occurredAt': '2026-01-01T00:00:00.000Z',
              },
            ],
          }),
        ),
        throwsFormatException,
      );

      final base = jsonDecode(
        encodeLedgerState(emptyLedgerState(userId: 'u1')),
      ) as Map<String, dynamic>;
      final prefsJson = Map<String, dynamic>.from(
        base['preferences'] as Map<String, dynamic>,
      );
      prefsJson['forecastEmergencyCashMinor'] = 10.75;
      prefsJson['loanPayoffDelayDays'] = 7.0;
      base['preferences'] = prefsJson;
      final decoded = decodeLedgerState(jsonEncode(base));
      expect(
        decoded.preferences.forecastEmergencyCashMinor,
        const LedgerPreferences().forecastEmergencyCashMinor,
      );
      expect(decoded.preferences.loanPayoffDelayDays, 7);
    });

    testWidgets(
      'F-26: LiveGlassPreview adapts foreground icon contrast for light vs dark primary accents',
      (tester) async {
        const lightAccentScheme = ColorScheme.dark(primary: Color(0xFFFFB2B9));
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(colorScheme: lightAccentScheme),
            home: Scaffold(
              body: LiveGlassPreview(
                target: GlassComponentTarget.fab,
                finish: buildResolvedGlassFinish(
                  finish: AppGlassFinish.regular,
                  isDark: true,
                  blur: 10,
                  backgroundOpacity: 0.2,
                  refractionLevel: 1.0,
                  specularOpacity: 0.4,
                ),
                finishPref: AppGlassFinish.regular,
                blur: 10,
                backgroundOpacity: 0.2,
                refractionLevel: 1.0,
                specularOpacity: 0.4,
                isDark: true,
                scheme: lightAccentScheme,
              ),
            ),
          ),
        );
        final lightIcon = tester.widget<Icon>(find.byIcon(Icons.add_rounded));
        expect(lightIcon.color, Colors.black87);

        const darkAccentScheme = ColorScheme.light(primary: Color(0xFF7C1020));
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(colorScheme: darkAccentScheme),
            home: Scaffold(
              body: LiveGlassPreview(
                target: GlassComponentTarget.fab,
                finish: buildResolvedGlassFinish(
                  finish: AppGlassFinish.regular,
                  isDark: false,
                  blur: 10,
                  backgroundOpacity: 0.2,
                  refractionLevel: 1.0,
                  specularOpacity: 0.4,
                ),
                finishPref: AppGlassFinish.regular,
                blur: 10,
                backgroundOpacity: 0.2,
                refractionLevel: 1.0,
                specularOpacity: 0.4,
                isDark: false,
                scheme: darkAccentScheme,
              ),
            ),
          ),
        );
        final darkIcon = tester.widget<Icon>(find.byIcon(Icons.add_rounded));
        expect(darkIcon.color, Colors.white);
      },
    );

    test('F-28b/F-29/F-32/F-34/F-35/F-33 source guards', () {
      final appSrc = File('lib/src/app/one_wallet_app.dart').readAsStringSync();
      expect(appSrc.contains("trimmed.startsWith('/?tab=')"), isTrue);
      expect(appSrc.contains('router.go(trimmed)'), isTrue);
      expect(appSrc.contains('clearSnackBars()'), isTrue);

      final routerSrc = File('lib/src/routing/app_router.dart')
          .readAsStringSync();
      expect(routerSrc.contains('color: Colors.grey'), isFalse);

      final glassSrc = File(
        'lib/src/features/settings/glass_effect_screen.dart',
      ).readAsStringSync();
      expect(glassSrc.contains('value: valueDisplay'), isFalse);

      final subpagesSrc = File('lib/src/features/settings/theme_subpages.dart')
          .readAsStringSync();
      expect(subpagesSrc.contains('value: valueDisplay'), isFalse);
      expect(subpagesSrc.contains('minHeight: 48'), isTrue);

      final settingsCompSrc = File(
        'lib/src/features/settings/settings_components.dart',
      ).readAsStringSync();
      expect(settingsCompSrc.contains('minHeight: 48'), isTrue);

      final providersSrc = File('lib/src/data/ledger_providers.dart')
          .readAsStringSync();
      expect(
        providersSrc.contains('account.isArchived || account.isDeleted'),
        isTrue,
      );
      expect(providersSrc.contains('always stays in totals'), isFalse);

      final codecSrc = File('lib/src/data/ledger_codec.dart')
          .readAsStringSync();
      expect(codecSrc.contains('categoryId: next,'), isTrue);

      final playWorkflow = File('.github/workflows/play-store-publish.yml')
          .readAsStringSync();
      expect(playWorkflow.contains('if: always()'), isTrue);
      expect(playWorkflow.contains('escape_prop'), isTrue);

      final secWorkflow = File('.github/workflows/security-scan.yml')
          .readAsStringSync();
      expect(
        secWorkflow.contains(
          'npm --prefix mcp-host audit --omit=dev --audit-level=high',
        ),
        isTrue,
      );

      // TST-3: every catch in lib/ must handle or log; empty and comment-only
      // bodies are silent. Only these benign fallbacks may stay silent.
      const allowedSilentCatches = {
        // Provider fallbacks for unit tests that do not override prefs/auth.
        'lib/src/auth/app_mode.dart': 1,
        'lib/src/data/ledger_providers.dart': 2,
        'lib/src/features/onboarding/onboarding_controller.dart': 2,
        'lib/src/features/settings/permission_setup_controller.dart': 2,
        'lib/src/theme/theme_controller.dart': 1,
        // Search text that is not a valid regex falls back to plain matching.
        'lib/src/features/transactions/transactions_screen.dart': 1,
      };
      final handler = RegExp(
        r'\}\s*(?:on\s+[\w<>?.]+\s*)?(?:catch\s*\([^)]*\)\s*)?\{',
      );
      final comments = RegExp(r'/\*[\s\S]*?\*/|//[^\n]*');
      final silent = <String, int>{};
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final content = file.readAsStringSync();
        final path = file.path.replaceAll(r'\', '/');
        for (final match in handler.allMatches(content)) {
          final head = match.group(0)!;
          if (!head.contains('catch') && !head.contains(RegExp(r'\bon\s'))) {
            continue;
          }
          final body = content.substring(
            match.end,
            content.indexOf('}', match.end),
          );
          if (body.replaceAll(comments, '').trim().isEmpty) {
            silent[path] = (silent[path] ?? 0) + 1;
          }
        }
      }
      expect(silent, allowedSilentCatches);
    });
  });
}
