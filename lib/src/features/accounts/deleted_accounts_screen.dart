import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../common/route_scaffold.dart';
import '../home/home_screen.dart';
import '../transactions/transactions_screen.dart';

/// Lists accounts (including loans) deleted while they still had history and
/// lets the user restore them as active accounts or delete them permanently.
/// Tapping an account opens History filtered to its records.
class DeletedAccountsScreen extends ConsumerWidget {
  const DeletedAccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final deleted = state.accounts.where((a) => a.isDeleted).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return RouteScaffold(
      title: 'Deleted accounts',
      child: deleted.isEmpty
          ? const EmptyState(
              icon: Icons.restore_from_trash_outlined,
              title: 'No deleted accounts',
              body:
                  'Accounts and loans you delete while they have records appear here so you can restore them or delete them for good.',
            )
          : AppGroupedSection(
              header: 'Tap to see records · restore or delete for good',
              children: [
                for (var i = 0; i < deleted.length; i++) ...[
                  if (i > 0) const GlassDivider(),
                  _DeletedAccountTile(state: state, account: deleted[i]),
                ],
              ],
            ),
    );
  }
}

class _DeletedAccountTile extends ConsumerWidget {
  const _DeletedAccountTile({required this.state, required this.account});

  final LedgerState state;
  final Account account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balance = accountBalance(state, account);
    final scheme = Theme.of(context).colorScheme;
    return AppGroupedTile(
      key: ValueKey('deleted-account-${account.id}'),
      onTap: () => _openHistory(context, ref),
      leading: Icon(
        accountIcon(account),
        color: account.color ?? scheme.primary,
      ),
      title: Text(account.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: PrivacyText(
        '${accountTypeLabel(account.type)} · '
        '${formatMoney(balance, state.preferences.locale)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('purge-account-${account.id}'),
            tooltip: 'Delete permanently',
            visualDensity: VisualDensity.compact,
            color: scheme.error,
            icon: const Icon(Icons.delete_forever_outlined),
            onPressed: () => _purge(context, ref),
          ),
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            onPressed: () => _restore(context, ref),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }

  /// Shows every record of this account in History, clearing other filters
  /// so nothing from its past is hidden.
  void _openHistory(BuildContext context, WidgetRef ref) {
    ref.read(transactionsTypeFilterProvider.notifier).state = 'all';
    ref.read(transactionsDateFilterProvider.notifier).state = 'all';
    ref.read(transactionsStatusFilterProvider.notifier).state = 'all';
    ref.read(transactionsTagFilterProvider.notifier).state = 'all';
    ref.read(transactionsCategoryFilterProvider.notifier).state = {};
    ref.read(homeSelectedAccountProvider.notifier).state = account.id;
    context.go('/?tab=1');
  }

  Future<void> _purge(BuildContext context, WidgetRef ref) async {
    final records = state.transactions
        .where(
          (t) => t.accountId == account.id || t.counterAccountId == account.id,
        )
        .length;
    final recordLabel = records == 1 ? '1 record' : '$records records';
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete “${account.name}” permanently?',
      message:
          'This also deletes its $recordLabel, including transfers with other '
          'accounts and planned payments. Balances of linked accounts change. '
          'This cannot be undone.',
      confirmLabel: 'Delete forever',
      destructive: true,
      icon: Icons.delete_forever_outlined,
      confirmKey: const ValueKey('confirm-purge-account'),
    );
    if (!confirmed) return;
    await ref.read(ledgerProvider.notifier).purgeAccount(account.id);
    if (!context.mounted) return;
    showAppSnackBar(context, '${account.name} deleted permanently.');
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Restore “${account.name}”?',
      message:
          'It returns to your accounts${account.type == 'loan' ? ' and loans' : ''} with all its records. '
          'Paused planned payments stay paused until you resume them.',
      confirmLabel: 'Restore',
    );
    if (!confirmed) return;
    await ref.read(ledgerProvider.notifier).restoreAccount(account.id);
    if (!context.mounted) return;
    showAppSnackBar(context, '${account.name} restored.');
  }
}
