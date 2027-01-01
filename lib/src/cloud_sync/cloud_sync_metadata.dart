import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../data/ledger_merge.dart';
import '../data/ledger_models.dart';

const _cloudSyncStorageKey = 'one_wallet_flutter.cloud_sync.v1';
const _metadataUnset = Object();

@immutable
class CloudSyncMetadata {
  const CloudSyncMetadata({
    this.version = 1,
    required this.deviceId,
    this.userId,
    this.lastCloudRevision,
    this.lastObservedCloudUpdatedAt,
    this.lastPushedAt,
    this.lastPulledAt,
    this.syncIntervalHours,
  });

  final int version;
  final String deviceId;
  final String? userId;
  final int? lastCloudRevision;

  /// ISO-8601 UTC timestamp of the remote `users/{uid}.updatedAt` this
  /// device's in-memory ledger is known to be consistent with — i.e. the
  /// value observed at the moment of the last successful push or pull, not
  /// a value read fresh right before a write attempt. Used as the
  /// [uploadSnapshot] conflict baseline's legacy (pre-`cloudRevision`)
  /// fallback, so a remote write that landed after this ledger was last
  /// synced — but before an upload attempt starts serializing it — is still
  /// correctly detected as a conflict instead of being silently clobbered.
  final String? lastObservedCloudUpdatedAt;
  final String? lastPushedAt;
  final String? lastPulledAt;
  final int? syncIntervalHours;

  CloudSyncMetadata copyWith({
    int? version,
    String? deviceId,
    String? userId,
    Object? lastCloudRevision = _metadataUnset,
    Object? lastObservedCloudUpdatedAt = _metadataUnset,
    String? lastPushedAt,
    String? lastPulledAt,
    Object? syncIntervalHours = _metadataUnset,
  }) {
    return CloudSyncMetadata(
      version: version ?? this.version,
      deviceId: deviceId ?? this.deviceId,
      userId: userId ?? this.userId,
      lastCloudRevision: identical(lastCloudRevision, _metadataUnset)
          ? this.lastCloudRevision
          : lastCloudRevision as int?,
      lastObservedCloudUpdatedAt:
          identical(lastObservedCloudUpdatedAt, _metadataUnset)
          ? this.lastObservedCloudUpdatedAt
          : lastObservedCloudUpdatedAt as String?,
      lastPushedAt: lastPushedAt ?? this.lastPushedAt,
      lastPulledAt: lastPulledAt ?? this.lastPulledAt,
      syncIntervalHours: identical(syncIntervalHours, _metadataUnset)
          ? this.syncIntervalHours
          : syncIntervalHours as int?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'version': version,
      'deviceId': deviceId,
      'userId': userId,
      'lastCloudRevision': lastCloudRevision,
      'lastObservedCloudUpdatedAt': lastObservedCloudUpdatedAt,
      'lastPushedAt': lastPushedAt,
      'lastPulledAt': lastPulledAt,
      'syncIntervalHours': syncIntervalHours,
    };
  }

  static CloudSyncMetadata fromJson(Map<String, dynamic> json) =>
      _readJson(json, <String>[]);

  /// Reads each field on its own so one corrupt value only drops that field,
  /// never the device identity. Field names with the wrong type are added to
  /// [droppedFields]; a missing or invalid `deviceId` is reported as
  /// `deviceId` and replaced with a new one.
  static CloudSyncMetadata _readJson(
    Map<String, dynamic> json,
    List<String> droppedFields,
  ) {
    T? read<T>(String key) {
      final value = json[key];
      if (value == null || value is T) return value as T?;
      droppedFields.add(key);
      return null;
    }

    var deviceId = read<String>('deviceId');
    if (deviceId == null || deviceId.trim().isEmpty) {
      if (!droppedFields.contains('deviceId')) droppedFields.add('deviceId');
      deviceId = const Uuid().v4();
    }
    return CloudSyncMetadata(
      version: read<int>('version') ?? 1,
      deviceId: deviceId,
      userId: read<String>('userId'),
      lastCloudRevision: read<int>('lastCloudRevision'),
      lastObservedCloudUpdatedAt: read<String>('lastObservedCloudUpdatedAt'),
      lastPushedAt: read<String>('lastPushedAt'),
      lastPulledAt: read<String>('lastPulledAt'),
      syncIntervalHours: read<int>('syncIntervalHours'),
    );
  }

