import 'dart:convert';

import 'package:flutter/material.dart';

import 'category_taxonomy.dart';
import 'ledger_models.dart';

// Bumped 17 -> 18 to force a one-time category normalization scan on
// already-persisted v17 ledgers so the complete 100-category canonical
// taxonomy (Vehicle, Sales, Cashback, Movies, etc.) is restored and healed.
const currentLedgerStateVersion = 18;

String encodeLedgerState(LedgerState state) {
  return jsonEncode(_ledgerToJson(state));
}

LedgerState normalizeLedgerState(
  LedgerState state, {
  bool forceFullCategoryReferenceScan = false,
}) {
  final categories = state.categories.isEmpty
      ? lifeCategoryTaxonomy()
      : state.categories;
  if (!forceFullCategoryReferenceScan) {
    if (state.version == currentLedgerStateVersion &&
        identical(categories, state.categories)) {
      return state;
    }
    return state.copyWith(
      version: currentLedgerStateVersion,
      categories: categories,
    );
  }

  final validIds = {for (final category in categories) category.id};
  String? validCategoryId(String? id) {
    if (id == null) return null;
    return validIds.contains(id) ? id : null;
  }

  TransactionRecord withValidatedTransactionCategory(
    TransactionRecord transaction,
  ) {
    final next = validCategoryId(transaction.categoryId);
    if (next == transaction.categoryId) return transaction;
    return TransactionRecord(
      id: transaction.id,
      type: transaction.type,
      status: transaction.status,
      source: transaction.source,
      accountId: transaction.accountId,
      counterAccountId: transaction.counterAccountId,
      categoryId: next,
      amount: transaction.amount,
      baseAmount: transaction.baseAmount,
      counterAmount: transaction.counterAmount,
      originalAmount: transaction.originalAmount,
      fxRate: transaction.fxRate,
      originalFxRate: transaction.originalFxRate,
      occurredAt: transaction.occurredAt,
      locationLabel: transaction.locationLabel,
      paymentMethod: transaction.paymentMethod,
      name: transaction.name,
      notes: transaction.notes,
      importBatchId: transaction.importBatchId,
      recurrenceFrequency: transaction.recurrenceFrequency,
      recurrenceInterval: transaction.recurrenceInterval,
      recurrenceDaysOfWeek: transaction.recurrenceDaysOfWeek,
      recurrenceDaysOfMonth: transaction.recurrenceDaysOfMonth,
      recurrenceEndDate: transaction.recurrenceEndDate,
      recurrenceLimit: transaction.recurrenceLimit,
      attachments: transaction.attachments,
      tags: transaction.tags,
      isReimbursable: transaction.isReimbursable,
      isTaxDeductible: transaction.isTaxDeductible,
      isExcludedFromReports: transaction.isExcludedFromReports,
      sourceConfidence: transaction.sourceConfidence,
      externalRef: transaction.externalRef,
      originalTransactionId: transaction.originalTransactionId,
      postMode: transaction.postMode,
      splits: transaction.splits,
    );
  }

  CaptureCandidate withValidatedCandidateCategory(CaptureCandidate candidate) {
    final next = validCategoryId(candidate.suggestedCategoryId);
    if (next == candidate.suggestedCategoryId) return candidate;
    return CaptureCandidate(
      id: candidate.id,
      source: candidate.source,
      status: candidate.status,
      createdAt: candidate.createdAt,
      rawText: candidate.rawText,
      parsedAmount: candidate.parsedAmount,
      merchant: candidate.merchant,
      transactionType: candidate.transactionType,
      suggestedAccountId: candidate.suggestedAccountId,
      suggestedCounterAccountId: candidate.suggestedCounterAccountId,
      suggestedCategoryId: next,
      suggestedCategoryConfidence: next == null
          ? null
          : candidate.suggestedCategoryConfidence,
      suggestedCategoryReason: next == null
          ? null
          : candidate.suggestedCategoryReason,
      pairedCandidateId: candidate.pairedCandidateId,
      possibleDuplicateOfId: candidate.possibleDuplicateOfId,
      possibleDuplicateOfType: candidate.possibleDuplicateOfType,
    );
  }

  FutureGenerationRule withValidatedRuleCategory(FutureGenerationRule rule) {
    final next = validCategoryId(rule.categoryId);
    if (next == rule.categoryId) return rule;
    return FutureGenerationRule(
      id: rule.id,
      name: rule.name,
      enabled: rule.enabled,
      kind: rule.kind,
      postMode: rule.postMode,
      type: rule.type,
      accountId: rule.accountId,
      counterAccountId: rule.counterAccountId,
      categoryId: next,
      amountMinor: rule.amountMinor,
      currency: rule.currency,
      frequency: rule.frequency,
      interval: rule.interval,
      dayOfMonth: rule.dayOfMonth,
      daysOfWeek: rule.daysOfWeek,
      startsOn: rule.startsOn,
      endsOn: rule.endsOn,
      occurrences: rule.occurrences,
      skippedOccurrences: rule.skippedOccurrences,
      paymentMethod: rule.paymentMethod,
      notes: rule.notes,
      tags: rule.tags,
      createdAt: rule.createdAt,
      updatedAt: rule.updatedAt,
    );
  }

  final transactions = [
    for (final transaction in state.transactions)
      withValidatedTransactionCategory(transaction),
  ];
  final captureCandidates = [
    for (final candidate in state.captureCandidates)
      withValidatedCandidateCategory(candidate),
  ];
  final preferences = state.preferences.futureGenerationRules == null
      ? state.preferences
      : state.preferences.copyWith(
          futureGenerationRules: [
            for (final rule in state.preferences.futureGenerationRules!)
              withValidatedRuleCategory(rule),
          ],
        );

  return state.copyWith(
    version: currentLedgerStateVersion,
    categories: categories,
    transactions: transactions,
    captureCandidates: captureCandidates,
    preferences: preferences,
  );
}

LedgerState decodeLedgerState(String source) {
  final decoded = jsonDecode(source);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Ledger archive root must be a JSON object.');
  }
  return _ledgerFromJson(decoded);
}

Map<String, Object?> _ledgerToJson(LedgerState state) {
  final unknown = state.unknownFields;
  return {
    ...unknown.root,
    'version': unknown.isNewerThan(state.version)
        ? unknown.sourceVersion
        : state.version,
    'userId': state.userId,
    ...encodeLedgerCollections(state),
  };
}

