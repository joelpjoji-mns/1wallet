# Native home-screen widgets

These are OS launcher widgets, not the Flutter dashboard cards or Widgets Gallery.
Android is the only implemented platform: there is no WidgetKit extension,
iOS widget target, desktop widget, or PWA widget. The former Dart service mentioned
iOS but no iOS widget implementation existed. This change does not introduce one.

## Flutter visual source of truth

The native system follows the existing Flutter `HomeWidgetCard` design rather
than introducing a second visual language: Inter typography, purpose-specific
Material icons in tinted rounded tiles, 14dp card corners, 12dp content spacing,
and restrained accent/positive/negative colors. `buildNativeWidgetAppearance`
exports the actual light/AMOLED themes constructed by the app, including
custom/system accents and surface contrast. Theme changes republish that
appearance with the financial snapshot. Android 12+ also tints progress and
action surfaces from that palette; earlier versions use the default crimson
action decoration while keeping exported text, icons and panel colors.

RemoteViews remain native text, rows and actions, not a Flutter screenshot.
Only the decorative panel, icon glyph and chart are small native Canvas images.
Flutter backdrop blur cannot run inside a RemoteViews hierarchy: light glass
is represented by a readable solid panel. Native configuration and selector
previews use the same typography and geometry; previews intentionally say
Open 1Wallet instead of presenting invented balances.

## Inventory and migration

All 18 existing Android receiver names remain stable, so installed widgets keep
their identity and capabilities. Previously each receiver displayed a Flutter
bitmap with `centerCrop`, one whole-widget tap, and no configuration activity.
The bitmap never changed in response to launcher resize callbacks.

Every old provider advertised horizontal/vertical resizing, 140 × 70dp minimum
resize and 600 × 600dp maximum. Most initially requested 180 × 110dp and 4 × 2
cells; Recent, Top categories and Upcoming requested 180 × 140dp.
Calendar and Quick actions requested 4 × 1 cells; Upcoming requested 4 × 3.
Raster exports were 400 × 220 logical pixels, except Recent/Upcoming
(400 × 320) and Calendar/Quick actions (400 × 160).

| Widget / stable receiver | Previous whole-widget tap | Redesigned information |
| --- | --- | --- |
| Balance / WalletBalanceWidgetProvider | /home | Balance, net worth, income/spending, assets/liabilities, currency equivalents |
| Quick actions / QuickActionsWidgetProvider | /home | Expense, Income, Scan receipt, Review inbox; distinct real tap targets |
| Recent records / RecentTransactionsWidgetProvider | /transactions | Latest amount/name, then dated records with account and individual detail links |
| Safe to spend / SafeSpendWidgetProvider | /home | Daily estimate from recorded monthly income, today's spend and monthly spending |
| Upcoming payments / UpcomingWidgetProvider | /recurring | Planned spending total, overdue count and dated payments with plan links |
| Daily spending / CalendarWidgetProvider | /home | Today's spend, monthly spend and five previous days; opens Calendar |
| Accounts / AccountsWidgetProvider | /accounts | Visible accounts and balances with account links |
| Net worth trend / BalanceTrendWidgetProvider | /home | Current net worth, actual 30-day reconstruction, change/assets/liabilities |
| Top categories / TopCategoriesWidgetProvider | /categories | Monthly spending, ranked categories and proportion bars |
| Exchange rates / CurrencyValuesWidgetProvider | /currencies | Base currency and saved rates, never fetched by the launcher |
| Account groups / AccountGroupsWidgetProvider | /accounts | Groups, balances and account counts |
| Credit utilization / CreditUtilizationWidgetProvider | /accounts | Actual utilization (including over-limit), used amount and configured limit |
| Savings rate / SavingsRateWidgetProvider | /home | Unclamped savings percentage, net saved, income and spending |
| Tags / TagCloudWidgetProvider | /records (not a registered route) | Ranked tags, converted totals and working History links |
| No-spend streak / NoSpendStreakWidgetProvider | /home | Completed no-spend days and best observed streak, without invented history |
| Weekend vs weekday / WeekendWeekdayWidgetProvider | /home | 30-day average ratio and both daily averages |
| Review inbox / PendingReviewWidgetProvider | /review | Pending capture count and inbox action |

## Responsive contract

All 17 active providers use the same responsive native renderer. Minimum resize is
160 × 80dp; maximum remains 600 × 600dp. The 80dp minimum permits a genuine
single-row compact widget in Pixel Launcher, whose padded cell can be less than
100dp high. The existing default cell requests
remain unchanged. Grid-cell dimensions differ by launcher; these are **dp
content sizes**, not a promise that every launcher has identical cell sizes.

