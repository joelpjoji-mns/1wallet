import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart' as g1455;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../auth/auth_controller.dart';
import '../capture/capture_pipeline.dart';
import '../capture/category_learner.dart';
import '../capture/message_parser.dart';
import '../features/capture/capture_diagnostics.dart';
import '../features/capture/capture_queue.dart';
import '../imports/wallet_csv_parser.dart';
import '../imports/wallet_import.dart';
import '../ledger/ledger_selectors.dart';
import '../services/notification_service.dart';
import '../theme/theme_controller.dart';
import '../utils/recurrence_utils.dart';
import 'ledger_codec.dart';
import 'ledger_defaults.dart';
import 'ledger_models.dart';
import 'local_ledger_snapshot.dart';
import 'backup_codec.dart';
import 'uncategorized_repair.dart';

const _ledgerStorageKey = 'one_wallet_flutter.ledger.v1';
const _lastActiveUserIdKey = 'last_active_user_id';

/// Resolves a g1455 [GlassFinish] from [GlassComponentOptics] and current brightness.
g1455.GlassFinish resolveGlassFinish(
  GlassComponentOptics rawOptics, {
  required bool isDark,
}) {
  final optics = rawOptics.clamped();
  final fillAlpha = optics.backgroundOpacity;
  final specularAlpha = optics.specularOpacity;
  final blur = optics.blur;

  final glassOptics = g1455.GlassOptics(
    strength: -58.2 * optics.refractionLevel,
    thickness:
        (21.0 *
        (optics.refractionLevel <= 0
            ? 0.0
            : optics.refractionLevel.clamp(0.2, 2.5))),
  );

  final resolvedRim = specularAlpha <= 0
      ? Colors.transparent
      : Color.fromRGBO(
          255,
          255,
          255,
          (specularAlpha * (isDark ? 0.5 : 0.65)).clamp(0.01, 0.95),
        );

  return switch (optics.finish) {
    AppGlassFinish.regular =>
      g1455.GlassFinish.regular(
        appearance: isDark ? Brightness.dark : Brightness.light,
      ).copyWith(
        blurSigmaLogical: blur,
        tint: isDark
            ? Color.fromRGBO(29, 29, 32, fillAlpha.clamp(0.01, 0.90))
            : Color.fromRGBO(252, 252, 252, fillAlpha.clamp(0.01, 0.90)),
        rim: resolvedRim,
        optics: glassOptics,
      ),
    AppGlassFinish.clear => g1455.GlassFinish.clear.copyWith(
      blurSigmaLogical: blur,
      tint: isDark
          ? Color.fromRGBO(29, 29, 32, fillAlpha.clamp(0.0, 0.90))
          : Color.fromRGBO(252, 252, 252, fillAlpha.clamp(0.0, 0.90)),
      rim: resolvedRim,
      optics: glassOptics,
    ),
  };
}

class _PlatformBrightnessNotifier extends StateNotifier<Brightness>
    with WidgetsBindingObserver {
  _PlatformBrightnessNotifier()
    : super(WidgetsBinding.instance.platformDispatcher.platformBrightness) {
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangePlatformBrightness() {
    state = WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// Reactively tracks OS brightness so glass finishes stay current in System mode.
final platformBrightnessProvider =
    StateNotifierProvider<_PlatformBrightnessNotifier, Brightness>(
      (ref) => _PlatformBrightnessNotifier(),
    );

bool _isDarkForGlass(Ref ref) {
  final themeMode = ref.watch(
    themeControllerProvider.select((s) => s.themeMode),
  );
  if (themeMode == ThemeMode.dark) return true;
  if (themeMode == ThemeMode.light) return false;
  return ref.watch(platformBrightnessProvider) == Brightness.dark;
}

/// The glass preset closest to the synced glass preferences.
final appearancePresetProvider = Provider<AppearancePreset>((ref) {
  return ref.watch(
    ledgerProvider.select((s) => AppearancePreset.nearest(s.preferences)),
  );
});

/// The glass look the app renders: the preset, unless Reduce effects is on.
final appearanceLookProvider = Provider<AppearanceLook>((ref) {
  return AppearanceLook(
    ref.watch(appearancePresetProvider),
    reduceEffects: ref.watch(
      themeControllerProvider.select((s) => s.reduceEffects),
    ),
  );
});

g1455.GlassFinish _glassFinishFor(Ref ref, GlassComponentTarget target) {
  final optics = ref.watch(appearanceLookProvider).optics(target);
  return resolveGlassFinish(optics, isDark: _isDarkForGlass(ref));
}

/// Liquid glass finish for the floating bottom navigation island bar.
final islandBarGlassFinishProvider = Provider<g1455.GlassFinish>(
  (ref) => _glassFinishFor(ref, GlassComponentTarget.islandBar),
);

/// Liquid glass finish for the floating action button (FAB).
final fabGlassFinishProvider = Provider<g1455.GlassFinish>(
  (ref) => _glassFinishFor(ref, GlassComponentTarget.fab),
);

/// Liquid glass finish for dropdown menus, popup menus, and menu anchors.
final dropdownMenuGlassFinishProvider = Provider<g1455.GlassFinish>(
  (ref) => _glassFinishFor(ref, GlassComponentTarget.dropdownMenu),
);

/// Liquid glass finish for toolbars, segmented buttons, and header action pills.
final toolbarsGlassFinishProvider = Provider<g1455.GlassFinish>(
  (ref) => _glassFinishFor(ref, GlassComponentTarget.toolbars),
);

/// Liquid glass finish for general glass surfaces, cards, and base layers.
final generalGlassFinishProvider = Provider<g1455.GlassFinish>(
  (ref) => _glassFinishFor(ref, GlassComponentTarget.general),
);

/// System-wide liquid glass finish (defaults to general/cards finish).
final glassFinishProvider = generalGlassFinishProvider;

@immutable
class LedgerUserIdentity {
  const LedgerUserIdentity({
    required this.userId,
    this.displayName,
    this.email,
  });

  final String userId;
  final String? displayName;
  final String? email;

  /// The offline-mode owner of a wallet that lives only on this device.
  static const localOwner = LedgerUserIdentity(userId: 'local-user');

  bool get isAuthenticated =>
      userId.trim().isNotEmpty && userId.trim() != 'local-user';

  bool get isLocalOwner => userId.trim() == 'local-user';

  /// Whether this identity owns the device wallet: a signed-in Google account
  /// or the offline-mode local owner. Gates on-device capture ownership.
  bool get ownsDeviceWallet => isAuthenticated || isLocalOwner;
}

/// Sanitizes a name, email, or userId segment for safe cross-platform filenames.
String sanitizeBackupFileSegment(String input) {
  return input
      .trim()
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '')
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^[\._-]+|[\._-]+$'), '');
}

/// Per-user filename suffix placed right before the `.onewallet` extension so
/// local backups from different accounts never overwrite each other. It is
/// an opaque hash of the user id: backups sit in a shared Documents folder,
/// so file names must not reveal the owner's name or email.
String buildUserBackupFileSuffix({String? userId}) => backupOwnerTag(userId);

/// Suffix older versions wrote (full name and/or email, else the user id).
/// Only used to find, migrate and delete those older files.
String _legacyUserBackupFileSuffix({
  String? displayName,
  String? email,
  String? userId,
}) {
  final cleanName = displayName != null
      ? sanitizeBackupFileSegment(displayName)
      : '';
  final rawEmail = email?.trim() ?? '';
  final isPlaceholderEmail =
      rawEmail.toLowerCase() == 'google account' || rawEmail.isEmpty;
  final cleanEmail = isPlaceholderEmail
      ? ''
      : sanitizeBackupFileSegment(rawEmail);

  if (cleanName.isNotEmpty && cleanEmail.isNotEmpty) {
    if (cleanName.toLowerCase() == cleanEmail.toLowerCase()) {
      return cleanEmail;
    }
    return '${cleanName}_$cleanEmail';
  }
  if (cleanEmail.isNotEmpty) {
    return cleanEmail;
  }
  if (cleanName.isNotEmpty) {
    return cleanName;
  }
  final cleanId = userId != null && userId.trim() != 'local-user'
      ? sanitizeBackupFileSegment(userId)
      : '';
  return cleanId;
}

/// Returns all filename suffixes a user's backups may carry, current opaque
/// suffix first, then the name/email suffixes older versions wrote, so older
/// backups stay discoverable.
List<String> buildCandidateUserBackupSuffixes({
  String? displayName,
  String? email,
  String? userId,
}) {
  final suffixes = <String>[];
  void addIfNonEmpty(String value) {
    if (value.isNotEmpty && !suffixes.contains(value)) {
      suffixes.add(value);
    }
  }

  addIfNonEmpty(buildUserBackupFileSuffix(userId: userId));
  addIfNonEmpty(
    _legacyUserBackupFileSuffix(
      displayName: displayName,
      email: email,
      userId: userId,
    ),
  );

  final rawEmail = email?.trim() ?? '';
  if (rawEmail.isNotEmpty && rawEmail.toLowerCase() != 'google account') {
    addIfNonEmpty(sanitizeBackupFileSegment(rawEmail));
  }
  if (displayName != null && displayName.trim().isNotEmpty) {
    addIfNonEmpty(sanitizeBackupFileSegment(displayName));
  }
  if (userId != null &&
      userId.trim().isNotEmpty &&
      userId.trim() != 'local-user') {
    addIfNonEmpty(sanitizeBackupFileSegment(userId));
  }
  return suffixes;
}

/// Auto-backup variant holding the offline wallet a Google owner set aside
/// with "use Google wallet". Rolling auto-backups never rotate over it.
const preUpgradeBackupVariant = 'pre_upgrade';

String buildAutoBackupFileName({String? suffix, String variant = ''}) {
  final variantPart = variant.trim().isEmpty ? '' : '_${variant.trim()}';
  final suffixPart = (suffix != null && suffix.trim().isNotEmpty)
      ? '_${suffix.trim()}'
      : '';
  return '1wallet_auto_backup$variantPart$suffixPart.onewallet';
}

/// Suggested name for a file the user exports. It holds only the date, never
/// the user's name or email. Unencrypted exports say so in the name.
String buildManualBackupFileName({DateTime? date, bool encrypted = true}) {
  final d = date ?? DateTime.now();
  final dateStr =
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  return encrypted
      ? '1wallet_backup_$dateStr.onewallet'
      : '1wallet_unencrypted_export_$dateStr.json';
}

final ledgerRepositoryProvider = Provider<LedgerRepository>((ref) {
  return const LedgerRepository();
});

final ledgerLoadStateProvider = StateProvider<LedgerLoadState>((ref) {
  SharedPreferences? prefs;
  try {
    prefs = ref.watch(sharedPreferencesProvider);
  } catch (_) {
    // SharedPreferences override may be absent in isolated unit tests.
  }
  if (prefs != null) {
    final payload = prefs.getString(_ledgerStorageKey);
    return LedgerLoadState.ready(
      hasPersistedLedger: payload != null && payload.trim().isNotEmpty,
    );
  }
  return const LedgerLoadState.loading();
});

final ledgerProvider = StateNotifierProvider<LedgerController, LedgerState>((
  ref,
) {
  final initialAuth = ref.read(authControllerProvider);
  final initialAuthUser = initialAuth.user;
  final initialIdentity = initialAuthUser == null
      ? (initialAuth.isLocalOnly ? LedgerUserIdentity.localOwner : null)
      : LedgerUserIdentity(
          userId: initialAuthUser.id,
          displayName: initialAuthUser.displayName,
          email: initialAuthUser.email,
        );
  final repository = ref.watch(ledgerRepositoryProvider);
  SharedPreferences? syncPrefs;
  try {
    syncPrefs = ref.read(sharedPreferencesProvider);
  } catch (_) {
    // SharedPreferences override may be absent in isolated unit tests.
  }

  LedgerState? syncRestored;
  bool preloadedFromPrefs = false;
  if (syncPrefs != null) {
    final candidate = repository.loadSync(syncPrefs);
    if (candidate != null) {
      final storedOwnerId = syncPrefs.getString(_lastActiveUserIdKey);
      final isForeign =
          initialIdentity != null &&
          initialIdentity.isAuthenticated &&
          ((candidate.userId.isNotEmpty &&
                  candidate.userId != 'local-user' &&
                  candidate.userId != initialIdentity.userId) ||
              (storedOwnerId != null &&
                  storedOwnerId.isNotEmpty &&
                  storedOwnerId != 'local-user' &&
                  storedOwnerId != initialIdentity.userId));
      if (!isForeign) {
        final claimsLocalWallet =
            initialIdentity != null &&
            initialIdentity.isAuthenticated &&
            (candidate.userId.isEmpty || candidate.userId == 'local-user');
        // Sealed secure fields must be re-keyed for the account, which is
        // async: show the wallet now and let the async load claim it.
        final needsRekey = claimsLocalWallet && hasOwnerSealedFields(candidate);
        syncRestored = claimsLocalWallet && !needsRekey
            ? candidate.copyWith(userId: initialIdentity.userId)
            : candidate;
        preloadedFromPrefs = !needsRekey;
      }
    }
  }

  final controller = LedgerController(
    repository,
    setLoadState: (next) =>
        ref.read(ledgerLoadStateProvider.notifier).state = next,
    initialState:
        syncRestored ??
        emptyLedgerState(userId: initialAuthUser?.id ?? 'local-user'),
    initialUser: initialIdentity,
    preloadedFromPrefs: preloadedFromPrefs,
  );
  Timer? authRetryTimer;
  ref.onDispose(() => authRetryTimer?.cancel());
  bool sameAuth(AuthState a, AuthState b) =>
      a.user?.id == b.user?.id && a.isLocalOnly == b.isLocalOnly;
  void applyAuthTransition(
    AuthState? previous,
    AuthState next, {
    int attempt = 0,
  }) {
    final nextUser = next.user;
    final Future<void> Function()? action;
    if (nextUser != null) {
      action = () => controller.setActiveUser(
        LedgerUserIdentity(
          userId: nextUser.id,
          displayName: nextUser.displayName,
          email: nextUser.email,
        ),
      );
    } else if (next.isLocalOnly) {
      action = previous?.isLocalOnly != true
          ? () => controller.setActiveUser(LedgerUserIdentity.localOwner)
          : null;
    } else if (previous?.user != null) {
      action = controller.clearSessionOnSignOut;
    } else if (previous?.isLocalOnly == true) {
      action = controller.releaseLocalOwner;
    } else {
      action = null;
    }
    if (action == null) return;
    authRetryTimer?.cancel();
    authRetryTimer = null;
    unawaited(
      action().then<void>(
        (_) {
          if (attempt == 0 || !controller.mounted) return;
          final load = ref.read(ledgerLoadStateProvider);
          // Only clear the failure this retry loop reported. A wallet that
          // could not be read must keep the recovery screen (and keep cloud
          // sync paused) until the user recovers it.
          if (load.errorMessage == ledgerSessionSwitchFailedMessage) {
            ref
                .read(ledgerLoadStateProvider.notifier)
                .state = LedgerLoadState.ready(
              hasPersistedLedger: controller.hasUserData,
            );
          }
        },
        onError: (Object error, StackTrace stack) {
          if (error is StaleLedgerSessionException || !controller.mounted) {
            return;
          }
          debugPrint('Wallet session change failed: $error');
          debugPrintStack(stackTrace: stack);
          ref.read(ledgerLoadStateProvider.notifier).state =
              const LedgerLoadState.failed(ledgerSessionSwitchFailedMessage);
          if (attempt >= LedgerProvidersConfig.authTransitionMaxRetries) {
            return;
          }
          authRetryTimer = Timer(
            LedgerProvidersConfig.authTransitionRetryDelay * (1 << attempt),
            () {
              authRetryTimer = null;
              if (!controller.mounted) return;
              final current = ref.read(authControllerProvider);
              if (!sameAuth(current, next)) return;
              applyAuthTransition(previous, next, attempt: attempt + 1);
            },
          );
        },
      ),
    );
  }

  ref.listen<AuthState>(authControllerProvider, applyAuthTransition);
  return controller;
});

class StaleLedgerSessionException implements Exception {
  const StaleLedgerSessionException();

  @override
  String toString() => 'The wallet session changed during this operation.';
}

const ledgerSessionSwitchFailedMessage =
    'Could not switch the wallet to this account. Retrying…';

class LedgerLoadState {
  const LedgerLoadState._({
    required this.isReady,
    this.hasPersistedLedger = false,
    this.errorMessage,
  });

  const LedgerLoadState.loading()
    : this._(isReady: false, hasPersistedLedger: false);

  const LedgerLoadState.ready({required bool hasPersistedLedger})
    : this._(isReady: true, hasPersistedLedger: hasPersistedLedger);

  const LedgerLoadState.failed(String message)
    : this._(isReady: true, errorMessage: message);

  final bool isReady;
  final bool hasPersistedLedger;
  final String? errorMessage;
}

class LedgerRepository {
  const LedgerRepository({this.localFile});
  final Future<File?> Function()? localFile;

  static File? _cachedLocalLedgerFile;

  static Future<File?> _getLocalLedgerFile() async {
    if (foundation.kIsWeb) return null;
    if (_cachedLocalLedgerFile != null) return _cachedLocalLedgerFile;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/1wallet_ledger_state.json');
      _cachedLocalLedgerFile = file;
      return file;
    } catch (error) {
      debugPrint('Local ledger file is unavailable: $error');
      return null;
    }
  }

  LedgerState? loadSync(SharedPreferences preferences) {
    final payload = preferences.getString(_ledgerStorageKey);
    if (payload != null && payload.trim().isNotEmpty) {
      try {
        return decodeLocalLedgerSnapshot(payload);
      } catch (e) {
        debugPrint('Failed to decode ledger synchronously: $e');
      }
    }
    return null;
  }

  Future<LedgerState?> load() async {
    final preferences = await SharedPreferences.getInstance();
    final payload = preferences.getString(_ledgerStorageKey);
    Object? failure;
    if (payload != null && payload.trim().isNotEmpty) {
      try {
        final decoded = await foundation.compute(
          decodeLocalLedgerSnapshot,
          payload,
        );
        return decoded;
      } catch (e) {
        failure = e;
        debugPrint('Failed to decode ledger from SharedPreferences: $e');
      }
    }

    // Secondary source of truth: atomic file on device storage
    final file = await (localFile?.call() ?? _getLocalLedgerFile());
    if (file != null && await file.exists()) {
      try {
        final content = await file.readAsString();
        if (content.trim().isNotEmpty) {
          final decoded = await foundation.compute(
            decodeLocalLedgerSnapshot,
            content,
          );
          if (!await preferences.setString(_ledgerStorageKey, content)) {
            throw StateError('Could not recover the local wallet cache.');
          }
          return decoded;
        }
      } catch (e) {
        failure = e;
        debugPrint('Failed to load ledger from local file: $e');
      }
    }
    if (failure != null) {
      throw StateError('The local wallet could not be decoded: $failure');
    }
    return null;
  }

  Future<void> save(LedgerState state) async {
    final payload = await foundation.compute(encodeLocalLedgerSnapshot, state);
    final preferences = await SharedPreferences.getInstance();
    final previousPayload = preferences.getString(_ledgerStorageKey);
    final file = await (localFile?.call() ?? _getLocalLedgerFile());
    final tempFile = file == null ? null : File('${file.path}.tmp');
    if (tempFile != null) {
      await tempFile.writeAsString(payload, flush: true);
    }

    // Startup prefers preferences: commit them before publishing the mirror.
    // A crash between these writes must not make startup choose an older copy.
    File? backupFile;
    var committedPreferences = false;
    try {
      if (!await preferences.setString(_ledgerStorageKey, payload)) {
        throw StateError('Could not persist the local wallet.');
      }
      committedPreferences = true;
      if (file != null && tempFile != null) {
        if (await file.exists()) {
          backupFile = File('${file.path}.bak');
          if (await backupFile.exists()) {
            await backupFile.delete();
          }
          await file.rename(backupFile.path);
        }
        await tempFile.rename(file.path);
      }
    } catch (error) {
      if (committedPreferences) {
        try {
          final restored = previousPayload == null
              ? await preferences.remove(_ledgerStorageKey)
              : await preferences.setString(_ledgerStorageKey, previousPayload);
          if (!restored) {
            throw StateError('Could not roll back the local wallet cache.');
          }
        } catch (rollbackError) {
          debugPrint('Failed to roll back local wallet cache: $rollbackError');
          rethrow;
        }
      }
      if (file != null && backupFile != null) {
        try {
          if (await backupFile.exists()) {
            await backupFile.rename(file.path);
          }
        } catch (rollbackError) {
          debugPrint('Failed to roll back local ledger mirror: $rollbackError');
          rethrow;
        }
      }
      debugPrint('Failed to save local wallet: $error');
      rethrow;
    } finally {
      if (tempFile != null && await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (cleanupError) {
          debugPrint('Failed to clean up temporary wallet file: $cleanupError');
        }
      }
    }

    if (backupFile != null && await backupFile.exists()) {
      try {
        await backupFile.delete();
      } catch (deleteError) {
        debugPrint(
          'Failed to clean up backup ledger file: ${deleteError.runtimeType}',
        );
      }
    }
  }

  Future<void> clear() async {
    final file = await (localFile?.call() ?? _getLocalLedgerFile());
    File? pendingDelete;
    if (file != null && await file.exists()) {
      try {
        pendingDelete = File('${file.path}.del');
        if (await pendingDelete.exists()) {
          await pendingDelete.delete();
        }
        await file.rename(pendingDelete.path);
      } catch (error) {
        if (error is! PathNotFoundException) {
          debugPrint('Could not delete the local wallet file: $error');
          rethrow;
        }
        pendingDelete = null;
      }
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!await preferences.remove(_ledgerStorageKey)) {
        throw StateError('Could not clear the local wallet.');
      }
    } catch (_) {
      if (file != null &&
          pendingDelete != null &&
          await pendingDelete.exists()) {
        try {
          await pendingDelete.rename(file.path);
        } catch (rollbackError) {
          debugPrint('Failed to restore local ledger mirror: $rollbackError');
        }
      }
      rethrow;
    }
    if (pendingDelete != null && await pendingDelete.exists()) {
      try {
        await pendingDelete.delete();
      } catch (deleteError) {
        debugPrint(
          'Failed to remove pending delete ledger file: ${deleteError.runtimeType}',
        );
      }
    }
  }
}

LedgerState fixStaleScheduledTransactions(LedgerState ledger) {
  bool changed = false;
  final now = DateTime.now();
  final List<TransactionRecord> newAutoPosted = [];

  // 0. Fix broken zero-amount transfers (where counterAmount was incorrectly saved as 0 due to a bug)
  final updatedTransactions = <TransactionRecord>[];
  for (final t in ledger.transactions) {
    if (t.type == 'transfer' &&
        t.counterAmount != null &&
        t.counterAmount!.amountMinor == 0 &&
        t.amount.amountMinor > 0) {
      if (t.counterAmount!.currency.toUpperCase() ==
          t.amount.currency.toUpperCase()) {
        updatedTransactions.add(t.copyWith(counterAmount: t.amount));
        changed = true;
        continue;
      }
    }
    updatedTransactions.add(t);
  }

  // 1. Build initial history count for auto-posting
  bool countsTowardRecurrenceLimit(TransactionRecord t) =>
      t.status != 'scheduled' &&
      t.status != 'paused' &&
      t.status != 'finished' &&
      t.status != 'void';
  bool sameCalendarDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  bool hasOccurrenceOnDate(String planId, DateTime date, String autoId) =>
      ledger.transactions.any(
        (t) =>
            t.id == autoId ||
            (t.originalTransactionId == planId &&
                sameCalendarDay(t.occurredAt, date)),
      ) ||
      newAutoPosted.any(
        (t) =>
            t.id == autoId ||
            (t.originalTransactionId == planId &&
                sameCalendarDay(t.occurredAt, date)),
      );
  final Map<String, int> initialHistoryCount = {};
  for (final t in updatedTransactions) {
    if (t.originalTransactionId != null && countsTowardRecurrenceLimit(t)) {
      initialHistoryCount[t.originalTransactionId!] =
          (initialHistoryCount[t.originalTransactionId!] ?? 0) + 1;
    }
  }

  // 2. Generate auto-posted transactions
  final accountsById = {for (final a in ledger.accounts) a.id: a};
  final loanPayoff = LoanPayoffTracker(ledger);
  // One rule for auto-post and the calendar forecast: the plan's stored
  // amounts, with a loan's final repayment capped at what is still owed.
  TransactionRecord postOccurrence(
    TransactionRecord scheduled,
    Account? repaidLoan,
    DateTime occurredAt,
    String autoId,
  ) {
    final amounts = planOccurrence(
      ledger,
      scheduled,
      repaidLoan: repaidLoan,
      payoff: loanPayoff,
    );
    loanPayoff.record(repaidLoan, amounts);
    return TransactionRecord(
      id: autoId,
      type: scheduled.type,
      status: 'cleared',
      source: scheduled.source,
      accountId: scheduled.accountId,
      counterAccountId: scheduled.counterAccountId,
      amount: amounts.amount,
      baseAmount: amounts.baseAmount,
      counterAmount: amounts.counterAmount,
      originalAmount: amounts.originalAmount,
      fxRate: scheduled.fxRate,
      originalFxRate: scheduled.originalFxRate,
      categoryId: scheduled.categoryId,
      occurredAt: occurredAt,
      locationLabel: scheduled.locationLabel,
      paymentMethod: scheduled.paymentMethod,
      name: scheduled.name,
      notes: scheduled.notes,
      importBatchId: scheduled.importBatchId,
      attachments: scheduled.attachments,
      tags: scheduled.tags,
      isReimbursable: scheduled.isReimbursable,
      isTaxDeductible: scheduled.isTaxDeductible,
      isExcludedFromReports: scheduled.isExcludedFromReports,
      sourceConfidence: scheduled.sourceConfidence,
      externalRef: scheduled.externalRef,
      originalTransactionId: scheduled.id,
    );
  }

  for (final scheduled in updatedTransactions) {
    if (scheduled.status == 'scheduled' && scheduled.postMode == 'auto') {
      final srcAccount = accountsById[scheduled.accountId];
      final dstAccount = scheduled.counterAccountId == null
          ? null
          : accountsById[scheduled.counterAccountId];
      if (srcAccount?.isDeleted == true || dstAccount?.isDeleted == true) {
        continue;
      }
      final repaidLoan = loanForPlan(ledger, scheduled);
      if (repaidLoan != null && isPastLoan(ledger, repaidLoan)) {
        continue;
      }
      if (scheduled.recurrenceFrequency == 'once' ||
          scheduled.recurrenceFrequency == null) {
        if (scheduled.occurredAt.isBefore(now) &&
            !loanPayoff.isSettled(repaidLoan)) {
          final dateStr =
              '${scheduled.occurredAt.year}${scheduled.occurredAt.month.toString().padLeft(2, '0')}${scheduled.occurredAt.day.toString().padLeft(2, '0')}';
          final autoId = '${scheduled.id}-auto-$dateStr';
          if (!hasOccurrenceOnDate(
            scheduled.id,
            scheduled.occurredAt,
            autoId,
          )) {
            changed = true;
            newAutoPosted.add(
              postOccurrence(
                scheduled,
                repaidLoan,
                scheduled.occurredAt,
                autoId,
              ),
            );
          }
        }
        continue;
      }

      DateTime nextDate = scheduled.occurredAt;
      int currentCount = initialHistoryCount[scheduled.id] ?? 0;
      const maxIterations = 5000;
      var iterations = 0;

      while (nextDate.isBefore(now) && iterations < maxIterations) {
        if (scheduled.recurrenceLimit != null &&
            currentCount >= scheduled.recurrenceLimit!) {
          break;
        }
        if (!isWithinRecurrenceEnd(nextDate, scheduled.recurrenceEndDate)) {
          break;
        }
        if (loanPayoff.isSettled(repaidLoan)) break;

        final dateStr =
            '${nextDate.year}${nextDate.month.toString().padLeft(2, '0')}${nextDate.day.toString().padLeft(2, '0')}';
        final autoId = '${scheduled.id}-auto-$dateStr';

        if (!hasOccurrenceOnDate(scheduled.id, nextDate, autoId)) {
          changed = true;
          currentCount++;
          newAutoPosted.add(
            postOccurrence(scheduled, repaidLoan, nextDate, autoId),
          );
        }
        final next = advanceTransactionRecurrence(nextDate, scheduled);
        if (!next.isAfter(nextDate)) break;
        nextDate = next;
        iterations++;
      }
    }
  }

  // Combine original with new
  final combinedTransactions = [...updatedTransactions, ...newAutoPosted];

  // 3. Build history map and final counts
  final Map<String, DateTime> latestHistory = {};
  final Map<String, int> finalHistoryCount = {};
  for (final t in combinedTransactions) {
    if (t.originalTransactionId != null && countsTowardRecurrenceLimit(t)) {
      finalHistoryCount[t.originalTransactionId!] =
          (finalHistoryCount[t.originalTransactionId!] ?? 0) + 1;
      final currentLatest = latestHistory[t.originalTransactionId!];
      if (currentLatest == null || t.occurredAt.isAfter(currentLatest)) {
        latestHistory[t.originalTransactionId!] = t.occurredAt;
      }
    }
  }

  // 4. Advance scheduled cursors based on history map and check limits
  final updated = combinedTransactions.map((scheduled) {
    if (scheduled.status != 'scheduled') return scheduled;

    int currentCount = finalHistoryCount[scheduled.id] ?? 0;

    // Check if limit reached
    if (scheduled.recurrenceLimit != null &&
        currentCount >= scheduled.recurrenceLimit!) {
      changed = true;
      return scheduled.copyWith(status: 'finished');
    }

    if (!isWithinRecurrenceEnd(
      scheduled.occurredAt,
      scheduled.recurrenceEndDate,
    )) {
      changed = true;
      return scheduled.copyWith(status: 'finished');
    }

    final latestOccurredAt = latestHistory[scheduled.id];
    if (latestOccurredAt != null &&
        (scheduled.occurredAt.isBefore(latestOccurredAt) ||
            scheduled.occurredAt.isAtSameMomentAs(latestOccurredAt))) {
      changed = true;
      if (scheduled.recurrenceFrequency == 'once' ||
          scheduled.recurrenceFrequency == null) {
        return scheduled.copyWith(status: 'finished');
      }
      DateTime nextDate = scheduled.occurredAt;
      const maxIterations = 5000;
      var iterations = 0;
      while ((nextDate.isBefore(latestOccurredAt) ||
              nextDate.isAtSameMomentAs(latestOccurredAt)) &&
          iterations < maxIterations) {
        final next = advanceTransactionRecurrence(nextDate, scheduled);
        if (!next.isAfter(nextDate)) break;
        nextDate = next;
        iterations++;
      }
      if (!nextDate.isAfter(scheduled.occurredAt)) {
        return scheduled;
      }

      if (!isWithinRecurrenceEnd(nextDate, scheduled.recurrenceEndDate)) {
        return scheduled.copyWith(status: 'finished');
      }
      return scheduled.copyWith(
        occurredAt: nextDate,
        recurrenceDaysOfMonth: anchoredRecurrenceDaysOfMonth(scheduled),
      );
    }

    return scheduled;
  }).toList();

  if (!changed) return ledger;
  return ledger.copyWith(transactions: updated);
}

abstract final class LedgerProvidersConfig {
  static bool disableAutoBackup = false;
  static bool? readOnlyWebOverride;

