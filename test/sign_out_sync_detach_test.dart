import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';

class _Repository extends LedgerRepository {
  @override
  Future<LedgerState?> load() async => null;
  @override
  Future<void> save(LedgerState state) async {}
  @override
  Future<void> clear() async {}
}

const _owner = AuthUser(id: 'owner-a', email: 'synthetic@example.test');

class _Auth extends StateNotifier<AuthState> implements AuthController {
  _Auth()
    : super(
        const AuthState(
          phase: AuthPhase.signedIn,
          googleSignInAvailable: true,
          user: _owner,
        ),
      );

  void signInAgain() =>
      state = state.copyWith(phase: AuthPhase.signedIn, user: _owner);

  @override
  Future<void> signOut({bool rethrowOnError = false}) async {
    state = state.copyWith(phase: AuthPhase.signedOut, user: null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // A Firebase app makes CloudSyncController register its real listeners.
    // Firestore itself stays unavailable, so a bootstrap fails fast.
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'last_active_user_id': 'owner-a'});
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

  test('SYN-1 clearing the wallet during sign-out never re-attaches sync '
      'to the departing user', () async {
    final prefs = await SharedPreferences.getInstance();
    final auth = _Auth();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authControllerProvider.overrideWith((ref) => auth),
        ledgerRepositoryProvider.overrideWithValue(_Repository()),
      ],
    );
    addTearDown(container.dispose);
    final cloud = container.read(cloudSyncControllerProvider.notifier);
    final ledger = container.read(ledgerProvider.notifier);
    await _settle();

    // Same order as signOutAppSession: detach sync, clear the wallet, and
    // only then sign out of auth.
    await cloud.handleSignOut(endingUserId: 'owner-a');
    await ledger.clearSessionOnSignOut();
    await _settle();

    expect(container.read(authControllerProvider).user?.id, 'owner-a');
    expect(
      ledger.activeUser,
      isNull,
      reason: 'A bootstrap re-activated the departing user.',
    );
    expect(prefs.getString('last_active_user_id'), isNull);
    expect(container.read(ledgerProvider).userId, 'local-user');
    final syncState = container.read(cloudSyncControllerProvider);
    expect(syncState.phase, isNot(CloudSyncPhase.checking));
    expect(syncState.pendingUpload, isFalse);
    expect(await cloud.hasPendingLocalChanges(), isFalse);
    final upload = await cloud.uploadSnapshot(reason: 'manual');
    expect(upload.outcome, CloudWriteOutcome.unavailable);

    // Once auth leaves the user, a later sign-in syncs normally again.
    await auth.signOut();
    await _settle();
    auth.signInAgain();
    await _settle();
    expect(ledger.activeUser?.userId, 'owner-a');
    expect(
      container.read(cloudSyncControllerProvider).phase,
      isNot(CloudSyncPhase.disabled),
    );
  });
}
