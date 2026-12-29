import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/home/home_dashboard_selectors.dart';
import 'package:one_wallet_flutter/src/utils/number_formatter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_mode_fakes.dart';

class _FailingSignOutAuthRepository extends FakeAuthRepository {
  _FailingSignOutAuthRepository({super.currentUser});

  @override
  Future<void> signOut() async {
    throw StateError('Simulated sign-out failure');
  }
}

void main() {
  group('Audit PR 5-7 targeted regressions', () {
    test(
      'P1-11: foreignCurrencyExposure inspects multi-currency cash pockets',
      () {
        const cash = Account(
          id: 'acc-cash',
          name: 'Travel Wallet',
          type: 'cash',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
          openingBalances: [
            Money(amountMinor: 10000, currency: 'USD'),
            Money(amountMinor: 25000, currency: 'EUR'),
          ],
        );
        const state = LedgerState(
          version: 18,
          userId: 'u1',
          preferences: LedgerPreferences(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
          ),
          accounts: [cash],
          categories: [],
          transactions: [],
          captureCandidates: [],
        );

        final exposure = foreignCurrencyExposure(state);
        expect(exposure.length, 1);
        expect(exposure.single.currency, 'EUR');
        expect(exposure.single.amountMinor, 25000);
      },
    );

    test('P1-11: parseDecimalMinorUnits supports European decimal comma without breaking thousands', () {
      expect(parseDecimalMinorUnits('12,50', 2), 1250);
      expect(parseDecimalMinorUnits('-1,5', 2), -150);
      expect(parseDecimalMinorUnits('1,000', 2), 100000);
      expect(parseDecimalMinorUnits('1,234', 0), 1234);
      expect(parseDecimalMinorUnits('1.234,56', 2), 123456);
    });

    test('P1-10: codec _date fallback is deterministic UTC epoch', () {
      final decoded = decodeLedgerState(
        '{"version":18,"userId":"u1","preferences":{},"accounts":[],"categories":[],"transactions":[{"id":"t1","accountId":"a1","type":"expense","amount":{"amountMinor":100,"currency":"USD"},"baseAmount":{"amountMinor":100,"currency":"USD"},"occurredAt":"not-a-date"}],"captureCandidates":[]}',
      );
      expect(
        decoded.transactions.single.occurredAt.toUtc(),
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    });

    test('P1-10: MCP/Functions wallet-snapshot strictly validates integer amountMinor', () {
      final mcp = File('mcp-host/src/wallet-snapshot.ts').readAsStringSync();
      final fn = File('firebase/functions/src/wallet-snapshot.ts')
          .readAsStringSync();
      expect(mcp, fn);
      expect(mcp, contains('Number.isSafeInteger(rawMinor)'));
      expect(mcp, contains('WalletValidationError('));
      expect(mcp, isNot(contains('new McpError(')));
    });

    test('P2-04: signOut(rethrowOnError: true) preserves signed-in state when repository throws', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const alice = AuthUser(
        id: 'uid-alice',
        email: 'alice@example.test',
        displayName: 'Alice',
      );
      final controller = AuthController(
        _FailingSignOutAuthRepository(currentUser: alice),
        appModeStore: AppModeStore(prefs),
      );
      addTearDown(controller.dispose);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        () => controller.signOut(rethrowOnError: true),
        throwsA(isA<StateError>()),
      );
      expect(controller.state.user?.id, 'uid-alice');
    });

    test('P1-24 / P2-11 / P2-15 / P3-05: source invariants for backoff, privacy cancel, dedup, and cleartext traffic', () {
      final syncSrc = File('lib/src/cloud_sync/cloud_sync_controller.dart')
          .readAsStringSync();
      expect(syncSrc, contains('uploadCircuitBreakerMs * (1 << shift)'));

      final providersSrc = File('lib/src/data/ledger_providers.dart')
          .readAsStringSync();
      expect(providersSrc, contains('NotificationService.cancelAll()'));
      expect(
        providersSrc,
        isNot(
          contains(
            '!(forceQueue && duplicateMatch.kind == _CaptureDuplicateKind.postedTransaction)',
          ),
        ),
      );

      final smsSrc = File('lib/src/features/capture/sms_capture_screen.dart')
          .readAsStringSync();
      expect(smsSrc, contains('skipReviewed: true'));

      final notifSrc = File(
        'lib/src/features/capture/notification_capture_screen.dart',
      ).readAsStringSync();
      expect(notifSrc, contains('skipReviewed: true'));

      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(manifest, contains('android:usesCleartextTraffic="false"'));

      final themeSubpages = File(
        'lib/src/features/settings/theme_subpages.dart',
      ).readAsStringSync();
      expect(themeSubpages, contains('computeLuminance() > 0.179'));
      expect(themeSubpages, isNot(contains('computeLuminance() > 0.55')));
    });
  });
}
