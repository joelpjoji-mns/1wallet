import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:one_wallet_flutter/src/features/settings/sign_out_flow.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';

class _Repository extends LedgerRepository {
  bool cleared = false;
  @override
  Future<LedgerState?> load() async => null;
  @override
  Future<void> save(LedgerState state) async {}
  @override
  Future<void> clear() async => cleared = true;
}

class _Ledger extends LedgerController {
  _Ledger(super.repository, {super.initialState, super.initialUser});
  bool failBackup = false;
  int backupCalls = 0;
  @override
  Future<bool> flushAutoBackupBeforeSignOut() async {
    backupCalls++;
    if (failBackup) throw const FileSystemException('injected disk full');
    return true;
  }
}

class _Auth extends StateNotifier<AuthState> implements AuthController {
  _Auth()
    : super(
        const AuthState(
          phase: AuthPhase.signedIn,
          googleSignInAvailable: true,
          user: AuthUser(id: 'owner-a', email: 'synthetic@example.test'),
        ),
      );
  int signOutCalls = 0;
  @override
  Future<void> signOut({bool rethrowOnError = false}) async {
    signOutCalls++;
    state = state.copyWith(phase: AuthPhase.signedOut, user: null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Cloud extends StateNotifier<CloudSyncState>
    implements CloudSyncController {
  _Cloud({required this.pending, required this.uploadSucceeds})
    : super(const CloudSyncState());
  bool pending;
  final bool uploadSucceeds;
  int uploadCalls = 0;
  int handleSignOutCalls = 0;
  final endingUserIds = <String?>[];
  @override
  Future<bool> hasPendingLocalChanges() async => pending;
  @override
  Future<bool> uploadPendingChangesBeforeSignOut({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    uploadCalls++;
    if (uploadSucceeds) pending = false;
    return uploadSucceeds;
  }

  @override
  Future<void> handleSignOut({String? endingUserId}) async {
    handleSignOutCalls++;
    endingUserIds.add(endingUserId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({'has_unsynced_changes': true});
    FlutterSecureStorage.setMockInitialValues({});
    await SecureKeyStore.clear();
    CaptureQueue.client = MemoryCaptureQueue();
    LedgerProvidersConfig.disableAutoBackup = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (call) async => null,
        );
  });

  Future<(_Repository, _Ledger, _Auth, _Cloud, List<bool>)> pumpFlow(
    WidgetTester tester, {
    required bool pending,
    required bool uploadSucceeds,
    bool failBackup = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final repository = _Repository();
    final ledger = _Ledger(
      repository,
      initialState: emptyLedgerState(userId: 'owner-a'),
      initialUser: const LedgerUserIdentity(userId: 'owner-a'),
    )..failBackup = failBackup;
    final auth = _Auth();
    final cloud = _Cloud(pending: pending, uploadSucceeds: uploadSucceeds);
    final results = <bool>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authControllerProvider.overrideWith((ref) => auth),
          ledgerProvider.overrideWith((ref) => ledger),
          cloudSyncControllerProvider.overrideWith((ref) => cloud),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () async =>
                    results.add(await confirmGoogleSignOut(context, ref)),
                child: const Text('Sign out'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Sign out'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return (repository, ledger, auth, cloud, results);
  }

  testWidgets('no unsynced changes signs out without upload or prompt', (
    tester,
  ) async {
    final (repo, ledger, auth, cloud, results) = await pumpFlow(
      tester,
      pending: false,
      uploadSucceeds: false,
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(cloud.uploadCalls, 0);
    expect(find.text('Changes not synced'), findsNothing);
    expect(results, [true]);
    expect(auth.signOutCalls, 1);
    expect(repo.cleared, isTrue);
    expect(cloud.endingUserIds, [
      'owner-a',
    ], reason: 'Teardown must latch sync off the departing user.');
  });

  testWidgets('unsynced changes are uploaded before signing out', (
    tester,
  ) async {
    final (repo, ledger, auth, cloud, results) = await pumpFlow(
      tester,
      pending: true,
      uploadSucceeds: true,
    );
    await tester.pumpAndSettle();
    expect(cloud.uploadCalls, 1);
    expect(find.text('Changes not synced'), findsNothing);
    expect(results, [true]);
    expect(auth.signOutCalls, 1);
  });

  testWidgets('failed upload asks first and Stay signed in keeps the wallet', (
    tester,
  ) async {
    final (repo, ledger, auth, cloud, results) = await pumpFlow(
      tester,
      pending: true,
      uploadSucceeds: false,
    );
    await tester.pumpAndSettle();
    expect(find.text('Changes not synced'), findsOneWidget);
    await tester.tap(find.byKey(SignOutFlowKeys.stay));
    await tester.pumpAndSettle();
    expect(results, [false]);
    expect(auth.signOutCalls, 0);
    expect(cloud.handleSignOutCalls, 0);
    expect(repo.cleared, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('has_unsynced_changes'), isTrue);
  });

  testWidgets('Sign out anyway writes the device backup before teardown', (
    tester,
  ) async {
    final (repo, ledger, auth, cloud, results) = await pumpFlow(
      tester,
      pending: true,
      uploadSucceeds: false,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SignOutFlowKeys.signOutAnyway));
    await tester.pumpAndSettle();
    expect(ledger.backupCalls, 1);
    expect(results, [true]);
    expect(auth.signOutCalls, 1);
    expect(repo.cleared, isTrue);
  });

  testWidgets('a failed required backup aborts sign-out and keeps the data', (
    tester,
  ) async {
    final (repo, ledger, auth, cloud, results) = await pumpFlow(
      tester,
      pending: true,
      uploadSucceeds: false,
      failBackup: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SignOutFlowKeys.signOutAnyway));
    await tester.pumpAndSettle();
    expect(find.text('Could not save a backup'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(results, [false]);
    expect(auth.signOutCalls, 0);
    expect(cloud.handleSignOutCalls, 0);
    expect(repo.cleared, isFalse);
  });

  test('CloudSyncController never reports unsent edits as synced', () async {
    Future<CloudSyncController> controllerWith({required bool unsynced}) async {
      SharedPreferences.setMockInitialValues({
        'has_unsynced_changes': unsynced,
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authControllerProvider.overrideWith((ref) => _Auth()),
          ledgerProvider.overrideWith(
            (ref) => _Ledger(
              _Repository(),
              initialState: emptyLedgerState(userId: 'owner-a'),
              initialUser: const LedgerUserIdentity(userId: 'owner-a'),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container.read(cloudSyncControllerProvider.notifier);
    }

    final dirty = await controllerWith(unsynced: true);
    expect(await dirty.hasPendingLocalChanges(), isTrue);
    expect(await dirty.uploadPendingChangesBeforeSignOut(), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('has_unsynced_changes'), isTrue);

    final clean = await controllerWith(unsynced: false);
    expect(await clean.hasPendingLocalChanges(), isFalse);
    expect(await clean.uploadPendingChangesBeforeSignOut(), isTrue);
  });

  test('every Google sign-out entry point goes through the unsynced guard', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.endsWith('auth/auth_session_teardown.dart') ||
          path.endsWith('features/settings/sign_out_flow.dart')) {
        continue;
      }
      if (entity.readAsStringSync().contains('signOutAppSession(')) {
        offenders.add(path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'Call confirmGoogleSignOut so unsynced edits are never dropped.',
    );
  });

  test('SYN-1 every session teardown names the departing sync user', () {
    final offenders = <String>[];
    final call = RegExp(r'\.handleSignOut\(([^)]*)\)');
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      // The controller's own auth listener runs after the user is gone.
      if (path.endsWith('cloud_sync/cloud_sync_controller.dart')) continue;
      final source = entity.readAsStringSync().replaceAll(RegExp(r'\s+'), '');
      for (final match in call.allMatches(source)) {
        if (!match.group(1)!.contains('endingUserId:')) {
          offenders.add('$path: ${match.group(0)}');
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Without endingUserId the wallet clear re-bootstraps sync for the '
          'user who is signing out.',
    );
  });
}
