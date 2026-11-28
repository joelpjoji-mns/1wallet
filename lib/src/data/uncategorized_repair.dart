import 'ledger_models.dart';

// TEMPORARY one-time repair (added in 1.0.31). Remove this file, its call in
// LedgerController._runBackgroundStartupMaintenance and its test once
// wallets have opened on 1.0.31 or later.

/// SharedPreferences flag set once the repair has run on this device.
const kUncategorizedRepairDoneKey = 'repair_uncategorized_expenses_v1_done';

/// Moves expense records with no category, or with a category id that no
/// longer exists (left behind by older imports), into the
/// Miscellaneous > Uncategorized subcategory.
///
/// Returns [state] unchanged when there is nothing to move or the wallet
/// has no usable "Uncategorized" expense category.
LedgerState assignUncategorizedExpenses(LedgerState state) {
  final active = [
    for (final category in state.categories)
      if (!category.isArchived && category.kind == 'expense') category,
  ];
  Category? target;
  for (final category in active) {
    if (category.id == 'cat-uncategorized') target = category;
  }
  target ??= active
      .where((c) => c.name.trim().toLowerCase() == 'uncategorized')
      .firstOrNull;
  if (target == null) return state;

  final knownIds = {for (final category in state.categories) category.id};
  var changed = false;
  final transactions = [
    for (final transaction in state.transactions)
      if (transaction.type == 'expense' &&
          (transaction.categoryId == null ||
              !knownIds.contains(transaction.categoryId)))
        () {
          changed = true;
          return transaction.copyWith(categoryId: target!.id);
        }()
      else
        transaction,
  ];
  return changed ? state.copyWith(transactions: transactions) : state;
}
