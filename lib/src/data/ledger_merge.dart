import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'ledger_codec.dart';
import 'ledger_models.dart';

/// Hash of every record and preference in a synced wallet. Comparing both
/// sides against it tells which one changed since the last sync.
typedef LedgerFingerprint = Map<String, String>;

enum LedgerConflictResolution {
  /// Both sides changed the record; this device's newer copy was kept.
  keptThisDevice,

  /// Both sides changed the record; the other device's newer copy was kept.
  keptOtherDevice,

  /// One side deleted the record while the other edited it; the newer
  /// change (the edit) was kept.
  keptEdit,

  /// One side deleted the record while the other edited it; the newer
  /// change (the deletion) was kept.
  keptDeletion,

  /// An account deleted on one side still had entries from the other side,
  /// so it was restored as archived.
  restoredArchivedAccount,
}

/// A record both sides changed since the last sync, and how it was resolved.
@immutable
class LedgerMergeConflict {
  const LedgerMergeConflict(this.key, this.resolution);

  /// Fingerprint key, e.g. `transaction:t1` or `pref:baseCurrency`.
  final String key;
  final LedgerConflictResolution resolution;

  String get collection => key.substring(0, key.indexOf(':'));
  String get id => key.substring(key.indexOf(':') + 1);

  @override
  bool operator ==(Object other) =>
      other is LedgerMergeConflict &&
      other.key == key &&
      other.resolution == resolution;

  @override
  int get hashCode => Object.hash(key, resolution);

  @override
  String toString() => '$key (${resolution.name})';
}

/// Records removed by [current] relative to [base] that hold money:
/// accounts and transactions. Used to stop an automatic upload that would
/// wipe most of a wallet.
({int deleted, int total}) countDeletedMoneyRecords(
  LedgerFingerprint base,
  LedgerFingerprint current,
) {
  var deleted = 0;
  var total = 0;
  for (final key in base.keys) {
    if (!key.startsWith('transaction:') && !key.startsWith('account:')) {
      continue;
    }
    total++;
    if (!current.containsKey(key)) deleted++;
  }
  return (deleted: deleted, total: total);
}

/// Whether removing [deleted] of [total] money records at once is large
/// enough to need the user's confirmation before it reaches the cloud.
bool isMassDeletion({required int deleted, required int total}) =>
    deleted >= 5 && deleted * 2 >= total;

LedgerFingerprint ledgerFingerprint(LedgerState ledger) {
  final result = <String, String>{};
  void addAll<T>(
    String prefix,
    Iterable<T> items,
    String Function(T) idOf,
    Object? Function(T) toJson,
  ) {
    for (final item in items) {
      result['$prefix:${idOf(item)}'] = _hash(toJson(item));
    }
  }

  addAll('account', ledger.accounts, (a) => a.id, accountToJson);
  addAll('category', ledger.categories, (c) => c.id, categoryToJson);
  addAll('transaction', ledger.transactions, (t) => t.id, transactionToJson);
  addAll(
    'captureCandidate',
    ledger.captureCandidates,
    (c) => c.id,
    captureCandidateToJson,
  );
  addAll('importBatch', ledger.importBatches, (b) => b.id, importBatchToJson);
  addAll('exchangeRate', ledger.exchangeRates, _rateKey, exchangeRateToJson);
  addAll('budget', ledger.budgets, (b) => b.id, budgetToJson);
  addAll('goal', ledger.goals, (g) => g.id, goalToJson);
  for (final entry in _mergeablePreferences(ledger.preferences).entries) {
    result['pref:${entry.key}'] = _hash(entry.value);
    for (final element in _elements(entry.value)) {
      result['pref:${entry.key}:${element.key}'] = _hash(element.value);
    }
  }
  return result;
}

/// Hashes wallet content independently of JSON map and record ordering.
String canonicalLedgerContentHash(LedgerState ledger) {
  return canonicalSnapshotContentHash({
    ...ledger.unknownFields.root,
    'schemaVersion': ledger.unknownFields.isNewerThan(currentLedgerStateVersion)
        ? ledger.unknownFields.sourceVersion
        : currentLedgerStateVersion,
    ...encodeLedgerCollections(ledger),
  });
}

