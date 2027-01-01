import 'dart:convert';
import 'dart:math';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

import '../utils/secure_key_store.dart';
import 'ledger_archive.dart';
import 'ledger_codec.dart';
import 'ledger_models.dart';

const _format = 'onewallet.encrypted.backup';
const _iterations = 600000;
const maximumBackupEnvelopeCharacters = 64 * 1024 * 1024;

void ensureSupportedBackupSize(int characterCount) {
  if (characterCount < 0 || characterCount > maximumBackupEnvelopeCharacters) {
    throw const FormatException('Backup exceeds the supported size.');
  }
}

Uint8List _random(int length) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

Uint8List _derive((String, Uint8List) input) {
  final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(input.$2, _iterations, 32));
  return derivator.process(Uint8List.fromList(utf8.encode(input.$1)));
}

Uint8List _aad(String salt) => Uint8List.fromList(
  utf8.encode('$_format|1|PBKDF2-HMAC-SHA256|$_iterations|$salt'),
);

String _seal((String, Uint8List, String) input) {
  final nonce = enc.IV(_random(12));
  final cipher = enc.Encrypter(
    enc.AES(enc.Key(input.$2), mode: enc.AESMode.gcm),
  );
  final envelope = jsonEncode({
    'format': _format,
    'version': 1,
    'kdf': 'PBKDF2-HMAC-SHA256',
    'iterations': _iterations,
    'salt': input.$3,
    'nonce': nonce.base64,
    'data': cipher
        .encrypt(input.$1, iv: nonce, associatedData: _aad(input.$3))
        .base64,
  });
  ensureSupportedBackupSize(envelope.length);
  return envelope;
}

Future<String> encodeDeviceBackup(LedgerState state) async {
  final archive = await compute(encodeLedgerArchive, state);
  final envelope = await SecureKeyStore.encrypt(
    archive,
    userId: state.userId,
    purpose: 'backup',
  );
  ensureSupportedBackupSize(envelope.length);
  return envelope;
}

bool _isSecretField(String key) => !statementMetadataKeys.contains(key);

/// Opaque per-owner tag used in backup file names, so files in shared
/// folders never reveal the owner's name, email or account id.
/// Empty for the offline owner, whose files keep the unsuffixed name.
String backupOwnerTag(String? userId) {
  final id = userId?.trim() ?? '';
  if (id.isEmpty || id == 'local-user') return '';
  final digest = SHA256Digest().process(Uint8List.fromList(utf8.encode(id)));
  final hex = digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return 'u${hex.substring(0, 16)}';
}

/// Secure account fields opened for a password-protected export, plus the
/// names of accounts whose fields could not be opened on this device.
typedef SecureFieldExport = ({
  LedgerState transport,
  List<String> unreadableAccounts,
});

/// Decrypts every secure field of [ledger] so it can travel inside a
/// password-protected export. A field still in a legacy format is first
/// migrated to v2 (the only path that reads legacy ciphertext). A field that
/// cannot be opened on this device is not readable anywhere else either: a
/// `v2:` value is kept unchanged (import never re-encrypts it), a legacy one
/// is left out so it can never be mistaken for plaintext on import. Either
/// way its account is named in `unreadableAccounts`, so the caller can warn
/// before exporting.
Future<SecureFieldExport> openSecureFieldsForExport(LedgerState ledger) async {
  final accounts = <Account>[];
  final unreadable = <String>[];
  for (final account in ledger.accounts) {
    final details = account.encryptedDetails;
    if (details == null || !details.keys.any(_isSecretField)) {
      accounts.add(account);
      continue;
    }
    final next = <String, String>{};
    var readable = true;
    for (final entry in details.entries) {
      if (!_isSecretField(entry.key)) {
        next[entry.key] = entry.value;
        continue;
      }
      final context = SecureKeyStore.fieldContext(account.id, entry.key);
      try {
        final sealed = await SecureKeyStore.migrateLegacyValue(
          entry.value,
          userId: ledger.userId,
          context: context,
        );
        next[entry.key] = await SecureKeyStore.decrypt(
          sealed,
          userId: ledger.userId,
          context: context,
        );
      } catch (error) {
        debugPrint('Secure field unreadable for export: ${error.runtimeType}');
        if (!SecureKeyStore.isLegacyFormat(entry.value)) {
          next[entry.key] = entry.value;
        }
        readable = false;
      }
    }
    if (!readable) unreadable.add(account.name);
    accounts.add(account.copyWith(encryptedDetails: next));
  }
  return (
    transport: ledger.copyWith(accounts: accounts),
    unreadableAccounts: unreadable,
  );
}