  /// Backoff base and cap for retrying a failed sign-in/sign-out wallet switch.
  static Duration authTransitionRetryDelay = const Duration(seconds: 2);
  static int authTransitionMaxRetries = 3;
}

class LedgerController extends StateNotifier<LedgerState> {
  LedgerController(
    this._repository, {
    void Function(LedgerLoadState)? setLoadState,
    LedgerState? initialState,
    LedgerUserIdentity? initialUser,
    this.preloadedFromPrefs = false,
    this.isPreview = false,
  }) : _publishLoadState = setLoadState ?? _ignoreLoadState,
       _activeUser = initialUser,
       super(
         initialState ??
             emptyLedgerState(userId: initialUser?.userId ?? 'local-user'),
       ) {
    if (isPreview) {
      _setLoadState(
        LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
      );
    } else {
      unawaited(_loadPersistedLedger());
    }
  }

  final LedgerRepository _repository;
  final void Function(LedgerLoadState) _publishLoadState;

  /// Set while the stored wallet could not be read. The wallet in memory is
  /// then empty, so flushing it would overwrite the unreadable copy that the
  /// recovery screen still offers to retry.
  bool _storedWalletUnreadable = false;

  void _setLoadState(LedgerLoadState next) {
    _storedWalletUnreadable = next.errorMessage != null;
    _publishLoadState(next);
  }

  LedgerUserIdentity? _activeUser;
  final bool preloadedFromPrefs;

  /// When true, this controller serves static in-memory sample data (e.g.
  /// inside Feature Guides) and never loads from disk, starts SMS/notification
  /// spool polling, or runs startup maintenance.
  final bool isPreview;
  int _sessionEpoch = 0;
  int? _runningEpoch;
  Future<void> _writeTail = Future<void>.value();
  String? _deletingOwner;
  Timer? _spoolPollTimer;

  int get changeVersion => state.localRevision;
  int get sessionGeneration => _sessionEpoch;
  bool get isDeletionPending => _deletingOwner == state.userId;

  bool get hasUserData => hasWalletUserData(state);

  void _checkSession() {
    if (!mounted || (_runningEpoch != null && _runningEpoch != _sessionEpoch)) {
      throw const StaleLedgerSessionException();
    }
  }

