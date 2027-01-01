# `lib/src/theme/` — Theme Controller & Material 3 Styling

## 🎯 Role & Overview
Controls application styling, dark/light/system theme modes, custom accent colors, high-contrast surfaces, and dynamic Android 12+ wallpaper color extraction.

---

## 📜 Key Files

- **`app_theme.dart`**:
  - Factory methods building `ThemeData` for light and AMOLED dark with Material 3 styling and component themes (app bar, cards, inputs, dialogs, progress, snackbars, page transitions).
  - Typography: the Material 3 type scale in **Inter**, applied to the text theme itself (`ThemeData.fontFamily` alone does not reach an explicit `textTheme`; before this the app silently rendered Roboto/SF everywhere except screens that hard-coded `'Inter'`).
  - Colours come from tokens (`AppColors.*`, including the named AMOLED surface ramp and light background); never add hex literals here.
  - `snackBarTheme` uses inverse colour-scheme roles for visible transient feedback in both themes.
- **`theme_controller.dart`**:
  - `ThemeController`: StateNotifier managing `ThemeMode` (light, dark, system), the accent colour and intensity, and the device-only `reduceEffects` switch, persisted to `SharedPreferences`.
  - Multi-key writes (`resetToDefaults`, custom accent) go through `_persist`, which restores the previous values when any write fails, so a failed save never leaves a half-applied theme.
- **`appearance_preset.dart`** (re-exported by `theme_controller.dart`):
  - `AppearancePreset` (Subtle / Balanced / Vivid) drives every synced glass field in `LedgerPreferences` via `applyTo`; stored values from older versions map to the closest preset with `AppearancePreset.nearest`. Keep those fields in the model so older apps and the PWA stay compatible.
  - `AppearanceLook` combines the preset with "Reduce effects" (plain regular finish, low blur, no refraction, sheen or interaction) and feeds the root `GlassTheme` and every glass finish provider.

---

## 🛡️ Critical Invariants & Architecture

1. **Persistence Safety**:
   - Theme changes must persist immediately to `SharedPreferences` so the correct theme loads on cold start without flashes of unstyled light theme.
2. **Accessible Contrast**:
   - Accent colors must guarantee sufficient contrast against dark and light backgrounds for text readability.

---

## 🔍 LLM / Developer Checklist

- [ ] Run `test/theme_controller_persistence_test.dart`, `test/theme_optics_settings_test.dart` and `test/app_theme_system_color_test.dart`.
- [ ] Ensure that custom accent palettes generate compliant color schemes via `ColorScheme.fromSeed(...)`.
