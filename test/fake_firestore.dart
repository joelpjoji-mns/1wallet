/// In-memory Firestore that plugs in below the real `cloud_firestore`
/// package, so production sync code runs unchanged against it.
///
/// It models what the sync engine depends on: server reads, ordered and
/// limited collection reads, real-time listeners, server timestamps and
/// optimistic transactions that retry when a document they read has changed.
/// It does not evaluate security rules; `firebase/rules.test.mjs` does.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
// ignore: depend_on_referenced_packages
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';

/// Called before every request with its kind (`get`, `list`, `listen` or
/// `commit`) and path. Throw to fail the request, or await to delay it.
typedef FakeRequestHook = FutureOr<void> Function(String kind, String path);

class FakeFirestore extends FirebaseFirestorePlatform {
  FakeFirestore() : super(databaseChoice: '(default)');

  final Map<String, Map<String, dynamic>> documents = {};
  final Map<String, int> _versions = {};
  final _changes = StreamController<Set<String>>.broadcast(sync: true);

  /// Every request the client made, as `kind path`.
  final List<String> requests = [];
  FakeRequestHook? onRequest;

  int get commits => requests.where((r) => r.startsWith('commit ')).length;

  static Object unavailable() => FirebaseException(
    plugin: 'cloud_firestore',
    code: 'unavailable',
    message: 'Synthetic network failure',
  );

  /// Makes this fake the backend of `FirebaseFirestore.instance`.
  void install() {
    _Router.current = this;
    FirebaseFirestorePlatform.instance = _Router();
  }

  void goOffline() => onRequest = (_, _) => throw unavailable();
  void goOnline() => onRequest = null;

  /// Applies a change made by someone else, without counting as a request.
  void apply({
    Map<String, Map<String, dynamic>> set = const {},
    Iterable<String> delete = const [],
  }) {
    final resolved = {
      for (final MapEntry(key: path, value: data) in set.entries)
        path: {
          for (final field in data.entries) field.key: _resolve(field.value),
        },
    };
    for (final path in delete) {
      documents.remove(path);
      _versions[path] = (_versions[path] ?? 0) + 1;
    }
    for (final MapEntry(key: path, value: data) in resolved.entries) {
      documents[path] = data;
      _versions[path] = (_versions[path] ?? 0) + 1;
    }
    _changes.add({...set.keys, ...delete});
  }

  static Object? _resolve(Object? value) {
    if (value == null ||
        value is num ||
        value is String ||
        value is bool ||
        value is Timestamp ||
        value is Blob) {
      return value;
    }
    if (value is List) return [for (final item in value) _resolve(item)];
    if (value is Map) {
      return {
        for (final entry in value.entries) entry.key: _resolve(entry.value),
      };
    }
    // The only sentinel the app uses is a server timestamp.
    final server = FieldValueFactoryPlatform.instance.serverTimestamp();
    if (value is FieldValuePlatform &&
        FieldValuePlatform.getDelegate(value) == server) {
      return Timestamp.now();
    }
    throw UnsupportedError('Unsupported Firestore value: $value');
  }

  Future<void> _request(String kind, String path) async {
    requests.add('$kind $path');
    await Future<void>.value();
    await onRequest?.call(kind, path);
  }

  DocumentSnapshotPlatform _snapshot(String path) => DocumentSnapshotPlatform(
    this,
    path,
    documents[path] == null ? null : Map.of(documents[path]!),
    InternalSnapshotMetadata(hasPendingWrites: false, isFromCache: false),
  );

  @override
  CollectionReferencePlatform collection(String collectionPath) =>
      _Collection(this, collectionPath);

  @override
  DocumentReferencePlatform doc(String documentPath) =>
      _Document(this, documentPath);