LedgerState _ledgerFromJson(Map<String, dynamic> json) {
  final collector = LedgerUnknownFieldsCollector();
  final version = json['version'];
  if (version is int) collector.sourceVersion = version;
  final decoded = collector.root(
    json,
    (tracked) => decodeLedgerCollections(
      tracked,
      userId: _string(tracked['userId'], fallback: 'local-user'),
      collector: collector,
    ),
    alsoKnown: const {'version'},
  );
  final categories = decoded.categories.isEmpty
      ? lifeCategoryTaxonomy()
      : decoded.categories;
  return decoded.copyWith(
    categories: categories,
    unknownFields: collector.build(),
  );
}

/// Preferences and record collections of [state], with the fields this
/// version does not know written back unchanged.
Map<String, Object?> encodeLedgerCollections(LedgerState state) {
  final unknown = state.unknownFields;
  List<Map<String, Object?>> records<T>(
    String collection,
    List<T> items,
    String? Function(T) idOf,
    Map<String, Object?> Function(T) toJson,
  ) => [
    for (final item in items)
      switch (idOf(item)) {
        final String id => unknown.recordJson(collection, id, toJson(item)),
        null => toJson(item),
      },
  ];

  return {
    'preferences': {
      for (final entry in unknown.preferences.entries)
        if (!retiredLedgerPreferenceKeys.contains(entry.key))
          entry.key: entry.value,
      ..._preferencesToJson(state.preferences),
    },
    'accounts': records(
      'accounts',
      state.accounts,
      (a) => a.id,
      _accountToJson,
    ),
    'categories': records(
      'categories',
      state.categories,
      (c) => c.id,
      _categoryToJson,
    ),
    'transactions': records(
      'transactions',
      state.transactions,
      (t) => t.id,
      _transactionToJson,
    ),
    'captureCandidates': records(
      'captureCandidates',
      state.captureCandidates,
      (c) => c.id,
      _captureCandidateToJson,
    ),
    'importBatches': records(
      'importBatches',
      state.importBatches,
      (i) => i.id,
      _importBatchToJson,
    ),
    'exchangeRates': state.exchangeRates.map(_exchangeRateToJson).toList(),
    'budgets': records('budgets', state.budgets, (b) => b.id, budgetToJson),
    'goals': records('goals', state.goals, (g) => g.id, goalToJson),
  };
}

/// Decodes the preferences and record collections of a wallet document,
/// recording every field the decoders skip in [collector].
LedgerState decodeLedgerCollections(
  Map<String, dynamic> json, {
  required String userId,
  required LedgerUnknownFieldsCollector collector,
}) {
  List<T> records<T>(
    String collection,
    T Function(Map<String, dynamic>) fromJson,
  ) => [
    for (final item in _list(json[collection]))
      collector.record(collection, item, fromJson),
  ];

  final preferences = collector.preferences(
    _map(json['preferences']),
    _preferencesFromJson,
  );
  return LedgerState(
    version: currentLedgerStateVersion,
    userId: userId,
    preferences: preferences,
    accounts: records('accounts', _accountFromJson),
    categories: records('categories', _categoryFromJson),
    transactions: records('transactions', _transactionFromJson),
    captureCandidates: records('captureCandidates', _captureCandidateFromJson),
    importBatches: records('importBatches', _importBatchFromJson),
    exchangeRates: _list(json['exchangeRates'])
        .map(_exchangeRateFromJson)
        .toList(),
    budgets: records(
      'budgets',
      (item) =>
          Budget.fromJson(item, fallbackCurrency: preferences.baseCurrency),
    ).whereType<Budget>().toList(),
    goals: records(
      'goals',
      (item) => Goal.fromJson(item, fallbackCurrency: preferences.baseCurrency),
    ).whereType<Goal>().toList(),
  );
}

Map<String, Object?> _moneyToJson(Money money) {
  return {'amountMinor': money.amountMinor, 'currency': money.currency};
}

Money _moneyFromJson(Object? value, {Money? fallback}) {
  if (value == null && fallback != null) return fallback;
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Money must be an object.');
  }
  final json = value;
  final rawMinor = json['amountMinor'];
  final int minor;
  if (rawMinor is int) {
    minor = rawMinor;
  } else if (rawMinor is String &&
      RegExp(r'^-?\d+$').hasMatch(rawMinor) &&
      int.tryParse(rawMinor) != null) {
    minor = int.parse(rawMinor);
  } else if (rawMinor == null && fallback != null) {
    minor = fallback.amountMinor;
  } else {
    throw const FormatException('Money.amountMinor must be an integer.');
  }
  final rawCurrency = json['currency'];
  if (rawCurrency != null &&
      (rawCurrency is! String || rawCurrency.trim().isEmpty)) {
    throw const FormatException('Money.currency must be a non-empty string.');
  }
  return Money(
    amountMinor: minor,
    currency: _string(
      json['currency'],
      fallback: fallback?.currency ?? kDefaultCurrency,
    ),
  );
}

