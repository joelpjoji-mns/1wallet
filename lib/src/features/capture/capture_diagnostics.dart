import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../capture/capture_pipeline.dart';
import '../../data/ledger_models.dart';

final _diagnosticDigitRun = RegExp(r'\d{3,}');
final _diagnosticWhitespace = RegExp(r'\s+');
const _diagnosticTextLimit = 160;

/// A short excerpt of a captured message that is safe to keep in plaintext
/// diagnostics: every run of 3+ digits (OTPs, card, account and reference
/// numbers) is masked and the text is cut to [_diagnosticTextLimit]
/// characters. Mirrors `redactDiagnosticText` in CaptureNotificationHelper.kt.
String? redactCaptureDiagnosticText(String? text) {
  if (text == null) return null;
  final collapsed = text.replaceAll(_diagnosticWhitespace, ' ').trim();
  if (collapsed.isEmpty) return null;
  final masked = collapsed.replaceAll(_diagnosticDigitRun, '•••');
  final runes = masked.runes;
  if (runes.length <= _diagnosticTextLimit) return masked;
  return '${String.fromCharCodes(runes.take(_diagnosticTextLimit))}…';
}

class CaptureDiagnosticEvent {
  const CaptureDiagnosticEvent({
    required this.id,
    required this.timestamp,
    required this.source,
    required this.stage,
    required this.decision,
    this.reason,
    this.rawText,
    this.merchant,
    this.amount,
    this.matchedTriggerWord,
    this.matchedIgnoreWord,
    this.categoryId,
    this.categoryReason,
    this.notificationShown = false,
    this.nativeAccepted = false,
    this.errorMessage,
  });

  final String id;
  final DateTime timestamp;
  final String source;
  final String stage;
  final String decision;
  final String? reason;
  final String? rawText;
  final String? merchant;
  final Money? amount;
  final String? matchedTriggerWord;
  final String? matchedIgnoreWord;
  final String? categoryId;
  final String? categoryReason;
  final bool notificationShown;
  final bool nativeAccepted;
  final String? errorMessage;

  Map<String, Object?> toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
    'source': source,
    'stage': stage,
    'decision': decision,
    if (reason != null) 'reason': reason,
    if (rawText != null) 'rawText': rawText,
    if (merchant != null) 'merchant': merchant,
    if (amount != null)
      'amount': {
        'amountMinor': amount!.amountMinor,
        'currency': amount!.currency,
      },
    if (matchedTriggerWord != null) 'matchedTriggerWord': matchedTriggerWord,
    if (matchedIgnoreWord != null) 'matchedIgnoreWord': matchedIgnoreWord,
    if (categoryId != null) 'categoryId': categoryId,
    if (categoryReason != null) 'categoryReason': categoryReason,
    'notificationShown': notificationShown,
    'nativeAccepted': nativeAccepted,
    if (errorMessage != null) 'errorMessage': errorMessage,
  };

  static CaptureDiagnosticEvent? fromJson(Object? value) {
    if (value is String) {
      try {
        return fromJson(jsonDecode(value));
      } catch (_) {
        return null;
      }
    }
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final amountJson = json['amount'];
    Money? amount;
    if (amountJson is Map) {
      final amountMap = Map<String, dynamic>.from(amountJson);
      final rawMinor = amountMap['amountMinor'];
      final currency = amountMap['currency']?.toString();
      if (rawMinor is num && currency != null && currency.isNotEmpty) {
        amount = Money(amountMinor: rawMinor.round(), currency: currency);
      }
    }
    return CaptureDiagnosticEvent(
      id:
          json['id']?.toString() ??
          'diag-${DateTime.now().microsecondsSinceEpoch}',
      timestamp:
          DateTime.tryParse(json['timestamp']?.toString() ?? '') ??
          DateTime.now(),
      source: json['source']?.toString() ?? 'unknown',
      stage: json['stage']?.toString() ?? 'unknown',
      decision: json['decision']?.toString() ?? 'unknown',
      reason: json['reason']?.toString(),
      rawText: json['rawText']?.toString(),
      merchant: json['merchant']?.toString(),
      amount: amount,
      matchedTriggerWord: json['matchedTriggerWord']?.toString(),
      matchedIgnoreWord: json['matchedIgnoreWord']?.toString(),
      categoryId: json['categoryId']?.toString(),
      categoryReason: json['categoryReason']?.toString(),
      notificationShown: json['notificationShown'] == true,
      nativeAccepted: json['nativeAccepted'] == true,
      errorMessage: json['errorMessage']?.toString(),
    );
  }
}