  @override
  Future<T?> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final transaction = _Transaction(this);
      final result = await transactionHandler(transaction);
      final paths = transaction.writes.keys.toList()..sort();
      await _request('commit', paths.first);
      final stale = transaction.reads.entries.any(
        (read) => (_versions[read.key] ?? 0) != read.value,
      );
      if (stale) continue;
      apply(
        set: {
          for (final write in transaction.writes.entries)
            write.key: ?write.value,
        },
        delete: [
          for (final write in transaction.writes.entries)
            if (write.value == null) write.key,
        ],
      );
      return result;
    }
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'aborted',
      message: 'Synthetic transaction contention',
    );
  }
}

/// `FirebaseFirestore.instance` keeps its first delegate for the life of the
/// process, so that delegate forwards to the fake of the running test.
class _Router extends FirebaseFirestorePlatform {
  static late FakeFirestore current;

  @override
  FirebaseFirestorePlatform delegateFor({
    required FirebaseApp app,
    required String databaseId,
  }) => this;

  @override
  CollectionReferencePlatform collection(String collectionPath) =>
      current.collection(collectionPath);

  @override
  DocumentReferencePlatform doc(String documentPath) =>
      current.doc(documentPath);

  @override
  Future<T?> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => current.runTransaction(transactionHandler, maxAttempts: maxAttempts);
}

class _Document extends DocumentReferencePlatform {
  _Document(FakeFirestore super.firestore, super.path);

  FakeFirestore get _db => firestore as FakeFirestore;

  @override
  Future<DocumentSnapshotPlatform> get([
    GetOptions options = const GetOptions(),
  ]) async {
    await _db._request('get', path);
    return _db._snapshot(path);
  }

  @override
  Stream<DocumentSnapshotPlatform> snapshots({
    bool includeMetadataChanges = false,
    required ListenSource listenSource,
  }) {
    _db.requests.add('listen $path');
    late final StreamController<DocumentSnapshotPlatform> controller;
    StreamSubscription<Set<String>>? changes;
    controller = StreamController(
      onListen: () {
        controller.add(_db._snapshot(path));
        changes = _db._changes.stream.listen((paths) {
          if (paths.contains(path)) controller.add(_db._snapshot(path));
        });
      },
      onCancel: () => changes?.cancel(),
    );
    return controller.stream;
  }
}

class _Collection extends CollectionReferencePlatform {
  _Collection(FakeFirestore super.firestore, super.path, {this.by, this.max}) {
    // The base class leaves these unset, but the public query API reads them.
    parameters.addAll({'where': <List>[], 'orderBy': <List>[]});
  }

  final String? by;
  final int? max;
  FakeFirestore get _db => firestore as FakeFirestore;

  @override
  bool get isCollectionGroupQuery => false;

  @override
  DocumentReferencePlatform doc([String? path]) =>
      _Document(_db, '${this.path}/$path');

  @override
  QueryPlatform orderBy(Iterable<List<dynamic>> orders) => _Collection(
    _db,
    path,
    by: (orders.single.first as FieldPath).components.single,
    max: max,
  );

  @override
  QueryPlatform limit(int limit) => _Collection(_db, path, by: by, max: limit);

  @override
  Future<QuerySnapshotPlatform> get([
    GetOptions options = const GetOptions(),
  ]) async {
    await _db._request('list', path);
    final prefix = '$path/';
    final order = by;
    // Like Firestore, a query ordered by a field skips documents without it.
    final paths = [
      for (final MapEntry(:key, :value) in _db.documents.entries)
        if (key.startsWith(prefix) &&
            !key.substring(prefix.length).contains('/') &&
            (order == null || value.containsKey(order)))
          key,
    ]..sort();
    if (order != null) {
      paths.sort(
        (a, b) => (_db.documents[a]![order] as Comparable).compareTo(
          _db.documents[b]![order],
        ),
      );
    }
    return QuerySnapshotPlatform(
      [for (final path in paths.take(max ?? paths.length)) _db._snapshot(path)],
      const [],
      SnapshotMetadataPlatform(false, false),
    );
  }
}

class _Transaction extends TransactionPlatform {
  _Transaction(this._db);

