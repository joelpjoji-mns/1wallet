import 'dart:convert';
import 'dart:io';
import 'dart:developer' as developer;

import 'package:crypto/crypto.dart';
import 'package:firebase_core/firebase_core.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class Changelog {
  final List<String> newFeatures;
  final List<String> bugFixes;
  final List<String> notes;

  Changelog({
    required this.newFeatures,
    required this.bugFixes,
    required this.notes,
  });

  factory Changelog.fromJson(Map<String, dynamic> json) {
    final nested = _mapValue(json['changelog']);
    return Changelog(
      newFeatures: _stringList(
        json['newFeatures'] ??
            json['features'] ??
            nested['newFeatures'] ??
            nested['features'],
      ),
      bugFixes: _stringList(
        json['bugFixes'] ??
            json['fixes'] ??
            nested['bugFixes'] ??
            nested['fixes'],
      ),
      notes: _stringList(json['notes'] ?? nested['notes']),
    );
  }

  bool get isEmpty => newFeatures.isEmpty && bugFixes.isEmpty && notes.isEmpty;

  Map<String, dynamic> toJson() => {
    'newFeatures': newFeatures,
    'bugFixes': bugFixes,
    'notes': notes,
  };
}

class ApkMetadata {
  final String downloadUrl;
  final String fileName;
  final int sizeBytes;
  final String sha256;
  final String architecture;
  final int? minSdk;
  final int? estimatedDownloadSeconds;

  ApkMetadata({
    required this.downloadUrl,
    required this.fileName,
    required this.sizeBytes,
    required this.sha256,
    required this.architecture,
    this.minSdk,
    this.estimatedDownloadSeconds,
  });