Map<String, Object?> _preferencesToJson(LedgerPreferences preferences) {
  return {
    'baseCurrency': preferences.baseCurrency,
    'displayCurrency': preferences.displayCurrency,
    'enabledCurrencies': preferences.enabledCurrencies,
    'locale': preferences.locale,
    'startDayOfMonth': preferences.startDayOfMonth,
    'homeWidgetOrder': preferences.homeWidgetOrder,
    'homeWidgetHidden': preferences.homeWidgetHidden,
    'homeWidgetSizes': preferences.homeWidgetSizes,
    'homeWidgetFilters': preferences.homeWidgetFilters,
    'homeWidgets': {
      'order': preferences.homeWidgetOrder,
      'hidden': preferences.homeWidgetHidden,
      'sizes': preferences.homeWidgetSizes,
      'filters': preferences.homeWidgetFilters,
    },
    if (preferences.futureGenerationRules != null)
      'futureGenerationRules': preferences.futureGenerationRules!
          .map(_ruleToJson)
          .toList(),
    'glassFinish': preferences.glassFinish.name,
    'glassIntensity': preferences.glassIntensity.name,
    'glassSpecularOpacity': preferences.glassSpecularOpacity,
    'glassSpecularSaturation': preferences.glassSpecularSaturation,
    'glassRefractionLevel': preferences.glassRefractionLevel,
    'glassBlurLevel': preferences.glassBlurLevel,
    'glassProgressiveBlurStrength': preferences.glassProgressiveBlurStrength,
    'glassBackgroundOpacity': preferences.glassBackgroundOpacity,
    'glassInteractionStrength': preferences.glassInteractionStrength,
    if (preferences.glassComponentOptics.isNotEmpty)
      'glassComponentOptics': {
        for (final entry in preferences.glassComponentOptics.entries)
          entry.key: entry.value.toJson(),
      },
    'notificationInboxEnabled': preferences.notificationInboxEnabled,
    'deviceNotificationsEnabled': preferences.deviceNotificationsEnabled,
    'channelScheduledEnabled': preferences.channelScheduledEnabled,
    'readNotificationIds': preferences.readNotificationIds,
    'dismissedNotificationIds': preferences.dismissedNotificationIds,
    'privacyModeEnabled': preferences.privacyModeEnabled,
    'forecastEmergencyCashMinor': preferences.forecastEmergencyCashMinor,
    'forecastExtraAllocationPercent':
        preferences.forecastExtraAllocationPercent,
    'loanPriorityIds': preferences.loanPriorityIds,
    'loanPayoffDelayDays': preferences.loanPayoffDelayDays,
    'smsCaptureEnabled': preferences.smsCaptureEnabled,
    'smsTriggerWords': preferences.smsTriggerWords,
    'smsIgnoreWords': preferences.smsIgnoreWords,
    'smsBlockPatterns': preferences.smsBlockPatterns,
    'notificationCaptureEnabled': preferences.notificationCaptureEnabled,
    'notificationTriggerWords': preferences.notificationTriggerWords,
    'notificationIgnoreWords': preferences.notificationIgnoreWords,
    'notificationTargetPackages': preferences.notificationTargetPackages,
    'merchantCategoryRules': preferences.merchantCategoryRules,
    'hideSkippedInHistory': preferences.hideSkippedInHistory,
    'showExcludedAccounts': preferences.showExcludedAccounts,
    'showArchivedAccounts': preferences.showArchivedAccounts,
    if (preferences.automationRules.isNotEmpty)
      'automationRules': [
        for (final rule in preferences.automationRules) rule.toJson(),
      ],
    if (preferences.savedTags.isNotEmpty) 'savedTags': preferences.savedTags,
  };
}

LedgerPreferences _preferencesFromJson(Map<String, dynamic> json) {
  const fallback = LedgerPreferences();
  final homeWidgets = _map(json['homeWidgets']);
  final baseCurrency = _string(
    json['baseCurrency'],
    fallback: kDefaultCurrency,
  );
  return LedgerPreferences(
    baseCurrency: baseCurrency,
    displayCurrency: _string(json['displayCurrency'], fallback: baseCurrency),
    enabledCurrencies: _stringList(
      json['enabledCurrencies'],
      fallback: const [kDefaultCurrency],
    ),
    locale: _string(json['locale'], fallback: kDefaultLocale),
    startDayOfMonth: _int(
      json['startDayOfMonth'],
      fallback: fallback.startDayOfMonth,
    ),
    homeWidgetOrder: _stringList(
      json['homeWidgetOrder'],
      fallback: _stringList(
        homeWidgets['order'],
        fallback: fallback.homeWidgetOrder,
      ),
    ),
    homeWidgetHidden: _stringList(
      json['homeWidgetHidden'],
      fallback: _stringList(
        homeWidgets['hidden'],
        fallback: fallback.homeWidgetHidden,
      ),
    ),
    homeWidgetSizes: _stringMap(
      json['homeWidgetSizes'],
      fallback: _stringMap(
        homeWidgets['sizes'],
        fallback: fallback.homeWidgetSizes,
      ),
    ),
    homeWidgetFilters: _stringMap(
      json['homeWidgetFilters'],
      fallback: _stringMap(
        homeWidgets['filters'],
        fallback: fallback.homeWidgetFilters,
      ),
    ),
    futureGenerationRules: json['futureGenerationRules'] != null
        ? _list(json['futureGenerationRules']).map(_ruleFromJson).toList()
        : null,
    glassFinish: AppGlassFinish.fromString(
      _nullableString(json['glassFinish']),
      fallback: fallback.glassFinish,
    ),
    glassIntensity: _nullableString(json['glassIntensity']) != null
        ? GlassIntensity.fromString(
            _nullableString(json['glassIntensity']),
            fallback: fallback.glassIntensity,
          )
        : (json['glassBlurLevel'] != null
              ? _deduceIntensity(json['glassBlurLevel'])
              : fallback.glassIntensity),
    glassSpecularOpacity: GlassOpticRanges.specularOpacity.parse(
      json['glassSpecularOpacity'],
      fallback.glassSpecularOpacity,
    ),
    glassSpecularSaturation: GlassOpticRanges.specularSaturation.parse(
      json['glassSpecularSaturation'],
      fallback.glassSpecularSaturation,
    ),
    glassRefractionLevel: GlassOpticRanges.refractionLevel.parse(
      json['glassRefractionLevel'],
      fallback.glassRefractionLevel,
    ),
    glassBlurLevel: GlassOpticRanges.blur.parse(
      json['glassBlurLevel'],
      fallback.glassBlurLevel,
    ),
    glassProgressiveBlurStrength: GlassOpticRanges.progressiveBlurStrength
        .parse(
          json['glassProgressiveBlurStrength'],
          fallback.glassProgressiveBlurStrength,
        ),
    glassBackgroundOpacity: GlassOpticRanges.backgroundOpacity.parse(
      json['glassBackgroundOpacity'],
      fallback.glassBackgroundOpacity,
    ),
    glassInteractionStrength: GlassOpticRanges.interactionStrength.parse(
      json['glassInteractionStrength'],
      fallback.glassInteractionStrength,
    ),
    glassComponentOptics: () {
      final rawMap = json['glassComponentOptics'];
      if (rawMap is! Map) return fallback.glassComponentOptics;
      final map = <String, GlassComponentOptics>{};
      for (final entry in rawMap.entries) {
        final key = entry.key?.toString();
        if (key == null) continue;
        final val = entry.value;
        if (val is Map) {
          final target = GlassComponentTarget.fromString(key);
          map[target.name] = GlassComponentOptics.fromJson(
            val.cast<String, dynamic>(),
            fallback: fallback.opticsFor(target),
          );
        }
      }
      return map;
    }(),
    notificationInboxEnabled: _bool(
      json['notificationInboxEnabled'],
      fallback: fallback.notificationInboxEnabled,
    ),
    deviceNotificationsEnabled: _bool(
      json['deviceNotificationsEnabled'],
      fallback: fallback.deviceNotificationsEnabled,
    ),
    channelScheduledEnabled: _bool(
      json['channelScheduledEnabled'],
      fallback: fallback.channelScheduledEnabled,
    ),
    readNotificationIds: _stringList(
      json['readNotificationIds'],
      fallback: fallback.readNotificationIds,
    ),
    dismissedNotificationIds: _stringList(
      json['dismissedNotificationIds'],
      fallback: fallback.dismissedNotificationIds,
    ),
    privacyModeEnabled: _bool(
      json['privacyModeEnabled'],
      fallback: fallback.privacyModeEnabled,
    ),
    forecastEmergencyCashMinor: _int(
      json['forecastEmergencyCashMinor'],
      fallback: fallback.forecastEmergencyCashMinor,
    ),
    forecastExtraAllocationPercent: _double(
      json['forecastExtraAllocationPercent'],
      fallback: fallback.forecastExtraAllocationPercent,
    ),
    loanPriorityIds: _stringList(
      json['loanPriorityIds'],
      fallback: fallback.loanPriorityIds,
    ),
    loanPayoffDelayDays: _int(
      json['loanPayoffDelayDays'],
      fallback: fallback.loanPayoffDelayDays,
    ),
    smsCaptureEnabled: _bool(
      json['smsCaptureEnabled'],
      fallback: fallback.smsCaptureEnabled,
    ),
    smsTriggerWords: _stringList(
      json['smsTriggerWords'],
      fallback: fallback.smsTriggerWords,
    ),
    smsIgnoreWords: _stringList(
      json['smsIgnoreWords'],
      fallback: fallback.smsIgnoreWords,
    ),
    smsBlockPatterns: _stringList(
      json['smsBlockPatterns'],
      fallback: fallback.smsBlockPatterns,
    ),
    notificationCaptureEnabled: _bool(
      json['notificationCaptureEnabled'],
      fallback: fallback.notificationCaptureEnabled,
    ),
    notificationTriggerWords: _stringList(
      json['notificationTriggerWords'],
      fallback: fallback.notificationTriggerWords,
    ),
    notificationIgnoreWords: _stringList(
      json['notificationIgnoreWords'],
      fallback: fallback.notificationIgnoreWords,
    ),
    notificationTargetPackages: _normalizeNotificationPackages(
      _stringList(
        json['notificationTargetPackages'],
        fallback: fallback.notificationTargetPackages,
      ),
    ),
    merchantCategoryRules: _stringMap(
      json['merchantCategoryRules'],
      fallback: fallback.merchantCategoryRules,
    ),
    hideSkippedInHistory: _bool(
      json['hideSkippedInHistory'],
      fallback: fallback.hideSkippedInHistory,
    ),
    showExcludedAccounts: _bool(
      json['showExcludedAccounts'],
      fallback: fallback.showExcludedAccounts,
    ),
    showArchivedAccounts: _bool(
      json['showArchivedAccounts'],
      fallback: fallback.showArchivedAccounts,
    ),
    automationRules: [
      if (json['automationRules'] is List)
        for (final raw in json['automationRules'] as List)
          ?AutomationRule.fromJson(raw),
    ],
    savedTags: _stringList(json['savedTags'], fallback: fallback.savedTags),
  );
}

