import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_session_teardown.dart';
import 'package:one_wallet_flutter/src/offline_mode/offline_mode_controller.dart';

import '../../fake_firestore.dart';
import '../../sync_device.dart';
import '../bdd_context.dart';

const _choices = {
  'this phone': CloudWalletChoice.keepLocal,
  'the cloud wallet': CloudWalletChoice.keepCloud,
  'both wallets': CloudWalletChoice.merge,
};

/// Steps that drive the app's own auth, ledger, upgrade and sync controllers.
/// Only Google sign-in, Firestore and device storage are faked.
void registerJourneySteps(BddContext context) {
  late final lab = SyncLab.create();
  late final phone = lab.device();
  String? signedInAs;

  StepHandler step(Future<void> Function(List<String?> m) body) =>
      (m) => lab.run(() => body(m));
  OfflineModeController upgrade() =>
      phone.container.read(offlineModeControllerProvider.notifier);
  OfflineModeState upgradeState() =>
      phone.container.read(offlineModeControllerProvider);

  Future<void> settle() => phone.until(() => !phone.busy, 'sync to settle');

  Future<void> addEntries(SyncDevice device, String list) async {
    final account = await device.addAccount('Everyday', openingMinor: 500000);
    for (final MapEntry(key: id, value: amount) in _entries(list).entries) {
      await device.spend(account.id, amount, id: id);
    }
  }

  context.given(
    RegExp(r'^my phone has an offline wallet with entries "(.*)"$'),
    step((m) async {
      await phone.start(offlineMode: true);
      await addEntries(phone, m[1]!);
    }),
  );

  context.given(
    RegExp(r'^my phone is signed in as "(.*)" with entries "(.*)"$'),
    step((m) async {
      signedInAs = m[1];
      await phone.start(uid: m[1]);
      await phone.connected();
      await addEntries(phone, m[2]!);
      await phone.synced();
    }),
  );

  context.given(
    RegExp(
      r'^the Google account "(.*)" already has a cloud wallet with entries "(.*)"$',
    ),
    step((m) async {
      final other = lab.device();
      await other.start(uid: m[1]);
      await other.connected();
      await addEntries(other, m[2]!);
      await other.synced();
    }),
  );

  context.given(
    RegExp(r'^the connection is down$'),
    step((_) async => lab.cloud.goOffline()),
  );
  context.given(
    RegExp(r'^uploads are failing$'),
    step(
      (_) async => lab.cloud.onRequest = (kind, _) {
        if (kind == 'commit') throw FakeFirestore.unavailable();
      },
    ),
  );
  context.when(
    RegExp(r'^the connection returns$'),
    step((_) async => lab.cloud.goOnline()),
  );

  context.when(
    RegExp(r'^I close and reopen the app$'),
    step((_) async {
      await phone.start(uid: signedInAs, offlineMode: false);
      if (signedInAs != null) {
        await phone.connected();
        await phone.synced();
      }
    }),
  );

  context.when(
    RegExp(r'^I connect the Google account "(.*)"$'),
    step((m) async {
      phone.auth!.signInUser = syntheticUser(m[1]!);
      await upgrade().startGoogleUpgrade();
      if (upgradeState().stage == OfflineUpgradeStage.completed) {
        signedInAs = m[1];
      }
      await settle();
    }),
  );
  context.when(
    RegExp(r'^I choose to keep "(.*)"$'),
    step((m) async {
      await upgrade().resolveCloudWalletChoice(_choices[m[1]]!);
      signedInAs = phone.container.read(authControllerProvider).user?.id;
      await settle();
    }),
  );
  context.when(
    RegExp(r'^I cancel the upgrade$'),
    step((_) => upgrade().cancelUpgrade()),
  );

  context.when(
    RegExp(r'^I sign out$'),
    step((_) async {
      expect(await signOutAppSession(_ContainerRef(phone.container)), isTrue);
      signedInAs = null;
    }),
  );
  context.when(
    RegExp(r'^I sign in as "(.*)"$'),
    step((m) async {
      await phone.signIn(m[1]!);
      signedInAs = m[1];
    }),
  );

  context.then(
    RegExp(r'^my phone shows the entries "(.*)"$'),
    step((m) async => expect(phone.entries, _entries(m[1]!))),
  );
  context.then(
    RegExp(r'^my phone shows no entries$'),
    step((_) async {
      expect(phone.entries, isEmpty);
      expect(phone.wallet.accounts, isEmpty);
    }),
  );
  context.then(
    RegExp(r'^another phone signed in as "(.*)" shows the entries "(.*)"$'),
    step((m) async {
      final other = lab.device();
      await other.start(uid: m[1]);
      await other.connected();
      expect(other.entries, _entries(m[2]!));
    }),
  );
  context.then(
    RegExp(r'^the cloud wallet of "(.*)" holds the entries "(.*)"$'),
    step((m) async {
      if (signedInAs == m[1]) await phone.synced();
      expect(entriesOf(lab.cloud.walletOf(m[1]!)), _entries(m[2]!));
    }),
  );
  context.then(
    RegExp(r'^"(.*)" has no cloud wallet$'),
    step((m) async => expect(lab.cloud.chunkPaths(m[1]!), isEmpty)),
  );
  context.then(
    RegExp(r'^the cloud was never contacted$'),
    step((_) async {
      lab.timers.elapse(const Duration(hours: 1));
      await settle();
      expect(lab.cloud.requests, isEmpty);
    }),
  );
  context.then(
    RegExp(r'^my phone still has changes to upload$'),
    step((_) async => expect(await phone.hasUnsyncedFlag, isTrue)),
  );
  context.then(
    RegExp(r'^my phone is still in offline mode$'),
    step((_) async {
      final auth = phone.container.read(authControllerProvider);
      expect(auth.isLocalOnly, isTrue);
      expect(auth.user, isNull);
    }),
  );
  context.then(
    RegExp(r'^the Google session is closed$'),
    step((_) async => expect(phone.auth!.currentUser, isNull)),
  );
  context.then(
    RegExp(r'^the upgrade completes$'),
    step((_) async {
      expect(upgradeState().errorMessage, isNull);
      expect(upgradeState().stage, OfflineUpgradeStage.completed);
    }),
  );
  context.then(
    RegExp(r'^I am told "(.*)"$'),
    step((m) async => expect(upgradeState().errorMessage, contains(m[1]))),
  );
  context.then(
    RegExp(
      r'^I am asked which wallet to keep, with (\d+) entries here and (\d+) in the cloud$',
    ),
    step((m) async {
      final state = upgradeState();
      expect(state.stage, OfflineUpgradeStage.awaitingChoice);
      expect(state.localTransactionCount, int.parse(m[1]!));
      expect(state.cloudTransactionCount, int.parse(m[2]!));
    }),
  );
}

/// Parses `name amount, name amount` into entry id to minor units.
Map<String, int> _entries(String list) => {
  for (final item in list.split(', '))
    item.split(' ').first: int.parse(item.split(' ').last),
};

/// Lets code written for widgets run against a plain container.
class _ContainerRef implements WidgetRef {
  _ContainerRef(this._container);

  final ProviderContainer _container;

  @override
  T read<T>(ProviderListenable<T> provider) => _container.read(provider);

  @override
  void invalidate(ProviderOrFamily provider) => _container.invalidate(provider);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
