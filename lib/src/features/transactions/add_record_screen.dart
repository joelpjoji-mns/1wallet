import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:g1455/g1455.dart' as g1455;
import 'package:intl/intl.dart' hide TextDirection;
import 'package:image_picker/image_picker.dart';

import '../capture/receipt_ocr.dart';
import 'add_record_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../capture/message_parser.dart';
import '../../utils/recurrence_utils.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../utils/number_formatter.dart';
import '../../widgets/privacy_text.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import '../common/category_hierarchy_picker.dart';
import '../common/full_screen_picker.dart';
import '../onboarding/guided_editor_overlay.dart';
import 'attachment_thumbnail.dart';
import 'split_editor.dart';

class AddRecordScreen extends ConsumerStatefulWidget {
  const AddRecordScreen({
    super.key,
    this.transactionId,
    this.initialAccountId,
    this.initialCounterAccountId,
    this.plannedId,
    this.captureCandidateId,
    this.initialTab = 0,
    this.initialType,
    this.initialAmountMinor,
    this.initialNotes,
    this.autoScan = false,
  });

  final String? transactionId;
  final String? initialAccountId;
  final String? initialCounterAccountId;
  final String? plannedId;
  final String? captureCandidateId;
  final int initialTab;
  final String? initialType;
  final int? initialAmountMinor;
  final String? initialNotes;
  final bool autoScan;

  @override
  ConsumerState<AddRecordScreen> createState() => _AddRecordScreenState();
}

class _AddRecordScreenState extends ConsumerState<AddRecordScreen> {
  final _discoverySelectorsKey = GlobalKey();
  var _type = 'expense';
  var _amount = '0';
  var _expression = '';
  int _activeField = 0; // 0 = main, 1 = local, 2 = counter
  String _localAmount = '';
  String _localExpression = '';
  String _counterAmount = '';
  String _counterExpression = '';
  String? _transactionCurrency;
  String? _accountId;
  String? _counterAccountId;
  String? _categoryId;
  String? _loadedTransactionId;
  final _notesController = TextEditingController();
  final _notesFocusNode = FocusNode();
  final _tags = <String>[];
  final _tagInputController = TextEditingController();
  final _tagFocusNode = FocusNode();
  final _locationController = TextEditingController();
  final _paymentMethodController = TextEditingController();
  final _localAmountController = TextEditingController();
  final _counterAmountController = TextEditingController();
  final _charges = <_ChargeDraft>[];
  // Split lines in the account currency; fewer than two means no split.
  var _splits = <TransactionSplit>[];
  DateTime _occurredAt = DateTime.now();
  bool _isScanning = false;
  bool _isSaving = false;
  bool _saved = false;
  String? _saveError;
  bool _localAmountEdited = false;
  bool _counterAmountEdited = false;
  bool _localAmountManuallyEdited = false;
  bool _counterAmountManuallyEdited = false;
  double? _loadedLocalRatio;
  double? _loadedCounterRatio;
  String? _status;
  final _attachments = <TransactionAttachment>[];