  final FakeFirestore _db;
  final reads = <String, int>{};
  final writes = <String, Map<String, dynamic>?>{};

  @override
  Future<DocumentSnapshotPlatform> get(String documentPath) async {
    await _db._request('get', documentPath);
    reads[documentPath] = _db._versions[documentPath] ?? 0;
    return _db._snapshot(documentPath);
  }

  @override
  TransactionPlatform set(
    String documentPath,
    Map<String, dynamic> data, [
    SetOptions? options,
  ]) {
    writes[documentPath] = data;
    return this;
  }

  @override
  TransactionPlatform delete(String documentPath) {
    writes[documentPath] = null;
    return this;
  }
}

/// Wallet-level view of what is stored for one user.
extension CloudWallet on FakeFirestore {
  int? revisionOf(String uid) =>
      documents['users/$uid']?['cloudRevision'] as int?;

  List<String> chunkPaths(String uid) => [
    for (final path in documents.keys)
      if (path.startsWith('users/$uid/wallet_backups/')) path,
  ]..sort();

  /// Decodes the stored wallet exactly as another device would.
  LedgerState walletOf(String uid) {
    final chunks = [for (final path in chunkPaths(uid)) documents[path]!]
      ..sort((a, b) => (a['index'] as int).compareTo(b['index'] as int));
    final bytes = <int>[
      for (final chunk in chunks) ...(chunk['data'] as Blob).bytes,
    ];
    final json = jsonDecode(
      utf8.decode(const GZipDecoder().decodeBytes(bytes)),
    ) as Map<String, dynamic>;
    return parseCloudRestoreDataForTesting({...json, 'userId': uid});
  }

  /// Replaces the stored wallet the way another device's upload would.
  void writeWalletFromOtherDevice(
    String uid,
    LedgerState wallet, {
    String deviceId = 'other-device',
  }) {
    final json = jsonEncode(encodeCloudSnapshotDataForTesting(wallet));
    final bytes = const GZipEncoder().encode(utf8.encode(json));
    final now = Timestamp.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch,
    );
    apply(
      delete: chunkPaths(uid),
      set: {
        'users/$uid/wallet_backups/chunk_0': {
          'index': 0,
          'data': Blob(Uint8List.fromList(bytes)),
          'updatedAt': now,
        },
        'users/$uid': {
          'cloudRevision': (revisionOf(uid) ?? 0) + 1,
          'updatedAt': now,
          'lastWriterDeviceId': deviceId,
        },
      },
    );
  }
}

/// Holds every timer of a second or longer until [elapse] reaches it, so
/// debounce, retry and backoff delays are exact and take no real time.
class HeldTimers {
  Duration _now = Duration.zero;
  final List<_HeldTimer> _timers = [];

  Duration? get next => pending.isEmpty ? null : pending.first;

  /// Remaining time of each waiting timer, soonest first. Request timeouts
  /// are included; they are cancelled as soon as the request completes.
  List<Duration> get pending => [
    for (final timer in _timers)
      if (timer.isActive) timer.due - _now,
  ]..sort();

  R run<R>(R Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) {
        if (duration < const Duration(seconds: 1)) {
          return parent.createTimer(zone, duration, callback);
        }
        final timer = _HeldTimer(_now + duration, callback);
        _timers.add(timer);
        return timer;
      },
    ),
  );

  void elapse(Duration duration) {
    _now += duration;
    final due = [
      for (final timer in _timers)
        if (timer.isActive && timer.due <= _now) timer,
    ]..sort((a, b) => a.due.compareTo(b.due));
    for (final timer in due) {
      timer.fire();
    }
    _timers.removeWhere((timer) => !timer.isActive);
  }
}

class _HeldTimer implements Timer {
  _HeldTimer(this.due, this._callback);

  final Duration due;
  final void Function() _callback;
  bool _active = true;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }

  @override
  void cancel() => _active = false;
  @override
  bool get isActive => _active;
  @override
  int get tick => _active ? 0 : 1;
}
