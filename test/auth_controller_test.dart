import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';

const _ada = AuthUser(
  id: 'ada',
  email: 'ada@example.com',
  displayName: 'Ada',
  photoUrl: 'https://example.com/ada.png',
);
const _bob = AuthUser(id: 'bob', email: 'bob@example.com', displayName: 'Bob');

/// A backend whose answers arrive when, and how, the test decides.
class _Backend extends AuthRepository {
  _Backend({this.user, this.available = true});

  AuthUser? user;
  bool available;
  Future<AuthUser?> Function()? onSignIn;
  Future<void> Function()? onSignOut;
  Future<void> Function()? onRename;
  Future<String> Function()? onReauthenticate;
  int signIns = 0;
  final session = StreamController<AuthUser?>.broadcast(sync: true);

  @override
  AuthAvailability get availability => available
      ? const AuthAvailability.available()
      : const AuthAvailability.unavailable('Firebase is not configured.');

  @override
  AuthUser? get currentUser => user;

  @override
  Stream<AuthUser?> get authStateChanges => session.stream;

  @override
  Future<AuthUser?> signInWithGoogle() {
    signIns++;
    return onSignIn!();
  }

  @override
  Future<void> signOut() => onSignOut!();

  @override
  Future<void> updateDisplayName(String name) => onRename!();

  @override
  Future<String> reauthenticateForDeletion() => onReauthenticate!();
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  AuthController start(_Backend backend) {
    final controller = AuthController(
      backend,
      appModeStore: AppModeStore(prefs),
    );
    addTearDown(() {
      if (controller.mounted) controller.dispose();
    });
    return controller;
  }

  group('signing in', () {
    test('opens the account and ignores a second tap meanwhile', () async {
      final answer = Completer<AuthUser?>();
      final backend = _Backend()..onSignIn = () => answer.future;
      final auth = start(backend);
      backend.session.add(null);

      final first = auth.signInWithGoogle();
      final second = auth.signInWithGoogle();
      expect(auth.state.isSigningIn, isTrue);
      expect(auth.state.isAuthenticated, isFalse);
      answer.complete(_ada);
      await Future.wait([first, second]);

      expect(backend.signIns, 1);
      expect(auth.state.isAuthenticated, isTrue);
      expect(auth.state.ownerId, 'ada');
      expect(auth.state.isSigningIn, isFalse);
      expect(auth.state.errorMessage, isNull);
    });

    test('a cancelled sign-in can be tried again', () async {
      final backend = _Backend()..onSignIn = () async => null;
      final auth = start(backend);
      backend.session.add(null);

      await auth.signInWithGoogle();
      expect(auth.state.phase, AuthPhase.signedOut);
      expect(auth.state.errorMessage, 'Google sign-in was cancelled.');
      expect(auth.state.isSigningIn, isFalse);

      backend.onSignIn = () async => _ada;
      await auth.signInWithGoogle();
      expect(auth.state.ownerId, 'ada');
      expect(auth.state.errorMessage, isNull);
    });

    final failures = <(String, Object, Matcher)>[
      (
        'a lost connection',
        FirebaseAuthException(code: 'network-request-failed'),
        contains('Network unavailable'),
      ),
      (
        'a lost connection in Play Services',
        PlatformException(code: 'network_error'),
        contains('Network unavailable'),
      ),
      (
        'a dismissed account picker',
        PlatformException(code: 'sign_in_canceled'),
        equals('Google sign-in was cancelled.'),
      ),
      (
        'a wrong app signature',
        PlatformException(code: 'sign_in_failed', message: 'ApiException: 10'),
        contains('Play Services'),
      ),
      (
        'an email used by another sign-in method',
        FirebaseAuthException(code: 'account-exists-with-different-credential'),
        contains('already linked'),
      ),
      (
        'an error nobody mapped',
        FirebaseAuthException(code: 'quota-exceeded'),
        contains('quota-exceeded'),
      ),
    ];
    for (final (name, error, message) in failures) {
      test('$name leaves the user signed out with a reason', () async {
        final backend = _Backend()..onSignIn = () async => throw error;
        final auth = start(backend);
        backend.session.add(null);

        await auth.signInWithGoogle();

        expect(auth.state.phase, AuthPhase.signedOut);
        expect(auth.state.user, isNull);
        expect(auth.state.isSigningIn, isFalse);
        expect(auth.state.errorMessage, message);
      });
    }

    test('without Firebase nothing is attempted', () async {
      final backend = _Backend(available: false);
      final auth = start(backend);
      expect(auth.state.phase, AuthPhase.unavailable);

      await auth.signInWithGoogle();

      expect(backend.signIns, 0);
      expect(auth.state.errorMessage, 'Firebase is not configured.');
    });

    test('a sign-in that ends after the app closed is ignored', () async {
      final answer = Completer<AuthUser?>();
      final auth = start(_Backend()..onSignIn = () => answer.future);
      final pending = auth.signInWithGoogle();
      auth.dispose();
      answer.complete(_ada);
      await expectLater(pending, completes);
    });

    test('email sign-in stays off outside QA builds', () async {
      final backend = _Backend();
      final auth = start(backend);
      backend.session.add(null);
      await auth.signInWithEmailPassword(email: 'a@b.c', password: 'secret');
      expect(auth.state.isAuthenticated, isFalse);
      expect(auth.state.errorMessage, contains('only for QA builds'));
    });
  });

