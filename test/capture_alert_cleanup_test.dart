import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

// CAP-8: a capture handled in the app (or dropped as a duplicate) must clear
// its Android alert, or Confirm/Dismiss keep acting on a stale capture.
void main() {
  late MemoryCaptureQueue queue;
  late CaptureQueueClient previousClient;

  setUp(() {
    previousClient = CaptureQueue.client;
    queue = MemoryCaptureQueue();
    CaptureQueue.client = queue;
  });
  tearDown(() => CaptureQueue.client = previousClient);

  Future<ProviderContainer> startWallet() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final base = emptyLedgerState(userId: 'alert-user');
    final ledger = base.copyWith(
      accounts: const [
        Account(
          id: 'acc-card',
          name: 'Card',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 100000, currency: 'USD'),
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: ledger, prefs: prefs),
    );
    addTearDown(container.dispose);
    await container.read(ledgerProvider.notifier).processSpooledNotifications();
    return container;
  }

  Future<void> spool(String candidateId, {bool notificationShown = true}) =>
      queue.append('alert-user', 'notification', {
        'candidateId': candidateId,
        'sender': 'Bank',
        'body': 'USD 25.00 debited at Cafe',
        'nativeMatchedAmount': 'USD 25.00',
        'nativeMatchedTriggerWord': 'debited',
        'notificationShown': notificationShown,
        'timestamp': DateTime.now().toIso8601String(),
      });

  test('approving or rejecting a spooled capture clears its alert', () async {
    final container = await startWallet();
    final notifier = container.read(ledgerProvider.notifier);
    await spool('cap_first');
    await notifier.processSpooledNotifications();
    expect(
      container.read(ledgerProvider).captureCandidates.map((c) => c.id),
      contains('cap_first'),
    );
    expect(queue.cancelledNotifications, isEmpty);

    await notifier.approveCaptureCandidate('cap_first');
    expect(queue.cancelledNotifications, ['cap_first']);

    // A second, distinct capture handled by rejecting it.
    await queue.append('alert-user', 'notification', {
      'candidateId': 'cap_second',
      'sender': 'Bank',
      'body': 'USD 80.00 debited at Grocer',
      'nativeMatchedAmount': 'USD 80.00',
      'nativeMatchedTriggerWord': 'debited',
      'notificationShown': true,
      'timestamp': DateTime.now().toIso8601String(),
    });
    await notifier.processSpooledNotifications();
    await notifier.updateCaptureCandidateStatus('cap_second', 'rejected');
    expect(queue.cancelledNotifications, ['cap_first', 'cap_second']);

    // Editing a handled capture again must not re-cancel anything.
    await notifier.updateCaptureCandidateStatus('cap_second', 'rejected');
    expect(queue.cancelledNotifications, ['cap_first', 'cap_second']);
  });

  test('a spooled duplicate that raised an alert has it cleared', () async {
    final container = await startWallet();
    final notifier = container.read(ledgerProvider.notifier);
    await spool('cap_original');
    await notifier.processSpooledNotifications();

    await spool('cap_echo');
    await spool('cap_silent_echo', notificationShown: false);
    await notifier.processSpooledNotifications();

    final ids = container
        .read(ledgerProvider)
        .captureCandidates
        .map((c) => c.id)
        .toList();
    expect(ids, ['cap_original'], reason: 'echoes are duplicates');
    expect(queue.cancelledNotifications, ['cap_echo']);
  });

  test('every capture queue call from Dart is handled by MainActivity', () {
    final dart = File('lib/src/features/capture/capture_queue.dart')
        .readAsStringSync();
    final kotlin = File(
      'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
    ).readAsStringSync();
    final called = RegExp(r"_call<[^>]*>\(\s*'(\w+)'")
        .allMatches(dart)
        .map((m) => m.group(1)!)
        .toSet();
    expect(called, contains('cancelNotifications'));
    final missing = [
      for (final method in called)
        if (!kotlin.contains('"$method" ->')) method,
    ];
    expect(missing, isEmpty, reason: 'unhandled capture queue methods');
  });
}
