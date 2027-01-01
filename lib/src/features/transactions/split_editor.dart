import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_glass_page.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../common/category_hierarchy_picker.dart';
import '../common/minor_units_input.dart';
import '../common/route_scaffold.dart';
import '../home/home_history_link.dart';

/// Opens the split editor for a record of [totalMinor] units of [currency].
///
/// Returns the lines to store, or `null` when the user backs out. Two or more
/// lines always sum to [totalMinor]; a single line means "no split, use this
/// category"; an empty list means "no split, keep the record's category".
Future<List<TransactionSplit>?> showSplitEditor({
  required BuildContext context,
  required LedgerState state,
  required int totalMinor,
  required String currency,
  required List<TransactionSplit> initialLines,
  String? fallbackCategoryId,
}) {
  return Navigator.of(context).push<List<TransactionSplit>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => AppGlassPage(
        child: SplitEditorScreen(
          totalMinor: totalMinor,
          currency: currency,
          initialLines: initialLines,
          fallbackCategoryId: fallbackCategoryId,
        ),
      ),
    ),
  );
}

class _LineDraft {
  _LineDraft({this.categoryId, String amount = '', String note = ''})
    : amount = TextEditingController(text: amount),
      note = TextEditingController(text: note);

  static var _nextKey = 0;

  final key = _nextKey++;
  String? categoryId;
  final TextEditingController amount;
  final TextEditingController note;

  void dispose() {
    amount.dispose();
    note.dispose();
  }
}

/// Spreads one expense or income over several categories. Amounts are typed
/// in the record's account currency and checked with integer minor units.
class SplitEditorScreen extends ConsumerStatefulWidget {
  const SplitEditorScreen({
    super.key,
    required this.totalMinor,
    required this.currency,
    required this.initialLines,
    this.fallbackCategoryId,
  });

  final int totalMinor;
  final String currency;
  final List<TransactionSplit> initialLines;
  final String? fallbackCategoryId;

  @override
  ConsumerState<SplitEditorScreen> createState() => _SplitEditorScreenState();
}

