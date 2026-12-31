import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_metadata.dart';

const _key = 'one_wallet_flutter.cloud_sync.v1';

void main() {
  late List<String> logs;
  late DebugPrintCallback previousDebugPrint;

  setUp(() {
    logs = [];
    previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
  });

  tearDown(() => debugPrint = previousDebugPrint);

  Future<CloudSyncMetadata> loadFrom(String stored) async {
    SharedPreferences.setMockInitialValues({_key: stored});
    return CloudSyncMetadata.load();
  }

  Future<Map<String, dynamic>> persisted() async {
    final prefs = await SharedPreferences.getInstance();
    return jsonDecode(prefs.getString(_key)!) as Map<String, dynamic>;
  }

  test('a truncated write keeps the device id and complete fields', () async {
    final full = jsonEncode({
      'version': 1,
      'deviceId': 'device-keep',
      'userId': 'owner-a',
      'lastCloudRevision': 123,
      'lastObservedCloudUpdatedAt': '2026-10-27T18:00:00Z',
    });
    // Cut mid-timestamp: the revision before it is complete and must survive.
    final truncated = full.substring(0, full.indexOf('2026-10-27') + 6);

    final metadata = await loadFrom(truncated);

    expect(metadata.deviceId, 'device-keep');
    expect(metadata.userId, 'owner-a');
    expect(metadata.lastCloudRevision, 123);
    expect(metadata.lastObservedCloudUpdatedAt, isNull);
    expect((await persisted())['deviceId'], 'device-keep');
    expect(
      logs.where((line) => line.contains('Cloud sync metadata was corrupt')),
      hasLength(1),
    );
    expect(logs.single, contains('kept the device id'));
  });

  test('a truncated revision number is never read as a smaller one', () async {
    final metadata = await loadFrom(
      '{"deviceId":"device-keep","lastCloudRevision":12',
    );

    expect(metadata.deviceId, 'device-keep');
    expect(metadata.lastCloudRevision, isNull);
  });

  test('one field with the wrong type only drops that field', () async {
    final metadata = await loadFrom(
      jsonEncode({
        'deviceId': 'device-keep',
        'userId': 'owner-a',
        'lastCloudRevision': 'twenty-seven',
        'syncIntervalHours': 6,
      }),
    );

    expect(metadata.deviceId, 'device-keep');
    expect(metadata.userId, 'owner-a');
    expect(metadata.lastCloudRevision, isNull);
    expect(metadata.syncIntervalHours, 6);
    expect(logs.single, contains('dropped: lastCloudRevision'));
  });

  test('unrecoverable metadata gets a new device id that is kept', () async {
    final metadata = await loadFrom('not json at all');

    expect(metadata.deviceId, isNotEmpty);
    expect(logs.single, contains('regenerated the device id'));
    logs.clear();
    final reloaded = await CloudSyncMetadata.load();
    expect(reloaded.deviceId, metadata.deviceId);
    expect(logs, isEmpty);
  });

  test('valid metadata loads silently without rewriting', () async {
    final stored = jsonEncode({
      'version': 1,
      'deviceId': 'device-keep',
      'userId': 'owner-a',
      'lastCloudRevision': 27,
    });

    final metadata = await loadFrom(stored);

    expect(metadata.deviceId, 'device-keep');
    expect(metadata.lastCloudRevision, 27);
    expect(logs, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_key), stored);
  });
}
