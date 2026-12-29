import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';

/// Prompts the user to permanently delete [account] (including loans) along
/// with its linked transactions and planned payments, returning `true` when
/// deleted.
Future<bool> confirmAndDeleteAccountPermanently({
  required BuildContext context,
  required WidgetRef ref,
  required LedgerState state,
  required Account account,
}) async {
  final isLoan = account.type == 'loan' || account.type == 'overdraft';
  final linkedTx = state.transactions.where(
    (t) => t.accountId == account.id || t.counterAccountId == account.id,
  );
  final recordCount = linkedTx
      .where(
        (t) =>
            t.status != 'scheduled' &&
            t.status != 'paused' &&
            t.status != 'finished',
      )
      .length;
  final activePlans = visiblePlansLinkedToAccount(state, account.id);
  final hiddenLoanPlans = linkedTx.where(
    (t) => t.status == 'scheduled' || t.status == 'paused',
  );
  final ruleCount =
      state.preferences.futureGenerationRules
          ?.where(
            (r) =>
                r.accountId == account.id || r.counterAccountId == account.id,
          )
          .length ??
      0;
  final hasPlans =
      activePlans.isNotEmpty || hiddenLoanPlans.isNotEmpty || ruleCount > 0;
  final hasLoanRecords =
      !isLoan &&
      linkedTx.any(
        (t) =>
            t.status != 'scheduled' &&
            t.status != 'paused' &&
            t.status != 'finished' &&
            (t.type == 'loan_repayment' || t.type == 'interest_out'),
      );

  if (recordCount == 0 && !hasPlans) {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete “${account.name}”?',
      message: isLoan
          ? 'This permanently deletes this loan account. This cannot be undone.'
          : 'This permanently deletes this account. This cannot be undone.',
      confirmLabel: 'Delete forever',
      destructive: true,
      icon: Icons.delete_forever_outlined,
      confirmKey: const ValueKey('confirm-delete-forever-account'),
    );
    if (!confirmed) return false;
    await ref
        .read(ledgerProvider.notifier)
        .deleteAccountPermanently(account.id);
    return true;
  }

  var deleteTransactions = true;
  var deletePlannedPayments = true;
  var deleteLoanData = true;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final scheme = Theme.of(context).colorScheme;
        return AlertDialog(
          title: Text('Delete “${account.name}”?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isLoan
                    ? 'This permanently deletes the loan account. Choose what linked data to delete with it:'
                    : 'This permanently deletes the account. Choose what linked data to delete with it:',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              if (recordCount > 0)
                _DeleteCheckboxRow(
                  value: deleteTransactions,
                  onChanged: (v) =>
                      setDialogState(() => deleteTransactions = v),
                  label: recordCount == 1
                      ? 'Delete transactions (1 record)'
                      : 'Delete transactions ($recordCount records)',
                ),
              if (hasPlans)
                _DeleteCheckboxRow(
                  value: deletePlannedPayments,
                  onChanged: (v) =>
                      setDialogState(() => deletePlannedPayments = v),
                  label: 'Delete planned payments',
                ),
              if (hasLoanRecords && deleteTransactions)
                _DeleteCheckboxRow(
                  value: deleteLoanData,
                  onChanged: (v) => setDialogState(() => deleteLoanData = v),
                  label: 'Delete linked loan records',
                ),
            ],
          ),
          actions: appDialogActions([
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('confirm-delete-forever-account'),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete forever'),
            ),
          ]),
        );
      },
    ),
  );
  if (confirmed != true) return false;

  await ref
      .read(ledgerProvider.notifier)
      .deleteAccountPermanently(
        account.id,
        deleteTransactions: deleteTransactions,
        deletePlannedPayments: deletePlannedPayments,
        deleteLoanData: hasLoanRecords ? deleteLoanData : deleteTransactions,
      );
  return true;
}

class _DeleteCheckboxRow extends StatelessWidget {
  const _DeleteCheckboxRow({
    required this.value,
    required this.onChanged,
    required this.label,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            children: [
              Checkbox(value: value, onChanged: (v) => onChanged(v ?? true)),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
