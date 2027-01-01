# `lib/src/features/settings/` — Settings, Backups & Preferences

## 🎯 Role & Overview
Manages application configuration, user preferences, security lock toggles, local backup creation/restoration, account deletion, and system permission setup.

---

## 📜 Key Files

| File | Responsibilities |
| :--- | :--- |
| `settings_screen.dart` | Main settings dashboard with preference sections (Appearance, Currency, Security, Backup, About). In offline mode it shows the `OfflineModeCard` and puts "Sync with Google" in the profile card. Its danger zone offers "Sign out" (confirmed erase plus return to sign-in through `confirmOfflineSignOut`) and "Clear all data" (erase while staying offline). Account deletion is hidden because there is no account. |
| `settings_components.dart` | Reusable setting tiles, section headers, switches, and preference pickers. `SettingsProfileSection(offline:)` renders the device-only profile. |
| `backup_export_reminder.dart` | Records the last password-protected export per owner and shows `PortableExportReminderCard` to offline users (none in 30 days or 50+ changes; "Not now" snoozes 7 days). |
| `offline_mode_section.dart` | `OfflineModeCard` (offline status, "Back up & sync with Google", encrypted export/import shortcuts). `showOfflineUpgradeSheet` drives `OfflineModeController`: Google sign-in → keep local / use Google / merge choice with confirmations → migration. |
| `data_backup_screen.dart` | "Export to file" is the password-protected export (restores on any phone; warns and names accounts whose secure details cannot be opened). "Export JSON" under "Unencrypted export" is the labelled advanced option without secure details. Saves go only through the save dialog. Restore reads every old format; `describeRestoreError` explains failures, which never change the wallet. Offline restores report "restored on this device" and never attempt a cloud write. |
| `account_deletion_controller.dart` | Multi-step safety controller for wiping local state and deleting user accounts from Firebase Firestore. |
| `device_permissions_screen.dart` | Auditing granted/denied device permissions (SMS, Notifications, Camera). |
| `permissions_setup_screen.dart` & `permission_setup_controller.dart` | Interactive onboarding permissions wizard explaining why permissions are needed. Completion is keyed by `AuthState.ownerId` (`'local-user'` offline). `copyCompletion` carries it over on an offline → Google upgrade. |
| `theme_mode_screen.dart` | Dedicated theme customization screen with interactive live preview, Light / Dark (AMOLED) / System mode pickers, Material You system wallpaper color matching toggle, curated accent color swatches, custom hex picker, and color intensity slider (20% - 180%). |
| `glass_effect_screen.dart` | Dedicated liquid optics customization screen with per-component surface selector (Island Bar, Action Button (FAB), Dropdown & Menus, Toolbars & Buttons, Cards & Surfaces), Clear vs Regular finish presets (Frosted removed), interactive optic sliders (blur, background opacity, refraction, rim sheen), and live component-specific preview. |

---

## 🛡️ Critical Invariants & Architecture

1. **Backup Downgrade Protection**:
   - When restoring a backup file, the schema version must be checked against `kLedgerSchemaVersion`. Restoring backups from newer versions than the installed app must be rejected with an upgrade warning.
2. **Account Deletion Finality**:
   - Account deletion must purge both local persistent stores (`SharedPreferences`, files) and remote Firestore documents, logging the user out.
3. **Offline Sign-Out Requires Confirmation**:
   - Signing out clears the device-only wallet and returns to sign-in. Require the existing explicit confirmation and warn users to keep an encrypted backup first.
4. **Canonical settings UI**:
   - Preference groups are `AppGroupedSection` + `AppGroupedTile` / `AppGroupedTile.toggle` (danger zone: `destructive: true`); never raw `GlassGroupedSection`/`GlassListTile` (they drop the app font) or bare `GlassSwitch` rows.
   - Confirmations use `showAppConfirmDialog` (destructive when data is removed or overwritten); sheets use `showAppSheet`. The offline-upgrade sheet uses the standard panel, not the login-only `BrandFrostedPanel`.

---

## 🔍 LLM / Developer Checklist

- [ ] Check `test/backup_restore_and_downgrade_guard_test.dart` and `test/account_delete_flow_test.dart`.
- [ ] Ensure `settings_month_start_day_validation_test.dart` passes when changing monthly budget start dates (1-28).
- [ ] Offline surfaces: run `test/offline_mode_screens_test.dart` and `test/offline_upgrade_migration_test.dart`.