  Future<T> _runMutation<T>(
    Future<T> Function() action, {
    bool allowDuringDeletion = false,
  }) {
    final epoch = _sessionEpoch;
    final result = _writeTail.then((_) async {
      if (!mounted || epoch != _sessionEpoch) {
        throw const StaleLedgerSessionException();
      }
      if (!allowDuringDeletion && _deletingOwner == state.userId) {
        throw StateError('This wallet is being deleted.');
      }
      _runningEpoch = epoch;
      try {
        return await action();
      } finally {
        _runningEpoch = null;
      }
    });
    _writeTail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        if (error is StaleLedgerSessionException) return;
        debugPrint('Wallet operation failed: $error');
        debugPrintStack(stackTrace: stack);
      },
    );
    return result;
  }

  void invalidatePendingOperations() {
    _sessionEpoch++;
    _spoolPollTimer?.cancel();
    _prefsSaveTimer?.cancel();
    _autoBackupTimer?.cancel();
  }

  Future<void> freezeForDeletion(String owner) async {
    if (state.userId != owner && _activeUser?.userId != owner) return;
    if (_deletingOwner == owner) {
      await CaptureQueue.client.configure(null);
      return;
    }
    invalidatePendingOperations();
    _deletingOwner = owner;
    await CaptureQueue.client.configure(null);
  }

  Future<void> flushPendingWrites() => _runMutation(() async {
    final savePending = _prefsSaveTimer?.isActive ?? false;
    _prefsSaveTimer?.cancel();
    if (_storedWalletUnreadable && !savePending) return;
    await _repository.save(state);
    _checkSession();
  });

  Future<bool> acknowledgeUploadedVersion(int revision) =>
      _runMutation(() async {
        if (state.localRevision != revision) return false;
        final prefs = await SharedPreferences.getInstance();
        _checkSession();
        if (!await prefs.setBool('has_unsynced_changes', false)) {
          throw StateError('Could not acknowledge the uploaded wallet.');
        }
        _checkSession();
        if (!hasWalletUserData(state) && !state.hasAuthoritativeEmptyWallet) {
          state = state.copyWith(hasAuthoritativeEmptyWallet: true);
          await _repository.save(state);
          _checkSession();
        }
        return true;
      });

  /// Checks that the wallet the user chose to replace with the cloud copy is
  /// still the one on this device. The unsynced flag is left alone: it is
  /// cleared only once the cloud copy has actually been applied, so an
  /// interrupted replacement never makes local edits look uploaded.
  Future<void> prepareCloudReplacement(int revision, String owner) =>
      _runMutation(() async {
        if (state.localRevision != revision ||
            state.userId != owner ||
            _activeUser?.userId != owner) {
          throw StateError(
            'The wallet changed after cloud replacement was confirmed.',
          );
        }
        _checkSession();
      });

  Future<void> markSyncSettingsChanged() =>
      _runMutation(() => _commit(state, markUnsynced: false));

  LedgerUserIdentity? get activeUser => _activeUser;

  bool _capturePreferencesChanged(
    LedgerPreferences before,
    LedgerPreferences after,
  ) =>
      before.smsCaptureEnabled != after.smsCaptureEnabled ||
      before.notificationCaptureEnabled != after.notificationCaptureEnabled ||
      !foundation.listEquals(before.smsTriggerWords, after.smsTriggerWords) ||
      !foundation.listEquals(before.smsIgnoreWords, after.smsIgnoreWords) ||
      !foundation.listEquals(
        before.notificationTriggerWords,
        after.notificationTriggerWords,
      ) ||
      !foundation.listEquals(
        before.notificationIgnoreWords,
        after.notificationIgnoreWords,
      ) ||
      !foundation.listEquals(
        before.notificationTargetPackages,
        after.notificationTargetPackages,
      ) ||
      !foundation.listEquals(before.smsBlockPatterns, after.smsBlockPatterns) ||
      before.privacyModeEnabled != after.privacyModeEnabled;

  Future<void> _publishCaptureConfiguration() {
    final active = _activeUser;
    final preferences = state.preferences;
    return CaptureQueue.client.configure(
      active != null &&
              active.ownsDeviceWallet &&
              state.userId == active.userId &&
              _deletingOwner != active.userId
          ? active.userId
          : null,
      settings: {
        'smsCaptureEnabled': preferences.smsCaptureEnabled,
        'smsTriggerWords': preferences.smsTriggerWords,
        'smsIgnoreWords': preferences.smsIgnoreWords,
        'smsBlockPatterns': preferences.smsBlockPatterns,
        'notificationCaptureEnabled': preferences.notificationCaptureEnabled,
        'notificationTriggerWords': preferences.notificationTriggerWords,
        'notificationIgnoreWords': preferences.notificationIgnoreWords,
        'notificationTargetPackages': preferences.notificationTargetPackages,
        'privacyModeEnabled': preferences.privacyModeEnabled,
      },
    );
  }

  Future<void> assignLegacyCaptures() => _runMutation(() async {
    final owner = _activeUser;
    if (owner == null ||
        !owner.ownsDeviceWallet ||
        state.userId != owner.userId) {
      throw StateError('Sign in before assigning legacy captures.');
    }
    await CaptureQueue.client.assignLegacy(owner.userId);
    _checkSession();
  });

  String defaultManualBackupFileName({DateTime? date, bool encrypted = true}) {
    return buildManualBackupFileName(date: date, encrypted: encrypted);
  }

  @override
  void dispose() {
    _sessionEpoch++;
    _spoolPollTimer?.cancel();
    _prefsSaveTimer?.cancel();
    _autoBackupTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadPersistedLedger() => _runMutation(() async {
    final loadEpoch = _sessionEpoch;
    try {
      if (preloadedFromPrefs) {
        _setLoadState(
          LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
        );
        unawaited(_runBackgroundStartupMaintenance(state, loadEpoch));
        return;
      }

      final restored = await _repository.load();
      if (!mounted || loadEpoch != _sessionEpoch) return;
      if (restored != null) {
        final prefs = await SharedPreferences.getInstance();
        if (!mounted || loadEpoch != _sessionEpoch) return;
        final storedOwnerId = prefs.getString(_lastActiveUserIdKey);
        final active = _activeUser;
        final isForeignLedger =
            active != null &&
            active.isAuthenticated &&
            ((restored.userId.isNotEmpty &&
                    restored.userId != 'local-user' &&
                    restored.userId != active.userId) ||
                (storedOwnerId != null &&
                    storedOwnerId.isNotEmpty &&
                    storedOwnerId != 'local-user' &&
                    storedOwnerId != active.userId));

        if (isForeignLedger) {
          // Back up any non-empty wallet before the clear, whoever owns it
          // (a 'local-user' wallet can sit behind a stale foreign owner id).
          if (hasWalletUserData(restored) &&
              !LedgerProvidersConfig.disableAutoBackup) {
            await _performAutoBackup(
              restored,
              userOverride: _backupOwnerOf(restored),
            );
            if (!mounted || loadEpoch != _sessionEpoch) return;
          }
          await _repository.clear();
          if (!await prefs.remove('has_unsynced_changes')) {
            throw StateError('Could not clear unsynced flag.');
          }
          if (!await prefs.remove('last_local_modified_at')) {
            throw StateError('Could not clear local modified timestamp.');
          }
          if (!await prefs.setString(_lastActiveUserIdKey, active.userId)) {
            throw StateError('Could not persist wallet ownership.');
          }
          if (!mounted || loadEpoch != _sessionEpoch) return;
          state = emptyLedgerState(userId: active.userId);
          _setLoadState(const LedgerLoadState.ready(hasPersistedLedger: false));
        } else {
          final stamped =
              (active != null &&
                  active.isAuthenticated &&
                  (restored.userId.isEmpty || restored.userId == 'local-user'))
              ? await rekeyLedgerForOwner(restored, active.userId)
              : restored;
          if (!mounted || loadEpoch != _sessionEpoch) return;
          if (active != null && active.isAuthenticated) {
            if (!await prefs.setString(_lastActiveUserIdKey, active.userId)) {
              throw StateError('Could not persist wallet ownership.');
            }
            if (!mounted || loadEpoch != _sessionEpoch) return;
          }
          state = stamped;
          if (stamped.userId != restored.userId) {
            await _repository.save(stamped);
            _checkSession();
          }
          _setLoadState(
            LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
          );
          unawaited(_runBackgroundStartupMaintenance(stamped, loadEpoch));
        }
      } else {
        _setLoadState(
          LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
        );
        unawaited(_runBackgroundStartupMaintenance(state, loadEpoch));
      }
    } catch (error) {
      if (!mounted || loadEpoch != _sessionEpoch) return;
      _setLoadState(
        LedgerLoadState.failed('Unable to restore local wallet: $error'),
      );
    }
  });

  Future<void> _runBackgroundStartupMaintenance(
    LedgerState baseState,
    int loadEpoch,
  ) => _runMutation(() async {
    await null;
    if (!mounted || loadEpoch != _sessionEpoch) return;
    if (_isReadOnlyWebSession) return;
    await _publishCaptureConfiguration();
    _checkSession();
    final current = state;
    if (current.transactions.isNotEmpty) {
      final fixed = fixStaleScheduledTransactions(current);
      if (!mounted || loadEpoch != _sessionEpoch) return;
      if (!identical(fixed, current)) {
        await _commit(fixed, markUnsynced: true);
      }
      // TEMPORARY one-time repair; see uncategorized_repair.dart.
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || loadEpoch != _sessionEpoch) return;
      if (!(prefs.getBool(kUncategorizedRepairDoneKey) ?? false)) {
        final repaired = assignUncategorizedExpenses(state);
        if (!identical(repaired, state)) {
          await _commit(repaired, markUnsynced: true);
        }
        if (!await prefs.setBool(kUncategorizedRepairDoneKey, true)) {
          debugPrint('Could not persist uncategorized repair completion flag.');
        }
      }
    }
    await _migrateLegacySecureFieldsAfterLoad(loadEpoch);

    drainCaptureSpoolsInBackground('wallet load');
    _syncSpoolPolling();
  });

  Future<void> setActiveUser(LedgerUserIdentity user) {
    if (_activeUser?.userId != user.userId) invalidatePendingOperations();
    return _runMutation(() async {
      await _setActiveUser(user);
      _checkSession();
      await _publishCaptureConfiguration();
      _checkSession();
    }, allowDuringDeletion: true);
  }

  Future<void> _setActiveUser(LedgerUserIdentity user) async {
    final prefs = await SharedPreferences.getInstance();
    _checkSession();

    if (_activeUser?.userId == user.userId) {
      _activeUser = user;
      if (!await prefs.setString(_lastActiveUserIdKey, user.userId)) {
        throw StateError('Could not persist wallet ownership.');
      }
      _checkSession();
      if (user.isAuthenticated &&
          (state.userId.isEmpty || state.userId == 'local-user')) {
        final claimed = await rekeyLedgerForOwner(state, user.userId);
        _checkSession();
        state = claimed;
      }
      return;
    }

    final previousOwnerId =
        _activeUser?.userId ?? prefs.getString(_lastActiveUserIdKey);
    final hasForeignLedger =
        user.isAuthenticated &&
        ((state.userId.isNotEmpty &&
                state.userId != 'local-user' &&
                state.userId != user.userId) ||
            (previousOwnerId != null &&
                previousOwnerId.isNotEmpty &&
                previousOwnerId != 'local-user' &&
                previousOwnerId != user.userId));

    if (hasForeignLedger) {
      final prevUser = _activeUser;
      final prevState = state;
      if (_hasWalletData(prevState) &&
          !LedgerProvidersConfig.disableAutoBackup) {
        await _performAutoBackup(
          prevState,
          userOverride: prevUser != null && prevState.userId == prevUser.userId
              ? prevUser
              : _backupOwnerOf(prevState),
        );
        _checkSession();
      }
      _spoolPollTimer?.cancel();
      _spoolPollTimer = null;
      _prefsSaveTimer?.cancel();
      _prefsSaveTimer = null;
      _autoBackupTimer?.cancel();
      _autoBackupTimer = null;
      await _repository.clear();
      _checkSession();
      if (!await prefs.remove('has_unsynced_changes')) {
        throw StateError('Could not clear unsynced flag.');
      }
      if (!await prefs.remove('last_local_modified_at')) {
        throw StateError('Could not clear local modified timestamp.');
      }
      if (!await prefs.setString(_lastActiveUserIdKey, user.userId)) {
        throw StateError('Could not persist wallet ownership.');
      }
      _checkSession();
      _activeUser = user;
      state = emptyLedgerState(userId: user.userId);
      _setLoadState(const LedgerLoadState.ready(hasPersistedLedger: false));
      return;
    }

    _activeUser = user;
    if (user.isAuthenticated) {
      if (!await prefs.setString(_lastActiveUserIdKey, user.userId)) {
        throw StateError('Could not persist wallet ownership.');
      }
      _checkSession();
      if (state.userId.isEmpty || state.userId == 'local-user') {
        final claimed = await rekeyLedgerForOwner(state, user.userId);
        _checkSession();
        state = claimed;
        await _publishCaptureConfiguration();
        _checkSession();
        if (_hasWalletData(state)) {
          await _repository.save(state);
          _checkSession();
        }
      }
    }
  }

  /// Writes the current wallet to the on-device auto-backup and returns
  /// whether a snapshot was actually written. Nothing is written for an empty
  /// wallet, on the web, or when auto-backups are disabled.
  Future<bool> flushAutoBackupBeforeSignOut() async {
    final epoch = _sessionEpoch;
    await flushPendingWrites();
    if (!mounted || epoch != _sessionEpoch) {
      throw const StaleLedgerSessionException();
    }
    _autoBackupTimer?.cancel();
    _autoBackupTimer = null;
    if (foundation.kIsWeb ||
        LedgerProvidersConfig.disableAutoBackup ||
        !_hasWalletData(state)) {
      return false;
    }
    await _performAutoBackup(state, userOverride: _activeUser);
    return true;
  }

  Future<void> clearSessionOnSignOut() {
    invalidatePendingOperations();
    return _runMutation(_clearSessionOnSignOut, allowDuringDeletion: true);
  }

  Future<void> _clearSessionOnSignOut() async {
    await CaptureQueue.client.configure(null);
    _checkSession();
    _spoolPollTimer?.cancel();
    _spoolPollTimer = null;
    _prefsSaveTimer?.cancel();
    _prefsSaveTimer = null;
    final previousUser = _activeUser;
    final previousState = state;
    if (_autoBackupTimer != null &&
        !LedgerProvidersConfig.disableAutoBackup &&
        _hasWalletData(previousState)) {
      _autoBackupTimer?.cancel();
      _autoBackupTimer = null;
      await _performAutoBackup(previousState, userOverride: previousUser);
      _checkSession();
    } else {
      _autoBackupTimer?.cancel();
      _autoBackupTimer = null;
    }
    final prefs = await SharedPreferences.getInstance();
    final previousUnsynced = prefs.getBool('has_unsynced_changes');
    final previousModifiedAt = prefs.getString('last_local_modified_at');
    final previousOwnerId = prefs.getString(_lastActiveUserIdKey);
    await _repository.clear();
    _checkSession();
    try {
      if (!await prefs.remove('has_unsynced_changes')) {
        throw StateError('Could not clear unsynced flag.');
      }
      if (!await prefs.remove('last_local_modified_at')) {
        throw StateError('Could not clear local modified timestamp.');
      }
      if (!await prefs.remove(_lastActiveUserIdKey)) {
        throw StateError('Could not clear wallet ownership.');
      }
      _checkSession();
    } catch (error) {
      if (error is! StaleLedgerSessionException) {
        try {
          await _repository.save(previousState);
        } catch (restoreError) {
          debugPrint(
            'Could not restore wallet after sign-out pref cleanup failure: ${restoreError.runtimeType}',
          );
        }
        await _restoreLedgerPrefFlags(
          prefs,
          previousLastOwnerId: previousOwnerId,
          previousUnsynced: previousUnsynced,
          previousModifiedAt: previousModifiedAt,
        );
      }
      rethrow;
    }
    _activeUser = null;
    state = emptyLedgerState();
    _setLoadState(const LedgerLoadState.ready(hasPersistedLedger: false));
  }

  Future<void> clearLocalWallet({String userId = 'local-user'}) {
    invalidatePendingOperations();
    return _runMutation(
      () => _clearLocalWallet(userId),
      allowDuringDeletion: true,
    );
  }

  Future<void> _clearLocalWallet(String userId) async {
    final effectiveUserId =
        userId == 'local-user' && (_activeUser?.isAuthenticated ?? false)
        ? _activeUser!.userId
        : userId;
    final previousState = state;
    final prefs = await SharedPreferences.getInstance();
    final previousUnsynced = prefs.getBool('has_unsynced_changes');
    final previousModifiedAt = prefs.getString('last_local_modified_at');
    final next = emptyLedgerState(userId: effectiveUserId);
    await _repository.clear();
    try {
      await _clearLocalSyncFlags();
    } catch (error) {
      try {
        await _repository.save(previousState);
      } catch (restoreError) {
        debugPrint(
          'Could not restore wallet after clear sync flags failure: ${restoreError.runtimeType}',
        );
      }
      await _restoreLedgerPrefFlags(
        prefs,
        restoreOwnerId: false,
        previousUnsynced: previousUnsynced,
        previousModifiedAt: previousModifiedAt,
      );
      rethrow;
    }
    state = next;
  }

  Future<void> _restoreLedgerPrefFlags(
    SharedPreferences prefs, {
    bool restoreOwnerId = true,
    String? previousLastOwnerId,
    bool? previousUnsynced,
    String? previousModifiedAt,
  }) async {
    if (restoreOwnerId) {
      final ok = previousLastOwnerId == null
          ? await prefs.remove(_lastActiveUserIdKey)
          : await prefs.setString(_lastActiveUserIdKey, previousLastOwnerId);
      if (!ok) {
        debugPrint('Rollback failed for $_lastActiveUserIdKey');
      }
    }
    final unsyncedOk = previousUnsynced == null
        ? await prefs.remove('has_unsynced_changes')
        : await prefs.setBool('has_unsynced_changes', previousUnsynced);
    if (!unsyncedOk) {
      debugPrint('Rollback failed for has_unsynced_changes');
    }
    final modifiedOk = previousModifiedAt == null
        ? await prefs.remove('last_local_modified_at')
        : await prefs.setString('last_local_modified_at', previousModifiedAt);
    if (!modifiedOk) {
      debugPrint('Rollback failed for last_local_modified_at');
    }
  }

  /// An erased wallet has no local edits left to protect. A stale
  /// `has_unsynced_changes` flag would otherwise make every later cloud
  /// restore refuse to overwrite the (empty) local wallet.
  Future<void> _clearLocalSyncFlags() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove('has_unsynced_changes')) {
      throw StateError('Could not clear unsynced flag.');
    }
    if (!await prefs.remove('last_local_modified_at')) {
      throw StateError('Could not clear local modified timestamp.');
    }
  }

  /// Prepares this device's wallet for offline mode and makes the local owner
  /// active.
  ///
  /// Returns false and changes nothing when the stored wallet still holds
  /// data owned by a Google account: offline mode never opens (or silently
  /// discards) another owner's wallet. An empty leftover wallet of a previous
  /// account is replaced by an empty local one.
  Future<bool> claimForLocalOwner() => _runMutation(() async {
    final prefs = await SharedPreferences.getInstance();
    _checkSession();
    final owner = state.userId.trim();
    if (owner.isNotEmpty && owner != 'local-user') {
      if (_hasWalletData(state)) return false;
      state = emptyLedgerState();
      await _repository.clear();
      _checkSession();
      if (!await prefs.remove('has_unsynced_changes')) {
        throw StateError('Could not clear unsynced flag.');
      }
      if (!await prefs.remove('last_local_modified_at')) {
        throw StateError('Could not clear local modified timestamp.');
      }
      _checkSession();
    } else if (state.userId != 'local-user') {
      final claimed = await rekeyLedgerForOwner(state, 'local-user');
      _checkSession();
      state = claimed;
      if (_hasWalletData(state)) {
        await _repository.save(state);
        _checkSession();
      }
    }
    if (!await prefs.setString(_lastActiveUserIdKey, 'local-user')) {
      throw StateError('Could not persist wallet ownership.');
    }
    _checkSession();
    _activeUser = LedgerUserIdentity.localOwner;
    await _publishCaptureConfiguration();
    _checkSession();
    _syncSpoolPolling();
    _setLoadState(
      LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
    );
    return true;
  });

  /// Detaches the offline owner when offline mode is left without an upgrade
  /// (the stored wallet turned out to belong to a Google account).
  Future<void> releaseLocalOwner() => _runMutation(() async {
    if (!(_activeUser?.isLocalOwner ?? false)) return;
    _spoolPollTimer?.cancel();
    _spoolPollTimer = null;
    _activeUser = null;
    await CaptureQueue.client.configure(null);
    _checkSession();
  }, allowDuringDeletion: true);

  void _requireOfflineWalletFor(
    LedgerUserIdentity owner, {
    bool allowUnclaimedLocal = false,
  }) {
    if (!owner.isAuthenticated) {
      throw ArgumentError('A Google account owner is required.');
    }
    final currentOwner = state.userId.trim();
    final isLocalWallet = currentOwner.isEmpty || currentOwner == 'local-user';
    final isSameOwner = currentOwner == owner.userId.trim();
    if (!isLocalWallet && !isSameOwner) {
      throw StateError(
        'This device holds a wallet linked to a different Google account. '
        'Sign in with that account from the sign-in screen to open it.',
      );
    }
    final active = _activeUser;
    if (active != null &&
        active.isAuthenticated &&
        active.userId.trim() != owner.userId.trim()) {
      throw StateError(
        'This device holds a wallet linked to a different Google account. '
        'Sign in with that account from the sign-in screen to open it.',
      );
    }
    final localActive =
        (active?.isLocalOwner ?? false) ||
        (active == null && allowUnclaimedLocal) ||
        (isSameOwner &&
            active != null &&
            active.userId.trim() == owner.userId.trim());
    if (!localActive) {
      throw StateError(
        'Only the offline wallet can be moved to a Google account.',
      );
    }
  }

  /// Offline → Google upgrade ("keep this device" / "merge"): moves the
  /// offline wallet to [owner] in one serialized step — drain captures queued
  /// for the local owner, re-key secure account fields, stamp the owner and
  /// commit it as unsynced so cloud sync uploads it. [transform] receives the
  /// re-keyed wallet and may return a different wallet of the same owner
  /// (used to merge with the cloud wallet).
  Future<void> adoptLocalWalletForOwner(
    LedgerUserIdentity owner, {
    LedgerState Function(LedgerState rekeyed)? transform,
    bool allowUnclaimedLocal = false,
  }) => _runMutation(() async {
    _requireOfflineWalletFor(owner, allowUnclaimedLocal: allowUnclaimedLocal);
    final currentOwner = state.userId.trim();
    if (currentOwner.isEmpty ||
        (currentOwner == 'local-user' && state.userId != 'local-user')) {
      final claimed = await rekeyLedgerForOwner(state, 'local-user');
      _checkSession();
      state = claimed;
    }
    try {
      await _processQueuedCaptures('sms');
      await _processQueuedCaptures('notification');
    } catch (error) {
      if (error is StaleLedgerSessionException) rethrow;
      // The upgrade still completes (the entries stay queued for the next
      // drain), but the failure is surfaced in capture diagnostics.
      debugPrint(
        'Capture drain failed during offline upgrade: ${error.runtimeType}',
      );
      try {
        await CaptureDiagnostics.recordEvent(
          ownerId: owner.userId,
          CaptureDiagnosticEvent(
            id: 'diag-${DateTime.now().microsecondsSinceEpoch}',
            timestamp: DateTime.now(),
            source: 'capture',
            stage: 'offline-upgrade',
            decision: 'error',
            errorMessage: '${error.runtimeType}',
          ),
        );
      } catch (diagnosticsError) {
        debugPrint(
          'Could not record offline-upgrade capture failure: ${diagnosticsError.runtimeType}',
        );
      }
    }
    _checkSession();
    final previousActiveUser = _activeUser;
    final previousState = state;
    final prefs = await SharedPreferences.getInstance();
    _checkSession();
    final previousLastOwnerId = prefs.getString(_lastActiveUserIdKey);
    final previousUnsynced = prefs.getBool('has_unsynced_changes');
    final previousModifiedAt = prefs.getString('last_local_modified_at');
    _spoolPollTimer?.cancel();
    _spoolPollTimer = null;
    try {
      await CaptureQueue.client.configure(null);
    } catch (error) {
      if (error is StaleLedgerSessionException) rethrow;
      debugPrint(
        'Ignoring capture reconfigure error during offline upgrade: $error',
      );
    }
    _checkSession();
    try {
      final rekeyed = await rekeyLedgerForOwner(state, owner.userId);
      _checkSession();
      final next = transform == null ? rekeyed : transform(rekeyed);
      if (next.userId != owner.userId) {
        throw StateError('The migrated wallet has the wrong owner.');
      }
      _activeUser = owner;
      await _commit(next, publishAfterSave: true, runAutomations: false);
    } catch (error) {
      if (error is! StaleLedgerSessionException) {
        _activeUser = previousActiveUser;
        state = previousState;
        await _restoreLedgerPrefFlags(
          prefs,
          previousLastOwnerId: previousLastOwnerId,
          previousUnsynced: previousUnsynced,
          previousModifiedAt: previousModifiedAt,
        );
        try {
          await _publishCaptureConfiguration();
        } catch (captureError) {
          debugPrint(
            'Could not restore capture config after failed upgrade: $captureError',
          );
        }
        _syncSpoolPolling();
      }
      rethrow;
    }
    try {
      await _publishCaptureConfiguration();
    } catch (error) {
      if (error is StaleLedgerSessionException) rethrow;
      debugPrint(
        'Ignoring capture publish error during offline upgrade: $error',
      );
    }
    _checkSession();
    _syncSpoolPolling();
    _setLoadState(
      LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
    );
  });

  /// Offline → Google upgrade ("use cloud wallet"): leaves the device exactly
  /// like a fresh sign-in so the standard cloud restore pulls the account's
  /// wallet. The offline wallet is first re-keyed for [owner] and written to
  /// its dedicated pre-upgrade backup ([getPreUpgradeBackupFile]); if that
  /// safety copy cannot be written nothing changes. Web builds keep no
  /// on-device copy, which the confirmation copy states.
  Future<void> resetLocalWalletForCloudOwner(
    LedgerUserIdentity owner, {
    bool allowUnclaimedLocal = false,
  }) => _runMutation(() async {
    _requireOfflineWalletFor(owner, allowUnclaimedLocal: allowUnclaimedLocal);
    _spoolPollTimer?.cancel();
    _spoolPollTimer = null;
    _prefsSaveTimer?.cancel();
    _prefsSaveTimer = null;
    _autoBackupTimer?.cancel();
    _autoBackupTimer = null;
    try {
      await CaptureQueue.client.configure(null);
    } catch (error) {
      if (error is StaleLedgerSessionException) rethrow;
      debugPrint(
        'Ignoring capture reconfigure error during offline reset: $error',
      );
    }
    _checkSession();
    try {
      if (hasLocalCustomisation(state) &&
          !LedgerProvidersConfig.disableAutoBackup) {
        await _writePreUpgradeBackup(state, owner);
        _checkSession();
      }
      final prefs = await SharedPreferences.getInstance();
      _checkSession();
      final previousActiveUser = _activeUser;
      final previousState = state;
      final previousLastOwnerId = prefs.getString(_lastActiveUserIdKey);
      final previousUnsynced = prefs.getBool('has_unsynced_changes');
      final previousModifiedAt = prefs.getString('last_local_modified_at');
      var clearedRepository = false;
      try {
        // Persist ownership before clearing disk storage so a failed preference
        // write never leaves the local wallet wiped behind an offline owner.
        if (!await prefs.setString(_lastActiveUserIdKey, owner.userId)) {
          throw StateError('Could not persist wallet ownership.');
        }
        _checkSession();
        await _repository.clear();
        clearedRepository = true;
        _checkSession();
        if (!await prefs.remove('has_unsynced_changes')) {
          throw StateError('Could not clear unsynced flag.');
        }
        if (!await prefs.remove('last_local_modified_at')) {
          throw StateError('Could not clear local modified timestamp.');
        }
        _checkSession();
        _activeUser = owner;
        state = emptyLedgerState(userId: owner.userId);
        _setLoadState(const LedgerLoadState.ready(hasPersistedLedger: false));
      } catch (error) {
        if (error is! StaleLedgerSessionException) {
          _activeUser = previousActiveUser;
          state = previousState;
          if (clearedRepository) {
            try {
              await _repository.save(previousState);
            } catch (restoreError) {
              debugPrint(
                'Could not restore local wallet after failed reset: ${restoreError.runtimeType}',
              );
            }
          }
          await _restoreLedgerPrefFlags(
            prefs,
            previousLastOwnerId: previousLastOwnerId,
            previousUnsynced: previousUnsynced,
            previousModifiedAt: previousModifiedAt,
          );
        }
        rethrow;
      }
    } catch (error) {
      if (error is! StaleLedgerSessionException) {
        try {
          await _publishCaptureConfiguration();
        } catch (captureError) {
          debugPrint(
            'Could not restore capture config after failed reset: $captureError',
          );
        }
        _syncSpoolPolling();
      }
      rethrow;
    }
  });

  Future<void> purgeAllLocalData({LedgerUserIdentity? userOverride}) {
    if (userOverride == null ||
        state.userId == userOverride.userId ||
        _activeUser?.userId == userOverride.userId) {
      invalidatePendingOperations();
    }
    return _runMutation(
      () => _purgeAllLocalData(userOverride),
      allowDuringDeletion: true,
    );
  }

  Future<void> _purgeAllLocalData(LedgerUserIdentity? owner) async {
    _spoolPollTimer?.cancel();
    _prefsSaveTimer?.cancel();
    _autoBackupTimer?.cancel();
    await _backupTail;
    _checkSession();
    await deleteAllAutoBackupFiles(userOverride: owner ?? _activeUser);
    final target = owner?.userId ?? _activeUser?.userId ?? state.userId;
    await CaptureQueue.client.purge(target);
    await CaptureDiagnostics.clear(ownerId: target);
    _checkSession();
    if (state.userId != target && _activeUser?.userId != target) return;
    _activeUser = null;
    await _repository.clear();
    await _clearLocalSyncFlags();
    state = emptyLedgerState();
    _setLoadState(const LedgerLoadState.ready(hasPersistedLedger: false));
  }

  bool _isSpoolPollingPaused = false;

  void pauseSpoolPolling() {
    _isSpoolPollingPaused = true;
    _spoolPollTimer?.cancel();
    _spoolPollTimer = null;
  }

  /// The single resume-time owner of capture spool processing. Pass
  /// [drainSpools] false when a capture route is about to drain the spools
  /// itself before navigating.
  void resumeSpoolPolling({bool drainSpools = true}) {
    _isSpoolPollingPaused = false;
    if (isDeletionPending || !(_activeUser?.ownsDeviceWallet ?? false)) return;
    if (drainSpools) drainCaptureSpoolsInBackground('resume');
    _syncSpoolPolling();
  }

  void _syncSpoolPolling() {
    _spoolPollTimer?.cancel();
    _spoolPollTimer = null;
    if (_isSpoolPollingPaused ||
        !mounted ||
        isDeletionPending ||
        !(_activeUser?.ownsDeviceWallet ?? false)) {
      return;
    }
    if (foundation.kIsWeb ||
        !Platform.isAndroid ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }

    _spoolPollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted ||
          isDeletionPending ||
          !(_activeUser?.ownsDeviceWallet ?? false)) {
        return;
      }
      drainCaptureSpoolsInBackground('poll');
    });
  }

  Account? _applyStatementToAccount({
    required LedgerState currentState,
    required BillStatementNotice notice,
    Account? matchedAccount,
  }) {
    final targetAccount =
        matchedAccount ?? matchAccountForStatement(currentState, notice);
    if (targetAccount == null) return null;

    final details = Map<String, String>.from(
      targetAccount.encryptedDetails ?? const {},
    );
    if (notice.amount != null) {
      details['lastStatementAmountMinor'] = notice.amount!.amountMinor
          .toString();
      details['lastStatementCurrency'] = notice.amount!.currency;
    }
    if (notice.minAmountDue != null) {
      details['lastStatementMinDueMinor'] = notice.minAmountDue!.amountMinor
          .toString();
    }
    if (notice.dueDate != null) {
      details['lastStatementDueDate'] = notice.dueDate!.toIso8601String();
    }
    if (notice.statementDate != null) {
      details['lastStatementDate'] = notice.statementDate!.toIso8601String();
    }
    details['lastStatementUpdated'] = DateTime.now().toIso8601String();

    return targetAccount.copyWith(
      dueDay: notice.dueDay ?? targetAccount.dueDay,
      statementDay: notice.statementDay ?? targetAccount.statementDay,
      notifyDaysBeforeDue: targetAccount.notifyDaysBeforeDue ?? 3,
      encryptedDetails: details,
    );
  }

  Future<void> processSpooledSms() =>
      _runMutation(() => _processQueuedCaptures('sms'));

  Future<void> processSpooledNotifications() =>
      _runMutation(() => _processQueuedCaptures('notification'));

  /// Fire-and-forget drain of both capture spools. Failures are logged here
  /// with the [trigger] that started the drain.
  void drainCaptureSpoolsInBackground(String trigger) {
    void logFailure(String source, Object error) {
      if (error is StaleLedgerSessionException) return;
      debugPrint('Capture spool drain ($source, $trigger) failed: $error');
    }

    unawaited(
      processSpooledSms().catchError(
        (Object error) => logFailure('sms', error),
      ),
    );
    unawaited(
      processSpooledNotifications().catchError(
        (Object error) => logFailure('notification', error),
      ),
    );
  }

  /// Drains every queued capture of [source], one native page (at most 100
  /// entries) at a time, so nothing waits for the next app launch.
  Future<void> _processQueuedCaptures(String source) async {
    try {
      final seen = <String>{};
      while (true) {
        final owner = state.userId;
        final entries = await CaptureQueue.client.pending(owner, source);
        _checkSession();
        if (entries.isEmpty) break;
        var progressed = false;
        for (final entry in entries) {
          if (seen.add(entry.id)) progressed = true;
        }
        if (!progressed) {
          throw StateError('Queued $source captures were not acknowledged.');
        }
        await _processQueuedCapturePage(owner, source, entries);
      }
      await _drainPendingCaptureDismissals(state.userId);
    } catch (error) {
      debugPrint(
        'Error processing queued $source captures: ${error.runtimeType}',
      );
      rethrow;
    }
  }

  Future<void> _processQueuedCapturePage(
    String owner,
    String source,
    List<QueuedCapture> entries,
  ) async {
    {
      final receivedIds = <String>[];
      final newReceipts = <String>{};
      final newCandidates = <CaptureCandidate>[];
      final droppedAlertIds = <String>[];
      final updatedAccounts = <String, Account>{};

      for (final entry in entries) {
        final id = entry.id;
        if (state.ingressReceipts.contains(id)) {
          receivedIds.add(id);
          continue;
        }
        final payload = entry.payload;
        final body = payload['body'];
        if (body is! String ||
            body.trim().isEmpty ||
            (payload['timestamp'] != null && payload['timestamp'] is! String) ||
            (payload['nativeMatchedAmount'] != null &&
                payload['nativeMatchedAmount'] is! String) ||
            (payload['nativeMatchedTriggerWord'] != null &&
                payload['nativeMatchedTriggerWord'] is! String)) {
          await CaptureQueue.client.quarantine(
            owner,
            id,
            'Invalid capture payload types.',
          );
          _checkSession();
          continue;
        }
        receivedIds.add(id);
        newReceipts.add(id);
        final timestamp = payload['timestamp'] as String?;
        final receivedAt = timestamp == null
            ? null
            : DateTime.tryParse(timestamp)?.toLocal();
        if (payload['isBillStatement'] == true ||
            isBillStatementMessage(body)) {
          final notice = parseBillStatementNotice(
            body,
            fallbackCurrency: state.preferences.baseCurrency,
            receivedAt: receivedAt,
          );
          if (notice != null) {
            final account = _applyStatementToAccount(
              currentState: state,
              notice: notice,
            );
            if (account != null) updatedAccounts[account.id] = account;
          }
        }
        final preferences = state.preferences;
        final result = _evaluateCaptureMessage(
          rawText: body,
          source: source,
          triggerWords: source == 'sms'
              ? preferences.smsTriggerWords
              : preferences.notificationTriggerWords,
          ignoreWords: source == 'sms'
              ? preferences.smsIgnoreWords
              : preferences.notificationIgnoreWords,
          receivedAt: receivedAt,
          nativeAccepted: true,
          notificationShown: payload['notificationShown'] == true,
          forceQueue: true,
          additionalCandidates: newCandidates,
          nativeMatchedTriggerWord:
              payload['nativeMatchedTriggerWord'] as String?,
          sender: payload['sender'] as String?,
          packageName: payload['packageName'] as String?,
          appName: payload['appName'] as String?,
          preferredCandidateId: payload['candidateId'] as String?,
        );
        if (result.queued && result.candidate != null) {
          newCandidates.add(result.candidate!);
        } else if (payload['notificationShown'] == true) {
          final alertId = payload['candidateId'];
          if (alertId is String && alertId.startsWith(_nativeCandidatePrefix)) {
            droppedAlertIds.add(alertId);
          }
        }
        await CaptureDiagnostics.recordResult(
          ownerId: owner,
          stage: 'spool-$source',
          result: result,
          privacyMode: preferences.privacyModeEnabled,
        );
      }

      if (newReceipts.isNotEmpty) {
        await _commit(
          state.copyWith(
            accounts: updatedAccounts.isEmpty
                ? state.accounts
                : [
                    for (final account in state.accounts)
                      updatedAccounts[account.id] ?? account,
                  ],
            ingressReceipts: {...state.ingressReceipts, ...newReceipts},
            captureCandidates: [...newCandidates, ...state.captureCandidates],
          ),
        );
      }
      await CaptureQueue.client.acknowledge(owner, receivedIds);
      _checkSession();
      _cancelCaptureAlerts(droppedAlertIds);
      if (receivedIds.isNotEmpty) {
        state = state.copyWith(
          ingressReceipts: state.ingressReceipts.difference(
            receivedIds.toSet(),
          ),
        );
        await _repository.save(state);
        _checkSession();
      }
    }
  }

  Future<void> _drainPendingCaptureDismissals(String owner) async {
    final dismissedIds = await CaptureQueue.client.pendingDismissals(owner);
    _checkSession();
    if (dismissedIds.isEmpty) return;
    final dismissedSet = dismissedIds.toSet();
    var changed = false;
    final nextCandidates = [
      for (final candidate in state.captureCandidates)
        if (dismissedSet.contains(candidate.id) &&
            candidate.status == 'pending')
          () {
            changed = true;
            return candidate.copyWith(status: 'rejected');
          }()
        else
          candidate,
    ];
    if (changed) {
      await _commit(state.copyWith(captureCandidates: nextCandidates));
    }
    await CaptureQueue.client.acknowledgeDismissals(owner, dismissedIds);
    _checkSession();
  }

  Future<void> dismissCaptureFromSystemNotification(
    String candidateId, {
    String? expectedOwner,
  }) => _runMutation(() async {
    final active = _activeUser;
    if (active == null || !active.ownsDeviceWallet) return;
    final owner = state.userId;
    if (expectedOwner != null && expectedOwner != owner) return;
    var foundInState = false;
    var changed = false;
    final nextCandidates = [
      for (final candidate in state.captureCandidates)
        if (candidate.id == candidateId)
          () {
            foundInState = true;
            if (candidate.status == 'pending') {
              changed = true;
              return candidate.copyWith(status: 'rejected');
            }
            return candidate;
          }()
        else
          candidate,
    ];
    if (changed) {
      await _commit(state.copyWith(captureCandidates: nextCandidates));
    }
    // Only acknowledge in native storage once the candidate actually exists in
    // Flutter state; an early dismiss before spool drain stays recorded so the
    // drain path still sees and rejects it if needed.
    if (foundInState) {
      await CaptureQueue.client.acknowledgeDismissals(owner, [candidateId]);
    }
    _checkSession();
  });

  Future<void> createStarterWallet({
    required String userId,
    required String accountName,
    required String currency,
    required Color accountColor,
    String accountType = 'bank',
    int openingBalanceMinor = 0,
  }) => _runMutation(() async {
    if (_hasWalletData(state)) {
      return;
    }

    final normalizedCurrency = currency.trim().toUpperCase().isEmpty
        ? kDefaultCurrency
        : currency.trim().toUpperCase();
    final preferences = LedgerPreferences(
      baseCurrency: normalizedCurrency,
      displayCurrency: normalizedCurrency,
      enabledCurrencies: [normalizedCurrency],
      locale: normalizedCurrency == kDefaultCurrency ? kDefaultLocale : 'en_US',
    );
    final starter = emptyLedgerState(userId: userId, preferences: preferences);
    final account = Account(
      id: _newId('acc'),
      name: accountName.trim().isEmpty
          ? '$normalizedCurrency account'
          : accountName.trim(),
      type: accountType,
      currency: normalizedCurrency,
      openingBalance: Money(
        amountMinor: openingBalanceMinor,
        currency: normalizedCurrency,
      ),
      color: accountColor,
      sortOrder: 1,
    );
    await _commit(starter.copyWith(accounts: [account]));
  });

  /// Initializes a fresh wallet in one ledger write. IDs from an earlier
  /// failed attempt may be replaced, but unrelated wallet data is never touched.
  Future<bool> initializeOnboardingWallet({
    required String ownerId,
    required List<Account> accounts,
    required Set<String> attemptedAccountIds,
    required LedgerPreferences Function(LedgerPreferences) updatePreferences,
  }) => _runMutation(() async {
    if ((_activeUser != null && _activeUser!.userId != ownerId) ||
        (state.userId != ownerId && state.userId != 'local-user')) {
      throw const StaleLedgerSessionException();
    }
    final ids = accounts.map((account) => account.id).toSet();
    if (ids.length != accounts.length ||
        !attemptedAccountIds.containsAll(ids)) {
      throw StateError('Invalid onboarding account IDs.');
    }
    if (state.hasAuthoritativeEmptyWallet ||
        hasWalletUserData(
          state.copyWith(
            accounts: state.accounts
                .where((account) => !attemptedAccountIds.contains(account.id))
                .toList(),
          ),
        )) {
      return false;
    }
    await _commit(
      state.copyWith(
        accounts: accounts,
        preferences: updatePreferences(state.preferences),
      ),
      publishAfterSave: true,
    );
    return true;
  });

  /// Unencrypted archive for the explicit "Unencrypted export" option. It is
  /// readable by anyone, so secure account details are left out.
  String exportArchive({String source = 'flutter-unencrypted-export'}) {
    return encodePlainExport(state, source: source);
  }

  /// Password-protected export that restores on any phone, secure details
  /// included.
  Future<String> exportPortableBackup(String passphrase) =>
      encodePortableBackup(state, passphrase);

  /// Names of accounts whose secure details cannot be opened on this device,
  /// so a password-protected export would not carry them in readable form.
  Future<List<String>> unreadableSecureAccounts() =>
      findUnreadableSecureAccounts(state);

  Future<void> importArchive(
    String archiveSource, {
    bool force = false,
    String? passphrase,
  }) => _runMutation(() async {
    final localOwner = _activeUser?.isLocalOwner ?? false;
    final incoming = await decodeBackup(
      archiveSource,
      passphrase: passphrase,
      targetUserId: _activeUser?.userId ?? state.userId,
      allowLegacy: true,
      rewrapForImport: true,
      adoptAsLocalOwner: localOwner,
    );
    _checkSession();
    final active = _activeUser;
    if (!force &&
        active != null &&
        active.isAuthenticated &&
        incoming.userId.isNotEmpty &&
        incoming.userId != 'local-user' &&
        incoming.userId != active.userId) {
      throw Exception(
        'Restore rejected: This backup belongs to a different account. '
        'Restoring it will replace this account\'s wallet data.',
      );
    }
    if (!force && !LedgerState.isIncomingLedgerSafer(state, incoming)) {
      throw Exception(
        'Restore rejected: Your current local data is newer or has more '
        'transactions than the backup you are trying to restore. '
        'This prevents accidental data loss.',
      );
    }
    final stamped = (active != null && active.ownsDeviceWallet)
        ? incoming.copyWith(userId: active.userId)
        : incoming;
    await _commit(
      stamped.copyWith(
        hasAuthoritativeEmptyWallet: !hasWalletUserData(stamped),
      ),
      runAutomations: false,
    );
    _setLoadState(
      LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
    );
  });

  bool _isRestoring = false;

  Future<int> restoreLedgerState(
    LedgerState next, {
    String? expectedUserId,
    int? expectedLocalRevision,
    bool allowUnsyncedMerge = false,
  }) => _runMutation(() async {
    if (expectedUserId != null && _activeUser?.userId != expectedUserId) {
      throw const StaleLedgerSessionException();
    }
    if (expectedLocalRevision != null &&
        state.localRevision != expectedLocalRevision) {
      throw StateError('The local wallet changed during cloud restore.');
    }
    final prefs = await SharedPreferences.getInstance();
    _checkSession();
    if (!allowUnsyncedMerge &&
        expectedUserId != null &&
        (prefs.getBool('has_unsynced_changes') ?? false)) {
      throw StateError('Local changes are waiting to be uploaded.');
    }
    _isRestoring = true;
    try {
      await _commit(next.copyWith(version: currentLedgerStateVersion));
      _setLoadState(
        LedgerLoadState.ready(hasPersistedLedger: _hasWalletData(state)),
      );
      return state.localRevision;
    } finally {
      _isRestoring = false;
    }
  });

  Future<void> setHomeWidgetPreferences({
    List<String>? order,
    List<String>? hidden,
    Map<String, String>? sizes,
    Map<String, String>? filters,
  }) => _runMutation(() async {
    final preferences = state.preferences;
    await _commit(
      state.copyWith(
        preferences: preferences.copyWith(
          homeWidgetOrder: _normalizeStringList(
            order ?? preferences.homeWidgetOrder,
          ),
          homeWidgetHidden: _normalizeStringList(
            hidden ?? preferences.homeWidgetHidden,
          ),
          homeWidgetSizes: _normalizeStringMap(
            sizes ?? preferences.homeWidgetSizes,
          ),
          homeWidgetFilters: _normalizeStringMap(
            filters ?? preferences.homeWidgetFilters,
          ),
        ),
      ),
      markUnsynced: false,
    );
  });

  Future<void> setHomeWidgetOrder(List<String> order) async {
    await setHomeWidgetPreferences(order: order);
  }

  Future<void> resetHomeWidgetOrder() => _runMutation(() async {
    const defaults = LedgerPreferences();
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(
          homeWidgetOrder: defaults.homeWidgetOrder,
          homeWidgetHidden: defaults.homeWidgetHidden,
          homeWidgetSizes: defaults.homeWidgetSizes,
          homeWidgetFilters: defaults.homeWidgetFilters,
        ),
      ),
      markUnsynced: false,
    );
  });

  Future<void> setLocale(String locale) => _runMutation(() async {
    await _commit(
      state.copyWith(preferences: state.preferences.copyWith(locale: locale)),
    );
  });

  Future<void> setStartDayOfMonth(int day) => _runMutation(() async {
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(startDayOfMonth: day),
      ),
    );
  });

  Timer? _prefsSaveTimer;

  /// Replaces a complete snapshot. Field edits should use [updatePreferencesWith].
  Future<void> updatePreferences(LedgerPreferences preferences) =>
      updatePreferencesWith((_) => preferences);

  // Local-only UI preferences (privacy mode, show-archived, home-widget
  // layout/filters) deliberately do not count: they are per-device and
  // must not mark the ledger dirty or trigger a cloud upload.
  static bool _hasSyncablePreferencesChange(
    LedgerPreferences before,
    LedgerPreferences after,
  ) {
    return before.baseCurrency != after.baseCurrency ||
        before.displayCurrency != after.displayCurrency ||
        !foundation.listEquals(
          before.enabledCurrencies,
          after.enabledCurrencies,
        ) ||
        before.locale != after.locale ||
        before.startDayOfMonth != after.startDayOfMonth ||
        !foundation.listEquals(
          before.futureGenerationRules,
          after.futureGenerationRules,
        ) ||
        before.glassFinish != after.glassFinish ||
        before.glassIntensity != after.glassIntensity ||
        before.glassSpecularOpacity != after.glassSpecularOpacity ||
        before.glassSpecularSaturation != after.glassSpecularSaturation ||
        before.glassRefractionLevel != after.glassRefractionLevel ||
        before.glassBlurLevel != after.glassBlurLevel ||
        before.glassProgressiveBlurStrength !=
            after.glassProgressiveBlurStrength ||
        before.glassBackgroundOpacity != after.glassBackgroundOpacity ||
        before.glassInteractionStrength != after.glassInteractionStrength ||
        !foundation.mapEquals(
          before.glassComponentOptics,
          after.glassComponentOptics,
        ) ||
        before.notificationInboxEnabled != after.notificationInboxEnabled ||
        before.deviceNotificationsEnabled != after.deviceNotificationsEnabled ||
        before.channelScheduledEnabled != after.channelScheduledEnabled ||
        !foundation.listEquals(
          before.readNotificationIds,
          after.readNotificationIds,
        ) ||
        !foundation.listEquals(
          before.dismissedNotificationIds,
          after.dismissedNotificationIds,
        ) ||
        before.smsCaptureEnabled != after.smsCaptureEnabled ||
        !foundation.listEquals(before.smsTriggerWords, after.smsTriggerWords) ||
        !foundation.listEquals(before.smsIgnoreWords, after.smsIgnoreWords) ||
        !foundation.listEquals(
          before.smsBlockPatterns,
          after.smsBlockPatterns,
        ) ||
        before.notificationCaptureEnabled != after.notificationCaptureEnabled ||
        !foundation.listEquals(
          before.notificationTriggerWords,
          after.notificationTriggerWords,
        ) ||
        !foundation.listEquals(
          before.notificationIgnoreWords,
          after.notificationIgnoreWords,
        ) ||
        !foundation.listEquals(
          before.notificationTargetPackages,
          after.notificationTargetPackages,
        ) ||
        !foundation.mapEquals(
          before.merchantCategoryRules,
          after.merchantCategoryRules,
        ) ||
        before.hideSkippedInHistory != after.hideSkippedInHistory ||
        before.showExcludedAccounts != after.showExcludedAccounts ||
        !foundation.listEquals(before.automationRules, after.automationRules) ||
        !foundation.listEquals(before.savedTags, after.savedTags) ||
        !foundation.listEquals(before.loanPriorityIds, after.loanPriorityIds) ||
        before.loanPayoffDelayDays != after.loanPayoffDelayDays ||
        before.forecastEmergencyCashMinor != after.forecastEmergencyCashMinor ||
        before.forecastExtraAllocationPercent !=
            after.forecastExtraAllocationPercent;
  }

  Future<void> updatePreferencesWith(
    LedgerPreferences Function(LedgerPreferences) update,
  ) => _runMutation(() async {
    _assertEditableForCurrentSession();
    final before = state.preferences;
    final preferences = update(before);
    final active = _activeUser;
    if (_hasSyncablePreferencesChange(before, preferences)) {
      final prefs = await SharedPreferences.getInstance();
      _checkSession();
      final alreadyDirty = prefs.getBool('has_unsynced_changes') == true;
      if (!alreadyDirty || _prefsSaveTimer == null) {
        if (!await prefs.setBool('has_unsynced_changes', true) ||
            !await prefs.setString(
              'last_local_modified_at',
              DateTime.now().toUtc().toIso8601String(),
            )) {
          throw StateError('Could not record the preference edit.');
        }
        _checkSession();
      }
    }
    state = state.copyWith(
      localRevision: state.localRevision + 1,
      userId:
          (active != null &&
              active.isAuthenticated &&
              (state.userId.isEmpty || state.userId == 'local-user'))
          ? active.userId
          : state.userId,
      preferences: preferences,
    );
    if (_capturePreferencesChanged(before, preferences)) {
      if (!before.privacyModeEnabled && preferences.privacyModeEnabled) {
        unawaited(NotificationService.cancelAll());
      }
      await _publishCaptureConfiguration();
      _checkSession();
      _syncSpoolPolling();
    }

    // Debounce the heavy disk/cloud save to avoid OutOfMemory / extreme jank during slider drags
    _prefsSaveTimer?.cancel();
    final epoch = _sessionEpoch;
    _prefsSaveTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted || epoch != _sessionEpoch) return;
      unawaited(
        _runMutation(() async {
          await _repository.save(state);
          _checkSession();
        }),
      );
    });
  });

  Future<void> setDisplayCurrency(String currency) => _runMutation(() async {
    final normalized = currency.trim().toUpperCase();
    if (normalized.isEmpty) return;
    final enabled = <String>{
      ...state.preferences.enabledCurrencies.map(
        (value) => value.toUpperCase(),
      ),
      state.preferences.baseCurrency.toUpperCase(),
      normalized,
    }.toList()..sort();
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(
          displayCurrency: normalized,
          enabledCurrencies: enabled,
        ),
      ),
    );
  });

  Future<void> addTransaction({
    required String type,
    required String accountId,
    required int amountMinor,
    String status = 'cleared',
    String source = 'manual',
    String? counterAccountId,
    String? categoryId,
    String? paymentMethod,
    String? name,
    String? notes,
    List<String>? tags,
    DateTime? occurredAt,
  }) async {
    await upsertTransaction(
      type: type,
      accountId: accountId,
      amountMinor: amountMinor,
      status: status,
      source: source,
      counterAccountId: counterAccountId,
      categoryId: categoryId,
      paymentMethod: paymentMethod,
      name: name,
      notes: notes,
      tags: tags,
      occurredAt: occurredAt,
    );
  }

  Future<TransactionRecord> upsertTransaction({
    String? id,
    required String type,
    required String accountId,
    required int amountMinor,
    String status = 'cleared',
    String source = 'manual',
    String? counterAccountId,
    int? counterAmountMinor,
    int? originalAmountMinor,
    String? originalCurrency,
    String? categoryId,
    String? paymentMethod,
    String? locationLabel,
    String? name,
    String? notes,
    List<String>? tags,
    DateTime? occurredAt,
    String? recurrenceFrequency,
    int? recurrenceInterval,
    List<int>? recurrenceDaysOfWeek,
    List<int>? recurrenceDaysOfMonth,
    DateTime? recurrenceEndDate,
    int? recurrenceLimit,
    bool clearRecurrenceEndDate = false,
    bool clearRecurrenceLimit = false,
    bool clearOriginalAmount = false,
    bool? isExcludedFromReports,
    String? originalTransactionId,
    String? postMode,
    List<TransactionAttachment>? attachments,
    List<TransactionSplit>? splits,
  }) => _runMutation(
    () => _upsertTransaction(
      id: id,
      type: type,
      accountId: accountId,
      amountMinor: amountMinor,
      status: status,
      source: source,
      counterAccountId: counterAccountId,
      counterAmountMinor: counterAmountMinor,
      originalAmountMinor: originalAmountMinor,
      originalCurrency: originalCurrency,
      categoryId: categoryId,
      paymentMethod: paymentMethod,
      locationLabel: locationLabel,
      name: name,
      notes: notes,
      tags: tags,
      occurredAt: occurredAt,
      recurrenceFrequency: recurrenceFrequency,
      recurrenceInterval: recurrenceInterval,
      recurrenceDaysOfWeek: recurrenceDaysOfWeek,
      recurrenceDaysOfMonth: recurrenceDaysOfMonth,
      recurrenceEndDate: recurrenceEndDate,
      recurrenceLimit: recurrenceLimit,
      clearRecurrenceEndDate: clearRecurrenceEndDate,
      clearRecurrenceLimit: clearRecurrenceLimit,
      clearOriginalAmount: clearOriginalAmount,
      isExcludedFromReports: isExcludedFromReports,
      originalTransactionId: originalTransactionId,
      postMode: postMode,
      attachments: attachments,
      splits: splits,
    ),
  );

  Future<TransactionRecord> _upsertTransaction({
    String? id,
    required String type,
    required String accountId,
    required int amountMinor,
    String status = 'cleared',
    String source = 'manual',
    String? counterAccountId,
    int? counterAmountMinor,
    int? originalAmountMinor,
    String? originalCurrency,
    String? categoryId,
    String? paymentMethod,
    String? locationLabel,
    String? name,
    String? notes,
    List<String>? tags,
    DateTime? occurredAt,
    String? recurrenceFrequency,
    int? recurrenceInterval,
    List<int>? recurrenceDaysOfWeek,
    List<int>? recurrenceDaysOfMonth,
    DateTime? recurrenceEndDate,
    int? recurrenceLimit,
    bool clearRecurrenceEndDate = false,
    bool clearRecurrenceLimit = false,
    bool clearOriginalAmount = false,
    bool? isExcludedFromReports,
    String? originalTransactionId,
    String? postMode,
    List<TransactionAttachment>? attachments,
    List<TransactionSplit>? splits,
  }) async {
    final sourceAccount = accountById(state, accountId);
    if (sourceAccount == null) {
      throw StateError('Choose an account before saving.');
    }
    final existing = id == null ? null : _transactionById(state, id);
    final counterAccount = accountById(state, counterAccountId);
    // Records saved before this check may already lack a counter account;
    // they can still change status, but new ones must name a destination.
    if (counterAccountTypes.contains(type) &&
        counterAccount == null &&
        (existing == null ||
            existing.type != type ||
            existing.counterAccountId != null)) {
      throw StateError('Choose a destination account before saving.');
    }
    final effectiveAmountMinor = type == 'adjustment'
        ? amountMinor
        : amountMinor.abs();
    final amount = Money(
      amountMinor: effectiveAmountMinor,
      currency: sourceAccount.currency,
    );
    if (splits != null && splits.isNotEmpty) {
      if (!splittableTransactionTypes.contains(type)) {
        throw ArgumentError('Only expenses and income can be split.');
      }
      final error = splitLinesError(splits, amount.amountMinor);
      if (error != null) throw ArgumentError(error);
      for (final line in splits) {
        if (categoryById(state, line.categoryId) == null) {
          throw StateError('Category not found.');
        }
      }
    }
    final baseCurrency = state.preferences.baseCurrency.toUpperCase();
    final baseAmount =
        (existing != null &&
            existing.amount == amount &&
            existing.baseAmount.currency.toUpperCase() == baseCurrency)
        ? existing.baseAmount
        : convertMoneyForDisplay(state, amount, baseCurrency);

    Money? originalAmount;
    if (clearOriginalAmount) {
      originalAmount = null;
    } else if (originalAmountMinor != null &&
        originalCurrency != null &&
        originalCurrency.toUpperCase() !=
            sourceAccount.currency.toUpperCase()) {
      originalAmount = Money(
        amountMinor: originalAmountMinor,
        currency: originalCurrency.toUpperCase(),
      );
    } else if (originalCurrency != null &&
        originalCurrency.toUpperCase() ==
            sourceAccount.currency.toUpperCase()) {
      originalAmount = null;
    } else {
      originalAmount = existing?.originalAmount;
    }

    Money? counterAmount;
    if (counterAccount != null) {
      if (counterAccount.id == sourceAccount.id) {
        throw StateError('Source and destination accounts must be different.');
      }
      if (counterAmountMinor != null) {
        if (effectiveAmountMinor != 0 && counterAmountMinor <= 0) {
          throw StateError('Destination amount must be greater than zero.');
        }
        counterAmount = Money(
          amountMinor: counterAmountMinor,
          currency: counterAccount.currency,
        );
      } else if (counterAccount.currency.toUpperCase() ==
          sourceAccount.currency.toUpperCase()) {
        counterAmount = amount;
      } else {
        final lookupState = existing == null
            ? state
            : state.copyWith(
                transactions: state.transactions
                    .where((t) => t.id != existing.id)
                    .toList(),
              );
        final converted = convertMoneyForDisplay(
          lookupState,
          amount,
          counterAccount.currency,
        );
        if (converted.currency.toUpperCase() ==
            counterAccount.currency.toUpperCase()) {
          counterAmount = converted;
        } else if (existing?.counterAmount != null &&
            existing!.counterAmount!.currency.toUpperCase() ==
                counterAccount.currency.toUpperCase() &&
            existing.counterAmount!.amountMinor > 0 &&
            existing.amount.amountMinor == effectiveAmountMinor) {
          counterAmount = existing.counterAmount;
        } else {
          throw StateError(
            'No exchange rate found between ${sourceAccount.currency.toUpperCase()} and ${counterAccount.currency.toUpperCase()}. Enter the destination amount explicitly.',
          );
        }
      }
    }

    double? fxRate;
    if (counterAmount != null &&
        counterAmount.currency.toUpperCase() != amount.currency.toUpperCase() &&
        amount.amountMinor != 0) {
      final counterMajor =
          counterAmount.amountMinor /
          math.pow(10, minorUnits(counterAmount.currency));
      final sourceMajor =
          amount.amountMinor / math.pow(10, minorUnits(amount.currency));
      if (sourceMajor != 0) {
        fxRate = counterMajor / sourceMajor;
      }
    }

    double? originalFxRate;
    if (originalAmount != null &&
        originalAmount.currency.toUpperCase() !=
            amount.currency.toUpperCase() &&
        originalAmount.amountMinor != 0) {
      final sourceMajor =
          amount.amountMinor / math.pow(10, minorUnits(amount.currency));
      final originalMajor =
          originalAmount.amountMinor /
          math.pow(10, minorUnits(originalAmount.currency));
      if (originalMajor != 0) {
        originalFxRate = sourceMajor / originalMajor;
      }
    }

    final transaction = TransactionRecord(
      id: existing?.id ?? id ?? _newId('tx'),
      type: type,
      status: status,
      source: source,
      accountId: sourceAccount.id,
      counterAccountId: counterAccount?.id,
      amount: amount,
      baseAmount: baseAmount,
      counterAmount: counterAmount,
      originalAmount: originalAmount,
      fxRate: fxRate,
      originalFxRate: originalFxRate,
      categoryId:
          type == 'transfer' || type == 'adjustment' || type == cardPaymentType
          ? null
          : (splits != null && splits.isNotEmpty
                ? splits.first.categoryId
                : categoryId),
      // `null` keeps the stored text; a blank string from an editor clears it.
      locationLabel: locationLabel == null
          ? existing?.locationLabel
          : _blankToNull(locationLabel),
      paymentMethod: paymentMethod == null
          ? existing?.paymentMethod
          : _blankToNull(paymentMethod),
      name: name == null ? existing?.name : _blankToNull(name),
      notes: _blankToNull(notes),
      importBatchId: existing?.importBatchId,
      occurredAt: occurredAt ?? existing?.occurredAt ?? DateTime.now(),
      recurrenceFrequency: recurrenceFrequency ?? existing?.recurrenceFrequency,
      recurrenceInterval:
          recurrenceInterval ?? existing?.recurrenceInterval ?? 1,
      recurrenceDaysOfWeek: _mergeRecurrenceDays(
        recurrenceDaysOfWeek,
        existing?.recurrenceDaysOfWeek,
      ),
      recurrenceDaysOfMonth: _mergeRecurrenceDays(
        recurrenceDaysOfMonth,
        existing?.recurrenceDaysOfMonth,
      ),
      recurrenceEndDate: clearRecurrenceEndDate
          ? null
          : (recurrenceEndDate ?? existing?.recurrenceEndDate),
      recurrenceLimit: clearRecurrenceLimit
          ? null
          : (recurrenceLimit ?? existing?.recurrenceLimit),
      attachments: attachments ?? existing?.attachments ?? const [],
      tags: tags ?? existing?.tags ?? const [],
      isReimbursable: existing?.isReimbursable ?? false,
      isTaxDeductible: existing?.isTaxDeductible ?? false,
      isExcludedFromReports:
          isExcludedFromReports ?? existing?.isExcludedFromReports ?? false,
      sourceConfidence: existing?.sourceConfidence,
      externalRef: existing?.externalRef,
      originalTransactionId:
          originalTransactionId ?? existing?.originalTransactionId,
      // null keeps the plan's current mode; pass 'manual' to stop auto-post.
      postMode: postMode ?? existing?.postMode,
      splits: splits == null
          ? TransactionSplit.carryOver(
              existing?.splits ?? const [],
              type: type,
              amountMinor: amount.amountMinor,
            )
          : List.unmodifiable(splits),
    );
    final transactions = [...state.transactions];
    final index = transactions.indexWhere((item) => item.id == transaction.id);
    if (index == -1) {
      transactions.insert(0, transaction);
    } else {
      transactions[index] = transaction;
    }

    final accounts = [...state.accounts];
    final planLoan = transaction.status == 'scheduled'
        ? loanForPlan(state, transaction)
        : null;
    if (planLoan != null) {
      final loanIndex = accounts.indexWhere((a) => a.id == planLoan.id);
      if (loanIndex != -1) {
        final loan = accounts[loanIndex];
        if (loan.loanDetails != null) {
          final loanCurrency = loan.currency.toUpperCase();
          Money? loanCurrencyRepayment;
          if (transaction.counterAmount != null &&
              transaction.counterAmount!.currency.toUpperCase() ==
                  loanCurrency) {
            loanCurrencyRepayment = transaction.counterAmount!;
          } else if (transaction.originalAmount != null &&
              transaction.originalAmount!.currency.toUpperCase() ==
                  loanCurrency) {
            loanCurrencyRepayment = transaction.originalAmount!;
          } else if (transaction.amount.currency.toUpperCase() ==
              loanCurrency) {
            loanCurrencyRepayment = transaction.amount;
          } else {
            loanCurrencyRepayment = tryConvertMoney(
              state,
              transaction.amount,
              loanCurrency,
            );
          }
          final updatedDetails = loan.loanDetails!.copyWith(
            repaymentAmount: loanCurrencyRepayment,
            recurrenceFrequency: transaction.recurrenceFrequency,
            recurrenceInterval: transaction.recurrenceInterval,
            recurrenceDaysOfWeek: transaction.recurrenceDaysOfWeek,
            recurrenceDaysOfMonth: transaction.recurrenceDaysOfMonth,
            clearRecurrenceDaysOfWeek: transaction.recurrenceDaysOfWeek == null,
            clearRecurrenceDaysOfMonth:
                transaction.recurrenceDaysOfMonth == null,
            recurrenceEndDate: transaction.recurrenceEndDate,
            recurrenceLimit: transaction.recurrenceLimit,
            clearRecurrenceEndDate: clearRecurrenceEndDate,
            clearRecurrenceLimit: clearRecurrenceLimit,
            repaymentStartsOn: existing == null
                ? transaction.occurredAt
                : (loan.loanDetails!.repaymentStartsOn ??
                      transaction.occurredAt),
          );
          accounts[loanIndex] = loan.copyWith(loanDetails: updatedDetails);
        }
      }
    }

    await _commit(
      state.copyWith(transactions: transactions, accounts: accounts),
    );
    return transaction;
  }

  Future<TransactionRecord> updateTransactionStatus(
    String id,
    String status, {
    DateTime? occurredAt,
  }) => _runMutation(
    () => _updateTransactionStatus(
      id,
      status,
      occurredAt: occurredAt,
      preserveRecurrenceAnchor: occurredAt != null,
    ),
  );

  Future<TransactionRecord> _updateTransactionStatus(
    String id,
    String status, {
    DateTime? occurredAt,
    bool preserveRecurrenceAnchor = false,
  }) async {
    final existing = _transactionById(state, id);
    if (existing == null) throw StateError('Transaction not found.');
    return _upsertTransaction(
      recurrenceDaysOfMonth: preserveRecurrenceAnchor
          ? anchoredRecurrenceDaysOfMonth(existing)
          : null,
      id: existing.id,
      type: existing.type,
      accountId: existing.accountId,
      amountMinor: existing.amount.amountMinor,
      status: status,
      source: existing.source,
      counterAccountId: existing.counterAccountId,
      categoryId: existing.categoryId,
      paymentMethod: existing.paymentMethod,
      name: existing.name,
      notes: existing.notes,
      tags: existing.tags,
      occurredAt: occurredAt ?? existing.occurredAt,
      recurrenceFrequency: existing.recurrenceFrequency,
      isExcludedFromReports: existing.isExcludedFromReports,
      originalAmountMinor: existing.originalAmount?.amountMinor,
      originalCurrency: existing.originalAmount?.currency,
      counterAmountMinor: existing.counterAmount?.amountMinor,
      originalTransactionId: existing.originalTransactionId,
    );
  }

  Future<TransactionRecord> postponeTransaction(String id, DateTime newDate) =>
      _runMutation(() async {
        final existing = _transactionById(state, id);
        if (existing == null) throw StateError('Transaction not found.');
        return _updateTransactionStatus(
          id,
          existing.status,
          occurredAt: newDate,
        );
      });

  Future<void> deleteTransaction(String id) => _runMutation(() async {
    await _commit(
      state.copyWith(
        transactions: state.transactions
            .where((transaction) => transaction.id != id)
            .toList(),
      ),
    );
  });

  Future<void> deleteTransactions(Set<String> ids) => _runMutation(() async {
    await _commit(
      state.copyWith(
        transactions: state.transactions
            .where((transaction) => !ids.contains(transaction.id))
            .toList(),
      ),
    );
  });

  /// Merges multiple transactions from the same account into a single transaction.
  /// The amounts are summed up, notes are merged, and the original transactions
  /// are replaced by the newly created merged transaction.
  Future<TransactionRecord> mergeTransactions({
    required Set<String> transactionIds,
    String? categoryId,
    String? name,
    String? notes,
  }) => _runMutation(() async {
    if (transactionIds.length < 2) {
      throw ArgumentError('At least 2 transactions are required to merge.');
    }

    final targetList = state.transactions
        .where((t) => transactionIds.contains(t.id))
        .toList();

    if (targetList.length != transactionIds.length) {
      throw StateError('Some transactions to merge were not found.');
    }

    if (targetList.any((t) => t.splits.isNotEmpty)) {
      throw ArgumentError('Split transactions cannot be merged.');
    }

    if (targetList.any(
      (t) =>
          t.type == 'transfer' ||
          t.type == cardPaymentType ||
          t.type == 'loan_repayment',
    )) {
      throw ArgumentError(
        'Transfers, card payments, and loan repayments cannot be merged.',
      );
    }

    // Constraint 1: Must be from the same account and same currency
    final firstAccountId = targetList.first.accountId;
    final allSameAccount = targetList.every(
      (t) => t.accountId == firstAccountId,
    );
    if (!allSameAccount) {
      throw ArgumentError(
        'All transactions must belong to the same account to be merged.',
      );
    }
    final firstCurrency = targetList.first.amount.currency.toUpperCase();
    final allSameCurrency = targetList.every(
      (t) => t.amount.currency.toUpperCase() == firstCurrency,
    );
    if (!allSameCurrency) {
      throw ArgumentError(
        'All transactions must share the same currency to be merged.',
      );
    }

    if (targetList.any(
      (t) =>
          t.status == 'scheduled' ||
          t.status == 'paused' ||
          t.status == 'void' ||
          t.status == 'skipped' ||
          t.status == 'finished',
    )) {
      throw ArgumentError(
        'Scheduled, paused, void, skipped, or finished transactions cannot be merged.',
      );
    }

    // Sort by occurredAt (newest first for latest timestamp, or oldest first)
    targetList.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final latestTx = targetList.first;
    final targetBaseCurrency = latestTx.baseAmount.currency.toUpperCase();

    final firstType = targetList.first.type;
    final allSameType = targetList.every((t) => t.type == firstType);

    int netDeltaMinor = 0;
    int netBaseDeltaMinor = 0;
    var hasUnconvertedBase = false;
    for (final t in targetList) {
      final delta = sourceDelta(t);
      netDeltaMinor += delta;
      final convertedBase =
          t.baseAmount.currency.toUpperCase() == targetBaseCurrency
          ? t.baseAmount.amountMinor.abs()
          : (tryConvertMoney(
                  state,
                  t.baseAmount,
                  targetBaseCurrency,
                )?.amountMinor.abs() ??
                tryConvertMoney(
                  state,
                  t.amount,
                  targetBaseCurrency,
                )?.amountMinor.abs());
      if (convertedBase == null) {
        hasUnconvertedBase = true;
      } else {
        netBaseDeltaMinor += delta >= 0 ? convertedBase : -convertedBase;
      }
    }

    final String mergedType;
    if (allSameType) {
      mergedType = firstType;
    } else {
      mergedType = netDeltaMinor >= 0 ? 'income' : 'expense';
    }

    // Sum amount (amountMinor)
    final totalAmountMinor = allSameType
        ? targetList.fold<int>(0, (sum, t) => sum + t.amount.amountMinor)
        : netDeltaMinor.abs();
    if (totalAmountMinor == 0) {
      throw ArgumentError(
        'Merged transactions net to zero. Delete them individually instead.',
      );
    }

    // Sum baseAmount (never mix incompatible currencies; keep sign consistent with mergedType)
    final baseSignDrifted =
        !allSameType &&
        ((netDeltaMinor > 0 && netBaseDeltaMinor < 0) ||
            (netDeltaMinor < 0 && netBaseDeltaMinor > 0));
    final int totalBaseAmountMinor;
    if (hasUnconvertedBase || baseSignDrifted) {
      final recomputed = tryConvertMoney(
        state,
        Money(amountMinor: totalAmountMinor, currency: firstCurrency),
        targetBaseCurrency,
      );
      if (recomputed == null) {
        throw ArgumentError(
          'Cannot merge transactions with different base currencies without an exchange rate to $targetBaseCurrency.',
        );
      }
      totalBaseAmountMinor = recomputed.amountMinor;
    } else {
      totalBaseAmountMinor = allSameType
          ? targetList.fold<int>(0, (sum, t) {
              // Same fallback chain as the loop above, which already proved
              // one of these conversions succeeds for every record.
              final convertedBase =
                  t.baseAmount.currency.toUpperCase() == targetBaseCurrency
                  ? t.baseAmount.amountMinor
                  : (tryConvertMoney(
                          state,
                          t.baseAmount,
                          targetBaseCurrency,
                        )?.amountMinor ??
                        convertedMinorOrZero(
                          state,
                          t.amount,
                          targetBaseCurrency,
                        ));
              return firstType == 'adjustment'
                  ? sum +
                        (t.amount.amountMinor >= 0
                            ? convertedBase.abs()
                            : -convertedBase.abs())
                  : sum + convertedBase;
            })
          : netBaseDeltaMinor.abs();
    }

    // Determine category: if passed explicitly, use it; else if all have same categoryId, use that
    final effectiveCategoryId =
        categoryId ??
        (targetList.every((t) => t.categoryId == targetList.first.categoryId)
            ? targetList.first.categoryId
            : null);

    // Default name if not provided
    final effectiveName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : (targetList
                  .firstWhereOrNull(
                    (t) => t.name != null && t.name!.trim().isNotEmpty,
                  )
                  ?.name ??
              'Merged transaction');

    // Default notes if not provided: include source transactions info
    final effectiveNotes = (notes != null && notes.trim().isNotEmpty)
        ? notes.trim()
        : 'Merged from ${targetList.length} transactions:\n${targetList.map((t) => '• ${t.name ?? "Transaction"}: ${formatMoney(t.amount, state.preferences.locale)} (${t.occurredAt.toLocal().toString().split(" ").first})').join('\n')}';

    // Keep the foreign original (cash pocket currency) so pocket balances
    // don't move when records paid in another currency are merged.
    bool hasForeignOriginal(TransactionRecord t) =>
        t.originalAmount != null &&
        t.originalAmount!.currency.toUpperCase() !=
            t.amount.currency.toUpperCase();
    Money? mergedOriginal;
    if (targetList.any(hasForeignOriginal)) {
      final originalCurrency = targetList
          .firstWhere(hasForeignOriginal)
          .originalAmount!
          .currency
          .toUpperCase();
      if (!targetList.every(
        (t) =>
            hasForeignOriginal(t) &&
            t.originalAmount!.currency.toUpperCase() == originalCurrency,
      )) {
        throw ArgumentError(
          'These transactions were paid in different currencies. Only merge records paid in the same currency.',
        );
      }
      var signedOriginal = 0;
      for (final t in targetList) {
        final magnitude = t.originalAmount!.amountMinor.abs();
        signedOriginal += sourceDelta(t) >= 0 ? magnitude : -magnitude;
      }
      if (signedOriginal == 0 || signedOriginal.sign != netDeltaMinor.sign) {
        throw ArgumentError(
          'The merged $originalCurrency amounts do not net in the same direction as the merged total.',
        );
      }
      mergedOriginal = Money(
        amountMinor: allSameType && firstType == 'adjustment'
            ? signedOriginal
            : signedOriginal.abs(),
        currency: originalCurrency,
      );
    }

    final mergedTags = <String>{for (final t in targetList) ...t.tags}.toList();
    final sharedLocation =
        targetList.every((t) => t.locationLabel == latestTx.locationLabel)
        ? latestTx.locationLabel
        : null;
    final sharedPaymentMethod =
        targetList.every((t) => t.paymentMethod == latestTx.paymentMethod)
        ? latestTx.paymentMethod
        : null;

    final mergedTx = TransactionRecord(
      id: _newId('tx'),
      type: mergedType,
      status: targetList.any((t) => t.status == 'cleared')
          ? 'cleared'
          : targetList.first.status,
      source: 'manual',
      accountId: firstAccountId,
      amount: Money(
        amountMinor: totalAmountMinor,
        currency: latestTx.amount.currency,
      ),
      baseAmount: Money(
        amountMinor: totalBaseAmountMinor,
        currency: latestTx.baseAmount.currency,
      ),
      originalAmount: mergedOriginal,
      categoryId: effectiveCategoryId,
      locationLabel: sharedLocation,
      paymentMethod: sharedPaymentMethod,
      occurredAt: latestTx.occurredAt,
      name: effectiveName,
      notes: effectiveNotes,
      tags: mergedTags,
      attachments: [for (final t in targetList) ...t.attachments],
      isReimbursable: targetList.any((t) => t.isReimbursable),
      isTaxDeductible: targetList.any((t) => t.isTaxDeductible),
      isExcludedFromReports: targetList.every((t) => t.isExcludedFromReports),
    );

    // Remove old transactions and prepend merged transaction
    final remainingTransactions = state.transactions
        .where((t) => !transactionIds.contains(t.id))
        .toList();

    await _commit(
      state.copyWith(transactions: [mergedTx, ...remainingTransactions]),
    );

    return mergedTx;
  });

  Future<void> addAttachment(
    String transactionId,
    TransactionAttachment attachment,
  ) => _runMutation(() async {
    final transactions = [...state.transactions];
    final index = transactions.indexWhere((item) => item.id == transactionId);
    if (index == -1) throw StateError('Transaction not found.');
    final existing = transactions[index];
    final updated = existing.copyWith(
      attachments: [...existing.attachments, attachment],
    );
    transactions[index] = updated;
    await _commit(state.copyWith(transactions: transactions));
  });

  Future<void> removeAttachment(String transactionId, String attachmentId) =>
      _runMutation(() async {
        final transactions = [...state.transactions];
        final index = transactions.indexWhere(
          (item) => item.id == transactionId,
        );
        if (index == -1) throw StateError('Transaction not found.');
        final existing = transactions[index];
        final updated = existing.copyWith(
          attachments: existing.attachments
              .where((att) => att.id != attachmentId)
              .toList(),
        );
        transactions[index] = updated;
        await _commit(state.copyWith(transactions: transactions));
      });

  /// Creates an account, or patches an existing one.
  ///
  /// For an existing account only the fields passed here change: `null`
  /// keeps the stored value (including fields this screen or app version
  /// does not know), a blank string clears a text field, an empty
  /// [encryptedDetails] map deletes the secure details, and the `clear*`
  /// flags clear the rest. Other clients (the web companion, the loan editor)
  /// own fields that one editor never shows, so a save must not wipe them.
  Future<Account> upsertAccount({
    String? id,
    required String name,
    required String type,
    String? currency,
    int? openingBalanceMinor,
    List<Money>? openingBalances,
    Color? color,
    String? institution,
    String? groupName,
    String? cardLast4,
    String? accountLast4,
    AccountLoanDetails? loanDetails,
    Map<String, String>? encryptedDetails,
    Money? creditLimit,
    int? statementDay,
    int? dueDay,
    int? notifyDaysBeforeDue,
    String? lastPaidBillMonth,
    bool clearCreditLimit = false,
    bool clearStatementDay = false,
    bool clearDueDay = false,
    bool clearNotifyDaysBeforeDue = false,
    bool clearLastPaidBillMonth = false,
    bool? includeInTotals,
    bool? includeInReports,
    bool? includeInNetWorth,
    bool? showOnHome,
    bool? isArchived,
  }) => _runMutation(() async {
    final existing = accountById(state, id);
    final requestedCurrency =
        currency ?? existing?.currency ?? kDefaultCurrency;
    final isCash = type == 'cash';
    final resolvedOpeningBalances = isCash
        ? (openingBalances ??
              (openingBalanceMinor != null &&
                      existing != null &&
                      existing.openingBalances.isNotEmpty
                  ? (() {
                      final targetCode =
                          (requestedCurrency.isNotEmpty
                                  ? requestedCurrency
                                  : existing.currency)
                              .toUpperCase();
                      var replaced = false;
                      final nextList = [
                        for (final entry in existing.openingBalances)
                          if (entry.currency.toUpperCase() == targetCode &&
                              !replaced)
                            (() {
                              replaced = true;
                              return Money(
                                amountMinor: openingBalanceMinor,
                                currency: entry.currency,
                              );
                            })()
                          else
                            entry,
                      ];
                      if (!replaced) {
                        nextList.add(
                          Money(
                            amountMinor: openingBalanceMinor,
                            currency: targetCode,
                          ),
                        );
                      }
                      return nextList;
                    })()
                  : (existing?.openingBalances ?? const [])))
        : const <Money>[];
    final effectiveCurrency = isCash
        ? (resolvedOpeningBalances.isNotEmpty
              ? resolvedOpeningBalances.first.currency
              : (requestedCurrency.isNotEmpty
                    ? requestedCurrency
                    : existing?.currency ?? state.preferences.baseCurrency))
        : (requestedCurrency.isNotEmpty
              ? requestedCurrency
              : existing?.currency ?? state.preferences.baseCurrency);
    if (existing != null &&
        effectiveCurrency.toUpperCase() != existing.currency.toUpperCase() &&
        (!isCash || existing.type != 'cash')) {
      final hasHistory = state.transactions.any(
        (t) => t.accountId == existing.id || t.counterAccountId == existing.id,
      );
      if (hasHistory) {
        throw StateError(
          'Cannot change the currency of an account that already has transactions.',
        );
      }
    }
    final effectiveOpeningBalance = isCash
        ? (resolvedOpeningBalances.isNotEmpty
              ? resolvedOpeningBalances.first
              : (openingBalanceMinor == null
                    ? existing?.openingBalance ??
                          Money(amountMinor: 0, currency: effectiveCurrency)
                    : Money(
                        amountMinor: openingBalanceMinor,
                        currency: effectiveCurrency,
                      )))
        : (openingBalanceMinor == null
              ? existing?.openingBalance ??
                    Money(amountMinor: 0, currency: effectiveCurrency)
              : Money(
                  amountMinor: openingBalanceMinor,
                  currency: effectiveCurrency,
                ));
    String? patchText(String? value, String? stored) =>
        value == null ? stored : _blankToNull(value);
    // An empty map deletes the stored secure details.
    final nextEncryptedDetails = encryptedDetails == null
        ? existing?.encryptedDetails
        : (encryptedDetails.isEmpty ? null : encryptedDetails);
    final account = Account(
      id: existing?.id ?? id ?? _newId('acc'),
      name: name.trim().isEmpty ? 'New account' : name.trim(),
      type: type,
      currency: effectiveCurrency,
      openingBalance: effectiveOpeningBalance,
      openingBalances: resolvedOpeningBalances,
      color: color ?? existing?.color,
      institution: patchText(institution, existing?.institution),
      groupName: patchText(groupName, existing?.groupName),
      cardLast4: patchText(cardLast4, existing?.cardLast4),
      accountLast4: patchText(accountLast4, existing?.accountLast4),
      loanDetails: loanDetails ?? existing?.loanDetails,
      encryptedDetails: nextEncryptedDetails,
      creditLimit: clearCreditLimit
          ? null
          : (creditLimit ?? existing?.creditLimit),
      statementDay: clearStatementDay
          ? null
          : (statementDay ?? existing?.statementDay),
      dueDay: clearDueDay ? null : (dueDay ?? existing?.dueDay),
      notifyDaysBeforeDue: clearNotifyDaysBeforeDue
          ? null
          : (notifyDaysBeforeDue ?? existing?.notifyDaysBeforeDue),
      lastPaidBillMonth: clearLastPaidBillMonth
          ? null
          : (lastPaidBillMonth ?? existing?.lastPaidBillMonth),
      includeInTotals: includeInTotals ?? existing?.includeInTotals ?? true,
      includeInReports: includeInReports ?? existing?.includeInReports ?? true,
      includeInNetWorth:
          includeInNetWorth ?? existing?.includeInNetWorth ?? true,
      showOnHome: showOnHome ?? existing?.showOnHome ?? true,
      isArchived: isArchived ?? existing?.isArchived ?? false,
      // Editing must never undo a deletion (e.g. saving a deleted loan).
      isDeleted: existing?.isDeleted ?? false,
      sortOrder: existing?.sortOrder ?? state.accounts.length + 1,
      reconciledAt: existing?.reconciledAt ?? const {},
      extraFields: existing?.extraFields ?? const {},
    );

    final accounts = [...state.accounts];
    final index = accounts.indexWhere((item) => item.id == account.id);
    if (index == -1) {
      accounts.add(account);
    } else {
      accounts[index] = account;
    }

    // If the account is newly archived, pause any active scheduled transactions connected to it
    List<TransactionRecord> transactions = state.transactions;
    if (account.isArchived && existing?.isArchived != true) {
      transactions = state.transactions.map((transaction) {
        if ((transaction.accountId == account.id ||
                transaction.counterAccountId == account.id) &&
            transaction.status == 'scheduled') {
          return transaction.copyWith(status: 'paused');
        }
        return transaction;
      }).toList();
    }

    await _commit(
      state.copyWith(accounts: accounts, transactions: transactions),
    );
    return account;
  });

  Future<void> markCardBillPaid(String accountId, String? cycleMonth) =>
      _runMutation(() async {
        final account = accountById(state, accountId);
        if (account == null) return;
        final updated = account.copyWith(
          lastPaidBillMonth: cycleMonth,
          clearLastPaidBillMonth: cycleMonth == null,
        );
        final accounts = [
          for (final a in state.accounts) a.id == accountId ? updated : a,
        ];
        await _commit(state.copyWith(accounts: accounts));
      });

  /// The balance [reconcileAccountBalance] compares against: the account
  /// balance, or for a cash account the balance of one currency pocket.
  static Money reconcileBaseline(
    LedgerState state,
    Account account,
    String currency,
  ) {
    final code = currency.toUpperCase();
    if (account.type != 'cash') return accountBalance(state, account);
    for (final pocket in cashCurrencyBalancesForAccount(state, account)) {
      if (pocket.currency.toUpperCase() == code) return pocket;
    }
    return Money(amountMinor: 0, currency: code);
  }

  /// Sets an account's balance (one currency pocket for cash) to what the
  /// user actually has. The difference becomes a dated `adjustment`
  /// transaction; the opening balance and history are never rewritten. A
  /// zero difference only marks the account as reconciled. Returns the
  /// adjustment, or null when none was needed.
  Future<TransactionRecord?> reconcileAccountBalance({
    required String accountId,
    required Money actual,
    DateTime? at,
  }) => _runMutation(() async {
    final account = accountById(state, accountId);
    if (account == null || account.isDeleted) {
      throw StateError('This account no longer exists.');
    }
    final currency = actual.currency.toUpperCase();
    if (account.type != 'cash' && currency != account.currency.toUpperCase()) {
      throw StateError('Enter the balance in ${account.currency}.');
    }
    final when = at ?? DateTime.now();
    final difference =
        actual.amountMinor -
        reconcileBaseline(state, account, currency).amountMinor;
    TransactionRecord? adjustment;
    if (difference != 0) {
      final amount = Money(amountMinor: difference, currency: currency);
      adjustment = TransactionRecord(
        id: _newId('tx'),
        type: 'adjustment',
        status: 'cleared',
        source: 'manual',
        accountId: account.id,
        amount: amount,
        baseAmount: convertMoneyForDisplay(
          state,
          amount,
          state.preferences.baseCurrency.toUpperCase(),
        ),
        name: 'Balance reconciliation',
        isExcludedFromReports: true,
        occurredAt: when,
      );
    }
    final updated = account.copyWith(
      reconciledAt: {...account.reconciledAt, currency: when},
    );
    await _commit(
      state.copyWith(
        accounts: [
          for (final item in state.accounts)
            item.id == account.id ? updated : item,
        ],
        transactions: [...state.transactions, ?adjustment],
      ),
    );
    return adjustment;
  });

  ({Account account, List<TransactionRecord> addedTransactions})?
  _buildZeroOutOpeningBalance(LedgerState current, Account account) {
    final openingEntries = account.type == 'cash'
        ? account.effectiveOpeningBalances
              .where((b) => b.amountMinor != 0)
              .toList(growable: false)
        : (account.openingBalance.amountMinor != 0
              ? [account.openingBalance.copyWith(currency: account.currency)]
              : const <Money>[]);
    if (openingEntries.isEmpty) return null;

    DateTime? earliest;
    for (final tx in current.transactions) {
      if (tx.accountId != account.id && tx.counterAccountId != account.id) {
        continue;
      }
      if (earliest == null || tx.occurredAt.isBefore(earliest)) {
        earliest = tx.occurredAt;
      }
    }
    final targetOccurredAt = earliest != null
        ? earliest.subtract(const Duration(days: 1))
        : DateTime.now().subtract(const Duration(days: 1));

    String? categoryId;
    for (final preferred in const ['cat-uncategorized', 'cat-misc']) {
      if (current.categories.any((c) => c.id == preferred)) {
        categoryId = preferred;
        break;
      }
    }

    final baseCurrency = current.preferences.baseCurrency.toUpperCase();
    final added = <TransactionRecord>[];
    for (final entry in openingEntries) {
      final isPositive = entry.amountMinor > 0;
      final absMoney = entry.copyWith(amountMinor: entry.amountMinor.abs());
      final baseMoney = convertMoneyForDisplay(current, absMoney, baseCurrency);
      added.add(
        TransactionRecord(
          id: _newId('tx'),
          type: isPositive ? 'income' : 'expense',
          status: 'cleared',
          source: 'manual',
          accountId: account.id,
          isExcludedFromReports: true,
          amount: absMoney,
          baseAmount: baseMoney,
          categoryId: categoryId,
          name: 'Opening balance adjustment',
          notes: 'Balanced out from opening balance',
          occurredAt: targetOccurredAt,
        ),
      );
    }

    final updatedAccount = account.copyWith(
      openingBalance: Money(amountMinor: 0, currency: account.currency),
      openingBalances: account.type == 'cash'
          ? const <Money>[]
          : account.openingBalances,
    );
    return (account: updatedAccount, addedTransactions: added);
  }

  /// Zeroes [accountId]'s opening balance (and any cash currency opening
  /// balances) while adding balancing Uncategorized/Miscellaneous transactions
  /// one day before the account's earliest transaction so the active balance
  /// stays identical.
  Future<bool> zeroOutAccountOpeningBalance(String accountId) async {
    var changed = false;
    await _runMutation(() async {
      final account = accountById(state, accountId);
      if (account == null || account.isDeleted) return;
      final result = _buildZeroOutOpeningBalance(state, account);
      if (result == null) return;
      final accounts = [
        for (final item in state.accounts)
          item.id == accountId ? result.account : item,
      ];
      final transactions = [...state.transactions, ...result.addedTransactions];
      await _commit(
        state.copyWith(accounts: accounts, transactions: transactions),
      );
      changed = true;
    });
    return changed;
  }

  /// Zeroes all non-deleted accounts that still have a non-zero opening
  /// balance by converting each into a balancing transaction one day before its
  /// earliest transaction. Returns the number of accounts updated.
  Future<int> zeroOutAllOpeningBalances() async {
    var updatedCount = 0;
    await _runMutation(() async {
      final updatedAccounts = <Account>[];
      final addedTransactions = <TransactionRecord>[];
      for (final account in state.accounts) {
        if (account.isDeleted) {
          updatedAccounts.add(account);
          continue;
        }
        final result = _buildZeroOutOpeningBalance(state, account);
        if (result == null) {
          updatedAccounts.add(account);
          continue;
        }
        updatedAccounts.add(result.account);
        addedTransactions.addAll(result.addedTransactions);
        updatedCount += 1;
      }
      if (updatedCount == 0) return;
      await _commit(
        state.copyWith(
          accounts: updatedAccounts,
          transactions: [...state.transactions, ...addedTransactions],
        ),
      );
    });
    return updatedCount;
  }

  /// Archives (hides, restorable) or unarchives an account. Archiving pauses
  /// its active planned payments, matching [upsertAccount].
  Future<void> setAccountArchived(String id, bool archived) =>
      _runMutation(() async {
        final account = accountById(state, id);
        if (account == null ||
            account.isDeleted ||
            account.isArchived == archived) {
          return;
        }
        final accounts = [
          for (final item in state.accounts)
            item.id == id ? item.copyWith(isArchived: archived) : item,
        ];
        final transactions = archived
            ? [
                for (final tx in state.transactions)
                  (tx.accountId == id || tx.counterAccountId == id) &&
                          tx.status == 'scheduled'
                      ? tx.copyWith(status: 'paused')
                      : tx,
              ]
            : state.transactions;
        await _commit(
          state.copyWith(accounts: accounts, transactions: transactions),
        );
      });

  Future<void> deleteAccount(String id) => _runMutation(() async {
    final isUsed = state.transactions.any(
      (transaction) =>
          transaction.accountId == id || transaction.counterAccountId == id,
    );

    // Cancel or pause any active scheduled transactions connected to this account
    final transactions = state.transactions.map((transaction) {
      if ((transaction.accountId == id || transaction.counterAccountId == id) &&
          transaction.status == 'scheduled') {
        return transaction.copyWith(status: 'paused');
      }
      return transaction;
    }).toList();

    if (isUsed) {
      // Mark as deleted so it is completely removed from all active and archived
      // account screens and excluded from active totals, while retaining its
      // historical snapshot (isDeleted = true, isArchived = true) so older
      // posted transactions keep their full account context and names.
      final accounts = [
        for (final account in state.accounts)
          account.id == id
              ? account.copyWith(
                  isDeleted: true,
                  isArchived: true,
                  showOnHome: false,
                )
              : account,
      ];
      await _commit(
        state.copyWith(accounts: accounts, transactions: transactions),
      );
      return;
    }
    await _commit(
      state.copyWith(
        accounts: state.accounts.where((account) => account.id != id).toList(),
        transactions: transactions,
      ),
    );
  });

  /// Restores a soft-deleted account (one deleted while it still had history)
  /// back to an active account. Its paused plans stay paused until the user
  /// resumes them.
  Future<void> restoreAccount(String id) => _runMutation(() async {
    final account = accountById(state, id);
    if (account == null || !account.isDeleted) return;
    final accounts = [
      for (final item in state.accounts)
        item.id == id
            ? item.copyWith(
                isDeleted: false,
                isArchived: false,
                showOnHome: true,
              )
            : item,
    ];
    await _commit(state.copyWith(accounts: accounts));
  });

  List<Account> _accountsAfterPermanentRemoval(
    List<Account> accounts,
    String deletedId,
  ) {
    return [
      for (final a in accounts)
        if (a.id != deletedId)
          a.loanDetails?.repaymentSourceAccountId == deletedId
              ? a.copyWith(
                  loanDetails: a.loanDetails!.copyWith(
                    clearRepaymentSourceAccountId: true,
                  ),
                )
              : a,
    ];
  }

  /// Permanently removes a soft-deleted account together with every record
  /// that touches it: its transactions, transfers to or from it (which also
  /// changes the other account's balance) and its planned payments.
  /// Planned payments are removed in both places they live: the generated
  /// scheduled transactions in [state.transactions] and the
  /// [FutureGenerationRule] templates in preferences, so a purged account
  /// cannot regenerate planned payments afterwards.
  /// Returns how many records were removed.
  Future<int> purgeAccount(String id) => _runMutation(() async {
    final account = accountById(state, id);
    if (account == null || !account.isDeleted) return 0;
    bool touches(TransactionRecord t) =>
        t.accountId == id || t.counterAccountId == id;
    final removed = state.transactions.where(touches).length;
    final prefs = state.preferences;
    final remainingRules = prefs.futureGenerationRules
        ?.where((r) => r.accountId != id && r.counterAccountId != id)
        .toList();
    await _commit(
      state.copyWith(
        accounts: _accountsAfterPermanentRemoval(state.accounts, id),
        transactions: state.transactions.where((t) => !touches(t)).toList(),
        preferences: prefs.copyWith(
          loanPriorityIds: prefs.loanPriorityIds
              .where((loanId) => loanId != id)
              .toList(),
          futureGenerationRules: remainingRules,
        ),
      ),
    );
    return removed;
  });

  /// Permanently removes [id] along with the linked data the user chose to
  /// delete: transactions, planned-payment templates/schedules, and loan data.
  /// Defaults delete everything so direct callers (and tests) wipe all traces.
  Future<int> deleteAccountPermanently(
    String id, {
    bool deleteTransactions = true,
    bool deletePlannedPayments = true,
    bool deleteLoanData = true,
  }) => _runMutation(() async {
    final account = accountById(state, id);
    if (account == null) return 0;
    bool touches(TransactionRecord t) =>
        t.accountId == id || t.counterAccountId == id;
    bool isPlanned(TransactionRecord t) =>
        t.status == 'scheduled' ||
        t.status == 'paused' ||
        (t.status == 'finished' &&
            (t.source == 'recurring' || t.type == 'loan_repayment'));
    bool isLoanTx(TransactionRecord t) =>
        t.type == 'loan_repayment' || t.type == 'interest_out';

    final remainingTransactions = <TransactionRecord>[];
    var removed = 0;
    for (final t in state.transactions) {
      if (!touches(t)) {
        remainingTransactions.add(t);
        continue;
      }
      if (isPlanned(t)) {
        if (deletePlannedPayments) {
          removed++;
        } else {
          remainingTransactions.add(
            t.status == 'scheduled' ? t.copyWith(status: 'paused') : t,
          );
        }
      } else if (!deleteTransactions) {
        remainingTransactions.add(t);
      } else if (isLoanTx(t) && !deleteLoanData) {
        remainingTransactions.add(t);
      } else {
        removed++;
      }
    }

    final prefs = state.preferences;
    final remainingRules = deletePlannedPayments
        ? prefs.futureGenerationRules
              ?.where((r) => r.accountId != id && r.counterAccountId != id)
              .toList()
        : prefs.futureGenerationRules;
    final remainingLoanIds = prefs.loanPriorityIds
        .where((loanId) => loanId != id)
        .toList();

    await _commit(
      state.copyWith(
        accounts: _accountsAfterPermanentRemoval(state.accounts, id),
        transactions: remainingTransactions,
        preferences: prefs.copyWith(
          loanPriorityIds: remainingLoanIds,
          futureGenerationRules: remainingRules,
        ),
      ),
    );
    return removed;
  });

  /// Adds or replaces a Workflows automation. With [applyToExisting] it also
  /// runs over the records already in the wallet; returns how many changed.
  Future<int> saveAutomationRule(
    AutomationRule rule, {
    bool applyToExisting = false,
  }) => _runMutation(() async {
    final rules = [...state.preferences.automationRules];
    final index = rules.indexWhere((r) => r.id == rule.id);
    if (index == -1) {
      rules.add(rule);
    } else {
      rules[index] = rule;
    }
    var changed = 0;
    var transactions = state.transactions;
    if (applyToExisting && rule.enabled) {
      transactions = [
        for (final record in state.transactions)
          if (automationRuleMatches(
            rule,
            record,
            categories: state.categories,
            ledger: state,
          ))
            () {
              final next = applyAutomationActions(rule, record, state);
              if (!identical(next, record)) changed++;
              return next;
            }()
          else
            record,
      ];
    }
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(automationRules: rules),
        transactions: transactions,
      ),
    );
    return changed;
  });

  Future<void> setAutomationRuleEnabled(String id, bool enabled) =>
      _runMutation(() async {
        await _commit(
          state.copyWith(
            preferences: state.preferences.copyWith(
              automationRules: [
                for (final rule in state.preferences.automationRules)
                  rule.id == id ? rule.copyWith(enabled: enabled) : rule,
              ],
            ),
          ),
        );
      });

  Future<void> deleteAutomationRule(String id) => _runMutation(() async {
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(
          automationRules: state.preferences.automationRules
              .where((rule) => rule.id != id)
              .toList(),
        ),
      ),
    );
  });

  /// Sets the order automations run in. Unknown ids are ignored and rules
  /// missing from [orderedIds] keep their relative order at the end.
  Future<void> reorderAutomationRules(List<String> orderedIds) =>
      _runMutation(() async {
        final rules = state.preferences.automationRules;
        final byId = {for (final rule in rules) rule.id: rule};
        final ordered = [
          for (final id in orderedIds) ?byId.remove(id),
          ...rules.where((rule) => byId.containsKey(rule.id)),
        ];
        await _commit(
          state.copyWith(
            preferences: state.preferences.copyWith(automationRules: ordered),
          ),
        );
      });

  /// Inserts a paused copy of rule [id] right after it. Returns the copy.
  Future<AutomationRule?> duplicateAutomationRule(String id, String newId) =>
      _runMutation(() async {
        final rules = [...state.preferences.automationRules];
        final index = rules.indexWhere((rule) => rule.id == id);
        if (index == -1) return null;
        final copy = rules[index].copyWith(
          id: newId,
          name: '${rules[index].name} (copy)',
          enabled: false,
        );
        rules.insert(index + 1, copy);
        await _commit(
          state.copyWith(
            preferences: state.preferences.copyWith(automationRules: rules),
          ),
        );
        return copy;
      });

  /// Runs every enabled automation, in order, over the records already in
  /// the wallet. Returns how many records changed.
  Future<int> runAutomationsOnExisting() => _runMutation(() async {
    final rules = state.preferences.automationRules
        .where((rule) => rule.enabled && rule.hasAction)
        .toList();
    if (rules.isEmpty) return 0;
    var changed = 0;
    final transactions = [
      for (final record in state.transactions)
        () {
          final next = applyAutomationRules(rules, record, state);
          if (!identical(next, record)) changed++;
          return next;
        }(),
    ];
    if (changed > 0) {
      await _commit(state.copyWith(transactions: transactions));
    }
    return changed;
  });

  /// Runs enabled automations over records that were not in the wallet
  /// before this commit. Edits to existing records are left alone so a user
  /// can undo what a rule did.
  LedgerState _applyAutomationsToNewRecords(LedgerState next) {
    final rules = next.preferences.automationRules
        .where((rule) => rule.enabled && rule.hasAction)
        .toList();
    if (rules.isEmpty || identical(next.transactions, state.transactions)) {
      return next;
    }
    final known = {for (final record in state.transactions) record.id};
    var changed = false;
    final transactions = [
      for (final record in next.transactions)
        if (known.contains(record.id))
          record
        else
          () {
            final updated = applyAutomationRules(rules, record, next);
            if (!identical(updated, record)) changed = true;
            return updated;
          }(),
    ];
    return changed ? next.copyWith(transactions: transactions) : next;
  }

  Future<void> reorderAccounts(List<String> orderedIds) => _runMutation(
    () async {
      final updated = <Account>[];
      for (final account in state.accounts) {
        final index = orderedIds.indexOf(account.id);
        updated.add(
          account.copyWith(sortOrder: index == -1 ? account.sortOrder : index),
        );
      }
      await _commit(state.copyWith(accounts: updated));
    },
  );

  Future<void> upsertCategory({
    String? id,
    required String name,
    required String kind,
    String? parentId,
    bool isArchived = false,
    Color? color,
  }) => _runMutation(() async {
    final existing = categoryById(state, id);
    final normalizedParentId = _blankToNull(parentId);
    final parent = categoryById(state, normalizedParentId);
    final normalizedKind =
        parent?.kind ??
        existing?.kind ??
        (kind.trim().isEmpty ? 'expense' : kind.trim());
    final category = Category(
      id: existing?.id ?? id ?? _newId('cat'),
      name: name.trim().isEmpty ? 'New category' : name.trim(),
      kind: normalizedKind,
      color: color ?? existing?.color,
      parentId: normalizedParentId,
      isArchived: isArchived,
      sortOrder: existing?.sortOrder ?? state.categories.length + 1,
    );
    final categories = [...state.categories];
    final index = categories.indexWhere((item) => item.id == category.id);
    if (index == -1) {
      categories.add(category);
    } else {
      categories[index] = category;
    }
    await _commit(state.copyWith(categories: categories));
  });

  Future<void> archiveCategory(String id, {required bool archived}) =>
      _runMutation(() async {
        final idsToUpdate = <String>{id};
        if (archived) {
          void collectDescendants(String parentId) {
            for (final c in state.categories) {
              if (c.parentId == parentId && !idsToUpdate.contains(c.id)) {
                idsToUpdate.add(c.id);
                collectDescendants(c.id);
              }
            }
          }

          collectDescendants(id);
        }

        final categories = [
          for (final category in state.categories)
            idsToUpdate.contains(category.id)
                ? category.copyWith(isArchived: archived)
                : category,
        ];
        await _commit(state.copyWith(categories: categories));
      });

  Future<void> deleteCategory(String id) => _runMutation(() async {
    final isUsedInTx =
        state.transactions.any(
          (t) => t.categoryId == id || t.splits.any((s) => s.categoryId == id),
        ) ||
        state.budgets.any((b) => b.categoryId == id);
    final isUsedInRules =
        state.preferences.futureGenerationRules?.any(
          (r) => r.categoryId == id,
        ) ??
        false;
    final isUsedInCaptures = state.captureCandidates.any(
      (c) => c.suggestedCategoryId == id,
    );
    final isUsedInAutomations = state.preferences.automationRules.any(
      (r) =>
          r.categoryId == id ||
          r.categoryIds.contains(id) ||
          r.excludeCategoryIds.contains(id),
    );
    final isUsedInMerchantRules = state.preferences.merchantCategoryRules.values
        .any((categoryId) => categoryId == id);
    final hasChildren = state.categories.any((c) => c.parentId == id);
    final isUsed =
        isUsedInTx ||
        isUsedInRules ||
        isUsedInCaptures ||
        isUsedInAutomations ||
        isUsedInMerchantRules ||
        hasChildren;

    if (isUsed) {
      await archiveCategory(id, archived: true);
    } else {
      final categories = state.categories
          .where((category) => category.id != id)
          .toList();
      await _commit(state.copyWith(categories: categories));
    }
  });

  Future<void> resetCategoriesToDefault({bool resetMerchantRules = true}) =>
      _runMutation(() async {
        final defaults = defaultCategories();
        var preferences = state.preferences;
        if (resetMerchantRules) {
          preferences = preferences.copyWith(merchantCategoryRules: const {});
        }
        final normalized = normalizeLedgerState(
          state.copyWith(categories: defaults, preferences: preferences),
          forceFullCategoryReferenceScan: true,
        );
        await _commit(normalized);
      });

  /// Creates a standalone tag so it can be managed and suggested before it is
  /// attached to any transaction.
  Future<void> addTag(String rawName) => _runMutation(() async {
    final clean = normalizeTagName(rawName);
    if (clean.isEmpty) {
      throw ArgumentError('Tag name cannot be empty.');
    }
    final existing = collectLedgerTags(state);
    if (existing.any((t) => t.toLowerCase() == clean.toLowerCase())) {
      throw ArgumentError('Tag "$clean" already exists.');
    }
    final nextSaved = _dedupeAndSortTags([
      ...state.preferences.savedTags,
      clean,
    ]);
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(savedTags: nextSaved),
      ),
    );
  });

  /// Renames a tag everywhere it appears: saved tags, transactions, and
  /// automation rules. Deduplicates if the destination tag already exists on
  /// a record.
  Future<void> renameTag(
    String oldRawName,
    String newRawName,
  ) => _runMutation(() async {
    final oldClean = normalizeTagName(oldRawName);
    final newClean = normalizeTagName(newRawName);
    if (oldClean.isEmpty || newClean.isEmpty) {
      throw ArgumentError('Tag name cannot be empty.');
    }
    final oldKey = oldClean.toLowerCase();
    final newKey = newClean.toLowerCase();
    if (oldClean == newClean) return;

    // Disallow renaming onto a different existing tag unless it is only
    // changing the casing of the same tag.
    if (oldKey != newKey) {
      final existing = collectLedgerTags(state);
      if (existing.any((t) => t.toLowerCase() == newKey)) {
        throw ArgumentError('Tag "$newClean" already exists.');
      }
    }

    final nextSaved = _dedupeAndSortTags([
      for (final tag in state.preferences.savedTags)
        normalizeTagName(tag).toLowerCase() == oldKey ? newClean : tag,
      newClean,
    ]);

    var changedTx = false;
    final nextTransactions = [
      for (final tx in state.transactions)
        () {
          if (!_containsTagKey(tx.tags, oldKey)) return tx;
          changedTx = true;
          return tx.copyWith(
            tags: _replaceTagInList(tx.tags, oldKey, newClean),
          );
        }(),
    ];

    var changedRules = false;
    final nextRules = [
      for (final rule in state.preferences.automationRules)
        () {
          final hasMatch =
              _containsTagKey(rule.anyTags, oldKey) ||
              _containsTagKey(rule.excludeTags, oldKey) ||
              _containsTagKey(rule.addTags, oldKey) ||
              _containsTagKey(rule.removeTags, oldKey);
          if (!hasMatch) return rule;
          changedRules = true;
          return rule.copyWith(
            anyTags: _replaceTagInList(rule.anyTags, oldKey, newClean),
            excludeTags: _replaceTagInList(rule.excludeTags, oldKey, newClean),
            addTags: _replaceTagInList(rule.addTags, oldKey, newClean),
            removeTags: _replaceTagInList(rule.removeTags, oldKey, newClean),
          );
        }(),
    ];

    await _commit(
      state.copyWith(
        transactions: changedTx ? nextTransactions : state.transactions,
        preferences: state.preferences.copyWith(
          savedTags: nextSaved,
          automationRules: changedRules
              ? nextRules
              : state.preferences.automationRules,
        ),
      ),
    );
  });

  /// Deletes a tag from saved tags, every transaction that uses it, and every
  /// automation rule that references it.
  Future<void> deleteTag(String rawName) => _runMutation(() async {
    final clean = normalizeTagName(rawName);
    if (clean.isEmpty) return;
    final key = clean.toLowerCase();

    final nextSaved = state.preferences.savedTags
        .where((tag) => normalizeTagName(tag).toLowerCase() != key)
        .toList();

    var changedTx = false;
    final nextTransactions = [
      for (final tx in state.transactions)
        () {
          if (!_containsTagKey(tx.tags, key)) return tx;
          changedTx = true;
          return tx.copyWith(
            tags: tx.tags
                .where((tag) => normalizeTagName(tag).toLowerCase() != key)
                .toList(),
          );
        }(),
    ];

    var changedRules = false;
    final nextRules = [
      for (final rule in state.preferences.automationRules)
        () {
          final hasMatch =
              _containsTagKey(rule.anyTags, key) ||
              _containsTagKey(rule.excludeTags, key) ||
              _containsTagKey(rule.addTags, key) ||
              _containsTagKey(rule.removeTags, key);
          if (!hasMatch) return rule;
          changedRules = true;
          return rule.copyWith(
            anyTags: rule.anyTags
                .where((t) => normalizeTagName(t).toLowerCase() != key)
                .toList(),
            excludeTags: rule.excludeTags
                .where((t) => normalizeTagName(t).toLowerCase() != key)
                .toList(),
            addTags: rule.addTags
                .where((t) => normalizeTagName(t).toLowerCase() != key)
                .toList(),
            removeTags: rule.removeTags
                .where((t) => normalizeTagName(t).toLowerCase() != key)
                .toList(),
          );
        }(),
    ];

    await _commit(
      state.copyWith(
        transactions: changedTx ? nextTransactions : state.transactions,
        preferences: state.preferences.copyWith(
          savedTags: nextSaved,
          automationRules: changedRules
              ? nextRules
              : state.preferences.automationRules,
        ),
      ),
    );
  });

  Future<void> updateCaptureCandidateStatus(String id, String status) =>
      _runMutation(() async {
        final candidate = _candidateById(state, id);
        final pairedId = candidate?.pairedCandidateId;
        final candidates = [
          for (final item in state.captureCandidates)
            (item.id == id || (pairedId != null && item.id == pairedId))
                ? item.copyWith(status: status)
                : item,
        ];
        await _commit(state.copyWith(captureCandidates: candidates));
      });

  Future<void> linkTransferCandidates({
    required String debitCandidateId,
    required String creditCandidateId,
  }) => _runMutation(() async {
    final debitCandidate = state.captureCandidates.firstWhereOrNull(
      (c) => c.id == debitCandidateId,
    );
    final creditCandidate = state.captureCandidates.firstWhereOrNull(
      (c) => c.id == creditCandidateId,
    );
    if (debitCandidate == null || creditCandidate == null) return;

    final candidates = [
      for (final item in state.captureCandidates)
        if (item.id == debitCandidateId)
          item.copyWith(
            transactionType: 'transfer',
            suggestedCounterAccountId: creditCandidate.suggestedAccountId,
            pairedCandidateId: creditCandidate.id,
          )
        else if (item.id == creditCandidateId)
          item.copyWith(
            transactionType: 'transfer',
            suggestedCounterAccountId: debitCandidate.suggestedAccountId,
            pairedCandidateId: debitCandidate.id,
          )
        else
          item,
    ];
    await _commit(state.copyWith(captureCandidates: candidates));
  });

  Future<void> updateCaptureCandidateStatuses(
    Iterable<String> ids,
    String status,
  ) => _runMutation(() async {
    final idSet = ids.toSet();
    final candidates = [
      for (final candidate in state.captureCandidates)
        idSet.contains(candidate.id)
            ? candidate.copyWith(status: status)
            : candidate,
    ];
    await _commit(state.copyWith(captureCandidates: candidates));
  });

  Future<TransactionRecord> approveCaptureCandidate(
    String id,
  ) => _runMutation(() async {
    final candidate = _candidateById(state, id);
    if (candidate == null) {
      throw StateError('Capture candidate not found.');
    }
    if (candidate.parsedAmount == null) {
      throw StateError('Candidate has no parsed amount to post.');
    }
    final requestedAccount = accountById(state, candidate.suggestedAccountId);
    final account =
        (requestedAccount != null && !requestedAccount.isDeleted
            ? requestedAccount
            : null) ??
        state.accounts
            .where((account) => !account.isDeleted && !account.isArchived)
            .firstOrNull ??
        state.accounts.where((account) => !account.isDeleted).firstOrNull;
    if (account == null) {
      throw StateError('Create an account before confirming captures.');
    }
    final type = candidate.transactionType == 'transfer'
        ? 'transfer'
        : (candidate.transactionType == 'income' ? 'income' : 'expense');
    final category = type == 'transfer'
        ? null
        : (categoryById(state, candidate.suggestedCategoryId) ??
              _matchCategory(state, candidate.merchant, type));
    Money amount;
    Money? originalAmount;
    final parsedCurrency = candidate.parsedAmount!.currency.toUpperCase();
    final accountCurrency = account.currency.toUpperCase();
    if (parsedCurrency != accountCurrency) {
      originalAmount = candidate.parsedAmount!.copyWith(
        amountMinor: candidate.parsedAmount!.amountMinor.abs(),
      );
      final converted = tryConvertMoney(
        state,
        originalAmount,
        account.currency,
      );
      if (converted == null) {
        throw StateError(
          'No exchange rate found between $parsedCurrency and $accountCurrency. Edit the capture or add an FX rate before approving.',
        );
      }
      amount = converted;
    } else {
      amount = candidate.parsedAmount!.copyWith(
        amountMinor: candidate.parsedAmount!.amountMinor.abs(),
      );
    }
    String? transferCounterAccountId;
    Money? transferCounterAmount;
    double? transferFxRate;
    if (type == 'transfer') {
      transferCounterAccountId = candidate.suggestedCounterAccountId;
      if (transferCounterAccountId == null ||
          transferCounterAccountId.isEmpty) {
        throw StateError('Select a destination account before approving.');
      }
      if (transferCounterAccountId == account.id) {
        throw StateError('Source and destination accounts must be different.');
      }
      final counterAccount = accountById(state, transferCounterAccountId);
      if (counterAccount == null || counterAccount.isDeleted) {
        throw StateError('Destination account no longer exists.');
      }
      final counterCurrency = counterAccount.currency.toUpperCase();
      if (counterCurrency != accountCurrency) {
        final convertedCounter = tryConvertMoney(
          state,
          amount,
          counterCurrency,
        );
        if (convertedCounter == null) {
          throw StateError(
            'No exchange rate found between $accountCurrency and $counterCurrency. Add an FX rate before approving.',
          );
        }
        transferCounterAmount = convertedCounter;
        if (amount.amountMinor > 0) {
          transferFxRate = convertedCounter.amountMinor / amount.amountMinor;
        }
      } else {
        transferCounterAmount = amount;
        transferFxRate = 1.0;
      }
    }
    final baseAmount =
        tryConvertMoney(state, amount, state.preferences.baseCurrency) ??
        amount;
    final cleanMerchant = resolveCleanMerchant(
      candidate.merchant,
      rawText: candidate.rawText,
    );
    final transaction = TransactionRecord(
      id: _newId('cap-tx'),
      type: type,
      status: 'cleared',
      source: candidate.source,
      accountId: account.id,
      counterAccountId: transferCounterAccountId,
      counterAmount: transferCounterAmount,
      fxRate: transferFxRate,
      amount: amount,
      baseAmount: baseAmount,
      originalAmount: originalAmount,
      categoryId: category?.id,
      name: cleanMerchant ?? account.name,
      occurredAt: candidate.createdAt.toLocal(),
      paymentMethod: candidate.source.toUpperCase(),
      notes: (candidate.rawText?.trim().isNotEmpty == true)
          ? candidate.rawText!.trim()
          : cleanMerchant,
    );
    final candidates = [
      for (final item in state.captureCandidates)
        (item.id == id ||
                (candidate.pairedCandidateId != null &&
                    item.id == candidate.pairedCandidateId))
            ? item.copyWith(status: 'approved')
            : item,
    ];
    final preferences = cleanMerchant != null
        ? _preferencesRememberingCategory(state, cleanMerchant, category?.id)
        : state.preferences;
    await _commit(
      state.copyWith(
        preferences: preferences,
        transactions: [transaction, ...state.transactions],
        captureCandidates: candidates,
      ),
    );
    return transaction;
  });

  Future<void> updateCaptureCandidateDetails({
    required String id,
    required Money? parsedAmount,
    required String? merchant,
    required String transactionType,
    required String? suggestedAccountId,
    required String? suggestedCategoryId,
  }) => _runMutation(() async {
    final candidates = [
      for (final candidate in state.captureCandidates)
        candidate.id == id
            ? CaptureCandidate(
                id: candidate.id,
                source: candidate.source,
                status: candidate.status,
                createdAt: candidate.createdAt,
                rawText: candidate.rawText,
                parsedAmount: parsedAmount,
                merchant: _blankToNull(merchant),
                transactionType: transactionType == 'transfer'
                    ? 'transfer'
                    : (transactionType == 'income' ? 'income' : 'expense'),
                suggestedAccountId: _blankToNull(suggestedAccountId),
                suggestedCounterAccountId: candidate.suggestedCounterAccountId,
                suggestedCategoryId: _blankToNull(suggestedCategoryId),
                pairedCandidateId: candidate.pairedCandidateId,
                suggestedCategoryConfidence:
                    _blankToNull(suggestedCategoryId) ==
                        candidate.suggestedCategoryId
                    ? candidate.suggestedCategoryConfidence
                    : 1.0,
                suggestedCategoryReason:
                    _blankToNull(suggestedCategoryId) ==
                        candidate.suggestedCategoryId
                    ? candidate.suggestedCategoryReason
                    : 'Chosen during review',
                possibleDuplicateOfId: candidate.possibleDuplicateOfId,
                possibleDuplicateOfType: candidate.possibleDuplicateOfType,
              )
            : candidate,
    ];
    await _commit(state.copyWith(captureCandidates: candidates));
  });

  Future<void> rememberMerchantCategory({
    required String? merchant,
    required String? categoryId,
  }) => _runMutation(() async {
    final preferences = _preferencesRememberingCategory(
      state,
      merchant,
      categoryId,
    );
    if (identical(preferences, state.preferences)) return;
    await _commit(state.copyWith(preferences: preferences));
  });

  /// Decides whether a captured message is already known.
  ///
  /// A message is dropped only on strong evidence: the same bank reference,
  /// the same message text moments apart, the SMS + app notification pair of
  /// one payment, the credit leg of a transfer already captured, or a posted
  /// transaction saved from this very message. Different references are never
  /// duplicates. Anything weaker (same amount and merchant a few minutes or
  /// hours apart) is kept and returned with `possible: true`, so Review can
  /// flag it instead of silently losing a real repeat purchase.
  _CaptureDuplicateMatch? _captureDuplicateKind({
    required LedgerState state,
    required ParsedTransactionMessage parsed,
    required String source,
    required DateTime receivedAt,
    required String? matchedAccountId,
    Iterable<CaptureCandidate> additionalCandidates = const [],
    bool skipReviewed = false,
  }) {
    final rawText = parsed.rawText.trim();
    final reference = extractTransactionReference(rawText);
    final amount = parsed.amount;
    final incomingType = parsed.transactionType;

    bool sameAmount(Money? other) =>
        amount != null &&
        other != null &&
        other.amountMinor == amount.amountMinor &&
        other.currency.toUpperCase() == amount.currency.toUpperCase();

    // Opposite flows (income vs expense) are distinct, e.g. a refund of a
    // purchase; a transfer may cover either leg.
    bool compatibleType(String? other) =>
        incomingType == null ||
        other == null ||
        other == 'transfer' ||
        other == incomingType;

    bool sameAccountOrUnknown(String? other) =>
        matchedAccountId == null || other == null || other == matchedAccountId;

    _CaptureDuplicateMatch? match(
      _CaptureDuplicateKind kind,
      String id,
      String type, {
      bool possible = false,
    }) => (kind: kind, matchedId: id, matchedType: type, possible: possible);

    _CaptureDuplicateMatch? possibleMatch;

    _CaptureDuplicateMatch? checkCandidate(
      CaptureCandidate c,
      _CaptureDuplicateKind textKind,
      _CaptureDuplicateKind amountKind,
    ) {
      final gap = c.createdAt.difference(receivedAt).abs();
      final otherText = c.rawText?.trim();
      final otherReference = extractTransactionReference(otherText);
      if (reference != null && otherReference != null) {
        if (reference != otherReference) return null;
        if (sameAmount(c.parsedAmount) && compatibleType(c.transactionType)) {
          return match(amountKind, c.id, 'candidate');
        }
        return null;
      }
      if (otherText != null && otherText.isNotEmpty && otherText == rawText) {
        if (gap <= _sameMessageWindow) {
          return match(textKind, c.id, 'candidate');
        }
        if (c.status == 'pending' && gap < const Duration(hours: 24)) {
          possibleMatch ??= match(textKind, c.id, 'candidate', possible: true);
        }
        return null;
      }
      if (!sameAmount(c.parsedAmount) || c.status != 'pending') return null;
      if (c.transactionType == 'transfer' &&
          c.suggestedCounterAccountId != null &&
          matchedAccountId == c.suggestedCounterAccountId &&
          incomingType == 'income' &&
          gap <= _possibleDuplicateCaptureWindow) {
        return match(amountKind, c.id, 'candidate');
      }
      if (!compatibleType(c.transactionType) ||
          !sameAccountOrUnknown(c.suggestedAccountId) ||
          _merchantsClearlyDiffer(c.merchant, parsed.merchant)) {
        return null;
      }
      final pairedChannel =
          c.source != source &&
          _captureChannels.contains(c.source) &&
          _captureChannels.contains(source);
      if (pairedChannel && gap <= _captureChannelPairWindow) {
        return match(amountKind, c.id, 'candidate');
      }
      if (gap <= _possibleDuplicateCaptureWindow) {
        possibleMatch ??= match(amountKind, c.id, 'candidate', possible: true);
      }
      return null;
    }

    for (final c in state.captureCandidates) {
      if (c.status != 'pending') continue;
      final found = checkCandidate(
        c,
        _CaptureDuplicateKind.pendingText,
        _CaptureDuplicateKind.pendingAmount,
      );
      if (found != null) return found;
    }
    for (final c in additionalCandidates) {
      final found = checkCandidate(
        c,
        _CaptureDuplicateKind.batch,
        _CaptureDuplicateKind.batch,
      );
      if (found != null) return found;
    }
    // Rescans of messages that were already confirmed or dismissed must not
    // bring them back into Review. Reviewed captures no longer keep their
    // text, so the same amount from the same channel at the same moment is
    // what identifies the message then.
    if (skipReviewed) {
      for (final c in state.captureCandidates) {
        if (c.status == 'pending') continue;
        final otherText = c.rawText?.trim();
        final sameMessage = otherText == null || otherText.isEmpty
            ? c.source == source &&
                  sameAmount(c.parsedAmount) &&
                  c.createdAt.difference(receivedAt).abs() <
                      const Duration(seconds: 1)
            : otherText == rawText &&
                  c.createdAt.difference(receivedAt).abs() <=
                      _sameMessageWindow;
        if (sameMessage) {
          return match(_CaptureDuplicateKind.reviewedText, c.id, 'candidate');
        }
      }
    }

    if (amount != null) {
      final posted = _findDuplicateTransaction(
        state: state,
        parsed: parsed,
        rawText: rawText,
        reference: reference,
        amount: amount,
        receivedAt: receivedAt,
        matchedAccountId: matchedAccountId,
      );
      if (posted != null) {
        final found = match(
          _CaptureDuplicateKind.postedTransaction,
          posted.transaction.id,
          'transaction',
          possible: posted.possible,
        );
        if (!posted.possible) return found;
        possibleMatch ??= found;
      }
    }

    return possibleMatch;
  }

  /// Searches posted transactions for the one this message describes. Only a
  /// transaction saved from this very message (same text moments apart, or
  /// the same reference) or the posted transfer this credit is the second
  /// leg of is a definite match; same amount, account and merchant within a
  /// day is only a possible duplicate.
  ({TransactionRecord transaction, bool possible})? _findDuplicateTransaction({
    required LedgerState state,
    required ParsedTransactionMessage parsed,
    required String rawText,
    required String? reference,
    required Money amount,
    required DateTime receivedAt,
    required String? matchedAccountId,
  }) {
    ({TransactionRecord transaction, bool possible})? possible;
    for (final tx in state.transactions) {
      if (!isPostedRecord(tx)) continue;

      if (tx.amount.amountMinor != amount.amountMinor ||
          tx.amount.currency.toUpperCase() != amount.currency.toUpperCase()) {
        continue;
      }
      final gap = tx.occurredAt.difference(receivedAt).abs();
      final notes = tx.notes?.trim();
      final txReference = extractTransactionReference(notes);
      if (reference != null && txReference != null) {
        if (reference != txReference) continue;
        if (tx.type == 'transfer' ||
            parsed.transactionType == null ||
            tx.type == parsed.transactionType) {
          return (transaction: tx, possible: false);
        }
        continue;
      }
      if (notes != null && notes.isNotEmpty && notes == rawText) {
        if (gap <= _sameMessageWindow) {
          return (transaction: tx, possible: false);
        }
        if (gap < const Duration(hours: 24)) {
          possible ??= (transaction: tx, possible: true);
        }
        continue;
      }

      if (tx.type == 'transfer' &&
          matchedAccountId != null &&
          tx.counterAccountId == matchedAccountId &&
          parsed.transactionType == 'income' &&
          gap < const Duration(hours: 24)) {
        return (transaction: tx, possible: false);
      }

      // Skip clearly opposite directions (e.g., income vs expense).
      if (parsed.transactionType != null &&
          (tx.type == 'income' || tx.type == 'expense') &&
          tx.type != parsed.transactionType) {
        continue;
      }
      if (matchedAccountId != null && tx.accountId != matchedAccountId) {
        continue;
      }
      if (_merchantsClearlyDiffer(tx.name, parsed.merchant)) continue;
      if (gap < const Duration(hours: 24)) {
        possible ??= (transaction: tx, possible: true);
      }
    }
    return possible;
  }

  CaptureImportResult previewSmsMessage(
    String rawText, {
    DateTime? receivedAt,
  }) {
    return _evaluateCaptureMessage(
      rawText: rawText,
      source: 'sms',
      triggerWords: state.preferences.smsTriggerWords,
      ignoreWords: state.preferences.smsIgnoreWords,
      receivedAt: receivedAt,
    );
  }

  CaptureImportResult previewNotificationMessage(
    String rawText, {
    DateTime? receivedAt,
  }) {
    return _evaluateCaptureMessage(
      rawText: rawText,
      source: 'notification',
      triggerWords: state.preferences.notificationTriggerWords,
      ignoreWords: state.preferences.notificationIgnoreWords,
      receivedAt: receivedAt,
    );
  }

  Future<CaptureCandidate?> importSmsMessage(
    String rawText, {
    DateTime? receivedAt,
  }) async {
    final result = await importSmsMessageDetailed(
      rawText,
      receivedAt: receivedAt,
    );
    return result.candidate;
  }

  Future<CaptureImportResult> importSmsMessageDetailed(
    String rawText, {
    DateTime? receivedAt,
    String stage = 'manual-sms',
    bool nativeAccepted = false,
    bool notificationShown = false,
    bool forceQueue = false,
  }) {
    return _importCaptureMessage(
      rawText: rawText,
      source: 'sms',
      stage: stage,
      triggerWords: state.preferences.smsTriggerWords,
      ignoreWords: state.preferences.smsIgnoreWords,
      receivedAt: receivedAt,
      nativeAccepted: nativeAccepted,
      notificationShown: notificationShown,
      forceQueue: forceQueue,
    );
  }

  Future<CaptureImportResult> importNotificationMessageDetailed(
    String rawText, {
    DateTime? receivedAt,
    String stage = 'manual-notification',
    bool nativeAccepted = false,
    bool notificationShown = false,
    bool forceQueue = false,
  }) {
    return _importCaptureMessage(
      rawText: rawText,
      source: 'notification',
      stage: stage,
      triggerWords: state.preferences.notificationTriggerWords,
      ignoreWords: state.preferences.notificationIgnoreWords,
      receivedAt: receivedAt,
      nativeAccepted: nativeAccepted,
      notificationShown: notificationShown,
      forceQueue: forceQueue,
    );
  }

  Future<CaptureImportResult> _importCaptureMessage({
    required String rawText,
    required String source,
    required String stage,
    required List<String> triggerWords,
    required List<String> ignoreWords,
    DateTime? receivedAt,
    bool nativeAccepted = false,
    bool notificationShown = false,
    bool forceQueue = false,
  }) => _runMutation(() async {
    final result = _evaluateCaptureMessage(
      rawText: rawText,
      source: source,
      triggerWords: triggerWords,
      ignoreWords: ignoreWords,
      receivedAt: receivedAt,
      nativeAccepted: nativeAccepted,
      notificationShown: notificationShown,
      forceQueue: forceQueue,
    );

    if (result.queued && result.candidate != null) {
      var nextAccounts = state.accounts;
      if (isBillStatementMessage(rawText)) {
        final notice = parseBillStatementNotice(
          rawText,
          fallbackCurrency: state.preferences.baseCurrency,
          receivedAt: receivedAt,
        );
        if (notice != null) {
          final updatedAcc = _applyStatementToAccount(
            currentState: state,
            notice: notice,
          );
          if (updatedAcc != null) {
            nextAccounts = state.accounts
                .map((a) => a.id == updatedAcc.id ? updatedAcc : a)
                .toList();
          }
        }
      }

      await _commit(
        state.copyWith(
          accounts: nextAccounts,
          captureCandidates: [result.candidate!, ...state.captureCandidates],
        ),
      );
    }

    await CaptureDiagnostics.recordResult(
      stage: stage,
      result: result,
      ownerId: state.userId,
      privacyMode: state.preferences.privacyModeEnabled,
    );
    return result;
  });

  CaptureImportResult _evaluateCaptureMessage({
    required String rawText,
    required String source,
    required List<String> triggerWords,
    required List<String> ignoreWords,
    DateTime? receivedAt,
    bool nativeAccepted = false,
    bool notificationShown = false,
    bool forceQueue = false,
    Iterable<CaptureCandidate> additionalCandidates = const [],
    String? nativeMatchedTriggerWord,
    bool skipReviewed = false,
    String? sender,
    String? packageName,
    String? appName,
    String? preferredCandidateId,
  }) {
    // A date-only message takes its time of day from when it arrived, so the
    // SMS and the app notification of one payment land on the same moment.
    final arrivedAt = (receivedAt ?? DateTime.now()).toLocal();
    final rawTxDate = extractTransactionDateTime(
      rawText,
      fallbackNow: arrivedAt,
    );
    final actualReceivedAt = (rawTxDate ?? arrivedAt).toLocal();

    if (source == 'sms') {
      for (final rawPattern in state.preferences.smsBlockPatterns) {
        // Mirrors Kotlin's findMatchingBlockPattern: trim, skip empty.
        final pattern = rawPattern.trim();
        if (pattern.isEmpty) continue;
        try {
          final regex = RegExp(pattern, caseSensitive: false);
          if (regex.hasMatch(rawText)) {
            return CaptureImportResult(
              source: source,
              status: CaptureImportStatus.ignored,
              reason: CaptureBlockReason.blockedPattern,
              receivedAt: actualReceivedAt,
              parsed: ParsedTransactionMessage(
                rawText: '',
                ignored: true,
                sender: sender,
                packageName: packageName,
                appName: appName,
              ),
              nativeAccepted: nativeAccepted,
              notificationShown: notificationShown,
            );
          }
        } catch (error) {
          debugPrint('Ignoring invalid capture block pattern: $error');
        }
      }
    }

    final isStatement = isBillStatementMessage(rawText);
    final statementNotice = isStatement
        ? parseBillStatementNotice(
            rawText,
            fallbackCurrency: state.preferences.baseCurrency,
            receivedAt: actualReceivedAt,
          )
        : null;

    final parsed = parseTransactionMessage(
      rawText,
      fallbackCurrency: state.preferences.baseCurrency,
      triggerWords: triggerWords,
      ignoreWords: ignoreWords,
      sender: sender,
      packageName: packageName,
      appName: appName,
    );

    final blockReason = blockReasonForParsedMessage(parsed);
    if (parsed.rawText.trim().isEmpty) {
      return CaptureImportResult(
        source: source,
        status: CaptureImportStatus.ignored,
        reason: CaptureBlockReason.empty,
        receivedAt: actualReceivedAt,
        parsed: parsed,
        nativeAccepted: nativeAccepted,
        notificationShown: notificationShown,
      );
    }
    if (parsed.ignored && !forceQueue && statementNotice == null) {
      return CaptureImportResult(
        source: source,
        status: CaptureImportStatus.ignored,
        reason: blockReason,
        receivedAt: actualReceivedAt,
        parsed: parsed,
        nativeAccepted: nativeAccepted,
        notificationShown: notificationShown,
      );
    }

    // The app is the only parser: the native capture's preview amount is
    // never used, so a value it misread can't become the saved amount.
    final parsedAmount = statementNotice?.amount ?? parsed.amount;

    String? statementMerchant;
    String? matchedAccountId;
    if (statementNotice != null) {
      final matchedAcc = matchAccountForStatement(state, statementNotice);
      matchedAccountId = matchedAcc?.id;
      final inst = statementNotice.institution ?? matchedAcc?.name;
      statementMerchant = inst != null ? '$inst Bill' : 'Credit Card Statement';
    }

    final effectiveParsed = ParsedTransactionMessage(
      rawText: parsed.rawText.isNotEmpty ? parsed.rawText : rawText,
      ignored: statementNotice != null ? false : parsed.ignored,
      hasAmount: parsedAmount != null,
      hasTriggerWord:
          statementNotice != null ||
          parsed.hasTriggerWord ||
          nativeMatchedTriggerWord != null,
      amount: parsedAmount,
      merchant: statementMerchant ?? parsed.merchant,
      transactionType: statementNotice != null
          ? 'expense'
          : parsed.transactionType,
      last4: statementNotice?.last4 ?? parsed.last4,
      institutionName: statementNotice?.institution ?? parsed.institutionName,
      matchedTriggerWord: statementNotice != null
          ? 'bill'
          : (parsed.matchedTriggerWord ?? nativeMatchedTriggerWord),
      matchedIgnoreWord: statementNotice != null
          ? null
          : parsed.matchedIgnoreWord,
      transactionDate: parsed.transactionDate,
      sender: parsed.sender,
      packageName: parsed.packageName,
      appName: parsed.appName,
      fromLast4: parsed.fromLast4,
      toLast4: parsed.toLast4,
      fromAccountHint: parsed.fromAccountHint,
      toAccountHint: parsed.toAccountHint,
    );

    final transferAccounts = statementNotice == null
        ? matchAccountsForTransferMessage(state, effectiveParsed)
        : null;
    String? matchedCounterAccountId;
    if (transferAccounts != null) {
      matchedAccountId = transferAccounts.fromAccountId;
      matchedCounterAccountId = transferAccounts.toAccountId;
    } else {
      matchedAccountId ??= matchAccountToCapturedMessage(
        state,
        effectiveParsed,
      );
    }
    final duplicateMatch = _captureDuplicateKind(
      state: state,
      parsed: effectiveParsed,
      source: source,
      receivedAt: actualReceivedAt,
      matchedAccountId: matchedAccountId,
      additionalCandidates: additionalCandidates,
      skipReviewed: skipReviewed,
    );
    if (duplicateMatch != null && !duplicateMatch.possible) {
      return CaptureImportResult(
        source: source,
        status: CaptureImportStatus.duplicate,
        reason: _reasonForDuplicate(duplicateMatch.kind),
        receivedAt: actualReceivedAt,
        parsed: effectiveParsed,
        nativeAccepted: nativeAccepted,
        notificationShown: notificationShown,
        duplicateOfId: duplicateMatch.matchedId,
        duplicateOfType: duplicateMatch.matchedType,
      );
    }

    final type = transferAccounts != null
        ? 'transfer'
        : (effectiveParsed.transactionType == 'income' ? 'income' : 'expense');
    final category = type == 'transfer'
        ? null
        : _suggestCategory(
            state,
            effectiveParsed.merchant ?? effectiveParsed.rawText,
            type,
            isMerchant:
                effectiveParsed.merchant != null &&
                effectiveParsed.merchant!.isNotEmpty,
            useHistoryModel: true,
          );
    final trimmedPreferredId = preferredCandidateId?.trim();
    final candidateId =
        trimmedPreferredId != null &&
            trimmedPreferredId.isNotEmpty &&
            !state.captureCandidates.any((c) => c.id == trimmedPreferredId) &&
            !additionalCandidates.any((c) => c.id == trimmedPreferredId)
        ? trimmedPreferredId
        : _newId('cap');
    final candidate = CaptureCandidate(
      id: candidateId,
      source: source,
      status: 'pending',
      createdAt: actualReceivedAt,
      rawText: effectiveParsed.rawText.isNotEmpty
          ? effectiveParsed.rawText
          : rawText,
      parsedAmount: parsedAmount,
      merchant: effectiveParsed.merchant,
      transactionType: type,
      suggestedAccountId: matchedAccountId,
      suggestedCounterAccountId: matchedCounterAccountId,
      suggestedCategoryId: category?.category.id,
      suggestedCategoryConfidence: category?.confidence,
      suggestedCategoryReason: category?.reason,
      possibleDuplicateOfId: duplicateMatch?.matchedId,
      possibleDuplicateOfType: duplicateMatch?.matchedType,
    );
    return CaptureImportResult(
      source: source,
      status: CaptureImportStatus.queued,
      receivedAt: actualReceivedAt,
      parsed: effectiveParsed,
      candidate: candidate,
      nativeAccepted: nativeAccepted,
      notificationShown: notificationShown,
      categoryId: category?.category.id,
      categoryReason: category?.reason,
    );
  }

  Future<List<CaptureImportResult>> importSmsMessagesBatchDetailed(
    List<({String text, DateTime receivedAt})> messages, {
    bool skipReviewed = false,
    List<String?>? senders,
  }) => _runMutation(() async {
    final results = <CaptureImportResult>[];
    final newCandidates = <CaptureCandidate>[];
    final updatedAccounts = <String, Account>{};

    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      final sender = senders != null && i < senders.length ? senders[i] : null;
      if (isBillStatementMessage(message.text)) {
        final notice = parseBillStatementNotice(
          message.text,
          fallbackCurrency: state.preferences.baseCurrency,
          receivedAt: message.receivedAt,
        );
        if (notice != null) {
          final workingState = updatedAccounts.isEmpty
              ? state
              : state.copyWith(
                  accounts: [
                    for (final a in state.accounts) updatedAccounts[a.id] ?? a,
                  ],
                );
          final updatedAcc = _applyStatementToAccount(
            currentState: workingState,
            notice: notice,
          );
          if (updatedAcc != null) {
            updatedAccounts[updatedAcc.id] = updatedAcc;
          }
        }
      }

      final result = _evaluateCaptureMessage(
        rawText: message.text,
        source: 'sms',
        triggerWords: state.preferences.smsTriggerWords,
        ignoreWords: state.preferences.smsIgnoreWords,
        receivedAt: message.receivedAt,
        additionalCandidates: newCandidates,
        skipReviewed: skipReviewed,
        sender: sender,
      );
      if (result.queued && result.candidate != null) {
        newCandidates.add(result.candidate!);
      }
      results.add(result);
    }

    var nextAccounts = state.accounts;
    if (updatedAccounts.isNotEmpty) {
      nextAccounts = state.accounts
          .map((a) => updatedAccounts[a.id] ?? a)
          .toList();
    }

    // Single atomic commit for all discovered candidates and account updates from the batch
    if (newCandidates.isNotEmpty || updatedAccounts.isNotEmpty) {
      await _commit(
        state.copyWith(
          accounts: nextAccounts,
          captureCandidates: [...newCandidates, ...state.captureCandidates],
        ),
      );
    }

    return results;
  });

  Future<List<CaptureCandidate>> importSmsMessagesBatch(
    List<({String text, DateTime receivedAt})> messages,
  ) async {
    final results = await importSmsMessagesBatchDetailed(messages);
    return results
        .where((result) => result.queued)
        .map((result) => result.candidate)
        .whereType<CaptureCandidate>()
        .toList();
  }

  Future<List<CaptureImportResult>> importNotificationsBatchDetailed(
    List<({String text, DateTime receivedAt, String? sender})> notifications, {
    bool skipReviewed = false,
    List<({String? packageName, String? appName})>? metadata,
  }) => _runMutation(() async {
    final results = <CaptureImportResult>[];
    final newCandidates = <CaptureCandidate>[];
    final updatedAccounts = <String, Account>{};

    for (var i = 0; i < notifications.length; i++) {
      final notification = notifications[i];
      final meta = metadata != null && i < metadata.length ? metadata[i] : null;
      if (isBillStatementMessage(notification.text)) {
        final notice = parseBillStatementNotice(
          notification.text,
          fallbackCurrency: state.preferences.baseCurrency,
          receivedAt: notification.receivedAt,
        );
        if (notice != null) {
          final workingState = updatedAccounts.isEmpty
              ? state
              : state.copyWith(
                  accounts: [
                    for (final a in state.accounts) updatedAccounts[a.id] ?? a,
                  ],
                );
          final updatedAcc = _applyStatementToAccount(
            currentState: workingState,
            notice: notice,
          );
          if (updatedAcc != null) {
            updatedAccounts[updatedAcc.id] = updatedAcc;
          }
        }
      }

      final result = _evaluateCaptureMessage(
        rawText: notification.text,
        source: 'notification',
        triggerWords: state.preferences.notificationTriggerWords,
        ignoreWords: state.preferences.notificationIgnoreWords,
        receivedAt: notification.receivedAt,
        additionalCandidates: newCandidates,
        skipReviewed: skipReviewed,
        sender: notification.sender,
        packageName: meta?.packageName,
        appName: meta?.appName,
      );
      if (result.queued && result.candidate != null) {
        newCandidates.add(result.candidate!);
      }
      results.add(result);
      await CaptureDiagnostics.recordResult(
        ownerId: state.userId,
        stage: 'scan-notification',
        result: result,
        privacyMode: state.preferences.privacyModeEnabled,
      );
    }

    var nextAccounts = state.accounts;
    if (updatedAccounts.isNotEmpty) {
      nextAccounts = state.accounts
          .map((a) => updatedAccounts[a.id] ?? a)
          .toList();
    }

    if (newCandidates.isNotEmpty || updatedAccounts.isNotEmpty) {
      await _commit(
        state.copyWith(
          accounts: nextAccounts,
          captureCandidates: [...newCandidates, ...state.captureCandidates],
        ),
      );
    }

    return results;
  });

  Future<List<CaptureCandidate>> importNotificationsBatch(
    List<({String text, DateTime receivedAt, String? sender})> notifications,
  ) async {
    final results = await importNotificationsBatchDetailed(notifications);
    return results
        .where((result) => result.queued)
        .map((result) => result.candidate)
        .whereType<CaptureCandidate>()
        .toList();
  }

  /// What importing [rows] would do, without changing anything. Rows with
  /// the same fingerprint as a transaction already in the wallet are
  /// duplicates; the note is not part of that check.
  static WalletImportPreview previewWalletImport(
    LedgerState state,
    List<ParsedWalletCsvRow> rows, {
    String? fallbackAccountId,
    List<WalletImportIssue> parseIssues = const [],
  }) {
    final chosen = accountById(state, fallbackAccountId);
    final fallbackAccount = chosen != null && !chosen.isDeleted
        ? chosen
        : state.accounts.firstWhereOrNull((account) => !account.isDeleted);
    if (fallbackAccount == null) {
      throw StateError('Create an account before importing CSV rows.');
    }
    final knownRefs = {
      for (final transaction in state.transactions)
        if (transaction.externalRef != null) transaction.externalRef!,
    };
    // Rows imported before fingerprints existed are matched on what the
    // importer stored, minus the note.
    final legacy = <String, int>{};
    for (final transaction in state.transactions) {
      if (transaction.externalRef != null ||
          (transaction.source != 'import' &&
              transaction.importBatchId == null)) {
        continue;
      }
      final key = _legacyImportKey(
        transaction.accountId,
        transaction.type,
        transaction.amount,
        transaction.occurredAt,
        transaction.categoryId,
      );
      legacy[key] = (legacy[key] ?? 0) + 1;
    }
    final occurrences = <String, int>{};
    final previewRows = <WalletImportPreviewRow>[];
    WalletImportPreviewRow reject(ParsedWalletCsvRow row, String reason) =>
        WalletImportPreviewRow(
          row: row,
          status: WalletImportRowStatus.rejected,
          reason: reason,
        );
    for (final row in rows) {
      final occurredAt = row.occurredAt;
      if (occurredAt == null) {
        previewRows.add(reject(row, 'the date is missing or unreadable.'));
        continue;
      }
      if (counterAccountTypes.contains(row.type)) {
        previewRows.add(
          reject(
            row,
            '${row.type.replaceAll('_', ' ')} rows need a destination account, which CSV import does not support. Mark the row as income or expense instead.',
          ),
        );
        continue;
      }
      final account = _matchAccount(state, row.accountName) ?? fallbackAccount;
      final categoryAllowed =
          row.type != 'adjustment' && row.type != cardPaymentType;
      final payeeSuggestion = _suggestCategory(
        state,
        row.payee,
        row.type,
        isMerchant: true,
      );
      final category = !categoryAllowed
          ? null
          : _matchCategory(state, row.categoryName, row.type) ??
                (payeeSuggestion != null && payeeSuggestion.confidence >= 0.9
                    ? payeeSuggestion.category
                    : null);
      Money amount;
      Money? originalAmount;
      final rowCurrency = row.amount.currency.toUpperCase();
      final accCurrency = account.currency.toUpperCase();
      if (rowCurrency != accCurrency) {
        final converted = tryConvertMoney(state, row.amount, accCurrency);
        if (converted == null) {
          previewRows.add(
            reject(
              row,
              'no exchange rate found from $rowCurrency to $accCurrency. Add a rate before importing.',
            ),
          );
          continue;
        }
        originalAmount = row.amount;
        amount = converted;
      } else {
        amount = row.amount.copyWith(currency: accCurrency);
      }
      final rowKey = walletImportRowKey(row, account.id);
      final occurrence = occurrences[rowKey] ?? 0;
      occurrences[rowKey] = occurrence + 1;
      final fingerprint = walletImportFingerprint(row, account.id, occurrence);
      final record = TransactionRecord(
        id: '',
        type: row.type,
        status: 'cleared',
        source: 'import',
        accountId: account.id,
        counterAccountId: null,
        amount: amount,
        originalAmount: originalAmount,
        baseAmount:
            tryConvertMoney(state, amount, state.preferences.baseCurrency) ??
            amount,
        categoryId: category?.id,
        occurredAt: occurredAt,
        name: _blankToNull(row.payee),
        notes: _blankToNull(row.notes),
        externalRef: fingerprint,
      );
      final legacyKey = _legacyImportKey(
        account.id,
        row.type,
        amount,
        occurredAt,
        category?.id,
      );
      var duplicate = !knownRefs.add(fingerprint);
      if (!duplicate && (legacy[legacyKey] ?? 0) > 0) {
        legacy[legacyKey] = legacy[legacyKey]! - 1;
        duplicate = true;
      }
      previewRows.add(
        WalletImportPreviewRow(
          row: row,
          status: duplicate
              ? WalletImportRowStatus.duplicate
              : WalletImportRowStatus.ready,
          record: record,
        ),
      );
    }
    return WalletImportPreview(rows: previewRows, parseIssues: parseIssues);
  }

  /// Imports every ready row of [rows] as one undoable batch, skipping
  /// duplicates and rows that cannot be imported.
  Future<WalletImportResult> importWalletRows(
    List<ParsedWalletCsvRow> rows, {
    String? fallbackAccountId,
    String batchSource = 'wallet_csv',
    List<WalletImportIssue> parseIssues = const [],
  }) => _runMutation(
    () => _importRows(
      rows,
      fallbackAccountId: fallbackAccountId,
      batchSource: batchSource,
      parseIssues: parseIssues,
    ),
  );

  /// Imports [rows] only when every row can be imported; otherwise throws
  /// the first problem as "Row N: ..." and changes nothing.
  Future<int> importWalletCsvRows(List<ParsedWalletCsvRow> rows) =>
      _runMutation(() async {
        if (rows.isEmpty) return 0;
        final rejected = previewWalletImport(state, rows).rejected;
        if (rejected.isNotEmpty) throw StateError(rejected.first.toString());
        return (await _importRows(rows)).importedCount;
      });

  Future<WalletImportResult> _importRows(
    List<ParsedWalletCsvRow> rows, {
    String? fallbackAccountId,
    String batchSource = 'wallet_csv',
    List<WalletImportIssue> parseIssues = const [],
  }) async {
    final preview = previewWalletImport(
      state,
      rows,
      fallbackAccountId: fallbackAccountId,
      parseIssues: parseIssues,
    );
    final batchId = _newId('import');
    final imported = [
      for (final row in preview.ready)
        row.record!.copyWith(id: _newId('csv'), importBatchId: batchId),
    ];
    final duplicateCount = preview.duplicates.length;
    final batch = ImportBatch(
      id: batchId,
      source: batchSource,
      status: 'posted',
      createdAt: DateTime.now(),
      rowCount: preview.totalRows,
      importedCount: imported.length,
      duplicateCount: duplicateCount,
    );
    await _commit(
      state.copyWith(
        transactions: [...imported, ...state.transactions],
        importBatches: [batch, ...state.importBatches],
      ),
    );
    return WalletImportResult(
      batchId: batchId,
      importedCount: imported.length,
      duplicateCount: duplicateCount,
      rejectedCount: preview.rejected.length,
    );
  }

  Future<int> rollbackImportBatch(String batchId) => _runMutation(() async {
    final batch = _importBatchById(state, batchId);
    if (batch == null) throw StateError('Import batch not found.');
    if (batch.status == 'rolled_back') return 0;
    final beforeCount = state.transactions.length;
    final transactions = state.transactions
        .where((transaction) => transaction.importBatchId != batchId)
        .toList();
    final removed = beforeCount - transactions.length;
    final batches = [
      for (final item in state.importBatches)
        item.id == batchId ? item.copyWith(status: 'rolled_back') : item,
    ];
    await _commit(
      state.copyWith(transactions: transactions, importBatches: batches),
    );
    return removed;
  });

  Future<void> addEnabledCurrency(String currency) => _runMutation(() async {
    final normalized = currency.trim().toUpperCase();
    if (normalized.isEmpty) return;
    if (state.preferences.enabledCurrencies.contains(normalized)) return;
    final enabled = <String>{
      ...state.preferences.enabledCurrencies,
      normalized,
    }.toList()..sort();
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(enabledCurrencies: enabled),
      ),
    );
  });

  Future<void> removeEnabledCurrency(String currency) => _runMutation(() async {
    final normalized = currency.trim().toUpperCase();
    if (normalized == state.preferences.baseCurrency.toUpperCase()) return;
    final enabled = state.preferences.enabledCurrencies
        .where((c) => c.toUpperCase() != normalized)
        .toList();
    final newRates = state.exchangeRates
        .where(
          (r) =>
              r.base.toUpperCase() != normalized &&
              r.quote.toUpperCase() != normalized,
        )
        .toList();
    final isDisplay =
        normalized == state.preferences.displayCurrency.toUpperCase();
    final displayCurrency = isDisplay
        ? state.preferences.baseCurrency
        : state.preferences.displayCurrency;
    await _commit(
      state.copyWith(
        preferences: state.preferences.copyWith(
          enabledCurrencies: enabled,
          displayCurrency: displayCurrency,
        ),
        exchangeRates: newRates,
      ),
    );
  });

  Future<void> setExchangeRate({
    required String base,
    required String quote,
    required double rate,
  }) => _runMutation(() async {
    if (!rate.isFinite || rate <= 0) {
      throw ArgumentError.value(
        rate,
        'rate',
        'Exchange rate must be finite and greater than zero.',
      );
    }
    final normalizedBase = base.trim().toUpperCase();
    final normalizedQuote = quote.trim().toUpperCase();
    if (normalizedBase == normalizedQuote) return;

    final now = DateTime.now();
    final existingIndex = state.exchangeRates.indexWhere(
      (r) =>
          r.base.toUpperCase() == normalizedBase &&
          r.quote.toUpperCase() == normalizedQuote,
    );

    final record = ExchangeRateRecord(
      base: normalizedBase,
      quote: normalizedQuote,
      rate: rate,
      asOfDate: now,
      updatedAt: now,
    );

    final rates = [...state.exchangeRates];
    if (existingIndex >= 0) {
      rates[existingIndex] = record;
    } else {
      rates.add(record);
    }

    // Keep any pre-existing inverse record synchronized so callers checking
    // either direction never read a stale cached/API rate.
    final inverseIndex = rates.indexWhere(
      (r) =>
          r.base.toUpperCase() == normalizedQuote &&
          r.quote.toUpperCase() == normalizedBase,
    );
    if (inverseIndex >= 0 && rate > 0 && rate.isFinite) {
      rates[inverseIndex] = ExchangeRateRecord(
        base: normalizedQuote,
        quote: normalizedBase,
        rate: 1 / rate,
        asOfDate: now,
        updatedAt: now,
      );
    }
    await _commit(state.copyWith(exchangeRates: rates));
  });

  Future<void> setExchangeRatesDirectly(List<ExchangeRateRecord> rates) =>
      _runMutation(() async {
        for (final rate in rates) {
          if (!rate.rate.isFinite || rate.rate <= 0) {
            throw ArgumentError.value(
              rate.rate,
              'rate',
              'Exchange rate must be finite and greater than zero.',
            );
          }
        }
        await _commit(state.copyWith(exchangeRates: rates));
      });

  Timer? _autoBackupTimer;
  Future<void> _backupTail = Future<void>.value();

  /// Undoes a loan form save whose plan step failed, so saving a loan is all
  /// or nothing: puts back [previous] (or removes the loan that save created
  /// when [previous] is null) and the records touching the loan as they were
  /// in [previousRecords] before the save.
  Future<void> revertLoanSave(
    String loanId, {
    Account? previous,
    List<TransactionRecord> previousRecords = const [],
  }) => _runMutation(() async {
    bool touchesLoan(TransactionRecord t) =>
        t.accountId == loanId || t.counterAccountId == loanId;
    final previousById = {for (final t in previousRecords) t.id: t};
    final accounts = [
      for (final account in state.accounts)
        if (account.id != loanId) account else ?previous,
    ];
    if (previous != null && !accounts.any((a) => a.id == loanId)) {
      accounts.add(previous);
    }
    final kept = <String>{};
    final transactions = <TransactionRecord>[];
    for (final t in state.transactions) {
      if (!touchesLoan(t)) {
        transactions.add(t);
        continue;
      }
      final before = previousById[t.id];
      if (before != null) {
        kept.add(before.id);
        transactions.add(before);
      }
    }
    for (final before in previousRecords) {
      if (!kept.contains(before.id)) transactions.add(before);
    }
    await _commit(
      state.copyWith(accounts: accounts, transactions: transactions),
      runAutomations: false,
    );
  });

  /// Auto-archives loan accounts whose current balance has reached
  /// zero (fully paid off) and pauses their associated scheduled EMIs.
  LedgerState _applyAutoArchiveForPaidOffLoans(LedgerState next) {
    if (!next.accounts.any(
      (a) => !a.isArchived && !a.isDeleted && a.type == 'loan',
    )) {
      return next;
    }
    final accounts = [...next.accounts];
    var transactions = next.transactions;
    bool changed = false;

    for (int i = 0; i < accounts.length; i++) {
      final account = accounts[i];
      if (account.isArchived || account.isDeleted) continue;
      if (account.type != 'loan') continue;

      // Only auto-archive loans that had a principal or an initial balance owed.
      final lent = isLentLoan(account);
      final openingMinor = account.openingBalance.amountMinor;
      final openingOwedMinor = lent
          ? (openingMinor > 0 ? openingMinor : 0)
          : (openingMinor < 0 ? -openingMinor : 0);
      final principalMinor =
          account.loanDetails?.principal?.amountMinor.abs() ?? openingOwedMinor;
      if (principalMinor <= 0) continue;

      // Ensure the loan actually has recorded activity or was initialized with debt
      final hasTransactions = next.transactions.any(
        (tx) => tx.accountId == account.id || tx.counterAccountId == account.id,
      );
      if (openingOwedMinor == 0 && !hasTransactions) {
        continue;
      }

      // Only a loan repaid to exactly zero is archived. An overpaid loan
      // keeps its balance in totals and net worth, so it stays open.
      if (accountBalance(next, account).amountMinor != 0) continue;

      // Only archive on the transition from owed to settled, so a fresh
      // zero-balance loan or an unarchived loan stays open.
      final previous = accountById(state, account.id);
      if (previous == null || loanOutstandingMinor(state, previous) <= 0) {
        continue;
      }

      // Archive the account
      accounts[i] = account.copyWith(isArchived: true);
      changed = true;

      // Pause any scheduled EMI transactions linked to this loan
      transactions = transactions.map((tx) {
        if ((tx.accountId == account.id || tx.counterAccountId == account.id) &&
            tx.status == 'scheduled') {
          return tx.copyWith(status: 'paused');
        }
        return tx;
      }).toList();
    }

    if (!changed) return next;
    return next.copyWith(accounts: accounts, transactions: transactions);
  }

  bool get _isReadOnlyWebSession {
    final active = _activeUser;
    return (LedgerProvidersConfig.readOnlyWebOverride ?? foundation.kIsWeb) &&
        active != null &&
        active.isAuthenticated;
  }

  void _assertEditableForCurrentSession() {
    if (!_isRestoring && _isReadOnlyWebSession) {
      throw StateError(
        'Web app is read-only. Make edits in the Android app and tap Sync now.',
      );
    }
  }

  /// Cancels the system alert of every native capture that has just left the
  /// review queue (approved, rejected or removed, here or on another device),
  /// so its Confirm/Dismiss buttons cannot act on a capture already handled.
  void _cancelHandledCaptureAlerts(LedgerState previous, LedgerState next) {
    if (identical(previous.captureCandidates, next.captureCandidates)) return;
    final stillPending = {
      for (final candidate in next.captureCandidates)
        if (candidate.status == 'pending') candidate.id,
    };
    final handled = [
      for (final candidate in previous.captureCandidates)
        if (candidate.status == 'pending' &&
            candidate.id.startsWith(_nativeCandidatePrefix) &&
            !stillPending.contains(candidate.id))
          candidate.id,
    ];
    _cancelCaptureAlerts(handled);
  }

  void _cancelCaptureAlerts(List<String> candidateIds) {
    if (candidateIds.isEmpty) return;
    unawaited(
      CaptureQueue.client.cancelNotifications(candidateIds).catchError((
        Object error,
      ) {
        debugPrint('Could not clear capture alerts: ${error.runtimeType}');
      }),
    );
  }

  Future<void> _commit(
    LedgerState next, {
    bool publishAfterSave = false,
    bool markUnsynced = true,
    bool runAutomations = true,
  }) async {
    _assertEditableForCurrentSession();
    final active = _activeUser;
    final withOwner =
        (active != null &&
            active.isAuthenticated &&
            (next.userId.isEmpty || next.userId == 'local-user'))
        ? await rekeyLedgerForOwner(next, active.userId)
        : next;

    // Auto-archive any loan accounts that have been fully paid off before
    // normalizing, so the rest of the system sees them as archived immediately.
    final withAutoArchived = _applyAutoArchiveForPaidOffLoans(
      (_isRestoring || !runAutomations)
          ? withOwner
          : _applyAutomationsToNewRecords(withOwner),
    );

    // Skip the expensive category taxonomy rebuild once the ledger is
    // already on the current version: every path that can hand us an
    // out-of-date/unnormalized ledger (archive decode, cloud restore
    // parsing) always fully normalizes before we ever see it here, so by the
    // time `next.version == currentLedgerStateVersion` the categories are
    // already taxonomy-normalized. This keeps `_commit` (called on every
    // user edit) cheap while still fully migrating+normalizing genuinely
    // legacy/out-of-date states.
    final normalized = normalizeLedgerState(withAutoArchived).copyWith(
      localRevision: state.localRevision + 1,
      ingressReceipts: Set<String>.unmodifiable({
        ...state.ingressReceipts,
        ...withAutoArchived.ingressReceipts,
      }),
      hasAuthoritativeEmptyWallet:
          !hasWalletUserData(withAutoArchived) &&
          (_isRestoring ||
              state.hasAuthoritativeEmptyWallet ||
              withAutoArchived.hasAuthoritativeEmptyWallet ||
              hasWalletUserData(state)),
    );
    _checkSession();
    if (active != null &&
        active.isAuthenticated &&
        normalized.userId != active.userId) {
      throw StateError('The wallet belongs to a different session.');
    }

    // Mark this edit unsynced *before* mutating `state` (and before the
    // `await _repository.save(...)` below) — not after both, as an earlier
    // version of this method did. `state` is what CloudSyncController reads
    // (via `ledgerProvider`) the instant a remote `users/{uid}` snapshot
    // event fires; `has_unsynced_changes` is the flag it reads to decide
    // whether a pull is safe to apply (`shouldAcceptCloudRestore()`). If
    // `state` were mutated first and this flag flipped only after the
    // `await _repository.save(...)` below, a remote snapshot event landing
    // in that window would find `state` already reflecting this edit but
    // `has_unsynced_changes` still `false` — wrongly treating an overwrite of
    // this just-made, not-yet-recorded-as-unsynced edit as safe. Setting the
    // flag first and awaiting it to complete before `state = normalized`
    // closes that window: since nothing yields control between the two
    // (Dart only switches tasks at `await`/microtask boundaries), any other
    // callback can only ever observe both together, never the flag stale
    // and `state` already updated.
    SharedPreferences? unsyncedPrefs;
    bool? previousUnsynced;
    String? previousModifiedAt;
    String? previousOwnerId;
    var mutatedUnsyncedPrefs = false;
    if (!_isRestoring && markUnsynced) {
      final prefs = await SharedPreferences.getInstance();
      _checkSession();
      unsyncedPrefs = prefs;
      previousUnsynced = prefs.getBool('has_unsynced_changes');
      previousModifiedAt = prefs.getString('last_local_modified_at');
      previousOwnerId = prefs.getString(_lastActiveUserIdKey);
      mutatedUnsyncedPrefs = true;
      try {
        if (!await prefs.setBool('has_unsynced_changes', true)) {
          throw StateError('Could not mark the wallet unsynced.');
        }
        _checkSession();
        if (!await prefs.setString(
          'last_local_modified_at',
          DateTime.now().toUtc().toIso8601String(),
        )) {
          throw StateError('Could not record the wallet edit.');
        }
        _checkSession();
        if (active != null && active.isAuthenticated) {
          if (!await prefs.setString(_lastActiveUserIdKey, active.userId)) {
            throw StateError('Could not persist wallet ownership.');
          }
          _checkSession();
        }
      } catch (error) {
        if (error is! StaleLedgerSessionException) {
          await _restoreLedgerPrefFlags(
            prefs,
            restoreOwnerId: active != null && active.isAuthenticated,
            previousLastOwnerId: previousOwnerId,
            previousUnsynced: previousUnsynced,
            previousModifiedAt: previousModifiedAt,
          );
        }
        rethrow;
      }
    }

    _checkSession();
    final prevPrefs = state.preferences;
    final nextPrefs = normalized.preferences;
    final capturePrefsChanged = _capturePreferencesChanged(
      prevPrefs,
      nextPrefs,
    );

    final previousState = state;
    if (!publishAfterSave) {
      // Publish optimistically so UI guards and follow-up reads see the update
      // immediately; roll back below if persisting fails (never leave ghosts).
      state = normalized;
    }
    try {
      await _repository.save(normalized);
      _checkSession();
    } catch (error) {
      if (!publishAfterSave && mounted && identical(state, normalized)) {
        state = previousState;
      }
      if (mutatedUnsyncedPrefs &&
          unsyncedPrefs != null &&
          error is! StaleLedgerSessionException) {
        await _restoreLedgerPrefFlags(
          unsyncedPrefs,
          restoreOwnerId: active != null && active.isAuthenticated,
          previousLastOwnerId: previousOwnerId,
          previousUnsynced: previousUnsynced,
          previousModifiedAt: previousModifiedAt,
        );
      }
      rethrow;
    }
    if (publishAfterSave) {
      state = normalized;
    }
    _cancelHandledCaptureAlerts(previousState, normalized);

    if (capturePrefsChanged) {
      if (!prevPrefs.privacyModeEnabled && nextPrefs.privacyModeEnabled) {
        unawaited(NotificationService.cancelAll());
      }
      await _publishCaptureConfiguration();
      _checkSession();
      _syncSpoolPolling();
    }

    if (!_isRestoring && markUnsynced) {
      _autoBackupTimer?.cancel();
      if (!LedgerProvidersConfig.disableAutoBackup) {
        final backupUser = _activeUser;
        _autoBackupTimer = Timer(const Duration(seconds: 3), () {
          unawaited(_performAutoBackup(normalized, userOverride: backupUser));
        });
      }
    }
  }

  Future<void> _performAutoBackup(
    LedgerState ledger, {
    LedgerUserIdentity? userOverride,
  }) {
    final epoch = _sessionEpoch;
    final task = _backupTail.then(
      (_) => _writeAutoBackupSnapshot(
        ledger,
        userOverride: userOverride,
        epoch: epoch,
      ),
    );
    _backupTail = task.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        if (error is StaleLedgerSessionException) return;
        debugPrint('Automatic backup failed: $error');
        debugPrintStack(stackTrace: stack);
      },
    );
    return task;
  }

  void _checkBackupSession(int epoch) {
    if (!mounted || epoch != _sessionEpoch) {
      throw const StaleLedgerSessionException();
    }
  }

  /// Re-encrypts, once, every secure account field still stored in a legacy
  /// format (hardcoded key / unauthenticated device key) as v2. Runs inside
  /// the startup maintenance mutation. The whole wallet is committed in one
  /// atomic save, so a crash leaves either the old or the migrated copy and
  /// the next start simply retries. Never throws.
  Future<void> _migrateLegacySecureFieldsAfterLoad(int loadEpoch) async {
    try {
      final current = state;
      final migrated = await migrateLegacySecureFields(current);
      if (!mounted || loadEpoch != _sessionEpoch) return;
      if (identical(migrated, current) || !identical(state, current)) return;
      await _commit(migrated, markUnsynced: true);
    } catch (error) {
      debugPrint('Legacy secure field migration skipped: ${error.runtimeType}');
    }
  }

  /// Writes [ledger] re-keyed for [owner] to the owner's pre-upgrade backup.
  /// It is sealed for the owner so it stays readable after the device signs
  /// in, and lives outside the rolling main/safety/previous rotation.
  Future<void> _writePreUpgradeBackup(
    LedgerState ledger,
    LedgerUserIdentity owner,
  ) {
    final epoch = _sessionEpoch;
    final task = _backupTail.then((_) async {
      if (foundation.kIsWeb) return;
      _checkBackupSession(epoch);
      final copy = await rekeyLedgerForOwner(ledger, owner.userId);
      final archive = await encodeDeviceBackup(copy);
      _checkBackupSession(epoch);
      final dir = await getOneWalletDocumentsDirectory();
      _checkBackupSession(epoch);
      await dir.create(recursive: true);
      await _renameLegacyNamedBackups(dir, owner);
      final name = buildAutoBackupFileName(
        suffix: buildUserBackupFileSuffix(userId: owner.userId),
        variant: preUpgradeBackupVariant,
      );
      final temporary = File('${dir.path}/$name.tmp');
      await temporary.writeAsString(archive, flush: true);
      await temporary.rename('${dir.path}/$name');
    });
    _backupTail = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  Future<Directory> getOneWalletDocumentsDirectory() async {
    if (!foundation.kIsWeb && Platform.isAndroid) {
      try {
        final androidDocs = Directory('/storage/emulated/0/Documents/1Wallet');
        if (!await androidDocs.exists()) {
          await androidDocs.create(recursive: true);
        }
        return androidDocs;
      } catch (error) {
        debugPrint(
          'Public Documents folder unavailable, using app documents: $error',
        );
      }
    }
    final docsDir = await getApplicationDocumentsDirectory();
    final target = Directory('${docsDir.path}/1Wallet');
    if (!await target.exists()) {
      await target.create(recursive: true);
    }
    return target;
  }

  Future<void> _writeAutoBackupSnapshot(
    LedgerState ledger, {
    LedgerUserIdentity? userOverride,
    required int epoch,
  }) async {
    if (foundation.kIsWeb) return;
    try {
      _checkBackupSession(epoch);
      final user = userOverride ?? _activeUser;
      final suffix = buildUserBackupFileSuffix(
        userId: user?.userId ?? ledger.userId,
      );
      final archive = await encodeDeviceBackup(ledger);
      _checkBackupSession(epoch);

      final docsDir = await getOneWalletDocumentsDirectory();
      _checkBackupSession(epoch);
      await _renameLegacyNamedBackups(docsDir, user);
      await _writeAutoBackupToDirectory(
        docsDir,
        archive,
        ledger,
        suffix: suffix,
      );
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 13) {
        debugPrint(
          'Auto backup denied storage permission (EACCES): ${e.osError?.message}',
        );
      } else {
        debugPrint('Auto backup filesystem error: ${e.osError?.errorCode} $e');
      }
      rethrow;
    } catch (e) {
      debugPrint('Auto backup failed: $e');
      rethrow;
    }
  }

  Future<void> _writeAutoBackupToDirectory(
    Directory dir,
    String archive,
    LedgerState ledger, {
    String? suffix,
  }) async {
    await dir.create(recursive: true);
    final mainName = buildAutoBackupFileName(suffix: suffix);
    final prevName = buildAutoBackupFileName(
      suffix: suffix,
      variant: 'previous',
    );
    final safetyName = buildAutoBackupFileName(
      suffix: suffix,
      variant: 'safety',
    );
    final mainFile = File('${dir.path}/$mainName');
    final prevFile = File('${dir.path}/$prevName');
    final safetyFile = File('${dir.path}/$safetyName');

    if (await mainFile.exists()) {
      try {
        final existingContent = await mainFile.readAsString();
        final existing = await decodeBackup(
          existingContent,
          targetUserId: ledger.userId,
          allowLegacy: true,
        );
        final isSafer = LedgerState.isIncomingLedgerSafer(existing, ledger);
        // If the existing backup has more transactions or newer records than the current ledger,
        // protect it from being lost by saving it as a safety backup!
        if (!isSafer) {
          await mainFile.copy(safetyFile.path);
        } else {
          await mainFile.copy(prevFile.path);
        }
      } catch (error) {
        if (foundation.kDebugMode) {
          debugPrint(
            'Safety backup decode failed, copying to previous: ${error.runtimeType}',
          );
        }
        try {
          await mainFile.copy(prevFile.path);
        } catch (copyError) {
          debugPrint(
            'Could not copy previous auto-backup: ${copyError.runtimeType}',
          );
        }
      }
    }
    final temporary = File('${mainFile.path}.tmp');
    await temporary.writeAsString(archive, flush: true);
    await temporary.rename(mainFile.path);
  }

  @foundation.visibleForTesting
  Future<void> writeAutoBackupToDirectoryForTesting(
    Directory dir,
    LedgerState ledger, {
    LedgerUserIdentity? userOverride,
  }) async {
    final user = userOverride ?? _activeUser;
    final suffix = buildUserBackupFileSuffix(
      userId: user?.userId ?? ledger.userId,
    );
    final archive = await encodeDeviceBackup(ledger);
    await _renameLegacyNamedBackups(dir, user);
    await _writeAutoBackupToDirectory(dir, archive, ledger, suffix: suffix);
  }

  /// Older versions put the owner's name and email in auto-backup file
  /// names. Renames this user's files to the opaque name so the shared
  /// Documents folder no longer reveals who owns them. Never overwrites a
  /// file and never fails the backup.
  Future<void> _renameLegacyNamedBackups(
    Directory dir,
    LedgerUserIdentity? user,
  ) async {
    if (user == null || !user.isAuthenticated) return;
    final suffix = buildUserBackupFileSuffix(userId: user.userId);
    final legacySuffixes = buildCandidateUserBackupSuffixes(
      displayName: user.displayName,
      email: user.email,
      userId: user.userId,
    ).where((candidate) => candidate != suffix);
    for (final variant in const [
      '',
      'safety',
      'previous',
      preUpgradeBackupVariant,
    ]) {
      final target = File(
        '${dir.path}/${buildAutoBackupFileName(suffix: suffix, variant: variant)}',
      );
      for (final legacy in legacySuffixes) {
        final source = File(
          '${dir.path}/${buildAutoBackupFileName(suffix: legacy, variant: variant)}',
        );
        try {
          if (await target.exists()) break;
          if (await source.exists()) {
            await source.rename(target.path);
            break;
          }
        } catch (error) {
          debugPrint('Legacy backup name kept: ${error.runtimeType}');
        }
      }
    }
  }

  Future<List<String>> _autoBackupSearchDirectories({Duration? timeout}) async {
    final dirs = <String>[];
    try {
      final docsDir = await getOneWalletDocumentsDirectory();
      dirs.add(docsDir.path);
    } catch (error) {
      debugPrint(
        'Could not resolve 1Wallet documents dir: ${error.runtimeType}',
      );
    }

    try {
      final docsFuture = getApplicationDocumentsDirectory();
      final docsDir = timeout != null
          ? await docsFuture.timeout(timeout)
          : await docsFuture;
      final target = '${docsDir.path}/1Wallet';
      if (!dirs.contains(target)) {
        dirs.add(target);
      }
      if (!foundation.kIsWeb && Platform.isAndroid) {
        const androidDoc = '/storage/emulated/0/Documents/1Wallet';
        if (!dirs.contains(androidDoc)) {
          dirs.add(androidDoc);
        }
      }
    } catch (error) {
      debugPrint('Could not resolve app documents dir: ${error.runtimeType}');
    }

    // Legacy migration fallback: check old app support directory if no file found in Documents
    try {
      final support = getApplicationSupportDirectory();
      final directory = timeout == null
          ? await support
          : await support.timeout(timeout);
      final legacySupport = '${directory.path}/1Wallet';
      if (!dirs.contains(legacySupport)) {
        dirs.add(legacySupport);
      }
    } catch (error) {
      debugPrint(
        'Application support backup directory unavailable: ${error.runtimeType}',
      );
    }
    return dirs;
  }

  Future<File?> getLatestAutoBackupFile({
    LedgerUserIdentity? userOverride,
    List<String>? searchDirectoriesOverride,
  }) async {
    if (foundation.kIsWeb && searchDirectoriesOverride == null) return null;
    final user = userOverride ?? _activeUser;
    final isAuthenticatedUser = user != null && user.isAuthenticated;
    final suffixes = isAuthenticatedUser
        ? buildCandidateUserBackupSuffixes(
            displayName: user.displayName,
            email: user.email,
            userId: user.userId,
          )
        : const <String>[];

    final searchDirs =
        searchDirectoriesOverride ?? await _autoBackupSearchDirectories();

    final candidates = <({File file, bool isLegacyUnsuffixed})>[];
    for (final sub in searchDirs) {
      for (final suffix in suffixes) {
        for (final variant in const ['', 'safety', 'previous']) {
          final fileName = buildAutoBackupFileName(
            suffix: suffix,
            variant: variant,
          );
          candidates.add((
            file: File('$sub/$fileName'),
            isLegacyUnsuffixed: false,
          ));
        }
      }
      // Also check legacy unsuffixed files, which will only be accepted if
      // their internal userId matches the active user (or 'local-user' when
      // unauthenticated).
      for (final variant in const ['', 'safety', 'previous']) {
        final fileName = buildAutoBackupFileName(variant: variant);
        candidates.add((
          file: File('$sub/$fileName'),
          isLegacyUnsuffixed: true,
        ));
      }
    }

    File? bestFile;
    LedgerState? bestState;
    DateTime? newestTime;

    for (final candidate in candidates) {
      final file = candidate.file;
      try {
        if (await file.exists()) {
          final stat = await file.stat();
          final LedgerState decodedState;
          try {
            final content = await file.readAsString();
            decodedState = await decodeBackup(
              content,
              targetUserId: user?.userId ?? state.userId,
              allowLegacy: true,
            );
          } catch (error) {
            debugPrint('Skipping unreadable backup ${file.path}: $error');
            continue;
          }

          // Enforce strict per-account ownership so another user's local backup
          // file is never selected or restored into the current account.
          if (isAuthenticatedUser) {
            if (candidate.isLegacyUnsuffixed) {
              // Legacy unsuffixed files must explicitly match this user's UID.
              if (decodedState.userId != user.userId) {
                continue;
              }
            } else {
              // Named files must not belong to a different authenticated UID.
              if (decodedState.userId.isNotEmpty &&
                  decodedState.userId != 'local-user' &&
                  decodedState.userId != user.userId) {
                continue;
              }
            }
          } else {
            // Unauthenticated / local session: ignore files owned by a specific cloud UID.
            if (decodedState.userId.isNotEmpty &&
                decodedState.userId != 'local-user') {
              continue;
            }
          }

          if (bestFile == null) {
            bestFile = file;
            bestState = decodedState;
            newestTime = stat.modified;
          } else if (bestState != null) {
            // Prefer the backup with safer / more transactions and newer records
            if (LedgerState.isIncomingLedgerSafer(bestState, decodedState) &&
                !LedgerState.isIncomingLedgerSafer(decodedState, bestState)) {
              bestFile = file;
              bestState = decodedState;
              newestTime = stat.modified;
            } else if (newestTime == null ||
                stat.modified.isAfter(newestTime)) {
              bestFile = file;
              bestState = decodedState;
              newestTime = stat.modified;
            }
          }
        }
      } catch (error) {
        debugPrint(
          'Skipping unreadable auto-backup candidate: ${error.runtimeType}',
        );
      }
    }
    return bestFile;
  }

  Future<void> restoreFromAutoBackup(File file, {bool force = false}) async {
    final content = await file.readAsString();
    await importArchive(content, force: force);
  }

  /// The offline wallet this signed-in owner set aside when upgrading with
  /// "use Google wallet", or null. Only copies sealed for the owner count.
  Future<File?> getPreUpgradeBackupFile({
    LedgerUserIdentity? userOverride,
    List<String>? searchDirectoriesOverride,
  }) async {
    if (foundation.kIsWeb && searchDirectoriesOverride == null) return null;
    final user = userOverride ?? _activeUser;
    if (user == null || !user.isAuthenticated) return null;
    final searchDirs =
        searchDirectoriesOverride ?? await _autoBackupSearchDirectories();
    File? newest;
    DateTime? newestTime;
    for (final dir in searchDirs) {
      for (final suffix in buildCandidateUserBackupSuffixes(
        displayName: user.displayName,
        email: user.email,
        userId: user.userId,
      )) {
        final file = File(
          '$dir/${buildAutoBackupFileName(suffix: suffix, variant: preUpgradeBackupVariant)}',
        );
        try {
          if (!await file.exists()) continue;
          final decoded = await decodeBackup(
            await file.readAsString(),
            targetUserId: user.userId,
            allowLegacy: true,
          );
          if (decoded.userId != user.userId) continue;
          final modified = (await file.stat()).modified;
          if (newestTime == null || modified.isAfter(newestTime)) {
            newest = file;
            newestTime = modified;
          }
        } catch (error) {
          debugPrint(
            'Skipping unreadable pre-upgrade backup: ${error.runtimeType}',
          );
        }
      }
    }
    return newest;
  }

  Future<void> deleteAllAutoBackupFiles({
    LedgerUserIdentity? userOverride,
    List<String>? searchDirectoriesOverride,
  }) async {
    if (foundation.kIsWeb && searchDirectoriesOverride == null) return;
    final user = userOverride ?? _activeUser;
    final isAuthenticatedUser = user != null && user.isAuthenticated;
    final suffixes = isAuthenticatedUser
        ? buildCandidateUserBackupSuffixes(
            displayName: user.displayName,
            email: user.email,
            userId: user.userId,
          )
        : const <String>[];

    final searchDirs =
        searchDirectoriesOverride ??
        await _autoBackupSearchDirectories(
          timeout: const Duration(milliseconds: 500),
        );

    final candidates = <({File file, bool isLegacyUnsuffixed})>[];
    for (final sub in searchDirs) {
      for (final suffix in suffixes) {
        for (final variant in const [
          '',
          'safety',
          'previous',
          preUpgradeBackupVariant,
        ]) {
          final fileName = buildAutoBackupFileName(
            suffix: suffix,
            variant: variant,
          );
          candidates.add((
            file: File('$sub/$fileName'),
            isLegacyUnsuffixed: false,
          ));
        }
      }
      for (final variant in const ['', 'safety', 'previous']) {
        final fileName = buildAutoBackupFileName(variant: variant);
        candidates.add((
          file: File('$sub/$fileName'),
          isLegacyUnsuffixed: true,
        ));
      }
    }

    for (final candidate in candidates) {
      final file = candidate.file;
      try {
        if (await file.exists()) {
          if (candidate.isLegacyUnsuffixed || isAuthenticatedUser) {
            final String content;
            try {
              content = await file.readAsString();
            } on PathNotFoundException catch (e) {
              debugPrint('Backup file not readable, skipping ${file.path}: $e');
              continue;
            }
            LedgerState decoded;
            try {
              decoded = await decodeBackup(
                content,
                targetUserId: user?.userId ?? 'local-user',
                allowLegacy: true,
              );
            } catch (e) {
              debugPrint(
                'Corrupt/undecryptable backup file ${file.path}: ${e.runtimeType}',
              );
              if (candidate.isLegacyUnsuffixed) {
                // Skip undecryptable legacy/other-owner backups rather than
                // permanently blocking purge or deleting another user's copy.
                continue;
              }
              // User-suffixed backups belong to this authenticated user; fall
              // through to remove the corrupt file so deletion can finish.
              decoded = emptyLedgerState(userId: user?.userId ?? 'local-user');
            }
            final backupOwner = decoded.userId.trim();
            final isLocalBackup =
                backupOwner.isEmpty || backupOwner == 'local-user';
            if (isAuthenticatedUser) {
              // Skip legacy local-only backups left over from a prior offline
              // session rather than permanently blocking Google deletion.
              if (isLocalBackup || backupOwner != user.userId) continue;
            } else if (!isLocalBackup) {
              // Never delete a Google user's unsuffixed backup from offline mode.
              continue;
            }
          }
          try {
            await file.delete();
          } on PathNotFoundException catch (e) {
            // Already gone, or (Android scoped storage) a file left by a
            // previous install that this install can see but not access.
            debugPrint('Backup file not deletable, skipping ${file.path}: $e');
          }
        }
      } catch (e) {
        debugPrint('Error deleting backup file ${file.path}: ${e.runtimeType}');
        rethrow;
      }
    }
  }

  // ===========================================================================
  // Budgets, goals and split transactions
  // (lib/src/features/budgets, lib/src/features/goals, split editor).
  // Every method runs as one mutation and commits, so changes are persisted,
  // backed up and marked for sync like any other edit.
  // ===========================================================================

  /// Creates or updates a monthly budget in the base currency. A `null`
  /// [categoryId] is the overall budget. One budget per category.
  Future<Budget> upsertBudget({
    String? id,
    String? categoryId,
    required int limitMinor,
    bool rollover = false,
  }) => _runMutation(() async {
    if (limitMinor <= 0) {
      throw ArgumentError('Enter a monthly limit above zero.');
    }
    if (categoryId != null && categoryById(state, categoryId) == null) {
      throw StateError('Category not found.');
    }
    final index = id == null
        ? -1
        : state.budgets.indexWhere((budget) => budget.id == id);
    final existing = index == -1 ? null : state.budgets[index];
    if (state.budgets.any(
      (budget) => budget.id != existing?.id && budget.categoryId == categoryId,
    )) {
      throw StateError(
        categoryId == null
            ? 'An overall budget already exists.'
            : 'This category already has a budget.',
      );
    }
    final now = DateTime.now();
    final currency = state.preferences.baseCurrency.toUpperCase();
    final budget = existing == null
        ? Budget(
            id: id ?? _newId('budget'),
            categoryId: categoryId,
            limitMinor: limitMinor,
            currency: currency,
            rollover: rollover,
            createdAt: now,
            updatedAt: now,
          )
        : existing.copyWith(
            categoryId: categoryId,
            clearCategory: categoryId == null,
            limitMinor: limitMinor,
            currency: currency,
            rollover: rollover,
            updatedAt: now,
          );
    final budgets = [...state.budgets];
    if (index == -1) {
      budgets.add(budget);
    } else {
      budgets[index] = budget;
    }
    await _commit(state.copyWith(budgets: budgets));
    return budget;
  });

  Future<void> deleteBudget(String id) => _runMutation(() async {
    await _commit(
      state.copyWith(
        budgets: [
          for (final budget in state.budgets)
            if (budget.id != id) budget,
        ],
      ),
    );
  });

  /// Creates or updates a savings goal. Contributions and the achieved date
  /// of an existing goal are kept.
  Future<Goal> upsertGoal({
    String? id,
    required String name,
    required int targetMinor,
    required String currency,
    DateTime? targetDate,
    String? linkedAccountId,
    String? notes,
    int initialContributionMinor = 0,
  }) => _runMutation(() async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) throw ArgumentError('Enter a goal name.');
    if (targetMinor <= 0) {
      throw ArgumentError('Enter a target amount above zero.');
    }
    final account = accountById(state, linkedAccountId);
    if (linkedAccountId != null && (account == null || account.isDeleted)) {
      throw StateError('Linked account not found.');
    }
    final index = id == null
        ? -1
        : state.goals.indexWhere((goal) => goal.id == id);
    final existing = index == -1 ? null : state.goals[index];
    if (initialContributionMinor < 0 ||
        (initialContributionMinor != 0 &&
            (existing != null || linkedAccountId != null))) {
      throw ArgumentError(
        'An initial contribution is only for a new manual goal.',
      );
    }
    if (existing != null &&
        existing.contributions.isNotEmpty &&
        existing.currency.toUpperCase() != currency.toUpperCase()) {
      throw StateError('Remove contributions before changing the currency.');
    }
    final day = targetDate == null
        ? null
        : DateTime(targetDate.year, targetDate.month, targetDate.day);
    final goal = existing == null
        ? Goal(
            id: id ?? _newId('goal'),
            name: cleanName,
            targetMinor: targetMinor,
            currency: currency.toUpperCase(),
            targetDate: day,
            linkedAccountId: linkedAccountId,
            notes: _blankToNull(notes),
            createdAt: DateTime.now(),
            contributions: initialContributionMinor == 0
                ? const []
                : [
                    GoalContribution(
                      id: _newId('contribution'),
                      amountMinor: initialContributionMinor,
                      date: DateTime.now(),
                      note: 'Already saved',
                    ),
                  ],
          )
        : existing.copyWith(
            name: cleanName,
            targetMinor: targetMinor,
            currency: currency.toUpperCase(),
            targetDate: day,
            clearTargetDate: day == null,
            linkedAccountId: linkedAccountId,
            clearLinkedAccount: linkedAccountId == null,
            notes: _blankToNull(notes),
            clearNotes: _blankToNull(notes) == null,
          );
    final goals = [...state.goals];
    if (index == -1) {
      goals.add(goal);
    } else {
      goals[index] = goal;
    }
    await _commit(state.copyWith(goals: goals));
    return goal;
  });

  Future<void> deleteGoal(String id) => _runMutation(() async {
    await _commit(
      state.copyWith(
        goals: [
          for (final goal in state.goals)
            if (goal.id != id) goal,
        ],
      ),
    );
  });

  Future<Goal> setGoalAchieved(String id, bool achieved) =>
      _runMutation(() async {
        return _updateGoal(
          id,
          (goal) => achieved
              ? goal.copyWith(achievedAt: goal.achievedAt ?? DateTime.now())
              : goal.copyWith(clearAchievedAt: true),
        );
      });

  /// Records money added to (positive) or taken from (negative) a goal that
  /// is not linked to an account.
  Future<Goal> addGoalContribution(
    String goalId, {
    required int amountMinor,
    DateTime? date,
    String? note,
  }) => _runMutation(() async {
    if (amountMinor == 0) throw ArgumentError('Enter an amount.');
    final when = date ?? DateTime.now();
    final contribution = GoalContribution(
      id: _newId('contribution'),
      amountMinor: amountMinor,
      date: DateTime(when.year, when.month, when.day),
      note: _blankToNull(note),
    );
    return _updateGoal(
      goalId,
      (goal) =>
          goal.copyWith(contributions: [...goal.contributions, contribution]),
    );
  });

  Future<Goal> removeGoalContribution(String goalId, String contributionId) =>
      _runMutation(() async {
        return _updateGoal(
          goalId,
          (goal) => goal.copyWith(
            contributions: [
              for (final item in goal.contributions)
                if (item.id != contributionId) item,
            ],
          ),
        );
      });

  Future<Goal> _updateGoal(String id, Goal Function(Goal) change) async {
    final index = state.goals.indexWhere((goal) => goal.id == id);
    if (index == -1) throw StateError('Goal not found.');
    final goal = change(state.goals[index]);
    final goals = [...state.goals]..[index] = goal;
    await _commit(state.copyWith(goals: goals));
    return goal;
  }

  /// Splits record [id] across categories. [lines] must be two or more lines
  /// that add up exactly to the record amount. An empty list clears the
  /// split; a single line turns it back into a normal record with that
  /// line's category. The record keeps the first line's category so clients
  /// that do not read `splits` still see one.
  Future<TransactionRecord> setTransactionSplits(
    String id,
    List<TransactionSplit> lines,
  ) => _runMutation(() async {
    final index = state.transactions.indexWhere((t) => t.id == id);
    if (index == -1) throw StateError('Transaction not found.');
    final existing = state.transactions[index];
    final TransactionRecord next;
    if (lines.length < 2) {
      if (existing.splits.isEmpty && lines.isEmpty) return existing;
      next = existing.copyWith(
        splits: const [],
        categoryId: lines.isEmpty ? null : lines.single.categoryId,
      );
    } else {
      if (!splittableTransactionTypes.contains(existing.type)) {
        throw ArgumentError('Only expenses and income can be split.');
      }
      final error = splitLinesError(lines, existing.amount.amountMinor);
      if (error != null) throw ArgumentError(error);
      for (final line in lines) {
        if (categoryById(state, line.categoryId) == null) {
          throw StateError('Category not found.');
        }
      }
      next = existing.copyWith(
        splits: List.unmodifiable(lines),
        categoryId: lines.first.categoryId,
      );
    }
    final transactions = [...state.transactions]..[index] = next;
    await _commit(state.copyWith(transactions: transactions));
    return next;
  });
}

