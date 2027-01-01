import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../imports/import_row.dart';
import '../../imports/picked_text_file.dart';
import '../../imports/wallet_csv_export.dart';
import '../../imports/wallet_import.dart';
import '../../widgets/app_kit.dart';
import '../common/file_picker_utils.dart';
import '../common/route_scaffold.dart';

const _importExtensions = ['csv', 'txt', 'ofx', 'qfx', 'qif'];
const _listLimit = 20;

/// Imports bank files (CSV, OFX/QFX, QIF) after a preview, and exports
/// transactions as CSV to a place the user picks.
class ImportExportScreen extends ConsumerStatefulWidget {
  const ImportExportScreen({super.key});

  @override
  ConsumerState<ImportExportScreen> createState() => _ImportExportScreenState();
}

class _ImportExportScreenState extends ConsumerState<ImportExportScreen> {
  PickedTextFile? _file;
  String? _accountId;
  ImportDateOrder? _dateOrder;
  WalletImportResult? _result;
  String? _importError;
  String? _exportStatus;
  bool _busy = false;
  DateTime? _from;
  DateTime? _to;
  bool _taxOnly = false;

  @visibleForTesting
  set debugFile(PickedTextFile file) => setState(() => _file = file);

  List<Account> _accounts(LedgerState state) =>
      state.accounts.where((account) => !account.isDeleted).toList();

  Account? _target(LedgerState state) {
    final accounts = _accounts(state);
    return accounts.where((a) => a.id == _accountId).firstOrNull ??
        accounts.firstOrNull;
  }

  ParsedWalletCsvResult? _parse(LedgerState state) {
    final file = _file;
    final target = _target(state);
    if (file == null || target == null) return null;
    return parseWalletImportFile(
      fileName: file.name,
      text: file.text,
      fallbackCurrency: target.currency,
      dateOrder: _dateOrder,
    );
  }

