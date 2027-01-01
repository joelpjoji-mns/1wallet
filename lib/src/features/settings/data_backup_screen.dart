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
import 'backup_export_reminder.dart';

/// Plain-language reason a restore failed. Backups are fully decoded and
/// checked before the wallet is replaced, so every decode failure leaves the
/// wallet as it was and the message says so.
String describeRestoreError(Object error) {
  const unchanged = 'Your wallet was not changed.';
  final text = error.toString();
  if (text.contains('passphrase is incorrect')) {
    return 'Wrong password, or the file was changed after it was saved. '
        '$unchanged';
  }
  if (text.contains('requires its passphrase')) {
    return 'This backup needs its password. $unchanged';
  }
  if (text.contains('encryption key is unavailable') ||
      text.contains('belongs to another owner')) {
    return 'This automatic backup can only be restored on the phone and app '
        'install that made it. $unchanged';
  }
  if (text.contains('exceeds the supported size')) {
    return 'This file is too large to be a 1Wallet backup. $unchanged';
  }
  if (error is FormatException || error is ArgumentError) {
    return 'This file is damaged, incomplete or not a 1Wallet backup. '
        '$unchanged';
  }
  return 'Restore failed: $error';
}

class DataBackupScreen extends ConsumerStatefulWidget {
  const DataBackupScreen({super.key});

