import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';

/// Glass optics are synced from the cloud, so they are untrusted input.
/// A bad value must never stop the ledger from loading, reach `toInt()` in the
/// optics screens, or make `jsonEncode` throw on the next save.
void main() {
  const flatRanges = <String, GlassOpticRange>{
    'glassBlurLevel': GlassOpticRanges.blur,
    'glassBackgroundOpacity': GlassOpticRanges.backgroundOpacity,
    'glassRefractionLevel': GlassOpticRanges.refractionLevel,
    'glassSpecularOpacity': GlassOpticRanges.specularOpacity,
    'glassSpecularSaturation': GlassOpticRanges.specularSaturation,
    'glassProgressiveBlurStrength': GlassOpticRanges.progressiveBlurStrength,
    'glassInteractionStrength': GlassOpticRanges.interactionStrength,
  };

  void expectInRange(double value, GlassOpticRange range, String reason) {
    expect(value.isFinite, isTrue, reason: '$reason is not finite: $value');
    expect(value, inInclusiveRange(range.min, range.max), reason: reason);
  }

  void expectSaneOptics(LedgerPreferences prefs, String label) {
    for (final entry in {
      'glassBlurLevel': prefs.glassBlurLevel,
      'glassBackgroundOpacity': prefs.glassBackgroundOpacity,
      'glassRefractionLevel': prefs.glassRefractionLevel,
      'glassSpecularOpacity': prefs.glassSpecularOpacity,
      'glassSpecularSaturation': prefs.glassSpecularSaturation,
      'glassProgressiveBlurStrength': prefs.glassProgressiveBlurStrength,
      'glassInteractionStrength': prefs.glassInteractionStrength,
    }.entries) {
      expectInRange(entry.value, flatRanges[entry.key]!, '$label ${entry.key}');
    }
    for (final target in GlassComponentTarget.values) {
      final optics = prefs.opticsFor(target);
      final where = '$label ${target.name}';
      expectInRange(optics.blur, GlassOpticRanges.blur, '$where blur');
      expectInRange(
        optics.backgroundOpacity,
        GlassOpticRanges.backgroundOpacity,
        '$where backgroundOpacity',
      );
      expectInRange(
        optics.refractionLevel,
        GlassOpticRanges.refractionLevel,
        '$where refractionLevel',
      );
      expectInRange(
        optics.specularOpacity,
        GlassOpticRanges.specularOpacity,
        '$where specularOpacity',
      );
      // The optics screens format these with toInt()/round().
      expect((optics.backgroundOpacity * 100).toInt(), isA<int>());
      expect((optics.specularOpacity * 100).round(), isA<int>());
    }
  }

  Map<String, Object?> pollutedPreferences(Object? bad) => {
    'baseCurrency': 'USD',
    'glassFinish': bad,
    'glassIntensity': bad,
    for (final key in flatRanges.keys) key: bad,
    'glassComponentOptics': {
      for (final target in GlassComponentTarget.values)
        target.name: {
          'finish': bad,
          'blur': bad,
          'backgroundOpacity': bad,
          'refractionLevel': bad,
          'specularOpacity': bad,
        },
    },
  };

  group('cloud preferences map (preferencesFromJson)', () {
    for (final bad in <Object?>[
      double.nan,
      double.infinity,
      double.negativeInfinity,
      'not-a-number',
      null,
      1e9,
      -1e9,
      true,
      const <Object?>[],
    ]) {
      test('optics value $bad decodes finite, in range and re-encodes', () {
        final prefs = preferencesFromJson(pollutedPreferences(bad));
        expect(prefs.baseCurrency, 'USD');
        expectSaneOptics(prefs, '$bad');
        expect(() => jsonEncode(preferencesToJson(prefs)), returnsNormally);
      });
    }
  });

  group('ledger JSON text (decodeLedgerState)', () {
    // 1e400 is valid JSON that dart:convert decodes as Infinity.
    for (final token in [
      '1e400',
      '-1e400',
      '"oops"',
      'null',
      '1e9',
      '-1e9',
      'true',
      '{}',
    ]) {
      test('optics token $token keeps the ledger loadable', () {
        final source = jsonEncode({
          'version': currentLedgerStateVersion,
          'accounts': <Object?>[],
          'categories': <Object?>[],
          'transactions': <Object?>[],
          'preferences': pollutedPreferences('__BAD__'),
        }).replaceAll('"__BAD__"', token);

        final decoded = decodeLedgerState(source);
        expectSaneOptics(decoded.preferences, token);

        final reencoded = encodeLedgerState(decoded);
        final again = decodeLedgerState(reencoded);
        expectSaneOptics(again.preferences, '$token (round trip)');
        expect(
          again.preferences.opticsFor(GlassComponentTarget.dropdownMenu),
          decoded.preferences.opticsFor(GlassComponentTarget.dropdownMenu),
        );
      });
    }

    test('in-range optics survive decoding unchanged', () {
      final source = jsonEncode({
        'version': currentLedgerStateVersion,
        'accounts': <Object?>[],
        'categories': <Object?>[],
        'transactions': <Object?>[],
        'preferences': {
          'glassBlurLevel': 22.5,
          'glassComponentOptics': {
            'fab': {
              'finish': 'clear',
              'blur': 3,
              'backgroundOpacity': '0.4',
              'refractionLevel': 2.0,
              'specularOpacity': 0,
            },
          },
        },
      });
      final prefs = decodeLedgerState(source).preferences;
      expect(prefs.glassBlurLevel, 22.5);
      expect(
        prefs.opticsFor(GlassComponentTarget.fab),
        const GlassComponentOptics(
          finish: AppGlassFinish.clear,
          blur: 3,
          backgroundOpacity: 0.4,
          refractionLevel: 2.0,
          specularOpacity: 0,
        ),
      );
    });
  });

  test('resolveGlassFinish clamps optics before building the finish', () {
    for (final bad in [double.nan, double.infinity, -1e9, 1e9]) {
      for (final isDark in [false, true]) {
        final finish = resolveGlassFinish(
          GlassComponentOptics(
            finish: AppGlassFinish.regular,
            blur: bad,
            backgroundOpacity: bad,
            refractionLevel: bad,
            specularOpacity: bad,
          ),
          isDark: isDark,
        );
        expect(finish.blurSigmaLogical, inInclusiveRange(0.0, 35.0));
        expect(finish.optics.strength.isFinite, isTrue);
        expect(finish.optics.thickness.isFinite, isTrue);
        expect(finish.tint.a.isFinite, isTrue);
        expect(finish.rim.a.isFinite, isTrue);
      }
    }
  });

  test('stored refraction never exceeds what the renderer can show', () {
    // The glass renderers stop responding above 2.0, so a synced 2.4 must
    // decode to the same top-of-range value the Lens slider can reach.
    final prefs = preferencesFromJson({
      'glassRefractionLevel': 2.4,
      'glassComponentOptics': {
        'general': {'refractionLevel': 2.4},
      },
    });
    expect(prefs.glassRefractionLevel, 2.0);
    expect(
      GlassComponentOptics.fromJson(
        const {'refractionLevel': 2.4},
        fallback: prefs.opticsFor(GlassComponentTarget.general),
      ).refractionLevel,
      2.0,
    );
  });
}