/// Names of the accounts whose secure details cannot be opened on this
/// device and therefore would not be readable after restoring an export.
Future<List<String>> findUnreadableSecureAccounts(LedgerState ledger) async =>
    (await openSecureFieldsForExport(ledger)).unreadableAccounts;

/// Seals the plaintext secure fields of a password-protected backup for
/// [targetUserId] on this device. `v2:` values are ciphertext that could not
/// be opened when the backup was made; they are kept, never double-encrypted.
Future<LedgerState> _sealSecureFieldsForImport(
  LedgerState ledger,
  String targetUserId,
) async {
  final accounts = <Account>[];
  for (final account in ledger.accounts) {
    final details = account.encryptedDetails;
    if (details == null) {
      accounts.add(account);
      continue;
    }
    final next = <String, String>{};
    for (final entry in details.entries) {
      if (!_isSecretField(entry.key) || entry.value.startsWith('v2:')) {
        next[entry.key] = entry.value;
        continue;
      }
      next[entry.key] = await SecureKeyStore.encrypt(
        entry.value,
        userId: targetUserId,
        context: SecureKeyStore.fieldContext(account.id, entry.key),
      );
    }
    accounts.add(account.copyWith(encryptedDetails: next));
  }
  return ledger.copyWith(accounts: accounts);
}

/// Password-protected export that restores on any phone: secure fields are
/// decrypted into the archive, and the whole archive is sealed with a key
/// derived from [passphrase] (PBKDF2-HMAC-SHA256 + AES-256-GCM).
Future<String> encodePortableBackup(
  LedgerState state,
  String passphrase,
) async {
  if (passphrase.isEmpty) {
    throw ArgumentError('A backup passphrase is required.');
  }
  final transport = (await openSecureFieldsForExport(state)).transport;
  final archive = await compute(encodeLedgerArchive, transport);
  final salt = _random(16);
  final key = await compute(_derive, (passphrase, salt));
  return compute(_seal, (archive, key, base64Encode(salt)));
}

/// [ledger] without secure account details. Statement metadata, which is not
/// secret, is kept. Used by the unencrypted export, which must never carry
/// card or account numbers, even as ciphertext.
LedgerState withoutSecureDetails(LedgerState ledger) {
  if (!hasOwnerSealedFields(ledger)) return ledger;
  final json = jsonDecode(encodeLedgerState(ledger)) as Map<String, dynamic>;
  for (final account in json['accounts'] as List<dynamic>) {
    if (account is! Map<String, dynamic>) continue;
    final details = account['encryptedDetails'];
    if (details is! Map<String, dynamic>) continue;
    details.removeWhere((key, _) => _isSecretField(key));
    if (details.isEmpty) account.remove('encryptedDetails');
  }
  return decodeLedgerState(jsonEncode(json));
}

/// Unencrypted archive for the explicit "Unencrypted export" option. It is
/// readable by anyone, so secure account details are left out.
String encodePlainExport(
  LedgerState ledger, {
  String source = 'flutter-unencrypted-export',
}) => encodeLedgerArchive(withoutSecureDetails(ledger), source: source);