  static const lastExportKey = Key('data-backup-last-export');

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
            setState(() => _status = describeRestoreError(forceError));
            return;
          }
        }
      }
      setState(() => _status = describeRestoreError(e));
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
    final lastExport = ref
        .watch(portableExportLogProvider(state.userId))
        .exportedAt;
    return RouteScaffold(
      title: 'Data backup',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PortableExportReminderCard(onExport: _exportPasswordProtected),
          SectionCard(
            title: 'Ledger snapshot',
            subtitle:
                'Back up this wallet with a password-protected export, or '
                'restore one from a file.',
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
          SectionCard(
            title: 'Export',
            subtitle:
                'Save a password-protected backup wherever you choose. It '
                'restores on any phone, secure account details included.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  lastExport == null
                      ? 'No password-protected export yet.'
                      : 'Last password-protected export: '
                            '${_formatDateTime(lastExport)}',
                  key: DataBackupScreen.lastExportKey,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: AppSpacing.sm),
                FilledButton.icon(
                  onPressed: _busy ? null : _exportPasswordProtected,
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('Export to file'),
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Automatic backup',
            subtitle: _latestAutoBackupTime == null
                ? _autoBackupScope
                : '$_autoBackupScope\nLast saved: '
                      '${_formatDateTime(_latestAutoBackupTime!)}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_latestAutoBackup != null) ...[
                  FilledButton.icon(
                    onPressed: _busy ? null : _restoreFromAutoBackup,
                    icon: const Icon(Icons.history_toggle_off_rounded),
                    label: const Text('Restore latest auto-backup'),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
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
            title: 'Restore',
            subtitle:
                'Pick a 1Wallet backup file. It is checked first: a wrong '
                'password or a damaged file never changes your wallet.',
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
            title: 'Unencrypted export',
            subtitle:
                'Advanced. Saves a readable file without a password. Anyone '
                'who opens it can see your accounts and records. Secure '
                'account details are left out.',
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _exportUnencrypted,
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text(
                'Export JSON',
                semanticsLabel: 'Unencrypted export',
              ),
            ),
          ),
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

  static const _autoBackupScope =
      'Saved on this phone after every change. It restores on this phone '
      'only, not after reinstalling the app or on a new phone.';

  static const _notSavedMessage =
      'Backup was not saved. Choose a location in the save dialog and try '
      'again.';

  /// Saves [archive] only where the user picks. Returns the saved location,
  /// or null when the dialog was cancelled or could not save. Nothing is
  /// written anywhere else.
  Future<String?> _saveWhereUserPicks(
    String archive, {
    required String fileName,
    required String mimeType,
  }) async {
    final Uri? uri;
    try {
      uri = await FilePicker.saveFile(
        dialogTitle: 'Save 1Wallet backup',
        fileName: fileName,
        mimeType: mimeType,
        bytes: Uint8List.fromList(utf8.encode(archive)),
      );
    } catch (error) {
      debugPrint('Save dialog failed: ${error.runtimeType}');
      return null;
    }
    if (uri == null) return null;
    return uri.hasScheme && uri.scheme == 'file'
        ? uri.toFilePath()
        : uri.toString();
  }

  /// Warns, naming the accounts, when some secure details cannot be opened
  /// on this phone and so would not be readable after a restore.
  Future<bool> _confirmUnreadableDetails(List<String> accounts) {
    final names = accounts.toSet().join(', ');
    return showAppConfirmDialog(
      context,
      title: 'Some secure details can\'t be exported',
      message:
          'The secure details of $names can\'t be opened on this phone, so '
          'they won\'t be readable after restoring this backup. Everything '
          'else is exported. You can enter those details again later.',
      confirmLabel: 'Export anyway',
      icon: Icons.warning_amber_rounded,
    );
  }

  Future<void> _exportPasswordProtected() async {
    if (_busy) return;
    setState(() => _busy = true);
    final notifier = ref.read(ledgerProvider.notifier);
    try {
      final owner = ref.read(ledgerProvider).userId;
      final unreadable = await notifier.unreadableSecureAccounts();
      if (!mounted) return;
      if (unreadable.isNotEmpty &&
          !await _confirmUnreadableDetails(unreadable)) {
        return;
      }
      if (!mounted) return;
      final passphrase = await showDialog<String>(
        context: context,
        builder: (_) => const _BackupPassphraseDialog(exporting: true),
      );
      if (passphrase == null || !mounted) return;
      setState(
        () => _status =
            'Encrypting backup. Keep the app open until the save dialog '
            'appears.',
      );
      final revision = ref.read(ledgerProvider).localRevision;
      final archive = await notifier.exportPortableBackup(passphrase);
      if (!mounted) return;
      if (ref.read(ledgerProvider).userId != owner) {
        throw StateError('The wallet session changed during export.');
      }
      final saved = await _saveWhereUserPicks(
        archive,
        fileName: notifier.defaultManualBackupFileName(),
        mimeType: 'application/octet-stream',
      );
      if (!mounted) return;
      if (saved == null) {
        setState(() => _status = _notSavedMessage);
        return;
      }
      await ref
          .read(portableExportLogProvider(owner).notifier)
          .recordExport(revision: revision);
      if (!mounted) return;
      setState(() => _status = 'Password-protected backup saved to $saved');
    } catch (e) {
      debugPrint('Password-protected export failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() => _status = 'Failed to export backup: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportUnencrypted() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showAppConfirmDialog(
        context,
        title: 'Export without a password?',
        message:
            'Anyone who opens this file can read your accounts and records. '
            'Secure account details are left out. For a backup you can '
            'restore safely, use Export to file.',
        confirmLabel: 'Export unencrypted',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
      final notifier = ref.read(ledgerProvider.notifier);
      final archive = notifier.exportArchive();
      final saved = await _saveWhereUserPicks(
        archive,
        fileName: notifier.defaultManualBackupFileName(encrypted: false),
        mimeType: 'application/json',
      );
      if (!mounted) return;
      setState(
        () => _status = saved == null
            ? _notSavedMessage
            : 'Unencrypted export saved to $saved',
      );
    } catch (e) {
      debugPrint('Unencrypted export failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() => _status = 'Failed to export: $e');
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
            setState(() => _status = describeRestoreError(e));
            return;
          }
        }
      }
      setState(() => _status = describeRestoreError(error));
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
        Text(
          widget.exporting
              ? 'You need this passphrase to restore the backup on any '
                    'phone. It cannot be recovered or reset.'
              : 'Enter the passphrase this backup was saved with.',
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
