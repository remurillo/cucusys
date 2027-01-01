import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/server_auth_models.dart';
import '../models/app_mode_models.dart';
import 'web_platform_stub.dart'
    if (dart.library.js_interop) 'web_platform_browser.dart' as platform;

class WebApiException implements Exception {
  const WebApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => 'HTTP $statusCode: $message';
}

/// Cliente HTTP + WebSocket compatible con navegador (Flutter Web) para `cucusys-server`.
class CucuSysWebApiClient {
  CucuSysWebApiClient({
    required String baseUrl,
    required this.token,
    http.Client? httpClient,
  })  : baseUrl = RemoteServerProfile.normalizeUrl(baseUrl),
        _http = httpClient ?? http.Client();

  final String baseUrl;
  final String token;
  final http.Client _http;
  platform.PlatformWebSocketHandle? _wsHandle;
  int _wsGeneration = 0;

  static const Duration _defaultTimeout = Duration(seconds: 20);
  static const Duration _longTimeout = Duration(seconds: 120);
  static const Duration _domainTimeout = Duration(seconds: 240);

  static String get defaultOrigin => platform.detectBrowserOrigin();

  static ({String? url, String? token, bool persistent}) loadSavedSession() {
    final sToken = platform.readStoredValue('cucusys_token', persistent: false);
    if (sToken != null && sToken.isNotEmpty) {
      final sUrl = platform.readStoredValue('cucusys_url', persistent: false);
      return (url: sUrl, token: sToken, persistent: false);
    }
    final lToken = platform.readStoredValue('cucusys_token', persistent: true);
    if (lToken != null && lToken.isNotEmpty) {
      final lUrl = platform.readStoredValue('cucusys_url', persistent: true);
      return (url: lUrl, token: lToken, persistent: true);
    }
    return (url: null, token: null, persistent: false);
  }

  static void saveSession({
    required String url,
    required String token,
    required bool persistent,
  }) {
    platform.removeStoredValue('cucusys_url');
    platform.removeStoredValue('cucusys_token');
    platform.writeStoredValue('cucusys_url', url, persistent: persistent);
    platform.writeStoredValue('cucusys_token', token, persistent: persistent);
  }

  static void clearSession() {
    platform.removeStoredValue('cucusys_url');
    platform.removeStoredValue('cucusys_token');
  }

  Map<String, String> _headers({bool jsonBody = false}) => {
        'Authorization': 'Bearer ${token.trim()}',
        'Accept': 'application/json',
        if (jsonBody) 'Content-Type': 'application/json',
      };

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration timeout = _defaultTimeout,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final Future<http.Response> pending;
    switch (method) {
      case 'GET':
        pending = _http.get(uri, headers: _headers());
        break;
      case 'POST':
        pending = _http.post(
          uri,
          headers: _headers(jsonBody: body != null),
          body: body != null ? jsonEncode(body) : null,
        );
        break;
      case 'PUT':
        pending = _http.put(
          uri,
          headers: _headers(jsonBody: body != null),
          body: body != null ? jsonEncode(body) : null,
        );
        break;
      case 'DELETE':
        pending = _http.delete(uri, headers: _headers());
        break;
      default:
        throw UnsupportedError('Método HTTP $method no soportado');
    }
    final http.Response res;
    try {
      res = await pending.timeout(timeout);
    } on TimeoutException {
      throw WebApiException(
        408,
        'Tiempo de espera agotado (${timeout.inSeconds}s) contactando con el servidor.',
      );
    }

