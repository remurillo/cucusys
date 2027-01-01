import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/core_module_registry.dart';
import '../core/module_types.dart';
import '../core/server_auth_models.dart';
import '../models/alert_models.dart';
import '../models/app_mode_models.dart';
import '../models/app_settings.dart';
import '../models/monitoring_models.dart';
import '../models/notification_models.dart';
import '../models/server_metrics.dart';
import '../models/server_profile.dart';
import '../models/sftp_entry.dart';
import '../models/systemd_service.dart';
import 'ssh_executor.dart';

class RemoteApiException implements Exception {
  const RemoteApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  bool get isUnauthorized => statusCode == HttpStatus.unauthorized;
  bool get isForbidden => statusCode == HttpStatus.forbidden;

  @override
  String toString() => 'HTTP $statusCode: $message';
}

class RemoteServerAuthInfo {
  const RemoteServerAuthInfo({
    required this.version,
    required this.role,
    this.tokenId,
    this.tokenName,
  });

  final String version;
  final RemoteServerRole role;
  final String? tokenId;
  final String? tokenName;
}

class RemoteRuntimeData {
  const RemoteRuntimeData({
    this.isOnline,
    this.isRefreshing = false,
    this.lastError,
    this.hostKeyMismatch,
    this.metrics,
    this.services = const [],
    this.moduleResults = const {},
    this.cpuHistory = const [],
    this.healthCheckResults = const [],
  });

  final bool? isOnline;
  final bool isRefreshing;
  final String? lastError;
  final HostKeyMismatchException? hostKeyMismatch;
  final ServerMetrics? metrics;
  final List<SystemdService> services;
  final Map<String, ModuleInspectionResult> moduleResults;
  final List<CpuSample> cpuHistory;
  final List<HealthCheckResult> healthCheckResults;
}

class RemoteStateSnapshot {
  const RemoteStateSnapshot({
    required this.serverVersion,
    required this.role,
    required this.uptimeSeconds,
    required this.isRefreshingAll,
    required this.servers,
    required this.runtime,
    required this.mutedAlerts,
    required this.settings,
    required this.templates,
    required this.notificationChannels,
    required this.activityLog,
    required this.history,
  });

  final String serverVersion;
  final RemoteServerRole role;
  final int uptimeSeconds;
  final bool isRefreshingAll;
  final List<ServerProfile> servers;
  final Map<String, RemoteRuntimeData> runtime;
  final List<MutedAlertRule> mutedAlerts;
  final AppSettings settings;
  final List<MonitoringTemplate> templates;
  final List<NotificationChannelConfig> notificationChannels;
  final List<Map<String, dynamic>> activityLog;
  final List<TimelineHistoryEntry> history;
}

/// Cliente REST + WebSocket para conectar CucuSys Desktop (Modo Monitor)
/// a una instancia remota de `cucusys-server`.
class RemoteServerClient {
  RemoteServerClient({
    required this.profile,
    CoreModuleRegistry? moduleRegistry,
  }) : _moduleRegistry = moduleRegistry ?? CoreModuleRegistry();

  final RemoteServerProfile profile;
  final CoreModuleRegistry _moduleRegistry;

  WebSocket? _ws;
  Timer? _pingTimer;
  bool _closed = false;

  String get baseUrl => RemoteServerProfile.normalizeUrl(profile.serverUrl);

