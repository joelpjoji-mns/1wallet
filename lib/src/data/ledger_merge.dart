import 'dart:convert';

import 'ledger_codec.dart';
import 'ledger_models.dart';

/// Combines two complete wallets for the offline → Google "merge" choice.
///
/// [cloud] is the base: its preferences, owner and any record whose id exists
/// on both sides are kept. Records that exist only in [local] are appended,
/// so no local account, category, transaction, capture or import is dropped.
/// Record ids are generated per record, so ids shared by both sides denote
/// the same record (for example a built-in category).
///
/// Both wallets must already belong to the same owner; secure account fields
/// are expected to be wrapped for that owner (see `rekeyLedgerForOwner`).
LedgerState mergeLedgerStates({
  required LedgerState cloud,
  required LedgerState local,
}) {
  if (cloud.userId != local.userId) {
    throw ArgumentError('Only wallets of the same owner can be merged.');
  }
  final accounts = _union(cloud.accounts, local.accounts, (item) => item.id);
  final enabledCurrencies = <String>{
    for (final currency in cloud.preferences.enabledCurrencies)
      currency.toUpperCase(),
    for (final currency in local.preferences.enabledCurrencies)
      currency.toUpperCase(),
    for (final account in accounts) account.currency.toUpperCase(),
  }.toList()..sort();
  final savedTagsByKey = <String, String>{};
  for (final raw in [
    ...cloud.preferences.savedTags,
    ...local.preferences.savedTags,
  ]) {
    final clean = raw.replaceAll('#', '').trim();
    if (clean.isEmpty) continue;
    savedTagsByKey.putIfAbsent(clean.toLowerCase(), () => clean);
  }
  final savedTags = savedTagsByKey.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  final merchantCategoryRules = <String, String>{
    ...local.preferences.merchantCategoryRules,
    ...cloud.preferences.merchantCategoryRules,
  };
  final loanPriorityIds = _union(
    cloud.preferences.loanPriorityIds,
    local.preferences.loanPriorityIds,
    (id) => id,
  );
  final readNotificationIds = <String>{
    ...cloud.preferences.readNotificationIds,
    ...local.preferences.readNotificationIds,
  }.toList()..sort();
  final dismissedNotificationIds = <String>{
    ...cloud.preferences.dismissedNotificationIds,
    ...local.preferences.dismissedNotificationIds,
  }.toList()..sort();
  final automationRules = _union(
    cloud.preferences.automationRules,
    local.preferences.automationRules,
    (rule) => rule.id,
  );
  final cloudFutureRules = cloud.preferences.futureGenerationRules;
  final localFutureRules = local.preferences.futureGenerationRules;
  final List<FutureGenerationRule>? futureGenerationRules =
      cloudFutureRules == null && localFutureRules == null
      ? null
      : _union(
          cloudFutureRules ?? const [],
          localFutureRules ?? const [],
          (rule) => rule.id,
        );
  return cloud.copyWith(
    accounts: accounts,
    categories: _union(cloud.categories, local.categories, (item) => item.id),
    transactions: _union(
      cloud.transactions,
      local.transactions,
      (item) => item.id,
    ),
    captureCandidates: _union(
      cloud.captureCandidates,
      local.captureCandidates,
      (item) => item.id,
    ),
    importBatches: _union(
      cloud.importBatches,
      local.importBatches,
      (item) => item.id,
    ),
    exchangeRates: _union(
      cloud.exchangeRates,
      local.exchangeRates,
      (item) =>
          '${item.base.toUpperCase()}|${item.quote.toUpperCase()}|${item.asOfDate.toUtc().toIso8601String()}',
    ),
    preferences: cloud.preferences.copyWith(
      enabledCurrencies: enabledCurrencies,
      savedTags: savedTags,
      merchantCategoryRules: merchantCategoryRules,
      loanPriorityIds: loanPriorityIds,
      readNotificationIds: readNotificationIds,
      dismissedNotificationIds: dismissedNotificationIds,
      automationRules: automationRules,
      futureGenerationRules: futureGenerationRules,
    ),
    ingressReceipts: Set<String>.unmodifiable({
      ...cloud.ingressReceipts,
      ...local.ingressReceipts,
    }),
    hasAuthoritativeEmptyWallet: false,
  );
}

List<T> _union<T>(List<T> base, List<T> extra, String Function(T) idOf) {
  final seen = <String>{for (final item in base) idOf(item)};
  return [
    ...base,
    for (final item in extra)
      if (seen.add(idOf(item))) item,
  ];
}

String _canonicalJson(Object? value) {
  if (value is Map) {
    final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
    final entries = <String, Object?>{
      for (final key in sortedKeys) key: _canonicalValue(value[key]),
    };
    return jsonEncode(entries);
  }
  return jsonEncode(_canonicalValue(value));
}

Object? _canonicalValue(Object? value) {
  if (value is Map) {
    final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
    return <String, Object?>{
      for (final key in sortedKeys) key: _canonicalValue(value[key]),
    };
  }
  if (value is List) {
    return value.map(_canonicalValue).toList();
  }
  return value;
}

