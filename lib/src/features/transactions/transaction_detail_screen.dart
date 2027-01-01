import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:g1455/g1455.dart' as g1455;

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../ledger/split_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../common/route_scaffold.dart';
import '../home/home_history_link.dart';
import 'attachment_thumbnail.dart';
import 'split_editor.dart';

class TransactionDetailScreen extends ConsumerStatefulWidget {
  const TransactionDetailScreen({required this.transactionId, super.key});

  final String transactionId;

  @override
  ConsumerState<TransactionDetailScreen> createState() =>
      _TransactionDetailScreenState();
}

class _TransactionDetailScreenState
    extends ConsumerState<TransactionDetailScreen> {
  bool _isAttaching = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final transaction = state.transactions.firstWhereOrNull(
      (record) => record.id == widget.transactionId,
    );
    if (transaction == null) {
      return RouteScaffold(
        title: 'Transaction detail',
        child: EmptyState(
          icon: Icons.receipt_long_outlined,
          title: 'Record not found',
          body:
              'The selected transaction is not available in your wallet data.',
          actionLabel: 'Back home',
          onAction: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/');
            }
          },
        ),
      );
    }
    final account = accountById(state, transaction.accountId);
    final counterAccount = accountById(state, transaction.counterAccountId);
    final category = categoryById(state, transaction.categoryId);
    final signedAmount = transaction.type == 'transfer'
        ? transaction.amount.amountMinor.abs()
        : transaction.type == 'adjustment'
        ? transaction.amount.amountMinor
        : incomeTypes.contains(transaction.type)
        ? transaction.amount.amountMinor
        : -transaction.amount.amountMinor.abs();
    final secondaryAmounts = _secondaryAmountLines(state, transaction);
    // The record editor has no "adjustment" type, so opening one there would
    // silently turn it into an expense or income. Delete undoes it instead.
    final isAdjustment = transaction.type == 'adjustment';
    VoidCallback? editAt(int tab) => isAdjustment
        ? null
        : () => context.push('/add?transactionId=${transaction.id}&tab=$tab');
    return RouteScaffold(
      title: 'Transaction detail',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.sm),
          child: g1455.GlassButtonGroup(
            finish: ref.watch(toolbarsGlassFinishProvider),
            items: [
              if (!isAdjustment)
                g1455.GlassToolbarItem(
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  label: 'Edit transaction',
                  onPressed: () =>
                      context.push('/add?transactionId=${transaction.id}'),
                ),
              g1455.GlassToolbarItem(
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.error,
                ),
                label: 'Delete transaction',
                onPressed: () => _confirmDelete(context, ref, transaction),
              ),
            ],
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Premium Hero Section
          _EditTapTarget(
            hint: 'Edit amount',
            onTap: editAt(0),
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.xl),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    (category?.color ?? Theme.of(context).colorScheme.primary)
                        .withAlphaFactor(0.2),
                    Theme.of(context).colorScheme.surface,
                  ],
                ),
                borderRadius: BorderRadius.circular(AppRadii.xl),
                border: Border.all(
                  color:
                      (category?.color ?? Theme.of(context).colorScheme.primary)
                          .withAlphaFactor(0.3),
                ),
              ),
              child: Column(
                children: [
                  Text(
                    hasActiveSplit(transaction)
                        ? 'Split · ${transaction.splits.length} categories'
                        : isAdjustment
                        ? 'Balance adjustment'
                        : category?.name ??
                              transactionTypeLabel(transaction.type),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  SizedBox(
                    width: double.infinity,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: PrivacyText(
                        formatMoney(
                          transaction.amount.copyWith(
                            amountMinor: signedAmount,
                          ),
                          state.preferences.locale,
                        ),
                        style: Theme.of(context).textTheme.displayMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w900,
                              color: amountColor(
                                context,
                                transaction.type == 'transfer'
                                    ? 0
                                    : signedAmount,
                              ),
                            ),
                      ),
                    ),
                  ),
                  for (final amountLine in secondaryAmounts)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xxs),
                      child: PrivacyText(
                        amountLine,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.lg),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface
                          .withAlphaFactor(0.5),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                    child: Text(
                      formatLedgerDate(
                        transaction.occurredAt,
                        state.preferences.locale,
                      ),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (transaction.locationLabel != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.place_outlined, size: 16),
                        const SizedBox(width: AppSpacing.xxs),
                        Flexible(
                          child: Text(
                            transaction.locationLabel!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const Gap(AppSpacing.lg),
          if (isAdjustment) ...[
            SectionCard(
              key: const ValueKey('adjustment-explainer'),
              title: 'About this adjustment',
              child: Text(
                'Added when the current balance of '
                '${account?.name ?? 'this account'} was set, to cover the '
                'difference from what 1Wallet had recorded. Past records and '
                'the opening balance were not changed. Delete it to undo.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const Gap(AppSpacing.lg),
          ],
          SectionCard(
            title: 'Movement',
            child: Column(
              children: [
                PremiumRow(
                  icon: account == null
                      ? Icons.wallet_outlined
                      : accountIcon(account),
                  title: account?.name ?? 'Missing account',
                  subtitle: account == null
                      ? null
                      : accountTypeLabel(account.type),
                  meta: account == null
                      ? null
                      : maskMoneyIfPrivate(
                          state,
                          formatMoney(
                            accountBalance(state, account),
                            state.preferences.locale,
                          ),
                        ),
                  iconColor: account?.color,
                  onTap: account == null
                      ? editAt(0)
                      : () =>
                            showInHistory(context, ref, accountId: account.id),
                ),
                if (counterAccount != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  PremiumRow(
                    icon: accountIcon(counterAccount),
                    title: counterAccount.name,
                    subtitle: transaction.type == 'card_payment'
                        ? 'Card paid'
                        : 'Counter account',
                    meta: maskMoneyIfPrivate(
                      state,
                      formatMoney(
                        accountBalance(state, counterAccount),
                        state.preferences.locale,
                      ),
                    ),
                    iconColor: counterAccount.color,
                    onTap: () => showInHistory(
                      context,
                      ref,
                      accountId: counterAccount.id,
                    ),
                  ),
                ],
                if (category != null && !hasActiveSplit(transaction)) ...[
                  const SizedBox(height: AppSpacing.sm),
                  PremiumRow(
                    icon: categoryIcon(category),
                    title: category.name,
                    subtitle: categoryPath(state, category),
                    iconColor: category.color,
                    onTap: () =>
                        showInHistory(context, ref, categoryIds: {category.id}),
                  ),
                ],
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          if (splittableTransactionTypes.contains(transaction.type)) ...[
            TransactionSplitCard(transaction: transaction),
            const Gap(AppSpacing.lg),
          ],
          SectionCard(
            title: 'Details',
            child: Column(
              children: [
                _EditTapTarget(
                  hint: 'Edit date',
                  onTap: editAt(1),
                  child: InfoRow(
                    label: 'Date',
                    value: formatLedgerDate(
                      transaction.occurredAt,
                      state.preferences.locale,
                    ),
                    icon: Icons.calendar_month_outlined,
                  ),
                ),
                _EditTapTarget(
                  hint: 'Edit time',
                  onTap: editAt(1),
                  child: InfoRow(
                    label: 'Time',
                    value: DateFormat.jm(
                      state.preferences.locale.replaceAll('_', '-'),
                    ).format(transaction.occurredAt.toLocal()),
                    icon: Icons.schedule_outlined,
                  ),
                ),
                if (transaction.originalFxRate != null)
                  InfoRow(
                    label: 'Original FX rate',
                    value: transaction.originalFxRate!.toStringAsFixed(6),
                    icon: Icons.currency_exchange_outlined,
                  ),
                if (transaction.fxRate != null)
                  InfoRow(
                    label: 'FX rate',
                    value: transaction.fxRate!.toStringAsFixed(6),
                    icon: Icons.currency_exchange_outlined,
                  ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Notes',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _EditTapTarget(
                  hint: 'Edit notes',
                  onTap: editAt(1),
                  child: Text(
                    transaction.notes ?? 'No notes added.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ],
            ),
          ),
          if (transaction.tags.isNotEmpty) ...[
            const Gap(AppSpacing.lg),
            SectionCard(
              title: 'Tags',
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final tag in transaction.tags)
                    InkWell(
                      onTap: () => showInHistory(context, ref, tag: tag),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outlineVariant
                                .withValues(alpha: 0.4),
                            width: 0.5,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xxs,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.tag_rounded,
                                size: 14,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: AppSpacing.xxs),
                              Text(
                                tag.replaceAll('#', '').trim(),
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurface,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Receipts',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    g1455.GlassButtonGroup(
                      finish: ref.watch(toolbarsGlassFinishProvider),
                      items: [
                        g1455.GlassToolbarItem(
                          icon: _isAttaching
                              ? const AppInlineSpinner(size: 16)
                              : Icon(
                                  Icons.camera_alt_outlined,
                                  size: 20,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurface,
                                ),
                          label: 'Scan receipt',
                          onPressed: _isAttaching
                              ? null
                              : () => _attachReceipt(
                                  transaction,
                                  ImageSource.camera,
                                ),
                        ),
                        g1455.GlassToolbarItem(
                          icon: _isAttaching
                              ? const AppInlineSpinner(size: 16)
                              : Icon(
                                  Icons.image_outlined,
                                  size: 20,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurface,
                                ),
                          label: 'Photo from gallery',
                          onPressed: _isAttaching
                              ? null
                              : () => _attachReceipt(
                                  transaction,
                                  ImageSource.gallery,
                                ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (transaction.attachments.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final attachment in transaction.attachments)
                        AttachmentThumbnail(
                          attachment: attachment,
                          showDelete: true,
                          onDelete: () async {
                            final confirmed = await showAppConfirmDialog(
                              context,
                              title: 'Delete photo',
                              message: 'Are you sure you want to delete this attachment?',
                              confirmLabel: 'Delete',
                              destructive: true,
                            );
                            if (confirmed == true && mounted) {
                              await ref
                                  .read(ledgerProvider.notifier)
                                  .removeAttachment(
                                    transaction.id,
                                    attachment.id,
                                  );
                            }
                          },
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _attachReceipt(
    TransactionRecord transaction,
    ImageSource source,
  ) async {
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: source,
      maxWidth: 1920,
      maxHeight: 1920,
      imageQuality: 85,
    );
    if (file == null) return;

    setState(() => _isAttaching = true);
    try {
      final attachment = TransactionAttachment(
        id: 'att-${DateTime.now().millisecondsSinceEpoch}',
        source: source == ImageSource.camera ? 'camera' : 'library',
        name: file.name,
        uri: file.path,
      );
      await ref
          .read(ledgerProvider.notifier)
          .addAttachment(transaction.id, attachment);
    } catch (e) {
      debugPrint('Could not attach the receipt: $e');
    } finally {
      if (mounted) setState(() => _isAttaching = false);
    }
  }

  List<String> _secondaryAmountLines(
    LedgerState state,
    TransactionRecord transaction,
  ) {
    final lines = <String>[];
    if (transaction.originalAmount != null &&
        !_sameMoney(transaction.originalAmount!, transaction.amount)) {
      lines.add(
        'Original ${formatMoney(transaction.originalAmount!, state.preferences.locale)}',
      );
    }
    if (transaction.counterAmount != null &&
        !_sameMoney(transaction.counterAmount!, transaction.amount)) {
      lines.add(
        'Received ${formatMoney(transaction.counterAmount!, state.preferences.locale)}',
      );
    }
    return lines;
  }

  bool _sameMoney(Money left, Money right) {
    return left.amountMinor == right.amountMinor &&
        left.currency == right.currency;
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TransactionRecord transaction,
  ) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete record?',
      message:
          'This will permanently delete this record. This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed) return;
    await ref.read(ledgerProvider.notifier).deleteTransaction(transaction.id);
    if (!context.mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }
}

extension _FirstWhereOrNull<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T value) test) {
    for (final value in this) {
      if (test(value)) return value;
    }
    return null;
  }
}

/// Tap-to-edit area announced as a button with an "Edit …" hint and a
/// 48dp minimum height. Without [onTap] it is plain, read-only content.
class _EditTapTarget extends StatelessWidget {
  const _EditTapTarget({
    required this.hint,
    required this.onTap,
    required this.child,
  });

  final String hint;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return child;
    return Semantics(
      container: true,
      button: true,
      hint: hint,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: child,
          ),
        ),
      ),
    );
  }
}
