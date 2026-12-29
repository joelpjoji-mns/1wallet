import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';

void main() {
  group('PR 1 regression tests', () {
    test('P0-03: fixStaleScheduledTransactions bounds ancient daily rules', () {
      const account = Account(
        id: 'acc-1',
        name: 'Checking',
        type: 'bank',
        currency: 'USD',
        openingBalance: Money(amountMinor: 100000, currency: 'USD'),
      );
      final ancientDaily = TransactionRecord(
        id: 'rec-ancient',
        accountId: 'acc-1',
        type: 'expense',
        status: 'scheduled',
        postMode: 'auto',
        source: 'recurring',
        amount: const Money(amountMinor: 100, currency: 'USD'),
        baseAmount: const Money(amountMinor: 100, currency: 'USD'),
        occurredAt: DateTime(1970, 1, 1),
        recurrenceFrequency: 'daily',
        recurrenceInterval: 1,
        notes: 'Ancient rule',
      );
      final ledger = LedgerState(
        version: 18,
        userId: 'u1',
        preferences: const LedgerPreferences(),
        accounts: const [account],
        categories: const [],
        transactions: [ancientDaily],
        captureCandidates: const [],
      );

      final updated = fixStaleScheduledTransactions(ledger);
      final autoPosted = updated.transactions
          .where((t) => t.originalTransactionId == 'rec-ancient')
          .toList();
      expect(autoPosted.length, lessThanOrEqualTo(5000));
      expect(autoPosted.length, greaterThan(0));
    });

    test('P0-03 repo-wide guard: every advanceTransactionRecurrence loop checks progress and cap', () {
      final libDir = Directory('lib');
      final offenders = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (!lines[i].contains('advanceTransactionRecurrence(')) continue;
          // Walk backward up to 40 lines to see if this call is inside a `while`.
          final start = (i - 40) < 0 ? 0 : i - 40;
          final afterEnd = (i + 6) < lines.length ? i + 6 : lines.length;
          final beforeSnippet = lines.sublist(start, i + 1).join('\n');
          final afterSnippet = lines.sublist(i, afterEnd).join('\n');
          if (!beforeSnippet.contains('while (')) continue;
          final hasProgressGuard =
              afterSnippet.contains('.isAfter(') ||
              afterSnippet.contains('== nextDate') ||
              afterSnippet.contains('== cursor');
          final hasCap =
              beforeSnippet.contains('iterationGuard') ||
              beforeSnippet.contains('iterations') ||
              beforeSnippet.contains('maxIterations');
          if (!hasProgressGuard || !hasCap) {
            offenders.add('${entity.path}:${i + 1}');
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'Every while-loop calling advanceTransactionRecurrence must guard both non-advancing dates and max iterations: $offenders',
      );
    });

    test('P0-10 repo-wide guard: Kotlin smsBlockPatterns reads preserve regex casing', () {
      final ktDir = Directory('android/app/src/main/kotlin');
      final offenders = <String>[];
      for (final entity in ktDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.kt')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.contains('smsBlockPatterns') &&
              line.contains('CaptureQueue.words') &&
              !line.contains('lowercase = false')) {
            offenders.add('${entity.path}:${i + 1}');
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'smsBlockPatterns must pass lowercase = false to CaptureQueue.words: $offenders',
      );
    });
  });
}