Map<String, Object?> _ruleToJson(FutureGenerationRule rule) {
  return {
    'id': rule.id,
    'name': rule.name,
    'enabled': rule.enabled,
    if (rule.kind != null) 'kind': rule.kind,
    if (rule.postMode != null) 'postMode': rule.postMode,
    'type': rule.type,
    'accountId': rule.accountId,
    if (rule.counterAccountId != null)
      'counterAccountId': rule.counterAccountId,
    if (rule.categoryId != null) 'categoryId': rule.categoryId,
    'amountMinor': rule.amountMinor,
    'currency': rule.currency,
    'frequency': rule.frequency,
    'interval': rule.interval,
    if (rule.dayOfMonth != null) 'dayOfMonth': rule.dayOfMonth,
    if (rule.daysOfWeek != null) 'daysOfWeek': rule.daysOfWeek,
    'startsOn': rule.startsOn.toIso8601String(),
    if (rule.endsOn != null) 'endsOn': rule.endsOn!.toIso8601String(),
    if (rule.occurrences != null) 'occurrences': rule.occurrences,
    if (rule.skippedOccurrences != null)
      'skippedOccurrences': rule.skippedOccurrences,
    if (rule.paymentMethod != null) 'paymentMethod': rule.paymentMethod,
    if (rule.notes != null) 'notes': rule.notes,
    if (rule.tags != null) 'tags': rule.tags,
    'createdAt': rule.createdAt.toIso8601String(),
    'updatedAt': rule.updatedAt.toIso8601String(),
  };
}

Map<String, Object?> futureGenerationRuleToJson(FutureGenerationRule rule) =>
    _ruleToJson(rule);

FutureGenerationRule _ruleFromJson(Map<String, dynamic> json) {
  return FutureGenerationRule(
    id: _string(json['id']),
    name: _string(json['name']),
    enabled: _bool(json['enabled'], fallback: true),
    kind: _nullableString(json['kind']),
    postMode: _nullableString(json['postMode']),
    type: _string(json['type']),
    accountId: _string(json['accountId']),
    counterAccountId: _nullableString(json['counterAccountId']),
    categoryId: _nullableString(json['categoryId']),
    amountMinor: _int(json['amountMinor']),
    currency: _string(json['currency']),
    frequency: _string(json['frequency']),
    interval: _int(json['interval'], fallback: 1),
    dayOfMonth: _nullableInt(json['dayOfMonth']),
    daysOfWeek: _nullableIntList(json['daysOfWeek']),
    startsOn: _date(json['startsOn']),
    endsOn: json['endsOn'] != null ? _date(json['endsOn']) : null,
    occurrences: _nullableInt(json['occurrences']),
    skippedOccurrences: _nullableStringList(json['skippedOccurrences']),
    paymentMethod: _nullableString(json['paymentMethod']),
    notes: _nullableString(json['notes']),
    tags: _nullableStringList(json['tags']),
    createdAt: _date(json['createdAt']),
    updatedAt: _date(json['updatedAt']),
  );
}