final Set<String> _defaultCategoryIdSet = defaultCategories()
    .map((c) => c.id)
    .toSet();

/// Canonical emptiness check shared by startup, offline upgrade, backup, and
/// cloud sync so all flows agree on whether a wallet contains user data.
bool hasWalletUserData(LedgerState ledger) {
  if (ledger.accounts.isNotEmpty ||
      ledger.transactions.isNotEmpty ||
      ledger.captureCandidates.isNotEmpty ||
      ledger.importBatches.isNotEmpty ||
      ledger.exchangeRates.isNotEmpty ||
      ledger.budgets.isNotEmpty ||
      ledger.goals.isNotEmpty ||
      ledger.preferences.savedTags.isNotEmpty ||
      ledger.preferences.automationRules.isNotEmpty ||
      ledger.preferences.loanPriorityIds.isNotEmpty ||
      ledger.preferences.merchantCategoryRules.isNotEmpty ||
      (ledger.preferences.futureGenerationRules?.isNotEmpty ?? false)) {
    return true;
  }
  return ledger.categories.any((c) => !_defaultCategoryIdSet.contains(c.id));
}

/// Broader than [hasWalletUserData]: true whenever [ledger] differs from a
/// fresh default wallet (renamed/archived/removed default categories,
/// currencies, theme or widget preferences, ingress receipts). Use it to
/// decide whether a destructive reset needs a safety backup; sync and startup
/// keep using [hasWalletUserData].
bool hasLocalCustomisation(LedgerState ledger) {
  if (hasWalletUserData(ledger) || ledger.ingressReceipts.isNotEmpty) {
    return true;
  }
  final fresh = emptyLedgerState(userId: ledger.userId);
  return encodeLedgerState(ledger.copyWith(version: fresh.version)) !=
      encodeLedgerState(fresh);
}