| Layout | Selection at normal font scale | Content |
| --- | --- | --- |
| Compact | Height below 170dp | Title and essential metric/action; subtitle only when there is room |
| Medium | Height ≥170dp, width <300dp | Metric, explanation, freshness; stacked detail rows when tall enough |
| Wide | Width ≥300dp, height ≥170dp | Metric, explanation, freshness; aligned detail rows as space permits |
| Large | Height ≥260dp | More rows (up to six); net-worth chart when width/height permit |

Row capacity is calculated from the actual width, height and system font scale;
these names do not imply a fixed row count. Narrow rows stack labels/amounts.
The renderer measures actual text, including fallback currency/script glyphs,
and drops detail rows if their measured heights exceed the available space.
Larger text reduces detail before it overflows. Financial digits are never
ellipsized: if an amount cannot fit at the 14sp minimum, the widget shows an
explicit **Open app** action with the full value in accessibility semantics.
Very small widgets at enlarged fonts omit the visual title, retaining the
widget's identity in accessibility semantics. Long names/details may ellipsize.
Compact Recent, Accounts, Groups, Categories and Tags use their first item's
name and amount rather than an unidentified total. Currency layouts identify
the base currency. Compact stale layouts keep that context and a stale marker.
Quick actions use 48dp minimum targets and measured label widths; narrow variants
prioritize Expense, then Scan. Wider variants add Income. Taller variants add
full-width missing actions and Review, including on narrow launchers.

Android 12+ uses `OPTION_APPWIDGET_SIZES` and a size-keyed RemoteViews map.
Older Android uses an orientation-sensitive portrait/landscape RemoteViews pair,
so rotation does not have to wait for a provider broadcast.
`onAppWidgetOptionsChanged` redraws without starting Flutter or doing network
work. These callbacks, not metadata or bitmap scaling, implement resizing.
Android 12+ Follow device colors switch together with the native background.
Older versions retain a coherent light/dark palette until the next redraw.

## Configuration, state and privacy