Map<String, Object?> _accountToJson(Account account) {
  return {
    ...account.extraFields,
    'id': account.id,
    'name': account.name,
    'type': account.type,
    'currency': account.currency,
    'openingBalance': _moneyToJson(account.openingBalance),
    'openingBalances': account.openingBalances.map(_moneyToJson).toList(),
    'color': account.color?.toARGB32(),
    'institution': account.institution,
    'groupName': account.groupName,
    'loanDetails': account.loanDetails == null
        ? null
        : _loanDetailsToJson(account.loanDetails!),
    'encryptedDetails': account.encryptedDetails,
    'cardLast4': account.cardLast4,
    'accountLast4': account.accountLast4,
    'includeInTotals': account.includeInTotals,
    'includeInReports': account.includeInReports,
    'includeInNetWorth': account.includeInNetWorth,
    'showOnHome': account.showOnHome,
    'isArchived': account.isArchived,
    'isDeleted': account.isDeleted,
    'sortOrder': account.sortOrder,
    'creditLimit': account.creditLimit == null
        ? null
        : _moneyToJson(account.creditLimit!),
    'statementDay': account.statementDay,
    'dueDay': account.dueDay,
    'notifyDaysBeforeDue': account.notifyDaysBeforeDue,
    'lastPaidBillMonth': account.lastPaidBillMonth,
    if (account.reconciledAt.isNotEmpty)
      'reconciledAt': {
        for (final entry in account.reconciledAt.entries)
          entry.key: entry.value.toUtc().toIso8601String(),
      },
  };
}

const _knownAccountJsonKeys = {
  'id',
  'name',
  'type',
  'currency',
  'openingBalance',
  'openingBalances',
  'color',
  'institution',
  'groupName',
  'loanDetails',
  'encryptedDetails',
  'cardLast4',
  'accountLast4',
  'includeInTotals',
  'includeInReports',
  'includeInNetWorth',
  'showOnHome',
  'isArchived',
  'isDeleted',
  'sortOrder',
  'creditLimit',
  'statementDay',
  'dueDay',
  'notifyDaysBeforeDue',
  'lastPaidBillMonth',
  'reconciledAt',
};

/// Fields written by another client or a newer app version. Only plain JSON
/// values are kept, so the wallet can always be encoded again.
Map<String, Object?> _accountExtraFields(Map<String, dynamic> json) {
  final extra = <String, Object?>{};
  for (final entry in json.entries) {
    if (_knownAccountJsonKeys.contains(entry.key)) continue;
    if (_isPlainJson(entry.value)) extra[entry.key] = entry.value;
  }
  return extra.isEmpty ? const {} : Map.unmodifiable(extra);
}

bool _isPlainJson(Object? value) {
  if (value == null || value is String || value is bool || value is int) {
    return true;
  }
  if (value is double) return value.isFinite;
  if (value is List) return value.every(_isPlainJson);
  if (value is Map) {
    return value.entries.every((e) => e.key is String && _isPlainJson(e.value));
  }
  return false;
}

Map<String, DateTime> _reconciledAtFromJson(Object? value) {
  if (value is! Map) return const {};
  final result = <String, DateTime>{};
  value.forEach((key, raw) {
    if (key is! String || key.trim().isEmpty || raw is! String) return;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) result[key.trim().toUpperCase()] = parsed.toLocal();
  });
  return result;
}

Map<String, Object?> _loanDetailsToJson(AccountLoanDetails details) {
  return {
    'loanKind': details.loanKind,
    'principal': details.principal == null
        ? null
        : _moneyToJson(details.principal!),
    'repaymentAmount': details.repaymentAmount == null
        ? null
        : _moneyToJson(details.repaymentAmount!),
    'interestRatePercent': details.interestRatePercent,
    'repaymentCount': details.repaymentCount,
    'repaymentStartsOn': details.repaymentStartsOn?.toIso8601String(),
    'repaymentSourceAccountId': details.repaymentSourceAccountId,
    'recurrenceFrequency': details.recurrenceFrequency,
    'recurrenceInterval': details.recurrenceInterval,
    'recurrenceDaysOfWeek': details.recurrenceDaysOfWeek,
    'recurrenceDaysOfMonth': details.recurrenceDaysOfMonth,
    'recurrenceEndDate': details.recurrenceEndDate?.toIso8601String(),
    'recurrenceLimit': details.recurrenceLimit,
    'hideInterestInLedger': details.hideInterestInLedger,
  };
}

Account _accountFromJson(Map<String, dynamic> json) {
  final currency = _string(json['currency'], fallback: kDefaultCurrency);
  return Account(
    id: _string(json['id'], fallback: _generatedId('acc')),
    name: _string(json['name'], fallback: 'Account'),
    type: _string(json['type'], fallback: 'bank'),
    currency: currency,
    openingBalance: _moneyFromJson(
      json['openingBalance'],
      fallback: Money(amountMinor: 0, currency: currency),
    ),
    openingBalances: _list(json['openingBalances'])
        .map(
          (m) => _moneyFromJson(
            m,
            fallback: Money(amountMinor: 0, currency: currency),
          ),
        )
        .toList(),
    color: _color(json['color']),
    institution: _nullableString(json['institution']),
    groupName: _nullableString(json['groupName']),
    cardLast4: _nullableString(json['cardLast4']),
    accountLast4: _nullableString(json['accountLast4']),
    loanDetails: _loanDetailsFromJson(json['loanDetails'], currency),
    encryptedDetails: json['encryptedDetails'] is Map
        ? {
            for (final entry in (json['encryptedDetails'] as Map).entries)
              if (entry.key is String && entry.value is String)
                entry.key as String: entry.value as String,
          }
        : null,
    includeInTotals: _bool(json['includeInTotals'], fallback: true),
    includeInReports: _bool(json['includeInReports'], fallback: true),
    includeInNetWorth: _bool(json['includeInNetWorth'], fallback: true),
    showOnHome: _bool(json['showOnHome'], fallback: true),
    isArchived: _bool(json['isArchived']),
    isDeleted: _bool(json['isDeleted']),
    sortOrder: _int(json['sortOrder']),
    creditLimit: json['creditLimit'] == null
        ? null
        : _moneyFromJson(
            json['creditLimit'],
            fallback: Money(amountMinor: 0, currency: currency),
          ),
    statementDay: _nullableInt(json['statementDay']),
    dueDay: _nullableInt(json['dueDay']),
    notifyDaysBeforeDue: _nullableInt(json['notifyDaysBeforeDue']),
    lastPaidBillMonth: _nullableString(json['lastPaidBillMonth']),
    reconciledAt: _reconciledAtFromJson(json['reconciledAt']),
    extraFields: _accountExtraFields(json),
  );
}

