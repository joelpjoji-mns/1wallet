import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/auth_controller.dart';
import '../../config/firebase_env.dart';

enum McpTokenScope {
  read,
  write;

  String get wireValue => name;

  String get label => switch (this) {
    McpTokenScope.read => 'Read-only',
    McpTokenScope.write => 'Read & write',
  };

  String get description => switch (this) {
    McpTokenScope.read => 'AI clients can read accounts, balances, transactions, planned payments, loans, categories, and net worth.',
    McpTokenScope.write => 'AI clients can read wallet data and create, update, or delete transactions, plans, accounts, and loan repayments.',
  };
}

enum McpTokenStatus {
  active,
  expired,
  revoked;

  String get label => switch (this) {
    McpTokenStatus.active => 'Active',
    McpTokenStatus.expired => 'Expired',
    McpTokenStatus.revoked => 'Revoked',
  };
}

enum McpExpiryPreset {
  oneHour,
  oneDay,
  sevenDays,
  thirtyDays,
  ninetyDays,
  oneYear,
  never,
  custom;

  String get label => switch (this) {
    McpExpiryPreset.oneHour => '1 hour',
    McpExpiryPreset.oneDay => '24 hours',
    McpExpiryPreset.sevenDays => '7 days',
    McpExpiryPreset.thirtyDays => '30 days',
    McpExpiryPreset.ninetyDays => '90 days',
    McpExpiryPreset.oneYear => '1 year',
    McpExpiryPreset.never => 'Never',
    McpExpiryPreset.custom => 'Custom',
  };
}

@immutable
class McpTokenRecord {
  const McpTokenRecord({
    required this.id,
    required this.name,
    required this.tokenPrefix,
    required this.scope,
    required this.status,
    required this.createdAt,
    this.expiresAt,
    this.revokedAt,
    this.lastUsedAt,
    this.usageCount = 0,
  });

  factory McpTokenRecord.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(Object? value) {
      if (value is String && value.isNotEmpty) {
        return DateTime.tryParse(value)?.toLocal();
      }
      return null;
    }

    final statusStr = (json['status'] as String? ?? 'active').toLowerCase();
    final status = switch (statusStr) {
      'revoked' => McpTokenStatus.revoked,
      'expired' => McpTokenStatus.expired,
      _ => McpTokenStatus.active,
    };