/// Detects conflicting modifications to existing records/rules between [cloud]
/// and [local] that an additive ID-union merge would otherwise overwrite with
/// [cloud]'s copy silently.
///
/// Returns human-readable descriptions of each conflicting key/id (empty when
/// merging is strictly additive with identical overlapping records).
List<String> detectLedgerMergeConflicts({
  required LedgerState cloud,
  required LedgerState local,
}) {
  final conflicts = <String>[];

  final cloudAccounts = {for (final a in cloud.accounts) a.id: a};
  for (final localAcc in local.accounts) {
    final cloudAcc = cloudAccounts[localAcc.id];
    if (cloudAcc == null) continue;
    if (_canonicalJson(accountToJson(cloudAcc)) !=
        _canonicalJson(accountToJson(localAcc))) {
      conflicts.add('account:${localAcc.id}');
    }
  }

  final cloudTx = {for (final t in cloud.transactions) t.id: t};
  for (final localTx in local.transactions) {
    final remoteTx = cloudTx[localTx.id];
    if (remoteTx == null) continue;
    if (_canonicalJson(transactionToJson(remoteTx)) !=
        _canonicalJson(transactionToJson(localTx))) {
      conflicts.add('transaction:${localTx.id}');
    }
  }

  final cloudCategories = {for (final c in cloud.categories) c.id: c};
  for (final localCat in local.categories) {
    final remoteCat = cloudCategories[localCat.id];
    if (remoteCat == null) continue;
    if (_canonicalJson(categoryToJson(remoteCat)) !=
        _canonicalJson(categoryToJson(localCat))) {
      conflicts.add('category:${localCat.id}');
    }
  }

  final cloudRates = {
    for (final r in cloud.exchangeRates)
      '${r.base.toUpperCase()}->${r.quote.toUpperCase()}@${r.asOfDate.toUtc().toIso8601String()}':
          r,
  };
  for (final localRate in local.exchangeRates) {
    final key =
        '${localRate.base.toUpperCase()}->${localRate.quote.toUpperCase()}@${localRate.asOfDate.toUtc().toIso8601String()}';
    final remoteRate = cloudRates[key];
    if (remoteRate != null &&
        _canonicalJson(exchangeRateToJson(remoteRate)) !=
            _canonicalJson(exchangeRateToJson(localRate))) {
      conflicts.add('exchangeRate:$key');
    }
  }

  final cloudCandidates = {for (final c in cloud.captureCandidates) c.id: c};
  for (final localCandidate in local.captureCandidates) {
    final remoteCandidate = cloudCandidates[localCandidate.id];
    if (remoteCandidate != null &&
        _canonicalJson(captureCandidateToJson(remoteCandidate)) !=
            _canonicalJson(captureCandidateToJson(localCandidate))) {
      conflicts.add('captureCandidate:${localCandidate.id}');
    }
  }

  final cloudImports = {for (final b in cloud.importBatches) b.id: b};
  for (final localBatch in local.importBatches) {
    final remoteBatch = cloudImports[localBatch.id];
    if (remoteBatch != null &&
        _canonicalJson(importBatchToJson(remoteBatch)) !=
            _canonicalJson(importBatchToJson(localBatch))) {
      conflicts.add('importBatch:${localBatch.id}');
    }
  }

  final cloudAutomation = {
    for (final r in cloud.preferences.automationRules) r.id: r,
  };
  for (final localRule in local.preferences.automationRules) {
    final remoteRule = cloudAutomation[localRule.id];
    if (remoteRule != null &&
        _canonicalJson(remoteRule.toJson()) !=
            _canonicalJson(localRule.toJson())) {
      conflicts.add('automationRule:${localRule.id}');
    }
  }

  final cloudFuture = {
    for (final r
        in cloud.preferences.futureGenerationRules ??
            const <FutureGenerationRule>[])
      r.id: r,
  };
  for (final localRule
      in local.preferences.futureGenerationRules ??
          const <FutureGenerationRule>[]) {
    final remoteRule = cloudFuture[localRule.id];
    if (remoteRule != null &&
        _canonicalJson(futureGenerationRuleToJson(remoteRule)) !=
            _canonicalJson(futureGenerationRuleToJson(localRule))) {
      conflicts.add('futureRule:${localRule.id}');
    }
  }

  for (final entry in local.preferences.merchantCategoryRules.entries) {
    final remoteValue = cloud.preferences.merchantCategoryRules[entry.key];
    if (remoteValue != null && remoteValue != entry.value) {
      conflicts.add('merchantRule:${entry.key}');
    }
  }

  if (cloud.preferences.baseCurrency.toUpperCase() !=
      local.preferences.baseCurrency.toUpperCase()) {
    conflicts.add('preference:baseCurrency');
  }
  if (cloud.preferences.displayCurrency.toUpperCase() !=
      local.preferences.displayCurrency.toUpperCase()) {
    conflicts.add('preference:displayCurrency');
  }
  if (cloud.preferences.startDayOfMonth != local.preferences.startDayOfMonth) {
    conflicts.add('preference:startDayOfMonth');
  }
  if (cloud.preferences.locale != local.preferences.locale) {
    conflicts.add('preference:locale');
  }
  if (_canonicalJson(cloud.preferences.smsTriggerWords) !=
          _canonicalJson(local.preferences.smsTriggerWords) ||
      _canonicalJson(cloud.preferences.smsIgnoreWords) !=
          _canonicalJson(local.preferences.smsIgnoreWords) ||
      _canonicalJson(cloud.preferences.smsBlockPatterns) !=
          _canonicalJson(local.preferences.smsBlockPatterns)) {
    conflicts.add('preference:smsRules');
  }
  if (_canonicalJson(cloud.preferences.notificationTriggerWords) !=
          _canonicalJson(local.preferences.notificationTriggerWords) ||
      _canonicalJson(cloud.preferences.notificationIgnoreWords) !=
          _canonicalJson(local.preferences.notificationIgnoreWords)) {
    conflicts.add('preference:notificationRules');
  }

  return conflicts;
}