    Map<String, dynamic> map = const {};
    if (res.body.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          map = decoded;
        }
      } on FormatException {
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw WebApiException(
            res.statusCode,
            'Respuesta no JSON del servidor (HTTP ${res.statusCode})',
          );
        }
        rethrow;
      }
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw WebApiException(
        res.statusCode,
        (map['error'] as String?) ?? 'Error HTTP ${res.statusCode}',
      );
    }
    return map;
  }

  Future<({String version, RemoteServerRole role, String tokenName})>
      fetchAuthMe() async {
    final map = await _request('GET', '/api/v1/auth/me');
    return (
      version: (map['version'] as String?) ?? '1.1.8',
      role: RemoteServerRole.fromWire(map['role'] as String?),
      tokenName: (map['tokenName'] as String?) ?? 'Token',
    );
  }

  Future<Map<String, dynamic>> fetchState({int historyHours = 24}) {
    return _request(
      'GET',
      '/api/v1/state?historyHours=$historyHours&redactSecrets=1',
    );
  }

  Future<void> triggerRefreshAll() async {
    await _request('POST', '/api/v1/refresh', body: {'includeModules': true});
  }

  Future<void> triggerRefreshServer(String serverId) async {
    await _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/refresh',
      body: {'includeModules': true},
    );
  }

  Future<Map<String, dynamic>> addServer(Map<String, dynamic> profileJson) {
    return _request('POST', '/api/v1/servers', body: profileJson);
  }

  Future<Map<String, dynamic>> updateServer(
    String serverId,
    Map<String, dynamic> profileJson,
  ) {
    return _request(
      'PUT',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}',
      body: profileJson,
    );
  }

  Future<void> deleteServer(String serverId) async {
    await _request(
      'DELETE',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}',
    );
  }

  Future<void> setServerPaused(String serverId, bool paused) async {
    await _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/pause',
      body: {'paused': paused},
    );
  }

  Future<Map<String, dynamic>> testServerConnection(
    Map<String, dynamic> draftJson,
  ) {
    return _request('POST', '/api/v1/servers/test', body: draftJson);
  }

  Future<void> controlService(
    String serverId,
    String unit,
    String action,
  ) async {
    await _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/services/${Uri.encodeComponent(unit)}/${Uri.encodeComponent(action)}',
    );
  }

  Future<String> fetchServiceLogs(
    String serverId,
    String unit, {
    int lines = 80,
  }) async {
    final map = await _request(
      'GET',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/services/${Uri.encodeComponent(unit)}/logs?lines=$lines',
    );
    return (map['logs'] as String?) ?? '';
  }

  Future<Map<String, dynamic>> runCommand(
    String serverId,
    String command, {
    bool withSudo = false,
  }) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/exec',
      body: {'command': command, 'withSudo': withSudo},
      timeout: _longTimeout,
    );
  }

  Future<Map<String, dynamic>> applyUpdates(String serverId) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/updates/apply',
      timeout: _longTimeout,
    );
  }

  Future<Map<String, dynamic>> banFail2BanIp({
    required String serverId,
    required String jail,
    required String ip,
  }) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/ban',
      body: {'jail': jail, 'ip': ip},
    );
  }

  Future<Map<String, dynamic>> unbanFail2BanIp({
    required String serverId,
    required String ip,
    String? jail,
  }) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/unban',
      body: {
        'ip': ip,
        if (jail != null && jail.isNotEmpty) 'jail': jail,
      },
    );
  }

  Future<Map<String, dynamic>> unbanAllFail2BanIps({
    required String serverId,
    String? jail,
  }) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/unban-all',
      body: {
        if (jail != null && jail.isNotEmpty) 'jail': jail,
      },
    );
  }

  Future<Map<String, dynamic>> installFail2Ban({
    required String serverId,
    String extraIgnoreIps = '',
  }) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/install',
      body: {'extraIgnoreIps': extraIgnoreIps.trim()},
      timeout: _longTimeout,
    );
  }

  Future<Map<String, dynamic>> readFail2BanJailConfig({
    required String serverId,
    required String jail,
  }) {
    return _request(
      'GET',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/jail?jail=${Uri.encodeQueryComponent(jail)}',
    );
  }

  Future<Map<String, dynamic>> updateFail2BanJailConfig({
    required String serverId,
    required String jail,
    required int maxretry,
    required String findtime,
    required String bantime,
    String? ignoreip,
  }) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/jail',
      body: {
        'jail': jail,
        'maxretry': maxretry,
        'findtime': findtime,
        'bantime': bantime,
        if (ignoreip != null) 'ignoreip': ignoreip,
      },
    );
  }

  Future<Map<String, dynamic>> installUnattendedUpgrades({
    required String serverId,
  }) {
    return _request(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/unattended-upgrades/install',
      body: const {},
      timeout: _longTimeout,
    );
  }

  Future<void> acknowledgeAlert({
    required String serverId,
    required String alertKey,
    required String alertTitle,
    int? snoozeMinutes,
  }) async {
    await _request(
      'POST',
      '/api/v1/alerts/ack',
      body: {
        'serverId': serverId,
        'alertKey': alertKey,
        'alertTitle': alertTitle,
        'snoozeMinutes': ?snoozeMinutes,
      },
    );
  }

  Future<void> unmuteAlert(String ruleId) async {
    await _request(
      'DELETE',
      '/api/v1/alerts/muted/${Uri.encodeComponent(ruleId)}',
    );
  }

  Future<List<ServerApiToken>> listTokens() async {
    final map = await _request('GET', '/api/v1/tokens');
    return (map['tokens'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ServerApiToken.fromJson)
        .toList();
  }

  Future<(ServerApiToken token, String plaintext)> createToken({
    required String name,
    required RemoteServerRole role,
  }) async {
    final map = await _request(
      'POST',
      '/api/v1/tokens',
      body: {'name': name, 'role': role.wireValue},
    );
    return (
      ServerApiToken.fromJson(map['token'] as Map<String, dynamic>),
      (map['plaintext'] as String?) ?? '',
    );
  }

  Future<void> revokeToken(String tokenId) async {
    await _request(
      'DELETE',
      '/api/v1/tokens/${Uri.encodeComponent(tokenId)}',
    );
  }

  Future<Map<String, dynamic>> fetchWebAccess() {
    return _request('GET', '/api/v1/server/web-access');
  }

  Future<Map<String, dynamic>> fetchServerSshInfo() {
    return _request('GET', '/api/v1/server/ssh-keys');
  }

  Future<Map<String, dynamic>> configureWebDomain({
    required String domain,
    String email = '',
    bool enableSsl = true,
  }) {
    return _request(
      'POST',
      '/api/v1/server/web-access/domain',
      body: {
        'domain': domain.trim(),
        'email': email.trim(),
        'enableSsl': enableSsl,
      },
      timeout: _domainTimeout,
    );
  }

  Future<Map<String, dynamic>> updateIpFilter({
    required String allowIps,
    String? trustedProxies,
    bool force = false,
  }) {
    return _request(
      'PUT',
      '/api/v1/server/web-access/ip-filter',
      body: {
        'allowIps': allowIps.trim(),
        'trustedProxies': ?trustedProxies?.trim(),
        'force': force,
      },
    );
  }

  void connectWebSocket({
    required void Function(Map<String, dynamic> event) onEvent,
    required void Function() onOpen,
    required void Function() onClose,
  }) {
    disconnectWebSocket();
    final gen = ++_wsGeneration;
    final httpUri = Uri.parse('$baseUrl/api/v1/ws');
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = httpUri.replace(
      scheme: wsScheme,
      queryParameters: {'token': token.trim()},
    );
    _wsHandle = platform.connectPlatformWebSocket(
      wsUri.toString(),
      onOpen: () {
        if (gen == _wsGeneration) onOpen();
      },
      onClose: () {
        if (gen == _wsGeneration) onClose();
      },
      onMessage: (raw) {
        if (gen != _wsGeneration) return;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            onEvent(decoded);
          }
        } catch (_) {}
      },
    );
  }

  void sendWebSocketPing() {
    _wsHandle?.send('{"type":"ping"}');
  }

  void disconnectWebSocket() {
    _wsGeneration++;
    _wsHandle?.close();
    _wsHandle = null;
  }

  static void Function() registerBrowserWakeListener(void Function() onWake) =>
      platform.registerBrowserWakeListener(onWake);

  void dispose() {
    disconnectWebSocket();
    _http.close();
  }
}