LedgerUserIdentity _backupOwnerOf(LedgerState ledger) => ledger.userId.isEmpty
    ? LedgerUserIdentity.localOwner
    : LedgerUserIdentity(userId: ledger.userId);

bool _hasWalletData(LedgerState ledger) => hasWalletUserData(ledger);

const _idUuid = Uuid();

/// Candidate ids minted by the native capture spool (`cap_<entryId>`), the
/// only captures that can have a system alert; Dart ids use `cap-<uuid>`.
const _nativeCandidatePrefix = 'cap_';

String _newId(String prefix) {
  return '$prefix-${_idUuid.v4()}';
}

String? _blankToNull(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// `null` keeps the stored recurrence days; an empty list clears them.
List<int>? _mergeRecurrenceDays(List<int>? requested, List<int>? existing) {
  if (requested == null) return existing;
  return requested.isEmpty ? null : requested;
}

List<String> _normalizeStringList(Iterable<String> values) {
  final seen = <String>{};
  final result = <String>[];
  for (final value in values) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || seen.contains(trimmed)) continue;
    seen.add(trimmed);
    result.add(trimmed);
  }
  return result;
}

Map<String, String> _normalizeStringMap(Map<String, String> values) {
  final result = <String, String>{};
  for (final entry in values.entries) {
    final key = entry.key.trim();
    final value = entry.value.trim();
    if (key.isEmpty || value.isEmpty) continue;
    result[key] = value;
  }
  return result;
}

