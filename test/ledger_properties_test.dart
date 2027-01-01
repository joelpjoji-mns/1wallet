// Seeded property tests for money, the ledger and recurrence. Each failure
// prints its seed and step; rerun with that seed in `_seeds` to debug it.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/utils/currency_utils.dart';
import 'package:one_wallet_flutter/src/utils/number_formatter.dart';
import 'package:one_wallet_flutter/src/utils/recurrence_utils.dart';

import 'known_issue.dart';
import 'offline_mode_fakes.dart';

const _seeds = [1, 7, 42, 2025, 90210];
const _maxSafeMinor = 9007199254740991;

Account _account(String id, {int opening = 0, String currency = 'USD'}) =>
    Account(
      id: id,
      name: 'Account $id',
      type: 'bank',
      currency: currency,
      openingBalance: Money(amountMinor: opening, currency: currency),
    );

LedgerState _wallet() => emptyLedgerState().copyWith(
  accounts: [
    _account('a', opening: 1000000),
    _account('b', opening: 250000),
    _account('c', opening: -4000),
  ],
);

Future<LedgerController> _controller([LedgerState? state]) async {
  final controller = LedgerController(
    MemoryLedgerRepository(state ?? _wallet()),
    initialUser: LedgerUserIdentity.localOwner,
  );
  addTearDown(controller.dispose);
  // Queued behind the initial load and startup maintenance.
  await controller.acknowledgeUploadedVersion(-1);
  await controller.acknowledgeUploadedVersion(-1);
  return controller;
}

Map<String, int> _balances(LedgerState state) => {
  for (final account in state.accounts)
    account.id: accountBalance(state, account).amountMinor,
};

Map<String, Object?> _recordsById(LedgerState state) => {
  for (final t
      in (jsonDecode(encodeLedgerState(state)) as Map)['transactions'] as List)
    (t as Map)['id'] as String: t,
};

/// The money effect a person expects from an entry, kept apart from the app.
Map<String, int> _effect(TransactionRecord t) => switch (t.type) {
  'income' || 'refund' => {t.accountId: t.amount.amountMinor},
  'expense' => {t.accountId: -t.amount.amountMinor},
  'adjustment' => {t.accountId: t.amount.amountMinor},
  'transfer' => {
    t.accountId: -t.amount.amountMinor,
    t.counterAccountId!: t.counterAmount!.amountMinor,
  },
  _ => throw StateError('Unexpected type ${t.type}'),
};