/// Hashes the stored snapshot without sync-only metadata.
String canonicalSnapshotContentHash(Map<String, dynamic> snapshot) {
  final collections = Map<String, dynamic>.from(snapshot)
    ..remove('userId')
    ..remove('syncSettings');
  for (final key in [
    'accounts',
    'categories',
    'transactions',
    'captureCandidates',
    'importBatches',
    'exchangeRates',
  ]) {
    final value = collections[key];
    if (value is! List) continue;
    final records = value.toList()
      ..sort((a, b) => _canonicalJson(a).compareTo(_canonicalJson(b)));
    collections[key] = records;
  }
  return sha256.convert(utf8.encode(_canonicalJson(collections))).toString();
}

/// Combines two complete wallets.
///
/// Without [base] or [preferLocal] (the offline → Google "merge" choice),
/// [cloud] wins for preferences and any record whose id exists on both sides;
/// records that exist only in [local] are appended.
///
/// With [base] (automatic sync), only the side that changed since the last
/// sync wins and deletions are kept. When both changed, or there is no [base]
/// yet and [preferLocal] is set, this device's copy wins.
///
/// Both wallets must already belong to the same owner; secure account fields
/// are expected to be wrapped for that owner (see `rekeyLedgerForOwner`).
LedgerState mergeLedgerStates({
  required LedgerState cloud,
  required LedgerState local,
  LedgerFingerprint? base,
  bool preferLocal = false,
}) => mergeLedgerStatesWithReport(
  cloud: cloud,
  local: local,
  base: base,
  preferLocal: preferLocal,
).ledger;

/// [mergeLedgerStates], plus the records that needed a decision.
///
/// Fields this version does not know are kept from both sides, and an
/// account deleted on one side while the other side still has entries in it
/// comes back archived instead of leaving those entries without an account.
({LedgerState ledger, List<LedgerMergeConflict> conflicts})
mergeLedgerStatesWithReport({
  required LedgerState cloud,
  required LedgerState local,
  LedgerFingerprint? base,
  bool preferLocal = false,
}) {
  final conflicts = <LedgerMergeConflict>[];
  final cloudFingerprint = ledgerFingerprint(cloud);
  final localFingerprint = ledgerFingerprint(local);
  final cloudPreferences = _mergeablePreferences(cloud.preferences);
  final localPreferences = _mergeablePreferences(local.preferences);
  for (final entry in cloudFingerprint.entries) {
    final key = entry.key;
    if (key.startsWith('pref:')) {
      final name = key.substring(5);
      final cloudValue = cloudPreferences[name];
      final localValue = localPreferences[name];
      if (cloudValue is Map ||
          cloudValue is List ||
          localValue is Map ||
          localValue is List) {
        continue;
      }
    }
    final mine = localFingerprint[key];
    if (mine == null || mine == entry.value) continue;
    final before = base?[key];
    if (mine == before || entry.value == before) continue;
    conflicts.add(
      LedgerMergeConflict(
        key,
        base == null && !preferLocal
            ? LedgerConflictResolution.keptOtherDevice
            : LedgerConflictResolution.keptThisDevice,
      ),
    );
  }
  final merged = _restoreReferencedAccounts(
    _mergeCollections(
      cloud: cloud,
      local: local,
      base: base,
      preferLocal: preferLocal,
    ),
    [local, cloud],
    conflicts,
  );
  final localAccounts = {for (final a in local.accounts) a.id: a};
  final cloudAccounts = {for (final a in cloud.accounts) a.id: a};
  return (
    ledger: merged.copyWith(
      accounts: [
        for (final account in merged.accounts)
          account.copyWith(
            extraFields: Map.unmodifiable({
              ...?localAccounts[account.id]?.extraFields,
              ...?cloudAccounts[account.id]?.extraFields,
              ...account.extraFields,
            }),
          ),
      ],
      unknownFields: local.unknownFields.overlaidWith(cloud.unknownFields),
    ),
    conflicts: conflicts,
  );
}

