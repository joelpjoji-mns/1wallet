import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/app_mode.dart';
import '../../auth/auth_controller.dart';
import '../../data/backup_codec.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/app_kit.dart';

/// Automatic backups are sealed with a key that never leaves this phone, so
/// only a password-protected export restores after a reinstall or on a new
/// phone. This file remembers when the wallet was last exported that way and
/// decides when to remind an offline-only user to make a fresh one.

/// Remind again when the last export is at least this old.
const portableExportReminderAge = Duration(days: 30);

/// Remind again after this many wallet changes since the last export.
const portableExportReminderChanges = 50;

/// How long "Not now" hides the reminder.
const portableExportReminderSnooze = Duration(days: 7);

@immutable
class PortableExportRecord {
  const PortableExportRecord({
    this.exportedAt,
    this.revision,
    this.dismissedAt,
  });

  static const none = PortableExportRecord();

  /// When the last password-protected export was saved.
  final DateTime? exportedAt;

  /// The wallet's `localRevision` at that export.
  final int? revision;

  /// When the reminder was last dismissed.
  final DateTime? dismissedAt;

  Map<String, Object?> toJson() => {
    if (exportedAt != null) 'exportedAt': exportedAt!.toIso8601String(),
    if (revision != null) 'revision': revision,
    if (dismissedAt != null) 'dismissedAt': dismissedAt!.toIso8601String(),
  };

  static PortableExportRecord fromJson(Object? json) {
    if (json is! Map) return none;
    DateTime? date(Object? value) =>
        value is String ? DateTime.tryParse(value) : null;
    final revision = json['revision'];
    return PortableExportRecord(
      exportedAt: date(json['exportedAt']),
      revision: revision is int ? revision : null,
      dismissedAt: date(json['dismissedAt']),
    );
  }
}

/// Preferences key of [userId]'s export log. It holds no personal data.
String portableExportLogKey(String userId) {
  final tag = backupOwnerTag(userId);
  return 'one_wallet_flutter.portable_export.${tag.isEmpty ? 'local' : tag}';
}

PortableExportRecord readPortableExportRecord(
  SharedPreferences prefs,
  String userId,
) {
  final raw = prefs.getString(portableExportLogKey(userId));
  if (raw == null) return PortableExportRecord.none;
  try {
    return PortableExportRecord.fromJson(jsonDecode(raw));
  } on FormatException {
    return PortableExportRecord.none;
  }
}

/// Whether to remind the user to make a password-protected export: never
/// exported, last export [portableExportReminderAge] old, or
/// [portableExportReminderChanges] changes since (a lower revision means the
/// wallet was replaced). "Not now" snoozes it for
/// [portableExportReminderSnooze].
bool isPortableExportReminderDue(
  PortableExportRecord record, {
  required int currentRevision,
  required DateTime now,
}) {
  final dismissedAt = record.dismissedAt;
  if (dismissedAt != null &&
      now.difference(dismissedAt) < portableExportReminderSnooze) {
    return false;
  }
  final exportedAt = record.exportedAt;
  final revision = record.revision;
  if (exportedAt == null || revision == null) return true;
  if (now.difference(exportedAt) >= portableExportReminderAge) return true;
  return currentRevision < revision ||
      currentRevision - revision >= portableExportReminderChanges;
}

/// Export log of one wallet owner, keyed by user id.
final portableExportLogProvider =
    StateNotifierProvider.family<
      PortableExportLog,
      PortableExportRecord,
      String
    >(
      (ref, userId) =>
          PortableExportLog(ref.watch(sharedPreferencesProvider), userId),
    );

class PortableExportLog extends StateNotifier<PortableExportRecord> {
  PortableExportLog(this._prefs, this._userId)
    : super(readPortableExportRecord(_prefs, _userId));

  final SharedPreferences _prefs;
  final String _userId;

  /// Records a saved password-protected export at wallet [revision].
  Future<void> recordExport({required int revision, DateTime? at}) => _save(
    PortableExportRecord(exportedAt: at ?? DateTime.now(), revision: revision),
  );

  /// Hides the reminder for [portableExportReminderSnooze].
  Future<void> dismiss({DateTime? at}) => _save(
    PortableExportRecord(
      exportedAt: state.exportedAt,
      revision: state.revision,
      dismissedAt: at ?? DateTime.now(),
    ),
  );

  Future<void> _save(PortableExportRecord record) async {
    state = record;
    if (!await _prefs.setString(
      portableExportLogKey(_userId),
      jsonEncode(record.toJson()),
    )) {
      debugPrint('Could not persist the backup export log.');
    }
  }
}

/// Dismissible reminder, shown to offline-only users with wallet data when
/// [isPortableExportReminderDue]. Renders nothing otherwise.
class PortableExportReminderCard extends ConsumerWidget {
  const PortableExportReminderCard({required this.onExport, super.key});

  static const exportKey = Key('portable-export-reminder-export');
  static const dismissKey = Key('portable-export-reminder-dismiss');

  final VoidCallback onExport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(appModeProvider) != AppMode.offline) {
      return const SizedBox.shrink();
    }
    final ledger = ref.watch(ledgerProvider);
    if (!hasWalletUserData(ledger)) return const SizedBox.shrink();
    final record = ref.watch(portableExportLogProvider(ledger.userId));
    if (!isPortableExportReminderDue(
      record,
      currentRevision: ledger.localRevision,
      now: DateTime.now(),
    )) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: SectionCard(
        title: record.exportedAt == null
            ? 'Make a password-protected backup'
            : 'Time for a fresh backup',
        subtitle:
            'Automatic backups restore on this phone only. If this phone is '
            'lost or reset, or the app is reinstalled, only a '
            'password-protected export can bring your wallet back.',
        child: AppButtonRow(
          children: [
            FilledButton(
              key: exportKey,
              onPressed: onExport,
              child: AppButtonLabel(label: 'Export now'),
            ),
            TextButton(
              key: dismissKey,
              onPressed: () => ref
                  .read(portableExportLogProvider(ledger.userId).notifier)
                  .dismiss(),
              child: AppButtonLabel(label: 'Not now'),
            ),
          ],
        ),
      ),
    );
  }
}
