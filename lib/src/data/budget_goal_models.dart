import 'package:flutter/foundation.dart';

// Budgets, savings goals and split-transaction lines.
//
// JSON keys are stable and documented in lib/src/data/AGENTS.md so the PWA and
// MCP codecs (which preserve unknown fields) stay compatible. Amounts are
// always integer minor units.

/// Record types whose amount can be split across categories.
const splittableTransactionTypes = {'expense', 'income'};

/// One category line of a split record. The lines of a record must add up
/// exactly to the record amount (in the record currency).
@immutable
class TransactionSplit {
  const TransactionSplit({
    required this.categoryId,
    required this.amountMinor,
    this.note,
  });

  final String categoryId;
  final int amountMinor;
  final String? note;

  TransactionSplit copyWith({
    String? categoryId,
    int? amountMinor,
    String? note,
    bool clearNote = false,
  }) {
    return TransactionSplit(
      categoryId: categoryId ?? this.categoryId,
      amountMinor: amountMinor ?? this.amountMinor,
      note: clearNote ? null : (note ?? this.note),
    );
  }

  Map<String, Object?> toJson() => {
    'categoryId': categoryId,
    'amountMinor': amountMinor,
    if (note != null && note!.isNotEmpty) 'note': note,
  };

  static TransactionSplit? fromJson(Object? value) {
    if (value is! Map) return null;
    final categoryId = value['categoryId'];
    final amount = _intOrNull(value['amountMinor']);
    if (categoryId is! String || categoryId.isEmpty || amount == null) {
      return null;
    }
    return TransactionSplit(
      categoryId: categoryId,
      amountMinor: amount,
      note: _textOrNull(value['note']),
    );
  }

  static List<TransactionSplit> listFromJson(Object? value) {
    if (value is! List) return const [];
    final lines = [for (final raw in value) ?TransactionSplit.fromJson(raw)];
    return lines.isEmpty ? const [] : List.unmodifiable(lines);
  }

  /// Splits an edited record keeps: the [existing] lines while they are still
  /// valid for the new [type] and [amountMinor], otherwise none.
  static List<TransactionSplit> carryOver(
    List<TransactionSplit> existing, {
    required String type,
    required int amountMinor,
  }) {
    if (existing.isEmpty || !splittableTransactionTypes.contains(type)) {
      return const [];
    }
    return splitLinesError(existing, amountMinor) == null ? existing : const [];
  }

  @override
  bool operator ==(Object other) =>
      other is TransactionSplit &&
      other.categoryId == categoryId &&
      other.amountMinor == amountMinor &&
      other.note == note;

  @override
  int get hashCode => Object.hash(categoryId, amountMinor, note);
}

/// Sum of the split [lines] in minor units.
int splitLinesTotal(Iterable<TransactionSplit> lines) =>
    lines.fold(0, (sum, line) => sum + line.amountMinor);

/// What is left to assign: [totalMinor] minus every line. Zero when balanced,
/// negative when the lines exceed the record amount.
int splitRemainderMinor(Iterable<TransactionSplit> lines, int totalMinor) =>
    totalMinor - splitLinesTotal(lines);

/// Why [lines] cannot be stored as a split of [totalMinor], or `null` when
/// they can. A split needs two or more positive lines with a category whose
/// sum equals the record amount exactly.
String? splitLinesError(List<TransactionSplit> lines, int totalMinor) {
  if (lines.length < 2) return 'A split needs at least two lines.';
  for (final line in lines) {
    if (line.categoryId.isEmpty) return 'Choose a category for every line.';
    if (line.amountMinor <= 0) return 'Every line needs an amount above zero.';
  }
  final remainder = splitRemainderMinor(lines, totalMinor);
  if (remainder > 0) return 'Assign the remaining amount to a line.';
  if (remainder < 0) return 'The lines add up to more than the record.';
  return null;
}

/// A monthly spending limit for one category (including its subcategories)
/// or, when [categoryId] is `null`, for all spending.
@immutable
class Budget {
  const Budget({
    required this.id,
    required this.limitMinor,
    required this.currency,
    required this.createdAt,
    this.categoryId,
    this.rollover = false,
    this.updatedAt,
  });

  final String id;

  /// `null` means an overall budget across every category.
  final String? categoryId;

  /// Monthly limit in [currency] minor units.
  final int limitMinor;

  /// The base currency when the budget was saved.
  final String currency;

  /// Carry unspent (or overspent) amounts into the next month.
  final bool rollover;

  /// Rollover is counted from the month of [createdAt].
  final DateTime createdAt;
  final DateTime? updatedAt;

  bool get isOverall => categoryId == null;

