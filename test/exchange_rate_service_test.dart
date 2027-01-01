import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/data/exchange_rate_service.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

/// Scripted replacement for the HTTP layer, below Dio, so the service runs
/// its real request, decoding and ledger-write code without a network.
class _RateServer extends HttpOverrides {
  final requests = <Uri>[];
  int status = 200;
  Object? body;
  Object? connectError;

  /// Runs after the request is sent and before the response arrives.
  FutureOr<void> Function()? beforeResponse;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client implements HttpClient {
  _Client(this.server);
  final _RateServer server;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    server.requests.add(url);
    final error = server.connectError;
    if (error != null) throw error;
    return _Request(server);
  }

  @override
  set idleTimeout(Duration value) {}
  @override
  set connectionTimeout(Duration? value) {}
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers implements HttpHeaders {
  @override
  void forEach(void Function(String name, List<String> values) action) =>
      action('content-type', ['application/json']);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.server);
  final _RateServer server;

  @override
  final HttpHeaders headers = _Headers();

  @override
  Future<HttpClientResponse> close() async {
    await server.beforeResponse?.call();
    return _Response(server);
  }

  @override
  Future<HttpClientResponse> get done => Completer<HttpClientResponse>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(this.server) : super(Stream.value(_bytes(server.body)));
  final _RateServer server;

  static List<int> _bytes(Object? body) =>
      utf8.encode(body is String ? body : jsonEncode(body));

  @override
  int get statusCode => server.status;
  @override
  String get reasonPhrase => '';
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  X509Certificate? get certificate => null;
  @override
  HttpHeaders get headers => _Headers();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

LedgerState _wallet({
  String base = 'USD',
  List<String> enabled = const ['USD', 'INR', 'JPY'],
  List<ExchangeRateRecord> rates = const [],
}) {
  final sample = sampleLedgerState();
  return sample.copyWith(
    preferences: sample.preferences.copyWith(
      baseCurrency: base,
      enabledCurrencies: enabled,
    ),
    exchangeRates: rates,
  );
}

ExchangeRateRecord _rate(
  String base,
  String quote,
  double rate, {
  String? provider,
  Duration age = Duration.zero,
}) {
  final at = DateTime.now().subtract(age);
  return ExchangeRateRecord(
    base: base,
    quote: quote,
    rate: rate,
    asOfDate: at,
    updatedAt: at,
    provider: provider,
  );
}

double? _rateOf(LedgerState state, String base, String quote) => state
    .exchangeRates
    .where((rate) => rate.base == base && rate.quote == quote)
    .map((rate) => rate.rate)
    .singleOrNull;

void main() {
  late _RateServer server;
  late HttpOverrides? previous;

  setUp(() {
    previous = HttpOverrides.current;
    server = _RateServer();
    HttpOverrides.global = server;
  });
  tearDown(() => HttpOverrides.global = previous);

  Future<ProviderContainer> start(LedgerState wallet) async {
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: wallet),
    );
    addTearDown(container.dispose);
    while (container.read(ledgerProvider).accounts.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    return container;
  }

  test('a refresh stores both directions and sends no wallet data', () async {
    server.body = {
      'usd': {'inr': 80, 'jpy': 160.0, 'eur': 0.9},
    };
    final container = await start(_wallet());
    final before = container.read(ledgerProvider);

    await container.read(exchangeRateServiceProvider).refreshRates();

    final after = container.read(ledgerProvider);
    expect(_rateOf(after, 'INR', 'USD'), closeTo(1 / 80, 1e-12));
    expect(_rateOf(after, 'USD', 'INR'), 80);
    expect(_rateOf(after, 'JPY', 'USD'), closeTo(1 / 160, 1e-12));
    expect(
      after.exchangeRates.any((rate) => rate.base == 'EUR'),
      isFalse,
      reason: 'EUR is not enabled in this wallet',
    );
    expect(after.transactions, before.transactions);
    expect(after.accounts, before.accounts);

    final url = server.requests.single;
    expect(url.scheme, 'https');
    expect(url.query, isEmpty);
    expect(url.pathSegments.last, 'usd.json');
  });

  test('a rate typed by the user survives a refresh', () async {
    server.body = {
      'usd': {'inr': 80, 'jpy': 160},
    };
    final container = await start(
      _wallet(rates: [_rate('INR', 'USD', 0.05), _rate('USD', 'INR', 20)]),
    );

    await container.read(exchangeRateServiceProvider).refreshRates();

    final after = container.read(ledgerProvider);
    expect(_rateOf(after, 'INR', 'USD'), 0.05);
    expect(_rateOf(after, 'USD', 'INR'), 20);
    expect(_rateOf(after, 'USD', 'JPY'), 160);
  });

  test(
    'a rate the user types during the download is not overwritten',
    () async {
      server.body = {
        'usd': {'inr': 80, 'jpy': 160},
      };
      final container = await start(_wallet());
      server.beforeResponse = () => container
          .read(ledgerProvider.notifier)
          .setExchangeRatesDirectly([_rate('INR', 'USD', 0.05)]);

      await container.read(exchangeRateServiceProvider).refreshRates();

      expect(_rateOf(container.read(ledgerProvider), 'INR', 'USD'), 0.05);
    },
  );