  @override
  void initState() {
    super.initState();
    if (widget.initialType != null &&
        (widget.initialType == 'expense' ||
            widget.initialType == 'income' ||
            widget.initialType == 'transfer' ||
            widget.initialType == 'loan_repayment' ||
            widget.initialType == 'card_payment')) {
      _type = widget.initialType!;
    }
    _accountId = widget.initialAccountId;
    if (widget.initialCounterAccountId != null) {
      _counterAccountId = widget.initialCounterAccountId;
    }
    final initialAmountMinor = widget.initialAmountMinor;
    if (initialAmountMinor != null && initialAmountMinor > 0) {
      final amountCurrency = accountById(
        ref.read(ledgerProvider),
        _counterAccountId ?? _accountId,
      )?.currency;
      _amount = _formatAmountInput(initialAmountMinor, amountCurrency);
    }
    final initialNotes = widget.initialNotes?.trim();
    if (initialNotes != null && initialNotes.isNotEmpty) {
      _notesController.text = initialNotes;
    }
    _tagFocusNode.addListener(_onTagFocusChanged);
    if (widget.autoScan) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scanReceipt(ImageSource.camera);
      });
    }
  }

  void _triggerTagOptions() {
    _tagFocusNode.requestFocus();
    if (_tags.isEmpty) {
      _tagInputController.value = const TextEditingValue(
        text: ' ',
        selection: TextSelection.collapsed(offset: 1),
      );
      _tagInputController.value = const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }
  }

  void _onTagFocusChanged() {
    if (mounted) setState(() {});
  }

  double _computeTagRemainingWidth(
    List<String> tags,
    double maxWidth,
    TextStyle? style,
  ) {
    if (!maxWidth.isFinite || maxWidth <= 0) return 180.0;
    if (tags.isEmpty) return maxWidth;
    const spacing = AppSpacing.xs;
    double availableOnLine = maxWidth;

    for (final tag in tags) {
      final tp = TextPainter(
        text: TextSpan(text: tag, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final chipWidth = tp.width + 42.0;

      if (availableOnLine >= chipWidth + spacing) {
        availableOnLine -= (chipWidth + spacing);
      } else {
        availableOnLine = maxWidth - (chipWidth + spacing);
      }
    }

    return availableOnLine > 0 ? availableOnLine : 0;
  }

  @override
  void dispose() {
    _notesController.dispose();
    _notesFocusNode.dispose();
    _tagFocusNode.removeListener(_onTagFocusChanged);
    _tagInputController.dispose();
    _tagFocusNode.dispose();
    _locationController.dispose();
    _paymentMethodController.dispose();
    _localAmountController.dispose();
    _counterAmountController.dispose();
    for (final charge in _charges) {
      charge.dispose();
    }
    super.dispose();
  }

  List<String> _recentNotes(List<TransactionRecord> transactions) {
    final sorted = [...transactions]
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final seen = <String>{};
    final result = <String>[];
    for (final transaction in sorted) {
      if (transaction.status == 'scheduled' || transaction.status == 'paused') {
        continue;
      }
      final note = transaction.notes?.trim() ?? '';
      if (note.isEmpty) continue;
      final key = note.toLowerCase();
      if (seen.contains(key)) continue;
      seen.add(key);
      result.add(note);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final uniqueNotes = _recentNotes(state.transactions);
    final allTags = collectLedgerTags(state);
    final editingTransaction = widget.transactionId == null
        ? null
        : state.transactions.firstWhereOrNull(
            (transaction) => transaction.id == widget.transactionId,
          );
    final plannedTransaction = widget.plannedId == null
        ? null
        : state.transactions.firstWhereOrNull(
            (transaction) => transaction.id == widget.plannedId,
          );
    final captureCandidate = widget.captureCandidateId == null
        ? null
        : state.captureCandidates.firstWhereOrNull(
            (c) => c.id == widget.captureCandidateId,
          );
    _syncDrafts(
      editingTransaction,
      plannedTransaction,
      captureCandidate,
      state,
    );
    _syncInitialPaymentMethod(
      state,
      editingTransaction ?? plannedTransaction ?? captureCandidate,
    );
    _clearInvalidCategory(state, editingTransaction ?? plannedTransaction);
    final sourceAccount = accountById(state, _accountId);
    final counterAccount = accountById(state, _counterAccountId);
    final category = categoryById(state, _categoryId);
    final tone = _toneColor(context, _type);

    final txCurrency =
        _transactionCurrency ??
        sourceAccount?.currency ??
        state.preferences.baseCurrency;
    final isForeign =
        txCurrency.toUpperCase() !=
        (sourceAccount?.currency.toUpperCase() ??
            state.preferences.baseCurrency.toUpperCase());
    final isCrossTransfer =
        (_type == 'transfer' ||
            _type == 'loan_repayment' ||
            _type == 'card_payment') &&
        counterAccount != null &&
        counterAccount.currency.toUpperCase() !=
            (sourceAccount?.currency.toUpperCase() ??
                state.preferences.baseCurrency.toUpperCase());
    final isSameCounterCurrency =
        isCrossTransfer &&
        txCurrency.toUpperCase() == counterAccount.currency.toUpperCase();
    final effectiveActiveField = switch (_activeField) {
      1 => isForeign ? 1 : 0,
      2 => (isCrossTransfer && !isSameCounterCurrency) ? 2 : 0,
      _ => 0,
    };
    _syncConvertedAmountDraft(
      state: state,
      sourceAccount: sourceAccount,
      counterAccount: counterAccount,
      txCurrency: txCurrency,
      isForeign: isForeign,
      isCrossTransfer: isCrossTransfer,
    );

    return GlassIsolationScope(
      defaultQuality: GlassQuality.premium,
      child: DefaultTabController(
        key: ValueKey(widget.initialTab),
        length: 2,
        initialIndex: widget.initialTab,
        child: RouteScaffold(
          title: editingTransaction == null ? 'Add record' : 'Edit record',
          overlay:
              widget.transactionId == null &&
                  widget.plannedId == null &&
                  widget.captureCandidateId == null &&
                  !widget.autoScan
              ? GuidedEditorOverlay(
                  target: _discoverySelectorsKey,
                  feature: 'guide-record',
                  step: 2,
                  title: 'Try a real record',
                  message: 'Choose a type, enter an amount, and select an account and category. Saving adds this record to your wallet; go back to cancel.',
                )
              : null,
          hasDrawer: false,
          leading: HeaderIconButton(
            icon: Icons.arrow_back_rounded,
            semanticLabel: 'Back',
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/');
              }
            },
          ),
          actions: [
            HeaderIconButton(
              icon: Icons.camera_alt_outlined,
              loading: _isScanning,
              semanticLabel: 'Scan receipt',
              tooltip: 'Scan receipt',
              onPressed: _isScanning
                  ? null
                  : () => _scanReceipt(ImageSource.camera),
            ),
            HeaderSaveAction(isSaving: _isSaving, onPressed: _saveRecord),
          ],
          scrollView: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: AppSpacing.xs),
                    if (widget.captureCandidateId != null &&
                        // Saving marks the alert approved; don't warn about
                        // our own change while this screen closes.
                        !_isSaving &&
                        !_saved &&
                        (captureCandidate == null ||
                            captureCandidate.status != 'pending')) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          0,
                          AppSpacing.md,
                          AppSpacing.sm,
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(AppSpacing.sm),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .errorContainer,
                              borderRadius: BorderRadius.circular(AppRadii.md),
                            ),
                            child: Text(
                              captureCandidate == null
                                  ? 'This alert was already removed or handled. Saving will create a new record.'
                                  : 'This alert is already ${captureCandidate.status}. Saving will create a separate record without changing its status.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onErrorContainer,
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (_saveError != null) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          0,
                          AppSpacing.md,
                          AppSpacing.sm,
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(AppSpacing.sm),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .errorContainer,
                              borderRadius: BorderRadius.circular(AppRadii.md),
                            ),
                            child: Text(
                              _saveError!,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onErrorContainer,
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      child: AddRecordTypeTabs(
                        value: _type,
                        onChanged: (value) => setState(() {
                          _type = value;
                          if (value == 'transfer') {
                            _categoryId = null;
                          }
                          if (value != 'transfer' &&
                              value != 'loan_repayment' &&
                              value != 'card_payment') {
                            _counterAccountId = null;
                            _resetCounterDraft();
                          }
                        }),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                      child: GlassTabSegmentedControl(
                        height: 40,
                        segments: [
                          GlassSegment(
                            label: 'Keypad',
                            icon: Icon(Icons.dialpad_rounded),
                          ),
                          GlassSegment(
                            label: 'Details',
                            icon: Icon(Icons.notes_rounded),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.md,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(AppRadii.lg),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (effectiveActiveField == 1)
                              Text(
                                'Amount charged in ${sourceAccount?.currency ?? ""}',
                                textAlign: TextAlign.right,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: tone,
                                      fontWeight: FontWeight.w700,
                                    ),
                              )
                            else if (effectiveActiveField == 2)
                              Text(
                                'Amount received in ${counterAccount?.currency ?? ""}',
                                textAlign: TextAlign.right,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: tone,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Builder(
                                        builder: (context) {
                                          final displayAmount =
                                              effectiveActiveField == 0
                                              ? _amount
                                              : effectiveActiveField == 1
                                              ? _localAmount
                                              : effectiveActiveField == 2
                                              ? _counterAmount
                                              : '0';
                                          final displayExpression =
                                              effectiveActiveField == 0
                                              ? _expression
                                              : effectiveActiveField == 1
                                              ? _localExpression
                                              : effectiveActiveField == 2
                                              ? _counterExpression
                                              : '';
                                          final fullText =
                                              displayExpression +
                                              (displayAmount.isEmpty
                                                  ? '0'
                                                  : displayAmount);
                                          // Only prepend the expense/transfer minus
                                          // sign when the calculation isn't already
                                          // showing one (e.g. from a negated entry
                                          // via +/- or a negative running total),
                                          // to avoid a confusing "--12" display.
                                          final needsMinusPrefix =
                                              _type != 'income' &&
                                              fullText != '0' &&
                                              !fullText.startsWith('-');
                                          return FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerRight,
                                            child: Text(
                                              (needsMinusPrefix ? '-' : '') +
                                                  _formatExpression(
                                                    fullText,
                                                    state.preferences.locale,
                                                  ),
                                              key: const Key(
                                                'addRecordAmountDisplay',
                                              ),
                                              maxLines: 1,
                                              textAlign: TextAlign.right,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .displayLarge
                                                  ?.copyWith(
                                                    color: tone,
                                                    fontWeight: FontWeight.w400,
                                                    letterSpacing: -1.4,
                                                  ),
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                if (effectiveActiveField == 0)
                                  GlassDropdownPill<String>(
                                    value: txCurrency,
                                    options: availableCurrencies(state)
                                        .map((c) => GlassDropdownOption(c, c))
                                        .toList(),
                                    onChanged: (val) => setState(() {
                                      _transactionCurrency = val;
                                      _resetLocalDraft();
                                      _resetCounterDraft();
                                    }),
                                    semanticLabel: 'Select currency',
                                  )
                                else
                                  Container(
                                    key: const Key(
                                      'addRecordActiveFieldCurrency',
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppSpacing.sm,
                                      vertical: AppSpacing.xs,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primaryContainer
                                          .withValues(alpha: 0.45),
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.pill,
                                      ),
                                      border: Border.all(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                    ),
                                    child: Text(
                                      effectiveActiveField == 1
                                          ? (sourceAccount?.currency ??
                                                txCurrency)
                                          : (counterAccount?.currency ??
                                                txCurrency),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (isForeign || isCrossTransfer) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                        ),
                        child: _FxAmountPanel(
                          state: state,
                          sourceAccount: sourceAccount,
                          counterAccount: counterAccount,
                          txCurrency: txCurrency,
                          isForeign: isForeign,
                          isCrossTransfer: isCrossTransfer,
                          sentAmount: _resolvedMainAmountInput(),
                          localAmount: _resolvedLocalAmountInput(),
                          counterAmount: _resolvedCounterAmountInput(),
                          activeField: effectiveActiveField,
                          onEditMain: () => setState(() => _activeField = 0),
                          onEditLocal: () => setState(() => _activeField = 1),
                          onEditCounter: () => setState(() => _activeField = 2),
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      child: AddRecordSelectorGrid(
                        key: _discoverySelectorsKey,
                        state: state,
                        sourceAccount: sourceAccount,
                        counterAccount: counterAccount,
                        category: category,
                        type: _type,
                        onSelectAccount: () => _showAccountPicker(false),
                        onSelectCounter: () => _showAccountPicker(true),
                        onSelectCategory: _showCategoryPicker,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                ),
              ),
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  final labelStyle = Theme.of(context).textTheme.headlineMedium;
                  final labelHeight =
                      MediaQuery.textScalerOf(context)
                          .scale(labelStyle?.fontSize ?? 28) *
                      (labelStyle?.height ?? 1.2);
                  final keyHeight = math.max(
                    kMinInteractiveDimension,
                    labelHeight + AppSpacing.md,
                  );
                  final minimumHeight =
                      keyHeight * 5 + AppSpacing.sm * 5 + AppSpacing.md;
                  final remainingHeight =
                      constraints.viewportMainAxisExtent -
                      constraints.precedingScrollExtent;
                  return SliverToBoxAdapter(
                    child: SizedBox(
                      height: math.max(minimumHeight, remainingHeight),
                      child: TabBarView(
                        children: [
                          AddRecordCalculatorPad(
                            type: _type,
                            onKey: (key) => setState(() {
                              if (effectiveActiveField == 0) {
                                final next = _applyKey(
                                  _amount,
                                  _expression,
                                  key,
                                );
                                _amount = next.amount;
                                _expression = next.expression;
                                if (!_localAmountManuallyEdited) {
                                  _localAmountEdited = false;
                                }
                                if (!_counterAmountManuallyEdited) {
                                  _counterAmountEdited = false;
                                }
                              } else if (effectiveActiveField == 1) {
                                _localAmountEdited = true;
                                _localAmountManuallyEdited = true;
                                final next = _applyKey(
                                  _localAmount,
                                  _localExpression,
                                  key,
                                );
                                _localAmount = next.amount;
                                _localExpression = next.expression;
                                _localAmountController.text = next.amount;
                              } else if (effectiveActiveField == 2) {
                                _counterAmountEdited = true;
                                _counterAmountManuallyEdited = true;
                                final next = _applyKey(
                                  _counterAmount,
                                  _counterExpression,
                                  key,
                                );
                                _counterAmount = next.amount;
                                _counterExpression = next.expression;
                                _counterAmountController.text = next.amount;
                              }
                            }),
                          ),
                          ListView(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            children: [
                              if (splittableTransactionTypes.contains(
                                _type,
                              )) ...[
                                SectionCard(
                                  key: const ValueKey('add-record-split'),
                                  title: 'Split',
                                  subtitle: _splits.length >= 2
                                      ? 'Each line counts in its own category'
                                      : 'Spread this amount over categories',
                                  child: SplitLinesSummary(
                                    lines: _splits,
                                    totalMinor: _splitTotalMinor(state),
                                    currency:
                                        sourceAccount?.currency ?? txCurrency,
                                    onEdit: () => _editSplit(state),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.md),
                              ],
                              RawAutocomplete<String>(
                                textEditingController: _notesController,
                                focusNode: _notesFocusNode,
                                optionsViewOpenDirection:
                                    OptionsViewOpenDirection.up,
                                optionsBuilder: (textEditingValue) {
                                  final query = textEditingValue.text.trim();
                                  if (query.isEmpty) {
                                    return const Iterable<String>.empty();
                                  }
                                  final lowerQuery = query.toLowerCase();
                                  return uniqueNotes
                                      .where(
                                        (note) => note.toLowerCase().contains(
                                          lowerQuery,
                                        ),
                                      )
                                      .take(8);
                                },
                                fieldViewBuilder:
                                    (
                                      context,
                                      textEditingController,
                                      focusNode,
                                      onFieldSubmitted,
                                    ) {
                                      return AppGlassTextField(
                                        controller: textEditingController,
                                        focusNode: focusNode,
                                        minLines: 1,
                                        maxLines: 3,
                                        decoration: const InputDecoration(
                                          labelText: 'Notes',
                                          prefixIcon: Icon(
                                            Icons.notes_outlined,
                                          ),
                                        ),
                                      );
                                    },
                                optionsViewBuilder:
                                    (context, onSelected, options) {
                                      final optionsList = options.toList();
                                      if (optionsList.isEmpty) {
                                        return const SizedBox.shrink();
                                      }
                                      return Align(
                                        alignment: Alignment.bottomLeft,
                                        child: Material(
                                          elevation: 4,
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.md,
                                          ),
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxHeight: 200,
                                            ),
                                            child: SizedBox(
                                              width:
                                                  MediaQuery.of(context)
                                                      .size
                                                      .width -
                                                  (AppSpacing.md * 2),
                                              child: ListView.builder(
                                                padding: EdgeInsets.zero,
                                                shrinkWrap: true,
                                                itemCount: optionsList.length,
                                                itemBuilder: (context, index) {
                                                  final option =
                                                      optionsList[index];
                                                  return AppGroupedTile(
                                                    leading: const Icon(
                                                      Icons.history_rounded,
                                                      size: 18,
                                                    ),
                                                    title: Text(option),
                                                    onTap: () =>
                                                        onSelected(option),
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              RawAutocomplete<String>(
                                textEditingController: _tagInputController,
                                focusNode: _tagFocusNode,
                                optionsViewOpenDirection:
                                    OptionsViewOpenDirection.up,
                                optionsBuilder: (textEditingValue) {
                                  final query = textEditingValue.text.trim();
                                  final lowerQuery = query.toLowerCase();
                                  final cleanAllTags = allTags
                                      .map((t) => t.replaceAll('#', '').trim())
                                      .where((t) => t.isNotEmpty)
                                      .toSet()
                                      .toList();
                                  final unselected = cleanAllTags
                                      .where((t) => !_tags.contains(t))
                                      .toList();
                                  if (query.isEmpty) {
                                    if (_tags.isEmpty) {
                                      return unselected;
                                    }
                                    return const Iterable<String>.empty();
                                  }
                                  final matches = unselected
                                      .where(
                                        (t) => t.toLowerCase().contains(
                                          lowerQuery,
                                        ),
                                      )
                                      .toList();
                                  final exactMatch = cleanAllTags.any(
                                    (t) => t.toLowerCase() == lowerQuery,
                                  );
                                  if (!exactMatch && query.isNotEmpty) {
                                    matches.insert(0, '__create__:$query');
                                  }
                                  return matches;
                                },
                                onSelected: (option) {
                                  final clean = option.startsWith('__create__:')
                                      ? option.substring('__create__:'.length)
                                      : option;
                                  final val = clean.replaceAll('#', '').trim();
                                  if (val.isNotEmpty && !_tags.contains(val)) {
                                    setState(() {
                                      _tags.add(val);
                                      _tagInputController.clear();
                                    });
                                  }
                                },
                                fieldViewBuilder:
                                    (
                                      context,
                                      textEditingController,
                                      focusNode,
                                      onFieldSubmitted,
                                    ) {
                                      final theme = Theme.of(context);
                                      final isFocused = focusNode.hasFocus;
                                      return InkWell(
                                        onTap: _triggerTagOptions,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.md,
                                        ),
                                        child: InputDecorator(
                                          isFocused: isFocused,
                                          isEmpty:
                                              _tags.isEmpty &&
                                              textEditingController
                                                  .text
                                                  .isEmpty &&
                                              !isFocused,
                                          decoration: InputDecoration(
                                            labelText: 'Tags',
                                            prefixIcon: const Icon(
                                              Icons.sell_outlined,
                                            ),
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    AppRadii.md,
                                                  ),
                                            ),
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  horizontal: AppSpacing.md,
                                                  vertical: AppSpacing.sm,
                                                ),
                                          ),
                                          child: LayoutBuilder(
                                            builder: (context, constraints) {
                                              final remainingWidth =
                                                  _computeTagRemainingWidth(
                                                    _tags,
                                                    constraints.maxWidth,
                                                    theme.textTheme.labelMedium,
                                                  );
                                              final fieldWidth =
                                                  remainingWidth >= 90.0
                                                  ? remainingWidth
                                                  : constraints.maxWidth;

                                              return Wrap(
                                                spacing: AppSpacing.xs,
                                                runSpacing: AppSpacing.xs,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  for (final tag in _tags)
                                                    InputChip(
                                                      label: Text(
                                                        tag,
                                                        style: theme
                                                            .textTheme
                                                            .labelMedium
                                                            ?.copyWith(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                            ),
                                                      ),
                                                      shape: RoundedRectangleBorder(
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              AppRadii.pill,
                                                            ),
                                                      ),
                                                      onDeleted: () => setState(
                                                        () => _tags.remove(tag),
                                                      ),
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      materialTapTargetSize:
                                                          MaterialTapTargetSize
                                                              .shrinkWrap,
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 4,
                                                          ),
                                                      deleteIconColor: theme
                                                          .colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  SizedBox(
                                                    width: fieldWidth,
                                                    child: TextField(
                                                      controller:
                                                          textEditingController,
                                                      focusNode: focusNode,
                                                      decoration: InputDecoration(
                                                        border:
                                                            InputBorder.none,
                                                        enabledBorder:
                                                            InputBorder.none,
                                                        focusedBorder:
                                                            InputBorder.none,
                                                        disabledBorder:
                                                            InputBorder.none,
                                                        errorBorder:
                                                            InputBorder.none,
                                                        focusedErrorBorder:
                                                            InputBorder.none,
                                                        filled: false,
                                                        fillColor:
                                                            Colors.transparent,
                                                        isDense: true,
                                                        contentPadding:
                                                            const EdgeInsets.symmetric(
                                                              vertical:
                                                                  AppSpacing.xs,
                                                            ),
                                                        hintText:
                                                            (!isFocused &&
                                                                _tags.isEmpty &&
                                                                textEditingController
                                                                    .text
                                                                    .isEmpty)
                                                            ? null
                                                            : (_tags.isNotEmpty
                                                                  ? 'Add tag...'
                                                                  : 'Add tags (e.g. Work, Vacation)'),
                                                        hintStyle: theme
                                                            .textTheme
                                                            .bodyMedium
                                                            ?.copyWith(
                                                              color: theme
                                                                  .colorScheme
                                                                  .onSurfaceVariant,
                                                            ),
                                                      ),
                                                      style: theme
                                                          .textTheme
                                                          .bodyMedium,
                                                      onTap: _triggerTagOptions,
                                                      onSubmitted: (value) {
                                                        final val = value
                                                            .replaceAll('#', '')
                                                            .trim();
                                                        if (val.isNotEmpty &&
                                                            !_tags.contains(
                                                              val,
                                                            )) {
                                                          setState(() {
                                                            _tags.add(val);
                                                            textEditingController
                                                                .clear();
                                                          });
                                                        }
                                                      },
                                                    ),
                                                  ),
                                                ],
                                              );
                                            },
                                          ),
                                        ),
                                      );
                                    },
                                optionsViewBuilder:
                                    (context, onSelected, options) {
                                      final optionsList = options.toList();
                                      if (optionsList.isEmpty) {
                                        return const SizedBox.shrink();
                                      }
                                      return Align(
                                        alignment: Alignment.bottomLeft,
                                        child: Material(
                                          elevation: 4,
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.md,
                                          ),
                                          color: Theme.of(context)
                                              .colorScheme
                                              .surfaceContainerHigh,
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxHeight: 135,
                                            ),
                                            child: SizedBox(
                                              width:
                                                  MediaQuery.of(context)
                                                      .size
                                                      .width -
                                                  (AppSpacing.md * 2),
                                              child: ListView.builder(
                                                padding: EdgeInsets.zero,
                                                shrinkWrap: true,
                                                itemCount: optionsList.length,
                                                itemBuilder: (context, index) {
                                                  final option =
                                                      optionsList[index];
                                                  if (option.startsWith(
                                                    '__create__:',
                                                  )) {
                                                    final createVal = option
                                                        .substring(
                                                          '__create__:'.length,
                                                        )
                                                        .replaceAll('#', '')
                                                        .trim();
                                                    return AppGroupedTile(
                                                      leading: const Icon(
                                                        Icons.add_rounded,
                                                        size: 18,
                                                      ),
                                                      title: Text(
                                                        'Create "$createVal"',
                                                      ),
                                                      onTap: () =>
                                                          onSelected(createVal),
                                                    );
                                                  }
                                                  final displayTag = option
                                                      .replaceAll('#', '')
                                                      .trim();
                                                  return AppGroupedTile(
                                                    leading: const Icon(
                                                      Icons.sell_outlined,
                                                      size: 18,
                                                    ),
                                                    title: Text(displayTag),
                                                    onTap: () =>
                                                        onSelected(displayTag),
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              Row(
                                children: [
                                  Expanded(
                                    child: AddRecordTappableDetailField(
                                      icon: Icons.today_outlined,
                                      label: formatLedgerDate(
                                        _occurredAt,
                                        state.preferences.locale,
                                      ),
                                      onTap: _selectDate,
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: AddRecordTappableDetailField(
                                      icon: Icons.schedule_outlined,
                                      label: DateFormat.jm().format(
                                        _occurredAt.toLocal(),
                                      ),
                                      onTap: _selectTime,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              AppGlassTextField(
                                controller: _locationController,
                                decoration: const InputDecoration(
                                  labelText: 'Place',
                                  prefixIcon: Icon(Icons.place_outlined),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              AppGlassTextField(
                                controller: _paymentMethodController,
                                decoration: const InputDecoration(
                                  labelText: 'Payment method',
                                  prefixIcon: Icon(Icons.payment_outlined),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              Material(
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerLow,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.md,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.md,
                                    vertical: AppSpacing.sm,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(
                                      AppRadii.md,
                                    ),
                                    border: Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outlineVariant
                                          .withValues(alpha: 0.55),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.info_outline_rounded,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        size: 18,
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                      Expanded(
                                        child: Text(
                                          'Status',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurface,
                                              ),
                                        ),
                                      ),
                                      GlassDropdownPill<String>(
                                        value:
                                            const [
                                              'cleared',
                                              'pending',
                                              'void',
                                            ].contains(_status)
                                            ? _status!
                                            : 'cleared',
                                        options: const [
                                          GlassDropdownOption(
                                            'cleared',
                                            'Cleared',
                                            icon: Icons
                                                .check_circle_outline_rounded,
                                          ),
                                          GlassDropdownOption(
                                            'pending',
                                            'Pending',
                                            icon: Icons.hourglass_empty_rounded,
                                          ),
                                          GlassDropdownOption(
                                            'void',
                                            'Skipped / Void',
                                            icon: Icons.block_rounded,
                                          ),
                                        ],
                                        onChanged: (val) =>
                                            setState(() => _status = val),
                                        semanticLabel: 'Select status',
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              // Attached photos
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.md,
                                  vertical: AppSpacing.sm,
                                ),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerLow
                                      .withAlphaFactor(0.4),
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.lg,
                                  ),
                                  border: Border.all(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outlineVariant
                                        .withAlphaFactor(0.2),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.photo_library_outlined,
                                          size: 18,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                        const SizedBox(width: AppSpacing.xs),
                                        Expanded(
                                          child: Text(
                                            'Attached photos',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurface,
                                                ),
                                          ),
                                        ),
                                        g1455.GlassMenuAnchor(
                                          finish: ref.watch(
                                            dropdownMenuGlassFinishProvider,
                                          ),
                                          items: [
                                            g1455.GlassMenuItem(
                                              label: 'Take photo',
                                              icon: const Icon(
                                                Icons.camera_alt_outlined,
                                                size: 20,
                                              ),
                                              onPressed: () =>
                                                  _addPhotoAttachment(
                                                    ImageSource.camera,
                                                  ),
                                            ),
                                            g1455.GlassMenuItem(
                                              label: 'Choose from gallery',
                                              icon: const Icon(
                                                Icons.image_outlined,
                                                size: 20,
                                              ),
                                              onPressed: () =>
                                                  _addPhotoAttachment(
                                                    ImageSource.gallery,
                                                  ),
                                            ),
                                          ],
                                          builder: (context, controller) =>
                                              IconButton(
                                                tooltip: 'Add photo',
                                                icon: Icon(
                                                  Icons
                                                      .add_photo_alternate_outlined,
                                                  size: 20,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .primary,
                                                ),
                                                onPressed: controller.isOpen
                                                    ? controller.close
                                                    : controller.open,
                                              ),
                                        ),
                                      ],
                                    ),
                                    if (_attachments.isEmpty)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: AppSpacing.xs,
                                        ),
                                        child: Text(
                                          'No photos attached yet.',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      )
                                    else
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: AppSpacing.xs,
                                        ),
                                        child: Wrap(
                                          spacing: AppSpacing.sm,
                                          runSpacing: AppSpacing.sm,
                                          children: [
                                            for (
                                              int i = 0;
                                              i < _attachments.length;
                                              i++
                                            )
                                              AttachmentThumbnail(
                                                attachment: _attachments[i],
                                                showDelete: true,
                                                onDelete: () {
                                                  setState(() {
                                                    _attachments.removeAt(i);
                                                  });
                                                },
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  _CalcState _applyKey(String amount, String expression, String key) {
    if (key == 'AC') return const _CalcState(amount: '0', expression: '');
    if (key == '⌫') {
      final next = amount.length <= 1
          ? '0'
          : amount.substring(0, amount.length - 1);
      return _CalcState(amount: next, expression: expression);
    }
    if (key == '.') {
      if (amount.contains('.')) {
        return _CalcState(amount: amount, expression: expression);
      }
      return _CalcState(
        amount: amount.isEmpty ? '0.' : '$amount.',
        expression: expression,
      );
    }
    if (key == '+/-') {
      // Toggle the sign of the operand currently being typed (standard
      // calculator behavior). Only meaningful once a nonzero value has been
      // entered; harmless no-op otherwise.
      if (amount.startsWith('-')) {
        return _CalcState(amount: amount.substring(1), expression: expression);
      }
      if (amount.isEmpty || amount == '0') {
        return _CalcState(amount: amount, expression: expression);
      }
      return _CalcState(amount: '-$amount', expression: expression);
    }
    if (key == '%') {
      final current = amount.trim().isEmpty ? '0' : amount;
      final value = double.tryParse(current) ?? 0;
      return _CalcState(
        amount: _trimNumber(value / 100),
        expression: expression,
      );
    }
    if (RegExp(r'^\d$').hasMatch(key)) {
      return _CalcState(
        amount: amount == '0' ? key : '$amount$key',
        expression: expression,
      );
    }
    if (key == '=') {
      if (expression.isNotEmpty) {
        final cur = amount.trim().isEmpty ? '0' : amount;
        return _CalcState(
          amount: _evaluate('$expression $cur'),
          expression: '',
        );
      }
      return _CalcState(amount: amount, expression: '');
    }
    if (['+', '-', 'x', '/'].contains(key)) {
      final op = key == 'x' ? '*' : key;
      final cur = amount.isEmpty ? '0' : amount;
      if (expression.isNotEmpty && amount.isNotEmpty) {
        return _CalcState(
          amount: '',
          expression: '${_evaluate("$expression $cur")} $op',
        );
      }
      return _CalcState(amount: '', expression: '$cur $op');
    }
    return _CalcState(amount: amount, expression: expression);
  }

  String _evaluate(String expr) {
    try {
      final tokens = expr.trim().split(RegExp(r'\s+'));
      if (tokens.isEmpty) return '0';
      final values = <double>[];
      final ops = <String>[];
      for (final t in tokens) {
        final n = double.tryParse(t);
        if (n != null) {
          values.add(n);
        } else if (t == '+' || t == '-' || t == '*' || t == '/') {
          ops.add(t);
        }
      }
      if (values.isEmpty) return '0';
      // Pass 1: evaluate multiplication and division first.
      final reducedValues = <double>[values[0]];
      final reducedOps = <String>[];
      for (var i = 0; i < ops.length && i + 1 < values.length; i++) {
        final op = ops[i];
        final rhs = values[i + 1];
        if (op == '*') {
          reducedValues[reducedValues.length - 1] *= rhs;
        } else if (op == '/') {
          if (rhs == 0) {
            if (mounted) {
              unawaited(
                showAppConfirmDialog(
                  context,
                  title: 'Invalid calculation',
                  message: 'Cannot divide by zero.',
                  confirmLabel: 'OK',
                  cancelLabel: 'Close',
                  icon: Icons.calculate_outlined,
                ),
              );
            }
            return _trimNumber(reducedValues.last);
          }
          reducedValues[reducedValues.length - 1] /= rhs;
        } else {
          reducedOps.add(op);
          reducedValues.add(rhs);
        }
      }
      // Pass 2: evaluate addition and subtraction left-to-right.
      var result = reducedValues[0];
      for (
        var i = 0;
        i < reducedOps.length && i + 1 < reducedValues.length;
        i++
      ) {
        if (reducedOps[i] == '+') result += reducedValues[i + 1];
        if (reducedOps[i] == '-') result -= reducedValues[i + 1];
      }
      return _trimNumber(result);
    } catch (_) {
      return '0';
    }
  }

  Future<void> _scanReceipt(ImageSource source) async {
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: source,
      maxWidth: 1920,
      maxHeight: 1920,
      imageQuality: 85,
    );
    if (file == null) return;
    setState(() => _isScanning = true);
    try {
      final state = ref.read(ledgerProvider);
      final fields = await extractReceiptFieldsFromPhoto(
        file.path,
        ReceiptPhotoOptions(
          fallbackCurrency: state.preferences.baseCurrency,
          fallbackOccurredAt: DateTime.now().toIso8601String(),
          fileName: file.name,
        ),
      );
      if (!mounted) return;
      setState(() {
        if (fields.amountMinor != null) {
          _amount = _formatAmountInput(
            fields.amountMinor!,
            state.preferences.baseCurrency,
          );
        }
        if (fields.merchant != null) _notesController.text = fields.merchant!;
        _attachments.add(
          TransactionAttachment(
            id: 'att-${DateTime.now().millisecondsSinceEpoch}',
            source: source == ImageSource.camera ? 'camera' : 'library',
            name: file.name,
            uri: file.path,
          ),
        );
      });
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Receipt scan failed: ${error.runtimeType}');
      }
      if (mounted) {
        await showAppConfirmDialog(
          context,
          title: 'Receipt scan failed',
          message: 'Could not scan that receipt. Try again or enter the amount manually.',
          confirmLabel: 'OK',
          cancelLabel: 'Close',
          icon: Icons.document_scanner_outlined,
        );
      }
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  Future<void> _addPhotoAttachment(ImageSource source) async {
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: source,
      maxWidth: 1920,
      maxHeight: 1920,
      imageQuality: 85,
    );
    if (file == null) return;
    setState(() {
      _attachments.add(
        TransactionAttachment(
          id: 'att-${DateTime.now().millisecondsSinceEpoch}',
          source: source == ImageSource.camera ? 'camera' : 'library',
          name: file.name,
          uri: file.path,
        ),
      );
    });
  }

  Future<void> _showAccountPicker(bool counter) async {
    final state = ref.read(ledgerProvider);
    final isLoan = counter && _type == 'loan_repayment';
    final filteredAccounts = isLoan
        ? state.accounts.where(
            (a) =>
                !a.isArchived &&
                !a.isDeleted &&
                (a.type == 'loan' || a.type == 'overdraft'),
          )
        : state.accounts.where(
            (a) =>
                !a.isArchived &&
                !a.isDeleted &&
                (counter ? a.id != _accountId : true),
          );
    final accounts = sortAccounts(
      filteredAccounts.isNotEmpty
          ? filteredAccounts
          : state.accounts.where((a) => !a.isArchived && !a.isDeleted),
    );
    final nextId = await showFullScreenPicker<String>(
      context: context,
      title: counter ? (isLoan ? 'Loan account' : 'Destination') : 'Account',
      selectedValue: counter ? _counterAccountId : _accountId,
      options: [
        for (final a in accounts)
          PickerOption(
            value: a.id,
            title: a.name,
            subtitle: maskMoneyIfPrivate(
              state,
              '${a.currency} · ${formatMoney(accountBalance(state, a), state.preferences.locale)}',
            ),
            icon: accountIcon(a),
            iconColor: accountDisplayColor(a),
          ),
      ],
    );
    if (nextId != null) {
      setState(() {
        if (counter) {
          if (nextId != _counterAccountId) {
            _counterAccountId = nextId;
            _resetCounterDraft();
          }
        } else {
          final oldAccountId = _accountId;
          if (nextId != oldAccountId) {
            _accountId = nextId;
            _resetLocalDraft();
            _resetCounterDraft();
          }
          final oldAcc = oldAccountId == null
              ? null
              : state.accounts.firstWhereOrNull((a) => a.id == oldAccountId);
          final newAcc = state.accounts.firstWhereOrNull((a) => a.id == nextId);
          if (newAcc != null) {
            final oldDefaultMethod = oldAcc != null
                ? _paymentMethodForAccountType(oldAcc.type)
                : '';
            final currentMethod = _paymentMethodController.text.trim();
            if (currentMethod.isEmpty ||
                currentMethod.toLowerCase() == oldDefaultMethod.toLowerCase()) {
              _paymentMethodController.text = _paymentMethodForAccountType(
                newAcc.type,
              );
            }
          }
        }
      });
    }
  }

  Future<void> _showCategoryPicker() async {
    final state = ref.read(ledgerProvider);
    final nextId = await showCategoryHierarchyPicker(
      context: context,
      state: state,
      selectedCategoryId: _categoryId,
    );
    if (nextId != null) setState(() => _categoryId = nextId);
  }

  /// The amount split lines must add up to: the record amount in the
  /// account currency (the local amount for a foreign-currency record).
  int _splitTotalMinor(LedgerState state) {
    final account = accountById(state, _accountId);
    if (account == null) return 0;
    final txCurrency = _transactionCurrency ?? account.currency;
    if (txCurrency.toUpperCase() == account.currency.toUpperCase()) {
      return _amountMinorFromInput(_resolvedMainAmountInput(), txCurrency);
    }
    return _amountMinorFromInput(_resolvedLocalAmountInput(), account.currency);
  }

  Future<void> _editSplit(LedgerState state) async {
    final account = accountById(state, _accountId);
    final total = _splitTotalMinor(state);
    if (account == null || total <= 0) {
      setState(
        () => _saveError = 'Choose an account and enter the amount first.',
      );
      return;
    }
    final lines = await showSplitEditor(
      context: context,
      state: state,
      totalMinor: total,
      currency: account.currency,
      initialLines: _splits,
      fallbackCategoryId: _categoryId,
    );
    if (lines == null || !mounted) return;
    setState(() {
      _saveError = null;
      if (lines.length >= 2) {
        _splits = lines;
        _categoryId = lines.first.categoryId;
      } else {
        _splits = [];
        if (lines.length == 1) _categoryId = lines.single.categoryId;
      }
    });
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(
        () => _occurredAt = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _occurredAt.hour,
          _occurredAt.minute,
        ),
      );
    }
  }

  Future<void> _selectTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
    );
    if (picked != null) {
      setState(
        () => _occurredAt = DateTime(
          _occurredAt.year,
          _occurredAt.month,
          _occurredAt.day,
          picked.hour,
          picked.minute,
        ),
      );
    }
  }

  void _resetLocalDraft() {
    _localAmountEdited = false;
    _localAmountManuallyEdited = false;
    _loadedLocalRatio = null;
    _localAmount = '';
    _localExpression = '';
    _localAmountController.clear();
    if (_activeField == 1) _activeField = 0;
  }

  void _resetCounterDraft() {
    _counterAmountEdited = false;
    _counterAmountManuallyEdited = false;
    _loadedCounterRatio = null;
    _counterAmount = '';
    _counterExpression = '';
    _counterAmountController.clear();
    if (_activeField == 2) _activeField = 0;
  }

  String _resolvedMainAmountInput() => _expression.isNotEmpty
      ? _evaluate('$_expression ${_amount.isEmpty ? "0" : _amount}')
      : _amount;

  String _resolvedLocalAmountInput() => _localExpression.isNotEmpty
      ? _evaluate(
          '$_localExpression ${_localAmount.isEmpty ? "0" : _localAmount}',
        )
      : _localAmountController.text;

  String _resolvedCounterAmountInput() => _counterExpression.isNotEmpty
      ? _evaluate(
          '$_counterExpression ${_counterAmount.isEmpty ? "0" : _counterAmount}',
        )
      : _counterAmountController.text;

  double? _ratioBetweenMoney(Money from, Money to) {
    if (from.amountMinor <= 0 || to.amountMinor <= 0) return null;
    final fromMajor =
        from.amountMinor / math.pow(10, minorUnits(from.currency));
    final toMajor = to.amountMinor / math.pow(10, minorUnits(to.currency));
    if (fromMajor <= 0 || toMajor <= 0) return null;
    return toMajor / fromMajor;
  }

  String _ratioConvertedAmountInput({
    required int amountMinor,
    required String fromCurrency,
    required String toCurrency,
    required double ratio,
  }) {
    final fromMajor = amountMinor / math.pow(10, minorUnits(fromCurrency));
    final convertedMinor =
        (fromMajor * ratio * math.pow(10, minorUnits(toCurrency))).round();
    return _formatAmountInput(convertedMinor, toCurrency);
  }

  void _syncConvertedAmountDraft({
    required LedgerState state,
    required Account? sourceAccount,
    required Account? counterAccount,
    required String txCurrency,
    required bool isForeign,
    required bool isCrossTransfer,
  }) {
    final mainResolved = _resolvedMainAmountInput();
    final parsedMinor = _amountMinorFromInput(mainResolved, txCurrency);
    if (parsedMinor <= 0) {
      if (isForeign && !_localAmountEdited) {
        _localAmountController.clear();
        _localAmount = '';
      }
      if (isCrossTransfer && !_counterAmountEdited) {
        _counterAmountController.clear();
        _counterAmount = '';
      }
      return;
    }
    if (isForeign && sourceAccount != null && !_localAmountEdited) {
      _localAmountController.text =
          _loadedLocalRatio != null && _loadedLocalRatio! > 0
          ? _ratioConvertedAmountInput(
              amountMinor: parsedMinor,
              fromCurrency: txCurrency,
              toCurrency: sourceAccount.currency,
              ratio: _loadedLocalRatio!,
            )
          : _convertedAmountInput(
              state: state,
              amountMinor: parsedMinor,
              fromCurrency: txCurrency,
              toCurrency: sourceAccount.currency,
            );
      _localAmount = _localAmountController.text;
    }
    if (isCrossTransfer && counterAccount != null) {
      if (txCurrency.toUpperCase() == counterAccount.currency.toUpperCase() &&
          !_counterAmountManuallyEdited) {
        _counterAmountController.text = mainResolved;
        _counterAmount = mainResolved;
      } else if (!_counterAmountEdited) {
        _counterAmountController.text =
            _loadedCounterRatio != null && _loadedCounterRatio! > 0
            ? _ratioConvertedAmountInput(
                amountMinor: parsedMinor,
                fromCurrency: txCurrency,
                toCurrency: counterAccount.currency,
                ratio: _loadedCounterRatio!,
              )
            : _convertedAmountInput(
                state: state,
                amountMinor: parsedMinor,
                fromCurrency: txCurrency,
                toCurrency: counterAccount.currency,
              );
        _counterAmount = _counterAmountController.text;
      }
    }
  }

  String _convertedAmountInput({
    required LedgerState state,
    required int amountMinor,
    required String fromCurrency,
    required String toCurrency,
  }) {
    final converted = convertMoneyForDisplay(
      state,
      Money(amountMinor: amountMinor, currency: fromCurrency),
      toCurrency,
    );
    if (converted.currency != toCurrency) {
      // No FX rate available; don't auto-fill with a mismatched-currency
      // amount, leave it for the user to enter manually.
      return '';
    }
    return _formatAmountInput(converted.amountMinor, toCurrency);
  }

  Future<void> _saveRecord() async {
    if (_isSaving || _saved) return;
    final state = ref.read(ledgerProvider);
    final account = accountById(state, _accountId);
    if (account == null) {
      return;
    }

    final txCurrency = _transactionCurrency ?? account.currency;
    final parsedMinor = _amountMinorFromInput(
      _resolvedMainAmountInput(),
      txCurrency,
    );
    if (parsedMinor <= 0) {
      return;
    }

    int finalAmountMinor = 0;
    int? finalOriginalAmountMinor;
    String? finalOriginalCurrency;
    int? finalCounterAmountMinor;

    if (txCurrency.toUpperCase() == account.currency.toUpperCase()) {
      finalAmountMinor = parsedMinor;
    } else {
      finalOriginalAmountMinor = parsedMinor;
      finalOriginalCurrency = txCurrency;
      finalAmountMinor = _amountMinorFromInput(
        _resolvedLocalAmountInput(),
        account.currency,
      );
      if (finalAmountMinor <= 0) {
        return;
      }
    }

    final counterAcc = accountById(state, _counterAccountId);
    final isDoubleEntry =
        _type == 'transfer' ||
        _type == 'loan_repayment' ||
        _type == 'card_payment';
    if (isDoubleEntry) {
      if (counterAcc == null) {
        return;
      }
      final isCrossTransfer =
          counterAcc.currency.toUpperCase() != account.currency.toUpperCase();
      if (isCrossTransfer) {
        if (txCurrency.toUpperCase() == counterAcc.currency.toUpperCase() &&
            !_counterAmountManuallyEdited) {
          finalCounterAmountMinor = parsedMinor;
        } else {
          finalCounterAmountMinor = _amountMinorFromInput(
            _resolvedCounterAmountInput(),
            counterAcc.currency,
          );
        }
        if (finalCounterAmountMinor <= 0) {
          return;
        }
      }
    }

    final splitRecord =
        splittableTransactionTypes.contains(_type) && _splits.length >= 2;
    if (splitRecord) {
      final splitError = splitLinesError(_splits, finalAmountMinor);
      if (splitError != null) {
        setState(
          () => _saveError =
              'The split no longer matches the amount. $splitError',
        );
        return;
      }
      _categoryId ??= _splits.first.categoryId;
    }

    if (_type == 'loan_repayment' && _categoryId == null) {
      _categoryId =
          firstActiveCategory(state, preferred: 'emi')?.id ??
          categoryById(state, 'cat-emi')?.id;
    } else if (_type == 'card_payment' && _categoryId == null) {
      _categoryId =
          firstActiveCategory(state, preferred: 'credit card')?.id ??
          categoryById(state, 'cat-credit-card-payment')?.id;
    }
    final selectedCategory = categoryById(state, _categoryId);
    if (_type != 'transfer' &&
        _type != 'loan_repayment' &&
        _type != 'card_payment' &&
        selectedCategory == null) {
      return;
    }

    setState(() => _isSaving = true);
    try {
      final editingTransaction = widget.transactionId == null
          ? null
          : state.transactions.firstWhereOrNull(
              (t) => t.id == widget.transactionId,
            );
      final plannedTransaction = widget.plannedId == null
          ? null
          : state.transactions.firstWhereOrNull(
              (t) => t.id == widget.plannedId,
            );
      final captureCandidate = widget.captureCandidateId == null
          ? null
          : state.captureCandidates.firstWhereOrNull(
              (c) => c.id == widget.captureCandidateId,
            );
      final resolvedCategoryId = _type == 'transfer'
          ? null
          : (selectedCategory?.id ??
                (_type == 'loan_repayment'
                    ? (firstActiveCategory(state, preferred: 'emi')?.id ??
                          'cat-emi')
                    : null));
      await ref
          .read(ledgerProvider.notifier)
          .upsertTransaction(
            id: widget.transactionId,
            type: _type,
            accountId: account.id,
            counterAccountId: _counterAccountId,
            amountMinor: finalAmountMinor,
            originalAmountMinor: finalOriginalAmountMinor ?? parsedMinor,
            originalCurrency: finalOriginalCurrency ?? txCurrency,
            clearOriginalAmount:
                (finalOriginalCurrency ?? txCurrency).toUpperCase() ==
                account.currency.toUpperCase(),
            counterAmountMinor: finalCounterAmountMinor,
            categoryId: resolvedCategoryId,
            status: _status ?? editingTransaction?.status ?? 'cleared',
            source:
                editingTransaction?.source ??
                plannedTransaction?.source ??
                captureCandidate?.source ??
                'manual',
            notes: _notesController.text.trim().isEmpty
                ? null
                : _notesController.text.trim(),
            tags: _tags,
            locationLabel: _locationController.text.trim(),
            paymentMethod: _paymentMethodController.text.trim(),
            name:
                resolveCleanMerchant(
                  captureCandidate?.merchant,
                  rawText: captureCandidate?.rawText,
                ) ??
                (plannedTransaction?.name ?? editingTransaction?.name),
            occurredAt: _occurredAt,
            originalTransactionId:
                widget.plannedId ?? editingTransaction?.originalTransactionId,
            attachments: _attachments,
            splits: splitRecord ? _splits : const [],
          );

      if (plannedTransaction != null) {
        final latestLedger = ref.read(ledgerProvider);
        final historyCount = latestLedger.transactions
            .where(
              (t) =>
                  t.originalTransactionId == plannedTransaction.id &&
                  isPostedRecord(t),
            )
            .length;

        bool isLimitReached = false;
        if (plannedTransaction.recurrenceLimit != null &&
            historyCount >= plannedTransaction.recurrenceLimit!) {
          isLimitReached = true;
        }

        bool isLoanPaidOff = false;
        final loanAccount = loanForPlan(latestLedger, plannedTransaction);
        if (loanAccount != null) {
          if (isPastLoan(latestLedger, loanAccount)) {
            isLoanPaidOff = true;
          } else if (loanAccount.loanDetails?.repaymentCount != null &&
              historyCount >= loanAccount.loanDetails!.repaymentCount!) {
            isLimitReached = true;
          }
        }

        if (isLimitReached ||
            isLoanPaidOff ||
            plannedTransaction.recurrenceFrequency == null ||
            plannedTransaction.recurrenceFrequency == 'once') {
          await ref
              .read(ledgerProvider.notifier)
              .updateTransactionStatus(widget.plannedId!, 'finished');
        } else {
          final nextDate = advanceTransactionRecurrence(
            plannedTransaction.occurredAt,
            plannedTransaction,
          );
          final endDate = plannedTransaction.recurrenceEndDate;
          if (endDate != null && nextDate.isAfter(endDate)) {
            await ref
                .read(ledgerProvider.notifier)
                .updateTransactionStatus(widget.plannedId!, 'finished');
          } else {
            await ref
                .read(ledgerProvider.notifier)
                .updateTransactionStatus(
                  widget.plannedId!,
                  'scheduled',
                  occurredAt: nextDate,
                );
          }
        }
      }

      if (widget.captureCandidateId != null &&
          captureCandidate != null &&
          captureCandidate.status == 'pending') {
        await ref
            .read(ledgerProvider.notifier)
            .rememberMerchantCategory(
              merchant:
                  captureCandidate.merchant ??
                  (_notesController.text.trim().isEmpty
                      ? null
                      : _notesController.text.trim()),
              categoryId: selectedCategory?.id,
            );
        await ref
            .read(ledgerProvider.notifier)
            .updateCaptureCandidateStatus(
              widget.captureCandidateId!,
              'approved',
            );
        final pairedId = captureCandidate.pairedCandidateId;
        if (pairedId != null) {
          final paired = state.captureCandidates.firstWhereOrNull(
            (c) => c.id == pairedId,
          );
          if (paired == null || paired.status == 'pending') {
            await ref
                .read(ledgerProvider.notifier)
                .updateCaptureCandidateStatus(pairedId, 'approved');
          }
        }
      }

      if (!mounted) return;
      _saved = true;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/');
      }
    } catch (e) {
      debugPrint('Could not save the record: $e');
      if (mounted) {
        final message = e is StateError
            ? e.message
            : 'Could not save this record. Check your entries and try again.';
        setState(() => _saveError = message);
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _syncDrafts(
    TransactionRecord? tx,
    TransactionRecord? planned,
    CaptureCandidate? candidate,
    LedgerState state,
  ) {
    final hasCapture = widget.captureCandidateId != null;
    final key =
        tx?.id ??
        planned?.id ??
        (hasCapture ? 'cap_${widget.captureCandidateId}' : '__new__');
    if (_loadedTransactionId == key) return;
    _loadedTransactionId = key;

    if (hasCapture && candidate != null) {
      if (candidate.transactionType == 'transfer' ||
          candidate.suggestedCounterAccountId != null) {
        _type = 'transfer';
        _accountId = candidate.suggestedAccountId ?? widget.initialAccountId;
        _counterAccountId = candidate.suggestedCounterAccountId;
      } else {
        _type =
            planned?.type ??
            (candidate.transactionType == 'income' ? 'income' : 'expense');
        _accountId =
            candidate.suggestedAccountId ??
            planned?.accountId ??
            widget.initialAccountId;
      }
      _categoryId = candidate.suggestedCategoryId ?? planned?.categoryId;
      _notesController.text = (candidate.rawText?.trim().isNotEmpty == true)
          ? candidate.rawText!.trim()
          : (candidate.merchant ?? planned?.notes ?? '');
      _locationController.text = planned?.locationLabel ?? '';
      _paymentMethodController.text =
          planned?.paymentMethod ?? candidate.source.toUpperCase();
      if (candidate.parsedAmount != null) {
        _transactionCurrency = candidate.parsedAmount!.currency;
        _amount = _formatAmountInput(
          candidate.parsedAmount!.amountMinor,
          _transactionCurrency!,
        );
      } else if (planned != null) {
        final pAmt = planned.originalAmount ?? planned.amount;
        _transactionCurrency = pAmt.currency;
        _amount = _formatAmountInput(pAmt.amountMinor, _transactionCurrency!);
      }
      _occurredAt = candidate.createdAt.toLocal();
      if (planned != null) {
        _status = 'cleared';
      }
    } else {
      final source = tx ?? planned;
      if (source == null) return;
      _type = source.type;
      _accountId = source.accountId;
      _counterAccountId = source.counterAccountId;
      _categoryId = source.categoryId;
      _splits = [...source.splits];
      _notesController.text = source.notes ?? '';
      _tags
        ..clear()
        ..addAll(
          source.tags
              .map((t) => t.replaceAll('#', '').trim())
              .where((t) => t.isNotEmpty),
        );
      _locationController.text = source.locationLabel ?? '';
      _paymentMethodController.text = source.paymentMethod ?? '';
      _transactionCurrency =
          source.originalAmount?.currency ?? source.amount.currency;
      final mainMoney = source.originalAmount ?? source.amount;
      _amount = _formatAmountInput(
        mainMoney.amountMinor,
        _transactionCurrency!,
      );
      _expression = '';
      _localExpression = '';
      _counterExpression = '';
      _activeField = 0;
      _localAmountManuallyEdited = false;
      _counterAmountManuallyEdited = false;
      final sourceAcc = accountById(state, _accountId);
      final counterAcc = accountById(state, _counterAccountId);
      if (sourceAcc != null &&
          _transactionCurrency!.toUpperCase() !=
              sourceAcc.currency.toUpperCase() &&
          source.amount.amountMinor > 0) {
        _localAmount = _formatAmountInput(
          source.amount.amountMinor,
          sourceAcc.currency,
        );
        _localAmountController.text = _localAmount;
        _localAmountEdited = true;
        _loadedLocalRatio = _ratioBetweenMoney(mainMoney, source.amount);
      } else {
        _localAmount = '';
        _localAmountController.clear();
        _localAmountEdited = false;
        _loadedLocalRatio = null;
      }
      if (counterAcc != null &&
          sourceAcc != null &&
          counterAcc.currency.toUpperCase() !=
              sourceAcc.currency.toUpperCase() &&
          source.counterAmount != null &&
          source.counterAmount!.amountMinor > 0) {
        _counterAmount = _formatAmountInput(
          source.counterAmount!.amountMinor,
          counterAcc.currency,
        );
        _counterAmountController.text = _counterAmount;
        _counterAmountEdited = true;
        _loadedCounterRatio = _ratioBetweenMoney(
          mainMoney,
          source.counterAmount!,
        );
      } else {
        _counterAmount = '';
        _counterAmountController.clear();
        _counterAmountEdited = false;
        _loadedCounterRatio = null;
      }
      _occurredAt = source.occurredAt.toLocal();
      _status = (tx == null && planned != null) ? 'cleared' : source.status;
      _attachments
        ..clear()
        ..addAll(source.attachments);
    }
  }

  void _clearInvalidCategory(LedgerState state, TransactionRecord? source) {
    if (source != null || _type == 'transfer') return;
    if (categoryById(state, _categoryId) == null) _categoryId = null;
  }

  String _paymentMethodForAccountType(String type) {
    switch (type) {
      case 'credit_card':
        return 'Card';
      case 'cash':
        return 'Cash';
      case 'bank':
        return 'Bank Transfer';
      case 'wallet':
        return 'Wallet';
      case 'loan':
        return 'Auto debit';
      case 'overdraft':
        return 'Bank Transfer';
      case 'investment':
        return 'Bank Transfer';
      default:
        return '';
    }
  }

  void _syncInitialPaymentMethod(LedgerState state, dynamic source) {
    if (source != null) return;
    if (_paymentMethodController.text.isNotEmpty) return;
    if (_accountId != null) {
      final acc = state.accounts.firstWhereOrNull((a) => a.id == _accountId);
      if (acc != null) {
        _paymentMethodController.text = _paymentMethodForAccountType(acc.type);
      }
    }
  }
}

class _FxAmountPanel extends StatelessWidget {
  const _FxAmountPanel({
    required this.state,
    required this.sourceAccount,
    required this.counterAccount,
    required this.txCurrency,
    required this.isForeign,
    required this.isCrossTransfer,
    required this.sentAmount,
    required this.localAmount,
    required this.counterAmount,
    required this.activeField,
    required this.onEditMain,
    required this.onEditLocal,
    required this.onEditCounter,
  });
  final LedgerState state;
  final Account? sourceAccount;
  final Account? counterAccount;
  final String txCurrency;
  final bool isForeign;
  final bool isCrossTransfer;
  final String sentAmount;
  final String localAmount;
  final String counterAmount;
  final int activeField;
  final VoidCallback onEditMain;
  final VoidCallback onEditLocal;
  final VoidCallback onEditCounter;
  @override
  Widget build(BuildContext context) {
    if (isCrossTransfer && counterAccount != null) {
      if (isForeign && sourceAccount != null) {
        if (txCurrency.toUpperCase() ==
            counterAccount!.currency.toUpperCase()) {
          return Row(
            children: [
              Expanded(
                child: _FxAmountCard(
                  title: 'Charged',
                  subtitle: sourceAccount!.name,
                  amount: localAmount,
                  currency: sourceAccount!.currency,
                  icon: Icons.upload_rounded,
                  selected: activeField == 1,
                  onTap: onEditLocal,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: _FxAmountCard(
                  title: 'Received',
                  subtitle: counterAccount!.name,
                  amount: sentAmount,
                  currency: txCurrency,
                  icon: Icons.download_rounded,
                  selected: activeField == 0,
                  onTap: onEditMain,
                ),
              ),
            ],
          );
        }
        final originalCard = _FxAmountCard(
          title: 'Original',
          subtitle: 'Transaction',
          amount: sentAmount,
          currency: txCurrency,
          icon: Icons.receipt_long_outlined,
          selected: activeField == 0,
          onTap: onEditMain,
        );
        final chargedCard = _FxAmountCard(
          title: 'Charged',
          subtitle: sourceAccount!.name,
          amount: localAmount,
          currency: sourceAccount!.currency,
          icon: Icons.upload_rounded,
          selected: activeField == 1,
          onTap: onEditLocal,
        );
        final receivedCard = _FxAmountCard(
          title: 'Received',
          subtitle: counterAccount!.name,
          amount: counterAmount,
          currency: counterAccount!.currency,
          icon: Icons.download_rounded,
          selected: activeField == 2,
          onTap: onEditCounter,
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 380) {
              return Row(
                children: [
                  Expanded(child: originalCard),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(child: chargedCard),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(child: receivedCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: originalCard),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(child: chargedCard),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                receivedCard,
              ],
            );
          },
        );
      }
      return Row(
        children: [
          Expanded(
            child: _FxAmountCard(
              title: 'Sent',
              subtitle: sourceAccount?.name ?? '',
              amount: sentAmount,
              currency: txCurrency,
              icon: Icons.upload_rounded,
              selected: activeField == 0,
              onTap: onEditMain,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: _FxAmountCard(
              title: 'Received',
              subtitle: counterAccount!.name,
              amount: counterAmount,
              currency: counterAccount!.currency,
              icon: Icons.download_rounded,
              selected: activeField == 2,
              onTap: onEditCounter,
            ),
          ),
        ],
      );
    }
    if (isForeign && sourceAccount != null) {
      return Row(
        children: [
          Expanded(
            child: _FxAmountCard(
              title: 'Original',
              subtitle: 'Transaction',
              amount: sentAmount,
              currency: txCurrency,
              icon: Icons.receipt_long_outlined,
              selected: activeField == 0,
              onTap: onEditMain,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: _FxAmountCard(
              title: 'Charged',
              subtitle: sourceAccount!.name,
              amount: localAmount,
              currency: sourceAccount!.currency,
              icon: Icons.currency_exchange_rounded,
              selected: activeField == 1,
              onTap: onEditLocal,
            ),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

class _FxAmountCard extends StatelessWidget {
  const _FxAmountCard({
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.currency,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String title;
  final String subtitle;
  final String amount;
  final String currency;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAmoled = AppSurfaces.isAmoled(context);

    if (isDark && !isAmoled) {
      return GlassContainer.card(
        margin: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
        quality: GlassQuality.standard,
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.md),
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.xs),
              decoration: BoxDecoration(
                color: selected
                    ? scheme.primaryContainer.withValues(alpha: 0.43)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: selected ? scheme.primary : scheme.outlineVariant,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 14, color: color),
                      const SizedBox(width: AppSpacing.xxs),
                      Text(
                        title,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    '$amount $currency',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: AppSurfaces.panel(
        context,
        color: selected
            ? scheme.primaryContainer.withValues(alpha: 0.35)
            : scheme.surface,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.xs),
            decoration: BoxDecoration(
              color: selected
                  ? scheme.primaryContainer.withValues(alpha: 0.43)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 14, color: color),
                    const SizedBox(width: AppSpacing.xxs),
                    Text(
                      title,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: color, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  '$amount $currency',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w900),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CalcState {
  const _CalcState({required this.amount, required this.expression});
  final String amount;
  final String expression;
}

class _ChargeDraft {
  _ChargeDraft({
    required this.id,
    required this.labelController,
    required this.amountController,
  });
  final String id;
  final TextEditingController labelController;
  final TextEditingController amountController;
  void dispose() {
    labelController.dispose();
    amountController.dispose();
  }
}

Color _toneColor(BuildContext context, String type) {
  final scheme = Theme.of(context).colorScheme;
  if (type == 'income') return scheme.positive;
  return type == 'transfer' ? scheme.primary : scheme.error;
}

int _amountMinorFromInput(String value, [String? currency]) {
  final clean = value.replaceAll(RegExp(r'[^0-9.]'), '');
  if (clean.isEmpty) return 0;
  final minors = currency != null ? minorUnits(currency) : 2;
  return parseDecimalMinorUnits(clean, minors) ?? 0;
}

String _formatAmountInput(int amountMinor, [String? currency]) {
  final minors = currency != null ? minorUnits(currency) : 2;
  final amount = amountMinor / math.pow(10, minors);
  if (amount == amount.roundToDouble()) return amount.round().toString();
  // Strip *all* trailing zeros (not just one) so 3-decimal currencies like
  // KWD/BHD/OMR (e.g. amountMinor 1500 -> "1.500") render as "1.5" instead
  // of the previously mis-trimmed "1.50".
  return amount.toStringAsFixed(minors).replaceFirst(RegExp(r'0+$'), '');
}

String _trimNumber(double value) =>
    value.isFinite ? value.toString().replaceAll(RegExp(r'\.0$'), '') : '0';

String _formatExpression(String expr, String locale) =>
    formatNumberExpression(expr, locale);

extension _FirstWhereOrNull<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T value) test) {
    for (final v in this) {
      if (test(v)) return v;
    }
    return null;
  }
}