LedgerState _restoreReferencedAccounts(
  LedgerState merged,
  List<LedgerState> sources,
  List<LedgerMergeConflict> conflicts,
) {
  final present = {for (final account in merged.accounts) account.id};
  final missing = <String>{
    for (final entry in merged.transactions) ...[
      if (!present.contains(entry.accountId)) entry.accountId,
      if (entry.counterAccountId case final counter?
          when counter.isNotEmpty && !present.contains(counter))
        counter,
    ],
  };
  if (missing.isEmpty) return merged;
  final restored = <Account>[];
  for (final id in missing) {
    for (final source in sources) {
      final account = source.accounts.where((a) => a.id == id).firstOrNull;
      if (account == null) continue;
      restored.add(account.copyWith(isArchived: true));
      conflicts.add(
        LedgerMergeConflict(
          'account:$id',
          LedgerConflictResolution.restoredArchivedAccount,
        ),
      );
      break;
    }
  }
  if (restored.isEmpty) return merged;
  return merged.copyWith(accounts: [...merged.accounts, ...restored]);
}

LedgerState _mergeCollections({
  required LedgerState cloud,
  required LedgerState local,
  LedgerFingerprint? base,
  bool preferLocal = false,
}) {
  if (cloud.userId != local.userId) {
    throw ArgumentError('Only wallets of the same owner can be merged.');
  }
  if (base != null || preferLocal) return _threeWayMerge(cloud, local, base);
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
    budgets: _union(cloud.budgets, local.budgets, (item) => item.id),
    goals: _union(cloud.goals, local.goals, (item) => item.id),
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

LedgerState _threeWayMerge(
  LedgerState cloud,
  LedgerState local,
  LedgerFingerprint? base,
) {
  final accounts = _mergeRecords(
    'account',
    cloud.accounts,
    local.accounts,
    (a) => a.id,
    accountToJson,
    base,
  );
  final preferences = _mergePreferences(
    cloud.preferences,
    local.preferences,
    base,
  );
  return cloud.copyWith(
    accounts: accounts,
    categories: _mergeRecords(
      'category',
      cloud.categories,
      local.categories,
      (c) => c.id,
      categoryToJson,
      base,
    ),
    transactions: _mergeRecords(
      'transaction',
      cloud.transactions,
      local.transactions,
      (t) => t.id,
      transactionToJson,
      base,
    ),
    captureCandidates: _mergeRecords(
      'captureCandidate',
      cloud.captureCandidates,
      local.captureCandidates,
      (c) => c.id,
      captureCandidateToJson,
      base,
    ),
    importBatches: _mergeRecords(
      'importBatch',
      cloud.importBatches,
      local.importBatches,
      (b) => b.id,
      importBatchToJson,
      base,
    ),
    exchangeRates: _mergeRecords(
      'exchangeRate',
      cloud.exchangeRates,
      local.exchangeRates,
      _rateKey,
      exchangeRateToJson,
      base,
    ),
    budgets: _mergeRecords(
      'budget',
      cloud.budgets,
      local.budgets,
      (b) => b.id,
      budgetToJson,
      base,
    ),
    goals: _mergeRecords(
      'goal',
      cloud.goals,
      local.goals,
      (g) => g.id,
      goalToJson,
      base,
    ),
    preferences: preferences.copyWith(
      enabledCurrencies: {
        for (final currency in preferences.enabledCurrencies)
          currency.toUpperCase(),
        for (final account in accounts) account.currency.toUpperCase(),
      }.toList()..sort(),
    ),
    ingressReceipts: Set<String>.unmodifiable({
      ...cloud.ingressReceipts,
      ...local.ingressReceipts,
    }),
    hasAuthoritativeEmptyWallet: false,
  );
}

List<T> _mergeRecords<T>(
  String prefix,
  List<T> cloud,
  List<T> local,
  String Function(T) idOf,
  Object? Function(T) toJson,
  LedgerFingerprint? base,
) {
  final localById = {for (final item in local) idOf(item): item};
  final cloudIds = <String>{};
  bool unchanged(T item, String id) =>
      base?['$prefix:$id'] == _hash(toJson(item));
  return [
    for (final item in cloud)
      if (cloudIds.add(idOf(item)))
        // A record missing here but unchanged in the cloud was deleted here.
        if (localById[idOf(item)] case final T mine)
          unchanged(mine, idOf(item)) ? item : mine
        else if (!unchanged(item, idOf(item)))
          item,
    for (final item in local)
      if (!cloudIds.contains(idOf(item)) && !unchanged(item, idOf(item))) item,
  ];
}

LedgerPreferences _mergePreferences(
  LedgerPreferences cloud,
  LedgerPreferences local,
  LedgerFingerprint? base,
) {
  final theirs = _mergeablePreferences(cloud);
  final mine = _mergeablePreferences(local);
  final merged = <String, dynamic>{};
  for (final key in {...theirs.keys, ...mine.keys}) {
    final c = theirs[key];
    final l = mine[key];
    final before = base == null ? null : base['pref:$key'] ?? _hash(null);
    final Object? value;
    if (_hash(l) == before) {
      value = c;
    } else if (_hash(c) == before || _hash(c) == _hash(l)) {
      value = l;
    } else if (c is Map || l is Map || c is List || l is List) {
      final entries = _mergeRecords(
        'pref:$key',
        _elements(c),
        _elements(l),
        (e) => e.key,
        (e) => e.value,
        base,
      );
      value = c is Map || l is Map
          ? Map<String, dynamic>.fromEntries(entries)
          : [for (final entry in entries) entry.value];
    } else {
      value = l;
    }
    if (value != null) merged[key] = value;
  }
  // Round-trip so nested values have the shapes the decoder expects.
  return preferencesFromJson(
    jsonDecode(jsonEncode(merged)) as Map<String, dynamic>,
  );
}

Map<String, Object?> _mergeablePreferences(LedgerPreferences preferences) =>
    preferencesToJson(preferences)
      // Duplicates the flat homeWidget* keys, which the decoder prefers.
      ..remove('homeWidgets');

List<MapEntry<String, dynamic>> _elements(Object? value) => switch (value) {
  Map() => [
    for (final entry in value.entries) MapEntry('${entry.key}', entry.value),
  ],
  List() => [
    for (final item in value)
      MapEntry(
        item is Map
            ? (item['id'] == null
                  ? '@value:${_canonicalJson(item)}'
                  : '${item['id']}')
            : '$item',
        item,
      ),
  ],
  _ => const [],
};

@visibleForTesting
List<MapEntry<String, dynamic>> preferenceElementsForTesting(Object? value) =>
    _elements(value);

String _hash(Object? value) => sha256
    .convert(utf8.encode(_canonicalJson(value)))
    .toString()
    .substring(0, 16);

String _rateKey(ExchangeRateRecord rate) =>
    '${rate.base.toUpperCase()}|${rate.quote.toUpperCase()}|'
    '${rate.asOfDate.toUtc().toIso8601String()}';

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

  final cloudBudgets = {for (final b in cloud.budgets) b.id: b};
  for (final localBudget in local.budgets) {
    final remoteBudget = cloudBudgets[localBudget.id];
    if (remoteBudget != null &&
        _canonicalJson(budgetToJson(remoteBudget)) !=
            _canonicalJson(budgetToJson(localBudget))) {
      conflicts.add('budget:${localBudget.id}');
    }
  }

  final cloudGoals = {for (final g in cloud.goals) g.id: g};
  for (final localGoal in local.goals) {
    final remoteGoal = cloudGoals[localGoal.id];
    if (remoteGoal != null &&
        _canonicalJson(goalToJson(remoteGoal)) !=
            _canonicalJson(goalToJson(localGoal))) {
      conflicts.add('goal:${localGoal.id}');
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
