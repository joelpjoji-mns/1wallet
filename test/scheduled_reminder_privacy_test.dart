import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final scheduled = <Map<Object?, Object?>>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    scheduled.clear();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'initialize':
            case 'requestNotificationsPermission':
              return true;
            case 'pendingNotificationRequests':
              return <Object?>[];
            case 'zonedSchedule':
              scheduled.add(call.arguments as Map<Object?, Object?>);
              return null;
          }
          return null;
        });
    await NotificationService.initialize();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  LedgerState walletWithRentDue({bool privacyMode = false}) {
    final due = DateTime.now().add(const Duration(days: 3));
    return emptyLedgerState().copyWith(
      accounts: const [
        Account(
          id: 'acc-1',
          name: 'Main Checking',
          type: 'bank',
          currency: 'USD',
          color: Colors.blue,
          openingBalance: Money(amountMinor: 0, currency: 'USD'),
        ),
      ],
      transactions: [
        TransactionRecord(
          id: 'plan-rent',
          accountId: 'acc-1',
          type: 'expense',
          source: 'manual',
          status: 'scheduled',
          notes: 'Rent to Landlord',
          amount: const Money(amountMinor: 432100, currency: 'USD'),
          baseAmount: const Money(amountMinor: 432100, currency: 'USD'),
          occurredAt: DateTime(due.year, due.month, due.day, 12),
          recurrenceFrequency: 'monthly',
        ),
      ],
      preferences: LedgerPreferences(
        deviceNotificationsEnabled: true,
        privacyModeEnabled: privacyMode,
      ),
    );
  }

  String shown() => scheduled.map((n) => '${n['title']} ${n['body']}').join();

  test(
    'payment reminders show the label and amount when nothing is hidden',
    () async {
      await NotificationService.syncScheduledNotifications(
        walletWithRentDue(),
        appLockEnabled: false,
      );
      expect(scheduled, hasLength(2));
      expect(shown(), contains('Rent to Landlord'));
      expect(shown(), contains('4,321'));
    },
  );

  for (final (name, privacy, lock) in [
    ('app lock', false, true),
    ('privacy mode', true, false),
  ]) {
    test('payment reminders hide the label and amount under $name', () async {
      await NotificationService.syncScheduledNotifications(
        walletWithRentDue(privacyMode: privacy),
        appLockEnabled: lock,
      );
      expect(scheduled, hasLength(2));
      expect(shown(), isNot(contains('Rent to Landlord')));
      expect(shown(), isNot(contains('4,321')));
      expect(shown(), contains('A scheduled payment is due'));
    });
  }
}
