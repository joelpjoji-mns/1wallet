import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/app/one_wallet_app.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:one_wallet_flutter/src/features/onboarding/discovery_controller.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_screen.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/services/notification_service.dart';

import 'offline_mode_fakes.dart';
import 'test_harness.dart';

/// Counts how often the app fetches each capture spool, optionally failing.
class _CountingCaptureQueue extends MemoryCaptureQueue {
  final fetches = <String, int>{};
  final pageSizes = <String, List<int>>{};
  Object? failWith;

  int fetchesOf(String source) => fetches[source] ?? 0;

  @override
  Future<List<QueuedCapture>> pending(String owner, String source) async {
    fetches.update(source, (count) => count + 1, ifAbsent: () => 1);
    final error = failWith;
    if (error != null) throw error;
    final page = await super.pending(owner, source);
    pageSizes.putIfAbsent(source, () => []).add(page.length);
    return page;
  }
}

const _user = AuthUser(id: 'spool-user', email: 'spool@example.test');

Future<(ProviderContainer, _CountingCaptureQueue)> _pumpApp(
  WidgetTester tester, {
  Future<void> Function(_CountingCaptureQueue queue)? beforeLaunch,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final previousQueue = CaptureQueue.client;
  final queue = _CountingCaptureQueue();
  CaptureQueue.client = queue;
  addTearDown(() => CaptureQueue.client = previousQueue);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      ...authenticatedSampleOverrides(
        ledger: emptyLedgerState(userId: _user.id),
        prefs: prefs,
      ),
      authRepositoryProvider.overrideWithValue(
        FakeAuthRepository(currentUser: _user),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(discoveryControllerProvider(_user.id).notifier).finish();
  if (beforeLaunch != null) await beforeLaunch(queue);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const OneWalletApp(),
    ),
  );
  await tester.pumpAndSettle();
  return (container, queue);
}

Future<void> _backgroundThenResume(WidgetTester tester) async {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Map<String, Object?> _notificationCapture(String candidateId) => {
  'candidateId': candidateId,
  'sender': 'Bank',
  'body': 'USD 25.00 debited at Cafe',
  'nativeMatchedAmount': 'USD 25.00',
  'nativeMatchedTriggerWord': 'debited',
  'timestamp': DateTime.now().toIso8601String(),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(ensureInterFontLoadedForTests);

  testWidgets('each resume drains every capture spool exactly once', (
    tester,
  ) async {
    final (_, queue) = await _pumpApp(tester);
    for (var resume = 1; resume <= 2; resume++) {
      queue.fetches.clear();
      await _backgroundThenResume(tester);
      expect(
        queue.fetchesOf('sms'),
        1,
        reason: 'resume #$resume must drain the SMS spool once',
      );
      expect(
        queue.fetchesOf('notification'),
        1,
        reason: 'resume #$resume must drain the notification spool once',
      );
    }
    await _unmount(tester);
  });

  testWidgets('cold start still ingests captures spooled while closed', (
    tester,
  ) async {
    final (container, queue) = await _pumpApp(
      tester,
      beforeLaunch: (queue) => queue.append(
        _user.id,
        'notification',
        _notificationCapture('cap_native_cold'),
      ),
    );
    expect(queue.fetchesOf('notification'), greaterThanOrEqualTo(1));
    expect(
      container
          .read(ledgerProvider)
          .captureCandidates
          .map((candidate) => candidate.id),
      contains('cap_native_cold'),
    );
    expect(await queue.pending(_user.id, 'notification'), isEmpty);
    await _unmount(tester);
  });

  testWidgets(
    'a capture alert tap drains the spool once before opening the capture',
    (tester) async {
      final (container, queue) = await _pumpApp(tester);
      await queue.append(
        _user.id,
        'notification',
        _notificationCapture('cap_native_tap'),
      );
      queue.fetches.clear();
      queue.pageSizes.clear();
      NotificationService.onNotificationTapped!(
        '/add?captureCandidateId=cap_native_tap',
      );
      await tester.pumpAndSettle();
      expect(queue.fetchesOf('sms'), 1);
      // One nonempty page and the terminating empty page are one drain.
      expect(queue.fetchesOf('notification'), 2);
      expect(queue.pageSizes['sms'], [0]);
      expect(queue.pageSizes['notification'], [1, 0]);
      expect(
        container
            .read(ledgerProvider)
            .captureCandidates
            .map((candidate) => candidate.id),
        contains('cap_native_tap'),
      );
      final addScreen = find.byType(AddRecordScreen);
      expect(addScreen, findsOneWidget);
      expect(
        tester.widget<AddRecordScreen>(addScreen).captureCandidateId,
        'cap_native_tap',
      );
      await _unmount(tester);
    },
  );

  testWidgets('resume with the review inbox open still drains once', (
    tester,
  ) async {
    final (container, queue) = await _pumpApp(tester);
    container.read(appRouterProvider).go('/review');
    await tester.pumpAndSettle();
    queue.fetches.clear();
    await _backgroundThenResume(tester);
    expect(queue.fetchesOf('sms'), 1);
    expect(queue.fetchesOf('notification'), 1);
    await _unmount(tester);
  });

  testWidgets('a failing spool drain on resume is logged, not leaked', (
    tester,
  ) async {
    final (_, queue) = await _pumpApp(tester);
    final logs = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    addTearDown(() => debugPrint = previousDebugPrint);
    queue.failWith = StateError('spool unavailable');
    await _backgroundThenResume(tester);
    debugPrint = previousDebugPrint;
    expect(tester.takeException(), isNull);
    for (final source in ['sms', 'notification']) {
      expect(
        logs.where(
          (line) =>
              line.contains(source) &&
              line.contains('resume') &&
              line.contains('spool unavailable'),
        ),
        isNotEmpty,
        reason: 'the $source drain failure must be logged with its trigger',
      );
    }
    queue.failWith = null;
    await _unmount(tester);
  });
}