    return McpTokenRecord(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'MCP Token',
      tokenPrefix: json['tokenPrefix'] as String? ?? '1w_mcp_...',
      scope: (json['scope'] as String?) == 'write'
          ? McpTokenScope.write
          : McpTokenScope.read,
      status: status,
      createdAt: parseDate(json['createdAt']) ?? DateTime.now(),
      expiresAt: parseDate(json['expiresAt']),
      revokedAt: parseDate(json['revokedAt']),
      lastUsedAt: parseDate(json['lastUsedAt']),
      usageCount: (json['usageCount'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final String name;
  final String tokenPrefix;
  final McpTokenScope scope;
  final McpTokenStatus status;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final DateTime? revokedAt;
  final DateTime? lastUsedAt;
  final int usageCount;

  /// Evaluates status live against [now] so UI immediately reflects elapsed expiry.
  McpTokenStatus liveStatus([DateTime? now]) {
    if (status == McpTokenStatus.revoked || revokedAt != null) {
      return McpTokenStatus.revoked;
    }
    final check = now ?? DateTime.now();
    if (expiresAt != null && !check.isBefore(expiresAt!)) {
      return McpTokenStatus.expired;
    }
    return McpTokenStatus.active;
  }

  bool isExpiringSoon([DateTime? now]) {
    final check = now ?? DateTime.now();
    if (liveStatus(check) != McpTokenStatus.active || expiresAt == null) {
      return false;
    }
    return expiresAt!.difference(check) <= const Duration(hours: 24);
  }
}

@immutable
class CreatedMcpToken {
  const CreatedMcpToken({required this.rawToken, required this.record});

  final String rawToken;
  final McpTokenRecord record;
}

@immutable
class McpTokenListResult {
  const McpTokenListResult({
    required this.tokens,
    this.maxActiveTokens = 20,
    this.maxTotalTokens = 50,
  });

  final List<McpTokenRecord> tokens;
  final int maxActiveTokens;
  final int maxTotalTokens;
}

class McpApiException implements Exception {
  const McpApiException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

abstract interface class McpTokensApi {
  String? get mcpServerUrl;
  String? get configErrorMessage;

  Future<McpTokenListResult> listTokens(String idToken);
  Future<CreatedMcpToken> createToken({
    required String idToken,
    required String name,
    required McpTokenScope scope,
    int? expiresInMinutes,
    int? expiresInDays,
    DateTime? expiresAt,
  });
  Future<McpTokenRecord> revokeToken(String idToken, String tokenId);
  Future<void> deleteToken(String idToken, String tokenId);
  Future<int> cleanupInactiveTokens(String idToken);
}

class HttpMcpTokensApi implements McpTokensApi {
  HttpMcpTokensApi(this._dio, {this.baseUrlOverride});

  final Dio _dio;
  final String? baseUrlOverride;

  Uri _endpoint([String suffix = '']) {
    final configured = baseUrlOverride ?? FirebaseEnv.mcpBaseUrl;
    if (configured == null || configured.trim().isEmpty) {
      throw const McpApiException(
        'The MCP backend URL is not configured. Set MCP_BASE_URL or FUNCTIONS_BASE_URL in config.env.',
        code: 'not_configured',
      );
    }
    final uri = Uri.tryParse(configured.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const McpApiException(
        'The MCP backend URL must be a valid origin/base URL without credentials, query, or fragment.',
        code: 'invalid_url',
      );
    }
    if (uri.scheme != 'https' &&
        !(kDebugMode &&
            FirebaseEnv.useFirebaseEmulator &&
            uri.scheme == 'http')) {
      throw const McpApiException(
        'The MCP backend URL must use HTTPS.',
        code: 'insecure_url',
      );
    }
    final cleanBase = configured.trim().replaceFirst(RegExp(r'/+$'), '');
    final cleanSuffix = suffix.isEmpty
        ? ''
        : (suffix.startsWith('/') ? suffix : '/$suffix');
    return Uri.parse('$cleanBase/mcpTokens$cleanSuffix');
  }

  @override
  String? get mcpServerUrl {
    if (baseUrlOverride != null && baseUrlOverride!.trim().isNotEmpty) {
      return '${baseUrlOverride!.trim().replaceFirst(RegExp(r'/+$'), '')}/mcp';
    }
    return FirebaseEnv.mcpServerUrl;
  }

  @override
  String? get configErrorMessage {
    try {
      _endpoint();
      return null;
    } on McpApiException catch (e) {
      return e.message;
    }
  }

  Never _rethrowDio(DioException error) {
    final status = error.response?.statusCode;
    final data = error.response?.data;
    if (data is Map) {
      final message = data['message'] as String? ?? data['error'] as String?;
      final code = data['error'] as String?;
      if (message != null && message.isNotEmpty) {
        throw McpApiException(message, code: code);
      }
    }
    if (status != null && status >= 500) {
      throw McpApiException(
        'MCP server is temporarily unavailable (HTTP $status). Please try again shortly.',
        code: 'server_error',
      );
    }
    if (status == 401 || status == 403) {
      throw McpApiException(
        'Authentication failed (HTTP $status). Please sign in again and retry.',
        code: 'auth_error',
      );
    }
    throw McpApiException(
      error.message ?? 'Could not reach the 1Wallet MCP service.',
      code: 'network_error',
    );
  }

  @override
  Future<McpTokenListResult> listTokens(String idToken) async {
    try {
      final response = await _dio.getUri<Map<String, dynamic>>(
        _endpoint(),
        options: Options(headers: {'Authorization': 'Bearer $idToken'}),
      );
      final data = response.data ?? const <String, dynamic>{};
      final rawList = (data['tokens'] as List?) ?? const [];
      return McpTokenListResult(
        tokens: [
          for (final item in rawList)
            if (item is Map)
              McpTokenRecord.fromJson(Map<String, dynamic>.from(item)),
        ],
        maxActiveTokens: (data['maxActiveTokens'] as num?)?.toInt() ?? 20,
        maxTotalTokens: (data['maxTotalTokens'] as num?)?.toInt() ?? 50,
      );
    } on DioException catch (e) {
      _rethrowDio(e);
    }
  }

  @override
  Future<CreatedMcpToken> createToken({
    required String idToken,
    required String name,
    required McpTokenScope scope,
    int? expiresInMinutes,
    int? expiresInDays,
    DateTime? expiresAt,
  }) async {
    try {
      final payload = <String, Object?>{
        'name': name,
        'scope': scope.wireValue,
        if (expiresAt != null)
          'expiresAt': expiresAt.toUtc().toIso8601String()
        else if (expiresInMinutes != null)
          'expiresInMinutes': expiresInMinutes
        else
          'expiresInDays': expiresInDays,
      };
      final response = await _dio.postUri<Map<String, dynamic>>(
        _endpoint(),
        data: payload,
        options: Options(headers: {'Authorization': 'Bearer $idToken'}),
      );
      final data = response.data ?? const <String, dynamic>{};
      final rawToken = data['token'] as String? ?? '';
      final rawRecord = data['record'];
      if (rawToken.isEmpty || rawRecord is! Map) {
        throw const McpApiException('Server returned an incomplete MCP token.');
      }
      return CreatedMcpToken(
        rawToken: rawToken,
        record: McpTokenRecord.fromJson(Map<String, dynamic>.from(rawRecord)),
      );
    } on DioException catch (e) {
      _rethrowDio(e);
    }
  }

  @override
  Future<McpTokenRecord> revokeToken(String idToken, String tokenId) async {
    try {
      final response = await _dio.postUri<Map<String, dynamic>>(
        _endpoint('${Uri.encodeComponent(tokenId)}/revoke'),
        options: Options(headers: {'Authorization': 'Bearer $idToken'}),
      );
      final data = response.data ?? const <String, dynamic>{};
      final record = data['record'];
      if (record is! Map) {
        throw const McpApiException('Invalid revoke response from server.');
      }
      return McpTokenRecord.fromJson(Map<String, dynamic>.from(record));
    } on DioException catch (e) {
      _rethrowDio(e);
    }
  }

  @override
  Future<void> deleteToken(String idToken, String tokenId) async {
    try {
      await _dio.deleteUri<Object?>(
        _endpoint(Uri.encodeComponent(tokenId)),
        options: Options(headers: {'Authorization': 'Bearer $idToken'}),
      );
    } on DioException catch (e) {
      _rethrowDio(e);
    }
  }

  @override
  Future<int> cleanupInactiveTokens(String idToken) async {
    try {
      final response = await _dio.postUri<Map<String, dynamic>>(
        _endpoint('cleanup'),
        options: Options(headers: {'Authorization': 'Bearer $idToken'}),
      );
      return (response.data?['removed'] as num?)?.toInt() ?? 0;
    } on DioException catch (e) {
      _rethrowDio(e);
    }
  }
}

/// Interactive in-memory backend for Screen Studio previews and widget tests.
class PrototypeMcpTokensApi implements McpTokensApi {
  PrototypeMcpTokensApi({
    List<McpTokenRecord>? initialTokens,
    this.simulatedServerUrl =
        'https://us-central1-onewallet-demo.cloudfunctions.net/mcp',
  }) : _tokens = List<McpTokenRecord>.from(initialTokens ?? _defaultTokens());

  final String simulatedServerUrl;
  final List<McpTokenRecord> _tokens;
  final _random = Random(42);

  static List<McpTokenRecord> _defaultTokens() {
    final now = DateTime.now();
    return [
      McpTokenRecord(
        id: 'tok_claude_desktop',
        name: 'Claude Desktop',
        tokenPrefix: '1w_mcp_k9Xm2Q...',
        scope: McpTokenScope.read,
        status: McpTokenStatus.active,
        createdAt: now.subtract(const Duration(days: 3)),
        expiresAt: now.add(const Duration(days: 27)),
        lastUsedAt: now.subtract(const Duration(hours: 2)),
        usageCount: 24,
      ),
      McpTokenRecord(
        id: 'tok_cursor_agent',
        name: 'Cursor Budget Agent',
        tokenPrefix: '1w_mcp_m4Lp9R...',
        scope: McpTokenScope.write,
        status: McpTokenStatus.active,
        createdAt: now.subtract(const Duration(hours: 12)),
        expiresAt: now.add(const Duration(hours: 12)),
        lastUsedAt: now.subtract(const Duration(minutes: 18)),
        usageCount: 7,
      ),
      McpTokenRecord(
        id: 'tok_old_session',
        name: 'Temporary Audit',
        tokenPrefix: '1w_mcp_p2Vt7N...',
        scope: McpTokenScope.read,
        status: McpTokenStatus.expired,
        createdAt: now.subtract(const Duration(days: 10)),
        expiresAt: now.subtract(const Duration(days: 3)),
        lastUsedAt: now.subtract(const Duration(days: 4)),
        usageCount: 5,
      ),
      McpTokenRecord(
        id: 'tok_revoked_script',
        name: 'Old CLI Script',
        tokenPrefix: '1w_mcp_w8Zc1B...',
        scope: McpTokenScope.write,
        status: McpTokenStatus.revoked,
        createdAt: now.subtract(const Duration(days: 20)),
        expiresAt: now.add(const Duration(days: 70)),
        revokedAt: now.subtract(const Duration(days: 5)),
        lastUsedAt: now.subtract(const Duration(days: 6)),
        usageCount: 11,
      ),
    ];
  }

  @override
  String? get mcpServerUrl => simulatedServerUrl;

  @override
  String? get configErrorMessage => null;

  @override
  Future<McpTokenListResult> listTokens(String idToken) async {
    return McpTokenListResult(
      tokens: List<McpTokenRecord>.unmodifiable(_tokens),
    );
  }

  @override
  Future<CreatedMcpToken> createToken({
    required String idToken,
    required String name,
    required McpTokenScope scope,
    int? expiresInMinutes,
    int? expiresInDays,
    DateTime? expiresAt,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 60) {
      throw const McpApiException('Token name must be 1 to 60 characters.');
    }
    final activeCount = _tokens
        .where((t) => t.liveStatus() == McpTokenStatus.active)
        .length;
    if (activeCount >= 20) {
      throw const McpApiException(
        'You can have at most 20 active MCP tokens.',
        code: 'token_limit_reached',
      );
    }
    final now = DateTime.now();
    final DateTime? resolvedExpiry =
        expiresAt ??
        (expiresInMinutes != null
            ? now.add(Duration(minutes: expiresInMinutes))
            : expiresInDays != null
            ? now.add(Duration(days: expiresInDays))
            : null);
    if (resolvedExpiry != null && !resolvedExpiry.isAfter(now)) {
      throw const McpApiException(
        'Expiry must be in the future.',
        code: 'expiry_in_past',
      );
    }

    String randomB64(int bytes) =>
        base64UrlEncode(List<int>.generate(bytes, (_) => _random.nextInt(256)))
            .replaceAll('=', '');

    final id = randomB64(12);
    final secret = randomB64(32);
    final rawToken = '1w_mcp_$id.$secret';
    final record = McpTokenRecord(
      id: id,
      name: trimmed,
      tokenPrefix: '1w_mcp_${id.substring(0, min(6, id.length))}...',
      scope: scope,
      status: McpTokenStatus.active,
      createdAt: now,
      expiresAt: resolvedExpiry,
    );
    _tokens.insert(0, record);
    return CreatedMcpToken(rawToken: rawToken, record: record);
  }

  @override
  Future<McpTokenRecord> revokeToken(String idToken, String tokenId) async {
    final idx = _tokens.indexWhere((t) => t.id == tokenId);
    if (idx == -1) throw const McpApiException('Token not found.');
    final old = _tokens[idx];
    final updated = McpTokenRecord(
      id: old.id,
      name: old.name,
      tokenPrefix: old.tokenPrefix,
      scope: old.scope,
      status: McpTokenStatus.revoked,
      createdAt: old.createdAt,
      expiresAt: old.expiresAt,
      revokedAt: DateTime.now(),
      lastUsedAt: old.lastUsedAt,
      usageCount: old.usageCount,
    );
    _tokens[idx] = updated;
    return updated;
  }

  @override
  Future<void> deleteToken(String idToken, String tokenId) async {
    _tokens.removeWhere((t) => t.id == tokenId);
  }

  @override
  Future<int> cleanupInactiveTokens(String idToken) async {
    final before = _tokens.length;
    _tokens.removeWhere((t) => t.liveStatus() != McpTokenStatus.active);
    return before - _tokens.length;
  }
}

final mcpTokensApiProvider = Provider<McpTokensApi>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 25),
    ),
  );
  ref.onDispose(dio.close);
  return HttpMcpTokensApi(dio);
});