  factory ApkMetadata.fromJson(Map<String, dynamic> json) {
    return ApkMetadata(
      downloadUrl: _stringValue(json['downloadUrl'] ?? json['url']),
      fileName: _stringValue(json['fileName'], fallback: 'update.apk'),
      sizeBytes: _intValue(json['sizeBytes']),
      sha256: _stringValue(json['sha256']),
      architecture: _stringValue(json['architecture']),
      minSdk: _nullableIntValue(json['minSdk']),
      estimatedDownloadSeconds: _nullableIntValue(
        json['estimatedDownloadSeconds'],
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'downloadUrl': downloadUrl,
    'fileName': fileName,
    'sizeBytes': sizeBytes,
    'sha256': sha256,
    'architecture': architecture,
    if (minSdk != null) 'minSdk': minSdk,
    if (estimatedDownloadSeconds != null)
      'estimatedDownloadSeconds': estimatedDownloadSeconds,
  };
}

class AppUpdateRelease {
  final String id;
  final String platform;
  final String channel;
  final String status;
  final String versionName;
  final int versionCode;
  final String runtimeVersion;
  final String releaseType;
  final String requirement;
  final bool mandatory;
  final int minimumSupportedVersionCode;
  final String publishedAt;
  final Changelog changelog;
  final ApkMetadata? apk;

  AppUpdateRelease({
    required this.id,
    required this.platform,
    required this.channel,
    required this.status,
    required this.versionName,
    required this.versionCode,
    required this.runtimeVersion,
    required this.releaseType,
    required this.requirement,
    required this.mandatory,
    required this.minimumSupportedVersionCode,
    required this.publishedAt,
    required this.changelog,
    this.apk,
  });

  factory AppUpdateRelease.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return AppUpdateRelease.fromJson(doc.id, data);
  }

  factory AppUpdateRelease.fromJson(String id, Map<String, dynamic> data) {
    return AppUpdateRelease(
      id: id,
      platform: _stringValue(data['platform'], fallback: 'android'),
      channel: _stringValue(data['channel'], fallback: 'stable'),
      status: _stringValue(data['status'], fallback: 'published'),
      versionName: _stringValue(data['versionName'] ?? data['version']),
      versionCode: _intValue(data['versionCode']),
      runtimeVersion: _stringValue(data['runtimeVersion']),
      releaseType: _stringValue(data['releaseType']),
      requirement: _stringValue(data['requirement'], fallback: 'optional'),
      mandatory: data['mandatory'] == true,
      minimumSupportedVersionCode: _intValue(
        data['minimumSupportedVersionCode'],
      ),
      publishedAt: _dateString(data['publishedAt'] ?? data['generatedAt']),
      changelog: Changelog.fromJson(data['changelog'] ?? {}),
      apk: data['apk'] != null
          ? ApkMetadata.fromJson(_mapValue(data['apk']))
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'platform': platform,
    'channel': channel,
    'status': status,
    'versionName': versionName,
    'versionCode': versionCode,
    'runtimeVersion': runtimeVersion,
    'releaseType': releaseType,
    'requirement': requirement,
    'mandatory': mandatory,
    'minimumSupportedVersionCode': minimumSupportedVersionCode,
    'publishedAt': publishedAt,
    'changelog': changelog.toJson(),
    if (apk != null) 'apk': apk!.toJson(),
  };
}

enum UpdateStatus { idle, checking, downloading, downloaded, installing, error }

final List<AppUpdateRelease> kBuiltInReleaseHistory = [
  AppUpdateRelease(
    id: '1.0.95',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.95',
    versionCode: 95,
    runtimeVersion: '1.0.95',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2027-01-01T15:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Monthly category budgets with rollover, savings goals and split transactions.',
        'Reconcile account balances with a dated adjustment.',
        'Preview CSV, OFX and QIF imports and export filtered CSV records.',
        'Captured spending learns category suggestions from your own history, on device.',
      ],
      bugFixes: const [
        'Sync pauses for unreadable wallets, missing chunks and large unexpected deletions.',
        'Cloud verification checks content, and merge decisions are shown on the Sync screen.',
        'Foreign-currency edits, recurring end dates, loan repayments and money formatting stay consistent.',
        'Capture parsing, duplicate detection and failed-save retries protect recorded spending.',
        'Clearing secure details really removes them; failed saves remain visible.',
        'Web and AI edits preserve untouched fields and newer wallet data.',
      ],
      notes: const [
        'File export defaults to a portable password-protected backup. Automatic backups restore on this installation only.',
        'Glass appearance uses three presets and a Reduce effects switch.',
        'The server runs on Vercel; paid Firebase Functions are no longer required.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.94',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.94',
    versionCode: 94,
    runtimeVersion: '1.0.94',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2027-01-01T06:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Sync is now fully automatic: changes merge and retry on their own.',
      ],
      bugFixes: const [
        'Fixed the "Wallet changed during overwrite" sync error.',
        'Saving a captured alert no longer flashes an "already saved" warning.',
        'The island bar outline now shows above the glass.',
        'Long amounts no longer overflow transaction rows on small screens.',
      ],
      notes: const ['The "Merge & sync now" button is no longer needed.'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.93',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.93',
    versionCode: 93,
    runtimeVersion: '1.0.93',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-31T10:29:00.000Z',
    changelog: Changelog(
      newFeatures: const ['Restored Spark-compatible account deletion.'],
      bugFixes: const [
        'Restored the 1.0.91 application and fixed cloud sync for future-generation rules.',
      ],
      notes: const ['Conflicting local and cloud rule edits remain protected.'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.92',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.92',
    versionCode: 92,
    runtimeVersion: '1.0.92',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-31T09:37:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Restored the 1.0.88 app baseline while retaining capture database compatibility and cloud conflict safeguards.',
        'Fixed future-rule serialization during sync conflict detection.',
      ],
      notes: const [
        'This release rolls back changes introduced after version 1.0.88.',
        'Spark-plan account deletion is unavailable without an alternative endpoint.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.91',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.91',
    versionCode: 91,
    runtimeVersion: '1.0.91',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-30T19:06:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added 48dp tap targets and screen-reader labels across headers, calculator keys, charts and hidden amounts',
      ],
      bugFixes: const [
        'Fixed monthly recurring plans losing their month-end anchor, recurring edits re-converting unchanged amounts, and compact money rounding',
        'Fixed app icon switching on the UI thread, colliding capture notification IDs, untrusted internal deep links, and unpruned capture history',
        'Fixed crashes from corrupt glass optics settings, added confirmation to theme resets, and raised low-contrast icons, tags and tiles',
        'Account deletion jobs now require recent sign-in and are purged by a daily cron that works on the free Firebase plan',
      ],
      notes: const [
        'Verified with flutter analyze, the full Flutter test suite, Android unit tests (44/44), PWA (98/98), MCP host (21/21) and Functions (26/26).',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.90',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.90',
    versionCode: 90,
    runtimeVersion: '1.0.90',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-30T12:26:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added automatic capture queue capping, synced AMOLED widget outlines, adaptive accent foreground contrast, and stricter JSON backup depth and legacy key migration guards',
      ],
      bugFixes: const [
        'Fixed P0/P1 audit findings across ledger persistence rollback, multi-currency FX math, statement/CSV/capture parsing, offline upgrade atomicity, MCP/PWA parity, and Android notification/battery handling',
        'Fixed P2/P3 findings across onewallet deep-link scheme gating, update notification ID isolation, widget config palette/null safety, root tab navigation, and deletion lease release transactions',
        'Fixed App Lock backgrounding during disable, snackbar clearing while locked, fail-closed startup ownership checks, strict integer parsing, and 48dp accessibility tap targets and Slider semantics',
        'Hardened CI signing property escaping, always-on secret scrubbing, and npm production dependency audits, and replaced silent empty catch blocks with explicit diagnostics',
      ],
      notes: const [
        'Verified with full Flutter test suite (1,171 tests passing after 2 targeted ledger_providers fixes), Android unit tests (36/36), Firestore rules emulator (43/43), PWA (97/97 + lint/build), MCP host (19/19), Functions (20/20), scripts (8/8), and npm audit (0 high).',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.89',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.89',
    versionCode: 89,
    runtimeVersion: '1.0.89',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-29T22:50:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added reorder Move up/Move down controls to the Home Balance Hero card and expanded app icon and route-matrix layout safety across 320px/200% text scaling',
      ],
      bugFixes: const [
        'Fixed PWA TypeScript build error, offline/Google upgrade rollback atomicity, account deletion recovery order, and cross-user MCP token isolation',
        'Fixed negative cash opening balances, missing-FX sums, European comma decimal parsing, JPY/KWD statement parsing, DST date differences, and recurring anchor preservation',
        'Fixed Turkish-locale capture matching, Android 11+ LAUNCHER/market queries, ic_notification_large R8 retention, Samsung PIN-fallback App Lock, and light-mode splash theme',
        'Fixed calibrated Dark/Light glass tints, Light rim sheen, semantic color roles (positive/warning vs red tertiary), Privacy Mode TalkBack masking, and Firestore rules hardening',
      ],
      notes: const [
        'Verified with flutter analyze (0 issues), Android unit tests (31/31), Firestore emulator rules (43/43), PWA (95/95 + tsc/lint/build), MCP host (16/16), Functions (20/20), and scripts (8/8).',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.88',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.88',
    versionCode: 88,
    runtimeVersion: '1.0.88',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-29T18:40:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added Android 13+ monochrome themed layers across all 43 adaptive app icons and upscaled all 84 alternate icon layers to 432x432 xxxhdpi',
      ],
      bugFixes: const [
        'Fixed safe-zone inset on cropped launcher icons 51 and 52 and added a crisp 192x192 notification large-icon asset',
        'Migrated all deprecated GlassCard and GlassChip usages to GlassContainer.card and GlassToggle.button with zero analyzer issues',
        'Added deletion endpoint rate limits, verifyCloudBackup bracketing and 64 MiB cap, backup userId binding, upsertAccount clear flags, and untyped codec map safety',
        'Gated Android-only onboarding and permission cards, checked remaining preference writes, and upgraded perf_timeline_test to real TransactionRow rendering',
      ],
      notes: const [
        'Zero errors, zero warnings, and zero infos in flutter analyze; verified across Flutter, Kotlin, Firestore rules, MCP, Functions, PWA, and Screen Studio.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.87',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.87',
    versionCode: 87,
    runtimeVersion: '1.0.87',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-29T18:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Completed Phase 3 hardening across Flutter, Android Kotlin, PWA, MCP, Functions, and CI release workflows',
      ],
      bugFixes: const [
        'Fixed statement matching ignoring v2 ciphertext and soft-deleted cards, plus absolute subcategory progress bars and signed refund amounts',
        'Fixed offline upgrade race guards, exponential bootstrap retry backoff, owner-checked capture notification dismissals, and human-readable savings period labels',
        'Hardened MCP loanKind/void-transition/FX-precision/batch-rate-limit rules, PWA isHiddenInterest parity, HTTPS-only attachment thumbnails, and full 9-file version sync',
        'Fixed Android update notification privacy/intent handling, post-return app icon restarts, Gradle testOptions placement, and POSIX-safe test portability',
      ],
      notes: const [
        'Verified with full Flutter, Android Kotlin, Firestore rules emulator, PWA, MCP, Functions, and Screen Studio suites.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.86',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.86',
    versionCode: 86,
    runtimeVersion: '1.0.86',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-29T12:50:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added repo-wide Phase 2 security, sync, ledger math, accessibility, and capture hardening across Flutter, Android widgets, PWA, and MCP',
      ],
      bugFixes: const [
        'Fixed Balance Trend chart duplicate Y-axis ticks and overlapping X-axis dates across 390px, 360px, and 320px phone widths',
        'Fixed multi-currency math, European decimal input, cash pocket FX exposure, cross-currency safety, and capture deduplication across manual and native scans',
        'Hardened offline/sync atomicity, biometric account-detail lock, Firestore security rules, privacy notification clearing, and 48dp accessibility tap targets',
        'Fixed accent swatch contrast, custom hex validation, Light/AMOLED divider thickness, exponential sync backoff, and cleartext traffic blocking',
      ],
      notes: const [
        'Verified with full Flutter, Android Kotlin, Firestore rules emulator, PWA, MCP, Functions, and Screen Studio suites.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.85',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.85',
    versionCode: 85,
    runtimeVersion: '1.0.85',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-28T18:10:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Tapping OK when switching app icons now safely restarts 1Wallet onto the newly enabled launcher alias on Android',
      ],
      bugFixes: const [
        'Fixed washed-out Light-theme glass cards across the app by keeping GlassThemeSettings.visibility at 1.0 so specular opacity never fades child text or icons',
        'Restyled the App icon screen with canonical AppGroupedSection and SectionCard components matching Settings, and added a fallback back button for direct/deep-linked opens',
        'App icon change now confirms before switching, flushes pending ledger writes, blocks restart during busy account sync, and rolls back preferences on failure',
        'Enabled Screen Studio preview of Settings → Appearance → App icon while keeping real web/iOS/desktop clean',
      ],
      notes: const [
        'Includes a repo-wide regression guard preventing GlassThemeSettings/LiquidGlassSettings from fading child content via visibility.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.84',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.84',
    versionCode: 84,
    runtimeVersion: '1.0.84',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-28T17:50:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added full-bleed Android adaptive icons (background + safe-zone foreground) for all 42 alternate app icons so Pixel and Samsung launchers mask them cleanly without white rings',
      ],
      bugFixes: const [
        'App icon switcher now only disables currently active Android aliases instead of broadcasting all 42 changes per switch',
        'Hid the Android-only App icon row on non-Android platforms and simplified the update alert to a single OK button',
        'Hardened offline recovery Reset local wallet with confirmation, foreign-account protection, and local owner re-claim',
        'Expanded offline upgrade wallet detection to include custom categories, saved tags, automation rules, and future rules, and persisted ownership before clearing disk storage during cloud reset',
        'Deferred the one-time background activity prompt until after pending deep links and Play update prompts, clarified instructions to pick Unrestricted, and decoupled Battery settings from SMS availability',
      ],
      notes: const [
        'All edge-case fixes are covered by automated unit, widget, and regression guard tests.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.83',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.83',
    versionCode: 83,
    runtimeVersion: '1.0.83',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-28T17:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added an App icon picker in Settings with all 43 1Wallet icons, using native Android launcher aliases so switching applies cleanly when returning home or restarting',
      ],
      bugFixes: const [
        'Updated all 17 Android AppWidget preview thumbnails (light and dark) to showcase mixed global currencies (USD, EUR, GBP, JPY, INR, CHF) and semantic positive/negative category dots',
      ],
      notes: const [
        'Includes resized 192×192 icon assets for fast picker rendering and small APK overhead.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.82',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.82',
    versionCode: 82,
    runtimeVersion: '1.0.82',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-28T17:20:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added a Play-safe Background activity (unrestricted battery) option on Android setup and Device permissions, plus a one-time prompt for existing users so bank alerts and sync keep running reliably',
      ],
      bugFixes: const [
        'Fixed offline-to-Google upgrade failing with "Only the offline wallet can be moved to a Google account" after clearing data, with empty or untrimmed local user IDs, or on interrupted same-account upgrades',
        'Made offline-to-Google migration atomic with publishAfterSave and full rollback of ledger state, active user, last_active_user_id, and CloudSyncMetadata on failure, while keeping foreign Google wallets strictly protected',
        'Eliminated the offline startup check flash and stopped offline mode from watching or triggering cloud sync or showing cloud recovery actions on launch',
        'Improved Android stability and reopen reliability (especially on Samsung devices) by switching off forced Impeller, guarding startup warmups and global errors, capping image cache memory, removing GlassHost theme-flip rebuilds, protecting widget RemoteViews updates, and moving notification rebind off the UI thread',
      ],
      notes: const [
        'Includes empty Google wallet warning during offline upgrade and cached notification large icons.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.81',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.81',
    versionCode: 81,
    runtimeVersion: '1.0.81',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-28T14:12:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added Confirm and Dismiss action buttons to Android transaction and statement capture notifications: Confirm opens Add Record directly for that notification, and Dismiss removes it from both the shade and the app review queue',
      ],
      bugFixes: const [
        'Fixed bogus system notifications by publishing smsBlockPatterns and privacy mode to the native queue, matching Dart regex and word-boundary rules, skipping group summaries/ongoing/self-posted alerts, and gating statement notifications properly',
        'Matched Categories parent dots, expanded left borders, and subcategory dots (plus Android widget and PWA dots) to positive/negative net tone',
        'Aligned Tag breakdown, No-spend days, Weekend vs weekday, and Unusual spending widget header icons with the theme primary color',
        'Connected disconnected Theme, Surface contrast, Outlines & borders, Glass effect, and Lens & specular settings across Light and AMOLED modes and fixed hardcoded overrides',
        'Eliminated slider drag lag by removing numeric slider fields from GlassHost and BottomIslandNavBar keys and committing Theme/Glass/Lens sliders on release',
      ],
      notes: const [
        'Includes native Android capture queue v3 dismissal sync and PWA category dot parity.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.80',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.80',
    versionCode: 80,
    runtimeVersion: '1.0.80',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T22:23:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Rebuilt Settings with clean, slider-free categories: Appearance, General, Wallet, Privacy & security, Notifications, Backup & integrations, App updates & version, Help & support, and Danger zone',
        'Converted Theme into a focused, slider-free hub where every configuration opens its own dedicated page: Accent & colors, Surface contrast, Outlines & borders, Glass effect, and Lens & specular',
        'Split Refraction Strength and Rim Sheen / Specular into their own dedicated Lens & specular page under Theme with per-surface live preview and Apply to all surfaces action',
      ],
      bugFixes: const [
        'Added Reset colors to default, Reset surface contrast, Reset outlines to default, and Reset glass & lens settings alongside Reset theme settings',
        'Removed inline sliders and duplicate Theme/Glass controls from the top-level Settings screen',
      ],
      notes: const ['Also includes PWA parity updates from the web companion.'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.79',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.79',
    versionCode: 79,
    runtimeVersion: '1.0.79',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T19:08:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Reorganized Settings into clean, straightforward categories: Appearance, General, Wallet, Privacy & security, Notifications, Data & backups, Integrations, Support, and Danger zone',
        'Moved Theme out of Preferences into Appearance and added a direct Reset theme to default option',
        'Elevated Refraction Strength and Rim Sheen / Specular sliders out of Glass Effect directly into Appearance so they control all glass surfaces at once',
      ],
      bugFixes: const [
        'Updated the Reset theme settings description to accurately reflect Dark (AMOLED) and system accent defaults',
      ],
      notes: const [
        'Glass Effect keeps Finish presets (Regular/Clear), Blur Radius, Background Opacity, component selector, and live preview.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.78',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.78',
    versionCode: 78,
    runtimeVersion: '1.0.78',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T18:52:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Matched Account groups and Categories positive numbers and horizontal progress bars to the exact Savings rate Net Saved green (positiveTone) in both Flutter and Android widgets',
      ],
      bugFixes: const [
        'Fixed Account groups using scheme.primary for positive bars/icons and scheme.tertiary for positive balances instead of positiveTone',
        'Fixed Categories using scheme.tertiary for positive net values and custom category colors for horizontal progress bars instead of positiveTone / error',
        'Fixed Android Top categories horizontal progress bars overriding semantic green/red with explicit category colors',
      ],
      notes: const [
        'Includes all 1.0.77 Android AppWidget parity upgrades, X/Y chart axes, 7-day bar chart, header subtitles, and picker previews.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.77',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.77',
    versionCode: 77,
    runtimeVersion: '1.0.77',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T18:15:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Redesigned all 17 Android home-screen widgets to match in-app Flutter HomeWidgetCard styling, typography, colors, and data math',
        'Removed widget configuration prompt on drop so every widget automatically follows the active app theme (Light, Dark/AMOLED, or System)',
        'Added dual Light and AMOLED Dark picker thumbnails at exact cell aspect ratios with realistic sample data',
        'Synced Top categories and Tag breakdown to signed net amounts sorted by absolute value, Account groups by account type sorted by balance, and full Pending review, Upcoming, and Credit utilization card rows',
        'Added left Y-axis labels, bottom X-axis date ticks (highlighting Now), dashed gridlines, zero baseline, and 30d high/low rows to Net worth trend',
        'Added 7-day spending bar chart with Y/X axes to Daily spending, header subtitles, eyebrow kickers, rounded currency pill chips, gradient capsule progress bars, dual-segment Weekend/Weekday split bars, and 7-day check/X no-spend streak circles',
      ],
      bugFixes: const [
        'Removed cluttering "Updated · tap for details" footer from fresh widgets and tightened row spacing to eliminate dead bottom margin',
        'Fixed Net worth trend headline coloring so negative net worth renders red while positive 30-day change badges stay green',
        'Fixed stale drawable-night-nodpi picker previews overriding custom widget thumbnails in dark mode',
        'Fixed tabular numeric right-edge clipping in compact and narrow home-screen widgets',
      ],
      notes: const [
        'All 17 widget layouts scale cleanly across Compact, Medium, Wide, and Large sizes while preserving privacy masking and deep links.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.76',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.76',
    versionCode: 76,
    runtimeVersion: '1.0.76',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T17:27:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Connected remaining bottom navigation bar and shared badge/subtitle colors to the active app theme colorScheme',
      ],
      bugFixes: const [],
      notes: const [
        'Selected tab icon in dark mode now uses scheme.primary; badges use scheme.error / scheme.onError.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.75',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.75',
    versionCode: 75,
    runtimeVersion: '1.0.75',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T17:01:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Unified top-left header icon colors across all Home widgets to match the active theme color',
        'Updated Categories and Account Groups amounts to show green for positive values and red for negative values',
        'Increased Account Groups progress bar thickness to match the Categories tile (8dp)',
      ],
      bugFixes: const [],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.74',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.74',
    versionCode: 74,
    runtimeVersion: '1.0.74',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T16:48:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        "Removed the 4-release limit in the in-app What's New sheet so you can scroll through the full release history",
      ],
      bugFixes: const [],
      notes: const [
        'Updated subtitle to "Full release history & improvements".',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.73',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.73',
    versionCode: 73,
    runtimeVersion: '1.0.73',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T16:40:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Optically centered the 1W adaptive app icon (0.91 scale) for even breathing room inside Android circle, squircle, and splash masks',
      ],
      bugFixes: const [],
      notes: const [
        'Applied v2 optical nudge to adaptive-icon.png and regenerated Android, iOS, web, and splash assets.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.72',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.72',
    versionCode: 72,
    runtimeVersion: '1.0.72',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T16:12:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Updated the Categories Home widget to show true signed net amounts per category (income/refunds minus expenses)',
      ],
      bugFixes: const [
        'Fixed negative category totals displaying as positive numbers and ensured tapping a category opens all matching records',
      ],
      notes: const [
        'Sorted categories by absolute net amount with proportional bars and color-coded +/- signs.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.71',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.71',
    versionCode: 71,
    runtimeVersion: '1.0.71',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T15:42:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Refined app icon padding (-5%) so the 1W mark sits cleanly inside Android circular masks without touching edges',
        'Fixed Android 12+ splash screen icon cropping with a dedicated safe-zone splash graphic',
      ],
      bugFixes: const [],
      notes: const [
        'Updated adaptive-icon.png (0.96 scale), splash-native.png (0.66 scale), and all platform assets.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.70',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.70',
    versionCode: 70,
    runtimeVersion: '1.0.70',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T13:52:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Fixed double-padding on Android adaptive app icon so the centered 1W mark displays at full, balanced size on home screens',
      ],
      bugFixes: const [],
      notes: const [
        'Updated adaptive-icon.png scale to 1.06 to account for ic_launcher.xml inset="16%" and regenerated Android, iOS, web, and splash assets.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.69',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.69',
    versionCode: 69,
    runtimeVersion: '1.0.69',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T12:55:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Centered the flared 1W app icon horizontally and adjusted its scale (-4%) for balanced padding across Android, iOS, web, and splash screens',
      ],
      bugFixes: const [],
      notes: const [
        'Updated adaptive foreground (0.75 scale), Google Play 512x512 icon, and feature graphic to match.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.68',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.68',
    versionCode: 68,
    runtimeVersion: '1.0.68',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T12:33:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Scaled the inner 1W ligature icon mark up by 15% for bolder home-screen visibility across Android, iOS, web, and splash screens',
      ],
      bugFixes: const [],
      notes: const [
        'Updated adaptive foreground safe-zone scale (0.782) and Google Play 512x512 icon asset to match.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.67',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.67',
    versionCode: 67,
    runtimeVersion: '1.0.67',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T01:29:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Matched the native splash screen background to the new #0A0B0E 1Wallet icon across Android, iOS, and web',
      ],
      bugFixes: const [],
      notes: const [
        'Resolved repository-wide Dart formatting checks for the BDD CI suite.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.66',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.66',
    versionCode: 66,
    runtimeVersion: '1.0.66',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T01:26:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Updated the displayed app name from 1wallet to 1Wallet across Android, iOS, and web',
      ],
      bugFixes: const [],
      notes: const [
        'Consistent 1Wallet branding across launcher labels, notification listener, iOS permission prompts, and web title.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.65',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.65',
    versionCode: 65,
    runtimeVersion: '1.0.65',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-27T01:17:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Refreshed 1Wallet app icon with the new flared 1W ligature design across Android, iOS, web, and Google Play',
      ],
      bugFixes: const [],
      notes: const [
        'Updated adaptive icon foreground and background (#0A0B0E) for crisp home-screen framing across all launcher shapes.',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.64',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.64',
    versionCode: 64,
    runtimeVersion: '1.0.64',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-26T13:52:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Automatically hides the Currency calculator widget on Home and in Widgets Gallery when only one currency is enabled',
      ],
      bugFixes: const [
        'Removed the Cash runway widget from Home, Widgets Gallery, and Android home-screen widgets',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.63',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.63',
    versionCode: 63,
    runtimeVersion: '1.0.63',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-26T13:10:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Redesigned Feature Guides & Workflows with live real-screen walkthroughs, animated cursor hover/click ripples, real account filtering, drawer reveals, and floating tooltips',
        'Added real BottomIslandNavBar + floating + FAB in walkthroughs with GlobalKey-accurate targeting',
      ],
      bugFixes: const [
        'Made Accounts cards more compact with balanced spacing and fixed overlapping drag handle and chevron',
        'Fixed Reduce Motion auto-skipping Step 1 in Feature Guides',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.62',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.62',
    versionCode: 62,
    runtimeVersion: '1.0.62',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-26T11:35:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'MCP dismiss_capture_candidates tool to clear pending capture review items after recording elsewhere',
      ],
      bugFixes: const [],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.61',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.61',
    versionCode: 61,
    runtimeVersion: '1.0.61',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-26T00:04:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Fixed MCP token cleanup refresh passing the wrapper result instead of the token list',
        'Removed unused drawer components and aligned root Dart SDK constraint to ^3.13.0',
        'Added behavioral unit test coverage for McpTokensController.cleanupInactive()',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.60',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.60',
    versionCode: 60,
    runtimeVersion: '1.0.60',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-25T23:14:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Prevented automatic sync conflict merges from silently overwriting concurrent edits to existing records or merchant rules',
        'Fixed zero-amount adjustment merges, signed baseAmount sums, planned-payment idempotency cloning, and cross-currency loan repayment fxRate in MCP',
        'Added contiguous backup chunk validation, query key sanitization, lease-loss error guarding, and tightened wallet_backups rule cap to 960 KiB',
        'Drained pending remote pulls in restore, stopped reading disallowed legacy user count fields, and refreshed MCP tokens from server after cleanup',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.59',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.59',
    versionCode: 59,
    runtimeVersion: '1.0.59',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-25T23:02:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Fail fast on unsigned release AAB builds and enforce ONEWALLET_REQUIRE_RELEASE_SIGNING in Play Store publish CI',
        'Aligned release-please manifest, mcp-host version, built-in release history, and Play Store changelogs to 1.0.59',
        'Added ITSAppUsesNonExemptEncryption to iOS Info.plist and automated release-metadata parity regression test',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.58',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.58',
    versionCode: 58,
    runtimeVersion: '1.0.58',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-25T12:10:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Local UI preferences (privacy mode, show-archived, home-widget layout/filters) no longer mark the ledger dirty or trigger cloud uploads',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.57',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.57',
    versionCode: 57,
    runtimeVersion: '1.0.57',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-25T11:49:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Resolved release blockers, security vulnerabilities, and data-corruption bugs across Flutter, PWA, MCP Host, Firebase Functions, and Firestore rules',
        'Added permanent Gherkin BDD and repo-wide regression test suites covering security, sync, currency, and config invariants',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.56',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.56',
    versionCode: 56,
    runtimeVersion: '1.0.56',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-25T09:35:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Fixed automatic and manual cloud Merge failing with "Local changes are waiting to be uploaded." by adding allowUnsyncedMerge and retrying if a notification arrives mid-merge',
        'Removed destructive Overwrite cloud / Use cloud copy override buttons so Data & Sync always merges changes',
        'Fixed AppInlineSpinner rendering as a tiny dot inside the Data & Sync status badge by adding a visible track ring and rounded stroke cap',
        'Skipped redundant cloud uploads in fullSync when opening Data & Sync or resuming with no unsynced local changes',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.55',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.55',
    versionCode: 55,
    runtimeVersion: '1.0.55',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-24T16:48:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Fixed top header bar turning gray on AMOLED (and across themes) after Sync navigation by setting GlassAppBar surfaceStyle to transparent and disabling automatic scroll-under blur',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.54',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.54',
    versionCode: 54,
    runtimeVersion: '1.0.54',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-24T16:15:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added MCP idempotencyKey/externalRef deduplication on create_transaction',
        'Added MCP bulk create_transactions, check_transaction_exists, and record_planned_payment_occurrence tools',
        'Added MCP match_account (last-4 suffix match without exposing encryptedDetails) and list_capture_candidates',
      ],
      bugFixes: const [
        'Verified strict read-only token rejection across every MCP write tool',
      ],
      notes: const [
        'expense and income require an active matching categoryId; transfer, card_payment, and adjustment may stay category-less',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.53',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.53',
    versionCode: 53,
    runtimeVersion: '1.0.53',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-24T14:55:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Fixed MCP server HTTP 500 FUNCTION_INVOCATION_FAILED on Vercel by upgrading Node engine to >=24 (resolving ERR_REQUIRE_ESM in jwks-rsa/jose while keeping firebase-admin v14)',
        'Replaced raw HTTP 500 Dio exception text in MCP Settings with a clear retry message',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.52',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.52',
    versionCode: 52,
    runtimeVersion: '1.0.52',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-24T13:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Fixed crash when opening Feature Guides & Workflows (/guides)',
        'Fixed duplicate key regression affecting Settings, MCP, and offline sign-out tiles',
        'Fixed 14px horizontal overflow on loan cards at narrow phone widths',
        'Removed leftover Resume your guide row from Settings',
      ],
      notes: const [
        'Refreshed README architecture diagrams and upgraded all GitHub Actions workflows to Node 24-compatible majors',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.51',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.51',
    versionCode: 51,
    runtimeVersion: '1.0.51',
    releaseType: 'patch',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-24T12:55:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Multi-track Google Play release pipeline deploying simultaneously to Production, Beta (Open testing), Alpha (Closed testing), and Internal testing',
      ],
      bugFixes: const [],
      notes: const [
        'Updated README with Google Play download badge and live workflow status badge',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.50',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.50',
    versionCode: 50,
    runtimeVersion: '1.0.50',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-24T11:25:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Dedicated inline Feature Guides & Workflows (/guides) with auto-playing sample walkthroughs and Open in app links',
        'Automatic always-merge Cloud Sync across phone, web, and MCP plus a manual Merge both copies button in Sync Details',
        'Per-token sliding-window rate limiting on the MCP endpoint (120 req/min)',
      ],
      bugFixes: const [
        'Enforced mandatory categoryId and strict field validation across all MCP write tools, plus FX rate calculation on cross-currency transfers',
        'Required at least one account during onboarding and removed startup/replay tour pop-ups',
        'Removed the legacy Import Statement screen in favor of MCP workflows',
        'Hardened Firestore rules (HTTPS-only update URLs), restricted SmsReceiver to BROADCAST_SMS, and cleaned legacy crypto logging',
      ],
      notes: const [
        'Upgraded 47 Flutter packages and all four JS workspaces (firebase-admin 14.7.0, firebase 13.5.1, typescript 7.1.2, vite 8.4.6) with 0 vulnerabilities',
        'Renamed Sync details & conflict resolution option in Settings to Sync details, and updated feedback label to admin',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.49',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.49',
    versionCode: 49,
    runtimeVersion: '1.0.49',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-24T00:28:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added MCP merge_transactions tool (and POST /v1/transactions/merge) to merge transactions from the same account and currency',
        'Added thorough MCP validation for income, expense, transfer, card payment, loan repayment, update, delete, and merge operations (category kind, archived records, currency, FX rate, and safe integer checks)',
      ],
      bugFixes: const [],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.48',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.48',
    versionCode: 48,
    runtimeVersion: '1.0.48',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-19T17:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Updated Android LaunchTheme styles for edge-to-edge display and API 31+ cutout handling (windowDrawsSystemBarBackgrounds=true and windowLayoutInDisplayCutoutMode=always)',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.47',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.47',
    versionCode: 47,
    runtimeVersion: '1.0.47',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-19T16:45:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Enabled Android edge-to-edge display across MainActivity, Flutter SystemChrome, and widget configuration screens',
        'Resolved PWA React render purity lint warnings and updated stale Flutter unit and widget tests',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.46',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.46',
    versionCode: 46,
    runtimeVersion: '1.0.46',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-11T15:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Matched MCP server exchange-rate lookups and multi-hop FX conversion to the in-app ledger engine',
      ],
      bugFixes: const [
        'Fixed MCP server account balances ignoring fee, interest_out, lent, investment_buy, interest_in, cashback, borrowed, and investment_sell transactions',
        'Fixed MCP multi-currency Cash conversion and excluded archived accounts from MCP net worth to match Android balances exactly',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.45',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.45',
    versionCode: 45,
    runtimeVersion: '1.0.45',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-11T12:45:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Connected live Spark-compatible Vercel MCP & API backend for Settings > MCP server across Android and Web',
      ],
      bugFixes: const [
        'Updated Web Hosting CSP and release config to connect directly to the live MCP endpoint',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.44',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.44',
    versionCode: 44,
    runtimeVersion: '1.0.44',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-10T23:50:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added Settings > MCP server with per-user expiring read/write tokens and Firebase MCP/API endpoints for AI assistants',
      ],
      bugFixes: const [
        'Loans now appear on Home by default with permanent Delete loan cleanup across loans, EMI plans, and linked accounts',
        'Fixed cross-currency EMI conversion, closed-loan paused EMI handling, and overdraft Manage navigation',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.43',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.43',
    versionCode: 43,
    runtimeVersion: '1.0.43',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-06T21:35:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Unified Archive and Delete in the account editor with per-type checkboxes for deleting transactions, planned payments, and linked loan records',
        'Reorganized Settings and added Balance out opening balances (in Account Editor and Settings) to convert opening balances into Uncategorized balancing transactions',
      ],
      bugFixes: const [
        'Removed sync and stale badges above/on Home Balance',
        'Fixed archived accounts & void records leaking into Net/Balance',
        'Fixed cross-device sync conflicts from UI-only preference changes',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.42',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.42',
    versionCode: 42,
    runtimeVersion: '1.0.42',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-06T19:20:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added a "Delete forever" action in the account editor that permanently removes an account and all of its records',
      ],
      bugFixes: const [
        'Fixed hard-deleted accounts still counting in totals because delete only soft-deleted them; Delete forever now purges the account, its transactions and its planned-payment templates',
        'Fixed purge leaving planned-payment templates behind, so a purged account could regenerate planned payments',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.41',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.41',
    versionCode: 41,
    runtimeVersion: '1.0.41',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-06T18:15:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Updated Home screen to stay uncluttered when synced while keeping Sync failed and pending change alerts visible',
      ],
      bugFixes: const [
        'Restored the floating BottomIslandNavBar on desktop and wide Web layouts so navigation matches Android consistently',
        'Made Google-signed-in Web sessions strictly read-only pull-only so stale browser caches cannot trigger two-version sync conflicts against Android',
        'Fixed Firebase Hosting Content Security Policy rules so Google profile avatars load cleanly on Web',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.40',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.40',
    versionCode: 40,
    runtimeVersion: '1.0.40',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-06T11:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added live sync status, last synced timestamps, and manual Sync now controls on Home and Settings across Android and Web PWA',
      ],
      bugFixes: const [
        'Fixed cross-client sync stalls where legacy user-document fields blocked atomic snapshot writes and cached reads hid newer cloud revisions',
        'Preserved offline/pending edits across transient Web PWA upload failures with automatic reconnect retry and clear conflict resolution choices',
        'Marked stale balances clearly when sync fails or conflicts occur, and aligned Web PWA card_payment and finished transaction filtering with Android',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.39',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.39',
    versionCode: 39,
    runtimeVersion: '1.0.39',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-05T19:45:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added Notification Access prompting during permission setup and in Device Permissions for Auto-Capture',
        'Turned Auto Capture into a hub screen with dedicated navigation to both SMS Auto-Capture and Notification Auto-Capture',
        'Moved Categories, Dashboard widgets, and Import statements from the sidebar drawer into Settings',
      ],
      bugFixes: const [],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.38',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.38',
    versionCode: 38,
    runtimeVersion: '1.0.38',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-05T18:52:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Retired legacy background update notification polling on Android so Play Store builds never show false "Update Available" notifications at launch',
        'Removed opaque panel backing behind the "Use offline" button and smoothed the login backdrop glow on AMOLED screens',
        'Fixed the Offline Mode sheet checkbox corner clipping, compact 320dp pinned actions and scrollbar clearance, and primary button contrast',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.37',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.37',
    versionCode: 37,
    runtimeVersion: '1.0.37',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-05T15:55:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Editing foreign-currency transactions and cross-currency transfers now preserves saved equivalent amounts instead of overwriting them with live FX rates',
        'Cross-currency transfers entered in the destination or a third currency now show the Charged field for the source account and update its balance on save',
        'Fixed cross-currency card payments and loan repayments so destination balances use the received amount',
        'Fixed single-currency cash accounts, calculator expressions, and manual FX rate updates',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.36',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.36',
    versionCode: 36,
    runtimeVersion: '1.0.36',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-04T23:59:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Smart single-message From → To transfer detection for bank alerts',
        'Regular liquid glass preset is now the default finish across the app',
        'Renamed Workflows to Automations in the navigation menu',
      ],
      bugFixes: const [
        'Fixed SMS and notification account matching so generic words like "card" no longer falsely match unrelated accounts (e.g. Oyster Card)',
        'Fixed Monzo notification capture, merchant extraction, balance-vs-amount parsing, and P2P incoming type detection',
        'Tag Breakdown now hides tags with a zero net total',
        'Fixed the App updates & version checking indicator rendering as an oval instead of a circle',
        'Removed the duplicate delete button in the Account Detail header and compacted Balance Income/Expense spacing',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.35',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.35',
    versionCode: 35,
    runtimeVersion: '1.0.35',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-12-04T21:58:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Removed top-of-screen banner popups and dismiss alerts across all screens',
      ],
      notes: const [
        'Actions such as dismissing review items, deleting records, and saving settings now complete quietly without a top banner',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.34',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.34',
    versionCode: 34,
    runtimeVersion: '1.0.34',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-30T14:55:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Redesigned all 18 Android launcher widgets with native responsive layouts',
        'Configurable light, dark, and system appearance for home screen widgets',
        'Widgets adopt app theme palettes, Inter typography, and purpose icons',
      ],
      bugFixes: const [
        'Resized launcher widgets dynamically re-layout without cropping',
        'Privacy mode and app lock reliably conceal widget snapshots',
        'Accurate ledger calculations without distorted trends or ratios',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.33',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.33',
    versionCode: 33,
    runtimeVersion: '1.0.33',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-29T00:39:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Credit card bill payments no longer count as expenses or Uncategorized',
        'Card bill payments still update both account balances correctly',
        'Editing a card bill payment now selects the Card tab',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.32',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.32',
    versionCode: 32,
    runtimeVersion: '1.0.32',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-28T23:50:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Google Play update popup appears whenever a new version is available',
        'Tags, categories and accounts on a record open History filtered to them',
      ],
      bugFixes: const [
        'Update checks no longer wait until the next day after an earlier check',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.31',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.31',
    versionCode: 31,
    runtimeVersion: '1.0.31',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-28T23:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Tapping Uncategorized in the Categories widget now lists those records in History',
        'Workflows and Calendar treat records whose category no longer exists as uncategorized',
      ],
      notes: const [
        'One-time fix: uncategorized expenses move to Miscellaneous > Uncategorized',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.30',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.30',
    versionCode: 30,
    runtimeVersion: '1.0.30',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-29T09:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Tapping a home widget opens History with the same period and filters it shows',
        'Categories and subcategories open History for that category and its time range',
        'Tags, savings rate, weekend split and spending spikes link to their records',
      ],
      bugFixes: const [
        'Category widget rolls deeper subcategories into their parent so totals match History',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.29',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.29',
    versionCode: 29,
    runtimeVersion: '1.0.29',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-28T21:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Workflows: removed templates that repeated Auto-tag by keywords or the Review inbox',
      ],
      notes: const ['Your saved automations are unchanged'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.28',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.28',
    versionCode: 28,
    runtimeVersion: '1.0.28',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-30T10:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Workflows: pick several accounts and categories, or skip some',
        'Workflows: match or skip tags, skip words and set a maximum amount',
        'Workflows can remove tags, with an Auto-remove tags template',
        'Workflows: match by source, weekday, date window or foreign currency',
        'Workflows: all keywords, starts with or exact match, append notes and stop later rules',
        'Workflows: reorder, duplicate and run all rules now, plus 7 new templates',
        'Tap a deleted account to see its records in History',
      ],
      bugFixes: const [
        'Archived accounts count in balances and reports again, following their include settings',
      ],
      notes: const [
        'Existing rules keep working; a single account filter becomes a one-item list',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.27',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.27',
    versionCode: 27,
    runtimeVersion: '1.0.27',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-29T15:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Workflows (Tools > Workflows): automations that tag, categorize, rename or flag records by keyword',
        'Delete a deleted account permanently, with all its records',
        'Feature guides and workflows merged into one Settings entry',
      ],
      bugFixes: const [
        'Updates use the Play Store update flow directly, with no extra popup',
        'Dashboard date and currency controls are larger again',
        'History filter buttons are 30% shorter',
      ],
      notes: const [
        'Automations change new records; turn on "Also update existing records" to apply them to history',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.26',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.26',
    versionCode: 26,
    runtimeVersion: '1.0.26',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-28T15:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Restore deleted accounts and loans from Settings > Deleted accounts',
        'Loans: part payment, pay off (foreclosure), close and reopen',
        'Archive or delete when removing an account',
        'Closed loans stay visible, greyed out',
      ],
      bugFixes: const [
        'Dashboard card controls always stay on the title line',
        'No empty gap in Balance when there is only one currency',
        'Manage button is 25% shorter',
        'Dialog buttons stay side by side instead of stacking',
        'Deleted accounts with history still count in totals and reports',
      ],
      notes: const ['Restored EMI plans stay paused until you resume them'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.25',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.25',
    versionCode: 25,
    runtimeVersion: '1.0.25',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-28T10:15:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Account color controls match your selection; tap the icon to change color',
      ],
      bugFixes: const [
        'Dashboard corner controls are 25% smaller and stay together on one line',
        'Planned cards and details keep category and due date above the schedule',
        'Planned account names use the accent color; day badges are removed',
        'Floating snackbars are replaced by inline feedback with Undo',
        'Update messages explain Google Play confirmation and installation',
      ],
      notes: const ['Google Play owns its consent and installation screens'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.24',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.24',
    versionCode: 24,
    runtimeVersion: '1.0.24',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-27T21:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Tag breakdown shows the net amount per tag, not just spending',
        'Home widget currency and date dropdowns are larger and easier to tap',
        'Active History filters are highlighted in the accent colour',
        'Hide from All accounts is now a toggle switch',
      ],
      bugFixes: const [
        'All accounts tiles are more compact and centre single balances',
        'Planned payment cards fit long names, skipped and due-soon labels neatly',
        'Loan details show the amount you\'ve actually repaid',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.23',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.23',
    versionCode: 23,
    runtimeVersion: '1.0.23',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-27T18:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Credit utilization shows total credit used across all cards',
      ],
      bugFixes: const [
        'Account groups widget redesigned with clearer spacing and icons',
        'Account deletion screen redesigned with step-by-step progress',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.22',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.22',
    versionCode: 22,
    runtimeVersion: '1.0.22',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-27T16:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'New update screen with a live download progress bar',
        'Updates install and restart automatically once downloaded',
        'Planned payment cards show schedule and account on one line, with notes below',
      ],
      bugFixes: const [
        'Update check runs only once a day, even after days away',
        'Skip next can no longer skip the same payment twice',
        'Loan history no longer counts skipped EMIs as repayments',
        'One-time plans read "One-time" instead of "Every 1 once"',
      ],
      notes: const ['Google Play still asks you to confirm an update once'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.21',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.21',
    versionCode: 21,
    runtimeVersion: '1.0.21',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-27T14:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Pull down in Review to scan the last day of SMS and notifications',
      ],
      bugFixes: const [
        'Confirmed or dismissed messages never return to Review on rescan',
      ],
      notes: const ['Only scans capture sources you have switched on'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.20',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.20',
    versionCode: 20,
    runtimeVersion: '1.0.20',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-27T14:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'No more repeated "Tour progress ... Cloud sync is unavailable" messages',
        'Tour progress syncs quietly in the background and waits for slow networks',
      ],
      notes: const ['Tour progress is always saved on your device first'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.19',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.19',
    versionCode: 19,
    runtimeVersion: '1.0.19',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-27T13:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Hide an account from the All accounts tile with a tick box',
        'More compact Review inbox cards with side-by-side chips',
      ],
      bugFixes: const [
        'Button labels always stay on one line',
        'Close and Delete account buttons sit side by side',
        'Balance tile date range and currency sit on the right',
      ],
      notes: const ['Confirm no longer wraps on narrow phones'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.18',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.18',
    versionCode: 18,
    runtimeVersion: '1.0.18',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-27T12:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Payday countdown, Next card bill and Unusual spending home widgets',
        'Compact calendar popup for custom date ranges',
        'Glass-styled buttons across the app',
      ],
      bugFixes: const [
        'Deleted accounts no longer reappear or get blocked by hidden plans',
        'Cleaner, aligned planned payment lists, details and summary',
        'Review and inbox notification card layout fixes',
      ],
      notes: const ['New widgets appear at the bottom of the dashboard'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.17',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.17',
    versionCode: 17,
    runtimeVersion: '1.0.17',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-26T01:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Unified interactive story tour with illuminated spotlight beacons',
        'Interactive Calendar forecast with next month preview and day sheet inspection',
        'Compact glass coach marks with inline live sample previews',
      ],
      bugFixes: const [
        'Non-optional guided onboarding flow cleanly advances across all core tabs',
        'Smooth bottom sheet presentation and day transaction breakdown in tour',
      ],
      notes: const ['Sample tour workflows are isolated and non-destructive'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.16',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.16',
    versionCode: 16,
    runtimeVersion: '1.0.16',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-26T00:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Compact interactive tours with real-screen spotlights and arrows',
        'Guides for plans, loans, forecasts, credentials and alert matching',
        'Safe sample workflows and replay controls in Settings',
      ],
      bugFixes: const [
        'Fresh offline wallets finish account setup before discovery',
        'Existing wallets stay free of unsolicited tour popups',
        'Improved small-screen, large-text and navigation layouts',
      ],
      notes: const ['Samples never save transactions or credentials'],
    ),
  ),
  AppUpdateRelease(
    id: '1.0.15',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.15',
    versionCode: 15,
    runtimeVersion: '1.0.15',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-25T20:30:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Planned payments show how much was spent or paid so far',
        'Offline wallets can sign out from Settings',
      ],
      bugFixes: const [
        'Compact planned and loan detail headers and summaries',
        'History filters in three columns; cleaner search bar',
        'Fixed login, onboarding and layouts at large text sizes',
      ],
      notes: const ['Clear glass is now the default finish'],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 52 * 1024 * 1024,
      sha256: '',
      architecture: 'universal',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.14',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.14',
    versionCode: 14,
    runtimeVersion: '1.0.14',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-23T21:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Google Play in-app updates: check and update inline directly inside the app',
        'Loan management: dedicated Pay EMI and custom repayment actions in Loan details',
      ],
      bugFixes: const [
        'Fixed loan repayment account selector to display loan accounts and balances',
        'Resolved double-counting of finished scheduled plan templates in ledger',
        'Fixed EMI plan recurrence limit loop and repayment history tracking',
      ],
      notes: const [
        'Reinforced double-entry ledger integrity for all loan operations',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 52 * 1024 * 1024,
      sha256: '',
      architecture: 'universal',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.13',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.13',
    versionCode: 13,
    runtimeVersion: '1.0.13',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-23T15:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Dynamic currency icons in selectors and account setup matching active currencies',
      ],
      bugFixes: const [
        'Fixed missing search bar and action glyphs by bundling Cupertino icons',
        'Fixed currency picker to display currency-specific symbols and icons instead of generic placeholders',
      ],
      notes: const [
        'Streamlined settings and navigation chrome for enhanced Google Play compliance',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 52 * 1024 * 1024,
      sha256: '',
      architecture: 'universal',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.12',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.12',
    versionCode: 12,
    runtimeVersion: '1.0.12',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-22T19:15:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Continuous multi-period date range navigation with responsive swipe and arrow controls',
      ],
      bugFixes: const [
        'Clean Review & Inbox statement cards: single-row action layout with Confirm Paid and Dismiss',
        'Fixed date range navigation getting stuck or resetting when swiping or clicking consecutively',
        'Enabled date filter navigation when transitioning from All Time filter in Transactions',
      ],
      notes: const [
        'Improved touch target accessibility and tactile haptic feedback for timeframe controls',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 52 * 1024 * 1024,
      sha256: '',
      architecture: 'universal',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.11',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.11',
    versionCode: 11,
    runtimeVersion: '1.0.11',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-22T16:20:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Streamlined repository architecture with optimized APK build and bundle footprint',
        'Performance enhancements across home dashboard and ledger selectors',
      ],
      bugFixes: const [
        'Removed redundant prototype dependencies and unreferenced legacy components',
        'Cleaned up unbundled font binaries and unused platform reload utilities',
      ],
      notes: const [
        'Over 100 MB of legacy clutter and obsolete scripts pruned from source repository',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 52 * 1024 * 1024,
      sha256: '',
      architecture: 'universal',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.10',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.10',
    versionCode: 10,
    runtimeVersion: '1.0.10',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-22T13:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Added Today date filter option across transactions and home widgets',
        'Interactive left/right arrow navigation (< Period >) on date range dropdown pill',
        'Horizontal swipe gesture support on date filter to seamlessly step between time periods',
      ],
      bugFixes: const [
        'Resolved sign out failure and session teardown across multiple user profiles',
        'Fixed Confirm Paid button right alignment in Statement Ready notification cards',
        'Removed update checker, update banners, and install buttons from Changelog window',
      ],
      notes: const [
        'Streamlined Review & Inbox notification cards and button responsiveness',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 58 * 1024 * 1024,
      sha256: '',
      architecture: 'arm64-v8a',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.9',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.9',
    versionCode: 9,
    runtimeVersion: '1.0.9',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-19T22:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Dedicated in-app Changelog screen accessible via Settings',
        'Direct quick-action controls for SMS, notifications, and diagnostics in Review queue',
        'Optimized clear glass optics with 0.5px blur and high-contrast readability',
      ],
      bugFixes: const [
        'Stabilized recent records animation container and eliminated height jumping',
        'Eliminated see-through dropdown transparency across menus and popups',
        'Refined promotional card alignment and mathematically centered pill badges',
      ],
      notes: const [
        'Automated release changelog packaging for Google Play Store deployments',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 58 * 1024 * 1024,
      sha256: '',
      architecture: 'arm64-v8a',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.8',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.8',
    versionCode: 8,
    runtimeVersion: '1.0.8',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-19T21:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Enhanced Google Play release pipeline and deployment configurations',
        'Refined privacy controls and high-fidelity glass design enhancements',
        'Offline-first personal finance with double-entry ledger accuracy',
      ],
      bugFixes: const [
        'Fixed background sync lifecycle handlers and token management',
        'Resolved layout overflows and polished typography alignment',
      ],
      notes: const [
        'Production release for Google Play Store with end-to-end ledger encryption',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 58 * 1024 * 1024,
      sha256: '',
      architecture: 'arm64-v8a',
    ),
  ),
  AppUpdateRelease(
    id: '1.0.0',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.0.0',
    versionCode: 1,
    runtimeVersion: '1.0.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 1,
    publishedAt: '2026-11-01T00:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Initial public release of 1Wallet on Google Play',
        'Offline-first personal finance with double-entry ledger accuracy',
        'Biometric authentication and AES-256 local encryption',
      ],
      bugFixes: const [],
      notes: const ['Welcome to 1Wallet!'],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 58 * 1024 * 1024,
      sha256: '',
      architecture: 'arm64-v8a',
    ),
  ),
  AppUpdateRelease(
    id: '2.1.106',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.106',
    versionCode: 201106,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-10-25T12:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Standardized date filters across home screen tiles: `This week`, `This month`, `30 days`, `6 months`, `1 year`',
        'Top-left tile icons are now interactive shortcuts to respective management and history screens',
        'Multi-tag filtering support and unified search in transaction history',
      ],
      bugFixes: const [
        'Fixed card statement confirm-paid payment cycles and notifications',
        'Suppressed floating snackbar and notification overlay popups',
        'Fixed transaction account selector to avoid unintended default selection',
      ],
      notes: const [
        'Morphe Manager-inspired update screen with full timeline changelog, version transition, and progress ring',
        'Full-width action buttons and pull-to-refresh changelog timeline',
      ],
    ),
    apk: ApkMetadata(
      downloadUrl: '',
      fileName: 'app-release.apk',
      sizeBytes: 58 * 1024 * 1024,
      sha256: '',
      architecture: 'arm64-v8a',
    ),
  ),
  AppUpdateRelease(
    id: '2.1.105',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.105',
    versionCode: 201105,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-10-20T10:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Multi-currency cash account opening balances support',
        'Smooth number transitions and animated home net balance counter',
      ],
      bugFixes: const [
        'Fixed balance display glitch during rapid currency switching',
        'Added missing Android drawable imports and resolved crash on cold launch',
      ],
      notes: const [
        'Safety guard blocking account deletion when linked to active recurring plans',
        'Preserved historical transactions upon cash account deletion',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.102',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.102',
    versionCode: 201102,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-10-14T08:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Universal bank-agnostic PDF statement parser with auto-recovery and password detection',
        'Value Date and opening balance delta tracking for PDF imports',
      ],
      bugFixes: const [
        'Fixed calendar day selection and modal sheet clipping on AMOLED and desktop layouts',
        'Aligned transaction card horizontal width with accounts cards across compact layouts',
      ],
      notes: const [
        'Isolated user backup sessions and instant startup performance enhancements',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.101',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.101',
    versionCode: 201101,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-10-08T18:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Optimized SMS parser cache to avoid re-reading past statements',
      ],
      bugFixes: const [
        'Resolved data loss on force stop and phone lag caused by inbox scan disk thrashing',
      ],
      notes: const [
        'Memory footprint reduced by 30% during background batch scans',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.100',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.100',
    versionCode: 201100,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-10-08T12:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Liquid Glass UI framework with minimal, standard, and crystal refractive modes',
        'Comprehensive multi-account grid with live balances and quick transfers',
        'Multi-transaction merge in history and SMS duplicate inspection',
      ],
      bugFixes: const [
        'Optimized regular expressions and memoized selectors to eliminate UI thread lag',
      ],
      notes: const ['Added over 380 unit and widget integration tests'],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.99',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.99',
    versionCode: 201099,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-10-07T14:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Delete account option with comprehensive cloud and local data wipe in settings',
      ],
      bugFixes: const [
        'Prevented orphaned recurring transaction plans when deleting user accounts',
      ],
      notes: const [
        'Immediate biometric confirmation required for account termination',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.96',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.96',
    versionCode: 201096,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-30T22:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Enhanced credit card bill and due date notifications with review inbox quick actions',
      ],
      bugFixes: const [
        'Fixed notification background action intents and tap navigation',
      ],
      notes: const [
        'Smart reminder threshold calculation based on user billing history',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.95',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.95',
    versionCode: 201095,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-30T19:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Redesigned credit card billing section with dedicated card and GlassCard day picker',
      ],
      bugFixes: const [
        'Fixed statement cycle end dates for months with fewer than 31 days',
      ],
      notes: const ['Fluid glass card animations on selection'],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.93',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.93',
    versionCode: 201093,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-30T16:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'True linear scroll fade mask across all screens for seamless liquid top bars',
        'Calendar day-of-month picker for card billing cycles and due dates',
      ],
      bugFixes: const [
        'Tightened top scroll fade height to 12px across all views',
      ],
      notes: const [
        'Optimized shader mask evaluation for low-end GPU performance',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.92',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.92',
    versionCode: 201092,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-30T13:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Header scroll gradient dynamic tinting',
        'Card urgency stripe for overdue and near-due payments',
        'Categories drill-down breakdown in monthly reports',
      ],
      bugFixes: const ['Fixed filter state persistence across tab switches'],
      notes: const [
        'Color-coded urgency stripes: green, amber, and alert crimson',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.91',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.91',
    versionCode: 201091,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-30T09:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Live Firebase cloud verification before syncing ledger mutations',
      ],
      bugFixes: const [
        'Fixed notification routing to review inbox on cold start',
        'Eliminated repeated update alerts when on latest build',
        'Added download cancel guard and concurrency protection',
      ],
      notes: const ['Zero background battery drain from update checker loop'],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.86',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.86',
    versionCode: 201086,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-27T18:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Dynamic island bar transitions with tight 200ms spring animations',
      ],
      bugFixes: const [
        'Resolved page swiping friction and applied clamping physics to horizontal pagers',
      ],
      notes: const [
        'Snappy navigation responsiveness across all mobile form factors',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.85',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.85',
    versionCode: 201085,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-27T14:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Pure black AMOLED mode for cards and bottom navigation bar',
      ],
      bugFixes: const [
        'Fixed dark tint glass color consistency on OLED panels',
        'Centered floating action button within island bar',
      ],
      notes: const [
        'Saves up to 15% battery on OLED devices in true black mode',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.84',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.84',
    versionCode: 201084,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-27T10:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Liquid Glass dropdown menus across add-record and transaction history',
      ],
      bugFixes: const [
        'Optimized shader compilation during dropdown open animation',
      ],
      notes: const [
        'Eliminated dropped frames during account and category selection',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.82',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.82',
    versionCode: 201082,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-26T21:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Glass configuration settings: refractive index, blur radius, tint opacity',
        'AMOLED card outlines for crisp contrast in dark environments',
      ],
      bugFixes: const [
        'Resolved calendar island FAB collision on narrow viewports',
      ],
      notes: const [
        'Custom glass shader adjustments saved locally in user preferences',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.79',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.79',
    versionCode: 201079,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-26T17:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Adopted shared Liquid Glass UI widgets library across entire application',
      ],
      bugFixes: const [
        'Fixed cloud overwrite conflicts during simultaneous multi-device sync',
        'Standardized button actions and back handlers',
      ],
      notes: const [
        'Streamlined widget architecture reducing code duplication by 25%',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.76',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.76',
    versionCode: 201076,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-26T14:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Early theme mode boot sequence preventing bright white flash on startup',
      ],
      bugFixes: const [
        'Enforced dark transparent glass default for app island & home avatar circle',
        'Cleaned accent color logic for dynamic Material You palettes',
      ],
      notes: const ['Smooth splash screen fade into selected theme'],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.72',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.72',
    versionCode: 201072,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-26T11:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Complete liquid glass rewrite of the history page and transaction rows',
      ],
      bugFixes: const [
        'Fixed date separator alignment and sticky month header rendering',
      ],
      notes: const [
        'Smooth list physics with zero jitter during fast scrolling',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.66',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.66',
    versionCode: 201066,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-26T08:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Unified navigation chrome with GlassAppBar and integrated back navigation',
      ],
      bugFixes: const ['Resolved settings screen overflow on narrow screens'],
      notes: const ['Standardized app bar heights and touch target padding'],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.60',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.60',
    versionCode: 201060,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-22T16:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Endless scrolling on balance trend chart with zoom levels: 1W, 1M, 3M, 6M, 1Y, ALL',
        'Virtual viewport panning for smooth historical balance inspection',
      ],
      bugFixes: const [
        'Fixed balance calculation to accurately match projected calendar balances',
      ],
      notes: const [
        'Interactive scrub line showing exact historical net worth',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.1.0',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.1.0',
    versionCode: 201000,
    runtimeVersion: '2.1.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 200000,
    publishedAt: '2026-09-15T12:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Universal bank-agnostic PDF statement parser with password auto-detection',
        'Value Date and opening balance delta tracking for PDF statement imports',
        'Automatic recurring payment schedule detection from transaction history',
      ],
      bugFixes: const [
        'Fixed multi-currency exchange rate rounding errors',
        'Resolved transaction list duplicate entries on rapid sync',
      ],
      notes: const [
        'Major milestone release introducing bank PDF ingestion and recurring scheduler v2',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '2.0.0',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '2.0.0',
    versionCode: 200000,
    runtimeVersion: '2.0.0',
    releaseType: 'major',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-09-01T12:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Complete Flutter 3 architecture rewrite with Material You and Riverpod',
        'Automated SMS and notification transaction capture engine',
        'Credit cards and Loan EMI tracking modules',
        'Biometric authentication (Fingerprint & Face Unlock) with AES-256 local encryption',
      ],
      bugFixes: const [
        'Fixed background notification sync and system permission handling',
      ],
      notes: const [
        'Initial 2.0 release marking complete transition to modern native Flutter stack',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.6.12',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.6.12',
    versionCode: 1061200,
    runtimeVersion: '1.6.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-16T15:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Ultimate scheduling engine: custom recurrence intervals and weekend posting rules',
      ],
      bugFixes: const [
        'Fixed recurring payment reminder notifications upon device reboot',
      ],
      notes: const ['Optimized background alarm manager triggers'],
    ),
  ),
  AppUpdateRelease(
    id: '1.6.10',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.6.10',
    versionCode: 1061000,
    runtimeVersion: '1.6.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-14T18:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Real-time auto-sync engine with multi-client delta hashing',
      ],
      bugFixes: const [
        'Fixed skipped recurring payments calculation in cashflow forecasts',
      ],
      notes: const [
        'Conflict-free replicated data types for offline ledger editing',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.6.8',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.6.8',
    versionCode: 1060800,
    runtimeVersion: '1.6.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-14T14:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [],
      bugFixes: const [
        'Updated Firestore collection security rules for seamless multi-tier backups',
      ],
      notes: const ['Hardened cloud authentication session validation'],
    ),
  ),
  AppUpdateRelease(
    id: '1.6.6',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.6.6',
    versionCode: 1060600,
    runtimeVersion: '1.6.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-14T10:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Hierarchical category taxonomy with nested subcategories and custom icon picker',
      ],
      bugFixes: const [
        'Fixed category search matching across deeply nested child items',
      ],
      notes: const ['Automated migration for existing category assignments'],
    ),
  ),
  AppUpdateRelease(
    id: '1.6.4',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.6.4',
    versionCode: 1060400,
    runtimeVersion: '1.6.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-13T16:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Background application update notification dispatch on device startup',
      ],
      bugFixes: const [
        'Fixed startup freeze on Android 14 devices caused by synchronous shared preferences',
      ],
      notes: const [
        'Hardened Android release pipeline and Proguard obfuscation rules',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.6.0',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.6.0',
    versionCode: 1060000,
    runtimeVersion: '1.6.0',
    releaseType: 'major',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-03T12:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Comprehensive multi-account net summaries and aggregated balance overview',
        'Swipe-to-navigate drawer menu with instant route switching',
      ],
      bugFixes: const ['Resolved drawer duplicate navigation history bug'],
      notes: const [
        'Stable 1.6.0 release introducing full accounts management suite',
      ],
    ),
  ),
  AppUpdateRelease(
    id: '1.5.0',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.5.0',
    versionCode: 1050000,
    runtimeVersion: '1.5.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-02T12:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Interactive loan manager with amortization table calculations and EMI reminders',
        'Real-time multi-currency exchange rate conversions',
      ],
      bugFixes: const [],
      notes: const ['Introduced progressive web app companion shell'],
    ),
  ),
  AppUpdateRelease(
    id: '1.4.0',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.4.0',
    versionCode: 1040000,
    runtimeVersion: '1.4.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-01T18:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Android update channel recovery and automated OTA self-healing',
        'Swipe gesture sensitivity calibration for tab navigation',
      ],
      bugFixes: const [
        'Fixed update download stalled connections on unstable Wi-Fi',
      ],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.3.0',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.3.0',
    versionCode: 1030000,
    runtimeVersion: '1.3.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-01T14:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Beta update channel subscription support in settings',
        'Patch train release distribution system',
      ],
      bugFixes: const [],
      notes: const [],
    ),
  ),
  AppUpdateRelease(
    id: '1.2.2',
    platform: 'android',
    channel: 'stable',
    status: 'published',
    versionName: '1.2.2',
    versionCode: 1020200,
    runtimeVersion: '1.2.0',
    releaseType: 'full',
    requirement: 'optional',
    mandatory: false,
    minimumSupportedVersionCode: 100000,
    publishedAt: '2026-06-01T10:00:00.000Z',
    changelog: Changelog(
      newFeatures: const [
        'Native OTA update manager with SHA-256 package verification',
        'Integrated CMake codegen pipeline for high-performance cryptographic operations',
      ],
      bugFixes: const [],
      notes: const ['Foundational mobile update release pipeline'],
    ),
  ),
];

