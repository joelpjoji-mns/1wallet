import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';

class TagsScreen extends ConsumerStatefulWidget {
  const TagsScreen({super.key});

  @override
  ConsumerState<TagsScreen> createState() => _TagsScreenState();
}

class _TagsScreenState extends ConsumerState<TagsScreen> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final allTags = collectLedgerTags(state);
    final txCounts = tagUsageCounts(state);
    final ruleCounts = automationRuleTagUsageCounts(state);
    final taggedTransactions = state.transactions
        .where((t) => t.tags.any((raw) => normalizeTagName(raw).isNotEmpty))
        .length;

    final queryNorm = normalizeTagName(_query).toLowerCase();
    final visibleTags = queryNorm.isEmpty
        ? allTags
        : allTags
              .where((tag) => tag.toLowerCase().contains(queryNorm))
              .toList();

    return RouteScaffold(
      title: 'Tags',
      actions: [
        HeaderIconButton(
          key: const Key('tags-add-button'),
          tooltip: 'Add tag',
          semanticLabel: 'Add tag',
          onPressed: () => _openTagEditor(state),
          icon: Icons.add_rounded,
        ),
      ],
      child: GlassIsolationScope(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionCard(
                  title: 'Tag library',
                  subtitle:
                      'Create, rename, and delete tags across transactions and automations.',
                  child: Column(
                    children: [
                      AppMetricRow(
                        children: [
                          MetricTile(
                            label: 'Tags',
                            value: '${allTags.length}',
                            icon: Icons.sell_outlined,
                            compact: true,
                          ),
                          MetricTile(
                            label: 'Tagged records',
                            value: '$taggedTransactions',
                            icon: Icons.receipt_long_outlined,
                            compact: true,
                          ),
                        ],
                      ),
                      if (allTags.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.md),
                        TextField(
                          key: const Key('tags-search-field'),
                          controller: _searchController,
                          onChanged: (value) => setState(() => _query = value),
                          decoration: InputDecoration(
                            hintText: 'Search tags',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Gap(AppSpacing.lg),
                if (allTags.isEmpty)
                  EmptyState(
                    icon: Icons.sell_outlined,
                    title: 'No tags yet',
                    body:
                        'Create reusable tags here, or add them while recording a transaction.',
                    actionLabel: 'Add tag',
                    onAction: () => _openTagEditor(state),
                  )
                else if (visibleTags.isEmpty)
                  EmptyState(
                    icon: Icons.search_rounded,
                    title: 'No matching tags',
                    body: 'No tags match "$queryNorm".',
                    actionLabel: 'Clear search',
                    onAction: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  )
                else
                  AppGroupedSection(
                    header: 'All tags (${visibleTags.length})',
                    children: [
                      for (var i = 0; i < visibleTags.length; i++) ...[
                        if (i > 0) const GlassDivider(),
                        _TagRow(
                          tag: visibleTags[i],
                          txCount: txCounts[visibleTags[i].toLowerCase()] ?? 0,
                          ruleCount:
                              ruleCounts[visibleTags[i].toLowerCase()] ?? 0,
                          onEdit: () => _openTagEditor(
                            state,
                            existingTag: visibleTags[i],
                            txCount:
                                txCounts[visibleTags[i].toLowerCase()] ?? 0,
                            ruleCount:
                                ruleCounts[visibleTags[i].toLowerCase()] ?? 0,
                          ),
                          onDelete: () => _confirmDeleteTag(
                            visibleTags[i],
                            txCount:
                                txCounts[visibleTags[i].toLowerCase()] ?? 0,
                            ruleCount:
                                ruleCounts[visibleTags[i].toLowerCase()] ?? 0,
                          ),
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openTagEditor(
    LedgerState state, {
    String? existingTag,
    int txCount = 0,
    int ruleCount = 0,
  }) async {
    final existingTags = collectLedgerTags(state);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _TagEditorDialog(
        existingTag: existingTag,
        existingTags: existingTags,
        txCount: txCount,
        ruleCount: ruleCount,
      ),
    );
    if (!mounted || result == null) return;
    final notifier = ref.read(ledgerProvider.notifier);
    if (existingTag == null) {
      await notifier.addTag(result);
    } else {
      await notifier.renameTag(existingTag, result);
    }
  }

  Future<void> _confirmDeleteTag(
    String tag, {
    required int txCount,
    required int ruleCount,
  }) async {
    final impactParts = <String>[
      if (txCount > 0)
        '$txCount ${txCount == 1 ? 'transaction' : 'transactions'}',
      if (ruleCount > 0)
        '$ruleCount ${ruleCount == 1 ? 'automation rule' : 'automation rules'}',
    ];
    final message = impactParts.isEmpty
        ? 'Remove "$tag" from your tag library? No transactions or automations use it.'
        : 'Remove "$tag" from your tag library and strip it from ${impactParts.join(' and ')}?';

    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete tag "$tag"?',
      message: message,
      confirmLabel: 'Delete tag',
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    await ref.read(ledgerProvider.notifier).deleteTag(tag);
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({
    required this.tag,
    required this.txCount,
    required this.ruleCount,
    required this.onEdit,
    required this.onDelete,
  });

  final String tag;
  final int txCount;
  final int ruleCount;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  String _subtitle() {
    final parts = <String>[];
    if (txCount > 0) {
      parts.add('$txCount ${txCount == 1 ? 'transaction' : 'transactions'}');
    }
    if (ruleCount > 0) {
      parts.add('$ruleCount ${ruleCount == 1 ? 'automation' : 'automations'}');
    }
    if (parts.isEmpty) return 'Not used yet';
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppGroupedTile(
      leading: const Icon(Icons.sell_outlined),
      title: Text(tag, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(_subtitle(), maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onEdit,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Rename $tag',
            icon: const Icon(Icons.edit_outlined),
            visualDensity: VisualDensity.compact,
            onPressed: onEdit,
          ),
          IconButton(
            tooltip: 'Delete $tag',
            icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
            visualDensity: VisualDensity.compact,
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _TagEditorDialog extends StatefulWidget {
  const _TagEditorDialog({
    required this.existingTags,
    this.existingTag,
    this.txCount = 0,
    this.ruleCount = 0,
  });

  final String? existingTag;
  final List<String> existingTags;
  final int txCount;
  final int ruleCount;

  @override
  State<_TagEditorDialog> createState() => _TagEditorDialogState();
}

class _TagEditorDialogState extends State<_TagEditorDialog> {
  late final TextEditingController _controller;
  String? _error;

  bool get _isEditing => widget.existingTag != null;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.existingTag ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String raw) {
    final clean = normalizeTagName(raw);
    if (clean.isEmpty) return 'Enter a tag name.';
    final key = clean.toLowerCase();
    final oldKey = widget.existingTag?.toLowerCase();
    if (key != oldKey &&
        widget.existingTags.any((t) => t.toLowerCase() == key)) {
      return 'A tag named "$clean" already exists.';
    }
    return null;
  }

  void _submit() {
    final error = _validate(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(normalizeTagName(_controller.text));
  }

  @override
  Widget build(BuildContext context) {
    final impactParts = <String>[
      if (widget.txCount > 0)
        '${widget.txCount} ${widget.txCount == 1 ? 'transaction' : 'transactions'}',
      if (widget.ruleCount > 0)
        '${widget.ruleCount} ${widget.ruleCount == 1 ? 'automation' : 'automations'}',
    ];
    return AlertDialog(
      title: Text(_isEditing ? 'Rename tag' : 'New tag'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('tag-editor-name-field'),
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Tag name',
              hintText: 'e.g. Work, Travel',
              prefixIcon: const Icon(Icons.sell_outlined),
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          if (_isEditing && impactParts.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Renaming updates ${impactParts.join(' and ')}.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tag-editor-save-button'),
          onPressed: _submit,
          child: Text(_isEditing ? 'Save' : 'Create'),
        ),
      ],
    );
  }
}
