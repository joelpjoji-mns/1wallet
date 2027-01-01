import '../data/ledger_models.dart';

/// Whether [transaction] carries a split that reports should use instead of
/// its single category: two or more positive lines on an expense or income
/// record that add up exactly to its amount.
bool hasActiveSplit(TransactionRecord transaction) =>
    transaction.splits.length >= 2 &&
    splittableTransactionTypes.contains(transaction.type) &&
    splitLinesError(transaction.splits, transaction.amount.amountMinor) == null;

/// Shares [total] out in proportion to [weights] using integer largest
/// remainder rounding, so the parts always add up to [total] exactly.
List<int> allocateMinorUnits(int total, List<int> weights) {
  if (weights.isEmpty) return const [];
  final weightSum = weights.fold<int>(0, (sum, weight) => sum + weight.abs());
  if (weightSum == 0) {
    return [total, for (var i = 1; i < weights.length; i++) 0];
  }
  final sign = total < 0 ? -1 : 1;
  final absTotal = BigInt.from(total.abs());
  final divisor = BigInt.from(weightSum);
  final parts = <int>[];
  final remainders = <BigInt>[];
  var allocated = 0;
  for (final weight in weights) {
    final product = absTotal * BigInt.from(weight.abs());
    final part = (product ~/ divisor).toInt();
    parts.add(part);
    remainders.add(product.remainder(divisor));
    allocated += part;
  }
  final order = List<int>.generate(weights.length, (i) => i)
    ..sort((a, b) {
      final byRemainder = remainders[b].compareTo(remainders[a]);
      return byRemainder != 0 ? byRemainder : a.compareTo(b);
    });
  var left = total.abs() - allocated;
  for (var k = 0; left > 0; k++, left--) {
    parts[order[k % order.length]]++;
  }
  return [for (final part in parts) part * sign];
}

/// [transaction] as category reports see it: one copy per split line with
/// the line's category, amount, note and proportional share of the stored
/// base (and original) amount; otherwise the record itself. Copies keep the
/// record id, so never use them to count or edit records.
Iterable<TransactionRecord> reportLinesOf(TransactionRecord transaction) sync* {
  if (!hasActiveSplit(transaction)) {
    yield transaction;
    return;
  }
  final weights = [for (final line in transaction.splits) line.amountMinor];
  final baseParts = allocateMinorUnits(
    transaction.baseAmount.amountMinor,
    weights,
  );
  final original = transaction.originalAmount;
  final originalParts = original == null
      ? null
      : allocateMinorUnits(original.amountMinor, weights);
  for (var i = 0; i < transaction.splits.length; i++) {
    final line = transaction.splits[i];
    yield transaction.copyWith(
      categoryId: line.categoryId,
      amount: transaction.amount.copyWith(amountMinor: line.amountMinor),
      baseAmount: transaction.baseAmount.copyWith(amountMinor: baseParts[i]),
      originalAmount: original?.copyWith(amountMinor: originalParts![i]),
      notes: line.note ?? transaction.notes,
      splits: const [],
    );
  }
}

/// [records] with every split record replaced by its category lines (see
/// [reportLinesOf]). Use it wherever spending is grouped by category.
Iterable<TransactionRecord> expandSplitRecords(
  Iterable<TransactionRecord> records,
) sync* {
  for (final record in records) {
    yield* reportLinesOf(record);
  }
}

/// Whether [transaction] (or one of its split lines) is in [categoryIds].
bool recordTouchesCategories(
  TransactionRecord transaction,
  Set<String> categoryIds,
) {
  if (hasActiveSplit(transaction)) {
    return transaction.splits.any(
      (line) => categoryIds.contains(line.categoryId),
    );
  }
  return categoryIds.contains(transaction.categoryId);
}