  static const _salvageStringKeys = [
    'deviceId',
    'userId',
    'lastObservedCloudUpdatedAt',
    'lastPushedAt',
    'lastPulledAt',
  ];
  static const _salvageIntKeys = [
    'version',
    'lastCloudRevision',
    'syncIntervalHours',
  ];

  /// Pulls complete `"key": value` pairs out of text that is no longer valid
  /// JSON (for example a write cut short). A number must be followed by `,` or
  /// `}` so a truncated revision is never mistaken for a smaller one.
  static Map<String, dynamic> _salvageFields(String raw) {
    final salvaged = <String, dynamic>{};
    for (final key in _salvageStringKeys) {
      final match = RegExp('"$key"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"')
          .firstMatch(raw);
      if (match == null) continue;
      try {
        salvaged[key] = jsonDecode('"${match.group(1)}"') as String;
      } on FormatException catch (error) {
        debugPrint(
          'Could not salvage $key from corrupt cloud sync metadata: '
          '${error.message}',
        );
      }
    }
    for (final key in _salvageIntKeys) {
      final match = RegExp('"$key"\\s*:\\s*(-?\\d+)\\s*[,}]').firstMatch(raw);
      if (match != null) salvaged[key] = int.parse(match.group(1)!);
    }
    return salvaged;
  }

  static Future<CloudSyncMetadata> load() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(_cloudSyncStorageKey);
    if (jsonStr == null || jsonStr.isEmpty) {
      final initial = CloudSyncMetadata(deviceId: const Uuid().v4());
      await initial.save();
      return initial;
    }
    Map<String, dynamic>? json;
    String? parseFailure;
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        json = decoded;
      } else {
        parseFailure = 'not a JSON object';
      }
    } on FormatException catch (error) {
      parseFailure = 'invalid JSON (${error.message})';
    }
    final droppedFields = <String>[];
    final metadata = _readJson(json ?? _salvageFields(jsonStr), droppedFields);
    if (parseFailure == null && droppedFields.isEmpty) return metadata;

    final keptDeviceId = !droppedFields.contains('deviceId');
    debugPrint(
      'Cloud sync metadata was corrupt (${parseFailure ?? 'bad field types'}); '
      '${keptDeviceId ? 'kept' : 'regenerated'} the device id'
      '${droppedFields.isEmpty ? '' : ', dropped: ${droppedFields.join(', ')}'}.',
    );
    await metadata.save();
    return metadata;
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_cloudSyncStorageKey, jsonEncode(toJson()))) {
      throw StateError('Could not persist cloud sync metadata.');
    }
  }

  static const _baseStorageKey = 'cloud_sync_base_v1';

  /// Stores what the cloud held at the last sync, for automatic merging.
  static Future<void> saveBase(
    String userId,
    Map<String, String> fingerprint,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
      _baseStorageKey,
      jsonEncode({'userId': userId, 'records': fingerprint}),
    )) {
      await prefs.remove(_baseStorageKey);
      debugPrint('Could not store the cloud sync baseline.');
    }
  }

  static Future<Map<String, String>?> loadBase(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_baseStorageKey);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['userId'] != userId) return null;
      return (json['records'] as Map<String, dynamic>).cast<String, String>();
    } on Object catch (error) {
      debugPrint('Ignoring unreadable cloud sync baseline: $error');
      return null;
    }
  }

  /// A device that has synced before and has nothing unsynced holds exactly
  /// what it last synced. Record that before the next edit, so a later merge
  /// can tell deletions from additions even if the baseline was never stored.
  static Future<void> adoptBaseIfMissing({
    required CloudSyncMetadata? metadata,
    required LedgerState ledger,
  }) async {
    final userId = ledger.userId;
    if (metadata?.userId != userId || metadata?.lastCloudRevision == null) {
      return;
    }
    if (await loadBase(userId) != null) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('has_unsynced_changes') ?? false) return;
    await saveBase(userId, ledgerFingerprint(ledger));
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_cloudSyncStorageKey) ||
        !await prefs.remove(_baseStorageKey)) {
      throw StateError('Could not clear cloud sync metadata.');
    }
  }
}
