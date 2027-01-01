import 'package:flutter/material.dart';

import 'automation_rules.dart';
import 'budget_goal_models.dart';
import 'category_taxonomy.dart';
import 'ledger_unknown_fields.dart';
export 'ledger_unknown_fields.dart';

export 'automation_rules.dart';
export 'budget_goal_models.dart';

const statementMetadataKeys = {
  'lastStatementAmountMinor',
  'lastStatementCurrency',
  'lastStatementMinDueMinor',
  'lastStatementDueDate',
  'lastStatementDate',
  'lastStatementUpdated',
};

@immutable
class Money {
  const Money({required this.amountMinor, required this.currency});

  final int amountMinor;
  final String currency;

  Money copyWith({int? amountMinor, String? currency}) {
    return Money(
      amountMinor: amountMinor ?? this.amountMinor,
      currency: currency ?? this.currency,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Money &&
      other.amountMinor == amountMinor &&
      other.currency == currency;

  @override
  int get hashCode => Object.hash(amountMinor, currency);

  @override
  String toString() => 'Money($amountMinor $currency)';
}

const kRnDefaultHomeWidgetOrder = <String>[
  'balanceHero',
  'accountGrid',
  'recentRecords',
  'balanceTrend',
  'currencyValues',
  'upcomingScheduled',
  'accountGroups',
  'topCategories',
  'creditUtilization',
  'pendingReview',
  'savingsRate',
  'tagCloud',
  'safeToSpend',
  'noSpendStreak',
  'weekendWeekdayRatio',
  'paydayCountdown',
  'nextCardBill',
  'categorySpikes',
];

/// Sentinel meaning "leave this field unchanged" in [FutureGenerationRule.copyWith].
const Object _keep = Object();

@immutable
class FutureGenerationRule {
  const FutureGenerationRule({
    required this.id,
    required this.name,
    required this.enabled,
    this.kind,
    this.postMode,
    required this.type,
    required this.accountId,
    this.counterAccountId,
    this.categoryId,
    required this.amountMinor,
    required this.currency,
    required this.frequency,
    required this.interval,
    this.dayOfMonth,
    this.daysOfWeek,
    required this.startsOn,
    this.endsOn,
    this.occurrences,
    this.skippedOccurrences,
    this.paymentMethod,
    this.notes,
    this.tags,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final bool enabled;
  final String? kind;
  final String? postMode;
  final String type;
  final String accountId;
  final String? counterAccountId;
  final String? categoryId;
  final int amountMinor;
  final String currency;
  final String frequency;
  final int interval;
  final int? dayOfMonth;
  final List<int>? daysOfWeek;
  final DateTime startsOn;
  final DateTime? endsOn;
  final int? occurrences;
  final List<String>? skippedOccurrences;
  final String? paymentMethod;
  final String? notes;
  final List<String>? tags;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Nullable fields default to [_keep]; pass `null` explicitly to clear them.
  FutureGenerationRule copyWith({
    String? id,
    String? name,
    bool? enabled,
    Object? kind = _keep,
    Object? postMode = _keep,
    String? type,
    String? accountId,
    Object? counterAccountId = _keep,
    Object? categoryId = _keep,
    int? amountMinor,
    String? currency,
    String? frequency,
    int? interval,
    Object? dayOfMonth = _keep,
    Object? daysOfWeek = _keep,
    DateTime? startsOn,
    Object? endsOn = _keep,
    Object? occurrences = _keep,
    Object? skippedOccurrences = _keep,
    Object? paymentMethod = _keep,
    Object? notes = _keep,
    Object? tags = _keep,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return FutureGenerationRule(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      kind: identical(kind, _keep) ? this.kind : kind as String?,
      postMode: identical(postMode, _keep)
          ? this.postMode
          : postMode as String?,
      type: type ?? this.type,
      accountId: accountId ?? this.accountId,
      counterAccountId: identical(counterAccountId, _keep)
          ? this.counterAccountId
          : counterAccountId as String?,
      categoryId: identical(categoryId, _keep)
          ? this.categoryId
          : categoryId as String?,
      amountMinor: amountMinor ?? this.amountMinor,
      currency: currency ?? this.currency,
      frequency: frequency ?? this.frequency,
      interval: interval ?? this.interval,
      dayOfMonth: identical(dayOfMonth, _keep)
          ? this.dayOfMonth
          : dayOfMonth as int?,
      daysOfWeek: identical(daysOfWeek, _keep)
          ? this.daysOfWeek
          : daysOfWeek as List<int>?,
      startsOn: startsOn ?? this.startsOn,
      endsOn: identical(endsOn, _keep) ? this.endsOn : endsOn as DateTime?,
      occurrences: identical(occurrences, _keep)
          ? this.occurrences
          : occurrences as int?,
      skippedOccurrences: identical(skippedOccurrences, _keep)
          ? this.skippedOccurrences
          : skippedOccurrences as List<String>?,
      paymentMethod: identical(paymentMethod, _keep)
          ? this.paymentMethod
          : paymentMethod as String?,
      notes: identical(notes, _keep) ? this.notes : notes as String?,
      tags: identical(tags, _keep) ? this.tags : tags as List<String>?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

const kDefaultCurrency = 'USD';
const kDefaultLocale = 'en_US';

/// Words that indicate an SMS is about a real, completed money movement.
/// Shared by the Android SMS receiver (native pre-filter) and the Dart parser
/// so both agree on what counts as a transaction.
const List<String> kDefaultSmsTriggerWords = [
  'debited',
  'credited',
  'spent',
  'paid',
  'received',
  'withdrawn',
  'deposited',
  'purchase',
  'purchased',
  'txn',
  'transaction',
  'payment',
  'transferred',
  'sent',
  'charge',
  'charged',
  'refunded',
  'refund',
  'deducted',
  'remitted',
  'emi',
  'autopay',
  'imps',
  'neft',
  'rtgs',
  'upi',
  'pos',
  'atm',
  'authorized',
  'authorised',
  'paiement',
  'salary',
  'cashback',
  'reversal',
  'reversed',
  'withdrawal',
  'fee',
];

/// Words that mean an SMS is NOT a completed transaction (OTPs, promos,
/// reminders, requests, failures). If any appears the message is never
/// queued or notified, even if it also contains a trigger word.
const List<String> kDefaultSmsIgnoreWords = [
  'otp',
  'one time password',
  'one-time password',
  'verification code',
  'login code',
  'do not share',
  'e-statement',
  'e-bill',
  'statement is ready',
  'bill ready',
  'statement ready',
  'bill is ready',
  'bill generated',
  'statement generated',
  'bill is generated',
  'statement is generated',
  'bill has been generated',
  'statement has been generated',
  'bill has generated',
  'statement has generated',
  'total amount due',
  'minimum amount due',
  'total due',
  'min due',
  'payment due',
  'bill due',
  'amount due',
  'will be debited',
  'will be deducted',
  'requested',
  'payment request',
  'collect request',
  'reminder',
  'due on',
  'is due',
  'overdue',
  'failed',
  'declined',
  'unsuccessful',
  'offer',
  'sale',
  'discount',
  'congratulations',
  'cashback offer',
  'reward points',
  'update kyc',
  'promo',
  'coupon',
  'voucher',
  'prize',
  'loan offer',
  'pre-approved',
  'apply now',
  'unsubscribe',
];

const List<String> kDefaultNotificationPackages = [
  'com.chase.sig.android',
  'com.revolut.revolut',
  'com.google.android.apps.nbu.paisa.user',
  'com.google.android.apps.walletnfcrel',
  'com.venmo',
  'com.paypal.android.p2pmobile',
  'co.uk.getmondo',
  'com.monzo.android',
  'com.starlingbank.android',
  'com.transferwise.android',
  'com.capitalone.mobile',
  'com.amex.android.amexmobile',
  'org.westpac.bank',
  'com.commbank.netbank',
  'net.bnz.boost',
  'com.phonepe.app',
  'net.one97.paytm',
  'com.google.android.gm',
  'com.microsoft.office.outlook',
  'com.samsung.android.email.provider',
  'com.yahoo.mobile.client.android.mail',
];

enum AppGlassFinish {
  regular,
  clear;

  static AppGlassFinish fromString(
    String? value, {
    AppGlassFinish fallback = AppGlassFinish.regular,
  }) {
    if (value == null) return fallback;
    return switch (value.toLowerCase()) {
      'regular' => AppGlassFinish.regular,
      'clear' => AppGlassFinish.clear,
      // Migrate legacy 'frosted' finish gracefully to regular
      'frosted' => AppGlassFinish.regular,
      _ => fallback,
    };
  }

  String get label => switch (this) {
    AppGlassFinish.regular => 'Regular',
    AppGlassFinish.clear => 'Clear',
  };

  String get description => switch (this) {
    AppGlassFinish.regular =>
      'Apple Liquid Glass with calibrated blur & adaptive transmission',
    AppGlassFinish.clear =>
      'Crystal-clear optical liquid glass with zero blur & pure refraction',
  };

  double blurForIntensity(GlassIntensity intensity) {
    return switch (this) {
      AppGlassFinish.clear => 0.5,
      AppGlassFinish.regular => switch (intensity) {
        GlassIntensity.light => 8.0,
        GlassIntensity.medium => 14.0,
        GlassIntensity.heavy => 20.0,
      },
    };
  }

  double get blurSigma => blurForIntensity(GlassIntensity.medium);

  double get defaultBlur => switch (this) {
    AppGlassFinish.clear => 0.5,
    AppGlassFinish.regular => 14.0,
  };

  double get defaultBackgroundOpacity => switch (this) {
    AppGlassFinish.clear => 0.04,
    AppGlassFinish.regular => 0.16,
  };

  double get defaultRefractionLevel => switch (this) {
    AppGlassFinish.clear => 1.0,
    AppGlassFinish.regular => 1.0,
  };

  double get defaultSpecularOpacity => switch (this) {
    AppGlassFinish.clear => 0.30,
    AppGlassFinish.regular => 0.45,
  };

  double backgroundOpacity({
    GlassIntensity intensity = GlassIntensity.medium,
    required bool isDark,
  }) {
    final scale = switch (intensity) {
      GlassIntensity.light => 0.80,
      GlassIntensity.medium => 1.0,
      GlassIntensity.heavy => 1.30,
    };
    return switch (this) {
      AppGlassFinish.clear => (isDark ? 0.05 : 0.09) * scale,
      AppGlassFinish.regular => (isDark ? 0.16 : 0.25) * scale,
    }.clamp(0.02, 0.90);
  }

  double borderOpacity({
    GlassIntensity intensity = GlassIntensity.medium,
    required bool isDark,
  }) {
    final scale = switch (intensity) {
      GlassIntensity.light => 0.85,
      GlassIntensity.medium => 1.0,
      GlassIntensity.heavy => 1.25,
    };
    return switch (this) {
      AppGlassFinish.clear => (isDark ? 0.25 : 0.38) * scale,
      AppGlassFinish.regular => (isDark ? 0.38 : 0.52) * scale,
    }.clamp(0.15, 0.95);
  }
}

/// Target components for dedicated liquid optics customization.
enum GlassComponentTarget {
  islandBar,
  fab,
  dropdownMenu,
  toolbars,
  general;

  static GlassComponentTarget fromString(
    String? value, {
    GlassComponentTarget fallback = GlassComponentTarget.islandBar,
  }) {
    if (value == null) return fallback;
    return switch (value.toLowerCase()) {
      'islandbar' || 'island_bar' => GlassComponentTarget.islandBar,
      'fab' || 'floating_action_button' => GlassComponentTarget.fab,
      'dropdownmenu' ||
      'dropdown_menu' ||
      'dropdown' ||
      'menu' => GlassComponentTarget.dropdownMenu,
      'toolbars' ||
      'toolbar' ||
      'button_groups' => GlassComponentTarget.toolbars,
      'general' || 'surfaces' || 'cards' => GlassComponentTarget.general,
      _ => fallback,
    };
  }

  String get label => switch (this) {
    GlassComponentTarget.islandBar => 'Island Bar',
    GlassComponentTarget.fab => 'Action Button (FAB)',
    GlassComponentTarget.dropdownMenu => 'Dropdown & Menus',
    GlassComponentTarget.toolbars => 'Toolbars & Buttons',
    GlassComponentTarget.general => 'Cards & Base Surfaces',
  };

  String get shortLabel => switch (this) {
    GlassComponentTarget.islandBar => 'Island Bar',
    GlassComponentTarget.fab => 'FAB',
    GlassComponentTarget.dropdownMenu => 'Dropdowns',
    GlassComponentTarget.toolbars => 'Toolbars',
    GlassComponentTarget.general => 'Surfaces',
  };

  String get description => switch (this) {
    GlassComponentTarget.islandBar =>
      'Floating bottom navigation island bar across primary tabs',
    GlassComponentTarget.fab =>
      'Elevated circular floating action button for quick add actions',
    GlassComponentTarget.dropdownMenu =>
      'Context menus, popup menus, and dropdown anchors',
    GlassComponentTarget.toolbars =>
      'Segmented control pills and header button groups',
    GlassComponentTarget.general =>
      'General glass cards, modals, sheets, and fallback surfaces',
  };

  IconData get icon => switch (this) {
    GlassComponentTarget.islandBar => Icons.navigation_rounded,
    GlassComponentTarget.fab => Icons.add_circle_outline_rounded,
    GlassComponentTarget.dropdownMenu => Icons.menu_open_rounded,
    GlassComponentTarget.toolbars => Icons.view_week_rounded,
    GlassComponentTarget.general => Icons.layers_outlined,
  };
}

/// Allowed range for one persisted glass optic.
///
/// Optics are synced from the cloud, so decoded values are untrusted: they are
/// clamped into the same bounds the optics sliders use, and non-finite values
/// fall back, so they never reach `toInt()`, the glass renderer or `jsonEncode`.
@immutable
class GlassOpticRange {
  const GlassOpticRange(this.min, this.max);

  final double min;
  final double max;

  /// [value] clamped into range, or [fallback] when it is NaN or infinite.
  double sanitize(double value, double fallback) =>
      value.isFinite ? value.clamp(min, max).toDouble() : fallback;

  /// [value] clamped into range; NaN or infinite values become [min].
  double clamp(double value) => sanitize(value, min);

  /// Tolerantly reads an untrusted JSON value (number or numeric string).
  double parse(Object? raw, double fallback) {
    final value = switch (raw) {
      final num n => n.toDouble(),
      final String s => double.tryParse(s.trim()),
      _ => null,
    };
    return value == null ? fallback : sanitize(value, fallback);
  }
}

/// Shared glass optic bounds: the optics sliders and the decoder both use these.
abstract final class GlassOpticRanges {
  static const blur = GlassOpticRange(0.0, 35.0);
  static const backgroundOpacity = GlassOpticRange(0.0, 0.85);
  // Matches the renderer: refraction above 2.0 has no further visual effect.
  static const refractionLevel = GlassOpticRange(0.0, 2.0);
  static const specularOpacity = GlassOpticRange(0.0, 1.0);

  // Legacy flat fields without a slider; bounds match the root glass theme.
  static const specularSaturation = GlassOpticRange(0.0, 2.0);
  static const progressiveBlurStrength = GlassOpticRange(0.0, 4.0);
  static const interactionStrength = GlassOpticRange(0.0, 1.0);
}

/// Optical properties configured for a specific glass component target.
@immutable
class GlassComponentOptics {
  const GlassComponentOptics({
    required this.finish,
    required this.blur,
    required this.backgroundOpacity,
    required this.refractionLevel,
    required this.specularOpacity,
  });

  final AppGlassFinish finish;
  final double blur;
  final double backgroundOpacity;
  final double refractionLevel;
  final double specularOpacity;

  GlassComponentOptics copyWith({
    AppGlassFinish? finish,
    double? blur,
    double? backgroundOpacity,
    double? refractionLevel,
    double? specularOpacity,
  }) {
    return GlassComponentOptics(
      finish: finish ?? this.finish,
      blur: blur ?? this.blur,
      backgroundOpacity: backgroundOpacity ?? this.backgroundOpacity,
      refractionLevel: refractionLevel ?? this.refractionLevel,
      specularOpacity: specularOpacity ?? this.specularOpacity,
    );
  }

  static GlassComponentOptics defaultFor(GlassComponentTarget target) {
    return switch (target) {
      GlassComponentTarget.islandBar => const GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 14.0,
        backgroundOpacity: 0.16,
        refractionLevel: 1.0,
        specularOpacity: 0.45,
      ),
      GlassComponentTarget.fab => const GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 14.0,
        backgroundOpacity: 0.16,
        refractionLevel: 1.0,
        specularOpacity: 0.55,
      ),
      // Regular, with a denser tint so menu text stays legible over content.
      GlassComponentTarget.dropdownMenu => const GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 14.0,
        backgroundOpacity: 0.75,
        refractionLevel: 1.0,
        specularOpacity: 0.45,
      ),
      GlassComponentTarget.toolbars => const GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 14.0,
        backgroundOpacity: 0.16,
        refractionLevel: 1.0,
        specularOpacity: 0.45,
      ),
      GlassComponentTarget.general => const GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 14.0,
        backgroundOpacity: 0.16,
        refractionLevel: 1.0,
        specularOpacity: 0.45,
      ),
    };
  }

  Map<String, dynamic> toJson() => {
    'finish': finish.name,
    'blur': blur,
    'backgroundOpacity': backgroundOpacity,
    'refractionLevel': refractionLevel,
    'specularOpacity': specularOpacity,
  };

  factory GlassComponentOptics.fromJson(
    Map<String, dynamic>? json, {
    required GlassComponentOptics fallback,
  }) {
    if (json == null) return fallback;
    final rawFinish = json['finish'];
    return GlassComponentOptics(
      finish: AppGlassFinish.fromString(
        rawFinish is String ? rawFinish : null,
        fallback: fallback.finish,
      ),
      blur: GlassOpticRanges.blur.parse(json['blur'], fallback.blur),
      backgroundOpacity: GlassOpticRanges.backgroundOpacity.parse(
        json['backgroundOpacity'],
        fallback.backgroundOpacity,
      ),
      refractionLevel: GlassOpticRanges.refractionLevel.parse(
        json['refractionLevel'],
        fallback.refractionLevel,
      ),
      specularOpacity: GlassOpticRanges.specularOpacity.parse(
        json['specularOpacity'],
        fallback.specularOpacity,
      ),
    );
  }

  /// Copy with every optic finite and inside its [GlassOpticRanges] bound.
  GlassComponentOptics clamped() {
    final defaults = GlassComponentOptics.defaultFor(
      GlassComponentTarget.general,
    );
    return GlassComponentOptics(
      finish: finish,
      blur: GlassOpticRanges.blur.sanitize(blur, defaults.blur),
      backgroundOpacity: GlassOpticRanges.backgroundOpacity.sanitize(
        backgroundOpacity,
        defaults.backgroundOpacity,
      ),
      refractionLevel: GlassOpticRanges.refractionLevel.sanitize(
        refractionLevel,
        defaults.refractionLevel,
      ),
      specularOpacity: GlassOpticRanges.specularOpacity.sanitize(
        specularOpacity,
        defaults.specularOpacity,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GlassComponentOptics &&
          runtimeType == other.runtimeType &&
          finish == other.finish &&
          blur == other.blur &&
          backgroundOpacity == other.backgroundOpacity &&
          refractionLevel == other.refractionLevel &&
          specularOpacity == other.specularOpacity;

  @override
  int get hashCode => Object.hash(
    finish,
    blur,
    backgroundOpacity,
    refractionLevel,
    specularOpacity,
  );
}

enum GlassIntensity {
  light,
  medium,
  heavy;

  static GlassIntensity fromString(
    String? value, {
    GlassIntensity fallback = GlassIntensity.medium,
  }) {
    if (value == null) return fallback;
    return switch (value.toLowerCase()) {
      'light' => GlassIntensity.light,
      'heavy' => GlassIntensity.heavy,
      'medium' => GlassIntensity.medium,
      _ => fallback,
    };
  }

  double get blur => switch (this) {
    GlassIntensity.light => 4.0,
    GlassIntensity.medium => 9.0,
    GlassIntensity.heavy => 16.0,
  };

  double get backgroundOpacity => switch (this) {
    GlassIntensity.light => 0.08,
    GlassIntensity.medium => 0.15,
    GlassIntensity.heavy => 0.28,
  };

  double get refractionLevel => switch (this) {
    GlassIntensity.light => 0.5,
    GlassIntensity.medium => 1.0,
    GlassIntensity.heavy => 1.0,
  };

  double get interactionStrength => switch (this) {
    GlassIntensity.light => 0.20,
    GlassIntensity.medium => 0.35,
    GlassIntensity.heavy => 0.50,
  };

  double get specularOpacity => switch (this) {
    GlassIntensity.light => 0.60,
    GlassIntensity.medium => 1.0,
    GlassIntensity.heavy => 1.0,
  };

  double get specularSaturation => switch (this) {
    GlassIntensity.light => 1.2,
    GlassIntensity.medium => 2.0,
    GlassIntensity.heavy => 2.0,
  };
}

@immutable
class LedgerPreferences {
  const LedgerPreferences({
    this.baseCurrency = kDefaultCurrency,
    this.displayCurrency = kDefaultCurrency,
    this.enabledCurrencies = const [kDefaultCurrency],
    this.locale = kDefaultLocale,
    this.startDayOfMonth = 1,
    this.homeWidgetOrder = kRnDefaultHomeWidgetOrder,
    this.homeWidgetHidden = const [],
    this.homeWidgetSizes = const {},
    this.homeWidgetFilters = const {},
    this.futureGenerationRules,
    this.glassFinish = AppGlassFinish.regular,
    this.glassIntensity = GlassIntensity.medium,
    this.glassSpecularOpacity = 0.45,
    this.glassSpecularSaturation = 2.0,
    this.glassRefractionLevel = 1.0,
    this.glassBlurLevel = 14.0,
    this.glassProgressiveBlurStrength = 0.0,
    this.glassBackgroundOpacity = 0.16,
    this.glassInteractionStrength = 0.35,
    this.glassComponentOptics = const {},
    this.notificationInboxEnabled = true,
    this.deviceNotificationsEnabled = false,
    this.channelScheduledEnabled = true,
    this.readNotificationIds = const [],
    this.dismissedNotificationIds = const [],
    this.privacyModeEnabled = false,
    this.forecastEmergencyCashMinor = 100000,
    this.forecastExtraAllocationPercent = 0.5,
    this.loanPriorityIds = const [],
    this.loanPayoffDelayDays = 0,
    this.smsCaptureEnabled = true,
    this.smsTriggerWords = kDefaultSmsTriggerWords,
    this.smsIgnoreWords = kDefaultSmsIgnoreWords,
    this.smsBlockPatterns = const [],
    this.notificationCaptureEnabled = true,
    this.notificationTriggerWords = kDefaultSmsTriggerWords,
    this.notificationIgnoreWords = kDefaultSmsIgnoreWords,
    this.notificationTargetPackages = kDefaultNotificationPackages,
    this.merchantCategoryRules = const {},
    this.hideSkippedInHistory = false,
    this.showExcludedAccounts = true,
    this.showArchivedAccounts = false,
    this.automationRules = const [],
    this.savedTags = const [],
  });

  final String baseCurrency;
  final String displayCurrency;
  final List<String> enabledCurrencies;
  final String locale;
  final int startDayOfMonth;
  final List<String> homeWidgetOrder;
  final List<String> homeWidgetHidden;
  final Map<String, String> homeWidgetSizes;
  final Map<String, String> homeWidgetFilters;
  final List<FutureGenerationRule>? futureGenerationRules;
  final AppGlassFinish glassFinish;

  /// Internal calibration constant retained for persisted schema compatibility.
  final GlassIntensity glassIntensity;
  final double glassSpecularOpacity;

  /// Internal calibration constant retained for persisted schema compatibility.
  final double glassSpecularSaturation;
  final double glassRefractionLevel;
  final double glassBlurLevel;

  /// Internal calibration constant retained for persisted schema compatibility.
  final double glassProgressiveBlurStrength;
  final double glassBackgroundOpacity;

  /// Internal calibration constant retained for persisted schema compatibility.
  final double glassInteractionStrength;
  final Map<String, GlassComponentOptics> glassComponentOptics;
  final bool notificationInboxEnabled;
  final bool deviceNotificationsEnabled;
  final bool channelScheduledEnabled;
  final List<String> readNotificationIds;
  final List<String> dismissedNotificationIds;
  final bool privacyModeEnabled;
  final int forecastEmergencyCashMinor;
  final double forecastExtraAllocationPercent;
  final List<String> loanPriorityIds;
  final int loanPayoffDelayDays;
  final bool smsCaptureEnabled;
  final List<String> smsTriggerWords;
  final List<String> smsIgnoreWords;
  final List<String> smsBlockPatterns;
  final bool notificationCaptureEnabled;
  final List<String> notificationTriggerWords;
  final List<String> notificationIgnoreWords;
  final List<String> notificationTargetPackages;
  final Map<String, String> merchantCategoryRules;
  final bool hideSkippedInHistory;
  final bool showExcludedAccounts;
  final bool showArchivedAccounts;

  /// Workflows: keyword automations applied to new records.
  final List<AutomationRule> automationRules;

  /// Standalone and user-managed tags persisted independently of transactions.
  final List<String> savedTags;

  /// Retrieves the active optical configuration for a specific target component.
  GlassComponentOptics opticsFor(GlassComponentTarget target) {
    final custom = glassComponentOptics[target.name];
    if (custom != null) return custom;
    if (target == GlassComponentTarget.general) {
      return GlassComponentOptics(
        finish: glassFinish,
        blur: glassBlurLevel,
        backgroundOpacity: glassBackgroundOpacity,
        refractionLevel: glassRefractionLevel,
        specularOpacity: glassSpecularOpacity,
      );
    }
    return GlassComponentOptics.defaultFor(target);
  }

  /// Updates optical properties for a specific target component.
  LedgerPreferences withComponentOptics(
    GlassComponentTarget target, {
    AppGlassFinish? finish,
    double? blur,
    double? backgroundOpacity,
    double? refractionLevel,
    double? specularOpacity,
  }) {
    final current = opticsFor(target);
    final updated = current.copyWith(
      finish: finish,
      blur: blur,
      backgroundOpacity: backgroundOpacity,
      refractionLevel: refractionLevel,
      specularOpacity: specularOpacity,
    );
    final newMap = Map<String, GlassComponentOptics>.from(glassComponentOptics);
    newMap[target.name] = updated;

    if (target == GlassComponentTarget.general) {
      return copyWith(
        glassComponentOptics: newMap,
        glassFinish: updated.finish,
        glassBlurLevel: updated.blur,
        glassBackgroundOpacity: updated.backgroundOpacity,
        glassRefractionLevel: updated.refractionLevel,
        glassSpecularOpacity: updated.specularOpacity,
      );
    }
    return copyWith(glassComponentOptics: newMap);
  }

  /// Resets a target component's optical properties back to factory defaults.
  LedgerPreferences resetComponentOptics(GlassComponentTarget target) {
    final defaultOptics = GlassComponentOptics.defaultFor(target);
    final newMap = Map<String, GlassComponentOptics>.from(glassComponentOptics);
    newMap[target.name] = defaultOptics;
    if (target == GlassComponentTarget.general) {
      return copyWith(
        glassComponentOptics: newMap,
        glassFinish: defaultOptics.finish,
        glassIntensity: GlassIntensity.medium,
        glassBlurLevel: defaultOptics.blur,
        glassProgressiveBlurStrength:
            const LedgerPreferences().glassProgressiveBlurStrength,
        glassBackgroundOpacity: defaultOptics.backgroundOpacity,
        glassRefractionLevel: defaultOptics.refractionLevel,
        glassSpecularOpacity: defaultOptics.specularOpacity,
        glassSpecularSaturation:
            const LedgerPreferences().glassSpecularSaturation,
        glassInteractionStrength:
            const LedgerPreferences().glassInteractionStrength,
      );
    }
    return copyWith(glassComponentOptics: newMap);
  }

  LedgerPreferences withGlassFinish(AppGlassFinish finish) {
    return withComponentOptics(
      GlassComponentTarget.general,
      finish: finish,
      blur: finish.defaultBlur,
      backgroundOpacity: finish.defaultBackgroundOpacity,
      refractionLevel: finish.defaultRefractionLevel,
      specularOpacity: finish.defaultSpecularOpacity,
    );
  }

  LedgerPreferences withGlassCustomOptics({
    double? blur,
    double? backgroundOpacity,
    double? refractionLevel,
    double? specularOpacity,
  }) {
    return withComponentOptics(
      GlassComponentTarget.general,
      blur: blur,
      backgroundOpacity: backgroundOpacity,
      refractionLevel: refractionLevel,
      specularOpacity: specularOpacity,
    );
  }

  LedgerPreferences withGlassIntensity(GlassIntensity intensity) {
    return copyWith(
      glassIntensity: intensity,
      glassBlurLevel: intensity.blur,
      glassBackgroundOpacity: intensity.backgroundOpacity,
      glassRefractionLevel: intensity.refractionLevel,
      glassInteractionStrength: intensity.interactionStrength,
      glassSpecularOpacity: intensity.specularOpacity,
      glassSpecularSaturation: intensity.specularSaturation,
    );
  }

  LedgerPreferences copyWith({
    String? baseCurrency,
    String? displayCurrency,
    List<String>? enabledCurrencies,
    String? locale,
    int? startDayOfMonth,
    List<String>? homeWidgetOrder,
    List<String>? homeWidgetHidden,
    Map<String, String>? homeWidgetSizes,
    Map<String, String>? homeWidgetFilters,
    List<FutureGenerationRule>? futureGenerationRules,
    AppGlassFinish? glassFinish,
    GlassIntensity? glassIntensity,
    double? glassSpecularOpacity,
    double? glassSpecularSaturation,
    double? glassRefractionLevel,
    double? glassBlurLevel,
    double? glassProgressiveBlurStrength,
    double? glassBackgroundOpacity,
    double? glassInteractionStrength,
    Map<String, GlassComponentOptics>? glassComponentOptics,
    bool? notificationInboxEnabled,
    bool? deviceNotificationsEnabled,
    bool? channelScheduledEnabled,
    List<String>? readNotificationIds,
    List<String>? dismissedNotificationIds,
    bool? privacyModeEnabled,
    int? forecastEmergencyCashMinor,
    double? forecastExtraAllocationPercent,
    List<String>? loanPriorityIds,
    int? loanPayoffDelayDays,
    bool? smsCaptureEnabled,
    List<String>? smsTriggerWords,
    List<String>? smsIgnoreWords,
    List<String>? smsBlockPatterns,
    bool? notificationCaptureEnabled,
    List<String>? notificationTriggerWords,
    List<String>? notificationIgnoreWords,
    List<String>? notificationTargetPackages,
    Map<String, String>? merchantCategoryRules,
    bool? hideSkippedInHistory,
    bool? showExcludedAccounts,
    bool? showArchivedAccounts,
    List<AutomationRule>? automationRules,
    List<String>? savedTags,
  }) {
    return LedgerPreferences(
      baseCurrency: baseCurrency ?? this.baseCurrency,
      displayCurrency: displayCurrency ?? this.displayCurrency,
      enabledCurrencies: enabledCurrencies ?? this.enabledCurrencies,
      locale: locale ?? this.locale,
      startDayOfMonth: startDayOfMonth ?? this.startDayOfMonth,
      homeWidgetOrder: homeWidgetOrder ?? this.homeWidgetOrder,
      homeWidgetHidden: homeWidgetHidden ?? this.homeWidgetHidden,
      homeWidgetSizes: homeWidgetSizes ?? this.homeWidgetSizes,
      homeWidgetFilters: homeWidgetFilters ?? this.homeWidgetFilters,
      futureGenerationRules:
          futureGenerationRules ?? this.futureGenerationRules,
      glassFinish: glassFinish ?? this.glassFinish,
      glassIntensity: glassIntensity ?? this.glassIntensity,
      glassSpecularOpacity: glassSpecularOpacity ?? this.glassSpecularOpacity,
      glassSpecularSaturation:
          glassSpecularSaturation ?? this.glassSpecularSaturation,
      glassRefractionLevel: glassRefractionLevel ?? this.glassRefractionLevel,
      glassBlurLevel: glassBlurLevel ?? this.glassBlurLevel,
      glassProgressiveBlurStrength:
          glassProgressiveBlurStrength ?? this.glassProgressiveBlurStrength,
      glassBackgroundOpacity:
          glassBackgroundOpacity ?? this.glassBackgroundOpacity,
      glassInteractionStrength:
          glassInteractionStrength ?? this.glassInteractionStrength,
      glassComponentOptics: glassComponentOptics ?? this.glassComponentOptics,
      notificationInboxEnabled:
          notificationInboxEnabled ?? this.notificationInboxEnabled,
      deviceNotificationsEnabled:
          deviceNotificationsEnabled ?? this.deviceNotificationsEnabled,
      channelScheduledEnabled:
          channelScheduledEnabled ?? this.channelScheduledEnabled,
      readNotificationIds: readNotificationIds ?? this.readNotificationIds,
      dismissedNotificationIds:
          dismissedNotificationIds ?? this.dismissedNotificationIds,
      privacyModeEnabled: privacyModeEnabled ?? this.privacyModeEnabled,
      forecastEmergencyCashMinor:
          forecastEmergencyCashMinor ?? this.forecastEmergencyCashMinor,
      forecastExtraAllocationPercent:
          forecastExtraAllocationPercent ?? this.forecastExtraAllocationPercent,
      loanPriorityIds: loanPriorityIds ?? this.loanPriorityIds,
      loanPayoffDelayDays: loanPayoffDelayDays ?? this.loanPayoffDelayDays,
      smsCaptureEnabled: smsCaptureEnabled ?? this.smsCaptureEnabled,
      smsTriggerWords: smsTriggerWords ?? this.smsTriggerWords,
      smsIgnoreWords: smsIgnoreWords ?? this.smsIgnoreWords,
      smsBlockPatterns: smsBlockPatterns ?? this.smsBlockPatterns,
      notificationCaptureEnabled:
          notificationCaptureEnabled ?? this.notificationCaptureEnabled,
      notificationTriggerWords:
          notificationTriggerWords ?? this.notificationTriggerWords,
      notificationIgnoreWords:
          notificationIgnoreWords ?? this.notificationIgnoreWords,
      notificationTargetPackages:
          notificationTargetPackages ?? this.notificationTargetPackages,
      merchantCategoryRules:
          merchantCategoryRules ?? this.merchantCategoryRules,
      hideSkippedInHistory: hideSkippedInHistory ?? this.hideSkippedInHistory,
      showExcludedAccounts: showExcludedAccounts ?? this.showExcludedAccounts,
      showArchivedAccounts: showArchivedAccounts ?? this.showArchivedAccounts,
      automationRules: automationRules ?? this.automationRules,
      savedTags: savedTags ?? this.savedTags,
    );
  }
}

@immutable
class AccountLoanDetails {
  const AccountLoanDetails({
    this.loanKind,
    this.principal,
    this.repaymentAmount,
    this.interestRatePercent,
    this.repaymentCount,
    this.repaymentStartsOn,
    this.repaymentSourceAccountId,
    this.recurrenceFrequency = 'monthly',
    this.recurrenceInterval = 1,
    this.recurrenceDaysOfWeek,
    this.recurrenceDaysOfMonth,
    this.recurrenceEndDate,
    this.recurrenceLimit,
    this.hideInterestInLedger = true,
  });

  final String? loanKind;
  final Money? principal;
  final Money? repaymentAmount;
  final double? interestRatePercent;
  final int? repaymentCount;
  final DateTime? repaymentStartsOn;
  final String? repaymentSourceAccountId;
  final String recurrenceFrequency;
  final int recurrenceInterval;
  final List<int>? recurrenceDaysOfWeek;
  final List<int>? recurrenceDaysOfMonth;
  final DateTime? recurrenceEndDate;
  final int? recurrenceLimit;
  final bool hideInterestInLedger;

  AccountLoanDetails copyWith({
    String? loanKind,
    Money? principal,
    Money? repaymentAmount,
    double? interestRatePercent,
    int? repaymentCount,
    DateTime? repaymentStartsOn,
    String? repaymentSourceAccountId,
    String? recurrenceFrequency,
    int? recurrenceInterval,
    List<int>? recurrenceDaysOfWeek,
    List<int>? recurrenceDaysOfMonth,
    DateTime? recurrenceEndDate,
    int? recurrenceLimit,
    bool? hideInterestInLedger,
    bool clearRepaymentSourceAccountId = false,
    bool clearRecurrenceDaysOfWeek = false,
    bool clearRecurrenceDaysOfMonth = false,
    bool clearRecurrenceEndDate = false,
    bool clearRecurrenceLimit = false,
  }) {
    return AccountLoanDetails(
      loanKind: loanKind ?? this.loanKind,
      principal: principal ?? this.principal,
      repaymentAmount: repaymentAmount ?? this.repaymentAmount,
      interestRatePercent: interestRatePercent ?? this.interestRatePercent,
      repaymentCount: repaymentCount ?? this.repaymentCount,
      repaymentStartsOn: repaymentStartsOn ?? this.repaymentStartsOn,
      repaymentSourceAccountId: clearRepaymentSourceAccountId
          ? null
          : (repaymentSourceAccountId ?? this.repaymentSourceAccountId),
      recurrenceFrequency: recurrenceFrequency ?? this.recurrenceFrequency,
      recurrenceInterval: recurrenceInterval ?? this.recurrenceInterval,
      recurrenceDaysOfWeek: clearRecurrenceDaysOfWeek
          ? null
          : (recurrenceDaysOfWeek ?? this.recurrenceDaysOfWeek),
      recurrenceDaysOfMonth: clearRecurrenceDaysOfMonth
          ? null
          : (recurrenceDaysOfMonth ?? this.recurrenceDaysOfMonth),
      recurrenceEndDate: clearRecurrenceEndDate
          ? null
          : (recurrenceEndDate ?? this.recurrenceEndDate),
      recurrenceLimit: clearRecurrenceLimit
          ? null
          : (recurrenceLimit ?? this.recurrenceLimit),
      hideInterestInLedger: hideInterestInLedger ?? this.hideInterestInLedger,
    );
  }
}

@immutable
class Account {
  const Account({
    required this.id,
    required this.name,
    required this.type,
    required this.currency,
    required this.openingBalance,
    this.openingBalances = const [],
    this.color,
    this.institution,
    this.groupName,
    this.cardLast4,
    this.accountLast4,
    this.loanDetails,
    this.encryptedDetails,
    this.includeInTotals = true,
    this.includeInReports = true,
    this.includeInNetWorth = true,
    this.showOnHome = true,
    this.isArchived = false,
    this.isDeleted = false,
    this.sortOrder = 0,
    this.creditLimit,
    this.statementDay,
    this.dueDay,
    this.notifyDaysBeforeDue,
    this.lastPaidBillMonth,
    this.reconciledAt = const {},
    this.extraFields = const {},
  });

  final String id;
  final String name;
  final String type;
  final String currency;
  final Money openingBalance;
  final List<Money> openingBalances;

  /// When the user last confirmed the real balance, keyed by upper-case
  /// currency code so each cash pocket keeps its own date.
  final Map<String, DateTime> reconciledAt;

  /// JSON fields this app version does not know (for example written by the
  /// web companion or a newer app). They are kept so saving never drops them.
  final Map<String, Object?> extraFields;
  final Color? color;
  final String? institution;
  final String? groupName;
  final String? cardLast4;
  final String? accountLast4;
  final AccountLoanDetails? loanDetails;
  final Map<String, String>? encryptedDetails;
  final bool includeInTotals;
  final bool includeInReports;
  final bool includeInNetWorth;
  final bool showOnHome;
  final bool isArchived;
  final bool isDeleted;
  final int sortOrder;
  final Money? creditLimit;
  final int? statementDay;
  final int? dueDay;
  final int? notifyDaysBeforeDue;
  final String? lastPaidBillMonth;

  // Archived and deleted accounts are left out of totals and net worth;
  // archived account history remains in reports unless opted out.
  bool get countsInTotals => !isArchived && !isDeleted && includeInTotals;
  bool get countsInReports => !isDeleted && includeInReports;
  bool get countsInNetWorth => !isArchived && !isDeleted && includeInNetWorth;

  List<Money> get effectiveOpeningBalances {
    if (openingBalances.isNotEmpty) return openingBalances;
    if (openingBalance.amountMinor != 0) return [openingBalance];
    return const [];
  }

  /// Latest reconciliation across all currencies, or `null` if never done.
  DateTime? get lastReconciledAt {
    DateTime? latest;
    for (final value in reconciledAt.values) {
      if (latest == null || value.isAfter(latest)) latest = value;
    }
    return latest;
  }

  String? get displayLast4 => cardLast4 ?? accountLast4;

  String? get displayLast4Label {
    if (displayLast4 == null) return null;
    if (type == 'card' || type == 'credit_card') return 'Card ending in';
    return 'Account ending in';
  }

  Account copyWith({
    String? id,
    String? name,
    String? type,
    String? currency,
    Money? openingBalance,
    List<Money>? openingBalances,
    Color? color,
    String? institution,
    String? groupName,
    String? cardLast4,
    String? accountLast4,
    AccountLoanDetails? loanDetails,
    Map<String, String>? encryptedDetails,
    bool? includeInTotals,
    bool? includeInReports,
    bool? includeInNetWorth,
    bool? showOnHome,
    bool? isArchived,
    bool? isDeleted,
    int? sortOrder,
    Money? creditLimit,
    int? statementDay,
    int? dueDay,
    int? notifyDaysBeforeDue,
    String? lastPaidBillMonth,
    bool clearLastPaidBillMonth = false,
    Map<String, DateTime>? reconciledAt,
    Map<String, Object?>? extraFields,
  }) {
    return Account(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      currency: currency ?? this.currency,
      openingBalance: openingBalance ?? this.openingBalance,
      openingBalances: openingBalances ?? this.openingBalances,
      color: color ?? this.color,
      institution: institution ?? this.institution,
      groupName: groupName ?? this.groupName,
      cardLast4: cardLast4 ?? this.cardLast4,
      accountLast4: accountLast4 ?? this.accountLast4,
      loanDetails: loanDetails ?? this.loanDetails,
      encryptedDetails: encryptedDetails ?? this.encryptedDetails,
      includeInTotals: includeInTotals ?? this.includeInTotals,
      includeInReports: includeInReports ?? this.includeInReports,
      includeInNetWorth: includeInNetWorth ?? this.includeInNetWorth,
      showOnHome: showOnHome ?? this.showOnHome,
      isArchived: isArchived ?? this.isArchived,
      isDeleted: isDeleted ?? this.isDeleted,
      sortOrder: sortOrder ?? this.sortOrder,
      creditLimit: creditLimit ?? this.creditLimit,
      statementDay: statementDay ?? this.statementDay,
      dueDay: dueDay ?? this.dueDay,
      notifyDaysBeforeDue: notifyDaysBeforeDue ?? this.notifyDaysBeforeDue,
      lastPaidBillMonth: clearLastPaidBillMonth
          ? null
          : (lastPaidBillMonth ?? this.lastPaidBillMonth),
      reconciledAt: reconciledAt ?? this.reconciledAt,
      extraFields: extraFields ?? this.extraFields,
    );
  }
}

@immutable
class Category {
  const Category({
    required this.id,
    required this.name,
    required this.kind,
    this.color,
    this.parentId,
    this.isArchived = false,
    this.sortOrder = 0,
  });

  final String id;
  final String name;
  final String kind;
  final Color? color;
  final String? parentId;
  final bool isArchived;
  final int sortOrder;

  Category copyWith({
    String? id,
    String? name,
    String? kind,
    Color? color,
    String? parentId,
    bool? isArchived,
    int? sortOrder,
  }) {
    return Category(
      id: id ?? this.id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      color: color ?? this.color,
      parentId: parentId ?? this.parentId,
      isArchived: isArchived ?? this.isArchived,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

@immutable
class TransactionAttachment {
  const TransactionAttachment({
    required this.id,
    required this.source,
    required this.name,
    required this.uri,
    this.mimeType,
  });

  final String id;
  final String source;
  final String name;
  final String uri;
  final String? mimeType;

  TransactionAttachment copyWith({
    String? id,
    String? source,
    String? name,
    String? uri,
    String? mimeType,
  }) {
    return TransactionAttachment(
      id: id ?? this.id,
      source: source ?? this.source,
      name: name ?? this.name,
      uri: uri ?? this.uri,
      mimeType: mimeType ?? this.mimeType,
    );
  }
}

@immutable
class TransactionRecord {
  const TransactionRecord({
    required this.id,
    required this.type,
    required this.status,
    required this.source,
    required this.accountId,
    required this.amount,
    required this.baseAmount,
    required this.occurredAt,
    this.counterAccountId,
    this.counterAmount,
    this.originalAmount,
    this.fxRate,
    this.originalFxRate,
    this.categoryId,
    this.locationLabel,
    this.paymentMethod,
    this.name,
    this.notes,
    this.importBatchId,
    this.recurrenceFrequency,
    this.recurrenceInterval = 1,
    this.recurrenceDaysOfWeek,
    this.recurrenceDaysOfMonth,
    this.recurrenceEndDate,
    this.recurrenceLimit,
    this.attachments = const [],
    this.tags = const [],
    this.isReimbursable = false,
    this.isTaxDeductible = false,
    this.isExcludedFromReports = false,
    this.sourceConfidence,
    this.externalRef,
    this.originalTransactionId,
    this.postMode,
    this.splits = const [],
  });

  final String id;
  final String type;
  final String status;
  final String source;
  final String accountId;
  final String? counterAccountId;
  final Money amount;
  final Money baseAmount;
  final Money? counterAmount;
  final Money? originalAmount;
  final double? fxRate;
  final double? originalFxRate;
  final String? categoryId;
  final DateTime occurredAt;
  final String? locationLabel;
  final String? paymentMethod;
  final String? name;
  final String? notes;
  final String? importBatchId;
  final String? recurrenceFrequency;
  final int recurrenceInterval;
  final List<int>? recurrenceDaysOfWeek;
  final List<int>? recurrenceDaysOfMonth;
  final DateTime? recurrenceEndDate;
  final int? recurrenceLimit;
  final List<TransactionAttachment> attachments;
  final List<String> tags;
  final bool isReimbursable;
  final bool isTaxDeductible;
  final bool isExcludedFromReports;
  final double? sourceConfidence;
  final String? externalRef;
  final String? originalTransactionId;
  final String? postMode;

  /// Category lines of a split record (2+ lines summing to [amount]); empty
  /// for a normal record. Balances use [amount]; reports use the lines.
  final List<TransactionSplit> splits;

  TransactionRecord copyWith({
    String? id,
    String? type,
    String? status,
    String? source,
    String? accountId,
    String? counterAccountId,
    Money? amount,
    Money? baseAmount,
    Money? counterAmount,
    Money? originalAmount,
    double? fxRate,
    double? originalFxRate,
    String? categoryId,
    DateTime? occurredAt,
    String? locationLabel,
    String? paymentMethod,
    String? name,
    String? notes,
    String? importBatchId,
    String? recurrenceFrequency,
    int? recurrenceInterval,
    List<int>? recurrenceDaysOfWeek,
    List<int>? recurrenceDaysOfMonth,
    DateTime? recurrenceEndDate,
    int? recurrenceLimit,
    List<TransactionAttachment>? attachments,
    List<String>? tags,
    bool? isReimbursable,
    bool? isTaxDeductible,
    bool? isExcludedFromReports,
    double? sourceConfidence,
    String? externalRef,
    String? originalTransactionId,
    String? postMode,
    List<TransactionSplit>? splits,
  }) {
    return TransactionRecord(
      id: id ?? this.id,
      type: type ?? this.type,
      status: status ?? this.status,
      source: source ?? this.source,
      accountId: accountId ?? this.accountId,
      counterAccountId: counterAccountId ?? this.counterAccountId,
      amount: amount ?? this.amount,
      baseAmount: baseAmount ?? this.baseAmount,
      counterAmount: counterAmount ?? this.counterAmount,
      originalAmount: originalAmount ?? this.originalAmount,
      fxRate: fxRate ?? this.fxRate,
      originalFxRate: originalFxRate ?? this.originalFxRate,
      categoryId: categoryId ?? this.categoryId,
      occurredAt: occurredAt ?? this.occurredAt,
      locationLabel: locationLabel ?? this.locationLabel,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      name: name ?? this.name,
      notes: notes ?? this.notes,
      importBatchId: importBatchId ?? this.importBatchId,
      recurrenceFrequency: recurrenceFrequency ?? this.recurrenceFrequency,
      recurrenceInterval: recurrenceInterval ?? this.recurrenceInterval,
      recurrenceDaysOfWeek: recurrenceDaysOfWeek ?? this.recurrenceDaysOfWeek,
      recurrenceDaysOfMonth:
          recurrenceDaysOfMonth ?? this.recurrenceDaysOfMonth,
      recurrenceEndDate: recurrenceEndDate ?? this.recurrenceEndDate,
      recurrenceLimit: recurrenceLimit ?? this.recurrenceLimit,
      attachments: attachments ?? this.attachments,
      tags: tags ?? this.tags,
      isReimbursable: isReimbursable ?? this.isReimbursable,
      isTaxDeductible: isTaxDeductible ?? this.isTaxDeductible,
      isExcludedFromReports:
          isExcludedFromReports ?? this.isExcludedFromReports,
      sourceConfidence: sourceConfidence ?? this.sourceConfidence,
      externalRef: externalRef ?? this.externalRef,
      originalTransactionId:
          originalTransactionId ?? this.originalTransactionId,
      postMode: postMode ?? this.postMode,
      splits: splits ?? this.splits,
    );
  }
}

@immutable
class ExchangeRateRecord {
  const ExchangeRateRecord({
    required this.base,
    required this.quote,
    required this.rate,
    required this.asOfDate,
    this.updatedAt,
    this.provider,
    this.source,
  });

  final String base;
  final String quote;
  final double rate;
  final DateTime asOfDate;
  final DateTime? updatedAt;
  final String? provider;
  final String? source;

  ExchangeRateRecord copyWith({
    String? base,
    String? quote,
    double? rate,
    DateTime? asOfDate,
    DateTime? updatedAt,
    String? provider,
    String? source,
  }) {
    return ExchangeRateRecord(
      base: base ?? this.base,
      quote: quote ?? this.quote,
      rate: rate ?? this.rate,
      asOfDate: asOfDate ?? this.asOfDate,
      updatedAt: updatedAt ?? this.updatedAt,
      provider: provider ?? this.provider,
      source: source ?? this.source,
    );
  }
}

@immutable
class CaptureCandidate {
  const CaptureCandidate({
    required this.id,
    required this.source,
    required this.status,
    required this.createdAt,
    this.rawText,
    this.parsedAmount,
    this.merchant,
    this.transactionType,
    this.suggestedAccountId,
    this.suggestedCounterAccountId,
    this.pairedCandidateId,
    this.suggestedCategoryId,
    this.suggestedCategoryConfidence,
    this.suggestedCategoryReason,
    this.possibleDuplicateOfId,
    this.possibleDuplicateOfType,
  });

  final String id;
  final String source;
  final String status;
  final DateTime createdAt;
  final String? rawText;
  final Money? parsedAmount;
  final String? merchant;
  final String? transactionType;
  final String? suggestedAccountId;
  final String? suggestedCounterAccountId;
  final String? pairedCandidateId;
  final String? suggestedCategoryId;
  final double? suggestedCategoryConfidence;
  final String? suggestedCategoryReason;

  /// A capture or posted transaction this one looks like, without the strong
  /// evidence (same reference, same message, SMS + notification pair) needed
  /// to drop it. Review shows it as a possible duplicate for the user to decide.
  final String? possibleDuplicateOfId;

  /// Either `'candidate'` or `'transaction'`.
  final String? possibleDuplicateOfType;

  CaptureCandidate copyWith({
    String? id,
    String? source,
    String? status,
    DateTime? createdAt,
    String? rawText,
    Money? parsedAmount,
    String? merchant,
    String? transactionType,
    String? suggestedAccountId,
    String? suggestedCounterAccountId,
    String? pairedCandidateId,
    String? suggestedCategoryId,
    double? suggestedCategoryConfidence,
    String? suggestedCategoryReason,
    String? possibleDuplicateOfId,
    String? possibleDuplicateOfType,
  }) {
    return CaptureCandidate(
      id: id ?? this.id,
      source: source ?? this.source,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      rawText: rawText ?? this.rawText,
      parsedAmount: parsedAmount ?? this.parsedAmount,
      merchant: merchant ?? this.merchant,
      transactionType: transactionType ?? this.transactionType,
      suggestedAccountId: suggestedAccountId ?? this.suggestedAccountId,
      suggestedCounterAccountId:
          suggestedCounterAccountId ?? this.suggestedCounterAccountId,
      pairedCandidateId: pairedCandidateId ?? this.pairedCandidateId,
      suggestedCategoryId: suggestedCategoryId ?? this.suggestedCategoryId,
      suggestedCategoryConfidence:
          suggestedCategoryConfidence ?? this.suggestedCategoryConfidence,
      suggestedCategoryReason:
          suggestedCategoryReason ?? this.suggestedCategoryReason,
      possibleDuplicateOfId:
          possibleDuplicateOfId ?? this.possibleDuplicateOfId,
      possibleDuplicateOfType:
          possibleDuplicateOfType ?? this.possibleDuplicateOfType,
    );
  }
}

@immutable
class ImportBatch {
  const ImportBatch({
    required this.id,
    required this.source,
    required this.status,
    required this.createdAt,
    required this.rowCount,
    required this.importedCount,
    required this.duplicateCount,
  });

  final String id;
  final String source;
  final String status;
  final DateTime createdAt;
  final int rowCount;
  final int importedCount;
  final int duplicateCount;

  ImportBatch copyWith({
    String? id,
    String? source,
    String? status,
    DateTime? createdAt,
    int? rowCount,
    int? importedCount,
    int? duplicateCount,
  }) {
    return ImportBatch(
      id: id ?? this.id,
      source: source ?? this.source,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      rowCount: rowCount ?? this.rowCount,
      importedCount: importedCount ?? this.importedCount,
      duplicateCount: duplicateCount ?? this.duplicateCount,
    );
  }
}

@immutable
class LedgerState {
  const LedgerState({
    required this.version,
    required this.userId,
    required this.preferences,
    required this.accounts,
    required this.categories,
    required this.transactions,
    required this.captureCandidates,
    this.importBatches = const [],
    this.exchangeRates = const [],
    this.budgets = const [],
    this.goals = const [],
    this.localRevision = 0,
    this.ingressReceipts = const {},
    this.hasAuthoritativeEmptyWallet = false,
    this.unknownFields = LedgerUnknownFields.none,
  });

  final int version;
  final String userId;
  final LedgerPreferences preferences;
  final List<Account> accounts;
  final List<Category> categories;
  final List<TransactionRecord> transactions;
  final List<CaptureCandidate> captureCandidates;
  final List<ImportBatch> importBatches;
  final List<ExchangeRateRecord> exchangeRates;
  final List<Budget> budgets;
  final List<Goal> goals;
  final int localRevision;
  final Set<String> ingressReceipts;
  final bool hasAuthoritativeEmptyWallet;

  /// Fields this app version does not know, kept so saving and syncing never
  /// drop data written by a newer version or another client.
  final LedgerUnknownFields unknownFields;

  LedgerState copyWith({
    int? version,
    String? userId,
    LedgerPreferences? preferences,
    List<Account>? accounts,
    List<Category>? categories,
    List<TransactionRecord>? transactions,
    List<CaptureCandidate>? captureCandidates,
    List<ImportBatch>? importBatches,
    List<ExchangeRateRecord>? exchangeRates,
    List<Budget>? budgets,
    List<Goal>? goals,
    int? localRevision,
    Set<String>? ingressReceipts,
    bool? hasAuthoritativeEmptyWallet,
    LedgerUnknownFields? unknownFields,
  }) {
    return LedgerState(
      version: version ?? this.version,
      userId: userId ?? this.userId,
      preferences: preferences ?? this.preferences,
      accounts: accounts ?? this.accounts,
      categories: categories ?? this.categories,
      transactions: transactions ?? this.transactions,
      captureCandidates: captureCandidates ?? this.captureCandidates,
      importBatches: importBatches ?? this.importBatches,
      exchangeRates: exchangeRates ?? this.exchangeRates,
      budgets: budgets ?? this.budgets,
      goals: goals ?? this.goals,
      localRevision: localRevision ?? this.localRevision,
      ingressReceipts: ingressReceipts ?? this.ingressReceipts,
      hasAuthoritativeEmptyWallet:
          hasAuthoritativeEmptyWallet ?? this.hasAuthoritativeEmptyWallet,
      unknownFields: unknownFields ?? this.unknownFields,
    );
  }

  /// Determines if an incoming ledger (from a cloud sync or local backup restore)
  /// is safe to overwrite the current local ledger.
  /// This prevents empty or severely outdated backups from destroying local data
  /// just because their export timestamp happens to be newer.
  static final Set<String> _defaultCategoryIds = lifeCategoryTaxonomy()
      .map((c) => c.id)
      .toSet();

  static bool _hasAnyUserData(LedgerState ledger) {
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
    return ledger.categories.any((c) => !_defaultCategoryIds.contains(c.id));
  }

  static bool isIncomingLedgerSafer(LedgerState local, LedgerState incoming) {
    // 1. Empty Backup Protection across every user-data collection
    if (!_hasAnyUserData(incoming) && _hasAnyUserData(local)) {
      return false;
    }
    if (incoming.transactions.isEmpty && local.transactions.isNotEmpty) {
      return false;
    }
    if (incoming.accounts.isEmpty && local.accounts.isNotEmpty) {
      return false;
    }

    // 2. Transaction Count Protection
    if (incoming.transactions.length < local.transactions.length) {
      return false;
    }

    // 3. Latest 5 Transactions Protection
    // Extract the 5 most recent transactions by occurredAt for both ledgers
    final localTxs = List<TransactionRecord>.from(local.transactions)
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final incomingTxs = List<TransactionRecord>.from(incoming.transactions)
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));

    final localTop = localTxs.take(5).toList();
    final incomingTop = incomingTxs.take(5).toList();

    // If local has newer transactions in its top 5 than incoming, local is safer/newer.
    if (localTop.isNotEmpty && incomingTop.isNotEmpty) {
      if (localTop.first.occurredAt.isAfter(incomingTop.first.occurredAt)) {
        return false;
      }
    }

    return true;
  }
}