class AppUpdateState {
  final UpdateStatus status;
  final AppUpdateRelease? latestRelease;
  final AppUpdateRelease? currentRelease;
  final List<AppUpdateRelease> allReleases;
  final String currentVersionName;
  final int currentVersionCode;
  final double progress;
  final int bytesWritten;
  final int bytesExpected;
  final String? errorMessage;
  final String? notificationWarning;
  final String? downloadedApkPath;

  AppUpdateState({
    this.status = UpdateStatus.idle,
    this.latestRelease,
    this.currentRelease,
    this.allReleases = const [],
    this.currentVersionName = '',
    this.currentVersionCode = 0,
    this.progress = 0.0,
    this.bytesWritten = 0,
    this.bytesExpected = 0,
    this.errorMessage,
    this.notificationWarning,
    this.downloadedApkPath,
  });

  AppUpdateState copyWith({
    UpdateStatus? status,
    AppUpdateRelease? latestRelease,
    AppUpdateRelease? currentRelease,
    List<AppUpdateRelease>? allReleases,
    String? currentVersionName,
    int? currentVersionCode,
    double? progress,
    int? bytesWritten,
    int? bytesExpected,
    String? errorMessage,
    String? notificationWarning,
    String? downloadedApkPath,
    bool clearLatestRelease = false,
    bool clearCurrentRelease = false,
    bool clearErrorMessage = false,
    bool clearNotificationWarning = false,
    bool clearDownloadedApkPath = false,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      latestRelease: clearLatestRelease
          ? null
          : latestRelease ?? this.latestRelease,
      currentRelease: clearCurrentRelease
          ? null
          : currentRelease ?? this.currentRelease,
      allReleases: allReleases ?? this.allReleases,
      currentVersionName: currentVersionName ?? this.currentVersionName,
      currentVersionCode: currentVersionCode ?? this.currentVersionCode,
      progress: progress ?? this.progress,
      bytesWritten: bytesWritten ?? this.bytesWritten,
      bytesExpected: bytesExpected ?? this.bytesExpected,
      errorMessage: clearErrorMessage
          ? null
          : errorMessage ?? this.errorMessage,
      notificationWarning: clearNotificationWarning
          ? null
          : notificationWarning ?? this.notificationWarning,
      downloadedApkPath: clearDownloadedApkPath
          ? null
          : downloadedApkPath ?? this.downloadedApkPath,
    );
  }
}