class _SplitEditorScreenState extends ConsumerState<SplitEditorScreen> {
  final _lines = <_LineDraft>[];
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialLines.length >= 2) {
      for (final line in widget.initialLines) {
        _lines.add(
          _LineDraft(
            categoryId: line.categoryId,
            amount: minorUnitsInputText(line.amountMinor, widget.currency),
            note: line.note ?? '',
          ),
        );
      }
    } else {
      _lines
        ..add(_LineDraft(categoryId: widget.fallbackCategoryId))
        ..add(_LineDraft());
    }
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  int? _amountOf(_LineDraft line) =>
      parseMinorUnitsInput(line.amount.text, widget.currency);

  int get _assignedMinor =>
      _lines.fold(0, (sum, line) => sum + (_amountOf(line) ?? 0));

  int get _remainderMinor => widget.totalMinor - _assignedMinor;

  void _addLine() => setState(() {
    _lines.add(_LineDraft());
    _error = null;
  });

  void _removeLine(_LineDraft line) => setState(() {
    _lines.remove(line);
    line.dispose();
    _error = null;
  });

  /// Puts the unassigned amount on the first empty line, or else on the last
  /// line, as long as that line stays above zero.
  void _fillRemainder() {
    final remainder = _remainderMinor;
    if (remainder == 0 || _lines.isEmpty) return;
    final target = _lines.firstWhere(
      (line) => (_amountOf(line) ?? 0) == 0,
      orElse: () => _lines.last,
    );
    final next = (_amountOf(target) ?? 0) + remainder;
    if (next <= 0) return;
    setState(() {
      target.amount.text = minorUnitsInputText(next, widget.currency);
      _error = null;
    });
  }

  Future<void> _pickCategory(LedgerState state, _LineDraft line) async {
    final picked = await showCategoryHierarchyPicker(
      context: context,
      state: state,
      selectedCategoryId: line.categoryId,
      title: 'Line category',
    );
    if (picked != null && mounted) {
      setState(() {
        line.categoryId = picked;
        _error = null;
      });
    }
  }

  void _save() {
    if (_lines.isEmpty) {
      Navigator.of(context).pop(const <TransactionSplit>[]);
      return;
    }
    if (_lines.length == 1) {
      final categoryId = _lines.single.categoryId;
      if (categoryId == null) {
        setState(() => _error = 'Choose a category for the line.');
        return;
      }
      Navigator.of(context).pop([
        TransactionSplit(
          categoryId: categoryId,
          amountMinor: widget.totalMinor,
        ),
      ]);
      return;
    }
    if (_lines.any((line) => _amountOf(line) == null)) {
      setState(() => _error = 'Enter every amount as a number.');
      return;
    }
    final lines = [
      for (final line in _lines)
        TransactionSplit(
          categoryId: line.categoryId ?? '',
          amountMinor: _amountOf(line)!,
          note: line.note.text.trim().isEmpty ? null : line.note.text.trim(),
        ),
    ];
    final error = splitLinesError(lines, widget.totalMinor);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(lines);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final remainder = _remainderMinor;
    return RouteScaffold(
      title: 'Split record',
      hasDrawer: false,
      leading: HeaderIconButton(
        icon: Icons.close_rounded,
        semanticLabel: 'Cancel split',
        tooltip: 'Cancel',
        onPressed: () => Navigator.of(context).pop(),
      ),
      actions: [HeaderSaveAction(onPressed: () async => _save())],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SplitRemainderPanel(
            state: state,
            totalMinor: widget.totalMinor,
            remainderMinor: remainder,
            currency: widget.currency,
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                key: const ValueKey('split-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          for (final (index, line) in _lines.indexed) ...[
            _SplitLineCard(
              key: ValueKey('split-line-${line.key}'),
              index: index,
              state: state,
              line: line,
              currency: widget.currency,
              invalidAmount: _amountOf(line) == null,
              onPickCategory: () => _pickCategory(state, line),
              onRemove: () => _removeLine(line),
              onChanged: () => setState(() => _error = null),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          AppActionGroup(
            children: [
              AppActionButton(
                key: const ValueKey('split-add-line'),
                label: 'Add line',
                icon: Icons.add_rounded,
                compact: true,
                onPressed: _addLine,
              ),
              AppActionButton(
                key: const ValueKey('split-fill-remainder'),
                label: 'Fill remainder',
                icon: Icons.playlist_add_check_rounded,
                compact: true,
                enabled: remainder != 0 && _lines.isNotEmpty,
                onPressed: remainder != 0 && _lines.isNotEmpty
                    ? _fillRemainder
                    : null,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            _lines.length < 2
                ? 'With one line or none the record is not split. Save to '
                      'keep it as a normal record.'
                : 'Lines must add up exactly to the record amount. The '
                      'account balance uses the record amount once; reports '
                      'and budgets use each line.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// The record amount and what is still unassigned, in minor units.
class SplitRemainderPanel extends StatelessWidget {
  const SplitRemainderPanel({
    super.key,
    required this.state,
    required this.totalMinor,
    required this.remainderMinor,
    required this.currency,
  });

  final LedgerState state;
  final int totalMinor;
  final int remainderMinor;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (remainderMinor) {
      0 => ('Fully assigned', MetricTone.positive),
      > 0 => ('Left to assign', MetricTone.warning),
      _ => ('Over by', MetricTone.danger),
    };
    return Semantics(
      liveRegion: true,
      child: AppMetricRow(
        children: [
          MetricTile(
            label: 'Record amount',
            value: formatMinorUnits(state, totalMinor, currency),
            icon: Icons.receipt_long_outlined,
            compact: true,
          ),
          MetricTile(
            key: const ValueKey('split-remainder'),
            label: label,
            value: formatMinorUnits(state, remainderMinor.abs(), currency),
            icon: remainderMinor == 0
                ? Icons.check_circle_outline_rounded
                : Icons.pending_outlined,
            tone: tone,
            compact: true,
          ),
        ],
      ),
    );
  }
}

class _SplitLineCard extends StatelessWidget {
  const _SplitLineCard({
    super.key,
    required this.index,
    required this.state,
    required this.line,
    required this.currency,
    required this.invalidAmount,
    required this.onPickCategory,
    required this.onRemove,
    required this.onChanged,
  });

  final int index;
  final LedgerState state;
  final _LineDraft line;
  final String currency;
  final bool invalidAmount;
  final VoidCallback onPickCategory;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final category = categoryById(state, line.categoryId);
    return AppPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Line ${index + 1}',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              HeaderIconButton(
                key: ValueKey('split-remove-$index'),
                icon: Icons.remove_circle_outline_rounded,
                tooltip: 'Remove line',
                semanticLabel: 'Remove line ${index + 1}',
                destructive: true,
                onPressed: onRemove,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          PremiumRow(
            key: ValueKey('split-category-$index'),
            icon: category == null
                ? Icons.category_outlined
                : categoryIcon(category),
            iconColor: category?.color,
            title: category?.name ?? 'Choose category',
            subtitle: category == null ? null : categoryPath(state, category),
            compact: true,
            onTap: onPickCategory,
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            key: ValueKey('split-amount-$index'),
            controller: line.amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => onChanged(),
            decoration: InputDecoration(
              labelText: 'Amount',
              suffixText: currency,
              errorText: invalidAmount ? 'Enter a number' : null,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            key: ValueKey('split-note-$index'),
            controller: line.note,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
        ],
      ),
    );
  }
}

/// Read-only list of split lines with the unassigned remainder, plus an
/// action to edit the split. Used by the record editor and the detail page.
class SplitLinesSummary extends ConsumerWidget {
  const SplitLinesSummary({
    super.key,
    required this.lines,
    required this.totalMinor,
    required this.currency,
    required this.onEdit,
    this.linkToHistory = false,
  });

  final List<TransactionSplit> lines;
  final int totalMinor;
  final String currency;
  final VoidCallback onEdit;

  /// Tapping a line opens history filtered to its category.
  final bool linkToHistory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final split = lines.length >= 2;
    final remainder = splitRemainderMinor(lines, totalMinor);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (split) ...[
          for (final (index, line) in lines.indexed) ...[
            if (index > 0) const SizedBox(height: AppSpacing.xs),
            Builder(
              builder: (context) {
                final category = categoryById(state, line.categoryId);
                return PremiumRow(
                  key: ValueKey('split-summary-$index'),
                  icon: category == null
                      ? Icons.category_outlined
                      : categoryIcon(category),
                  iconColor: category?.color,
                  title: category?.name ?? 'Deleted category',
                  subtitle: line.note,
                  meta: formatMinorUnits(state, line.amountMinor, currency),
                  compact: true,
                  showDisclosure: linkToHistory,
                  onTap: linkToHistory && category != null
                      ? () => showInHistory(
                          context,
                          ref,
                          categoryIds: {category.id},
                        )
                      : onEdit,
                );
              },
            ),
          ],
          if (remainder != 0) ...[
            const SizedBox(height: AppSpacing.xs),
            MaskedAmountText(
              remainder > 0
                  ? '${formatMinorUnits(state, remainder, currency)} not '
                        'assigned yet'
                  : 'Lines exceed the record by '
                        '${formatMinorUnits(state, -remainder, currency)}',
              key: const ValueKey('split-summary-remainder'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const ValueKey('split-edit'),
            // Accent text on the accent-tinted glass pill is only 3.76:1 in
            // light theme; the on-container tone keeps the accent hue at
            // readable contrast in both themes.
            style: AppButtonStyles.compact(context).merge(
              TextButton.styleFrom(
                foregroundColor: scheme.onPrimaryContainer,
              ),
            ),
            onPressed: onEdit,
            child: AppButtonLabel(
              icon: Icons.call_split_rounded,
              label: split ? 'Edit split' : 'Split',
            ),
          ),
        ),
      ],
    );
  }
}

/// The "Split" section of the transaction detail page: shows the lines of a
/// split expense or income and edits them in place.
class TransactionSplitCard extends ConsumerStatefulWidget {
  const TransactionSplitCard({super.key, required this.transaction});

  final TransactionRecord transaction;

  @override
  ConsumerState<TransactionSplitCard> createState() =>
      _TransactionSplitCardState();
}

class _TransactionSplitCardState extends ConsumerState<TransactionSplitCard> {
  String? _error;

  Future<void> _edit() async {
    final transaction = widget.transaction;
    final state = ref.read(ledgerProvider);
    final lines = await showSplitEditor(
      context: context,
      state: state,
      totalMinor: transaction.amount.amountMinor.abs(),
      currency: transaction.amount.currency,
      initialLines: transaction.splits,
      fallbackCategoryId: transaction.categoryId,
    );
    if (lines == null || !mounted) return;
    try {
      await ref
          .read(ledgerProvider.notifier)
          .setTransactionSplits(transaction.id, lines);
      if (mounted) setState(() => _error = null);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _error = '${error.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final transaction = widget.transaction;
    final split = transaction.splits.length >= 2;
    return SectionCard(
      key: const ValueKey('transaction-split-card'),
      title: 'Split',
      subtitle: split
          ? '${transaction.splits.length} categories'
          : 'Spread this record over several categories',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SplitLinesSummary(
            lines: transaction.splits,
            totalMinor: transaction.amount.amountMinor.abs(),
            currency: transaction.amount.currency,
            onEdit: _edit,
            linkToHistory: true,
          ),
          if (_error != null)
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}
