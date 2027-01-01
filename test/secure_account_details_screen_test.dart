import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/accounts/account_editor_screen.dart';
import 'package:one_wallet_flutter/src/features/accounts/secure_account_details_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';
import 'package:one_wallet_flutter/src/widgets/credit_card_view.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

const _localAuth = MethodChannel('plugins.flutter.io/local_auth');
const _cardNumber = '4000123412341234';
const _accountId = 'acc-card';

class _BrokenStorage extends TestFlutterSecureStoragePlatform {
  _BrokenStorage() : super({});

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => throw PlatformException(code: 'keystore');
}

/// Scripted answer from the fingerprint / PIN prompt.
enum _Prompt { accept, cancel, fail }

void main() {
  late _Prompt prompt;
  late int prompts;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SecureKeyStore.clearMemoryCache();
    prompt = _Prompt.accept;
    prompts = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_localAuth, (call) async {
          if (call.method != 'authenticate') return null;
          prompts++;
          return switch (prompt) {
            _Prompt.accept => true,
            _Prompt.cancel => false,
            _Prompt.fail => throw PlatformException(code: 'LockedOut'),
          };
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_localAuth, null);
  });

  Future<LedgerState> wallet({
    Map<String, String> secrets = const {'number': _cardNumber},
  }) async {
    final sample = sampleLedgerState();
    final encrypted = <String, String>{
      for (final MapEntry(:key, :value) in secrets.entries)
        key: await SecureKeyStore.encrypt(
          value,
          userId: sample.userId,
          context: SecureKeyStore.fieldContext(_accountId, key),
        ),
    };
    return sample.copyWith(
      accounts: [
        for (final account in sample.accounts)
          account.id == _accountId
              ? account.copyWith(
                  encryptedDetails: encrypted,
                  cardLast4: '1234',
                  creditLimit: const Money(
                    amountMinor: 500000,
                    currency: 'USD',
                  ),
                  statementDay: 5,
                  dueDay: 20,
                )
              : account,
      ],
    );
  }

  Account card(ProviderContainer container) => container
      .read(ledgerProvider)
      .accounts
      .firstWhere((account) => account.id == _accountId);

  Future<String> decrypt(ProviderContainer container, String field) =>
      SecureKeyStore.decrypt(
        card(container).encryptedDetails![field]!,
        userId: container.read(ledgerProvider).userId,
        context: SecureKeyStore.fieldContext(_accountId, field),
      );

  /// Encryption runs on real isolates, so widget time alone never finishes it.
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    for (var turn = 0; turn < 200; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (until != null && until()) return;
      if (until == null && turn > 15) return;
    }
    fail('The secure details screen did not reach the expected state.');
  }

  Future<ProviderContainer> open(
    WidgetTester tester,
    LedgerState ledger,
  ) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: ledger),
    );
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      while (container.read(ledgerProvider).accounts.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          theme: AppTheme.light(),
          home: const Scaffold(body: Text('previous page')),
        ),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const SecureAccountDetailsScreen(accountId: _accountId),
      ),
    );
    await settle(tester);
    return container;
  }

  Finder field(String label) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );
  String textIn(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!.text;
  bool closed() => find.byType(SecureAccountDetailsScreen).evaluate().isEmpty;

  void expectNothingRevealed() {
    expect(find.text('Authentication required'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(HeaderSaveAction), findsNothing);
    expect(find.textContaining(_cardNumber), findsNothing);
    expect(find.textContaining('1234'), findsNothing);
  }

  /// SecureKeyStore queues its work on static futures. A future made in one
  /// widget test belongs to that test's fake clock and would block the next
  /// test forever, so each test hands the queue back to the real event loop.
  void secureTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        try {
          await body(tester);
        } finally {
          FlutterSecureStorage.setMockInitialValues({});
          SecureKeyStore.clearMemoryCache();
          var released = false;
          await tester.runAsync(() async {
            unawaited(
              SecureKeyStore.encrypt('release').then((_) => released = true),
            );
          });
          await settle(tester, until: () => released);
        }
      });

  for (final refused in [_Prompt.cancel, _Prompt.fail]) {
    secureTest('a prompt that ends in ${refused.name} reveals nothing, and '
        'Unlock asks again', (tester) async {
      prompt = refused;
      final ledger = (await tester.runAsync(wallet))!;
      await open(tester, ledger);

      expect(prompts, 1);
      expectNothingRevealed();

      prompt = _Prompt.accept;
      await tester.tap(find.text('Unlock'));
      await settle(
        tester,
        until: () => field('Card Number').evaluate().isNotEmpty,
      );
      await settle(tester);
      expect(prompts, 2);
      expect(textIn(tester, 'Card Number'), _cardNumber);
    });
  }

  secureTest('saving encrypts the change and leaves the rest of the account '
      'alone', (tester) async {
    final ledger = (await tester.runAsync(
      () => wallet(
        secrets: const {
          'number': _cardNumber,
          'expiry': '09/30',
          'Branch': 'High Street',
        },
      ),
    ))!;
    final container = await open(tester, ledger);
    final before = card(container);

    await tester.enterText(field('Card Number'), '5555444433332222');
    await tester.enterText(field('CVV'), '987');
    expect(tester.widget<TextField>(field('CVV')).obscureText, isTrue);
    await tester.tap(find.byType(HeaderSaveAction));
    await settle(tester, until: closed);

    final after = card(container);
    expect(after.cardLast4, '2222');
    final saved = <String, String>{};
    for (final field in ['number', 'ccv', 'expiry', 'Branch']) {
      unawaited(
        decrypt(container, field).then((value) => saved[field] = value),
      );
    }
    await settle(tester, until: () => saved.length == 4);
    expect(saved, {
      'number': '5555444433332222',
      'ccv': '987',
      'expiry': '09/30',
      'Branch': 'High Street',
    });
    final stored = after.encryptedDetails!.values.join('\n');
    for (final secret in ['5555444433332222', '987', '09/30', 'High Street']) {
      expect(stored, isNot(contains(secret)));
    }

    expect(after.name, before.name);
    expect(after.currency, before.currency);
    expect(after.openingBalance, before.openingBalance);
    expect(after.creditLimit, before.creditLimit);
    expect(after.statementDay, before.statementDay);
    expect(after.dueDay, before.dueDay);
    expect(after.includeInNetWorth, before.includeInNetWorth);
    expect(after.isArchived, isFalse);
  });

  secureTest('a value that cannot be decrypted is never overwritten by Save', (
    tester,
  ) async {
    final ledger = (await tester.runAsync(wallet))!;
    // The key is gone, as after restoring a phone without its secure storage.
    FlutterSecureStorage.setMockInitialValues({});
    SecureKeyStore.clearMemoryCache();
    final container = await open(tester, ledger);
    final before = card(container).encryptedDetails;
    expect(textIn(tester, 'Card Number'), isEmpty);
    expect(
      find.byKey(const ValueKey('unreadable-secure-details')),
      findsOneWidget,
    );
    expect(find.textContaining('another device or before a'), findsOneWidget);

    await tester.enterText(field('CVV'), '987');
    await tester.tap(find.byType(HeaderSaveAction));
    await settle(tester);
    expect(find.text('Replace unreadable details?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);

    expect(closed(), isFalse);
    expect(card(container).encryptedDetails, before);
  });

  secureTest('unreadable details can be replaced after confirming', (
    tester,
  ) async {
    final ledger = (await tester.runAsync(wallet))!;
    FlutterSecureStorage.setMockInitialValues({});
    SecureKeyStore.clearMemoryCache();
    final container = await open(tester, ledger);

    await tester.enterText(field('Card Number'), '5555444433332222');
    await tester.tap(find.byType(HeaderSaveAction));
    await settle(tester);
    await tester.tap(
      find.byKey(const ValueKey('confirm-replace-unreadable-details')),
    );
    await settle(tester, until: closed);

    expect(card(container).encryptedDetails!.keys, ['number']);
    expect(card(container).cardLast4, '2222');
    String? number;
    unawaited(decrypt(container, 'number').then((value) => number = value));
    await settle(tester, until: () => number != null);
    expect(number, '5555444433332222');
  });

  secureTest('Remove unreadable details keeps the readable ones', (
    tester,
  ) async {
    final base = (await tester.runAsync(wallet))!;
    final foreign = (await tester.runAsync(
      () => SecureKeyStore.encrypt(
        'High Street',
        userId: base.userId,
        context: SecureKeyStore.fieldContext('another-account', 'Branch'),
      ),
    ))!;
    final ledger = base.copyWith(
      accounts: [
        for (final account in base.accounts)
          account.id == _accountId
              ? account.copyWith(
                  encryptedDetails: {
                    ...account.encryptedDetails!,
                    'Branch': foreign,
                    'lastStatementAmountMinor': '12500',
                  },
                )
              : account,
      ],
    );
    final container = await open(tester, ledger);
    expect(textIn(tester, 'Card Number'), _cardNumber);
    final stored = card(container).encryptedDetails!;

    await tester.tap(find.text('Remove unreadable details'));
    await settle(tester);
    await tester.tap(
      find.byKey(const ValueKey('confirm-remove-unreadable-details')),
    );
    await settle(tester);

    expect(card(container).encryptedDetails, {
      'number': stored['number'],
      'lastStatementAmountMinor': '12500',
    });
    expect(
      find.byKey(const ValueKey('unreadable-secure-details')),
      findsNothing,
    );
  });

  secureTest('copied secrets come from the field without spaces', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final ledger = (await tester.runAsync(
      () => wallet(secrets: const {'number': '4000 1234 1234 1234'}),
    ))!;
    await open(tester, ledger);

    await tester.tap(find.byTooltip('Copy Card Number'));
    await settle(tester);

    expect(copied, _cardNumber);
    await tester.pump(const Duration(minutes: 2));
  });

  secureTest('closing the account keeps its history and its secrets', (
    tester,
  ) async {
    final ledger = (await tester.runAsync(wallet))!;
    final container = await open(tester, ledger);
    final before = card(container);
    final transactions = container.read(ledgerProvider).transactions;

    await tester.tap(find.text('Close Account'));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(card(container).isArchived, isFalse);

    await tester.tap(find.text('Close Account'));
    await settle(tester);
    await tester.tap(find.text('Close Account').last);
    await settle(tester, until: closed);

    final after = card(container);
    expect(after.isArchived, isTrue);
    expect(after.encryptedDetails, before.encryptedDetails);
    expect(after.openingBalance, before.openingBalance);
    expect(container.read(ledgerProvider).transactions, transactions);
  });

  secureTest('erasing every secret and saving removes it', (tester) async {
    final ledger = (await tester.runAsync(wallet))!;
    final container = await open(tester, ledger);

    await tester.enterText(field('Card Number'), '');
    await tester.tap(find.byType(HeaderSaveAction));
    await settle(tester, until: closed);

    expect(card(container).encryptedDetails ?? const {}, isEmpty);
  });

  secureTest('a failed save keeps what was typed', (tester) async {
    final ledger = (await tester.runAsync(wallet))!;
    await open(tester, ledger);
    FlutterSecureStoragePlatform.instance = _BrokenStorage();
    SecureKeyStore.clearMemoryCache();

    await tester.enterText(field('CVV'), '987');
    await tester.tap(find.byType(HeaderSaveAction));
    await settle(tester);

    expect(closed(), isFalse, reason: 'the typed details must stay on screen');
    expect(textIn(tester, 'CVV'), '987');
    expect(
      find.byType(SnackBar).evaluate().length +
          find.byType(AlertDialog).evaluate().length,
      1,
    );
    expect(find.text('Secure details not saved'), findsOneWidget);
  });

  /// The account page with its real route to the secure details.
  Future<ProviderContainer> openAccount(
    WidgetTester tester,
    LedgerState ledger,
  ) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: ledger),
    );
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      while (container.read(ledgerProvider).accounts.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => context.push('/account/$_accountId'),
              child: const Text('open account'),
            ),
          ),
        ),
        GoRoute(
          path: '/account/:id',
          builder: (_, state) =>
              AccountEditorScreen(accountId: state.pathParameters['id']),
          routes: [
            GoRoute(
              path: 'secure',
              builder: (_, state) => SecureAccountDetailsScreen(
                accountId: state.pathParameters['id']!,
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open account'));
    await settle(tester);
    return container;
  }

  final cardFace = find.byType(CreditCardView);
  bool onCard(String text) => find
      .descendant(of: cardFace, matching: find.text(text))
      .evaluate()
      .isNotEmpty;
  bool cardShown() => onCard('4000 1234 1234 1234');
  void expectCardHidden() {
    expect(onCard('**** **** **** 1234'), isTrue);
    expect(onCard('7788'), isFalse, reason: 'a custom secret is still shown');
  }

  Future<void> tapCard(WidgetTester tester) => tester.tap(cardFace);
  Future<void> openSecureDetails(WidgetTester tester) async {
    await tester.tap(find.text('Secure details'));
    await settle(tester);
  }

  Future<LedgerState> walletWithPin() =>
      wallet(secrets: const {'number': _cardNumber, 'PIN': '7788'});

  secureTest('unlocking the card also opens Secure details, and saving there '
      'refreshes the card, with one prompt', (tester) async {
    await openAccount(tester, (await tester.runAsync(walletWithPin))!);
    expectCardHidden();

    await tapCard(tester);
    await settle(tester, until: cardShown);
    expect(onCard('7788'), isTrue);
    expect(prompts, 1);

    await openSecureDetails(tester);
    expect(prompts, 1, reason: 'the card was already unlocked');
    expect(textIn(tester, 'Card Number'), _cardNumber);

    await tester.enterText(field('Card Number'), '5555444433332222');
    await tester.tap(find.byType(HeaderSaveAction));
    await settle(tester, until: () => onCard('5555 4444 3333 2222'));
    expect(prompts, 1);
  });

  secureTest('Secure details asks once when the card is still locked, and '
      'leaves it locked', (tester) async {
    await openAccount(tester, (await tester.runAsync(walletWithPin))!);

    await openSecureDetails(tester);
    expect(prompts, 1);
    expect(textIn(tester, 'Card Number'), _cardNumber);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    expectCardHidden();
    await tapCard(tester);
    await settle(tester, until: cardShown);
    expect(prompts, 2);
  });

  for (final refused in [_Prompt.cancel, _Prompt.fail]) {
    secureTest('a card prompt that ends in ${refused.name} unlocks neither '
        'the card nor Secure details', (tester) async {
      prompt = refused;
      await openAccount(tester, (await tester.runAsync(walletWithPin))!);

      await tapCard(tester);
      await settle(tester);
      if (refused == _Prompt.fail) {
        await tester.tap(find.text('OK'));
        await settle(tester);
      }
      expectCardHidden();

      await openSecureDetails(tester);
      expect(prompts, 2);
      expect(find.byType(TextField).evaluate(), isNotEmpty);
      expect(field('Card Number'), findsNothing);
    });
  }

  final relocks = <String, Future<void> Function(WidgetTester)>{
    'hiding the card': tapCard,
    'sending the app to the background': (tester) async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    },
    'leaving the account page': (tester) async {
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
      await settle(tester);
      await tester.tap(find.text('open account'));
    },
  };
  for (final MapEntry(key: name, value: relock) in relocks.entries) {
    secureTest('$name ends the unlock', (tester) async {
      await openAccount(tester, (await tester.runAsync(walletWithPin))!);
      await tapCard(tester);
      await settle(tester, until: cardShown);

      await relock(tester);
      await settle(tester);
      expectCardHidden();

      prompt = _Prompt.cancel;
      await openSecureDetails(tester);
      expect(prompts, 2);
      expect(field('Card Number'), findsNothing);
    });
  }

  secureTest('a second tap while the prompt is open does not ask twice', (
    tester,
  ) async {
    await openAccount(tester, (await tester.runAsync(walletWithPin))!);

    await tapCard(tester);
    await tapCard(tester);
    await settle(tester, until: cardShown);

    expect(prompts, 1);
  });
}
