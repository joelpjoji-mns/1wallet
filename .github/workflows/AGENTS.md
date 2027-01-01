# `.github/workflows/` — Continuous Integration & Deployment Workflows

## 🎯 Role & Overview
Defines GitHub Actions automated pipelines for testing, validating pull requests, building beta binaries, and generating signed production releases for Android and iOS.

---

## 📜 Key Workflow Files

| Workflow | Triggers & Responsibilities |
| :--- | :--- |
| `pr-validation.yml` | Triggered on pull requests to `main`, pushes to `main` and manual dispatch, so direct pushes cannot skip its gates. Executes `flutter analyze`, `flutter test`, Kotlin, script, PWA, MCP host, and emulator tests (MCP host against the Auth and Firestore emulators, plus Firestore rules). The `golden-images` job compares `test/goldens/` on Windows, where the baselines are rendered; list every test file that uses `matchesGoldenFile` there. |
| `pr-release-notes.yml` | Pull requests to `main`, including description and label edits, and pushes to `main`, which pass because they have no description. Runs `scripts/validate-pr-release-notes.mjs`, so each pull request needs a release note or the `skip-release` label. Bot pull requests are exempt. |
| `play-store-publish.yml` | Manual dispatch. Google Play publishing pipeline: preflight version/track checks and release notes (`whatsNewDirectory`), verify (Flutter analyze/tests, Android Kotlin `:app:testDebugUnitTest` on Java 21, PWA, MCP host, script and emulator tests, skippable via `skip_tests`), builds the signed AAB, and deploys to Play tracks without an environment approval gate. |
| `full-bdd-suite.yml` | Push/PR to `main` and manual dispatch. Runs the MCP host and PWA Node suites, then the full Flutter format/analyze/test suite and Android Kotlin unit tests. |
| `ios-release.yml` | Manual dispatch. Verifies analyze and the full Flutter suite, then on macOS imports signing certificates and provisioning profiles, builds and exports the signed IPA, and uploads it to App Store Connect. |
| `ios-unsigned-ipa.yml` | Manual dispatch. Builds an unsigned iOS app on macOS, packages it as an IPA and uploads it as a workflow artifact. |
| `release-please.yml` | Manual dispatch. Runs release-please to prepare automated versioning and release PRs. |
| `security-scan.yml` | Push/PR to `main` and a weekly schedule. Gitleaks secret scanning, CodeQL JS/TS analysis, Dart security lints with SBOM generation, and an npm production dependency audit. |

---

## 🛡️ Critical Invariants & Architecture

1. **Deterministic Version Extraction**:
   - Workflows derive versions directly from `pubspec.yaml` (the `play-store-publish.yml` preflight reads its `version:` line). `scripts/mobile-release-info.mjs` and `scripts/mobile-release-notes.mjs` are local helpers that no workflow calls; they exit non-zero on a non-numeric run number or version code.
2. **Keystore Decoding**:
   - Android release keystores are base64-decoded from secrets during runtime into a temporary runner file and purged upon job completion.
3. **Automated Changelog Packaging**:
   - Play Store deployments must run `scripts/generate-play-store-release-notes.mjs` before uploading to ensure localized release notes (`whatsnew-en-US`) are supplied and strictly under 500 characters. Releases must never deploy without a changelog.

---

## 🔍 LLM / Developer Checklist

- [ ] When adding dependencies to `pubspec.yaml`, check if native setup steps are required in `play-store-publish.yml` or `ios-release.yml`.
- [ ] Ensure any CI script modifications fail gracefully with clear diagnostic annotations.
