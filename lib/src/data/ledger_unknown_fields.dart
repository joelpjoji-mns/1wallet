import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Obsolete settings that must not be reintroduced as extension data.
const retiredLedgerPreferenceKeys = {
  'quietHoursEnabled',
  'biometricLockEnabled',
};

/// Wallet fields this app version does not understand.
///
/// A newer app, the PWA or the MCP host may write top-level sections or
/// record fields this version has no model for. They are captured on decode
/// and written back unchanged on encode, so an older app never strips them.
@immutable
class LedgerUnknownFields {
  const LedgerUnknownFields({
    this.root = const {},
    this.preferences = const {},
    this.records = const {},
    this.sourceVersion,
  });

  static const none = LedgerUnknownFields();

  /// Unknown top-level keys of the wallet document.
  final Map<String, Object?> root;

  /// Unknown keys of the `preferences` object.
  final Map<String, Object?> preferences;

  /// Unknown keys per record: collection name, then record id.
  final Map<String, Map<String, Map<String, Object?>>> records;

  /// Wallet format version the data was written with, when it said so.
  final int? sourceVersion;

  bool get isEmpty =>
      root.isEmpty &&
      preferences.isEmpty &&
      records.isEmpty &&
      sourceVersion == null;

  /// True when the data came from a newer wallet format than [supported].
  bool isNewerThan(int supported) =>
      sourceVersion != null && sourceVersion! > supported;

  /// Adds [known] to the unknown fields of record [id] in [collection].
  /// Known fields win.
  Map<String, Object?> recordJson(
    String collection,
    String id,
    Map<String, Object?> known,
  ) {
    final unknown = records[collection]?[id];
    if (unknown == null || unknown.isEmpty) return known;
    return {...unknown, ...known};
  }

  /// This set with [other] laid on top: [other] wins for every key and
  /// record it has.
  LedgerUnknownFields overlaidWith(LedgerUnknownFields other) {
    if (other.isEmpty) return this;
    if (isEmpty) return other;
    final mergedRecords = <String, Map<String, Map<String, Object?>>>{
      for (final entry in records.entries) entry.key: {...entry.value},
    };
    for (final entry in other.records.entries) {
      final collection = mergedRecords[entry.key] ??= {};
      for (final record in entry.value.entries) {
        collection[record.key] = {...?collection[record.key], ...record.value};
      }
    }
    final versions = [?sourceVersion, ?other.sourceVersion];
    return LedgerUnknownFields(
      root: {...root, ...other.root},
      preferences: {...preferences, ...other.preferences},
      records: mergedRecords,
      sourceVersion: versions.isEmpty
          ? null
          : versions.reduce((a, b) => a > b ? a : b),
    );
  }
}

/// Collects [LedgerUnknownFields] while a wallet is decoded.
class LedgerUnknownFieldsCollector {
  final _root = <String, Object?>{};
  final _preferences = <String, Object?>{};
  final _records = <String, Map<String, Map<String, Object?>>>{};
  int? sourceVersion;

  /// Decodes [json] with [decode]; every key [decode] never reads is kept as
  /// an unknown top-level field.
  T root<T>(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) decode, {
    Set<String> alsoKnown = const {},
  }) {
    final tracked = _ReadTrackingMap(json);
    final value = decode(tracked);
    _root.addAll(tracked.unread(alsoKnown));
    return value;
  }

  T preferences<T>(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) decode,
  ) {
    final tracked = _ReadTrackingMap(json);
    final value = decode(tracked);
    _preferences.addAll(tracked.unread(retiredLedgerPreferenceKeys));
    return value;
  }

  /// Decodes one record of [collection], keeping the fields [decode] skips.
  T record<T>(
    String collection,
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) decode,
  ) {
    final tracked = _ReadTrackingMap(json);
    final value = decode(tracked);
    final id = json['id'];
    final unknown = tracked.unread();
    if (id is String && unknown.isNotEmpty) {
      (_records[collection] ??= {})[id] = unknown;
    }
    return value;
  }

  LedgerUnknownFields build() {
    final fields = LedgerUnknownFields(
      root: Map.unmodifiable(_root),
      preferences: Map.unmodifiable(_preferences),
      records: Map.unmodifiable(_records),
      sourceVersion: sourceVersion,
    );
    return fields.isEmpty ? LedgerUnknownFields.none : fields;
  }
}

class _ReadTrackingMap extends MapBase<String, dynamic> {
  _ReadTrackingMap(this._inner);

  final Map<String, dynamic> _inner;
  final _read = <Object?>{};

  Map<String, Object?> unread([Set<String> alsoKnown = const {}]) => {
    for (final entry in _inner.entries)
      if (!_read.contains(entry.key) && !alsoKnown.contains(entry.key))
        entry.key: entry.value,
  };

  @override
  dynamic operator [](Object? key) {
    _read.add(key);
    return _inner[key];
  }

  @override
  bool containsKey(Object? key) {
    _read.add(key);
    return _inner.containsKey(key);
  }

  @override
  void operator []=(String key, dynamic value) => _inner[key] = value;

  @override
  void clear() => _inner.clear();

  @override
  Iterable<String> get keys => _inner.keys;

  @override
  dynamic remove(Object? key) => _inner.remove(key);
}