AccountLoanDetails? _loanDetailsFromJson(Object? value, String currency) {
  if (value == null) return null;
  final json = _map(value);
  if (json.isEmpty) return null;
  return AccountLoanDetails(
    loanKind: _nullableString(json['loanKind']),
    principal: json['principal'] == null
        ? null
        : _moneyFromJson(
            json['principal'],
            fallback: Money(amountMinor: 0, currency: currency),
          ),
    repaymentAmount: json['repaymentAmount'] == null
        ? null
        : _moneyFromJson(
            json['repaymentAmount'],
            fallback: Money(amountMinor: 0, currency: currency),
          ),
    interestRatePercent: _nullableDouble(json['interestRatePercent']),
    repaymentCount: _nullableInt(json['repaymentCount']),
    repaymentStartsOn: json['repaymentStartsOn'] == null
        ? null
        : _date(json['repaymentStartsOn']),
    repaymentSourceAccountId: _nullableString(json['repaymentSourceAccountId']),
    recurrenceFrequency: _string(
      json['recurrenceFrequency'],
      fallback: 'monthly',
    ),
    recurrenceInterval: _int(json['recurrenceInterval'], fallback: 1),
    recurrenceDaysOfWeek: _nullableIntList(json['recurrenceDaysOfWeek']),
    recurrenceDaysOfMonth: _nullableIntList(json['recurrenceDaysOfMonth']),
    recurrenceEndDate: json['recurrenceEndDate'] == null
        ? null
        : _date(json['recurrenceEndDate']),
    recurrenceLimit: _nullableInt(json['recurrenceLimit']),
    hideInterestInLedger: _bool(json['hideInterestInLedger'], fallback: true),
  );
}

Map<String, Object?> _categoryToJson(Category category) {
  return {
    'id': category.id,
    'name': category.name,
    'kind': category.kind,
    'color': category.color?.toARGB32(),
    'parentId': category.parentId,
    'isArchived': category.isArchived,
    'sortOrder': category.sortOrder,
  };
}

Category _categoryFromJson(Map<String, dynamic> json) {
  return Category(
    id: _string(json['id'], fallback: _generatedId('cat')),
    name: _string(json['name'], fallback: 'Category'),
    kind: _string(json['kind'], fallback: 'expense'),
    color: _color(json['color']),
    parentId: _nullableString(json['parentId']),
    isArchived: _bool(json['isArchived']),
    sortOrder: _int(json['sortOrder']),
  );
}

Map<String, Object?> _transactionToJson(TransactionRecord transaction) {
  return {
    'id': transaction.id,
    'type': transaction.type,
    'status': transaction.status,
    'source': transaction.source,
    'accountId': transaction.accountId,
    'counterAccountId': transaction.counterAccountId,
    'amount': _moneyToJson(transaction.amount),
    'baseAmount': _moneyToJson(transaction.baseAmount),
    'counterAmount': transaction.counterAmount == null
        ? null
        : _moneyToJson(transaction.counterAmount!),
    'originalAmount': transaction.originalAmount == null
        ? null
        : _moneyToJson(transaction.originalAmount!),
    'fxRate': transaction.fxRate,
    'originalFxRate': transaction.originalFxRate,
    'categoryId': transaction.categoryId,
    'occurredAt': transaction.occurredAt.toIso8601String(),
    'locationLabel': transaction.locationLabel,
    'paymentMethod': transaction.paymentMethod,
    'name': transaction.name,
    'notes': transaction.notes,
    'importBatchId': transaction.importBatchId,
    'recurrenceFrequency': transaction.recurrenceFrequency,
    'recurrenceInterval': transaction.recurrenceInterval,
    'recurrenceDaysOfWeek': transaction.recurrenceDaysOfWeek,
    'recurrenceDaysOfMonth': transaction.recurrenceDaysOfMonth,
    'recurrenceEndDate': transaction.recurrenceEndDate?.toIso8601String(),
    'recurrenceLimit': transaction.recurrenceLimit,
    'attachments': transaction.attachments
        .map(_transactionAttachmentToJson)
        .toList(),
    'tags': transaction.tags,
    'isReimbursable': transaction.isReimbursable,
    'isTaxDeductible': transaction.isTaxDeductible,
    'isExcludedFromReports': transaction.isExcludedFromReports,
    'sourceConfidence': transaction.sourceConfidence,
    'externalRef': transaction.externalRef,
    'originalTransactionId': transaction.originalTransactionId,
    'postMode': transaction.postMode,
    if (transaction.splits.isNotEmpty)
      'splits': [for (final line in transaction.splits) line.toJson()],
  };
}

TransactionRecord _transactionFromJson(Map<String, dynamic> json) {
  final amount = _moneyFromJson(json['amount']);
  return TransactionRecord(
    id: _string(json['id'], fallback: _generatedId('tx')),
    type: _string(json['type'], fallback: 'expense'),
    status: _string(json['status'], fallback: 'cleared'),
    source: _string(json['source'], fallback: 'manual'),
    accountId: _string(json['accountId']),
    counterAccountId: _nullableString(json['counterAccountId']),
    amount: amount,
    baseAmount: _moneyFromJson(json['baseAmount'], fallback: amount),
    counterAmount: json['counterAmount'] == null
        ? null
        : _moneyFromJson(json['counterAmount']),
    originalAmount: json['originalAmount'] == null
        ? null
        : _moneyFromJson(json['originalAmount']),
    fxRate: _nullableDouble(json['fxRate']),
    originalFxRate: _nullableDouble(json['originalFxRate']),
    categoryId: _nullableString(json['categoryId']),
    occurredAt: _date(json['occurredAt']),
    locationLabel: _nullableString(json['locationLabel']),
    paymentMethod: _nullableString(json['paymentMethod']),
    name: _nullableString(json['name']),
    notes: _nullableString(json['notes']),
    importBatchId: _nullableString(json['importBatchId']),
    recurrenceFrequency:
        _nullableString(json['recurrenceFrequency']) ??
        _extractFrequencyFromTags(json['tags']),
    recurrenceInterval: _int(json['recurrenceInterval'], fallback: 1),
    recurrenceDaysOfWeek: _nullableIntList(json['recurrenceDaysOfWeek']),
    recurrenceDaysOfMonth: _nullableIntList(json['recurrenceDaysOfMonth']),
    recurrenceEndDate: json['recurrenceEndDate'] == null
        ? null
        : _date(json['recurrenceEndDate']),
    recurrenceLimit: _nullableInt(json['recurrenceLimit']),
    attachments: _list(json['attachments'])
        .map(_transactionAttachmentFromJson)
        .toList(),
    tags: _nullableStringList(json['tags']) ?? const [],
    isReimbursable: _bool(json['isReimbursable']),
    isTaxDeductible: _bool(json['isTaxDeductible']),
    isExcludedFromReports: _bool(json['isExcludedFromReports']),
    sourceConfidence: _nullableDouble(json['sourceConfidence']),
    externalRef: _nullableString(json['externalRef']),
    originalTransactionId: _nullableString(json['originalTransactionId']),
    postMode: _nullableString(json['postMode']),
    splits: TransactionSplit.listFromJson(json['splits']),
  );
}