LedgerPreferences _preferencesRememberingCategory(
  LedgerState state,
  String? merchant,
  String? categoryId,
) {
  final merchantKey = _merchantCategoryRuleKey(merchant);
  final category = categoryById(state, categoryId);
  if (merchantKey == null || category == null || category.isArchived) {
    return state.preferences;
  }

  final rules = {
    for (final entry in state.preferences.merchantCategoryRules.entries)
      if (_merchantCategoryRuleKey(entry.key) != merchantKey)
        entry.key: entry.value,
    merchantKey: category.id,
  };
  return state.preferences.copyWith(merchantCategoryRules: rules);
}

String? _merchantCategoryRuleKey(String? merchant) {
  final key = merchant?.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return key == null || key.isEmpty ? null : key;
}

TransactionRecord? _transactionById(LedgerState state, String id) {
  for (final transaction in state.transactions) {
    if (transaction.id == id) return transaction;
  }
  return null;
}

CaptureCandidate? _candidateById(LedgerState state, String id) {
  for (final candidate in state.captureCandidates) {
    if (candidate.id == id) return candidate;
  }
  return null;
}

ImportBatch? _importBatchById(LedgerState state, String id) {
  for (final batch in state.importBatches) {
    if (batch.id == id) return batch;
  }
  return null;
}