  test('unusable values are ignored and the good ones are kept', () async {
    final container = await start(
      _wallet(
        enabled: ['USD', 'INR', 'JPY', 'EUR', 'GBP', 'AED'],
        rates: [_rate('EUR', 'USD', 1.1, provider: 'fawazahmed0')],
      ),
    );
    server.body = {
      'usd': {'inr': 0, 'jpy': -3, 'eur': '0.9', 'gbp': null, 'aed': 3.67},
    };

    await container.read(exchangeRateServiceProvider).refreshRates();

    final after = container.read(ledgerProvider);
    expect(_rateOf(after, 'AED', 'USD'), closeTo(1 / 3.67, 1e-12));
    expect(_rateOf(after, 'EUR', 'USD'), 1.1, reason: 'old rate must survive');
    for (final currency in ['INR', 'JPY', 'GBP']) {
      expect(_rateOf(after, currency, 'USD'), isNull, reason: currency);
    }
  });

  final failures = <String, void Function()>{
    'server error': () {
      server.status = 500;
      server.body = {'usd': <String, Object>{}};
    },
    'page that is not JSON': () => server.body = '<html>blocked</html>',
    'JSON for another currency': () => server.body = {
      'eur': {'inr': 90},
    },
    'rates that are not a map': () => server.body = {
      'usd': [1, 2],
    },
    'no connection': () =>
        server.connectError = const SocketException('offline'),
  };
  for (final MapEntry(key: name, value: arrange) in failures.entries) {
    test('$name: reported to the caller and no rate changes', () async {
      final container = await start(
        _wallet(
          rates: [
            _rate(
              'INR',
              'USD',
              0.0125,
              provider: 'fawazahmed0',
              age: const Duration(days: 2),
            ),
          ],
        ),
      );
      final before = container.read(ledgerProvider);
      arrange();
      final service = container.read(exchangeRateServiceProvider);

      await expectLater(service.refreshRates(), throwsA(anything));
      expect(
        container.read(ledgerProvider).exchangeRates,
        before.exchangeRates,
      );

      await service.refreshRatesIfStale();
      expect(server.requests, hasLength(2), reason: 'background retry ran');
      expect(
        container.read(ledgerProvider).exchangeRates,
        before.exchangeRates,
      );
    });
  }

  test('a response for the old base currency is thrown away', () async {
    server.body = {
      'usd': {'inr': 80, 'jpy': 160},
    };
    final container = await start(_wallet());
    server.beforeResponse = () => container
        .read(ledgerProvider.notifier)
        .updatePreferencesWith((live) => live.copyWith(baseCurrency: 'INR'));

    await container.read(exchangeRateServiceProvider).refreshRates();

    expect(container.read(ledgerProvider).preferences.baseCurrency, 'INR');
    expect(container.read(ledgerProvider).exchangeRates, isEmpty);
  });

  test('a response that arrives after the wallet changed owner is thrown '
      'away', () async {
    server.body = {
      'usd': {'inr': 80, 'jpy': 160},
    };
    final container = await start(_wallet().copyWith(userId: 'local-user'));
    server.beforeResponse = () => container
        .read(ledgerProvider.notifier)
        .adoptLocalWalletForOwner(
          const LedgerUserIdentity(userId: 'ana'),
          allowUnclaimedLocal: true,
        );

    await container.read(exchangeRateServiceProvider).refreshRates();

    expect(container.read(ledgerProvider).userId, 'ana');
    expect(container.read(ledgerProvider).exchangeRates, isEmpty);
  });

  group('automatic refresh', () {
    Future<int> requestsFor(List<ExchangeRateRecord> rates) async {
      server.body = {
        'usd': {'inr': 80},
      };
      final container = await start(
        _wallet(enabled: ['USD', 'INR'], rates: rates),
      );
      await container.read(exchangeRateServiceProvider).refreshRatesIfStale();
      return server.requests.length;
    }

    test('skips recent downloads', () async {
      expect(
        await requestsFor([
          _rate(
            'INR',
            'USD',
            0.0125,
            provider: 'fawazahmed0',
            age: const Duration(minutes: 50),
          ),
        ]),
        0,
      );
    });

    test('runs once downloads are older than an hour', () async {
      expect(
        await requestsFor([
          _rate(
            'INR',
            'USD',
            0.0125,
            provider: 'fawazahmed0',
            age: const Duration(minutes: 70),
          ),
        ]),
        1,
      );
    });

    test('runs when an enabled currency has no rate', () async {
      expect(await requestsFor(const []), 1);
    });

    test('does not run for old rates typed by the user', () async {
      expect(
        await requestsFor([
          _rate('INR', 'USD', 0.0125, age: const Duration(days: 400)),
        ]),
        0,
      );
    });
  });
}