Map<String, Object?> _transactionAttachmentToJson(
  TransactionAttachment attachment,
) {
  return {
    'id': attachment.id,
    'source': attachment.source,
    'name': attachment.name,
    'uri': attachment.uri,
    'mimeType': attachment.mimeType,
  };
}

TransactionAttachment _transactionAttachmentFromJson(
  Map<String, dynamic> json,
) {
  return TransactionAttachment(
    id: _string(json['id'], fallback: _generatedId('att')),
    source: _string(json['source'], fallback: 'file'),
    name: _string(json['name'], fallback: 'Attachment'),
    uri: _string(json['uri']),
    mimeType: _nullableString(json['mimeType']),
  );
}

Map<String, Object?> _exchangeRateToJson(ExchangeRateRecord rate) {
  return {
    'base': rate.base,
    'quote': rate.quote,
    'rate': rate.rate,
    'asOfDate': rate.asOfDate.toIso8601String(),
    'updatedAt': rate.updatedAt?.toIso8601String(),
    'provider': rate.provider,
    'source': rate.source,
  };
}

ExchangeRateRecord _exchangeRateFromJson(Map<String, dynamic> json) {
  final rawRate = _double(json['rate'], fallback: double.nan);
  if (!rawRate.isFinite || rawRate <= 0) {
    throw FormatException('Invalid exchange rate value: ${json['rate']}');
  }
  return ExchangeRateRecord(
    base: _string(json['base'], fallback: kDefaultCurrency).toUpperCase(),
    quote: _string(json['quote'], fallback: kDefaultCurrency).toUpperCase(),
    rate: rawRate,
    asOfDate: _date(json['asOfDate']),
    updatedAt: json['updatedAt'] == null ? null : _date(json['updatedAt']),
    provider: _nullableString(json['provider']),
    source: _nullableString(json['source']),
  );
}

/// How long a capture keeps the message it came from. The text is only needed
/// while the capture waits in Review; afterwards it is pruned (PRIV-7).
const captureRawTextRetention = Duration(days: 30);

/// The raw message text a capture may keep: none once it has been reviewed
/// (approved or dismissed) or once it is older than [captureRawTextRetention].
/// Applied on every encode and decode, so neither local storage nor the
/// synced wallet keeps the text of reviewed or stale captures.
String? retainedCaptureRawText(CaptureCandidate candidate, {DateTime? now}) {
  final text = candidate.rawText;
  if (text == null || candidate.status != 'pending') return null;
  final cutoff = (now ?? DateTime.now()).subtract(captureRawTextRetention);
  return candidate.createdAt.isBefore(cutoff) ? null : text;
}

Map<String, Object?> _captureCandidateToJson(CaptureCandidate candidate) {
  return {
    'id': candidate.id,
    'source': candidate.source,
    'status': candidate.status,
    'createdAt': candidate.createdAt.toIso8601String(),
    'rawText': retainedCaptureRawText(candidate),
    'parsedAmount': candidate.parsedAmount == null
        ? null
        : _moneyToJson(candidate.parsedAmount!),
    'merchant': candidate.merchant,
    'transactionType': candidate.transactionType,
    'suggestedAccountId': candidate.suggestedAccountId,
    'suggestedCounterAccountId': candidate.suggestedCounterAccountId,
    'pairedCandidateId': candidate.pairedCandidateId,
    'suggestedCategoryId': candidate.suggestedCategoryId,
    'suggestedCategoryConfidence': candidate.suggestedCategoryConfidence,
    'suggestedCategoryReason': candidate.suggestedCategoryReason,
    if (candidate.possibleDuplicateOfId != null)
      'possibleDuplicateOfId': candidate.possibleDuplicateOfId,
    if (candidate.possibleDuplicateOfType != null)
      'possibleDuplicateOfType': candidate.possibleDuplicateOfType,
  };
}

CaptureCandidate _captureCandidateFromJson(Map<String, dynamic> json) {
  final candidate = CaptureCandidate(
    id: _string(json['id'], fallback: _generatedId('cap')),
    source: _string(json['source'], fallback: 'manual'),
    status: _string(json['status'], fallback: 'pending'),
    createdAt: _date(json['createdAt']),
    rawText: _nullableString(json['rawText']),
    parsedAmount: json['parsedAmount'] == null
        ? null
        : _moneyFromJson(json['parsedAmount']),
    merchant: _nullableString(json['merchant']),
    transactionType: _nullableString(json['transactionType']),
    suggestedAccountId: _nullableString(json['suggestedAccountId']),
    suggestedCounterAccountId: _nullableString(
      json['suggestedCounterAccountId'],
    ),
    pairedCandidateId: _nullableString(json['pairedCandidateId']),
    suggestedCategoryId: _nullableString(json['suggestedCategoryId']),
    suggestedCategoryConfidence: _nullableDouble(
      json['suggestedCategoryConfidence'],
    ),
    suggestedCategoryReason: _nullableString(json['suggestedCategoryReason']),
    possibleDuplicateOfId: _nullableString(json['possibleDuplicateOfId']),
    possibleDuplicateOfType: _nullableString(json['possibleDuplicateOfType']),
  );
  final rawText = retainedCaptureRawText(candidate);
  if (rawText == candidate.rawText) return candidate;
  return CaptureCandidate(
    id: candidate.id,
    source: candidate.source,
    status: candidate.status,
    createdAt: candidate.createdAt,
    parsedAmount: candidate.parsedAmount,
    merchant: candidate.merchant,
    transactionType: candidate.transactionType,
    suggestedAccountId: candidate.suggestedAccountId,
    suggestedCounterAccountId: candidate.suggestedCounterAccountId,
    pairedCandidateId: candidate.pairedCandidateId,
    suggestedCategoryId: candidate.suggestedCategoryId,
    suggestedCategoryConfidence: candidate.suggestedCategoryConfidence,
    suggestedCategoryReason: candidate.suggestedCategoryReason,
    possibleDuplicateOfId: candidate.possibleDuplicateOfId,
    possibleDuplicateOfType: candidate.possibleDuplicateOfType,
  );
}

Map<String, Object?> _importBatchToJson(ImportBatch batch) {
  return {
    'id': batch.id,
    'source': batch.source,
    'status': batch.status,
    'createdAt': batch.createdAt.toIso8601String(),
    'rowCount': batch.rowCount,
    'importedCount': batch.importedCount,
    'duplicateCount': batch.duplicateCount,
  };
}

