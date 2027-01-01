import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../utils/number_formatter.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import 'account_action_error.dart';

/// Asks for the balance the user really has and records the difference as a
/// dated adjustment. The opening balance and history are never rewritten.
Future<void> showReconcileBalanceDialog(
  BuildContext context,
  WidgetRef ref,
  Account account,
) async {
  final actual = await showDialog<Money>(
    context: context,
    builder: (_) => ReconcileBalanceDialog(accountId: account.id),
  );
  if (actual == null || !context.mounted) return;
  try {
    await ref
        .read(ledgerProvider.notifier)
        .reconcileAccountBalance(accountId: account.id, actual: actual);
  } catch (error) {
    debugPrint('Reconcile failed: ${error.runtimeType}');
    if (context.mounted) {
      await showAccountActionError(
        context,
        title: 'Balance not updated',
        error: error,
      );
    }
  }
}

/// "Last reconciled" text for [account], or null when it never was.
String? lastReconciledLabel(Account account, String locale) {
  final at = account.lastReconciledAt;
  if (at == null) return null;
  return DateFormat.yMMMd(locale.replaceAll('_', '-')).format(at.toLocal());
}

class ReconcileBalanceDialog extends ConsumerStatefulWidget {
  const ReconcileBalanceDialog({required this.accountId, super.key});

  final String accountId;

  @override
  ConsumerState<ReconcileBalanceDialog> createState() =>
      _ReconcileBalanceDialogState();
}

class _ReconcileBalanceDialogState
    extends ConsumerState<ReconcileBalanceDialog> {
  final _amountController = TextEditingController();
  String? _currency;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final account = accountById(state, widget.accountId);
    if (account == null) return const SizedBox.shrink();
    final locale = state.preferences.locale;
    final currencies = account.type == 'cash'
        ? (cashHeldCurrenciesForAccount(state, account).toList()..sort())
        : [account.currency.toUpperCase()];
    final currency = currencies.contains(_currency)
        ? _currency!
        : account.currency.toUpperCase();
    final recorded = LedgerController.reconcileBaseline(
      state,
      account,
      currency,
    );
    final typedMinor = parseDecimalMinorUnits(
      _amountController.text,
      minorUnits(currency),
    );
    final hasAmount = _amountController.text.trim().isNotEmpty;
    final valid = hasAmount && typedMinor != null;
    final difference = valid ? typedMinor - recorded.amountMinor : null;
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final reconciled = account.reconciledAt[currency];

    String money(int minor) => maskMoneyIfPrivate(
      state,
      formatMoney(Money(amountMinor: minor, currency: currency), locale),
    );

    return AlertDialog(
      title: const Text('Set current balance'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Enter what ${account.name} really holds today. The difference '
              'is added as a balance adjustment; past records and the '
              'opening balance stay as they are.',
              style: text.bodySmall?.copyWith(color: muted),
            ),
            if (currencies.length > 1) ...[
              const SizedBox(height: AppSpacing.md),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: GlassDropdownPill<String>(
                  key: const ValueKey('reconcile-currency'),
                  value: currency,
                  semanticLabel: 'Currency',
                  icon: Icons.payments_outlined,
                  options: [
                    for (final code in currencies)
                      GlassDropdownOption(code, code),
                  ],
                  onChanged: (code) => setState(() {
                    _currency = code;
                    _amountController.clear();
                  }),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            // A plain row: InfoRow's LayoutBuilder can't size inside a dialog.
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Balance in 1Wallet',
                    style: text.bodyMedium?.copyWith(color: muted),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                MaskedAmountText(
                  money(recorded.amountMinor),
                  key: const ValueKey('reconcile-recorded'),
                  style: text.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('reconcile-amount'),
              controller: _amountController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]')),
              ],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Actual balance ($currency)',
                prefixIcon: const Icon(Icons.edit_outlined),
                errorText: hasAmount && typedMinor == null
                    ? 'Enter an amount like 1250.50'
                    : null,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            MaskedAmountText(
              key: const ValueKey('reconcile-difference'),
              switch (difference) {
                null => 'Use a negative amount for money you owe.',
                0 => 'Matches 1Wallet. It will be marked as reconciled.',
                final diff =>
                  'Adds an adjustment of '
                      '${diff > 0 ? '+' : '−'}${money(diff.abs())}.',
              },
              style: text.bodySmall?.copyWith(color: muted),
            ),
            if (reconciled != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Last reconciled '
                '${DateFormat.yMMMd(locale.replaceAll('_', '-')).format(reconciled.toLocal())}',
                style: text.bodySmall?.copyWith(color: muted),
              ),
            ],
          ],
        ),
      ),
      actions: appDialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-reconcile'),
          onPressed: valid
              ? () =>
                    Navigator.of(context)
                        .pop(Money(amountMinor: typedMinor, currency: currency))
              : null,
          child: const Text('Save'),
        ),
      ]),
    );
  }
}
