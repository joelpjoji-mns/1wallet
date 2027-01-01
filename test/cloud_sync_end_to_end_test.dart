// Cloud sync through the real controllers, the real `cloud_firestore` package
// and an in-memory backend: what reaches the cloud, what comes back, and what
// survives when requests fail, race or arrive in the middle of a sign-out.
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_write_guard.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';

import 'fake_firestore.dart';
import 'sync_device.dart';

const _uid = 'owner-a';
const _chunk0 = 'users/$_uid/wallet_backups/chunk_0';

void main() {
  late SyncLab lab;
  late FakeFirestore cloud;

  setUpAll(SyncLab.initialize);
  setUp(() {
    lab = SyncLab.create();
    cloud = lab.cloud;
  });
  tearDown(() => CloudSyncController.readOnlyModeOverrideForTesting = null);

  void scenario(String name, Future<void> Function() body) =>
      test(name, () => lab.run(body));

  /// A synced phone with one account and one entry, `first`.
  Future<(SyncDevice, Account)> syncedPhone() async {
    final phone = lab.device();
    await phone.start(uid: _uid);
    await phone.connected();
    final account = await phone.addAccount('Checking', openingMinor: 50000);
    await phone.spend(account.id, 1200, id: 'first');
    await phone.synced();
    return (phone, account);
  }

  /// Adds one entry to the cloud wallet as another phone would.
  void addFromOtherPhone(String id) {
    final wallet = cloud.walletOf(_uid);
    cloud.writeWalletFromOtherDevice(
      _uid,
      wallet.copyWith(
        transactions: [
          ...wallet.transactions,
          wallet.transactions.first.copyWith(id: id),
        ],
      ),
    );
  }

  /// Runs [action] just before the next upload is committed.
  void beforeNextCommit(void Function() action) {
    var done = false;
    cloud.onRequest = (kind, _) {
      if (kind != 'commit' || done) return;
      done = true;
      action();
    };
    addTearDown(() => expect(done, isTrue, reason: 'No upload was attempted.'));
  }

  Future<void> idleFor(SyncDevice phone, Duration duration) async {
    lab.timers.elapse(duration);
    await phone.until(() => !phone.busy, 'sync to settle');
  }

  Future<void> failed(SyncDevice phone) => phone.until(
    () => phone.status.phase == CloudSyncPhase.error,
    'the failure to be reported',
  );

  group('backup and restore', () {
    scenario('a newer downloaded snapshot cannot be uploaded', () async {
      await syncedPhone();
      final futureWallet = cloud
          .walletOf(_uid)
          .copyWith(
            unknownFields: const LedgerUnknownFields(
              sourceVersion: currentLedgerStateVersion + 1,
            ),
          );
      cloud.writeWalletFromOtherDevice(_uid, futureWallet);
      final revision = cloud.revisionOf(_uid);
      final phone = lab.device();
      await phone.start(uid: _uid);
      await phone.connected();
      final result = await phone.sync.uploadSnapshot(reason: 'user-overwrite');
      expect(result.outcome, CloudWriteOutcome.deferred);
      expect(phone.status.block?.kind, CloudSyncBlockKind.newerSchema);
      expect(cloud.revisionOf(_uid), revision);
    });

    scenario('newer cloud schema blocks even explicit overwrite', () async {
      final (phone, account) = await syncedPhone();
      await phone.spend(account.id, 9, id: 'local-change');
      cloud.documents['users/$_uid']!['ledgerVersion'] =
          currentLedgerStateVersion + 1;
      final revision = cloud.revisionOf(_uid);
      final result = await phone.sync.uploadSnapshot(reason: 'user-overwrite');
      expect(result.outcome, CloudWriteOutcome.deferred);
      expect(phone.status.block?.kind, CloudSyncBlockKind.newerSchema);
      expect(cloud.revisionOf(_uid), revision);
      expect(entriesOf(cloud.walletOf(_uid)), {'first': 1200});
      expect(await phone.hasUnsyncedFlag, isTrue);
    });

    scenario('a wallet made on one phone opens unchanged on another', () async {
      final (phone, account) = await syncedPhone();
      await phone.spend(
        account.id,
        999,
        id: 'note',
        notes: 'Café ☕ «naïve» 東京',
        on: DateTime(2025, 12, 31, 23, 59),
      );
      await phone.synced();
      final revision = cloud.revisionOf(_uid);

      final second = lab.device();
      await second.start(uid: _uid);
      await second.connected();

      expect(second.entries, {'first': 1200, 'note': 999});
      expect(second.balance(account.id), 50000 - 1200 - 999);
      final note = second.wallet.transactions.firstWhere((t) => t.id == 'note');
      expect(note.notes, 'Café ☕ «naïve» 東京');
      expect(note.occurredAt, DateTime(2025, 12, 31, 23, 59));
      expect(
        cloud.revisionOf(_uid),
        revision,
        reason: 'Downloading a wallet must not write to the cloud.',
      );
    });

    scenario('only allowed fields and the owner path are written', () async {
      await syncedPhone();
      expect(
        cloud.documents['users/$_uid']!.keys.toSet().difference(
          allowedUserDocumentKeys,
        ),
        isEmpty,
      );
      expect(cloud.documents.keys.toSet(), {'users/$_uid', _chunk0});
    });

    scenario('restarting a synced phone uploads nothing', () async {
      final (phone, _) = await syncedPhone();
      final commits = cloud.commits;
      await phone.start(uid: _uid);
      await phone.connected();
      await phone.sync.fullSync(reason: 'resume');
      await idleFor(phone, const Duration(minutes: 10));
      expect(cloud.commits, commits);
      expect(phone.entries, {'first': 1200});
    });

    scenario('a wallet over one chunk round-trips and shrinks again', () async {
      final (phone, account) = await syncedPhone();
      final random = Random(3);
      final noise = String.fromCharCodes([
        for (var i = 0; i < 1400000; i++) 33 + random.nextInt(90),
      ]);
      await phone.spend(account.id, 1, id: 'large', notes: noise);
      await phone.synced();
      expect(cloud.chunkPaths(_uid), hasLength(2));

      final second = lab.device();
      await second.start(uid: _uid);
      await second.connected();
      final large = second.wallet.transactions.firstWhere(
        (t) => t.id == 'large',
      );
      expect(large.notes == noise, isTrue, reason: 'The note was altered.');

      await second.ledger.deleteTransaction('large');
      await second.synced();
      expect(cloud.chunkPaths(_uid), [
        _chunk0,
      ], reason: 'A stale second chunk would corrupt the next restore.');
      expect(entriesOf(cloud.walletOf(_uid)), {'first': 1200});
    });

    scenario('verification reports match, mismatch and failure', () async {
      final (phone, account) = await syncedPhone();
      await phone.sync.verifyCloudBackup();
      expect(phone.status.cloudVerificationStatus, contains('matched'));
      expect(phone.status.verifiedCloudRevision, cloud.revisionOf(_uid));

      await phone.spend(account.id, 5, id: 'local-only');
      await phone.sync.verifyCloudBackup();
      expect(phone.status.cloudVerificationStatus, contains('Device has 2'));

      cloud.goOffline();
      await phone.sync.verifyCloudBackup();
      expect(phone.status.cloudVerificationStatus, contains('failed'));
      expect(phone.status.isVerifyingCloud, isFalse);
    });

    scenario(
      'verification rejects equal counts with different amounts',
      () async {
        final (phone, account) = await syncedPhone();
        await phone.spend(account.id, 1300, id: 'first');
        await phone.sync.verifyCloudBackup();
        expect(
          phone.status.cloudVerificationStatus,
          contains('content differs'),
        );
        expect(phone.status.cloudVerificationStatus, contains('Device has 1'));
        expect(
          cloud.walletOf(_uid).transactions.single.amount.amountMinor,
          1200,
        );
      },
    );
  });

  group('two phones', () {
    scenario('concurrent edits are reported until dismissed', () async {
      final (phone, account) = await syncedPhone();
      await phone.stop();
      final other = cloud.walletOf(_uid);
      cloud.writeWalletFromOtherDevice(
        _uid,
        other.copyWith(
          transactions: [
            other.transactions.single.copyWith(notes: 'cloud edit'),
          ],
        ),
      );
      cloud.goOffline();
      await phone.start(uid: _uid);
      await phone.spend(account.id, 1400, id: 'first');
      await phone.stop();
      cloud.goOnline();
      await phone.start(uid: _uid);
      await phone.connected();
      await phone.synced();
      expect(phone.entries['first'], 1400);
      expect(
        phone.status.conflicts,
        contains(
          const LedgerMergeConflict(
            'transaction:first',
            LedgerConflictResolution.keptThisDevice,
          ),
        ),
      );
      phone.sync.dismissConflicts();
      expect(phone.status.conflicts, isEmpty);
    });
    scenario('an open phone picks up edits and deletions live', () async {
      final (phone, account) = await syncedPhone();
      await phone.spend(account.id, 300, id: 'second');
      await phone.synced();
      const edited = Money(amountMinor: 450, currency: 'USD');
      final other = cloud.walletOf(_uid);
      cloud.writeWalletFromOtherDevice(
        _uid,
        other.copyWith(
          transactions: [
            for (final t in other.transactions)
              if (t.id != 'first')
                t.copyWith(amount: edited, baseAmount: edited),
          ],
        ),
      );
      await phone.until(
        () => phone.entries['second'] == 450 && !phone.busy,
        'the live update',
      );
      expect(phone.entries, {'second': 450});
      expect(await phone.hasUnsyncedFlag, isFalse);
    });

    scenario('edits and deletions made on both phones are kept', () async {
      final (phone, account) = await syncedPhone();
      await phone.spend(account.id, 700, id: 'shared');
      await phone.spend(account.id, 800, id: 'dropped');
      await phone.synced();
      await phone.stop();

      // The other phone adds one entry, edits `shared` and deletes `dropped`.
      final other = cloud.walletOf(_uid);
      cloud.writeWalletFromOtherDevice(
        _uid,
        other.copyWith(
          transactions: [
            for (final t in other.transactions)
              if (t.id == 'shared')
                t.copyWith(notes: 'edited elsewhere')
              else if (t.id != 'dropped')
                t,
            other.transactions
                .firstWhere((t) => t.id == 'first')
                .copyWith(id: 'theirs'),
          ],
        ),
      );
      // This phone was offline and made its own changes.
      cloud.goOffline();
      await phone.start(uid: _uid);
      await phone.spend(account.id, 42, id: 'mine');
      await phone.ledger.deleteTransaction('first');
      await phone.stop();

      cloud.goOnline();
      await phone.start(uid: _uid);
      await phone.connected();
      await phone.synced();

      const expected = {'shared': 700, 'theirs': 1200, 'mine': 42};
      expect(phone.entries, expected);
      expect(entriesOf(cloud.walletOf(_uid)), expected);
      expect(
        phone.wallet.transactions.firstWhere((t) => t.id == 'shared').notes,
        'edited elsewhere',
      );
      expect(phone.balance(account.id), 50000 - 700 - 1200 - 42);
    });

    scenario('a write landing during an upload is never lost', () async {
      final (phone, account) = await syncedPhone();
      beforeNextCommit(() => addFromOtherPhone('raced-in'));
      await phone.spend(account.id, 77, id: 'mine');
      await phone.synced();
      const expected = {'first': 1200, 'raced-in': 1200, 'mine': 77};
      expect(entriesOf(cloud.walletOf(_uid)), expected);
      expect(phone.entries, expected);
    });

    for (final seed in [1, 7, 42, 2025]) {
      scenario('random edits on two phones converge, seed $seed', () async {
        final random = Random(seed);
        final (first, account) = await syncedPhone();
        final second = lab.device();
        await second.start(uid: _uid);
        await second.connected();
        // What a person expects: an entry exists until someone deletes it.
        final expected = {'first': 1200};

        for (var round = 0; round < 8; round++) {
          final phone = round.isEven ? first : second;
          final offline = random.nextBool();
          if (offline) cloud.goOffline();
          await phone.start(uid: _uid);
          if (!offline) await phone.connected();
          for (var step = 0; step < 1 + random.nextInt(3); step++) {
            final known = phone.entries.keys.toList()..sort();
            if (known.length > 1 && random.nextInt(4) == 0) {
              final id = known[random.nextInt(known.length)];
              await phone.ledger.deleteTransaction(id);
              expected.remove(id);
            } else {
              final id = 's$seed-r$round-$step';
              expected[id] = 1 + random.nextInt(9999);
              await phone.spend(account.id, expected[id]!, id: id);
            }
          }
          if (!offline) await phone.synced();
          await phone.stop();
          cloud.goOnline();
        }
        for (final phone in [first, second, first]) {
          await phone.start(uid: _uid);
          await phone.connected();
          await phone.synced();
        }
        expect(first.entries, expected, reason: 'seed $seed, first phone');
        await second.start(uid: _uid);
        await second.connected();
        expect(second.entries, expected, reason: 'seed $seed, second phone');
        expect(entriesOf(cloud.walletOf(_uid)), expected);
      });
    }
  });

  group('when requests fail', () {
    scenario('an edit made offline survives a restart and uploads', () async {
      final (phone, account) = await syncedPhone();
      cloud.goOffline();
      await phone.spend(account.id, 250, id: 'offline-edit');
      lab.timers.elapse(const Duration(milliseconds: uploadDebounceMs));
      await failed(phone);
      expect(phone.status.pendingUpload, isTrue);
      expect(await phone.hasUnsyncedFlag, isTrue);
      expect(entriesOf(cloud.walletOf(_uid)), {'first': 1200});

      await phone.stop();
      cloud.goOnline();
      await phone.start(uid: _uid);
      await phone.connected();
      await phone.synced();
      expect(entriesOf(cloud.walletOf(_uid)), {
        'first': 1200,
        'offline-edit': 250,
      });
    });

    scenario('a failed upload is retried after 15 seconds, once', () async {
      final (phone, account) = await syncedPhone();
      final revision = cloud.revisionOf(_uid)!;
      cloud.goOffline();
      await phone.spend(account.id, 250, id: 'retry-me');
      lab.timers.elapse(const Duration(milliseconds: uploadDebounceMs));
      await failed(phone);
      cloud.goOnline();
      await idleFor(phone, const Duration(seconds: 14));
      expect(cloud.revisionOf(_uid), revision);
      lab.timers.elapse(const Duration(seconds: 1));
      await phone.until(
        () => cloud.revisionOf(_uid) == revision + 1 && !phone.busy,
        'the retry',
      );
      await idleFor(phone, const Duration(minutes: 10));
      expect(cloud.revisionOf(_uid), revision + 1);
      expect(await phone.hasUnsyncedFlag, isFalse);
    });

    scenario(
      'repeated failures pause uploads; a manual one recovers',
      () async {
        final (phone, account) = await syncedPhone();
        cloud.goOffline();
        await phone.spend(account.id, 9, id: 'stuck');
        for (var i = 0; i < uploadFailureCircuitBreakerThreshold; i++) {
          await phone.sync.uploadSnapshot(reason: 'auto');
        }
        final requests = cloud.requests.length;
        final paused = await phone.sync.uploadSnapshot(reason: 'auto');
        expect(paused.outcome, CloudWriteOutcome.deferred);
        expect(cloud.requests, hasLength(requests));
        expect(phone.status.pendingUpload, isTrue);

        cloud.goOnline();
        final manual = await phone.sync.uploadSnapshot(reason: 'manual');
        expect(manual.outcome, CloudWriteOutcome.uploaded);
        expect(entriesOf(cloud.walletOf(_uid)), {'first': 1200, 'stuck': 9});
      },
    );

    scenario('a phone started offline connects later, backing off', () async {
      final (phone, _) = await syncedPhone();
      cloud.goOffline();
      await phone.start(uid: _uid);
      await failed(phone);
      expect(phone.entries, {'first': 1200});
      expect(phone.status.bootstrapComplete, isFalse);

      final requests = cloud.requests.length;
      await idleFor(phone, const Duration(seconds: 14));
      expect(cloud.requests, hasLength(requests));
      lab.timers.elapse(const Duration(seconds: 1));
      await phone.until(
        () => cloud.requests.length > requests && !phone.busy,
        'the first retry',
      );
      final afterRetry = cloud.requests.length;
      await idleFor(phone, const Duration(seconds: 29));
      expect(cloud.requests, hasLength(afterRetry));
      cloud.goOnline();
      lab.timers.elapse(const Duration(seconds: 1));
      await phone.connected();
      expect(phone.status.error, isNull);
      expect(phone.entries, {'first': 1200});
    });

    final damage = <String, void Function(FakeFirestore)>{
      'the first part is missing': (cloud) => cloud.apply(
        set: {
          'users/$_uid/wallet_backups/chunk_1': {
            ...cloud.documents[_chunk0]!,
            'index': 1,
          },
        },
        delete: [_chunk0],
      ),
      'the data is cut short': (cloud) {
        final bytes = (cloud.documents[_chunk0]!['data'] as Blob).bytes;
        cloud.apply(
          set: {
            _chunk0: {
              'index': 0,
              'data': Blob(Uint8List.sublistView(bytes, 0, bytes.length ~/ 2)),
            },
          },
        );
      },
      'the data is not a wallet': (cloud) => cloud.apply(
        set: {
          _chunk0: {
            'index': 0,
            'data': Blob(Uint8List.fromList(List.filled(64, 7))),
          },
        },
      ),
      'every part is missing': (cloud) =>
          cloud.apply(delete: cloud.chunkPaths(_uid)),
    };
    for (final MapEntry(key: name, value: damageCloud) in damage.entries) {
      scenario('a damaged cloud wallet is reported, not used: $name', () async {
        final (phone, account) = await syncedPhone();
        await phone.stop();
        damageCloud(cloud);
        cloud.apply(
          set: {
            'users/$_uid': {
              ...cloud.documents['users/$_uid']!,
              'cloudRevision': cloud.revisionOf(_uid)! + 1,
              'lastWriterDeviceId': 'other-device',
            },
          },
        );
        final stored = Map.of(cloud.documents);

        await phone.start(uid: _uid);
        await failed(phone);
        expect(phone.status.error, isNotEmpty);
        expect(phone.entries, {'first': 1200});
        expect(phone.balance(account.id), 50000 - 1200);

        final newPhone = lab.device();
        await newPhone.start(uid: _uid);
        await failed(newPhone);
        await idleFor(newPhone, const Duration(minutes: 10));
        expect(
          cloud.documents,
          stored,
          reason: 'A phone that could not read the backup must not replace it.',
        );
      });
    }

    scenario('a wallet that changes mid-download is read again', () async {
      final (phone, _) = await syncedPhone();
      await phone.stop();
      var changed = false;
      cloud.onRequest = (kind, path) {
        if (kind != 'list' || changed) return;
        changed = true;
        // The list below still returns the version that was requested.
        final stale = cloud.documents[_chunk0]!;
        addFromOtherPhone('newer');
        final fresh = cloud.documents[_chunk0]!;
        cloud.documents[_chunk0] = stale;
        scheduleMicrotask(() => cloud.documents[_chunk0] = fresh);
      };
      final second = lab.device();
      await second.start(uid: _uid);
      await second.connected();
      expect(changed, isTrue);
      expect(second.entries, {'first': 1200, 'newer': 1200});
      expect(second.status.metadata?.lastCloudRevision, cloud.revisionOf(_uid));
    });

    scenario('a cloud wallet that never stops changing is an error', () async {
      final (phone, _) = await syncedPhone();
      await phone.stop();
      cloud.onRequest = (kind, path) {
        if (kind == 'list') {
          cloud.writeWalletFromOtherDevice(_uid, cloud.walletOf(_uid));
        }
      };
      final second = lab.device();
      await second.start(uid: _uid);
      await failed(second);
      expect(second.entries, isEmpty);
    });
  });

  group('choosing a side', () {
    scenario('keeping this phone replaces the cloud copy', () async {
      final (phone, account) = await syncedPhone();
      await phone.spend(account.id, 5, id: 'mine');
      await phone.ledger.deleteTransaction('first');
      final result = await phone.sync.overwriteCloudWithLocal();
      expect(result.outcome, CloudWriteOutcome.uploaded);
      expect(entriesOf(cloud.walletOf(_uid)), {'mine': 5});
    });

    scenario('keeping this phone stops if the cloud just changed', () async {
      final (phone, account) = await syncedPhone();
      await phone.spend(account.id, 5, id: 'mine');
      beforeNextCommit(() => addFromOtherPhone('theirs'));
      final result = await phone.sync.overwriteCloudWithLocal();
      expect(result.outcome, CloudWriteOutcome.failed);
      expect(result.message, contains('Nothing was replaced'));
      expect(entriesOf(cloud.walletOf(_uid)), {'first': 1200, 'theirs': 1200});
      expect(phone.entries, {'first': 1200, 'mine': 5});
      expect(await phone.hasUnsyncedFlag, isTrue);
    });

    scenario(
      'using the cloud copy drops local edits only if it works',
      () async {
        final (phone, account) = await syncedPhone();
        await phone.spend(account.id, 5, id: 'mine');
        cloud.goOffline();
        await phone.sync.useCloudCopy();
        expect(phone.status.phase, CloudSyncPhase.error);
        expect(phone.entries, {'first': 1200, 'mine': 5});
        expect(await phone.hasUnsyncedFlag, isTrue);

        cloud.goOnline();
        await phone.sync.useCloudCopy();
        expect(phone.entries, {'first': 1200});
        expect(await phone.hasUnsyncedFlag, isFalse);
        expect(entriesOf(cloud.walletOf(_uid)), {'first': 1200});
      },
    );
  });

  group('accounts and modes stay apart', () {
    scenario('an empty phone never replaces a cloud wallet', () async {
      await syncedPhone();
      final stored = Map.of(cloud.documents);
      cloud.onRequest = (kind, path) {
        if (kind == 'list') throw FakeFirestore.unavailable();
      };
      final second = lab.device();
      await second.start(uid: _uid);
      await failed(second);
      cloud.goOnline();
      for (final reason in ['auto', 'retry', 'manual', 'seed', 'onboarding']) {
        final result = await second.sync.uploadSnapshot(reason: reason);
        expect(
          result.outcome,
          isNot(CloudWriteOutcome.uploaded),
          reason: reason,
        );
      }
      expect(cloud.documents, stored);
    });

    scenario('signing out mid-download leaves nothing behind', () async {
      await syncedPhone();
      final second = lab.device();
      await second.start();
      final gate = Completer<void>();
      final reached = Completer<void>();
      cloud.onRequest = (kind, path) async {
        if (kind != 'list') return;
        if (!reached.isCompleted) reached.complete();
        await gate.future;
      };
      second.auth!.signInUser = syntheticUser(_uid);
      final auth = second.container.read(authControllerProvider.notifier);
      await auth.signInWithGoogle();
      await reached.future;
      await second.sync.handleSignOut(endingUserId: _uid);
      await second.ledger.clearSessionOnSignOut();
      await auth.signOut();
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(second.entries, isEmpty);
      expect(second.wallet.userId, 'local-user');
      expect(second.status.phase, CloudSyncPhase.disabled);
    });

    scenario("one account's wallet is never uploaded to another", () async {
      final (phone, account) = await syncedPhone();
      cloud.goOffline();
      await phone.spend(account.id, 66, id: 'private-to-a');
      await phone.stop();
      cloud.goOnline();
      final ownerDocs = Map.of(cloud.documents);

      await phone.start(uid: 'owner-b');
      await phone.connected();
      await idleFor(phone, const Duration(minutes: 10));
      expect(phone.entries, isEmpty);
      expect(cloud.chunkPaths('owner-b'), isEmpty);
      expect({
        for (final path in ownerDocs.keys) path: cloud.documents[path],
      }, ownerDocs);
    });

    scenario('offline mode never contacts the cloud', () async {
      final phone = lab.device();
      await phone.start(offlineMode: true);
      final account = await phone.addAccount('Cash box', openingMinor: 100);
      await phone.spend(account.id, 30, id: 'private');
      await phone.sync.checkAndTriggerSync(fromResume: true);
      await phone.sync.fullSync(reason: 'manual');
      await phone.sync.uploadSnapshot(reason: 'manual');
      await phone.sync.overwriteCloudWithLocal();
      await phone.sync.mergeWithCloud();
      await phone.sync.useCloudCopy();
      lab.timers.elapse(const Duration(hours: 1));
      await phone.start(offlineMode: true);
      expect(phone.entries, {'private': 30});
      expect(phone.status.phase, CloudSyncPhase.disabled);
      expect(await phone.sync.hasPendingLocalChanges(), isFalse);
      expect(cloud.requests, isEmpty);
    });

    scenario('a read-only client downloads but never writes', () async {
      final (phone, _) = await syncedPhone();
      await phone.stop();
      final commits = cloud.commits;
      CloudSyncController.readOnlyModeOverrideForTesting = true;
      final web = lab.device();
      await web.start(uid: _uid);
      await web.connected();
      expect(web.entries, {'first': 1200});
      for (final result in [
        await web.sync.uploadSnapshot(reason: 'manual'),
        await web.sync.overwriteCloudWithLocal(),
        await web.sync.mergeWithCloud(),
      ]) {
        expect(result.outcome, CloudWriteOutcome.unavailable);
      }
      await idleFor(web, const Duration(minutes: 10));
      expect(cloud.commits, commits);
    });
  });

  group('safety stops', () {
    /// A synced phone with six entries.
    Future<(SyncDevice, Account)> fullPhone() async {
      final (phone, account) = await syncedPhone();
      for (var i = 0; i < 5; i++) {
        await phone.spend(account.id, 100 + i, id: 'e$i');
      }
      await phone.synced();
      return (phone, account);
    }

    scenario('an unreadable wallet never syncs and keeps recovery', () async {
      final (phone, account) = await fullPhone();
      final synced = entriesOf(cloud.walletOf(_uid));
      cloud.goOffline();
      await phone.spend(account.id, 7, id: 'offline');
      await phone.stop();
      expect(await phone.hasUnsyncedFlag, isTrue);
      await phone.corruptStoredWallet();
      cloud.goOnline();
      final commits = cloud.commits;

      await phone.start(uid: _uid);
      await phone.until(() => phone.status.isBlocked, 'sync to pause');
      phone.sync.retryBootstrap();
      await phone.sync.checkAndTriggerSync(fromResume: true);
      await phone.sync.fullSync(reason: 'manual');
      for (final result in [
        await phone.sync.uploadSnapshot(reason: 'manual'),
        await phone.sync.mergeWithCloud(),
        await phone.sync.overwriteCloudWithLocal(),
      ]) {
        expect(result.outcome, CloudWriteOutcome.unavailable);
      }
      await idleFor(phone, const Duration(minutes: 10));
      // Leaving the app must not save the empty wallet over the damaged one.
      await phone.stop();
      await phone.start(uid: _uid);
      await idleFor(phone, const Duration(minutes: 10));

      expect(cloud.commits, commits);
      expect(entriesOf(cloud.walletOf(_uid)), synced);
      expect(
        phone.container.read(ledgerLoadStateProvider).errorMessage,
        isNotNull,
      );
      expect(
        phone.status.block?.kind,
        CloudSyncBlockKind.localWalletUnreadable,
      );
      expect(phone.status.phase, isNot(CloudSyncPhase.error));
    });

    scenario('deleting most entries waits for confirmation', () async {
      final (phone, _) = await fullPhone();
      final commits = cloud.commits;
      for (var i = 0; i < 5; i++) {
        await phone.ledger.deleteTransaction('e$i');
      }
      await phone.ledger.flushPendingWrites();
      await idleFor(phone, const Duration(minutes: 10));
      expect(cloud.commits, commits);
      expect(entriesOf(cloud.walletOf(_uid)), hasLength(6));
      expect(phone.status.block?.kind, CloudSyncBlockKind.massDeletion);
      expect(phone.status.blockedReason, contains('5 of 7'));
      expect(phone.status.pendingUpload, isTrue);

      final result = await phone.sync.confirmBlockedUpload();
      expect(result.outcome, CloudWriteOutcome.uploaded);
      expect(entriesOf(cloud.walletOf(_uid)), {'first': 1200});
      expect(phone.status.isBlocked, isFalse);
    });

    scenario('a few deletions still sync on their own', () async {
      final (phone, _) = await fullPhone();
      await phone.ledger.deleteTransaction('e0');
      await phone.ledger.deleteTransaction('e1');
      await phone.synced();
      expect(entriesOf(cloud.walletOf(_uid)).keys, isNot(contains('e0')));
      expect(phone.status.isBlocked, isFalse);
    });

    scenario('an empty phone says why it is not uploading', () async {
      await syncedPhone();
      final stored = Map.of(cloud.documents);
      cloud.onRequest = (kind, path) {
        if (kind == 'list') throw FakeFirestore.unavailable();
      };
      final second = lab.device();
      await second.start(uid: _uid);
      await failed(second);
      cloud.goOnline();
      final result = await second.sync.uploadSnapshot(reason: 'manual');
      expect(result.outcome, CloudWriteOutcome.deferred);
      expect(second.status.block?.kind, CloudSyncBlockKind.emptyLocalWallet);
      expect(second.status.blockedReason, isNotEmpty);
      expect(second.status.pendingUpload, isTrue);
      expect(cloud.documents, stored);
    });

    scenario('an interrupted cloud copy keeps local edits unsynced', () async {
      final (phone, account) = await syncedPhone();
      await phone.spend(account.id, 5, id: 'mine');
      final reached = Completer<void>();
      cloud.onRequest = (kind, path) async {
        if (kind != 'list') return;
        if (!reached.isCompleted) reached.complete();
        await Completer<void>().future;
      };
      unawaited(phone.sync.useCloudCopy());
      await reached.future;
      // The app is closed before the download finishes.
      expect(await phone.hasUnsyncedFlag, isTrue);
    });
  });

  group('missing cloud data', () {
    scenario('old per-record collections are never restored', () async {
      await syncedPhone();
      expect(
        cloud.documents['users/$_uid']!['ledgerVersion'],
        currentLedgerStateVersion,
      );
      cloud.documents.remove(_chunk0);
      cloud.documents['users/$_uid/accounts/old'] = {
        'id': 'old',
        'name': 'Stale 2019 account',
      };
      cloud.documents['users/$_uid/transactions/old-t'] = {
        'id': 'old-t',
        'accountId': 'old',
        'amountMinor': 100,
      };
      final commits = cloud.commits;

      final second = lab.device();
      await second.start(uid: _uid);
      await failed(second);
      expect(second.entries, isEmpty);
      expect(second.wallet.accounts.where((a) => a.id == 'old'), isEmpty);
      expect(cloud.commits, commits, reason: 'Nothing may be uploaded.');
    });

    scenario('a backup with a missing chunk is an error', () async {
      final (phone, account) = await syncedPhone();
      final random = Random(5);
      final noise = String.fromCharCodes([
        for (var i = 0; i < 1400000; i++) 33 + random.nextInt(90),
      ]);
      await phone.spend(account.id, 1, id: 'large', notes: noise);
      await phone.synced();
      expect(cloud.chunkPaths(_uid), hasLength(2));
      cloud.documents.remove('users/$_uid/wallet_backups/chunk_1');
      final commits = cloud.commits;

      final second = lab.device();
      await second.start(uid: _uid);
      await failed(second);
      expect(
        '${second.status.error} ${second.status.errorDetails}',
        contains('1 of 2 chunks'),
      );
      expect(second.entries, isEmpty);
      expect(cloud.commits, commits);
    });
  });
}