final mcpIdTokenReaderProvider = Provider<Future<String> Function()>((ref) {
  return () async {
    if (Firebase.apps.isEmpty) {
      throw const McpApiException('Firebase is not initialized on this build.');
    }
    final user = firebase_auth.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const McpApiException('Sign in with Google to manage MCP tokens.');
    }
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw const McpApiException(
        'Could not retrieve Firebase authentication token.',
      );
    }
    return token;
  };
});

/// Overridden in Screen Studio when previewing a signed-in MCP configuration.
final mcpPreviewConnectedProvider = Provider<bool>((ref) => false);

@immutable
class McpTokensState {
  const McpTokensState({
    this.tokens = const [],
    this.maxActiveTokens = 20,
    this.maxTotalTokens = 50,
    this.loading = false,
    this.submitting = false,
    this.loaded = false,
    this.error,
    this.revealedToken,
  });

  final List<McpTokenRecord> tokens;
  final int maxActiveTokens;
  final int maxTotalTokens;
  final bool loading;
  final bool submitting;
  final bool loaded;
  final String? error;
  final CreatedMcpToken? revealedToken;

  int activeCount([DateTime? now]) =>
      tokens.where((t) => t.liveStatus(now) == McpTokenStatus.active).length;

  int inactiveCount([DateTime? now]) => tokens.length - activeCount(now);

