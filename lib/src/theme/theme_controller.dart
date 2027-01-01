import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/tokens.dart';

export 'appearance_preset.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider must be overridden');
});

final themeControllerProvider =
    StateNotifierProvider<ThemeController, AppThemeState>((ref) {
      SharedPreferences? prefs;
      try {
        prefs = ref.watch(sharedPreferencesProvider);
      } catch (_) {
        // Fallback for widget tests where sharedPreferencesProvider is not overridden
      }
      return ThemeController(prefs);
    });

enum AppThemePreference { system, light, amoled }

class AppThemeState {
  const AppThemeState({
    this.preference = AppThemePreference.amoled,
    this.useSystemColor = true,
    this.customAccentColor,
    this.colorIntensity = 1.0,
    this.reduceEffects = false,
    this.isLoaded = false,
  });

  final AppThemePreference preference;
  final bool useSystemColor;
  final Color? customAccentColor;
  final double colorIntensity;

  /// Device-only switch for calm, nearly opaque glass without refraction.
  final bool reduceEffects;
  final bool isLoaded;

  ThemeMode get themeMode => switch (preference) {
    AppThemePreference.light => ThemeMode.light,
    AppThemePreference.amoled => ThemeMode.dark,
    AppThemePreference.system => ThemeMode.system,
  };

  Color get effectiveAccentColor => customAccentColor ?? AppColors.primary;