Add widgets through the launcher's widget picker. Each entry has a native
preview and a specific label. The native configuration activity offers Match
app (the default; follows the app's theme mode, including AMOLED) / Follow
device / Light / Dark / AMOLED black, a live preview rendered with exactly the
saved choice, and Hide wallet information. Restored widgets without a saved
choice default to Match app. Cancel does
not save changes. On Android 12+ the `res/xml-v31` provider files declare the
activity with `reconfigurable|configuration_optional`: widgets drop without a
prompt and are reconfigured from the launcher's widget settings. Before
Android 12 a declared configure activity opens on every drop, so the base
`res/xml` files omit it and those widgets use the default appearance.
`WalletWidgetTest` keeps each `xml-v31` file identical to its base file apart
from those two attributes. No Flutter screen changed, so Screen Studio is not
the validation environment for this change.

Data comes from `buildNativeWidgetSnapshot`, using immutable ledger state,
existing balances/flow/conversion/formatting helpers and integer minor units.
One versioned JSON snapshot is published atomically into the existing
`HomeWidgetPreferences` store by `onewallet.native_widgets`, using Flutter's
official background task queue rather than the plugin's UI-thread preference
commit. Native redraws and legacy cleanup use bounded `goAsync()` background
work. Publication rechecks snapshot, appearance and privacy revisions so an
obsolete in-flight render cannot overwrite newer content.
Rapid ready updates are coalesced for 250ms; unavailable/private updates
supersede queued work. No Flutter bitmap export, network fetch, periodic
Flutter engine, or launcher-side financial computation is involved.
Android's existing 30-minute update period only redraws the saved snapshot.
It does not claim to refresh the ledger in the background. Previous-day or
24-hour-old snapshots are explicitly labelled, including in compact layouts.

Empty wallets, undefined estimates, missing rates, loading, signed-out and error
states have explicit messages; errors never masquerade as zero balances.
All Android snapshots are local/offline. Saved rates may themselves be old;
the rate widget labels them as saved, not live exchange quotes.
An unavailable required currency conversion conservatively makes all 16
financial widgets unavailable; Quick actions and Review remain usable.
Missing credit limits are identified as not set, and incomplete limits never
produce a misleading utilization percentage. Today's spending resets the
current no-spend streak, not the best observed streak. Day grouping uses local
calendar dates.

Privacy mode prevents financial content from being exported. Enabling app lock
also hides **all** widget financial information, even after unlocking the app;
a launcher surface cannot authenticate its reader. Per-widget Hide overrides
the shared snapshot at render time. Native rendering independently checks the
persisted app-lock setting before showing content. Sign-out, account deletion,
session restoration and wallet-load failures replace the previous snapshot.
Each render resets visibility, image data and financial accessibility descriptions:
launchers may reapply the same layout rather than inflate a fresh one.
All taps launch the existing MainActivity deep-link/startup/AppLockGate path;
none mutate the ledger or bypass authentication. Legacy bitmap paths and
app-owned bitmap files are removed on migration. Shared widget data and
per-instance configuration are excluded from Android backup/device transfer.
Restore preserves known instance settings; a restored widget without its
device-local configuration defaults to hidden. Widget receivers are not
exported to other applications; system and explicit own-app updates are retained.
When neither global privacy nor app lock is enabled, native widget text is
necessarily available to the launcher and to anyone who can see the home screen.

## Validation runbook

### Verification recorded for this redesign

- Flutter analysis: no issues. Focused financial/appearance/publication tests
  and the shared UI suites: 145 passed.
- Robolectric: 12 passed, including API 28/31 size/theme/font-scale matrices,
  160 x 80dp minimum content, state reapplication, privacy and real tap intents.
- Android debug and release APK builds passed.
- A disposable API 35 Pixel Launcher added/configured an Account groups widget;
  dragging its horizontal handle changed native content from aligned wide rows
  to stacked narrow rows. This is actual launcher behavior, not a screenshot
  stretch or metadata-only claim.
- Native AppWidgetHost testing exercised all 18 providers. The final complete
  visual matrix was interrupted by an emulator graphics failure; corrupted
  captures are not accepted as visual evidence. Final all-size/state visual
  approval, single-row vertical dragging, other OEM launchers and physical-device
  checks remain outstanding. No iOS widget implementation is claimed.
- Android lint remains blocked by 10 existing project/environment errors:
  app-theme API attributes, local Windows properties, the existing bitmap
  compression thread warning, and debug network-security configuration.
  No widget-source lint errors remain.

These are implementation checks, not a claim that the outstanding native-device
release checklist has passed.

```powershell
dart format lib\src\services\native_widget_appearance.dart lib\src\services\native_widget_snapshot.dart lib\src\services\native_widget_sync_service.dart lib\src\app\one_wallet_app.dart test\native_widget_appearance_test.dart test\native_widget_snapshot_test.dart test\native_widget_sync_service_test.dart
flutter analyze --no-pub
flutter test --no-pub test\native_widget_appearance_test.dart test\native_widget_snapshot_test.dart test\native_widget_sync_service_test.dart test\card_payment_test.dart test\ui_route_matrix_test.dart test\ui_design_system_guard_test.dart test\app_kit_helpers_test.dart
flutter build apk --debug --no-pub
flutter build apk --release
cd android
.\gradlew.bat '-Dorg.gradle.java.home=C:\Program Files\Eclipse Adoptium\jdk-17.0.19.10-hotspot' :app:testDebugUnitTest --tests 'com.joelpjoji.one.wallet.WalletWidgetTest' --console=plain
```

The explicit local JDK path is environment-specific: use a installed JDK 17.
Robolectric 4.14.1 cannot instrument this machine's default Android Studio JDK 25.

`WidgetQaActivity` exists **only in debug builds**, for Android 12+ disposable
emulators. It hosts actual registered AppWidgets using AppWidgetHost and calls
`updateAppWidgetSize`. Supply a fictitious, real-builder snapshot as
`files/widget-qa.json` in the debug app's sandbox (using `adb shell run-as`).
Never seed personal data or run this harness on a daily-use device.

```powershell
adb -s emulator-5580 shell appwidget grantbind --package com.joelpjoji.one.wallet --user 0
adb -s emulator-5580 shell am start -n com.joelpjoji.one.wallet/.WidgetQaActivity --ei width 360 --ei height 240 --ei start 0 --ei count 2 --es theme dark
```

`start`/`count` select registry entries; `width`/`height` are dp; `theme` selects
appearance; `state` can exercise private/signedOut/loading/error; `stale=true`
ages the fixture. For automated independent cases, force-stop **only this
disposable debug app** before launching each variant. This prevents an old
activity's delayed destruction from deleting a newer host with the same ID;
the harness clears abandoned debug host registrations on startup. Revoke the bind grant
afterward. This harness is **not** a substitute for actual launcher dragging:
also add widgets through Pixel Launcher, change their resize handles, inspect
the resulting `dumpsys appwidget` option sizes, verify content changes, rotate,
reconfigure and tap through the normal app/lock flow. Test another OEM launcher
and a physical device before release if those are not available locally.

### Native selector images

The Android 12+ picker uses the native initial layouts. Older launchers receive
matching day/night `previewImage` PNGs in `drawable-nodpi` and
`drawable-night-nodpi`. These are generated from those same native XML layouts,
not Flutter screenshots or fabricated balances:

```powershell
adb -s emulator-5580 shell cmd uimode night no
adb -s emulator-5580 shell am force-stop com.joelpjoji.one.wallet
adb -s emulator-5580 shell am start -n com.joelpjoji.one.wallet/.WidgetQaActivity --ez exportPreviews true
```

The debug activity writes 18 PNGs to app-private `files/previews-light`. Repeat
with night mode `yes` for `files/previews-dark`; restore the device setting
afterward. Export through authorized `adb exec-out run-as` access, preserving
the filenames derived from each provider's preview resource.