ImportBatch _importBatchFromJson(Map<String, dynamic> json) {
  return ImportBatch(
    id: _string(json['id'], fallback: _generatedId('import')),
    source: _string(json['source'], fallback: 'manual'),
    status: _string(json['status'], fallback: 'posted'),
    createdAt: _date(json['createdAt']),
    rowCount: _int(json['rowCount']),
    importedCount: _int(json['importedCount']),
    duplicateCount: _int(json['duplicateCount']),
  );
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> _list(Object? value) {
  if (value is! List) return const [];
  return value.map(_map).toList();
}

String _string(Object? value, {String fallback = ''}) {
  if (value is String && value.trim().isNotEmpty) return value;
  return fallback;
}

String? _nullableString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int _int(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

int? _nullableInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  if (value is String) return int.tryParse(value);
  return null;
}

// Non-finite numbers are rejected: they would poison math and make
// `jsonEncode` throw when the ledger is saved again.
double _double(Object? value, {double fallback = 0}) {
  final parsed = _nullableDouble(value);
  return parsed ?? fallback;
}

double? _nullableDouble(Object? value) {
  final parsed = switch (value) {
    final num n => n.toDouble(),
    final String s => double.tryParse(s),
    _ => null,
  };
  return parsed != null && parsed.isFinite ? parsed : null;
}

bool _bool(Object? value, {bool fallback = false}) {
  if (value is bool) return value;
  if (value is String) return value.toLowerCase() == 'true';
  return fallback;
}

List<String> _stringList(Object? value, {List<String> fallback = const []}) {
  if (value is! List) return fallback;
  return value.whereType<String>().toList();
}

List<String>? _nullableStringList(Object? value) {
  if (value == null) return null;
  if (value is! List) return null;
  return value.whereType<String>().toList();
}

List<int>? _nullableIntList(Object? value) {
  if (value == null) return null;
  if (value is! List) return null;
  return value.whereType<num>().map((e) => e.round()).toList();
}

Map<String, String> _stringMap(
  Object? value, {
  Map<String, String> fallback = const {},
}) {
  if (value is! Map) return Map<String, String>.from(fallback);
  final result = <String, String>{};
  value.forEach((key, rawValue) {
    final mapKey = key is String ? key.trim() : '';
    final mapValue = rawValue is String ? rawValue.trim() : '';
    if (mapKey.isNotEmpty && mapValue.isNotEmpty) {
      result[mapKey] = mapValue;
    }
  });
  return result;
}

final RegExp _hex6Regex = RegExp(r'^[0-9a-fA-F]{6}$');
final RegExp _hex8Regex = RegExp(r'^[0-9a-fA-F]{8}$');

Color? _color(Object? value) {
  if (value is String) {
    final normalized = value.trim().replaceFirst('#', '');
    if (_hex6Regex.hasMatch(normalized)) {
      return Color(int.parse('FF$normalized', radix: 16));
    }
    if (_hex8Regex.hasMatch(normalized)) {
      return Color(int.parse(normalized, radix: 16));
    }
  }
  final intValue = _int(value, fallback: -1);
  return intValue < 0 ? null : Color(intValue);
}

List<String> _normalizeNotificationPackages(List<String> packages) {
  final hasLegacyMonzo = packages.contains('com.monzo.android');
  if (hasLegacyMonzo && !packages.contains('co.uk.getmondo')) {
    return [...packages, 'co.uk.getmondo'];
  }
  return packages;
}

DateTime _date(Object? value) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed.toLocal();
  }
  return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true).toLocal();
}

String _generatedId(String prefix) {
  return '$prefix-${DateTime.now().microsecondsSinceEpoch}';
}

String? _extractFrequencyFromTags(Object? tagsObj) {
  final tags = _stringList(tagsObj);
  for (final tag in tags) {
    if (tag.startsWith('frequency:')) {
      return tag.substring('frequency:'.length);
    }
  }
  return null;
}

GlassIntensity _deduceIntensity(Object? raw) {
  final val = raw is num
      ? raw.toDouble()
      : double.tryParse(raw?.toString() ?? '');
  if (val == null) return GlassIntensity.medium;
  if (val <= 6.0) return GlassIntensity.light;
  if (val >= 13.0) return GlassIntensity.heavy;
  return GlassIntensity.medium;
}

// Public wrappers for Firestore serialization
Map<String, Object?> accountToJson(Account account) => _accountToJson(account);
Account accountFromJson(Map<String, dynamic> json) => _accountFromJson(json);

Map<String, Object?> categoryToJson(Category category) =>
    _categoryToJson(category);
Category categoryFromJson(Map<String, dynamic> json) => _categoryFromJson(json);

Map<String, Object?> transactionToJson(TransactionRecord transaction) =>
    _transactionToJson(transaction);
TransactionRecord transactionFromJson(Map<String, dynamic> json) =>
    _transactionFromJson(json);

Map<String, Object?> exchangeRateToJson(ExchangeRateRecord rate) =>
    _exchangeRateToJson(rate);
ExchangeRateRecord exchangeRateFromJson(Map<String, dynamic> json) =>
    _exchangeRateFromJson(json);

Map<String, Object?> captureCandidateToJson(CaptureCandidate candidate) =>
    _captureCandidateToJson(candidate);
CaptureCandidate captureCandidateFromJson(Map<String, dynamic> json) =>
    _captureCandidateFromJson(json);

Map<String, Object?> importBatchToJson(ImportBatch batch) =>
    _importBatchToJson(batch);
ImportBatch importBatchFromJson(Map<String, dynamic> json) =>
    _importBatchFromJson(json);

Map<String, Object?> preferencesToJson(LedgerPreferences preferences) =>
    _preferencesToJson(preferences);
LedgerPreferences preferencesFromJson(Map<String, dynamic> json) =>
    _preferencesFromJson(json);

Map<String, Object?> budgetToJson(Budget budget) => budget.toJson();
Map<String, Object?> goalToJson(Goal goal) => goal.toJson();

List<Budget> decodeBudgetList(Object? raw, {String fallbackCurrency = ''}) {
  if (raw is! List) return const [];
  final seen = <String>{};
  return [
    for (final item in raw)
      if (Budget.fromJson(item, fallbackCurrency: fallbackCurrency)
          case final Budget budget when seen.add(budget.id))
        budget,
  ];
}

List<Goal> decodeGoalList(Object? raw, {String fallbackCurrency = ''}) {
  if (raw is! List) return const [];
  final seen = <String>{};
  return [
    for (final item in raw)
      if (Goal.fromJson(item, fallbackCurrency: fallbackCurrency)
          case final Goal goal when seen.add(goal.id))
        goal,
  ];
}