  AppThemeState copyWith({
    AppThemePreference? preference,
    bool? useSystemColor,
    Color? customAccentColor,
    bool clearCustomAccentColor = false,
    double? colorIntensity,
    bool? reduceEffects,
    bool? isLoaded,
  }) {
    return AppThemeState(
      preference: preference ?? this.preference,
      useSystemColor: useSystemColor ?? this.useSystemColor,
      customAccentColor: clearCustomAccentColor
          ? null
          : (customAccentColor ?? this.customAccentColor),
      colorIntensity: colorIntensity ?? this.colorIntensity,
      reduceEffects: reduceEffects ?? this.reduceEffects,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

class ThemeController extends StateNotifier<AppThemeState> {
  ThemeController([this._preferences]) : super(const AppThemeState()) {
    _load();
  }

  final SharedPreferences? _preferences;

  static const _storageKey = 'one_wallet_flutter.theme.preference.v1';
  static const _useSystemColorKey =
      'one_wallet_flutter.theme.use_system_color.v1';
  static const _accentColorKey = 'one_wallet_flutter.theme.accent_color.v1';
  static const _colorIntensityKey =
      'one_wallet_flutter.theme.color_intensity.v1';
  static const _reduceEffectsKey = 'one_wallet_flutter.theme.reduce_effects.v1';

  Future<bool> _put(SharedPreferences prefs, String key, Object? value) {
    return switch (value) {
      null => prefs.remove(key),
      final bool v => prefs.setBool(key, v),
      final int v => prefs.setInt(key, v),
      final double v => prefs.setDouble(key, v),
      final String v => prefs.setString(key, v),
      _ => throw ArgumentError.value(value, key, 'Unsupported theme value'),
    };
  }

  /// Saves every entry of [values] (null removes the key) as one change:
  /// when a write fails, the keys already written get their old values back
  /// so a restart never shows half of the change.
  Future<void> _persist(Map<String, Object?> values) async {
    final prefs = _preferences;
    if (prefs == null) return;
    final before = {for (final key in values.keys) key: prefs.get(key)};
    final written = <String>[];
    try {
      for (final entry in values.entries) {
        written.add(entry.key);
        if (!await _put(prefs, entry.key, entry.value)) {
          throw StateError(
            'Failed to persist theme preference "${entry.key}".',
          );
        }
      }
    } catch (_) {
      for (final key in written.reversed) {
        try {
          await _put(prefs, key, before[key]);
        } catch (error) {
          debugPrint('ThemeController could not restore $key: $error');
        }
      }
      rethrow;
    }
  }

  /// Applies [next] at once and persists [values]. On failure each field it
  /// changed goes back, unless a newer call has changed that field since.
  Future<void> _update(
    String name,
    AppThemeState next,
    Map<String, Object?> values,
  ) async {
    final previous = state;
    state = next;
    try {
      await _persist(values);
    } catch (error) {
      T pick<T>(T Function(AppThemeState) field) =>
          field(state) == field(next) && field(previous) != field(next)
          ? field(previous)
          : field(state);
      state = AppThemeState(
        preference: pick((s) => s.preference),
        useSystemColor: pick((s) => s.useSystemColor),
        customAccentColor: pick((s) => s.customAccentColor),
        colorIntensity: pick((s) => s.colorIntensity),
        reduceEffects: pick((s) => s.reduceEffects),
        isLoaded: state.isLoaded,
      );
      debugPrint('ThemeController.$name failed to persist: $error');
      rethrow;
    }
  }

  Future<void> setPreference(AppThemePreference preference) => _update(
    'setPreference',
    state.copyWith(preference: preference, isLoaded: true),
    {_storageKey: preference.name},
  );

  Future<void> setUseSystemColor(bool useSystemColor) => _update(
    'setUseSystemColor',
    state.copyWith(useSystemColor: useSystemColor, isLoaded: true),
    {_useSystemColorKey: useSystemColor},
  );

  Future<void> setCustomAccentColor(Color color) => _update(
    'setCustomAccentColor',
    state.copyWith(
      customAccentColor: color,
      useSystemColor: false,
      isLoaded: true,
    ),
    {_accentColorKey: color.toARGB32(), _useSystemColorKey: false},
  );

  Future<void> setColorIntensity(double intensity, {bool persist = true}) {
    final clamped = intensity.clamp(0.2, 1.8).toDouble();
    final next = state.copyWith(colorIntensity: clamped, isLoaded: true);
    if (!persist) {
      state = next;
      return Future.value();
    }
    return _update('setColorIntensity', next, {_colorIntensityKey: clamped});
  }

  Future<void> setReduceEffects(bool reduceEffects) => _update(
    'setReduceEffects',
    state.copyWith(reduceEffects: reduceEffects, isLoaded: true),
    {_reduceEffectsKey: reduceEffects},
  );

  Future<void> resetColorsToDefaults() => _update(
    'resetColorsToDefaults',
    state.copyWith(
      useSystemColor: true,
      clearCustomAccentColor: true,
      colorIntensity: 1.0,
      isLoaded: true,
    ),
    {_useSystemColorKey: true, _accentColorKey: null, _colorIntensityKey: 1.0},
  );

  Future<void> resetToDefaults() =>
      _update('resetToDefaults', const AppThemeState(isLoaded: true), {
        _storageKey: AppThemePreference.amoled.name,
        _useSystemColorKey: true,
        _accentColorKey: null,
        _colorIntensityKey: 1.0,
        _reduceEffectsKey: false,
      });

  void _load() {
    final prefs = _preferences;
    if (prefs == null) {
      state = const AppThemeState(isLoaded: true);
      return;
    }
    // Each key is read on its own so one malformed value only falls back
    // to its own default instead of resetting every theme setting.
    T? read<T>(String key, T? Function() getter) {
      try {
        return getter();
      } catch (error) {
        debugPrint('ThemeController._load ignored malformed $key: $error');
        return null;
      }
    }

    final raw = read(_storageKey, () => prefs.getString(_storageKey));
    final mappedRaw = raw == 'dark' ? 'amoled' : raw;
    final preference = AppThemePreference.values.firstWhere(
      (item) => item.name == mappedRaw,
      orElse: () => AppThemePreference.amoled,
    );
    final accentValue = read(
      _accentColorKey,
      () => prefs.getInt(_accentColorKey),
    );
    final intensity = read(
      _colorIntensityKey,
      () => prefs.getDouble(_colorIntensityKey),
    );

    state = AppThemeState(
      preference: preference,
      useSystemColor:
          read(_useSystemColorKey, () => prefs.getBool(_useSystemColorKey)) ??
          true,
      // Stored accents are always opaque; a zero alpha would hide the accent.
      customAccentColor: accentValue != null
          ? Color(accentValue).withValues(alpha: 1.0)
          : null,
      colorIntensity: intensity == null || !intensity.isFinite
          ? 1.0
          : intensity.clamp(0.2, 1.8).toDouble(),
      reduceEffects:
          read(_reduceEffectsKey, () => prefs.getBool(_reduceEffectsKey)) ??
          false,
      isLoaded: true,
    );
  }
}
