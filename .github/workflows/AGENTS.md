# `.github/workflows/` — Continuous Integration & Deployment Workflows

## 🎯 Role & Overview
Defines GitHub Actions automated pipelines for testing, validating pull requests, building beta binaries, and generating signed production releases for Android and iOS.

---

## 📜 Key Workflow Files

| Workflow | Triggers & Responsibilities |
| :--- | :--- |
| `pr-validation.yml` | Triggered on pull requests to `main`, pushes to `main` and manual dispatch, so direct pushes cannot skip its gates. Executes `flutter analyze`, `flutter test`, and validates release notes with `scripts/validate-pr-release-notes.mjs`. |
| `play-store-publish.yml` | Manual dispatch. Google Play publishing pipeline: preflight version/track checks and release notes (`whatsNewDirectory`), verify (Flutter analyze/tests plus Android Kotlin `:app:testDebugUnitTest` on Java 21, skippable via `skip_tests`), builds the signed AAB, and deploys to Play tracks through the protected `production` GitHub environment. |
| `full-bdd-suite.yml` | Push/PR to `main` and manual dispatch. Runs the MCP host, Firebase Functions and PWA Node suites, then the full Flutter format/analyze/test suite and Android Kotlin unit tests. |
| `ios-release.yml` | Manual dispatch. Verifies analyze and critical tests, then on macOS imports signing certificates and provisioning profiles, builds and exports the signed IPA, and uploads it to App Store Connect. |
| `ios-unsigned-ipa.yml` | Manual dispatch. Builds an unsigned iOS app on macOS, packages it as an IPA and uploads it as a workflow artifact. |
| `release-please.yml` | Manual dispatch. Runs release-please to prepare automated versioning and release PRs. |
| `security-scan.yml` | Push/PR to `main` and a weekly schedule. Gitleaks secret scanning, CodeQL JS/TS analysis, Dart security lints with SBOM generation, and an npm production dependency audit. |

---

## 🛡️ Critical Invariants & Architecture

1. **Deterministic Version Extraction**:
   - Workflows derive versions directly from `pubspec.yaml` (`scripts/mobile-release-info.mjs`). Release tags must match `v<version>`.
2. **Keystore Decoding**:
   - Android release keystores are base64-decoded from secrets during runtime into a temporary runner file and purged upon job completion.
3. **Automated Changelog Packaging**:
   - Play Store deployments must run `scripts/generate-play-store-release-notes.mjs` before uploading to ensure localized release notes (`whatsnew-en-US`) are supplied and strictly under 500 characters. Releases must never deploy without a changelog.

---

## 🔍 LLM / Developer Checklist

- [ ] When adding dependencies to `pubspec.yaml`, check if native setup steps are required in `android-release.yml` or `ios-release.yml`.
- [ ] Ensure any CI script modifications fail gracefully with clear diagnostic annotations.