Future<LedgerState> decodeBackup(
  String source, {
  String? passphrase,
  required String targetUserId,
  bool allowLegacy = false,
  bool rewrapForImport = false,
  bool adoptAsLocalOwner = false,
}) async {
  ensureSupportedBackupSize(source.length);
  // Historically a 'local-user' target meant "keep the backup's owner".
  // Offline mode owns its wallet as 'local-user', so it opts in explicitly to
  // have secure fields wrapped for the local owner instead.
  final explicitTarget = adoptAsLocalOwner ? 'local-user' : targetUserId;
  if (source.startsWith('v2:')) {
    final archive = await SecureKeyStore.decrypt(
      source,
      userId: targetUserId == 'local-user' && !adoptAsLocalOwner
          ? null
          : explicitTarget,
      purpose: 'backup',
    );
    final ledger = await compute(decodeLedgerArchive, archive);
    return _rekeyImported(
      ledger,
      explicitTarget,
      rewrapForImport,
      explicitLocalTarget: adoptAsLocalOwner,
    );
  }
  ensureSupportedJsonNestingDepth(source);
  final envelope = await compute(jsonDecode, source);
  if (envelope is! Map<String, dynamic> || envelope['format'] != _format) {
    if (!allowLegacy) {
      throw const FormatException(
        'Legacy backup requires explicit confirmation.',
      );
    }
    final ledger = await compute(decodeLedgerArchive, source);
    return _rekeyImported(
      ledger,
      explicitTarget,
      rewrapForImport,
      explicitLocalTarget: adoptAsLocalOwner,
    );
  }
  if (envelope['version'] != 1 ||
      envelope['kdf'] != 'PBKDF2-HMAC-SHA256' ||
      envelope['iterations'] != _iterations ||
      envelope['salt'] is! String ||
      envelope['nonce'] is! String ||
      envelope['data'] is! String) {
    throw const FormatException('Unsupported or malformed encrypted backup.');
  }
  if (passphrase == null || passphrase.isEmpty) {
    throw const FormatException('This backup requires its passphrase.');
  }
  final saltText = envelope['salt'] as String;
  final salt = base64Decode(saltText);
  final nonce = enc.IV.fromBase64(envelope['nonce'] as String);
  if (salt.length != 16 || nonce.bytes.length != 12) {
    throw const FormatException('Invalid backup salt or nonce.');
  }
  final key = await compute(_derive, (passphrase, salt));
  final archive = await compute(_open, (
    envelope['data'] as String,
    key,
    nonce.bytes,
    saltText,
  ));
  final ledger = await compute(decodeLedgerArchive, archive);
  if (!rewrapForImport) {
    return ledger;
  }
  return _sealSecureFieldsForImport(
    ledger,
    targetUserId == 'local-user' && !adoptAsLocalOwner
        ? ledger.userId
        : explicitTarget,
  );
}

String _open((String, Uint8List, Uint8List, String) input) {
  final cipher = enc.Encrypter(
    enc.AES(enc.Key(input.$2), mode: enc.AESMode.gcm),
  );
  try {
    return cipher.decrypt64(
      input.$1,
      iv: enc.IV(input.$3),
      associatedData: _aad(input.$4),
    );
  } on InvalidCipherTextException {
    throw const FormatException(
      'The backup passphrase is incorrect or the file was modified.',
    );
  }
}

Future<LedgerState> _rekeyImported(
  LedgerState ledger,
  String target,
  bool importing, {
  bool explicitLocalTarget = false,
}) async {
  if (!importing) return ledger;
  if ((target == 'local-user' && !explicitLocalTarget) ||
      target == ledger.userId) {
    return migrateLegacySecureFields(ledger);
  }
  return ledger.copyWith(accounts: await _rekeyAccounts(ledger, target));
}