String _legacyImportKey(
  String accountId,
  String type,
  Money amount,
  DateTime occurredAt,
  String? categoryId,
) =>
    '$accountId|$type|${amount.amountMinor}|${amount.currency.toUpperCase()}|'
    '${occurredAt.year}-${occurredAt.month}-${occurredAt.day}|'
    '${categoryId ?? ''}';
Account? _matchAccount(LedgerState state, String name) {
  final normalized = name.trim().toLowerCase();
  if (normalized.isEmpty) return null;
  final accounts = state.accounts.where((account) => !account.isDeleted);
  for (final account in accounts) {
    if (account.name.toLowerCase() == normalized) return account;
  }
  for (final account in accounts) {
    if (account.name.toLowerCase().contains(normalized) ||
        normalized.contains(account.name.toLowerCase())) {
      return account;
    }
  }
  return null;
}

class _CategorySuggestion {
  const _CategorySuggestion({
    required this.category,
    required this.confidence,
    required this.reason,
  });

  final Category category;
  final double confidence;
  final String reason;
}

Category? _matchCategory(LedgerState state, String? name, String kind) {
  return _suggestCategory(state, name, kind)?.category;
}

_CategorySuggestion? _suggestCategory(
  LedgerState state,
  String? name,
  String kind, {
  bool isMerchant = false,
  bool useHistoryModel = false,
}) {
  final active = state.categories
      .where((category) => !category.isArchived)
      .toList();
  final normalized = name?.trim().toLowerCase();

  if (normalized != null && normalized.isNotEmpty) {
    final merchantKey = isMerchant
        ? _merchantCategoryRuleKey(normalized)
        : null;
    if (merchantKey != null) {
      for (final entry in state.preferences.merchantCategoryRules.entries) {
        if (_merchantCategoryRuleKey(entry.key) != merchantKey) continue;
        final learnedCategory = categoryById(state, entry.value);
        if (learnedCategory != null &&
            !learnedCategory.isArchived &&
            learnedCategory.kind == kind) {
          return _CategorySuggestion(
            category: learnedCategory,
            confidence: 0.95,
            reason: 'Learned merchant category',
          );
        }
      }
    }

    // 2. Check previous transactions for exact or partial name match
    // to find the most recently used category for this merchant.
    for (final tx in state.transactions) {
      final txNotes = tx.notes?.trim().toLowerCase();
      final txName = tx.name?.trim().toLowerCase();

      bool isStrongMatch(String? pastString) {
        if (pastString == null) return false;
        if (pastString == normalized) return true;
        if (pastString.length > 4 && normalized.contains(pastString)) {
          return true;
        }
        if (normalized.length > 4 && pastString.contains(normalized)) {
          return true;
        }
        return false;
      }

      if (isStrongMatch(txNotes) || isStrongMatch(txName)) {
        if (tx.categoryId != null) {
          final cat = categoryById(state, tx.categoryId);
          if (cat != null && !cat.isArchived) {
            return _CategorySuggestion(
              category: cat,
              confidence: 0.9,
              reason: 'Matched past transaction history',
            );
          }
        }
      }
    }

    // 3. Exact match against category names
    for (final category in active) {
      if (category.name.toLowerCase() == normalized) {
        return _CategorySuggestion(
          category: category,
          confidence: 0.85,
          reason: 'Matched category name',
        );
      }
    }

    // 3b. On-device model learned from the user's own categorised history.
    if (useHistoryModel) {
      final learned = suggestCategoryFromHistory(
        text: normalized,
        history: [
          for (final tx in state.transactions)
            if (tx.type == kind &&
                tx.categoryId != null &&
                isPostedRecord(tx) &&
                (tx.name?.trim().isNotEmpty ?? false))
              (text: tx.name!, categoryId: tx.categoryId!),
        ],
      );
      final learnedCategory = learned == null
          ? null
          : categoryById(state, learned.categoryId);
      if (learned != null &&
          learnedCategory != null &&
          !learnedCategory.isArchived &&
          learnedCategory.kind == kind) {
        return _CategorySuggestion(
          category: learnedCategory,
          confidence: math.min(learned.confidence, 0.8),
          reason: 'Learned from your history',
        );
      }
    }

    // 4. Keyword matching against seller names and message content.
    _CategorySuggestion? keywordSuggestion(
      RegExp pattern,
      List<String> preferredCategoryIds,
      List<String> nameNeedles,
      String reason,
    ) {
      if (!pattern.hasMatch(normalized)) return null;
      for (final id in preferredCategoryIds) {
        final category = categoryById(state, id);
        if (category != null && !category.isArchived) {
          return _CategorySuggestion(
            category: category,
            confidence: 0.72,
            reason: reason,
          );
        }
      }
      for (final needle in nameNeedles) {
        for (final category in active) {
          if (category.name.toLowerCase().contains(needle)) {
            return _CategorySuggestion(
              category: category,
              confidence: 0.68,
              reason: reason,
            );
          }
        }
      }
      return null;
    }

    final keyword =
        keywordSuggestion(
          _groceryKeywordRegex,
          const ['cat-grocery', 'cat-food'],
          const ['grocery', 'groceries', 'food'],
          'Grocery/market keyword match',
        ) ??
        keywordSuggestion(
          _diningKeywordRegex,
          const ['cat-dining', 'cat-food'],
          const ['dining', 'food'],
          'Food/dining keyword match',
        ) ??
        keywordSuggestion(
          _transportKeywordRegex,
          const ['cat-transport', 'cat-travel'],
          const ['transport', 'travel'],
          'Transport keyword match',
        ) ??
        keywordSuggestion(
          _shoppingKeywordRegex,
          const ['cat-shopping'],
          const ['shopping'],
          'Shopping keyword match',
        ) ??
        keywordSuggestion(
          _entertainmentKeywordRegex,
          const ['cat-entertainment'],
          const ['entertainment'],
          'Entertainment keyword match',
        ) ??
        keywordSuggestion(
          _healthKeywordRegex,
          const ['cat-health'],
          const ['health', 'medical'],
          'Health keyword match',
        ) ??
        keywordSuggestion(
          _billKeywordRegex,
          const ['cat-bills'],
          const ['bill', 'utility'],
          'Bill/utility keyword match',
        );
    if (keyword != null) return keyword;
  }

  return null;
}

