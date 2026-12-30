import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/auth_controller.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../data/backup_codec.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/file_picker_utils.dart';
import '../common/route_scaffold.dart';

class DataBackupScreen extends ConsumerStatefulWidget {
  const DataBackupScreen({super.key});

  @override
  ConsumerState<DataBackupScreen> createState() => _DataBackupScreenState();
}

class _DataBackupScreenState extends ConsumerState<DataBackupScreen> {
  String? _status;
  File? _latestAutoBackup;
  DateTime? _latestAutoBackupTime;
  File? _preUpgradeBackup;
  DateTime? _preUpgradeBackupTime;
  // Guards against rapid double-taps opening two overlapping save/restore
  // flows (e.g. two save-file dialogs, or a restore racing another restore).
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _checkLatestAutoBackup();
  }

  Future<void> _checkLatestAutoBackup() async {
    final notifier = ref.read(ledgerProvider.notifier);
    final file = await notifier.getLatestAutoBackupFile();
    final preUpgrade = await notifier.getPreUpgradeBackupFile();
    final modified = await file?.stat();
    final preUpgradeModified = await preUpgrade?.stat();
    if (!mounted) return;
    setState(() {
      if (file != null) {
        _latestAutoBackup = file;
        _latestAutoBackupTime = modified!.modified;
      }
      _preUpgradeBackup = preUpgrade;
      _preUpgradeBackupTime = preUpgradeModified?.modified;
    });
  }

  String _formatDateTime(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _restoreFromAutoBackup([File? source]) async {
    final file = source ?? _latestAutoBackup;
    if (file == null || _busy) return;
    setState(() => _busy = true);
    final confirm = await showAppConfirmDialog(
      context,
      title: 'Restore auto-backup?',
      message:
          'This replaces the wallet on this device and, when signed in, the cloud wallet used on your other devices. '
          'The backup may be older than your current data. Continue?',
      confirmLabel: 'Restore',
      destructive: true,
    );
    if (!confirm || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      await ref.read(ledgerProvider.notifier).restoreFromAutoBackup(file);
      if (!mounted) return;
      await _reportRestore();
    } catch (e) {
      if (!mounted) return;
      if (e.toString().contains('Restore rejected')) {
        final isDifferentAccount = e.toString().contains('different account');
        final confirmForce = await showAppConfirmDialog(
          context,
          title: isDifferentAccount
              ? 'Warning: Different Account Backup'
              : 'Warning: Older Backup',
          message: isDifferentAccount
              ? 'This backup belongs to a different user account. Restoring it will replace your current wallet and sync that data into your signed-in account. Are you sure?'
              : 'Your current local data is newer or has more transactions than this auto-backup. '
                    'Are you sure you want to overwrite your current data?',
          confirmLabel: 'Force Restore',
          destructive: true,
        );
        if (confirmForce && mounted) {
          try {
            await ref
                .read(ledgerProvider.notifier)
                .restoreFromAutoBackup(file, force: true);
            if (!mounted) return;
            await _reportRestore();
            return;
          } catch (forceError) {
            if (!mounted) return;
            setState(() => _status = 'Force restore failed: $forceError');
            return;
          }
        }
      }
      setState(() => _status = 'Auto-backup restore failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _triggerManualAutoBackup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final written = await ref
          .read(ledgerProvider.notifier)
          .flushAutoBackupBeforeSignOut();
      await _checkLatestAutoBackup();
      if (!mounted) return;
      setState(
        () => _status = written
            ? 'Auto-backup saved on this device.'
            : kIsWeb
            ? 'Auto-backups are only saved by the installed app.'
            : 'Nothing to back up yet. Add an account or record first.',
      );
    } catch (e) {
      debugPrint('Failed to create auto-backup: ${e.runtimeType}');
      if (!mounted) return;
      setState(() => _status = 'Auto-backup failed: ${e.runtimeType}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final locale = state.preferences.locale;
    return RouteScaffold(
      title: 'Data backup',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: 'Ledger snapshot',
            subtitle: 'Export a checksum-protected local archive or restore one from a file.',
            child: AppMetricRow(
              children: [
                MetricTile(
                  label: 'Accounts',
                  value: '${state.accounts.length}',
                  icon: Icons.account_balance_wallet_outlined,
                  compact: true,
                ),
                MetricTile(
                  label: 'Records',
                  value: '${state.transactions.length}',
                  icon: Icons.receipt_long_outlined,
                  compact: true,
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          if (_latestAutoBackup != null)
            SectionCard(
              title: 'Automatic Backup',
              subtitle:
                  'A recent automatic on-device backup was found:\nLast modified: ${_formatDateTime(_latestAutoBackupTime!)}\nPath: ${_latestAutoBackup!.path}',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _restoreFromAutoBackup,
                    icon: const Icon(Icons.history_toggle_off_rounded),
                    label: const Text('Restore latest auto-backup'),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _triggerManualAutoBackup,
                    icon: const Icon(Icons.backup_outlined),
                    label: const Text('Back up now'),
                  ),
                ],
              ),
            )
          else
            SectionCard(
              title: 'Automatic Backup',
              subtitle: '1Wallet automatically creates encrypted on-device backups whenever changes occur in your wallet.',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        color: Theme.of(context).colorScheme.positive,
                        size: 20,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          'Auto-backup is active on device',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _triggerManualAutoBackup,
                    icon: const Icon(Icons.backup_outlined),
                    label: const Text('Back up now'),
                  ),
                ],
              ),
            ),
          const Gap(AppSpacing.lg),
          if (_preUpgradeBackup != null) ...[
            SectionCard(
              title: 'Offline wallet before sign-in',
              subtitle:
                  'Kept when you switched to your Google wallet on '
                  '${_formatDateTime(_preUpgradeBackupTime!)}. Restoring it '
                  'replaces this wallet and your Google wallet.',
              child: FilledButton.tonalIcon(
                onPressed: _busy
                    ? null
                    : () => _restoreFromAutoBackup(_preUpgradeBackup),
                icon: const Icon(Icons.restore_page_outlined),
                label: const Text('Restore offline wallet'),
              ),
            ),
            const Gap(AppSpacing.lg),
          ],
          SectionCard(
            title: 'Export',
            subtitle: 'Save a portable 1Wallet archive to Documents/1Wallet. Secure exports require a password.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _generateAndSaveArchive(encrypted: false),
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('Export to file'),
                ),
                const SizedBox(height: AppSpacing.sm),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _generateAndSaveArchive(encrypted: true),
                  icon: const Icon(Icons.lock_rounded),
                  label: const Text('Secure export'),
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Restore',
            subtitle: 'Pick an archive file from your device. Checksum validation runs before replacing local data.',
            child: FilledButton.tonalIcon(
              onPressed: _busy ? null : _pickAndRestoreArchive,
              icon: const Icon(Icons.restore_outlined),
              label: const Text('Restore', semanticsLabel: 'Restore from file'),
            ),
          ),
          if (_status != null) ...[
            const Gap(AppSpacing.lg),
            SectionCard(
              title: 'Status',
              child: Semantics(liveRegion: true, child: Text(_status!)),
            ),
          ],
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Current summary',
            child: Column(
              children: [
                InfoRow(
                  label: 'Capture candidates',
                  value: '${state.captureCandidates.length}',
                  icon: Icons.fact_check_outlined,
                ),
                InfoRow(
                  label: 'Display currency',
                  value: state.preferences.displayCurrency,
                  icon: Icons.currency_exchange_outlined,
                ),
                InfoRow(
                  label: 'Locale',
                  value: locale,
                  icon: Icons.language_outlined,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _generateAndSaveArchive({bool encrypted = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final notifier = ref.read(ledgerProvider.notifier);
    final defaultFileName = notifier.defaultManualBackupFileName();

    try {
      String archive;
      final owner = ref.read(ledgerProvider).userId;
      if (encrypted) {
        final passphrase = await showDialog<String>(
          context: context,
          builder: (_) => const _BackupPassphraseDialog(exporting: true),
        );
        if (passphrase == null || !mounted) return;
        setState(
          () => _status = 'Encrypting backup. Keep the app open until the save dialog appears.',
        );
        archive = await notifier.exportPortableBackup(passphrase);
      } else {
        setState(() => _status = 'Exporting backup archive...');
        archive = notifier.exportArchive();
      }
      if (!mounted) return;
      if (ref.read(ledgerProvider).userId != owner) {
        throw StateError('The wallet session changed during export.');
      }

      // Always save directly to the 1Wallet folder in Documents
      String? localSavedPath;
      try {
        final docDir = await notifier.getAutoBackupDirectory();
        final localFile = File('${docDir.path}/$defaultFileName');
        await localFile.writeAsString(archive, flush: true);
        localSavedPath = localFile.path;
      } catch (err) {
        debugPrint('Could not save directly to documents: $err');
      }

      String? outputFile;
      try {
        final uri = await FilePicker.saveFile(
          dialogTitle: 'Save 1Wallet Backup',
          fileName: defaultFileName,
          type: FileType.custom,
          allowedExtensions: ['onewallet', 'json'],
          bytes: Uint8List.fromList(utf8.encode(archive)),
        );
        outputFile = uri != null
            ? (uri.hasScheme && uri.scheme == 'file'
                  ? uri.toFilePath()
                  : uri.toString())
            : null;
      } catch (error) {
        // Platform might not support the saveFile dialog.
        debugPrint('Save dialog unavailable, using the default folder: $error');
      }

      if (!mounted) return;
      final saveLocation = outputFile ?? localSavedPath;
      setState(
        () =>
            _status = saveLocation != null ? 'Archive saved to $saveLocation' : 'Backup was not saved. Choose a location in the save dialog and try again.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Failed to save archive: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAndRestoreArchive() async {
    if (_busy) return;
    setState(() => _busy = true);
    String? fileText;
    String? passphrase;
    bool replacementConfirmed = false;
    try {
      final file = await pickTextFile(
        allowedExtensions: const ['json', 'txt', 'onewallet'],
      );
      if (file == null) {
        return;
      }
      fileText = file.text;
      if (!mounted) return;
      if (!fileText.startsWith('v2:')) {
        ensureSupportedBackupSize(fileText.length);
        final envelope = await compute(jsonDecode, fileText);
        if (!mounted) return;
        if (envelope is Map &&
            envelope['format'] == 'onewallet.encrypted.backup') {
          passphrase = await showDialog<String>(
            context: context,
            builder: (_) => const _BackupPassphraseDialog(exporting: false),
          );
          if (passphrase == null || !mounted) return;
        } else {
          final isLocalOnly = ref.read(authControllerProvider).isLocalOnly;
          final confirmed = await showAppConfirmDialog(
            context,
            title: 'Restore backup from file?',
            message: isLocalOnly
                ? 'After validation, this backup will replace this device\'s offline wallet. Continue?'
                : 'After validation, this backup will replace this device\'s wallet '
                      'and, when signed in, the cloud wallet used on other devices. Continue?',
            confirmLabel: 'Restore',
          );
          if (!confirmed || !mounted) return;
          replacementConfirmed = true;
        }
      }
      if (!replacementConfirmed && !await _confirmWalletReplacement()) return;
      if (!mounted) return;
      await ref
          .read(ledgerProvider.notifier)
          .importArchive(fileText, passphrase: passphrase);
      if (!mounted) return;
      await _reportRestore();
    } catch (error) {
      if (!mounted) return;
      if (error.toString().contains('Restore rejected')) {
        final isDifferentAccount = error.toString().contains(
          'different account',
        );
        final confirm = await showAppConfirmDialog(
          context,
          title: isDifferentAccount
              ? 'Warning: Different Account Backup'
              : 'Warning: Older Backup',
          message: isDifferentAccount
              ? 'This backup belongs to a different user account. Restoring it will replace your current wallet and sync that data into your signed-in account. Are you sure?'
              : 'Your current local data is newer or has more transactions than this backup. '
                    'Are you sure you want to overwrite your current data?',
          confirmLabel: 'Force Restore',
          destructive: true,
        );
        if (confirm && mounted && fileText != null) {
          try {
            await ref
                .read(ledgerProvider.notifier)
                .importArchive(fileText, force: true, passphrase: passphrase);
            if (!mounted) return;
            await _reportRestore();
            return;
          } catch (e) {
            if (!mounted) return;
            setState(() => _status = 'Force restore failed: $e');
            return;
          }
        }
      }
      setState(() => _status = 'Restore failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmWalletReplacement() {
    final isLocalOnly = ref.read(authControllerProvider).isLocalOnly;
    return showAppConfirmDialog(
      context,
      title: isLocalOnly
          ? 'Replace offline wallet?'
          : 'Replace local and cloud wallet?',
      message: isLocalOnly
          ? 'Once validation succeeds, this backup replaces the offline wallet on this device. '
                'Cancel if you only want to inspect the file.'
          : 'Once validation succeeds, this backup replaces the wallet on this device '
                'and, when signed in, the cloud wallet used on your other devices. '
                'Cancel if you only want to inspect the file.',
      confirmLabel: 'Replace wallet',
    );
  }

  Future<void> _reportRestore() async {
    if (ref.read(authControllerProvider).isLocalOnly) {
      const message = 'Backup restored on this device.';
      setState(() => _status = message);
      return;
    }
    final sync = ref.read(cloudSyncControllerProvider.notifier);
    final result = await sync.overwriteCloudWithLocal();
    if (!mounted) return;
    final newer =
        result.localRevision != null &&
        ref.read(ledgerProvider).localRevision != result.localRevision;
    final message = switch (result.outcome) {
      CloudWriteOutcome.uploaded =>
        newer
            ? 'Backup restored and uploaded. Newer edits are still pending.'
            : 'Backup restored and synced to cloud.',
      CloudWriteOutcome.deferred =>
        'Backup restored locally. Cloud sync is pending.',
      CloudWriteOutcome.unavailable =>
        'Backup restored locally. Sign in to enable cloud backup.',
      CloudWriteOutcome.failed =>
        'Backup restored locally. Cloud sync failed; open Sync to retry.',
    };
    setState(() => _status = message);
  }
}

class _BackupPassphraseDialog extends StatefulWidget {
  const _BackupPassphraseDialog({required this.exporting});
  final bool exporting;
  @override
  State<_BackupPassphraseDialog> createState() =>
      _BackupPassphraseDialogState();
}

class _BackupPassphraseDialogState extends State<_BackupPassphraseDialog> {
  final _passphrase = TextEditingController();
  final _confirmation = TextEditingController();
  String? _error;
  @override
  void dispose() {
    _passphrase.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.exporting ? 'Protect your backup' : 'Unlock backup'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Keep this passphrase safely. It cannot be recovered or reset.',
        ),
        AppGlassTextField(
          controller: _passphrase,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Backup passphrase'),
        ),
        if (widget.exporting)
          AppGlassTextField(
            controller: _confirmation,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Confirm passphrase'),
          ),
        if (_error != null) Text(_error!),
      ],
    ),
    actions: appDialogActions([
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_passphrase.text.isEmpty ||
              (widget.exporting && _passphrase.text != _confirmation.text)) {
            setState(
              () => _error = 'Enter a passphrase and matching confirmation.',
            );
            return;
          }
          Navigator.pop(context, _passphrase.text);
        },
        child: Text(widget.exporting ? 'Encrypt backup' : 'Unlock'),
      ),
    ]),
  );
}
