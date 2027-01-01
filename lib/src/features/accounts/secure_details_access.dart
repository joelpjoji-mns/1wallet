import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../data/ledger_models.dart';
import '../../utils/secure_key_store.dart';

typedef SecureDetailsUnlock = ({String userId, String accountId});

/// The account whose secure details the user has proved they may see.
///
/// Shared by the account page and its Secure details page, so one fingerprint
/// or PIN covers both. It lives in memory only and ends when those pages
/// close, the card is hidden, or the app leaves the screen.
final secureDetailsUnlockProvider =
    StateNotifierProvider.autoDispose<
      SecureDetailsUnlockController,
      SecureDetailsUnlock?
    >((ref) => SecureDetailsUnlockController());

class SecureDetailsUnlockController
    extends StateNotifier<SecureDetailsUnlock?> {
  SecureDetailsUnlockController() : super(null) {
    _lifecycle = AppLifecycleListener(onHide: lock);
  }

  late final AppLifecycleListener _lifecycle;
  bool _prompting = false;

  void lock() {
    if (mounted) state = null;
  }

  /// Returns true at once when [account] is already unlocked for [userId],
  /// otherwise asks for the device credential.
  Future<bool> unlock(
    Account account, {
    required String userId,
    required String reason,
  }) async {
    final target = (userId: userId, accountId: account.id);
    if (state == target) return true;
    if (_prompting) return false;
    _prompting = true;
    try {
      // The first keystore read can be slow, so it runs behind the prompt.
      if (account.encryptedDetails?.isNotEmpty ?? false) {
        unawaited(SecureKeyStore.preloadKey(userId: userId));
      }
      final accepted = await LocalAuthentication().authenticate(
        localizedReason: reason,
      );
      if (!accepted || !mounted) return false;
      state = target;
      return true;
    } finally {
      _prompting = false;
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}

/// Decrypts every secure field of [account]. Fields that cannot be read are
/// left out and the first failure is returned as `error`.
Future<({Map<String, String> values, Object? error})> decryptSecureDetails(
  Account account, {
  required String userId,
}) async {
  Object? error;
  final values = <String, String>{};
  final fields = [
    for (final entry in (account.encryptedDetails ?? const {}).entries)
      if (!statementMetadataKeys.contains(entry.key)) entry,
  ];
  final decrypted = await Future.wait([
    for (final MapEntry(:key, :value) in fields)
      _decryptField(account.id, key, value, userId).then<String?>(
        (plain) => plain,
        onError: (Object failure) {
          error ??= failure;
          return null;
        },
      ),
  ]);
  for (final (index, field) in fields.indexed) {
    final plain = decrypted[index];
    if (plain != null) values[field.key] = plain;
  }
  return (values: values, error: error);
}

Future<String> _decryptField(
  String accountId,
  String field,
  String stored,
  String userId,
) {
  final legacy = SecureKeyStore.isLegacyFormat(stored);
  return SecureKeyStore.decrypt(
    stored,
    userId: legacy ? null : userId,
    context: legacy ? null : SecureKeyStore.fieldContext(accountId, field),
    allowLegacyMigration: legacy,
  );
}