  group('the session', () {
    test('follows the account the backend reports', () {
      final backend = _Backend(user: _ada);
      final auth = start(backend);
      expect(auth.state.ownerId, 'ada');
      backend.session.add(_bob);
      expect(auth.state.ownerId, 'bob');
      backend.session.add(null);
      expect(auth.state.phase, AuthPhase.signedOut);
      expect(auth.state.ownerId, isNull);
    });

    test('closes when the backend reports an error', () {
      final backend = _Backend(user: _ada);
      final auth = start(backend);
      backend.session.addError(
        FirebaseAuthException(code: 'network-request-failed'),
      );
      expect(auth.state.phase, AuthPhase.signedOut);
      expect(auth.state.user, isNull);
      expect(auth.state.errorMessage, contains('Network unavailable'));
    });

    test('offline mode ignores Google sign-in and sign-out', () async {
      await prefs.setString(AppModeStore.storageKey, 'offline');
      final backend = _Backend();
      final auth = start(backend);

      await auth.signInWithGoogle();
      await auth.signOut();

      expect(backend.signIns, 0);
      expect(auth.state.isLocalOnly, isTrue);
      expect(auth.state.user, isNull);
    });
  });

  group('signing out', () {
    test('closes the session and forgets the local name', () async {
      await prefs.setString(AppModeStore.localDisplayNameKey, 'Ada');
      final auth = start(_Backend(user: _ada)..onSignOut = () async {});
      await auth.signOut();
      expect(auth.state.phase, AuthPhase.signedOut);
      expect(auth.state.ownerId, isNull);
      expect(auth.state.errorMessage, isNull);
      expect(prefs.getString(AppModeStore.localDisplayNameKey) ?? '', isEmpty);
    });

    test(
      'a strict sign-out that fails keeps the session and says so',
      () async {
        final auth = start(
          _Backend(user: _ada)
            ..onSignOut = () async =>
                throw FirebaseAuthException(code: 'network-request-failed'),
        );
        await expectLater(
          auth.signOut(rethrowOnError: true),
          throwsA(isA<FirebaseAuthException>()),
        );
        expect(auth.state.ownerId, 'ada');
        expect(auth.state.errorMessage, contains('Network unavailable'));
      },
    );

    test('otherwise a failed sign-out still hides the account', () async {
      final auth = start(
        _Backend(user: _ada)
          ..onSignOut = () async =>
              throw FirebaseAuthException(code: 'network-request-failed'),
      );
      await auth.signOut();
      expect(auth.state.phase, AuthPhase.signedOut);
      expect(auth.state.user, isNull);
      expect(auth.state.errorMessage, contains('Network unavailable'));
    });

    for (final strict in [true, false]) {
      testWidgets('a backend that never answers is given up on '
          '(${strict ? 'strict' : 'lenient'})', (tester) async {
        final auth = start(
          _Backend(user: _ada)..onSignOut = () => Completer<void>().future,
        );
        Object? error;
        unawaited(
          auth
              .signOut(rethrowOnError: strict)
              .then<void>((_) {}, onError: (Object e) => error = e),
        );
        await tester.pump(const Duration(seconds: 5));
        expect(auth.state.ownerId, 'ada');
        await tester.pump(const Duration(seconds: 2));
        expect(error, strict ? isA<TimeoutException>() : isNull);
        expect(auth.state.ownerId, strict ? 'ada' : isNull);
      });
    }
  });

  group('the profile name', () {
    test('changes without losing the rest of the account', () async {
      final auth = start(_Backend(user: _ada)..onRename = () async {});
      await auth.updateDisplayName('  Ada L.  ');
      final user = auth.state.user!;
      expect(
        (user.id, user.email, user.displayName, user.photoUrl),
        ('ada', _ada.email, 'Ada L.', _ada.photoUrl),
      );
    });

    test('stays when the backend refuses it', () async {
      final auth = start(
        _Backend(user: _ada)
          ..onRename = () async =>
              throw FirebaseAuthException(code: 'network-request-failed'),
      );
      await expectLater(
        auth.updateDisplayName('Someone'),
        throwsA(isA<FirebaseAuthException>()),
      );
      expect(auth.state.user!.displayName, 'Ada');
      expect(auth.state.errorMessage, contains('Network unavailable'));
    });
  });

  group('confirming identity before deleting the account', () {
    test('returns the proof for the signed-in account', () async {
      final auth = start(
        _Backend(user: _ada)..onReauthenticate = () async => 'proof',
      );
      expect(await auth.reauthenticateForDeletion(), 'proof');
    });

    test('is refused when nobody is signed in', () async {
      final auth = start(_Backend());
      await expectLater(
        auth.reauthenticateForDeletion(),
        throwsA(isA<AuthFailure>()),
      );
    });

    test('is refused when another account took over meanwhile', () async {
      final proof = Completer<String>();
      final backend = _Backend(user: _ada)
        ..onReauthenticate = () => proof.future;
      final auth = start(backend);
      final pending = auth.reauthenticateForDeletion();
      backend.session.add(_bob);
      proof.complete('proof');
      await expectLater(pending, throwsA(isA<AuthFailure>()));
    });
  });
}