  McpTokensState copyWith({
    List<McpTokenRecord>? tokens,
    int? maxActiveTokens,
    int? maxTotalTokens,
    bool? loading,
    bool? submitting,
    bool? loaded,
    String? error,
    bool clearError = false,
    CreatedMcpToken? revealedToken,
    bool clearRevealedToken = false,
  }) {
    return McpTokensState(
      tokens: tokens ?? this.tokens,
      maxActiveTokens: maxActiveTokens ?? this.maxActiveTokens,
      maxTotalTokens: maxTotalTokens ?? this.maxTotalTokens,
      loading: loading ?? this.loading,
      submitting: submitting ?? this.submitting,
      loaded: loaded ?? this.loaded,
      error: clearError ? null : (error ?? this.error),
      revealedToken: clearRevealedToken
          ? null
          : (revealedToken ?? this.revealedToken),
    );
  }
}

class McpTokensController extends StateNotifier<McpTokensState> {
  McpTokensController(this._ref) : super(const McpTokensState()) {
    _lastOwnerId = _currentOwnerId();
    _ref.listen<AuthState>(authControllerProvider, (previous, next) {
      final nextOwner = next.isLocalOnly ? null : next.user?.id;
      if (nextOwner != _lastOwnerId) {
        _lastOwnerId = nextOwner;
        state = const McpTokensState();
      }
    });
  }