  HttpClient _buildHttpClient({Duration timeout = const Duration(seconds: 12)}) {
    final client = HttpClient()..connectionTimeout = timeout;
    if (profile.allowInsecureTls) {
      client.badCertificateCallback = (_, _, _) => true;
    }
    return client;
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final client = _buildHttpClient(timeout: timeout);
    try {
      final uri = Uri.parse('$baseUrl$path');
      final req = await client.openUrl(method, uri).timeout(timeout);
      req.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${profile.token.trim()}',
      );
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = encoded.length;
        req.add(encoded);
      }
      final res = await req.close().timeout(timeout);
      final raw = await utf8.decoder.bind(res).join().timeout(timeout);
      Map<String, dynamic> map = const {};
      if (raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            map = decoded;
          }
        } catch (_) {
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw RemoteApiException(
              res.statusCode,
              'Respuesta no JSON del servidor (HTTP ${res.statusCode})',
            );
          }
          throw RemoteApiException(
            res.statusCode,
            'Respuesta JSON inválida del servidor',
          );
        }
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final msg = (map['error'] as String?) ?? 'Error remoto (${res.statusCode})';
        throw RemoteApiException(res.statusCode, msg);
      }
      return map;
    } finally {
      client.close(force: true);
    }
  }

  Future<RemoteServerAuthInfo> fetchAuthMe() async {
    final map = await _requestJson('GET', '/api/v1/auth/me');
    return RemoteServerAuthInfo(
      version: (map['version'] as String?) ?? 'desconocida',
      role: RemoteServerRole.fromWire(map['role'] as String?),
      tokenId: map['tokenId'] as String?,
      tokenName: map['tokenName'] as String?,
    );
  }

  Future<RemoteStateSnapshot> fetchState({int historyHours = 24}) async {
    final map = await _requestJson(
      'GET',
      '/api/v1/state?historyHours=$historyHours',
    );
    final info = (map['serverInfo'] as Map<String, dynamic>?) ?? const {};
    final servers = (map['servers'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ServerProfile.fromJson)
        .toList();

    final runtimeRaw = (map['runtime'] as Map<String, dynamic>?) ?? const {};
    final runtime = <String, RemoteRuntimeData>{};
    for (final entry in runtimeRaw.entries) {
      if (entry.value is! Map<String, dynamic>) continue;
      final r = entry.value as Map<String, dynamic>;
      HostKeyMismatchException? mismatch;
      if (r['hostKeyMismatch'] is Map<String, dynamic>) {
        final mm = r['hostKeyMismatch'] as Map<String, dynamic>;
        mismatch = HostKeyMismatchException(
          serverId: (mm['serverId'] as String?) ?? entry.key,
          host: (mm['host'] as String?) ?? '',
          port: (mm['port'] as num?)?.toInt() ?? 22,
          expectedFingerprint: (mm['expectedFingerprint'] as String?) ?? '',
          actualFingerprint: (mm['actualFingerprint'] as String?) ?? '',
          keyType: (mm['keyType'] as String?) ?? '',
        );
      }
      final modMapRaw =
          (r['moduleResults'] as Map<String, dynamic>?) ?? const {};
      final decodedMods = <String, ModuleInspectionResult>{};
      for (final mEntry in modMapRaw.entries) {
        if (mEntry.value is Map<String, dynamic>) {
          decodedMods[mEntry.key] = _moduleRegistry
              .decodeResult(mEntry.value as Map<String, dynamic>);
        }
      }
      runtime[entry.key] = RemoteRuntimeData(
        isOnline: r['isOnline'] as bool?,
        isRefreshing: (r['isRefreshing'] as bool?) ?? false,
        lastError: r['lastError'] as String?,
        hostKeyMismatch: mismatch,
        metrics: r['metrics'] is Map<String, dynamic>
            ? ServerMetrics.fromJson(r['metrics'] as Map<String, dynamic>)
            : null,
        services: (r['services'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SystemdService.fromJson)
            .toList(),
        moduleResults: decodedMods,
        cpuHistory: (r['cpuHistory'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CpuSample.fromJson)
            .toList(),
        healthCheckResults:
            (r['healthCheckResults'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(HealthCheckResult.fromJson)
                .toList(),
      );
    }

    final mutedAlerts = (map['mutedAlerts'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(MutedAlertRule.fromJson)
        .toList();
    final settings = map['settings'] is Map<String, dynamic>
        ? AppSettings.fromJson(map['settings'] as Map<String, dynamic>)
        : const AppSettings();
    final templates = (map['templates'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(MonitoringTemplate.fromJson)
        .toList();
    final channels =
        (map['notificationChannels'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(NotificationChannelConfig.fromJson)
            .toList();
    final activity = (map['activityLog'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final history = (map['history'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(TimelineHistoryEntry.fromJson)
        .toList();

    return RemoteStateSnapshot(
      serverVersion: (info['version'] as String?) ?? '1.1.8',
      role: RemoteServerRole.fromWire(info['role'] as String?),
      uptimeSeconds: (info['uptimeSeconds'] as num?)?.toInt() ?? 0,
      isRefreshingAll: (info['isRefreshingAll'] as bool?) ?? false,
      servers: servers,
      runtime: runtime,
      mutedAlerts: mutedAlerts,
      settings: settings,
      templates: templates,
      notificationChannels: channels,
      activityLog: activity,
      history: history,
    );
  }

  /// Abre el WebSocket `/api/v1/ws` para recibir eventos en vivo del servidor.
  Future<void> connectWebSocket({
    required void Function(Map<String, dynamic> event) onEvent,
    required void Function(Object? error) onDisconnected,
  }) async {
    await disconnectWebSocket();
    if (_closed) return;

    final httpUri = Uri.parse('$baseUrl/api/v1/ws');
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = httpUri.replace(
      scheme: wsScheme,
      queryParameters: {'token': profile.token.trim()},
    );

    final client = _buildHttpClient(timeout: const Duration(seconds: 10));
    final ws = await WebSocket.connect(
      wsUri.toString(),
      customClient: client,
    ).timeout(const Duration(seconds: 10));
    _ws = ws;

    _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_ws?.readyState == WebSocket.open) {
        try {
          _ws!.add(jsonEncode({'type': 'ping'}));
        } catch (_) {}
      }
    });

    ws.listen(
      (raw) {
        if (raw is String) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map<String, dynamic>) {
              onEvent(decoded);
            }
          } catch (_) {}
        }
      },
      onDone: () {
        _pingTimer?.cancel();
        _pingTimer = null;
        if (!_closed) onDisconnected(null);
      },
      onError: (Object err) {
        _pingTimer?.cancel();
        _pingTimer = null;
        if (!_closed) onDisconnected(err);
      },
      cancelOnError: true,
    );
  }

  Future<void> disconnectWebSocket() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    final ws = _ws;
    _ws = null;
    if (ws != null) {
      try {
        await ws.close();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    _closed = true;
    await disconnectWebSocket();
  }

  /// Streaming de logs de acceso por WebSocket (para Tráfico Live remoto).
  Stream<String> streamRemoteLog(String serverId, String logPath) {
    final controller = StreamController<String>();
    WebSocket? ws;
    HttpClient? client;

    Future<void>(() async {
      try {
        final httpUri = Uri.parse(
          '$baseUrl/api/v1/servers/${Uri.encodeComponent(serverId)}/logs/stream',
        );
        final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
        final wsUri = httpUri.replace(
          scheme: wsScheme,
          queryParameters: {
            'token': profile.token.trim(),
            'path': logPath,
          },
        );
        client = _buildHttpClient(timeout: const Duration(seconds: 10));
        ws = await WebSocket.connect(wsUri.toString(), customClient: client);
        ws!.listen(
          (raw) {
            if (raw is String) {
              try {
                final map = jsonDecode(raw) as Map<String, dynamic>;
                if (map['type'] == 'log_chunk' && map['data'] is String) {
                  controller.add(map['data'] as String);
                } else if (map['type'] == 'error') {
                  controller.addError(
                    Exception(map['error'] ?? 'Error de streaming'),
                  );
                }
              } catch (_) {}
            }
          },
          onDone: () {
            if (!controller.isClosed) controller.close();
          },
          onError: (Object err) {
            if (!controller.isClosed) {
              controller.addError(err);
              controller.close();
            }
          },
        );
      } catch (e) {
        if (!controller.isClosed) {
          controller.addError(e);
          await controller.close();
        }
      }
    });

    controller.onCancel = () async {
      try {
        await ws?.close();
      } catch (_) {}
      client?.close(force: true);
    };

    return controller.stream;
  }

  // --- Acciones administrativas (`role == admin`) ---

  Future<void> triggerRefreshAll({
    bool includeModules = true,
    bool wait = false,
  }) async {
    await _requestJson(
      'POST',
      '/api/v1/refresh',
      body: {'includeModules': includeModules, 'wait': wait},
      timeout: wait
          ? const Duration(seconds: 90)
          : const Duration(seconds: 15),
    );
  }

  Future<void> triggerRefreshServer(
    String serverId, {
    bool includeModules = true,
    bool wait = false,
  }) async {
    await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/refresh',
      body: {'includeModules': includeModules, 'wait': wait},
      timeout: wait
          ? const Duration(seconds: 90)
          : const Duration(seconds: 15),
    );
  }

  Future<CommandResult> testConnection(ServerProfile draft) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/test',
      body: draft.toJson(includeSecrets: true),
      timeout: const Duration(seconds: 18),
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as int?) ?? ((map['ok'] as bool?) == true ? 0 : 1),
      latencyMs: (map['latencyMs'] as int?) ?? 0,
    );
  }

  Future<Map<String, dynamic>> fetchServerSshInfo() {
    return _requestJson('GET', '/api/v1/server/ssh-keys');
  }

  Future<List<String>> fetchServerSshKeys() async {
    final map = await fetchServerSshInfo();
    return (map['keys'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
  }

  Future<ServerProfile> addServer(ServerProfile profile) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers',
      body: profile.toJson(includeSecrets: true),
    );
    return ServerProfile.fromJson(map['server'] as Map<String, dynamic>);
  }

  Future<ServerProfile> updateServer(
    ServerProfile profile, {
    bool clearSshHostKey = false,
  }) async {
    final payload = profile.toJson(includeSecrets: true);
    if (clearSshHostKey) {
      payload['clearSshHostKey'] = true;
    }
    final map = await _requestJson(
      'PUT',
      '/api/v1/servers/${Uri.encodeComponent(profile.id)}',
      body: payload,
    );
    return ServerProfile.fromJson(map['server'] as Map<String, dynamic>);
  }

  Future<void> deleteServer(String serverId) async {
    await _requestJson(
      'DELETE',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}',
    );
  }

  Future<ServerProfile> setServerPaused(String serverId, bool paused) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/pause',
      body: {'paused': paused},
    );
    return ServerProfile.fromJson(map['server'] as Map<String, dynamic>);
  }

  Future<void> acceptHostKey(String serverId) async {
    await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/host-key/accept',
    );
  }

  Future<CommandResult> controlService(
    String serverId,
    String unit,
    String action,
  ) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/services/${Uri.encodeComponent(unit)}/${Uri.encodeComponent(action)}',
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<String> fetchServiceLogs(
    String serverId,
    String unit, {
    int lines = 120,
  }) async {
    final map = await _requestJson(
      'GET',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/services/${Uri.encodeComponent(unit)}/logs?lines=$lines',
    );
    return (map['logs'] as String?) ?? '';
  }

  Future<CommandResult> runCommand(
    String serverId,
    String command, {
    bool withSudo = false,
  }) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/exec',
      body: {'command': command, 'withSudo': withSudo},
      timeout: const Duration(seconds: 60),
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: (map['latencyMs'] as num?)?.toInt() ?? 0,
    );
  }

  Future<CommandResult> applyUpdates(String serverId) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/updates/apply',
      timeout: const Duration(minutes: 5),
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<List<SftpEntry>> listDirectory(String serverId, String path) async {
    final map = await _requestJson(
      'GET',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/sftp/list?path=${Uri.encodeQueryComponent(path)}',
    );
    return (map['entries'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SftpEntry.fromJson)
        .toList();
  }

  Future<String> readRemoteTextFile(String serverId, String path) async {
    final map = await _requestJson(
      'GET',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/sftp/read?path=${Uri.encodeQueryComponent(path)}',
    );
    return (map['content'] as String?) ?? '';
  }

  Future<CommandResult> banFail2BanIp(
    String serverId,
    String jail,
    String ip,
  ) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/ban',
      body: {'jail': jail, 'ip': ip},
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<CommandResult> unbanFail2BanIp(
    String serverId,
    String ip, {
    String? jail,
  }) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/unban',
      body: {
        'ip': ip,
        if (jail != null && jail.isNotEmpty) 'jail': jail,
      },
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<CommandResult> unbanAllFail2BanIps(
    String serverId, {
    String? jail,
  }) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/unban-all',
      body: {
        if (jail != null && jail.isNotEmpty) 'jail': jail,
      },
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<CommandResult> installFail2Ban(
    String serverId, {
    String extraIgnoreIps = '',
  }) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/install',
      body: {'extraIgnoreIps': extraIgnoreIps.trim()},
      timeout: const Duration(minutes: 4),
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<Map<String, dynamic>> readFail2BanJailConfig(
    String serverId,
    String jail,
  ) {
    return _requestJson(
      'GET',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/jail?jail=${Uri.encodeQueryComponent(jail)}',
    );
  }

  Future<CommandResult> updateFail2BanJailConfig(
    String serverId, {
    required String jail,
    required int maxretry,
    required String findtime,
    required String bantime,
    String? ignoreip,
  }) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/fail2ban/jail',
      body: {
        'jail': jail,
        'maxretry': maxretry,
        'findtime': findtime,
        'bantime': bantime,
        if (ignoreip != null) 'ignoreip': ignoreip,
      },
      timeout: const Duration(seconds: 75),
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<CommandResult> installUnattendedUpgrades(String serverId) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/servers/${Uri.encodeComponent(serverId)}/unattended-upgrades/install',
      body: const {},
      timeout: const Duration(minutes: 4),
    );
    return CommandResult(
      stdout: (map['stdout'] as String?) ?? '',
      stderr: (map['stderr'] as String?) ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? 0,
      latencyMs: 0,
    );
  }

  Future<MutedAlertRule> acknowledgeAlert({
    required String serverId,
    required String alertKey,
    required String alertTitle,
    Duration? snoozeDuration,
    String note = '',
  }) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/alerts/ack',
      body: {
        'serverId': serverId,
        'alertKey': alertKey,
        'alertTitle': alertTitle,
        if (snoozeDuration != null) 'snoozeMinutes': snoozeDuration.inMinutes,
        'note': note,
      },
    );
    return MutedAlertRule.fromJson(map['rule'] as Map<String, dynamic>);
  }

  Future<void> unmuteAlertRule(String ruleId) async {
    await _requestJson(
      'DELETE',
      '/api/v1/alerts/muted/${Uri.encodeComponent(ruleId)}',
    );
  }

  Future<AppSettings> updateSettings(AppSettings settings) async {
    final map = await _requestJson(
      'PUT',
      '/api/v1/settings',
      body: settings.toJson(),
    );
    return AppSettings.fromJson(map['settings'] as Map<String, dynamic>);
  }

  Future<MonitoringTemplate> upsertTemplate(MonitoringTemplate tpl) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/templates',
      body: tpl.toJson(),
    );
    return MonitoringTemplate.fromJson(map['template'] as Map<String, dynamic>);
  }

  Future<void> deleteTemplate(String templateId) async {
    await _requestJson(
      'DELETE',
      '/api/v1/templates/${Uri.encodeComponent(templateId)}',
    );
  }

  Future<NotificationChannelConfig> upsertNotificationChannel(
    NotificationChannelConfig ch,
  ) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/notifications/channels',
      body: ch.toJson(includeSecrets: true),
    );
    return NotificationChannelConfig.fromJson(
      map['channel'] as Map<String, dynamic>,
    );
  }

  Future<void> deleteNotificationChannel(String channelId) async {
    await _requestJson(
      'DELETE',
      '/api/v1/notifications/channels/${Uri.encodeComponent(channelId)}',
    );
  }

  Future<void> testNotificationChannel(NotificationChannelConfig ch) async {
    await _requestJson(
      'POST',
      '/api/v1/notifications/test',
      body: ch.toJson(includeSecrets: true),
    );
  }

  // --- Gestión remota de tokens (solo `admin`) ---

  Future<List<ServerApiToken>> listTokens() async {
    final map = await _requestJson('GET', '/api/v1/tokens');
    return (map['tokens'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ServerApiToken.fromJson)
        .toList();
  }

  Future<(ServerApiToken token, String plaintext)> createToken({
    required String name,
    required RemoteServerRole role,
  }) async {
    final map = await _requestJson(
      'POST',
      '/api/v1/tokens',
      body: {'name': name, 'role': role.wireValue},
    );
    final tok = ServerApiToken.fromJson(map['token'] as Map<String, dynamic>);
    final plaintext = (map['plaintext'] as String?) ?? '';
    return (tok, plaintext);
  }

  Future<void> revokeToken(String tokenId) async {
    await _requestJson(
      'DELETE',
      '/api/v1/tokens/${Uri.encodeComponent(tokenId)}',
    );
  }

  // --- Acceso Web, dominio HTTPS (Nginx + Certbot) y filtro IP (solo `admin`) ---

  Future<Map<String, dynamic>> fetchWebAccess() {
    return _requestJson('GET', '/api/v1/server/web-access');
  }

  Future<Map<String, dynamic>> configureWebDomain({
    required String domain,
    String email = '',
    bool enableSsl = true,
  }) {
    return _requestJson(
      'POST',
      '/api/v1/server/web-access/domain',
      body: {
        'domain': domain.trim(),
        'email': email.trim(),
        'enableSsl': enableSsl,
      },
      timeout: const Duration(minutes: 4),
    );
  }

  Future<Map<String, dynamic>> updateIpFilter({
    required String allowIps,
    String? trustedProxies,
    bool force = false,
  }) {
    return _requestJson(
      'PUT',
      '/api/v1/server/web-access/ip-filter',
      body: {
        'allowIps': allowIps.trim(),
        if (trustedProxies != null) 'trustedProxies': trustedProxies.trim(),
        'force': force,
      },
    );
  }
}