class CaptureDiagnostics {
  static const _key = 'one_wallet_flutter.capture_diagnostics';
  static const _devicePrivacyModeKey = 'one_wallet.device.privacy_mode.v1';
  static const _deviceAppLockKey = 'one_wallet.device.app_lock.enabled.v1';
  static const _retentionKey =
      'one_wallet_flutter.capture_diagnostics_retention_days';
  static const _maxEvents = 150;
  static const defaultRetentionDays = 30;

  static Future<int> getRetentionDays() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_retentionKey) ?? defaultRetentionDays;
  }

  static Future<void> setRetentionDays(int days) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_retentionKey, days);
  }

  static Future<int> pruneOldEvents({
    String ownerId = 'local-user',
    int? customRetentionDays,
  }) async {
    final retentionDays = customRetentionDays ?? await getRetentionDays();
    if (retentionDays <= 0) return 0;
    final cutoff = DateTime.now().subtract(Duration(days: retentionDays));
    final events = await recentEvents(ownerId: ownerId);
    final remaining = events.where((e) => e.timestamp.isAfter(cutoff)).toList();
    final prunedCount = events.length - remaining.length;
    if (prunedCount > 0) {
      final prefs = await SharedPreferences.getInstance();
      final next = remaining
          .take(_maxEvents)
          .map((item) => jsonEncode(item.toJson()))
          .toList();
      await prefs.setString('$_key.$ownerId', jsonEncode(next));
    }
    return prunedCount;
  }

  static Future<List<CaptureDiagnosticEvent>> recentEvents({
    String ownerId = 'local-user',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString('$_key.$ownerId');
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const FormatException('Diagnostic history must be a list.');
      }
      final events = decoded
          .map(CaptureDiagnosticEvent.fromJson)
          .whereType<CaptureDiagnosticEvent>()
          .toList();
      events.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return events;
    } catch (error, stack) {
      debugPrint('Capture diagnostic history is invalid: ${error.runtimeType}');
      debugPrintStack(stackTrace: stack);
      rethrow;
    }
  }

  static Future<void> recordEvent(
    CaptureDiagnosticEvent event, {
    String ownerId = 'local-user',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final events = await recentEvents(ownerId: ownerId);
    final next = [
      event,
      ...events,
    ].take(_maxEvents).map((item) => jsonEncode(item.toJson())).toList();
    if (!await prefs.setString('$_key.$ownerId', jsonEncode(next))) {
      throw StateError('Could not persist capture diagnostics.');
    }
  }

  static Future<void> recordResult({
    required String stage,
    required CaptureImportResult result,
    String ownerId = 'local-user',
    bool privacyMode = false,
  }) async {
    // Diagnostics live in plaintext SharedPreferences: ignored messages (OTPs,
    // private mail) keep no content at all, and privacy mode or an app lock
    // keeps everything except the decision itself.
    final prefs = await SharedPreferences.getInstance();
    final hideDetails =
        privacyMode ||
        (prefs.getBool(_devicePrivacyModeKey) ?? false) ||
        (prefs.getBool(_deviceAppLockKey) ?? false);
    final keepContent = !hideDetails && !result.ignored;
    return recordEvent(
      CaptureDiagnosticEvent(
        id: 'diag-${DateTime.now().microsecondsSinceEpoch}',
        timestamp: DateTime.now(),
        source: result.source,
        stage: stage,
        decision: result.decisionLabel,
        reason: result.reasonLabel,
        rawText: keepContent
            ? redactCaptureDiagnosticText(result.parsed.rawText)
            : null,
        merchant: keepContent ? result.parsed.merchant : null,
        amount: keepContent ? result.parsed.amount : null,
        matchedTriggerWord: result.parsed.matchedTriggerWord,
        matchedIgnoreWord: result.parsed.matchedIgnoreWord,
        categoryId: result.categoryId,
        categoryReason: result.categoryReason,
        notificationShown: result.notificationShown,
        nativeAccepted: result.nativeAccepted,
        errorMessage: result.errorMessage,
      ),
      ownerId: ownerId,
    );
  }

  static Future<void> clear({String ownerId = 'local-user'}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove('$_key.$ownerId')) {
      throw StateError('Could not clear account diagnostics.');
    }
  }

  static Future<void> clearLegacy() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_key) || !await prefs.remove('$_key.unassigned')) {
      throw StateError('Could not clear unassigned diagnostic history.');
    }
  }
}
