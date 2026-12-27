import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/capture/message_parser.dart';

void main() {
  test('parses debit SMS amount merchant and type', () {
    final parsed = parseTransactionMessage(
      'HDFC Bank: INR 890.00 debited from card XX1234 at SWIGGY on 08-Jun.',
    );

    expect(parsed.ignored, isFalse);
    expect(parsed.amount?.amountMinor, 89000);
    expect(parsed.amount?.currency, 'INR');
    expect(parsed.merchant, 'SWIGGY');
    expect(parsed.transactionType, 'expense');
  });

  test('parses credited SMS as income', () {
    final parsed = parseTransactionMessage(
      'Salary credited INR 185000.00 from ACME PRIVATE LIMITED.',
    );

    expect(parsed.ignored, isFalse);
    expect(parsed.amount?.amountMinor, 18500000);
    expect(parsed.transactionType, 'income');
  });

  test('ignores OTP and security messages', () {
    final parsed = parseTransactionMessage(
      'Your OTP is 123456. Do not share it.',
    );

    expect(parsed.ignored, isTrue);
  });

  test('parses Indian bank SMS with exact timestamp 03-11-26, 23:22:06', () {
    const raw = '''INR 30000.00 debited
A/c no. XX0655
03-11-26, 23:22:06''';
    final parsed = parseTransactionMessage(raw);

    expect(parsed.ignored, isFalse);
    expect(parsed.amount?.amountMinor, 3000000);
    expect(parsed.amount?.currency, 'INR');
    expect(parsed.transactionDate, isNotNull);
    expect(parsed.transactionDate?.year, 2026);
    expect(parsed.transactionDate?.month, 11);
    expect(parsed.transactionDate?.day, 3);
    expect(parsed.transactionDate?.hour, 23);
    expect(parsed.transactionDate?.minute, 22);
    expect(parsed.transactionDate?.second, 6);
  });

  test('extracts MUTUAL FUNDS ICCL merchant instead of "to"', () {
    const raw = '''Sent Rs.30000.00
From HDFC Bank A/C *2906
To MUTUAL FUNDS ICCL''';
    final parsed = parseTransactionMessage(raw);

    expect(parsed.ignored, isFalse);
    expect(parsed.amount?.amountMinor, 3000000);
    expect(parsed.merchant, 'MUTUAL FUNDS ICCL');
  });

  test(
    'extractTransactionDateTime handles 12-hour AM/PM and other date formats',
    () {
      final dt1 = extractTransactionDateTime(
        'Debited \$50 on 15/04/2026 at 02:30 PM',
      );
      expect(dt1, isNotNull);
      expect(dt1?.year, 2026);
      expect(dt1?.month, 4);
      expect(dt1?.day, 15);
      expect(dt1?.hour, 14);
      expect(dt1?.minute, 30);

      final dt2 = extractTransactionDateTime(
        'Paid EUR 10 at 10:15 on 2026-08-20',
      );
      expect(dt2, isNotNull);
      expect(dt2?.year, 2026);
      expect(dt2?.month, 8);
      expect(dt2?.day, 20);
      expect(dt2?.hour, 10);
      expect(dt2?.minute, 15);
    },
  );

  group('Real-world notification and merchant edge cases', () {
    test('extracts Monzo merchant before colon and ignores daily total', () {
      final p1 = parseTransactionMessage(
        "🛒 £46.93 at Medina Food Store: You've spent £80.93 on your card today.",
        fallbackCurrency: 'GBP',
        packageName: 'co.uk.getmondo',
        appName: 'Monzo',
      );
      expect(p1.ignored, isFalse);
      expect(p1.amount?.amountMinor, 4693);
      expect(p1.amount?.currency, 'GBP');
      expect(p1.merchant, 'Medina Food Store');
      expect(p1.transactionType, 'expense');
      expect(p1.institutionName, 'Monzo');

      final p2 = parseTransactionMessage(
        "💳 £24 at www.perksatwork.com: You've spent £34 on your card today.",
        fallbackCurrency: 'GBP',
        packageName: 'co.uk.getmondo',
        appName: 'Monzo',
      );
      expect(p2.ignored, isFalse);
      expect(p2.amount?.amountMinor, 2400);
      expect(p2.merchant, 'www.perksatwork.com');
    });

    test(
      'never captures English infinitive stop-phrases like "think about"',
      () {
        final parsed = parseTransactionMessage(
          'LebaraMobile: MyLebara - Auto Renew paid £10.00 so you never have to think about topping up.',
          fallbackCurrency: 'GBP',
        );
        expect(parsed.ignored, isFalse);
        expect(parsed.amount?.amountMinor, 1000);
        expect(parsed.merchant, isNot('think about'));
        expect(parsed.merchant, 'LebaraMobile');
      },
    );

    test(
      'ignores preceding Available Balance when extracting transaction amount',
      () {
        final parsed = parseTransactionMessage(
          "Avl Bal: £1,250.00. You spent £14.50 at Sainsbury's on 04-12-2026.",
          fallbackCurrency: 'GBP',
        );
        expect(parsed.ignored, isFalse);
        expect(parsed.amount?.amountMinor, 1450);
        expect(parsed.merchant, "Sainsbury's");
      },
    );

    test(
      'detects P2P incoming "sent you" as income with sender as merchant',
      () {
        final parsed = parseTransactionMessage(
          'Monzo: Alice sent you £25.00',
          fallbackCurrency: 'GBP',
        );
        expect(parsed.ignored, isFalse);
        expect(parsed.amount?.amountMinor, 2500);
        expect(parsed.transactionType, 'income');
        expect(parsed.merchant, 'Alice');
      },
    );

    test('does not capture source bank after "from" on expense messages', () {
      final parsed = parseTransactionMessage(
        'Spent £10.00 from Monzo on 04-12-2026.',
        fallbackCurrency: 'GBP',
      );
      expect(parsed.ignored, isFalse);
      expect(parsed.transactionType, 'expense');
      expect(parsed.merchant, isNull);
    });
  });
}
