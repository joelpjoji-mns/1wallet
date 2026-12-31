# `android/` — Android Platform Layer

## 🎯 Role & Overview
Contains the Android native runner, Gradle build scripts, AndroidManifest configurations, permissions, and native service hooks for 1Wallet on Android devices.

---

## 📜 Key Configuration & Files

- **`app/build.gradle` / `build.gradle`**:
  - Configures `minSdkVersion`, `targetSdkVersion`, `compileSdkVersion`, Gradle dependencies, and signing configurations for release builds.
- **`gradle/gradle-daemon-jvm.properties`**:
  - Pins the Gradle daemon to Java 21. This overrides `JAVA_HOME` and any `org.gradle.java.home` in `~/.gradle/gradle.properties` (for example Android Studio's bundled JDK 25, which cannot run this build), so plain `gradlew` and `flutter build` need no `-Dorg.gradle.java.home`. Gradle must find a local JDK 21 (auto-detected from the Windows registry, `JAVA_HOME`, `PATH` or `~/.jdks`); otherwise it fails with "Cannot find a Java installation". CI Gradle jobs install the same version with `actions/setup-java`. The app still compiles to Java 17 bytecode (`compileOptions`/`jvmTarget` in `app/build.gradle.kts`), which is independent of the daemon JVM.
- **`app/src/main/AndroidManifest.xml`**:
  - Permissions declarations:
    - `RECEIVE_SMS` & `READ_SMS` (for offline expense extraction).
    - `BIND_NOTIFICATION_LISTENER_SERVICE` (for banking push notification ingestion).
    - `POST_NOTIFICATIONS` (Android 13+ push alerts).
    - `CAMERA` (receipt OCR scanning).
    - `USE_BIOMETRIC` & `USE_FINGERPRINT` (app lock).
- **`app/src/main/kotlin/com/joelpjoji/one/wallet/`**:
  - Native Kotlin `MainActivity` class and platform channel integrations if any.

- **`fastlane/Fastfile` & `fastlane/Appfile`**:
  - Automated deployment lanes for Google Play Internal, Beta (with staged rollouts), and Production.
  - Consolidates with `scripts/validate-android-notification-resources.mjs`.

---

## 🛡️ Critical Invariants & Architecture

1. **Permission Granularity**:
   - Sensitive permissions (`READ_SMS`, `BIND_NOTIFICATION_LISTENER_SERVICE`) must be guarded by runtime checks in Flutter and never assumed granted.
   - `READ_SMS`/`RECEIVE_SMS` are Google Play restricted permissions. Play Console must keep an approved Permissions Declaration Form for the **SMS-based money management** exception (core use: on-device parsing of bank/card transaction alerts into the ledger; SMS bodies never leave the device). The runtime prompt must stay an explicit, in-context opt-in: only `requestAndroidSmsPermission()` may call `Permission.sms`, and only from an SMS-specific button ("Allow SMS"), never bundled into a general "Allow access"/"Continue" request. Guarded by `test/permissions_setup_screen_navigation_chrome_test.dart` and the `Permission.sms` scan in `test/audit_phase2_deep_regressions_test.dart`.
2. **Release Keystores**:
   - Production keystores and credentials are kept out of version control and injected during GitHub Actions releases.
3. **Flutter Meta-Data on Every Launcher Alias**:
   - An `<activity-alias>` does not inherit its target's `<meta-data>`, and Flutter reads meta-data from the launching component. `MainActivity` and every `MainActivityAlias_*` must declare `flutter_deeplinking_enabled=false` (routes reach Dart only through the sanitized `extractRoute` → `onRoute` path) and `io.flutter.embedding.android.NormalTheme`. Guarded by `P2P3AuditRegressionsTest.mainActivityAndEveryLauncherAliasDisableDeepLinkingAndUseNormalTheme`.

---

## 🔍 LLM / Developer Checklist

- [ ] When bumping Flutter SDK or dependencies, ensure Gradle compatibility with the current Kotlin and Android Gradle Plugin (AGP) versions.
- [ ] Verify that notification icons are present in `res/drawable` to prevent notification crashes on Android.
