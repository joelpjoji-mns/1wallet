import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';

class _Repository extends LedgerRepository {
  LedgerState? saved;
  @override
  Future<LedgerState?> load() async => null;
  @override
  Future<void> save(LedgerState state) async {
    saved = state;
  }

  @override
  Future<void> clear() async {
    saved = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });
  Future<LedgerController> controller() async {
    final value = LedgerController(_Repository());
    addTearDown(value.dispose);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    return value;
  }

  test(
    'concurrent account writes survive publication and persistence',
    () async {
      final ledger = await controller();
      await Future.wait([
        ledger.upsertAccount(id: 'a', name: 'A', type: 'bank'),
        ledger.upsertAccount(id: 'b', name: 'B', type: 'bank'),
      ]);
      expect(ledger.state.accounts.map((a) => a.id), containsAll(['a', 'b']));
      expect(ledger.changeVersion, 2);
    },
  );
  test(
    'queued old-session writes are cancelled before sign-out clearing',
    () async {
      final ledger = await controller();
      final pending = ledger.upsertAccount(id: 'a', name: 'A', type: 'bank');
      final rejected = expectLater(
        pending,
        throwsA(isA<StaleLedgerSessionException>()),
      );
      await ledger.clearSessionOnSignOut();
      await rejected;
      expect(ledger.state.accounts, isEmpty);
    },
  );
  test('preference publication is dirty before listeners run', () async {
    final ledger = await controller();
    final prefs = await SharedPreferences.getInstance();
    bool? observed;
    final remove = ledger.addListener((_) {
      observed = prefs.getBool('has_unsynced_changes');
    }, fireImmediately: false);
    addTearDown(remove);
    await ledger.updatePreferences(
      ledger.state.preferences.copyWith(privacyModeEnabled: true),
    );
    expect(observed, isNull);
    await ledger.updatePreferences(
      ledger.state.preferences.copyWith(locale: 'en_GB'),
    );
    expect(observed, isTrue);
    expect(ledger.changeVersion, 2);
    expect(await ledger.acknowledgeUploadedVersion(0), isFalse);
    expect(prefs.getBool('has_unsynced_changes'), isTrue);
  });

  test(
    'concurrent field reducers preserve distinct preference edits',
    () async {
      final ledger = await controller();
      await Future.wait([
        ledger.updatePreferencesWith(
          (current) => current.copyWith(locale: 'fr_FR'),
        ),
        ledger.updatePreferencesWith(
          (current) => current.copyWith(privacyModeEnabled: true),
        ),
      ]);
      expect(ledger.state.preferences.locale, 'fr_FR');
      expect(ledger.state.preferences.privacyModeEnabled, isTrue);
      expect(ledger.changeVersion, 2);
    },
  );

  test(
    'editing and deleting generated transfers conserves both JPY legs',
    () async {
      const seed = 39107;
      final random = Random(seed);
      final ledger = await controller();
      for (final id in ['left', 'right']) {
        await ledger.upsertAccount(
          id: id,
          name: id,
          type: 'bank',
          currency: 'JPY',
          openingBalanceMinor: 50000,
        );
      }
      final occurredAt = DateTime.utc(2025, 1, 2);
      var movedRight = 0;

      void checkBalances(String scenario) {
        final state = ledger.state;
        final balances = {
          for (final account in state.accounts)
            account.id: accountBalance(state, account).amountMinor,
        };
        expect(balances, {
          'left': 50000 - movedRight,
          'right': 50000 + movedRight,
        }, reason: 'seed=$seed $scenario');
      }

      for (var i = 0; i < 12; i++) {
        final amount = 1 + random.nextInt(1000);
        final replacement = 1 + random.nextInt(1000);
        final sign = i.isEven ? 1 : -1;
        final (from, to) = i.isEven ? ('left', 'right') : ('right', 'left');
        final id = 'transfer-$i';
        Future<void> post(int value) => ledger.upsertTransaction(
          id: id,
          type: 'transfer',
          accountId: from,
          counterAccountId: to,
          amountMinor: value,
          occurredAt: occurredAt,
        );

        await post(amount);
        movedRight += sign * amount;
        checkBalances('post $id: $from -> $to $amount');
        await post(replacement);
        movedRight += sign * (replacement - amount);
        checkBalances('edit $id: $amount -> $replacement');
        if (i % 3 == 0) {
          await ledger.deleteTransaction(id);
          movedRight -= sign * replacement;
          checkBalances('delete $id ($replacement)');
        }
      }
      expect(
        ledger.state.transactions.map((record) => record.id),
        hasLength(8),
      );
    },
  );
}
