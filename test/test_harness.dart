import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/startup/startup_state.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';

import 'fixtures/sample_ledger.dart';

List<Override> authenticatedSampleOverrides({
  LedgerState? ledger,
  SharedPreferences? prefs,
}) {
  return [
    startupStateProvider.overrideWithValue(
      const StartupState.ready(destination: StartupDestination.home),
    ),
    ledgerRepositoryProvider.overrideWithValue(
      StaticLedgerRepository(ledger ?? sampleLedgerState()),
    ),
    if (prefs != null) sharedPreferencesProvider.overrideWithValue(prefs),
  ];
}

class StaticLedgerRepository extends LedgerRepository {
  StaticLedgerRepository(this._seed);

  final LedgerState _seed;
  LedgerState? _saved;

  @override
  Future<LedgerState?> load() async => _saved ?? _seed;

  @override
  Future<void> save(LedgerState state) async {
    _saved = state;
  }

  @override
  Future<void> clear() async {
    _saved = null;
  }
}

Future<void>? _interFontLoadFuture;

/// Loads bundled Inter font weights once per test isolate and lets the engine
/// deliver any asynchronous `fontsChange` platform message before any
/// `testWidgets` callback mounts a widget tree.
Future<void> ensureInterFontLoadedForTests() {
  return _interFontLoadFuture ??= () async {
    final font = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await font.load();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }();
}