  Budget copyWith({
    String? categoryId,
    bool clearCategory = false,
    int? limitMinor,
    String? currency,
    bool? rollover,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Budget(
      id: id,
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      limitMinor: limitMinor ?? this.limitMinor,
      currency: currency ?? this.currency,
      rollover: rollover ?? this.rollover,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'categoryId': categoryId,
    'limitMinor': limitMinor,
    'currency': currency,
    'rollover': rollover,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
  };

  static Budget? fromJson(Object? value, {String fallbackCurrency = ''}) {
    if (value is! Map) return null;
    final id = value['id'];
    if (id is! String || id.isEmpty) return null;
    final currency = _textOrNull(value['currency'])?.toUpperCase();
    return Budget(
      id: id,
      categoryId: _textOrNull(value['categoryId']),
      limitMinor: _intOrNull(value['limitMinor']) ?? 0,
      currency: currency ?? fallbackCurrency.toUpperCase(),
      rollover: value['rollover'] == true,
      createdAt:
          _instantOrNull(value['createdAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt: _instantOrNull(value['updatedAt']),
    );
  }
}

/// Money put towards a goal by hand (used when no account is linked).
/// Negative amounts record a withdrawal.
@immutable
class GoalContribution {
  const GoalContribution({
    required this.id,
    required this.amountMinor,
    required this.date,
    this.note,
  });

  final String id;
  final int amountMinor;
  final DateTime date;
  final String? note;

  Map<String, Object?> toJson() => {
    'id': id,
    'amountMinor': amountMinor,
    'date': _dateKey(date),
    if (note != null && note!.isNotEmpty) 'note': note,
  };

  static GoalContribution? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final amount = _intOrNull(value['amountMinor']);
    final date = _dateOrNull(value['date']);
    if (id is! String || id.isEmpty || amount == null || date == null) {
      return null;
    }
    return GoalContribution(
      id: id,
      amountMinor: amount,
      date: date,
      note: _textOrNull(value['note']),
    );
  }
}

/// A savings target. Progress is the balance of [linkedAccountId] when set,
/// otherwise the sum of [contributions].
@immutable
class Goal {
  const Goal({
    required this.id,
    required this.name,
    required this.targetMinor,
    required this.currency,
    required this.createdAt,
    this.targetDate,
    this.linkedAccountId,
    this.contributions = const [],
    this.achievedAt,
    this.notes,
  });

  final String id;
  final String name;
  final int targetMinor;
  final String currency;
  final DateTime? targetDate;
  final String? linkedAccountId;
  final List<GoalContribution> contributions;
  final DateTime? achievedAt;
  final String? notes;
  final DateTime createdAt;

  bool get isAchieved => achievedAt != null;

  Goal copyWith({
    String? name,
    int? targetMinor,
    String? currency,
    DateTime? targetDate,
    bool clearTargetDate = false,
    String? linkedAccountId,
    bool clearLinkedAccount = false,
    List<GoalContribution>? contributions,
    DateTime? achievedAt,
    bool clearAchievedAt = false,
    String? notes,
    bool clearNotes = false,
    DateTime? createdAt,
  }) {
    return Goal(
      id: id,
      name: name ?? this.name,
      targetMinor: targetMinor ?? this.targetMinor,
      currency: currency ?? this.currency,
      targetDate: clearTargetDate ? null : (targetDate ?? this.targetDate),
      linkedAccountId: clearLinkedAccount
          ? null
          : (linkedAccountId ?? this.linkedAccountId),
      contributions: contributions ?? this.contributions,
      achievedAt: clearAchievedAt ? null : (achievedAt ?? this.achievedAt),
      notes: clearNotes ? null : (notes ?? this.notes),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'targetMinor': targetMinor,
    'currency': currency,
    'targetDate': targetDate == null ? null : _dateKey(targetDate!),
    'linkedAccountId': linkedAccountId,
    'contributions': [for (final item in contributions) item.toJson()],
    'achievedAt': achievedAt?.toUtc().toIso8601String(),
    if (notes != null && notes!.isNotEmpty) 'notes': notes,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  static Goal? fromJson(Object? value, {String fallbackCurrency = ''}) {
    if (value is! Map) return null;
    final id = value['id'];
    if (id is! String || id.isEmpty) return null;
    final currency = _textOrNull(value['currency'])?.toUpperCase();
    final contributions = value['contributions'];
    return Goal(
      id: id,
      name: _textOrNull(value['name']) ?? '',
      targetMinor: _intOrNull(value['targetMinor']) ?? 0,
      currency: currency ?? fallbackCurrency.toUpperCase(),
      targetDate: _dateOrNull(value['targetDate']),
      linkedAccountId: _textOrNull(value['linkedAccountId']),
      contributions: contributions is List
          ? List.unmodifiable([
              for (final raw in contributions) ?GoalContribution.fromJson(raw),
            ])
          : const [],
      achievedAt: _instantOrNull(value['achievedAt']),
      notes: _textOrNull(value['notes']),
      createdAt:
          _instantOrNull(value['createdAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

int? _intOrNull(Object? raw) {
  if (raw is int) return raw;
  if (raw is num && raw.isFinite && raw == raw.truncateToDouble()) {
    return raw.toInt();
  }
  return null;
}

String? _textOrNull(Object? raw) =>
    raw is String && raw.trim().isNotEmpty ? raw : null;

DateTime? _instantOrNull(Object? raw) =>
    raw is String ? DateTime.tryParse(raw)?.toLocal() : null;

DateTime? _dateOrNull(Object? raw) {
  final parsed = raw is String ? DateTime.tryParse(raw) : null;
  return parsed == null
      ? null
      : DateTime(parsed.year, parsed.month, parsed.day);
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