  final Ref _ref;
  String? _lastOwnerId;

  String? _currentOwnerId() {
    final auth = _ref.read(authControllerProvider);
    return auth.isLocalOnly ? null : auth.user?.id;
  }

  void reset() {
    _lastOwnerId = _currentOwnerId();
    state = const McpTokensState();
  }

  McpTokensApi get _api => _ref.read(mcpTokensApiProvider);

  Future<String> _requireIdToken() async {
    final auth = _ref.read(authControllerProvider);
    final previewConnected = _ref.read(mcpPreviewConnectedProvider);
    if (previewConnected) return 'prototype-id-token';
    if (auth.isLocalOnly || auth.user == null) {
      throw const McpApiException('Sign in with Google to manage MCP tokens.');
    }
    final reader = _ref.read(mcpIdTokenReaderProvider);
    return reader();
  }

  Future<void> refresh({bool clearRevealedToken = false}) async {
    final configErr = _api.configErrorMessage;
    if (configErr != null) {
      state = state.copyWith(
        loading: false,
        loaded: true,
        error: configErr,
        clearRevealedToken: clearRevealedToken,
      );
      return;
    }
    final owner = _currentOwnerId();
    final ownerChanged = owner != _lastOwnerId;
    if (ownerChanged) {
      _lastOwnerId = owner;
      state = const McpTokensState(loading: true);
    } else {
      state = state.copyWith(
        loading: true,
        clearError: true,
        clearRevealedToken: clearRevealedToken,
      );
    }
    try {
      final idToken = await _requireIdToken();
      final result = await _api.listTokens(idToken);
      if (_currentOwnerId() != owner) return;
      state = state.copyWith(
        tokens: result.tokens,
        maxActiveTokens: result.maxActiveTokens,
        maxTotalTokens: result.maxTotalTokens,
        loading: false,
        loaded: true,
        clearError: true,
      );
    } on McpApiException catch (e) {
      if (_currentOwnerId() != owner) return;
      state = state.copyWith(loading: false, loaded: true, error: e.message);
    } catch (e) {
      if (_currentOwnerId() != owner) return;
      state = state.copyWith(loading: false, loaded: true, error: e.toString());
    }
  }