/// Whether [ledger] holds secure account fields sealed for its owner, which
/// [rekeyLedgerForOwner] must re-encrypt before the wallet changes owner.
bool hasOwnerSealedFields(LedgerState ledger) => ledger.accounts.any(
  (account) => (account.encryptedDetails ?? const <String, String>{}).keys.any(
    (key) => !statementMetadataKeys.contains(key),
  ),
);

/// Re-encrypts every secure field of [ledger] for [targetUserId]. Legacy
/// values are migrated straight to v2 for the target. A field that cannot be
/// opened on this device is kept unchanged.
Future<List<Account>> _rekeyAccounts(
  LedgerState ledger,
  String targetUserId,
) async {
  final accounts = <Account>[];
  for (final account in ledger.accounts) {
    final details = account.encryptedDetails;
    if (details == null || details.isEmpty) {
      accounts.add(account);
      continue;
    }
    final next = <String, String>{};
    for (final entry in details.entries) {
      if (!_isSecretField(entry.key)) {
        next[entry.key] = entry.value;
        continue;
      }
      final context = SecureKeyStore.fieldContext(account.id, entry.key);
      try {
        if (SecureKeyStore.isLegacyFormat(entry.value)) {
          next[entry.key] = await SecureKeyStore.migrateLegacyValue(
            entry.value,
            userId: targetUserId,
            context: context,
          );
          continue;
        }
        final plain = await SecureKeyStore.decrypt(
          entry.value,
          userId: ledger.userId,
          context: context,
        );
        next[entry.key] = await SecureKeyStore.encrypt(
          plain,
          userId: targetUserId,
          context: context,
        );
      } catch (error) {
        debugPrint('Secure field kept during re-key: ${error.runtimeType}');
        next[entry.key] = entry.value;
      }
    }
    accounts.add(account.copyWith(encryptedDetails: next));
  }
  return accounts;
}

/// Moves a wallet to [targetUserId]: owner-scoped secure account fields are
/// re-encrypted for the new owner and the ledger is stamped with it.
///
/// Used by the offline → Google upgrade. A field that cannot be opened on
/// this device is kept unchanged instead of aborting the migration, so the
/// rest of the wallet is never lost because of one unreadable secret.
Future<LedgerState> rekeyLedgerForOwner(
  LedgerState ledger,
  String targetUserId,
) async {
  if (ledger.userId == targetUserId) return ledger;
  return ledger.copyWith(
    userId: targetUserId,
    accounts: await _rekeyAccounts(ledger, targetUserId),
  );
}

/// Re-encrypts, as v2 for the ledger's owner, every secure field still
/// stored in a legacy format (hardcoded key or the unauthenticated device-key
/// format). Returns [ledger] itself when nothing needed migrating, so a
/// second run is a no-op. Fields that cannot be migrated are kept unchanged.
Future<LedgerState> migrateLegacySecureFields(LedgerState ledger) async {
  var changed = false;
  final accounts = <Account>[];
  for (final account in ledger.accounts) {
    final details = account.encryptedDetails;
    final hasLegacy =
        details != null &&
        details.entries.any(
          (entry) =>
              _isSecretField(entry.key) &&
              SecureKeyStore.isLegacyFormat(entry.value),
        );
    if (!hasLegacy) {
      accounts.add(account);
      continue;
    }
    final next = <String, String>{};
    for (final entry in details.entries) {
      if (!_isSecretField(entry.key) ||
          !SecureKeyStore.isLegacyFormat(entry.value)) {
        next[entry.key] = entry.value;
        continue;
      }
      try {
        next[entry.key] = await SecureKeyStore.migrateLegacyValue(
          entry.value,
          userId: ledger.userId,
          context: SecureKeyStore.fieldContext(account.id, entry.key),
        );
        changed = true;
      } catch (error) {
        debugPrint('Legacy secure field not migrated: ${error.runtimeType}');
        next[entry.key] = entry.value;
      }
    }
    accounts.add(account.copyWith(encryptedDetails: next));
  }
  return changed ? ledger.copyWith(accounts: accounts) : ledger;
}
