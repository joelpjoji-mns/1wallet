import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/capture/message_parser.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_mode_fakes.dart';
import 'test_harness.dart';

const _owner = 'spool-user';
final _start = DateTime.utc(2026, 3, 10, 9);

class _FlakyRepository extends StaticLedgerRepository {
  _FlakyRepository(super.seed);

  bool failing = false;
  LedgerState? lastSaved;

  @override
  Future<void> save(LedgerState state) async {
    if (failing) throw StateError('disk full');
    lastSaved = state;
    await super.save(state);
  }
}

// The native spool is the only copy of a background capture until the ledger
// save succeeds, so an entry may be acknowledged only after that save.
void main() {
  late MemoryCaptureQueue queue;
  late CaptureQueueClient previousClient;
  late _FlakyRepository repository;
  late LedgerController ledger;
  late ProviderContainer container;

  const card = Account(
    id: 'acc-card',
    name: 'Card',
    type: 'bank',
    currency: 'INR',
    cardLast4: '1234',
    openingBalance: Money(amountMinor: 100000, currency: 'INR'),
  );
  const other = Account(
    id: 'acc-other',
    name: 'Other',
    type: 'bank',
    currency: 'INR',
    cardLast4: '5678',
    openingBalance: Money(amountMinor: 250000, currency: 'INR'),
  );

  CaptureCandidate existing(String id, String status) => CaptureCandidate(
    id: id,
    source: 'sms',
    status: status,
    createdAt: _start.subtract(const Duration(days: 30)),
    rawText: 'Rs 77.00 debited at Old Shop',
    merchant: 'Old Shop',
    transactionType: 'expense',
    parsedAmount: const Money(amountMinor: 7700, currency: 'INR'),
  );

  LedgerState state() => container.read(ledgerProvider);
  CaptureCandidate? candidate(String id) =>
      state().captureCandidates.where((c) => c.id == id).firstOrNull;

  setUp(() async {
    previousClient = CaptureQueue.client;
    queue = MemoryCaptureQueue();
    CaptureQueue.client = queue;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    repository = _FlakyRepository(
      emptyLedgerState(userId: _owner).copyWith(
        accounts: const [other, card],
        captureCandidates: [
          existing('cap_open', 'pending'),
          existing('cap_done', 'approved'),
        ],
      ),
    );
    container = ProviderContainer(
      overrides: [
        ...authenticatedSampleOverrides(repository: repository, prefs: prefs),
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            currentUser: const AuthUser(
              id: _owner,
              email: 'spool@example.test',
            ),
          ),
        ),
      ],
    );
    ledger = container.read(ledgerProvider.notifier);
    await ledger.processSpooledNotifications();
    // Let the drains started by the wallet load finish first.
    await pumpEventQueue();
  });
  tearDown(() {
    container.dispose();
    CaptureQueue.client = previousClient;
  });

  Future<void> spool(
    String id,
    String body, {
    String source = 'notification',
    int minute = 0,
    bool alert = false,
  }) => queue.append(_owner, source, {
    'candidateId': id,
    'sender': 'Bank',
    'body': body,
    'notificationShown': alert,
    'timestamp': _start.add(Duration(minutes: minute)).toIso8601String(),
  });

  test(
    'a failed ledger save keeps every spooled capture for a retry',
    () async {
      await spool('cap_a', 'Rs 101.00 debited at Alpha', alert: true);
      await spool('cap_b', 'Rs 202.00 debited at Beta', minute: 5);
      final before = state();

      repository.failing = true;
      await expectLater(ledger.processSpooledNotifications(), throwsStateError);

      expect(await queue.pending(_owner, 'notification'), hasLength(2));
      expect(queue.quarantined, isEmpty);
      expect(queue.cancelledNotifications, isEmpty);
      expect(
        state().captureCandidates.map((c) => c.id),
        before.captureCandidates.map((c) => c.id),
        reason: 'an unsaved capture must not look imported',
      );
      expect(state().ingressReceipts, before.ingressReceipts);

      repository.failing = false;
      await ledger.processSpooledNotifications();
      await ledger.processSpooledNotifications();

      expect(await queue.pending(_owner, 'notification'), isEmpty);
      for (final id in ['cap_a', 'cap_b', 'cap_open', 'cap_done']) {
        for (final saved in [state(), repository.lastSaved!]) {
          expect(
            saved.captureCandidates.where((c) => c.id == id),
            hasLength(1),
            reason: id,
          );
        }
      }
    },
  );

  test('a burst keeps its order and leaves unrelated data alone', () async {
    final ids = [for (var i = 0; i < 25; i++) 'cap_burst_$i'];
    for (var i = 0; i < ids.length; i++) {
      await spool(
        ids[i],
        'Rs ${300 + i}.00 debited at Shop $i',
        minute: i * 20,
      );
    }
    await spool('cap_sms', 'Rs 999.00 debited at Sms Shop', source: 'sms');

    await ledger.processSpooledNotifications();

    expect(state().captureCandidates.map((c) => c.id), [
      ...ids,
      'cap_open',
      'cap_done',
    ]);
    expect(
      state().captureCandidates
          .take(ids.length)
          .map((c) => c.parsedAmount?.amountMinor),
      [for (var i = 0; i < ids.length; i++) (300 + i) * 100],
    );
    expect(candidate('cap_done')?.status, 'approved');
    expect(state().transactions, isEmpty);
    expect(state().accounts.map((a) => (a.id, a.openingBalance.amountMinor)), [
      ('acc-other', 250000),
      ('acc-card', 100000),
    ]);
    expect(await queue.pending(_owner, 'notification'), isEmpty);
    expect(
      await queue.pending(_owner, 'sms'),
      hasLength(1),
      reason: 'draining one source must not consume the other',
    );
  });

  test('a system dismissal touches only its own pending capture', () async {
    for (final (id, expectedOwner, openStatus, remaining) in [
      // Unknown yet: the record stays until the spool drain sees it.
      ('cap_missing', _owner, 'pending', ['cap_missing']),
      ('cap_open', 'someone-else', 'pending', ['cap_open']),
      ('cap_done', _owner, 'pending', <String>[]),
      ('cap_open', _owner, 'rejected', <String>[]),
      ('cap_open', _owner, 'rejected', <String>[]),
    ]) {
      queue.dismissedCandidates
        ..clear()
        ..[id] = _owner;
      await ledger.dismissCaptureFromSystemNotification(
        id,
        expectedOwner: expectedOwner,
      );
      final label = '$id for $expectedOwner';
      expect(candidate('cap_open')?.status, openStatus, reason: label);
      expect(candidate('cap_done')?.status, 'approved', reason: label);
      expect(state().captureCandidates, hasLength(2), reason: label);
      expect(await queue.pendingDismissals(_owner), remaining, reason: label);
    }
  });

  test('a failed dismissal save stays pending and is retried', () async {
    queue.dismissedCandidates['cap_open'] = _owner;
    repository.failing = true;
    await expectLater(
      ledger.dismissCaptureFromSystemNotification('cap_open'),
      throwsStateError,
    );
    expect(candidate('cap_open')?.status, 'pending');
    expect(await queue.pendingDismissals(_owner), ['cap_open']);

    repository.failing = false;
    await ledger.processSpooledNotifications();
    expect(candidate('cap_open')?.status, 'rejected');
    expect(await queue.pendingDismissals(_owner), isEmpty);
  });

  test('a capture dismissed before the app saw it arrives rejected', () async {
    await spool('cap_early', 'Rs 404.00 debited at Early');
    queue.dismissedCandidates['cap_early'] = _owner;

    await ledger.processSpooledNotifications();

    expect(candidate('cap_early')?.status, 'rejected');
    expect(candidate('cap_open')?.status, 'pending');
    expect(await queue.pendingDismissals(_owner), isEmpty);
  });

  test('unicode text survives the drain unchanged', () async {
    const body = 'Rs\u00A0512.50 debited at कॉफ़ी Café ☕ 東京';
    await spool('cap_unicode', body);
    await ledger.processSpooledNotifications();

    final drained = candidate('cap_unicode');
    expect(drained?.rawText, contains(body));
    expect(
      (drained?.parsedAmount?.amountMinor, drained?.parsedAmount?.currency),
      (51250, 'INR'),
    );
  });

  test('a capture is matched to the card named in the message', () async {
    await spool('cap_spent', 'Rs 900 spent on card XX1234 at AMAZON');
    await ledger.processSpooledNotifications();
    expect(candidate('cap_spent')?.suggestedAccountId, 'acc-card');

    await spool(
      'cap_txn',
      'Transaction of Rs 5678 on card XX1234 at FLIPKART',
      minute: 60,
    );
    await ledger.processSpooledNotifications();
    expect(candidate('cap_txn')?.parsedAmount?.amountMinor, 567800);
    // The "ac" inside "Transaction" is not an account hint (CAP-08).
    expect(candidate('cap_txn')?.suggestedAccountId, 'acc-card');
  });

  test('amounts grouped with non-breaking spaces are read', () async {
    expect(
      parseTransactionMessage(
        '1 234,56 € debited at Cafe',
        fallbackCurrency: 'EUR',
      ).amount?.amountMinor,
      123456,
    );
    for (final space in ['\u00A0', '\u202F', '\u2009']) {
      expect(
        parseTransactionMessage(
          '1${space}234,56 € debited at Cafe',
          fallbackCurrency: 'EUR',
        ).amount?.amountMinor,
        123456,
      );
    }
  });

  test('drains every spooled capture, one native page at a time', () async {
    queue.pageSize = 100;
    for (var i = 0; i < 250; i++) {
      await spool('cap_bulk_$i', 'Rs ${100 + i}.00 debited at Shop', minute: i);
    }
    await ledger.processSpooledNotifications();

    expect(await queue.pending(_owner, 'notification'), isEmpty);
    expect(
      state().captureCandidates.where((c) => c.id.startsWith('cap_bulk_')),
      hasLength(250),
    );
  });
}