  Future<CreatedMcpToken?> createToken({
    required String name,
    required McpTokenScope scope,
    int? expiresInMinutes,
    int? expiresInDays,
    DateTime? expiresAt,
  }) async {
    final owner = _currentOwnerId();
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final idToken = await _requireIdToken();
      final created = await _api.createToken(
        idToken: idToken,
        name: name,
        scope: scope,
        expiresInMinutes: expiresInMinutes,
        expiresInDays: expiresInDays,
        expiresAt: expiresAt,
      );
      if (_currentOwnerId() != owner) return null;
      state = state.copyWith(
        tokens: [created.record, ...state.tokens],
        submitting: false,
        loaded: true,
        revealedToken: created,
        clearError: true,
      );
      return created;
    } on McpApiException catch (e) {
      if (_currentOwnerId() != owner) return null;
      state = state.copyWith(submitting: false, error: e.message);
      return null;
    } catch (e) {
      if (_currentOwnerId() != owner) return null;
      state = state.copyWith(submitting: false, error: e.toString());
      return null;
    }
  }

  Future<bool> revokeToken(String tokenId) async {
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final idToken = await _requireIdToken();
      final updated = await _api.revokeToken(idToken, tokenId);
      state = state.copyWith(
        tokens: [
          for (final item in state.tokens)
            if (item.id == tokenId) updated else item,
        ],
        submitting: false,
        clearError: true,
      );
      return true;
    } on McpApiException catch (e) {
      state = state.copyWith(submitting: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(submitting: false, error: e.toString());
      return false;
    }
  }

  Future<bool> deleteToken(String tokenId) async {
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final idToken = await _requireIdToken();
      await _api.deleteToken(idToken, tokenId);
      final clearRevealed = state.revealedToken?.record.id == tokenId;
      state = state.copyWith(
        tokens: state.tokens.where((item) => item.id != tokenId).toList(),
        submitting: false,
        clearError: true,
        clearRevealedToken: clearRevealed,
      );
      return true;
    } on McpApiException catch (e) {
      state = state.copyWith(submitting: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(submitting: false, error: e.toString());
      return false;
    }
  }

  Future<int> cleanupInactive() async {
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final idToken = await _requireIdToken();
      final removed = await _api.cleanupInactiveTokens(idToken);
      final refreshed = await _api.listTokens(idToken);
      state = state.copyWith(
        tokens: refreshed.tokens,
        maxActiveTokens: refreshed.maxActiveTokens,
        maxTotalTokens: refreshed.maxTotalTokens,
        submitting: false,
        loaded: true,
        clearError: true,
      );
      return removed;
    } on McpApiException catch (e) {
      state = state.copyWith(submitting: false, error: e.message);
      return 0;
    } catch (e) {
      state = state.copyWith(submitting: false, error: e.toString());
      return 0;
    }
  }

  void dismissRevealedToken() {
    state = state.copyWith(clearRevealedToken: true);
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }
}

final mcpTokensControllerProvider =
    StateNotifierProvider<McpTokensController, McpTokensState>(
      McpTokensController.new,
    );