class AppUpdateProvider extends StateNotifier<AppUpdateState> {
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 5),
    ),
  );
  CancelToken? _downloadCancelToken;
  DateTime? _lastCheckedAt;
  final Future<void> Function(String)? _notifyUpdate;

  AppUpdateProvider({Future<void> Function(String)? notifyUpdate})
    // ignore: prefer_initializing_formals
    : _notifyUpdate = notifyUpdate,
      super(AppUpdateState()) {
    _init();
  }

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  Future<void> _clearOldUpdates() async {
    try {
      final dir = await getTemporaryDirectory();
      if (await dir.exists()) {
        final files = dir.listSync();
        for (final file in files) {
          if (file is File && file.path.toLowerCase().endsWith('.apk')) {
            await file.delete();
          }
        }
      }
    } catch (error) {
      debugPrint('Update APK cleanup failed: ${error.runtimeType}');
    }
  }

  Future<void> _init() async {
    await _clearOldUpdates();
    if (!mounted) return;
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentCode = int.tryParse(packageInfo.buildNumber) ?? 0;
      final currentName = packageInfo.version;
      if (mounted) {
        state = state.copyWith(
          currentVersionName: currentName,
          currentVersionCode: currentCode,
          allReleases: kBuiltInReleaseHistory,
          status: UpdateStatus.idle,
        );
      }
    } catch (_) {
      if (mounted) {
        state = state.copyWith(
          allReleases: kBuiltInReleaseHistory,
          status: UpdateStatus.idle,
        );
      }
    }
  }

  Future<void> checkForUpdates({bool force = false}) async {
    try {
      if (Firebase.apps.isEmpty) {
        state = state.copyWith(
          status: UpdateStatus.idle,
          allReleases: kBuiltInReleaseHistory,
        );
        return;
      }
    } catch (_) {
      state = state.copyWith(
        status: UpdateStatus.idle,
        allReleases: kBuiltInReleaseHistory,
      );
      return;
    }

    if (!force &&
        _lastCheckedAt != null &&
        DateTime.now().difference(_lastCheckedAt!) < const Duration(hours: 6)) {
      return;
    }

    state = state.copyWith(
      status: UpdateStatus.checking,
      clearErrorMessage: true,
      clearNotificationWarning: true,
      clearDownloadedApkPath: true,
    );

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersionCode = int.tryParse(packageInfo.buildNumber) ?? 0;
      final currentVersionName = packageInfo.version;
      state = state.copyWith(
        currentVersionName: currentVersionName,
        currentVersionCode: currentVersionCode,
      );

      final currentReleaseFuture = _releaseForVersionCode(currentVersionCode);

      final channelDocFuture = () async {
        try {
          return await _firestore
              .collection('appUpdates/android/channels')
              .doc('stable')
              .get()
              .timeout(const Duration(seconds: 4));
        } catch (_) {
          return null;
        }
      }();

      final results = await Future.wait([
        currentReleaseFuture,
        channelDocFuture,
      ]);
      final currentRelease = results[0] as AppUpdateRelease?;
      final channelDoc = results[1] as DocumentSnapshot?;

      final allReleases = kBuiltInReleaseHistory;

      int? latestVersionCode;
      String latestReleaseId = '';
      String rawVersionName = '';
      AppUpdateRelease? candidateRelease;

      if (channelDoc != null && channelDoc.exists) {
        final data = channelDoc.data() as Map<String, dynamic>?;
        if (data != null) {
          latestVersionCode = _nullableIntValue(data['latestVersionCode']);
          latestReleaseId = _stringValue(data['latestReleaseId']);
          rawVersionName = _stringValue(
            data['latestVersionName'] ?? data['versionName'],
          );
          if (latestVersionCode != null) {
            try {
              candidateRelease = await _releaseForVersionCode(
                latestVersionCode,
                releaseId: latestReleaseId,
              );
            } catch (error) {
              debugPrint('Release lookup failed: ${error.runtimeType}');
            }
          }
        }
      }

      if (latestVersionCode == null) {
        _lastCheckedAt = DateTime.now();
        state = state.copyWith(
          status: UpdateStatus.idle,
          currentRelease: currentRelease,
          allReleases: allReleases,
          clearCurrentRelease: currentRelease == null,
          clearLatestRelease: true,
        );
        return;
      }
      final latestName = candidateRelease?.versionName.isNotEmpty == true
          ? candidateRelease!.versionName
          : rawVersionName;

      final isNewer = isReleaseNewer(
        latestVersionCode: latestVersionCode,
        latestVersionName: latestName,
        currentVersionCode: currentVersionCode,
        currentVersionName: currentVersionName,
      );

      if (isNewer) {
        final release =
            candidateRelease ??
            AppUpdateRelease.fromJson(
              latestReleaseId.isNotEmpty
                  ? latestReleaseId
                  : 'stable-$latestVersionCode',
              {
                'versionName': rawVersionName.isNotEmpty
                    ? rawVersionName
                    : 'v$latestVersionCode',
                'versionCode': latestVersionCode,
                'platform': 'android',
                'channel': 'stable',
                'status': 'published',
                'publishedAt': DateTime.now().toIso8601String(),
                'changelog': {
                  'newFeatures': ['New update is available to install.'],
                  'bugFixes': <String>[],
                  'notes': <String>[],
                },
              },
            );

        _lastCheckedAt = DateTime.now();
        await publishAvailableRelease(
          release,
          currentRelease: currentRelease,
          allReleases: allReleases,
        );
        return;
      }

      _lastCheckedAt = DateTime.now();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('cached_latest_release_json');
      } catch (error) {
        debugPrint(
          'Failed to clear cached release metadata: ${error.runtimeType}',
        );
      }
      state = state.copyWith(
        status: UpdateStatus.idle,
        currentRelease: currentRelease ?? candidateRelease,
        allReleases: allReleases,
        clearCurrentRelease: currentRelease == null && candidateRelease == null,
        clearLatestRelease: true,
      );
    } catch (_) {
      _lastCheckedAt = null;
      state = state.copyWith(
        status: UpdateStatus.idle,
        clearErrorMessage: true,
        allReleases: state.allReleases.isNotEmpty
            ? state.allReleases
            : kBuiltInReleaseHistory,
      );
    }
  }

  @protected
  Future<void> publishAvailableRelease(
    AppUpdateRelease release, {
    AppUpdateRelease? currentRelease,
    required List<AppUpdateRelease> allReleases,
  }) async {
    if (!mounted) return;
    state = state.copyWith(
      status: UpdateStatus.idle,
      latestRelease: release,
      currentRelease: currentRelease,
      allReleases: allReleases,
      clearCurrentRelease: currentRelease == null,
      clearErrorMessage: true,
      clearNotificationWarning: true,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'cached_latest_release_json',
        jsonEncode(release.toJson()),
      );
    } catch (error) {
      debugPrint('Failed to cache release metadata: ${error.runtimeType}');
    }
    // Notification delivery is optional; only deliver if custom handler was supplied.
    if (_notifyUpdate != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!mounted) return;
        await prefs.reload();
        if (!mounted) return;
        const notificationKey = 'lastNotifiedVersionCode.stable';
        final lastNotifiedVersionCode = prefs.getInt(notificationKey) ?? 0;
        if (release.versionCode > lastNotifiedVersionCode) {
          await _notifyUpdate(release.versionName);
          if (!mounted) return;
          if (!await prefs.setInt(notificationKey, release.versionCode)) {
            throw StateError('Could not record update notification delivery.');
          }
        }
      } catch (error, stack) {
        developer.log(
          'Could not deliver the update notification',
          name: 'AppUpdateProvider',
          error: error,
          stackTrace: stack,
        );
        if (!mounted) return;
        state = state.copyWith(
          notificationWarning: 'The update notification could not be shown. You can still download and install the update here.',
        );
      }
    }
  }

  static bool isReleaseNewer({
    required int latestVersionCode,
    required String latestVersionName,
    required int currentVersionCode,
    required String currentVersionName,
  }) {
    final cleanLatest = _cleanVersion(latestVersionName);
    final cleanCurrent = _cleanVersion(currentVersionName);

    // 1. If semantic versions match, it's definitely the current version (no update)
    if (cleanLatest.isNotEmpty &&
        cleanCurrent.isNotEmpty &&
        cleanLatest == cleanCurrent) {
      return false;
    }

    // 2. Transition guard: moving from legacy 200xxxx series (e.g. 2.1.146) to 210xxxx series (e.g. 2.1.51)
    if (latestVersionCode >= 2100000 &&
        currentVersionCode > 0 &&
        currentVersionCode < 2100000) {
      return true;
    }

    // 3. Semantic version comparison (e.g. 2.1.52 > 2.1.51, 2.2.00 > 2.1.99, 3.0.00 > 2.9.99, 10.0.00 > 9.9.99)
    final semverCmp = _compareSemanticVersions(cleanLatest, cleanCurrent);
    if (semverCmp != null) {
      return semverCmp > 0;
    }

    // 4. Normalized versionCode fallback (handles ABI split offset: arm64 adds 2000, armv7 adds 1000, etc.)
    final normCurrent = _normalizeVersionCode(currentVersionCode);
    final normLatest = _normalizeVersionCode(latestVersionCode);
    return normLatest > normCurrent;
  }

  static String _cleanVersion(String v) {
    return v.trim().replaceFirst(RegExp(r'^[vV]'), '');
  }

  static int? _compareSemanticVersions(String v1, String v2) {
    if (v1.isEmpty || v2.isEmpty) return null;
    final parts1 = v1.split('.').map((p) => int.tryParse(p) ?? -1).toList();
    final parts2 = v2.split('.').map((p) => int.tryParse(p) ?? -1).toList();
    if (parts1.any((p) => p == -1) || parts2.any((p) => p == -1)) {
      return null;
    }
    final maxLength = parts1.length > parts2.length
        ? parts1.length
        : parts2.length;
    for (int i = 0; i < maxLength; i++) {
      final p1 = i < parts1.length ? parts1[i] : 0;
      final p2 = i < parts2.length ? parts2[i] : 0;
      if (p1 > p2) return 1;
      if (p1 < p2) return -1;
    }
    return 0;
  }

  static String formatDisplayBuild(String versionName, int fallbackCode) {
    final clean = _cleanVersion(versionName);
    final parts = clean.split('.');
    if (parts.length >= 3) {
      final major = int.tryParse(parts[0]);
      final minor = int.tryParse(parts[1]);
      final patch = int.tryParse(parts[2]);
      if (major != null && minor != null && patch != null) {
        return '${major * 1000 + minor * 100 + patch}';
      }
    }
    if (fallbackCode > 0) {
      if (fallbackCode >= 2100000) {
        final codeWithoutOffset = fallbackCode - 2100000;
        final normalized = codeWithoutOffset >= 2000
            ? codeWithoutOffset - 2000
            : codeWithoutOffset;
        if (normalized > 0) return '$normalized';
      }
      return '$fallbackCode';
    }
    return 'Unknown';
  }

  static int _normalizeVersionCode(int code) {
    if (code >= 2000000) {
      final offset = code - 2000000;
      return 2000000 + (offset % 1000);
    }
    if (code >= 1000000) {
      final offset = code - 1000000;
      return 1000000 + (offset % 1000);
    }
    return code;
  }

  Future<AppUpdateRelease?> _releaseForVersionCode(
    int versionCode, {
    String? releaseId,
  }) async {
    if (versionCode <= 0) return null;
    final ids = <String>[
      if (releaseId != null && releaseId.trim().isNotEmpty) releaseId.trim(),
      'stable-$versionCode',
      versionCode.toString(),
    ];

    try {
      for (final id in ids.toSet()) {
        final releaseDoc = await _firestore
            .collection('appUpdates/android/releases')
            .doc(id)
            .get();
        if (!releaseDoc.exists) continue;
        return AppUpdateRelease.fromFirestore(releaseDoc);
      }
      return null;
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') return null;
      rethrow;
    }
  }

  Future<void> downloadUpdate() async {
    if (state.status == UpdateStatus.downloading) return;
    if (state.latestRelease?.apk == null) return;

    _downloadCancelToken?.cancel();
    _downloadCancelToken = CancelToken();

    state = state.copyWith(
      status: UpdateStatus.downloading,
      progress: 0.0,
      bytesWritten: 0,
      bytesExpected: state.latestRelease!.apk!.sizeBytes,
      clearErrorMessage: true,
      clearDownloadedApkPath: true,
    );

    final apk = state.latestRelease!.apk!;
    final safeFileName = apk.fileName.trim();
    if (!RegExp(r'^[A-Za-z0-9._-]{1,156}\.apk$').hasMatch(safeFileName) ||
        safeFileName.contains('..')) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: 'Update package filename is invalid.',
      );
      return;
    }

    try {
      final dir = await getTemporaryDirectory();
      final savePath = '${dir.path}/$safeFileName';

      await _dio.download(
        apk.downloadUrl,
        savePath,
        cancelToken: _downloadCancelToken,
        onReceiveProgress: (received, total) {
          if (total != -1) {
            state = state.copyWith(
              progress: received / total,
              bytesWritten: received,
              bytesExpected: total,
            );
          }
        },
      );

      // -----------------------------------------------------------------------
      // SHA-256 integrity check — verify the downloaded file matches the hash
      // stored in Firestore before allowing installation.
      // -----------------------------------------------------------------------
      state = state.copyWith(progress: 1.0);

      final downloadedFile = File(savePath);
      final fileBytes = await downloadedFile.readAsBytes();
      final computedHash = sha256.convert(fileBytes).toString();

      // Normalise: Firestore value may include a 'sha256:' prefix.
      final expectedHash = apk.sha256.startsWith('sha256:')
          ? apk.sha256.substring('sha256:'.length)
          : apk.sha256;

      if (computedHash != expectedHash) {
        // Delete the corrupted / tampered file immediately.
        await downloadedFile.delete();
        state = state.copyWith(
          status: UpdateStatus.error,
          clearDownloadedApkPath: true,
          errorMessage:
              'Download integrity check failed. The file may be corrupted or '
              'tampered with. Please try again.',
        );
        return;
      }

      state = state.copyWith(
        status: UpdateStatus.downloaded,
        downloadedApkPath: savePath,
      );
      await installUpdate();
    } catch (e) {
      if (e is DioException && CancelToken.isCancel(e)) {
        state = state.copyWith(
          status: UpdateStatus.idle,
          progress: 0.0,
          bytesWritten: 0,
          clearErrorMessage: true,
        );
        return;
      }
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: 'Failed to download update: $e',
      );
    } finally {
      _downloadCancelToken = null;
    }
  }

  void cancelDownload() {
    if (_downloadCancelToken != null && !_downloadCancelToken!.isCancelled) {
      _downloadCancelToken!.cancel('User cancelled download');
    }
    state = state.copyWith(
      status: UpdateStatus.idle,
      progress: 0.0,
      bytesWritten: 0,
      clearErrorMessage: true,
    );
  }

  Future<void> installUpdate() async {
    await openStoreListing();
  }

  Future<void> openStoreListing() async {
    final marketUri = Uri.parse('market://details?id=com.joelpjoji.one.wallet');
    final webUri = Uri.parse(
      'https://play.google.com/store/apps/details?id=com.joelpjoji.one.wallet',
    );
    try {
      if (await canLaunchUrl(marketUri)) {
        await launchUrl(marketUri, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(webUri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      try {
        await launchUrl(webUri, mode: LaunchMode.externalApplication);
      } catch (error) {
        debugPrint('Failed to launch update URL: ${error.runtimeType}');
      }
    }
  }
}

final appUpdateProvider =
    StateNotifierProvider<AppUpdateProvider, AppUpdateState>((ref) {
      return AppUpdateProvider();
    });

Map<String, dynamic> _mapValue(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{};
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return value
      .map((item) => item.toString())
      .where((item) => item.trim().isNotEmpty)
      .toList();
}

String _stringValue(Object? value, {String fallback = ''}) {
  if (value == null) return fallback;
  final string = value.toString().trim();
  return string.isEmpty ? fallback : string;
}

int _intValue(Object? value) => _nullableIntValue(value) ?? 0;

int? _nullableIntValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value);
  return null;
}

String _dateString(Object? value) {
  if (value is Timestamp) return value.toDate().toIso8601String();
  return _stringValue(value);
}