void main() {
  group('ledger operations', () {
    for (final seed in _seeds) {
      test('random edits keep every balance explainable, seed $seed', () async {
        final random = Random(seed);
        final controller = await _controller();
        final entries = <String, TransactionRecord>{};
        final openings = _balances(controller.state);

        for (var step = 0; step < 60; step++) {
          final existing = entries.keys.toList();
          final action = existing.isEmpty ? 0 : random.nextInt(6);
          final others = Map.of(_recordsById(controller.state));
          var touched = <String>{};
          switch (action) {
            case 0 || 1 || 2: // add, or edit an existing entry
              final editId = action == 2
                  ? existing[random.nextInt(existing.length)]
                  : null;
              final type = [
                'income',
                'expense',
                'refund',
                'transfer',
                'adjustment',
              ][random.nextInt(5)];
              final ids = ['a', 'b', 'c']..shuffle(random);
              final amount = 1 + random.nextInt(99999);
              final saved = await controller.upsertTransaction(
                id: editId ?? 'tx-$step',
                type: type,
                accountId: ids.first,
                counterAccountId: type == 'transfer' ? ids[1] : null,
                amountMinor: type == 'adjustment' && random.nextBool()
                    ? -amount
                    : amount,
                occurredAt: DateTime(
                  2025,
                  1 + random.nextInt(12),
                  1 + random.nextInt(28),
                  12,
                ),
              );
              entries[saved.id] = saved;
              touched = {saved.id};
            case 3: // delete
              final id = existing[random.nextInt(existing.length)];
              await controller.deleteTransaction(id);
              entries.remove(id);
              touched = {id};
            case 4: // bulk delete, including an id that does not exist
              final ids = {
                existing[random.nextInt(existing.length)],
                'missing-$step',
              };
              await controller.deleteTransactions(ids);
              entries.removeWhere((id, _) => ids.contains(id));
              touched = ids;
            case 5: // merge two plain entries of the same account
              final pool = entries.values
                  .where((t) => t.type == 'expense' || t.type == 'income')
                  .toList();
              final first = pool.isEmpty ? null : pool.first;
              final second = pool
                  .where((t) => t != first && t.accountId == first?.accountId)
                  .firstOrNull;
              if (first == null || second == null) continue;
              final net = [
                first,
                second,
              ].map((t) => _effect(t)[t.accountId]!).reduce((x, y) => x + y);
              final merge = controller.mergeTransactions(
                transactionIds: {first.id, second.id},
              );
              if (net == 0) {
                await expectLater(merge, throwsArgumentError);
                continue;
              }
              final merged = await merge;
              entries
                ..remove(first.id)
                ..remove(second.id)
                ..[merged.id] = merged;
              touched = {first.id, second.id, merged.id};
          }

          final where = 'seed $seed, step $step, action $action';
          final expected = Map.of(openings);
          for (final entry in entries.values) {
            _effect(entry)
                .forEach((id, delta) => expected[id] = expected[id]! + delta);
          }
          expect(_balances(controller.state), expected, reason: where);
          expect(
            totalBalance(controller.state).amountMinor,
            expected.values.reduce((x, y) => x + y),
            reason: '$where: total',
          );
          final after = _recordsById(controller.state);
          expect(after.keys.toSet(), entries.keys.toSet(), reason: where);
          for (final id in others.keys.where((id) => !touched.contains(id))) {
            expect(after[id], others[id], reason: '$where: $id was changed');
          }
        }

        // A restart changes nothing, and saving again is byte-for-byte stable.
        final saved = encodeLedgerState(controller.state);
        final reopened = decodeLedgerState(saved);
        expect(_balances(reopened), _balances(controller.state));
        expect(encodeLedgerState(reopened), saved);
      });
    }

    test('a same-currency transfer never creates or destroys money', () async {
      final random = Random(3);
      final controller = await _controller();
      final total = totalBalance(controller.state).amountMinor;
      for (var i = 0; i < 40; i++) {
        final ids = ['a', 'b', 'c']..shuffle(random);
        await controller.upsertTransaction(
          type: 'transfer',
          accountId: ids[0],
          counterAccountId: ids[1],
          amountMinor: 1 + random.nextInt(1 << 30),
          occurredAt: DateTime(2025, 3, 1, 12),
        );
        expect(totalBalance(controller.state).amountMinor, total);
      }
    });

    test('deleting and restoring an account brings its balance back', () async {
      final controller = await _controller();
      await controller.upsertTransaction(
        id: 'history',
        type: 'transfer',
        accountId: 'a',
        counterAccountId: 'b',
        amountMinor: 777,
        occurredAt: DateTime(2025, 3, 1, 12),
      );
      final balances = _balances(controller.state);
      final records = _recordsById(controller.state);
      final total = totalBalance(controller.state).amountMinor;

      await controller.deleteAccount('b');
      expect(
        totalBalance(controller.state).amountMinor,
        total - balances['b']!,
        reason: 'a deleted account leaves the total',
      );
      expect(_recordsById(controller.state), records);
      expect(
        accountBalance(
          controller.state,
          accountById(controller.state, 'a')!,
        ).amountMinor,
        balances['a'],
        reason: 'the other side of the transfer keeps its history',
      );

      await controller.restoreAccount('b');
      expect(_balances(controller.state), balances);
      expect(totalBalance(controller.state).amountMinor, total);

      // Purging takes the transfer with it, so the other balance is undone.
      await controller.deleteAccount('b');
      expect(await controller.purgeAccount('b'), 1);
      expect(_balances(controller.state), {'a': 1000000, 'c': -4000});
      expect(controller.state.transactions, isEmpty);
    });
  });

  group('CSV import', () {
    List<ParsedWalletCsvRow> rows(Random random, {bool withNotes = true}) => [
      for (var i = 1; i <= 12; i++)
        ParsedWalletCsvRow(
          rowNumber: i,
          accountName: 'Account ${['a', 'b', 'c'][random.nextInt(3)]}',
          amount: Money(amountMinor: 1 + random.nextInt(9999), currency: 'USD'),
          type: random.nextBool() ? 'income' : 'expense',
          notes: withNotes ? 'Synthetic row $i' : null,
          occurredAt: DateTime(2025, 2, i, 9),
        ),
    ];

    test('undoing an import restores the exact previous wallet', () async {
      for (final seed in _seeds) {
        final controller = await _controller();
        await controller.upsertTransaction(
          id: 'mine',
          type: 'expense',
          accountId: 'a',
          amountMinor: 99,
          occurredAt: DateTime(2025, 1, 1, 12),
        );
        final balances = _balances(controller.state);
        final records = _recordsById(controller.state);

        final imported = await controller.importWalletCsvRows(
          rows(Random(seed)),
        );
        expect(imported, 12, reason: 'seed $seed');
        expect(_balances(controller.state), isNot(balances));
        final batch = controller.state.importBatches.first;
        expect(await controller.rollbackImportBatch(batch.id), 12);

        expect(_balances(controller.state), balances, reason: 'seed $seed');
        expect(_recordsById(controller.state), records, reason: 'seed $seed');
        expect(
          await controller.rollbackImportBatch(batch.id),
          0,
          reason: 'undoing twice is harmless',
        );
      }
    });

    test('importing the same file twice adds nothing', () async {
      final controller = await _controller();
      await controller.importWalletCsvRows(rows(Random(1)));
      final balances = _balances(controller.state);
      expect(await controller.importWalletCsvRows(rows(Random(1))), 0);
      expect(_balances(controller.state), balances);
      expect(controller.state.importBatches.first.duplicateCount, 12);
    });

    test('known issue: a file without notes is imported again in full', () {
      return knownIssue(
        'the importer stores "Imported CSV row N" as the note, so the '
        'duplicate check never matches a row that had no note',
        () async {
          final controller = await _controller();
          final file = parseWalletCsv(
            'date,account,amount,currency,type\n'
            '2025-02-01,Account a,12.50,USD,expense\n'
            '2025-02-02,Account b,80.00,USD,income\n',
          ).rows;
          expect(await controller.importWalletCsvRows(file), 2);
          final balances = _balances(controller.state);
          expect(
            await controller.importWalletCsvRows(file),
            0,
            reason: 'the second import must be recognised as duplicates',
          );
          expect(_balances(controller.state), balances);
        },
        failingWith: 'the second import must be recognised',
      );
    });
  });
  group('money text', () {
    test('every stored amount survives typing it back in', () {
      final random = Random(11);
      for (final currency in ['JPY', 'USD', 'KWD']) {
        final digits = minorUnitsForCurrency(currency);
        final samples = [
          0,
          1,
          9,
          10,
          99,
          999,
          1000,
          1001,
          999999,
          _maxSafeMinor,
          for (var i = 0; i < 300; i++) random.nextInt(1 << 31) << (i % 20),
        ];
        for (final minor in samples) {
          for (final sign in [1, -1]) {
            final text = minor.toString().padLeft(digits + 1, '0');
            final whole = text.substring(0, text.length - digits);
            final grouped = whole.replaceAllMapped(
              RegExp(r'\B(?=(\d{3})+$)'),
              (_) => ',',
            );
            final fraction = digits == 0
                ? ''
                : '.${text.substring(text.length - digits)}';
            final prefix = sign < 0 && minor != 0 ? '-' : '';
            for (final typed in [
              '$prefix$whole$fraction',
              '$prefix$grouped$fraction',
            ]) {
              expect(
                parseDecimalMinorUnits(typed, digits),
                minor * sign,
                reason: '$currency "$typed"',
              );
            }
          }
        }
      }
    });

    void expectEveryDigit(int minor, String currency) {
      final shown = formatMoney(
        Money(amountMinor: -minor, currency: currency),
        'en_US',
      );
      expect(
        int.parse(shown.replaceAll(RegExp(r'\D'), '')),
        minor,
        reason: '$currency $minor was shown as "$shown"',
      );
      expect(shown, contains('-'), reason: 'the minus sign must stay');
    }

    test('formatted amounts show every digit, up to ten trillion minor', () {
      final random = Random(5);
      for (final currency in ['JPY', 'USD', 'KWD']) {
        for (final minor in [
          1,
          99,
          100,
          123456789,
          9999999999999,
          for (var i = 0; i < 400; i++)
            1 + random.nextInt(1 << 31) * (1 + i * 10),
        ]) {
          expectEveryDigit(minor, currency);
        }
      }
    });

    test('known issue: the largest allowed amounts are displayed wrongly', () {
      return knownIssue(
        'formatMoney goes through a double, which cannot hold 16 digits',
        () => expectEveryDigit(_maxSafeMinor - 1, 'USD'),
        failingWith: 'was shown as',
      );
    });
  });
  group('recurrence', () {
    test('a monthly plan keeps its day across short months for 10 years', () {
      for (var anchor = 1; anchor <= 31; anchor++) {
        for (final interval in [1, 2, 3, 5]) {
          var cursor = DateTime.utc(2024, 1, anchor, 9, 30);
          var months = 0;
          while (cursor.year < 2034) {
            cursor = advanceRecurrenceCursor(
              current: cursor,
              frequency: 'monthly',
              interval: interval,
              anchorDay: anchor,
            );
            months += interval;
            final lastDay = DateTime.utc(2024, 2 + months, 0).day;
            expect(
              cursor,
              DateTime.utc(2024, 1 + months, min(anchor, lastDay), 9, 30),
              reason: 'day $anchor every $interval months, month $months',
            );
          }
        }
      }
    });

    test('every schedule moves forward and only lands on chosen days', () {
      final random = Random(17);
      for (var run = 0; run < 200; run++) {
        final frequency = [
          'daily',
          'weekly',
          'monthly',
          'yearly',
        ][random.nextInt(4)];
        final interval = 1 + random.nextInt(4);
        final weekdays = {
          for (var i = 0; i <= random.nextInt(4); i++) 1 + random.nextInt(7),
        }.toList();
        final monthDays = {
          for (var i = 0; i <= random.nextInt(4); i++)
            random.nextInt(8) == 0 ? -1 : 1 + random.nextInt(31),
        }.toList();
        var cursor = DateTime.utc(
          2024,
          1 + random.nextInt(12),
          1 + random.nextInt(28),
          8,
        );
        for (var step = 0; step < 60; step++) {
          final next = advanceRecurrenceCursor(
            current: cursor,
            frequency: frequency,
            interval: interval,
            daysOfWeek: frequency == 'weekly' ? weekdays : null,
            daysOfMonth: frequency == 'monthly' ? monthDays : null,
          );
          final where =
              'run $run: $frequency x$interval $weekdays $monthDays '
              '$cursor -> $next';
          expect(next.isAfter(cursor), isTrue, reason: where);
          expect(next.isUtc, isTrue, reason: where);
          expect(next.hour, 8, reason: where);
          if (frequency == 'weekly') {
            expect(weekdays, contains(next.weekday), reason: where);
          }
          if (frequency == 'monthly') {
            final lastDay = DateTime.utc(next.year, next.month + 1, 0).day;
            expect(
              monthDays.map((d) => d == -1 ? lastDay : min(d, lastDay)),
              contains(next.day),
              reason: where,
            );
          }
          cursor = next;
        }
      }
    });
  });
}