  Future<void> _pickFile() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _importError = null;
      _result = null;
    });
    try {
      final file = await pickTextFile(
        allowedExtensions: _importExtensions,
        allowAnyFileType: true,
        latin1Fallback: true,
      );
      if (!mounted || file == null) return;
      setState(() {
        _file = file;
        _dateOrder = null;
      });
    } catch (error) {
      if (mounted) setState(() => _importError = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(ParsedWalletCsvResult parsed, Account target) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _importError = null;
    });
    try {
      final result = await ref
          .read(ledgerProvider.notifier)
          .importWalletRows(
            parsed.rows,
            fallbackAccountId: target.id,
            batchSource: parsed.format.batchSource,
            parseIssues: parsed.issues,
          );
      if (!mounted) return;
      setState(() {
        _result = result;
        _file = null;
      });
    } catch (error) {
      if (mounted) setState(() => _importError = 'Import failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    if (_from != null && _to != null && _from!.isAfter(_to!)) {
      setState(
        () => _exportStatus = 'The start date must be before the end date.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _exportStatus = null;
    });
    try {
      final csv = buildWalletCsvExport(
        ref.read(ledgerProvider),
        from: _from,
        to: _to,
        taxDeductibleOnly: _taxOnly,
      );
      final stamp = DateFormat('yyyyMMdd').format(DateTime.now());
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Save 1Wallet CSV',
        fileName: _taxOnly
            ? '1wallet-tax-deductible-$stamp.csv'
            : '1wallet-transactions-$stamp.csv',
        type: FileType.custom,
        allowedExtensions: const ['csv'],
        bytes: Uint8List.fromList(utf8.encode(csv)),
      );
      if (!mounted) return;
      setState(
        () => _exportStatus = uri == null
            ? 'Not saved. Choose a location to save the CSV.'
            : 'CSV saved.',
      );
    } catch (error) {
      if (mounted) setState(() => _exportStatus = 'Could not save: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate({required bool from}) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: (from ? _from : _to) ?? now,
      firstDate: DateTime(1990),
      lastDate: DateTime(now.year + 5),
    );
    if (picked == null || !mounted) return;
    setState(() => from ? _from = picked : _to = picked);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    return RouteScaffold(
      title: 'Import & export',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _importCard(context, state),
          const SizedBox(height: AppSpacing.lg),
          _exportCard(context),
        ],
      ),
    );
  }

  Widget _importCard(BuildContext context, LedgerState state) {
    final theme = Theme.of(context);
    final accounts = _accounts(state);
    final target = _target(state);
    final parsed = _parse(state);
    final preview = parsed == null || target == null
        ? null
        : LedgerController.previewWalletImport(
            state,
            parsed.rows,
            fallbackAccountId: target.id,
            parseIssues: parsed.issues,
          );
    final result = _result;
    return SectionCard(
      title: 'Import transactions',
      subtitle:
          'CSV, OFX/QFX or QIF files from your bank. You see a preview first; '
          'rows already in your wallet are skipped.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (target == null)
            const Text('Create an account before importing.')
          else ...[
            Text(
              'Account for rows without a matching account',
              style: theme.textTheme.labelMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            Align(
              alignment: Alignment.centerLeft,
              child: GlassDropdownPill<String>(
                key: const Key('import-account'),
                value: target.id,
                semanticLabel: 'Import account',
                icon: Icons.account_balance_wallet_outlined,
                maxLabelWidth: 220,
                options: [
                  for (final account in accounts)
                    GlassDropdownOption(
                      account.id,
                      '${account.name} (${account.currency})',
                    ),
                ],
                onChanged: (id) => setState(() => _accountId = id),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton.icon(
              key: const Key('import-pick-file'),
              onPressed: _busy ? null : _pickFile,
              icon: const Icon(Icons.upload_file_outlined),
              label: Text(
                _file == null ? 'Choose file' : 'Choose another file',
              ),
            ),
          ],
          if (_importError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _importError!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (result != null && _file == null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              'Imported ${result.importedCount}. Skipped '
              '${result.duplicateCount} already in your wallet and '
              '${result.rejectedCount} that could not be imported. '
              'You can undo the import from the Sync screen.',
              key: const Key('import-result'),
            ),
          ],
          if (preview != null && parsed != null && target != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              '${_file!.name} · ${parsed.format.label}',
              style: theme.textTheme.titleSmall,
            ),
            if (parsed.format != WalletImportFormat.ofx) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: GlassDropdownPill<String>(
                  key: const Key('import-date-order'),
                  value: _dateOrder?.name ?? 'auto',
                  semanticLabel: 'Date order',
                  icon: Icons.calendar_month_outlined,
                  maxLabelWidth: 220,
                  options: [
                    GlassDropdownOption(
                      'auto',
                      parsed.dateOrder == null
                          ? 'Date order: automatic'
                          : 'Automatic (${parsed.dateOrder!.label})',
                    ),
                    for (final order in ImportDateOrder.values)
                      GlassDropdownOption(order.name, order.label),
                  ],
                  onChanged: (value) => setState(
                    () => _dateOrder = ImportDateOrder.values
                        .where((order) => order.name == value)
                        .firstOrNull,
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Text(
              '${preview.ready.length} ready · '
              '${preview.duplicates.length} already in your wallet · '
              '${preview.rejected.length} cannot be imported',
              key: const Key('import-preview-counts'),
            ),
            ..._issueList(context, 'Already in your wallet', [
              for (final row in preview.duplicates)
                'Row ${row.row.rowNumber}: ${_describe(row)}',
            ]),
            ..._issueList(context, 'Cannot be imported', [
              for (final issue in preview.rejected) issue.toString(),
            ]),
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              key: const Key('import-confirm'),
              onPressed: _busy || preview.ready.isEmpty
                  ? null
                  : () => _import(parsed, target),
              icon: const Icon(Icons.download_done_rounded),
              label: Text(
                preview.ready.isEmpty
                    ? 'Nothing new to import'
                    : 'Import ${preview.ready.length} transactions',
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _describe(WalletImportPreviewRow row) {
    final date = row.row.occurredAt;
    return [
      if (date != null) DateFormat.yMMMd().format(date),
      row.row.payee ?? row.row.categoryName ?? row.row.type,
    ].join(' · ');
  }

  List<Widget> _issueList(
    BuildContext context,
    String title,
    List<String> lines,
  ) {
    if (lines.isEmpty) return const [];
    final theme = Theme.of(context);
    return [
      const SizedBox(height: AppSpacing.md),
      Text(title, style: theme.textTheme.labelLarge),
      const SizedBox(height: AppSpacing.xs),
      for (final line in lines.take(_listLimit))
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: Text(line, style: theme.textTheme.bodySmall),
        ),
      if (lines.length > _listLimit)
        Text(
          'and ${lines.length - _listLimit} more',
          style: theme.textTheme.bodySmall,
        ),
    ];
  }

  Widget _exportCard(BuildContext context) {
    final format = DateFormat.yMMMd();
    return SectionCard(
      title: 'Export CSV',
      subtitle:
          'Every transaction with account, category, currency, amount, base '
          'amount, notes, tags and the tax-deductible flag. You choose where '
          'the file is saved.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              OutlinedButton.icon(
                key: const Key('export-from'),
                onPressed: _busy ? null : () => _pickDate(from: true),
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _from == null
                      ? 'From: first'
                      : 'From: ${format.format(_from!)}',
                ),
              ),
              OutlinedButton.icon(
                key: const Key('export-to'),
                onPressed: _busy ? null : () => _pickDate(from: false),
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _to == null ? 'To: latest' : 'To: ${format.format(_to!)}',
                ),
              ),
              if (_from != null || _to != null)
                TextButton(
                  onPressed: () => setState(() {
                    _from = null;
                    _to = null;
                  }),
                  child: const Text('All dates'),
                ),
            ],
          ),
          AppSwitchListTile(
            key: const Key('export-tax-only'),
            title: const Text('Tax-deductible only'),
            subtitle: const Text('Only transactions marked tax-deductible.'),
            value: _taxOnly,
            onChanged: (value) => setState(() => _taxOnly = value),
          ),
          const SizedBox(height: AppSpacing.sm),
          FilledButton.icon(
            key: const Key('export-save'),
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.save_alt_rounded),
            label: const Text('Save CSV'),
          ),
          if (_exportStatus != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(_exportStatus!, key: const Key('export-status')),
          ],
        ],
      ),
    );
  }
}