final RegExp _groceryKeywordRegex = RegExp(
  r'\b(market|supermarket|grocery|groceries|bigbasket|blinkit|instamart|jiomart|dmart|tesco|aldi|lidl|walmart|costco|whole\s*foods|trader\s*joe)\b',
);
final RegExp _diningKeywordRegex = RegExp(
  r'\b(zomato|swiggy|food|food\s*delivery|restaurant|cafe|dining|mcdonalds|starbucks|pizza|burger|kfc|dominos|eatery)\b',
);
final RegExp _transportKeywordRegex = RegExp(
  r'\b(uber|ola|rapido|taxi|transit|metro|train|flight)\b',
);
final RegExp _shoppingKeywordRegex = RegExp(
  r'\b(amazon|flipkart|myntra|shopping)\b',
);
final RegExp _entertainmentKeywordRegex = RegExp(
  r'\b(netflix|spotify|prime|hotstar|subscription|movie)\b',
);
final RegExp _healthKeywordRegex = RegExp(
  r'\b(hospital|pharmacy|clinic|medical|health|doctor)\b',
);
final RegExp _billKeywordRegex = RegExp(
  r'\b(jio|airtel|vi|recharge|bill|electricity|water|wifi)\b',
);
final RegExp _smsTokenCleanupRegex = RegExp(r'[^\w\s@]');
final RegExp _smsWhitespaceRegex = RegExp(r'\s+');
final RegExp _nonDigitRegex = RegExp(r'\D');
final RegExp _cardContextRegex = RegExp(
  r'\b(card|credit\s*card|debit\s*card)\b',
  caseSensitive: false,
);
final RegExp _bankContextRegex = RegExp(
  r'\b(a/c|acct|account|savings|checking)\b',
  caseSensitive: false,
);

/// Matches a single message containing explicit `from <X> to <Y>` transfer
/// cues to two distinct active accounts in [state].
({String fromAccountId, String toAccountId})? matchAccountsForTransferMessage(
  LedgerState state,
  ParsedTransactionMessage parsed,
) {
  final fromHint = parsed.fromAccountHint;
  final toHint = parsed.toAccountHint;
  if (fromHint == null || toHint == null) return null;

  final activeAccounts = state.accounts.where((a) => !a.isArchived).toList();
  if (activeAccounts.length < 2) return null;

  final fromMatch = _bestAccountMatchForText(
    activeAccounts: activeAccounts,
    text: fromHint,
    primaryLast4: parsed.fromLast4,
    currency: parsed.amount?.currency,
  );
  final toMatch = _bestAccountMatchForText(
    activeAccounts: activeAccounts,
    text: toHint,
    primaryLast4: parsed.toLast4,
    currency: parsed.amount?.currency,
  );

  if (fromMatch != null && toMatch != null && fromMatch.id != toMatch.id) {
    return (fromAccountId: fromMatch.id, toAccountId: toMatch.id);
  }
  return null;
}

String? matchAccountToCapturedMessage(
  LedgerState state,
  ParsedTransactionMessage parsed,
) {
  final activeAccounts = state.accounts.where((a) => !a.isArchived).toList();
  if (activeAccounts.isEmpty) return null;

  final isAggregator =
      parsed.packageName != null &&
      kAggregatorNotificationPackages.contains(
        parsed.packageName!.trim().toLowerCase(),
      );
  final extraHints = [
    if (!isAggregator && parsed.sender != null) parsed.sender!,
    if (!isAggregator && parsed.appName != null) parsed.appName!,
  ].join(' ');
  final combinedText = extraHints.isEmpty
      ? parsed.rawText
      : '${parsed.rawText} $extraHints';

  return _bestAccountMatchForText(
    activeAccounts: activeAccounts,
    text: combinedText,
    primaryLast4: parsed.last4,
    institutionName: parsed.institutionName,
    currency: parsed.amount?.currency,
  )?.id;
}

Account? _bestAccountMatchForText({
  required List<Account> activeAccounts,
  required String text,
  String? primaryLast4,
  String? institutionName,
  String? currency,
}) {
  final rawTextLower = text.toLowerCase();
  final smsTokens = rawTextLower
      .replaceAll(_smsTokenCleanupRegex, ' ')
      .split(_smsWhitespaceRegex)
      .where((t) => t.isNotEmpty)
      .toSet();
  final distinctiveTextTokens = tokenizeDistinctiveAccountWords(text);
  final allFragments = extractAllNumberFragments(text);
  final hasCardContext = _cardContextRegex.hasMatch(text);
  final hasBankContext = _bankContextRegex.hasMatch(text);

  Account? bestMatch;
  var highestScore = -1;

  for (final account in activeAccounts) {
    var identifyingScore = 0;

    // ── 1. Primary last4 match ───────────────────────────────────────
    if (primaryLast4 != null) {
      if (_digitsSuffixMatch(account.cardLast4, primaryLast4) ||
          _digitsSuffixMatch(account.accountLast4, primaryLast4)) {
        identifyingScore += 100;
      }

      if (account.encryptedDetails != null) {
        final accNum = account.encryptedDetails!['accountNumber'];
        if (accNum != null &&
            !accNum.startsWith('v2:') &&
            !accNum.contains(':')) {
          final cleanAccNum = accNum.replaceAll(_nonDigitRegex, '');
          if (cleanAccNum.isNotEmpty && cleanAccNum.endsWith(primaryLast4)) {
            identifyingScore += 150;
          }
        }
      }
    }

    // ── 2. Exhaustive fragment matching (amounts/dates/years excluded) ─
    if (identifyingScore < 100) {
      for (final fragment in allFragments) {
        if (_digitsSuffixMatch(account.cardLast4, fragment) ||
            _digitsSuffixMatch(account.accountLast4, fragment)) {
          identifyingScore += 60;
          break;
        }
      }
    }
    if (account.encryptedDetails != null) {
      final accNum = account.encryptedDetails!['accountNumber'];
      if (accNum != null &&
          !accNum.startsWith('v2:') &&
          !accNum.contains(':')) {
        final cleanAccNum = accNum.replaceAll(_nonDigitRegex, '');
        if (cleanAccNum.isNotEmpty) {
          for (final fragment in allFragments) {
            if (fragment.length >= 3 && cleanAccNum.endsWith(fragment)) {
              identifyingScore += 100;
              break;
            }
          }
        }
      }
    }

    // ── 3. Institution / package / sender match ──────────────────────
    if (institutionName != null) {
      final parsedInstLower = institutionName.toLowerCase();
      var matchedByInstitution = false;
      if (account.institution != null &&
          account.institution!.trim().isNotEmpty) {
        final instLower = account.institution!.toLowerCase();
        if (instLower.contains(parsedInstLower) ||
            parsedInstLower.contains(instLower)) {
          identifyingScore += 60;
          matchedByInstitution = true;
        }
      }
      // Also match institution against account.name when account.institution
      // wasn't filled in (e.g. account named "Monzo" or "Monzo Current").
      if (!matchedByInstitution) {
        final accNameDistinctive = tokenizeDistinctiveAccountWords(
          account.name,
        );
        final instDistinctive = tokenizeDistinctiveAccountWords(
          institutionName,
        );
        if (containsWholePhrase(account.name, institutionName) ||
            (instDistinctive.isNotEmpty &&
                instDistinctive.every(accNameDistinctive.contains))) {
          identifyingScore += 50;
        }
      }
    } else if (account.institution != null &&
        account.institution!.trim().isNotEmpty) {
      final instTrimmed = account.institution!.trim();
      if (containsWholePhrase(rawTextLower, instTrimmed)) {
        identifyingScore += 40;
      } else {
        final instTokens = tokenizeDistinctiveAccountWords(instTrimmed);
        if (instTokens.isNotEmpty && instTokens.every(smsTokens.contains)) {
          identifyingScore += 35;
        }
      }
    }

    // ── 4. Distinctive account name matching (ignores generic words) ───
    final distinctiveNameTokens = tokenizeDistinctiveAccountWords(account.name);
    if (distinctiveNameTokens.isNotEmpty) {
      if (containsWholePhrase(rawTextLower, account.name)) {
        identifyingScore += 55;
      } else {
        final matched = distinctiveNameTokens
            .where(distinctiveTextTokens.contains)
            .length;
        if (matched == distinctiveNameTokens.length) {
          identifyingScore += 45;
        } else if (matched > 0) {
          identifyingScore += (35 * matched / distinctiveNameTokens.length)
              .round();
        }
      }
    }

    // ── 5. Group name match (ignores generic words) ──────────────────
    if (account.groupName != null && account.groupName!.trim().isNotEmpty) {
      final distinctiveGroupTokens = tokenizeDistinctiveAccountWords(
        account.groupName!,
      );
      if (distinctiveGroupTokens.isNotEmpty) {
        if (containsWholePhrase(rawTextLower, account.groupName!)) {
          identifyingScore += 25;
        } else if (distinctiveGroupTokens.every(
          distinctiveTextTokens.contains,
        )) {
          identifyingScore += 20;
        }
      }
    }

    // Without any identifying signal, generic context ("card", "account")
    // or currency must NEVER match an unrelated account like "Oyster Card".
    if (identifyingScore == 0) {
      continue;
    }

    var score = identifyingScore;

    // ── 6. Account type contextual tie-breaker ───────────────────────
    if ((account.type == 'card' || account.type == 'credit_card') &&
        hasCardContext) {
      score += 10;
    } else if ((account.type == 'bank' ||
            account.type == 'savings' ||
            account.type == 'checking') &&
        hasBankContext) {
      score += 10;
    }

    // ── 7. Currency tie-breaker ──────────────────────────────────────
    if (currency != null &&
        currency.toUpperCase() == account.currency.toUpperCase()) {
      score += 5;
    }

    // ── Accumulate best ──────────────────────────────────────────────
    if (score > highestScore && score >= 25) {
      highestScore = score;
      bestMatch = account;
    }
  }

  return bestMatch;
}

/// Checks whether [accountDigits] suffix-matches [smsDigits], handling the
/// common case where the SMS has 3 digits and the account stores 4, or vice
/// versa. Both values are compared as pure digit strings (case-insensitive).
bool _digitsSuffixMatch(String? accountDigits, String smsDigits) {
  if (accountDigits == null || accountDigits.isEmpty) return false;
  final a = accountDigits.toLowerCase();
  final s = smsDigits.toLowerCase();
  // Either one is a suffix of the other
  return a.endsWith(s) || s.endsWith(a);
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }

  T? firstWhereOrNull(bool Function(T element) test) {
    for (final element in this) {
      if (test(element)) return element;
    }
    return null;
  }
}

void _ignoreLoadState(LedgerLoadState _) {}

enum _CaptureDuplicateKind {
  pendingText,
  pendingAmount,
  postedTransaction,
  batch,
  reviewedText,
}

typedef _CaptureDuplicateMatch = ({
  _CaptureDuplicateKind kind,
  String? matchedId,
  String? matchedType,
  bool possible,
});

/// The same message text this close together is one message delivered or
/// posted twice, not two payments.
const _sameMessageWindow = Duration(minutes: 2);

/// A bank SMS and the app notification for one payment arrive this close.
const _captureChannelPairWindow = Duration(minutes: 10);

/// Same amount, account and merchant this close is flagged for review.
const _possibleDuplicateCaptureWindow = Duration(minutes: 15);

const _captureChannels = {'sms', 'notification'};

bool _merchantsClearlyDiffer(String? a, String? b) {
  final left = a?.trim().toLowerCase() ?? '';
  final right = b?.trim().toLowerCase() ?? '';
  if (left.isEmpty || right.isEmpty) return false;
  final similar =
      left == right ||
      (left.length > 3 && right.contains(left)) ||
      (right.length > 3 && left.contains(right));
  return !similar;
}

CaptureBlockReason _reasonForDuplicate(_CaptureDuplicateKind kind) {
  return switch (kind) {
    _CaptureDuplicateKind.pendingText => CaptureBlockReason.duplicatePending,
    _CaptureDuplicateKind.pendingAmount => CaptureBlockReason.duplicatePending,
    _CaptureDuplicateKind.postedTransaction =>
      CaptureBlockReason.duplicatePosted,
    _CaptureDuplicateKind.batch => CaptureBlockReason.duplicateBatch,
    _CaptureDuplicateKind.reviewedText => CaptureBlockReason.duplicatePosted,
  };
}

List<String> _dedupeAndSortTags(Iterable<String> rawTags) {
  final byKey = <String, String>{};
  for (final raw in rawTags) {
    final clean = normalizeTagName(raw);
    if (clean.isEmpty) continue;
    byKey.putIfAbsent(clean.toLowerCase(), () => clean);
  }
  return byKey.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

bool _containsTagKey(Iterable<String> tags, String lowerKey) =>
    tags.any((tag) => normalizeTagName(tag).toLowerCase() == lowerKey);

List<String> _replaceTagInList(
  Iterable<String> tags,
  String oldLowerKey,
  String newClean,
) {
  final seen = <String>{};
  final result = <String>[];
  for (final raw in tags) {
    final clean = normalizeTagName(raw);
    if (clean.isEmpty) continue;
    final replacement = clean.toLowerCase() == oldLowerKey ? newClean : clean;
    final key = replacement.toLowerCase();
    if (seen.add(key)) {
      result.add(replacement);
    }
  }
  return result;
}
