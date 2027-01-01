import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../models/alert_models.dart';
import '../models/app_mode_models.dart';
import '../models/app_settings.dart';
import '../models/monitoring_models.dart';
import '../models/notification_models.dart';
import '../models/server_metrics.dart';
import '../models/server_profile.dart';
import '../models/sftp_entry.dart';
import '../models/systemd_service.dart';
import '../services/health_check_service.dart';
import '../services/linux_inspector_service.dart';
import '../services/notification_dispatcher_service.dart';
import '../services/ssh_executor.dart';
import '../services/vault_storage_service.dart';
import '../utils/formatters.dart';
import 'core_module_registry.dart';
import 'history_store.dart';
import 'module_types.dart';
import 'modules/security_audit_inspectors.dart';
import 'modules/web_mail_inspectors.dart';
import 'server_auth_models.dart';

/// Entrada del registro de actividad interno del daemon `cucusys-server`.
class ServerActivityEntry {
  const ServerActivityEntry({
    required this.timestamp,
    required this.source,
    required this.message,
    this.severity = 'info',
  });

  final DateTime timestamp;
  final String source;
  final String message;
  final String severity; // info | success | warning | critical

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toUtc().toIso8601String(),
        'source': source,
        'message': message,
        'severity': severity,
      };
}

/// Estado en tiempo real de un servidor monitorizado por `cucusys-server`.
class HeadlessServerRuntime {
  const HeadlessServerRuntime({
    this.isOnline,
    this.isRefreshing = false,
    this.lastRefreshedAt,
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
  final DateTime? lastRefreshedAt;
  final String? lastError;
  final HostKeyMismatchException? hostKeyMismatch;
  final ServerMetrics? metrics;
  final List<SystemdService> services;
  final Map<String, ModuleInspectionResult> moduleResults;
  final List<CpuSample> cpuHistory;
  final List<HealthCheckResult> healthCheckResults;

  List<ModuleInspectionResult> get detectedModules =>
      moduleResults.values.where((r) => r.detected).toList();

  HeadlessServerRuntime copyWith({
    bool? isOnline,
    bool? isRefreshing,
    DateTime? lastRefreshedAt,
    String? lastError,
    bool clearError = false,
    HostKeyMismatchException? hostKeyMismatch,
    bool clearHostKeyMismatch = false,
    ServerMetrics? metrics,
    List<SystemdService>? services,
    Map<String, ModuleInspectionResult>? moduleResults,
    List<CpuSample>? cpuHistory,
    List<HealthCheckResult>? healthCheckResults,
  }) {
    return HeadlessServerRuntime(
      isOnline: isOnline ?? this.isOnline,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
      hostKeyMismatch: clearHostKeyMismatch
          ? null
          : (hostKeyMismatch ?? this.hostKeyMismatch),
      metrics: metrics ?? this.metrics,
      services: services ?? this.services,
      moduleResults: moduleResults ?? this.moduleResults,
      cpuHistory: cpuHistory ?? this.cpuHistory,
      healthCheckResults: healthCheckResults ?? this.healthCheckResults,
    );
  }

  Map<String, dynamic> toJson(CoreModuleRegistry registry) => {
        if (isOnline != null) 'isOnline': isOnline,
        'isRefreshing': isRefreshing,
        if (lastRefreshedAt != null)
          'lastRefreshedAt': lastRefreshedAt!.toUtc().toIso8601String(),
        if (lastError != null) 'lastError': lastError,
        if (hostKeyMismatch != null)
          'hostKeyMismatch': {
            'serverId': hostKeyMismatch!.serverId,
            'host': hostKeyMismatch!.host,
            'port': hostKeyMismatch!.port,
            'expectedFingerprint': hostKeyMismatch!.expectedFingerprint,
            'actualFingerprint': hostKeyMismatch!.actualFingerprint,
            'keyType': hostKeyMismatch!.keyType,
          },
        if (metrics != null) 'metrics': metrics!.toJson(),
        'services': services.map((s) => s.toJson()).toList(),
        'moduleResults': {
          for (final e in moduleResults.entries)
            e.key: registry.encodeResult(e.value),
        },
        'cpuHistory': cpuHistory.map((c) => c.toJson()).toList(),
        'healthCheckResults':
            healthCheckResults.map((h) => h.toJson()).toList(),
      };
}

/// Motor headless 100 % Dart puro de `cucusys-server`.
///
/// Gestiona la bóveda cifrada (`vault.enc`), el bucle continuo de monitorización 24/7,
/// la evaluación de alertas (Fase 1 y Fase 2), notificaciones externas (incluyendo
/// `[OK / RECUPERADO]`), el historial persistente (`history.jsonl`), la autenticación
/// por tokens con roles (`admin` / `monitor`) y el bus de eventos WebSocket.
class CucuSysServerEngine {
  CucuSysServerEngine({
    required this.dataDirectory,
    this.historyRetentionDays = 14,
    VaultStorageService? vault,
    SshExecutor? ssh,
    LinuxInspectorService? inspector,
    HealthCheckService? healthCheckService,
    NotificationDispatcherService? notificationDispatcher,
    CoreModuleRegistry? moduleRegistry,
    DateTime Function()? clock,
  })  : _vault = vault ?? VaultStorageService(customDirectory: dataDirectory),
        _history = HistoryStore(
          dataDirectory: dataDirectory,
          retention: Duration(days: historyRetentionDays),
        ),
        _ssh = ssh ?? SshExecutor(),
        _healthChecks = healthCheckService ?? HealthCheckService(),
        _notifications =
            notificationDispatcher ?? NotificationDispatcherService(),
        moduleRegistry = moduleRegistry ?? CoreModuleRegistry(),
        _clock = clock ?? DateTime.now {
    _inspector = inspector ?? LinuxInspectorService(_ssh);
    _ssh.onHostKeyObserved = _handleHostKeyObserved;
    _ssh.onHostKeyMismatch = _handleHostKeyMismatch;
  }

  static const String appVersion = '1.1.8';
  static const int _maxActivityEntries = 150;

  final String dataDirectory;
  final int historyRetentionDays;
  final VaultStorageService _vault;
  final HistoryStore _history;
  final SshExecutor _ssh;
  late final LinuxInspectorService _inspector;
  final HealthCheckService _healthChecks;
  final NotificationDispatcherService _notifications;
  final CoreModuleRegistry moduleRegistry;
  final DateTime Function() _clock;

  final DateTime startedAt = DateTime.now().toUtc();

  List<ServerProfile> _servers = [];
  AppSettings _settings = const AppSettings();
  List<MutedAlertRule> _mutedAlerts = [];
  List<MonitoringTemplate> _templates = [];
  List<NotificationChannelConfig> _notificationChannels = [];
  AppModeConfig _modeConfig = const AppModeConfig(
    configured: true,
    mode: AppOperationMode.local,
    rememberChoice: true,
  );
  List<ServerApiToken> _apiTokens = [];

  final Map<String, HeadlessServerRuntime> _runtime = {};
  final Map<String, int> _alertConsecutiveHits = {};
  final Map<String, SystemAlert> _knownAlertsById = {};
  final List<ServerActivityEntry> _activityLog = [];
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  Timer? _autoRefreshTimer;
  bool _isRefreshingAll = false;
  bool _initialized = false;
  bool _disposed = false;
  DateTime? _lastTokenUsagePersistAt;
  Future<void> _persistChain = Future<void>.value();
  final Set<String> _refreshingServers = <String>{};
  final Set<String> _autoUpdatingServers = <String>{};
  final Map<String, DateTime> _lastAutoUpdateByServer = <String, DateTime>{};

  // --- Lecturas públicas ---

  bool get isInitialized => _initialized;
  bool get isRefreshingAll => _isRefreshingAll;
  List<ServerProfile> get servers => List.unmodifiable(_servers);
  AppSettings get settings => _settings;
  List<MutedAlertRule> get mutedAlerts =>
      List.unmodifiable(_mutedAlerts.where((r) => !r.isExpired));
  List<MonitoringTemplate> get templates => List.unmodifiable(_templates);
  List<NotificationChannelConfig> get notificationChannels =>
      List.unmodifiable(_notificationChannels);
  List<ServerApiToken> get apiTokens => List.unmodifiable(_apiTokens);
  List<ServerActivityEntry> get activityLog => List.unmodifiable(_activityLog);
  HistoryStore get historyStore => _history;
  Stream<Map<String, dynamic>> get eventStream => _events.stream;

  HeadlessServerRuntime runtimeFor(String serverId) =>
      _runtime[serverId] ?? const HeadlessServerRuntime();

  ServerProfile? findServer(String serverId) {
    for (final s in _servers) {
      if (s.id == serverId) return s;
    }
    return null;
  }

  /// Carga la bóveda cifrada y el historial desde disco.
  Future<void> initialize({String? masterPassword}) async {
    final data = await _vault.loadVault(masterPassword: masterPassword);
    _servers = List<ServerProfile>.from(data.servers);
    _settings = data.settings;
    _mutedAlerts = data.mutedAlerts.where((r) => !r.isExpired).toList();
    _templates = data.templates.isNotEmpty
        ? List<MonitoringTemplate>.from(data.templates)
        : MonitoringTemplate.builtInPresets();
    _notificationChannels =
        List<NotificationChannelConfig>.from(data.notificationChannels);
    _modeConfig = data.modeConfig;
    _apiTokens = List<ServerApiToken>.from(data.apiTokens);
    await _history.load();
    _initialized = true;
    // Asegurar llave SSH propia del servidor en segundo plano (sin bloquear arranque)
    unawaited(ensureAndGetServerSshInfo().catchError((_) => <String, dynamic>{}));
    _log(
      'cucusys-server',
      'Motor inicializado (${_servers.length} servidor(es), ${_apiTokens.where((t) => !t.revoked).length} token(s) activo(s))',
    );
  }

  /// Arranca el bucle de monitorización 24/7.
  void startMonitoringLoop({bool immediateRefresh = true}) {
    _restartAutoRefreshTimer();
    if (immediateRefresh && _servers.any((s) => !s.monitoringPaused)) {
      unawaited(refreshAllServers(includeModules: true));
    }
  }

  void _restartAutoRefreshTimer() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    if (_disposed) return;
    final secs = _settings.autoRefreshSeconds;
    if (secs <= 0) return;
    _autoRefreshTimer = Timer.periodic(Duration(seconds: secs), (_) {
      if (!_isRefreshingAll && _servers.any((s) => !s.monitoringPaused)) {
        unawaited(refreshAllServers(includeModules: true));
      }
    });
  }

  Future<void> dispose() async {
    _disposed = true;
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    _ssh.disposeAll();
    await _persistChain;
    await _events.close();
  }

  Future<void> _persist() {
    // Recuperarse de un fallo transitorio anterior para no envenenar futuros guardados.
    final next = _persistChain.catchError((_) {}).then((_) async {
      await _vault.saveVault(
        VaultData(
          servers: _servers,
          settings: _settings,
          mutedAlerts: _mutedAlerts.where((r) => !r.isExpired).toList(),
          templates: _templates,
          notificationChannels: _notificationChannels,
          modeConfig: _modeConfig,
          apiTokens: _apiTokens,
        ),
      );
    });
    _persistChain = next;
    return next;
  }

  void _log(String source, String message, {String severity = 'info'}) {
    final entry = ServerActivityEntry(
      timestamp: _clock().toUtc(),
      source: source,
      message: message,
      severity: severity,
    );
    _activityLog.insert(0, entry);
    if (_activityLog.length > _maxActivityEntries) {
      _activityLog.removeRange(_maxActivityEntries, _activityLog.length);
    }
    _emitEvent({
      'type': 'activity',
      'entry': entry.toJson(),
    });
  }

  void _emitEvent(Map<String, dynamic> event) {
    if (_disposed || _events.isClosed) return;
    _events.add(event);
  }

  void _emitStateUpdated({String reason = 'state_changed'}) {
    _emitEvent({
      'type': 'state_update',
      'reason': reason,
      'timestamp': _clock().toUtc().toIso8601String(),
    });
  }

  // ---------------------------------------------------------------------------
  // Autenticación y gestión de tokens con roles
  // ---------------------------------------------------------------------------

  ServerApiToken? authenticateToken(String rawToken) {
    final clean = rawToken.trim();
    if (clean.isEmpty) return null;
    for (int i = 0; i < _apiTokens.length; i++) {
      final tok = _apiTokens[i];
      if (tok.matchesPlaintext(clean)) {
        final now = _clock().toUtc();
        final updated = tok.copyWith(lastUsedAt: now);
        _apiTokens[i] = updated;
        // Persistir lastUsedAt de forma espaciada para evitar escrituras constantes
        if (_lastTokenUsagePersistAt == null ||
            now.difference(_lastTokenUsagePersistAt!).inMinutes >= 5) {
          _lastTokenUsagePersistAt = now;
          unawaited(_persist());
        }
        return updated;
      }
    }
    return null;
  }

  /// Crea un nuevo token con el rol indicado y devuelve `(tokenPersistido, tokenClaro)`.
  Future<(ServerApiToken token, String plaintext)> createToken({
    required String name,
    required RemoteServerRole role,
  }) async {
    final generated = ServerApiToken.generate(name: name, role: role);
    _apiTokens = [..._apiTokens, generated.$1];
    await _persist();
    _log(
      'Seguridad',
      'Token creado: "${generated.$1.name}" (${role.wireValue})',
      severity: 'success',
    );
    _emitStateUpdated(reason: 'token_created');
    return generated;
  }

  /// Revoca un token por ID. Devuelve `true` si existía.
  Future<bool> revokeToken(String tokenId) async {
    final idx = _apiTokens.indexWhere((t) => t.id == tokenId);
    if (idx < 0) return false;
    final target = _apiTokens[idx];
    _apiTokens[idx] = target.copyWith(revoked: true);
    await _persist();
    _log(
      'Seguridad',
      'Token revocado: "${target.name}" (${target.tokenPrefix})',
      severity: 'warning',
    );
    _emitStateUpdated(reason: 'token_revoked');
    return true;
  }

  /// Crea un token `admin` inicial si todavía no existe ninguno activo.
  Future<(ServerApiToken token, String plaintext)?> ensureInitialAdminToken({
    String name = 'Admin inicial',
  }) async {
    final hasActiveAdmin =
        _apiTokens.any((t) => !t.revoked && t.role == RemoteServerRole.admin);
    if (hasActiveAdmin) return null;
    return createToken(name: name, role: RemoteServerRole.admin);
  }

  /// Genera un nuevo token `admin` de rescate (revocando opcionalmente los anteriores).
  Future<(ServerApiToken token, String plaintext)> resetAdminToken({
    String name = 'Admin rescate',
    bool revokePreviousAdmins = true,
  }) async {
    if (revokePreviousAdmins) {
      _apiTokens = _apiTokens
          .map(
            (t) => t.role == RemoteServerRole.admin && !t.revoked
                ? t.copyWith(revoked: true)
                : t,
          )
          .toList();
    }
    final generated = ServerApiToken.generate(
      name: name,
      role: RemoteServerRole.admin,
    );
    _apiTokens = [..._apiTokens, generated.$1];
    await _persist();
    _log(
      'Seguridad',
      'Token administrador restablecido ("${generated.$1.name}")',
      severity: 'warning',
    );
    return generated;
  }

  // ---------------------------------------------------------------------------
  // Política efectiva, alertas y salud global
  // ---------------------------------------------------------------------------

  MonitoringTemplate? templateForServer(ServerProfile server) {
    final id = server.monitoringTemplateId;
    if (id == null || id.isEmpty) return null;
    for (final t in _templates) {
      if (t.id == id) return t;
    }
    return null;
  }

  EffectiveMonitoringPolicy effectivePolicyFor(ServerProfile server) {
    return MonitoringPolicyResolver.resolve(
      settings: _settings,
      template: templateForServer(server),
      server: server,
    );
  }

  List<DiscoveredWebsite> discoveredWebsitesFor(ServerProfile server) {
    final st = runtimeFor(server.id);
    final base = st.metrics?.discoveredWebsites ?? const <DiscoveredWebsite>[];
    final leData = st.moduleResults['letsencrypt']?.data as LetsEncryptData?;
    if (leData == null || leData.certificates.isEmpty) return base;
    final leDomains = <String>[
      for (final cert in leData.certificates) ...cert.domains,
    ];
    return LinuxInspectorService.mergeDiscoveredWebsites(base, leDomains);
  }

  List<HealthCheckRule> effectiveHealthChecksFor(ServerProfile server) {
    final policy = effectivePolicyFor(server);
    return policy.effectiveHealthChecksWithDiscovered(
      discoveredWebsitesFor(server),
      serverHost: server.host,
    );
  }

  bool isAlertMuted(String serverId, String alertKey) {
    return _mutedAlerts.any(
      (r) => r.serverId == serverId && r.alertKey == alertKey && !r.isExpired,
    );
  }

  List<SystemAlert> rawAlertsForServer(ServerProfile s) {
    if (s.monitoringPaused) return const [];
    final st = runtimeFor(s.id);
    final list = <SystemAlert>[];

    if (st.hostKeyMismatch != null) {
      final mm = st.hostKeyMismatch!;
      list.add(
        SystemAlert(
          key: 'ssh:host_key_changed',
          server: s,
          title:
              'Huella SSH cambiada en ${mm.host}:${mm.port} (recibida ${mm.actualFingerprint}) — requiere confirmación explícita',
          category: 'Seguridad SSH',
          isCritical: true,
        ),
      );
    } else if (st.isOnline == false) {
      list.add(
        SystemAlert(
          key: 'offline',
          server: s,
          title: st.lastError ?? 'Sin conexión SSH',
          category: 'Conectividad',
          isCritical: true,
        ),
      );
    }

    final m = st.metrics;
    if (m != null) {
      final policy = effectivePolicyFor(s);

      if (m.failedServicesCount > 0) {
        list.add(
          SystemAlert(
            key: 'systemd:failed',
            server: s,
            title: '${m.failedServicesCount} servicio(s) systemd fallido(s)',
            category: 'systemd',
            isCritical: true,
          ),
        );
      }

      final fsEval = policy.evaluateFilesystems(m.disks);
      for (final g in fsEval.groups) {
        if (g.status.isCritical || g.status.isWarning) {
          list.add(
            SystemAlert(
              key: 'fsgroup:${g.group.id}',
              server: s,
              title:
                  'Conjunto "${g.group.name}" al ${g.usedPercent.toStringAsFixed(1)}% (${formatBytes(g.usedBytes)} / ${formatBytes(g.totalBytes)} · ${g.members.length} FS)',
              category: 'Disco (Conjunto)',
              isCritical: g.status.isCritical,
            ),
          );
        }
      }
      for (final d in fsEval.disks) {
        if (d.generatesIndividualAlert &&
            (d.status.isCritical || d.status.isWarning)) {
          list.add(
            SystemAlert(
              key: 'disk:${d.disk.mountPoint}',
              server: s,
              title:
                  'Disco ${d.disk.mountPoint} al ${d.disk.usedPercent.toStringAsFixed(0)}% (${d.disk.used}/${d.disk.size})',
              category: 'Disco',
              isCritical: d.status.isCritical,
            ),
          );
        }
        if (d.generatesInodeAlert) {
          list.add(
            SystemAlert(
              key: 'inodes:${d.disk.mountPoint}',
              server: s,
              title:
                  'Inodos en ${d.disk.mountPoint} al ${d.disk.inodesUsedPercent!.toStringAsFixed(0)}% (${d.disk.inodesUsed}/${d.disk.inodesTotal})',
              category: 'Inodos',
              isCritical: d.inodeStatus.isCritical,
            ),
          );
        }
        if (d.readOnlyAlert) {
          list.add(
            SystemAlert(
              key: 'mount_ro:${d.disk.mountPoint}',
              server: s,
              title:
                  'Sistema de archivos ${d.disk.mountPoint} montado en SOLO LECTURA (ro)',
              category: 'Almacenamiento',
              isCritical: true,
            ),
          );
        }
      }
      for (final missing in fsEval.missingMounts) {
        list.add(
          SystemAlert(
            key: 'mount_missing:${missing.mountPoint}',
            server: s,
            title:
                'Sistema de archivos esperado ${missing.mountPoint} NO está montado',
            category: 'Almacenamiento',
            isCritical: true,
          ),
        );
      }

      final cpuEval = policy.evaluateCpu(m, st.cpuHistory);
      if (cpuEval.status.isCritical || cpuEval.status.isWarning) {
        final modeLabel = cpuEval.mode == CpuEvaluationMode.realtime
            ? 'tiempo real'
            : (cpuEval.usedLoad5Fallback
                ? 'media 5m vía load5'
                : 'media ${cpuEval.windowMinutes}m');
        final limit = cpuEval.status.isCritical
            ? cpuEval.criticalPercent
            : cpuEval.warningPercent;
        list.add(
          SystemAlert(
            key: 'cpu:usage',
            server: s,
            title:
                'CPU al ${cpuEval.evaluatedPercent.toStringAsFixed(1)}% ($modeLabel · umbral ${limit.toStringAsFixed(0)}%)',
            category: 'CPU',
            isCritical: cpuEval.status.isCritical,
          ),
        );
      }

      if (m.memUsedPercent >= 95) {
        list.add(
          SystemAlert(
            key: 'mem:usage',
            server: s,
            title: 'RAM al ${m.memUsedPercent.toStringAsFixed(0)}%',
            category: 'Memoria',
            isCritical: true,
          ),
        );
      } else if (m.memUsedPercent >= 88) {
        list.add(
          SystemAlert(
            key: 'mem:usage',
            server: s,
            title: 'RAM al ${m.memUsedPercent.toStringAsFixed(0)}%',
            category: 'Memoria',
            isCritical: false,
          ),
        );
      }

      final swapEval = policy.evaluateSwap(m);
      if (swapEval.status.isCritical || swapEval.status.isWarning) {
        final minInfo = swapEval.minAbsoluteMb > 0
            ? ', mín. ${formatMegabytes(swapEval.minAbsoluteMb)}'
            : '';
        list.add(
          SystemAlert(
            key: 'swap:usage',
            server: s,
            title:
                'SWAP al ${swapEval.usedPercent.toStringAsFixed(0)}% (${formatMegabytes(swapEval.usedMb)} / ${formatMegabytes(swapEval.totalMb)}$minInfo)',
            category: 'Memoria Swap',
            isCritical: swapEval.status.isCritical,
          ),
        );
      }

      final procEvals = policy.evaluateProcesses(m.processCounts);
      for (final pe in procEvals) {
        if (pe.pendingCheck || pe.status.isOk) continue;
        list.add(
          SystemAlert(
            key: 'proc:${pe.rule.id}',
            server: s,
            title: pe.alertTitle,
            category: 'Procesos',
            isCritical: pe.status.isCritical,
          ),
        );
      }

      if (m.updatesAvailable != null &&
          _settings.updatesWarningThreshold > 0 &&
          m.updatesAvailable! > _settings.updatesWarningThreshold) {
        list.add(
          SystemAlert(
            key: 'updates:pending',
            server: s,
            title:
                '${m.updatesAvailable} actualizaciones pendientes (umbral > ${_settings.updatesWarningThreshold})',
            category: 'Actualizaciones',
            isCritical: false,
          ),
        );
      }
      final daysWithoutUpdate = m.daysSinceLastUpdate;
      if (daysWithoutUpdate != null &&
          _settings.updatesMaxDaysWithoutUpdate > 0 &&
          daysWithoutUpdate >= _settings.updatesMaxDaysWithoutUpdate) {
        list.add(
          SystemAlert(
            key: 'updates:stale',
            server: s,
            title:
                'Sin actualizar desde hace $daysWithoutUpdate días (umbral ≥ ${_settings.updatesMaxDaysWithoutUpdate}d)',
            category: 'Actualizaciones',
            isCritical: false,
          ),
        );
      }
      if (m.needsReboot && _settings.rebootWarningUptimeDays > 0) {
        final upDays = m.uptimeDays;
        if (upDays != null && upDays >= _settings.rebootWarningUptimeDays) {
          final kernelDetail = m.hasNewerKernel
              ? 'nuevo kernel ${m.pendingKernel} (actual: ${m.kernel})'
              : 'reinicio requerido tras actualizaciones';
          list.add(
            SystemAlert(
              key: 'updates:reboot',
              server: s,
              title:
                  'Requiere reinicio: $kernelDetail · ${upDays}d sin reiniciar',
              category: 'Actualizaciones',
              isCritical: false,
            ),
          );
        }
      }
    }

    for (final hc in st.healthCheckResults) {
      if (hc.status.isOk) continue;
      list.add(
        SystemAlert(
          key: 'hc:${hc.rule.id}',
          server: s,
          title: hc.alertTitle,
          category: 'Healthcheck',
          isCritical: hc.status.isCritical,
        ),
      );
    }

    for (final r in st.detectedModules) {
      final modName = moduleRegistry.byId(r.moduleId)?.name ?? r.moduleId;
      for (final alert in r.alerts) {
        list.add(
          SystemAlert(
            key: 'module:${r.moduleId}:${alert.key}',
            server: s,
            title: alert.message,
            category: modName,
            isCritical: alert.isCritical,
            moduleId: r.moduleId,
          ),
        );
      }
    }

    return list;
  }

  List<SystemAlert> activeAlertsForServer(ServerProfile s) {
    if (s.monitoringPaused) return const [];
    final policy = effectivePolicyFor(s);
    final inMaintenance = policy.activeMaintenanceWindowAt(_clock()) != null;
    final requiredCycles = policy.antiFlappingCycles;

    return rawAlertsForServer(s).where((a) {
      if (a.key == 'ssh:host_key_changed') {
        return !isAlertMuted(s.id, a.key);
      }
      if (inMaintenance) return false;
      if (isAlertMuted(s.id, a.key)) return false;
      if (requiredCycles > 1) {
        final hits = _alertConsecutiveHits['${s.id}::${a.key}'] ?? 0;
        if (hits < requiredCycles) return false;
      }
      return true;
    }).toList();
  }

  List<SystemAlert> get activeAlerts => [
        for (final s in _servers) ...activeAlertsForServer(s),
      ];

  Map<String, dynamic> buildHealthSummaryJson() {
    if (_servers.isEmpty) {
      return {
        'score': 100,
        'label': 'Listo',
        'onlineCount': 0,
        'offlineCount': 0,
        'pausedCount': 0,
        'totalAlerts': 0,
        'mutedAlertsCount': 0,
        'detectedModulesCount': 0,
        'avgCpuPercent': 0.0,
      };
    }

    int score = 100;
    int online = 0;
    int offline = 0;
    int paused = 0;
    int detectedModules = 0;
    double cpuSum = 0;
    int cpuSamples = 0;

    for (final s in _servers) {
      if (s.monitoringPaused) {
        paused++;
        continue;
      }
      final st = runtimeFor(s.id);
      if (st.isOnline == true) online++;
      if (st.isOnline == false) offline++;
      if (st.metrics != null) {
        cpuSum += st.metrics!.cpuUsagePercent;
        cpuSamples++;
      }
      detectedModules += st.detectedModules.length;
    }

    final currentAlerts = activeAlerts;
    int criticals = 0;
    int warnings = 0;
    for (final a in currentAlerts) {
      if (a.isCritical) {
        criticals++;
      } else {
        warnings++;
      }
    }
    score -= (criticals * 12).clamp(0, 75);
    score -= (warnings * 4).clamp(0, 25);
    score = score.clamp(0, 100);
    final label = score >= 90
        ? 'Excelente'
        : (score >= 70 ? 'Estable' : (score >= 45 ? 'Atención' : 'Crítico'));

    return {
      'score': score,
      'label': label,
      'onlineCount': online,
      'offlineCount': offline,
      'pausedCount': paused,
      'totalAlerts': currentAlerts.length,
      'mutedAlertsCount': mutedAlerts.length,
      'detectedModulesCount': detectedModules,
      'avgCpuPercent': cpuSamples > 0
          ? double.parse((cpuSum / cpuSamples).toStringAsFixed(2))
          : 0.0,
    };
  }

  void _recordFlappingCycleForServer(ServerProfile server) {
    final prefix = '${server.id}::';
    final currentKeys =
        rawAlertsForServer(server).map((a) => '$prefix${a.key}').toSet();
    _alertConsecutiveHits.removeWhere(
      (k, _) => k.startsWith(prefix) && !currentKeys.contains(k),
    );
    for (final key in currentKeys) {
      _alertConsecutiveHits[key] = (_alertConsecutiveHits[key] ?? 0) + 1;
    }
  }

  Future<void> _processAlertNotifications({required bool notifyNew}) async {
    final alerts = activeAlerts;
    final currentById = <String, SystemAlert>{
      for (final a in alerts) '${a.server.id}::${a.key}': a,
    };

    final resolvedAlerts = <SystemAlert>[];
    if (_knownAlertsById.isNotEmpty) {
      for (final entry in _knownAlertsById.entries) {
        if (currentById.containsKey(entry.key)) continue;
        final prev = entry.value;
        final srv = findServer(prev.server.id);
        if (srv == null || srv.monitoringPaused) continue;
        if (isAlertMuted(prev.server.id, prev.key)) continue;
        if (effectivePolicyFor(srv).activeMaintenanceWindowAt(_clock()) !=
            null) {
          continue;
        }
        resolvedAlerts.add(prev);
      }
    }

    _knownAlertsById
      ..clear()
      ..addAll(currentById);

    if (!notifyNew) return;

    if (resolvedAlerts.isNotEmpty && _notificationChannels.isNotEmpty) {
      final report = await _notifications.dispatchRecoveries(
        channels: _notificationChannels,
        resolvedAlerts: resolvedAlerts,
      );
      if (report.recoveredCount > 0) {
        _log(
          'Notificaciones',
          'Enviado(s) ${report.recoveredCount} aviso(s) de recuperación [OK / RECUPERADO]',
          severity: 'success',
        );
      }
      for (final err in report.errors) {
        _log('Notificaciones', err, severity: 'warning');
      }
    }

    if (alerts.isNotEmpty && _notificationChannels.isNotEmpty) {
      final report = await _notifications.dispatchAlerts(
        channels: _notificationChannels,
        alerts: alerts,
      );
      if (report.sentCount > 0) {
        _log(
          'Notificaciones',
          'Enviada(s) ${report.sentCount} alerta(s) a canales externos',
          severity: 'info',
        );
      }
      for (final err in report.errors) {
        _log('Notificaciones', err, severity: 'warning');
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Bucle de inspección SSH y persistencia de historial
  // ---------------------------------------------------------------------------

  Future<void> _handleHostKeyObserved(
    String serverId,
    String fingerprint,
    String keyType,
  ) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx < 0) return;
    final current = _servers[idx];
    if (current.sshHostKeyFingerprint == fingerprint) return;
    _servers[idx] = current.copyWith(
      sshHostKeyFingerprint: fingerprint,
      sshHostKeyType: keyType,
      sshHostKeySeenAt: _clock().toUtc(),
    );
    await _persist();
    _log(
      current.name,
      'Huella SSH registrada (TOFU): $fingerprint ($keyType)',
      severity: 'info',
    );
  }

  void _handleHostKeyMismatch(HostKeyMismatchException mismatch) {
    final st = runtimeFor(mismatch.serverId);
    _runtime[mismatch.serverId] = st.copyWith(
      isOnline: false,
      isRefreshing: false,
      lastRefreshedAt: _clock().toUtc(),
      lastError: mismatch.toString(),
      hostKeyMismatch: mismatch,
    );
    _log(
      findServer(mismatch.serverId)?.name ?? mismatch.host,
      mismatch.toString(),
      severity: 'critical',
    );
    _emitStateUpdated(reason: 'host_key_mismatch');
  }

  Future<void> refreshAllServers({bool includeModules = true}) async {
    if (_isRefreshingAll) return;
    _isRefreshingAll = true;
    _emitStateUpdated(reason: 'refresh_started');
    try {
      final active = _servers.where((s) => !s.monitoringPaused).toList();
      const batchSize = 4;
      for (int i = 0; i < active.length; i += batchSize) {
        final end = math.min(i + batchSize, active.length);
        final chunk = active.sublist(i, end);
        await Future.wait(
          chunk.map(
            (s) => refreshServer(
              s.id,
              includeModules: includeModules,
              emitAfter: false,
              notifyAfter: false,
            ),
          ),
        );
      }

      await _recordGlobalHistorySample();
      await _processAlertNotifications(notifyNew: true);
    } finally {
      _isRefreshingAll = false;
      _emitStateUpdated(reason: 'refresh_completed');
    }
  }

  Future<void> refreshServer(
    String serverId, {
    bool includeModules = true,
    bool emitAfter = true,
    bool notifyAfter = true,
  }) async {
    final server = findServer(serverId);
    if (server == null || server.monitoringPaused) return;

    final prev = runtimeFor(serverId);
    _runtime[serverId] = prev.copyWith(isRefreshing: true);

    if (_refreshingServers.contains(serverId)) return;
    _refreshingServers.add(serverId);
    final policy = effectivePolicyFor(server);
    ServerMetrics? collectedMetrics;
    try {
      try {
        final metrics = await _inspector.collectMetrics(
          server,
          watchedProcesses: policy.activeProcesses,
        );
        collectedMetrics = metrics;

        // Actualizar ventana deslizante de CPU (60 min)
        final now = _clock();
        final cutoff = now.subtract(const Duration(minutes: 65));
        final updatedCpuHistory = [
          ...prev.cpuHistory.where((c) => !c.timestamp.isBefore(cutoff)),
          CpuSample(timestamp: now, cpuPercent: metrics.cpuUsagePercent),
        ];

        List<SystemdService> services = prev.services;
        try {
          services = await _inspector.listServices(server);
        } catch (_) {}

        final moduleResults =
            Map<String, ModuleInspectionResult>.from(prev.moduleResults);
        final inspectors = moduleRegistry.inspectorsForServer(
          server,
          template: templateForServer(server),
        );
        final activeModuleIds = inspectors.map((e) => e.id).toSet();
        // Purgar resultados y alertas de módulos deshabilitados en este servidor
        moduleResults.removeWhere((id, _) => !activeModuleIds.contains(id));

        if (includeModules && inspectors.isNotEmpty) {
          // Concurrencia acotada (máx. 4) para no saturar `MaxSessions` SSH.
          const maxBatch = 4;
          for (var i = 0; i < inspectors.length; i += maxBatch) {
            final batch = inspectors.sublist(
              i,
              (i + maxBatch) > inspectors.length
                  ? inspectors.length
                  : i + maxBatch,
            );
            final results = await Future.wait(
              batch.map((insp) async {
                try {
                  return await insp.inspect(server, _ssh);
                } catch (e) {
                  final existing = prev.moduleResults[insp.id];
                  if (existing != null && existing.detected) {
                    // Conservar último resultado válido ante fallo transitorio
                    // para evitar parpadeo de módulos y falsos [OK / RECUPERADO].
                    return existing;
                  }
                  return ModuleInspectionResult(
                    moduleId: insp.id,
                    detected: false,
                    collectedAt: _clock(),
                    health: ModuleHealth.unknown,
                    summary: 'Error: $e',
                  );
                }
              }),
            );
            for (final r in results) {
              moduleResults[r.moduleId] = r;
            }
          }
        }

        _runtime[serverId] = HeadlessServerRuntime(
          isOnline: true,
          isRefreshing: false,
          lastRefreshedAt: _clock().toUtc(),
          metrics: metrics,
          services: services,
          moduleResults: moduleResults,
          cpuHistory: updatedCpuHistory,
          healthCheckResults: prev.healthCheckResults,
        );
      } on HostKeyMismatchException catch (mm) {
        _runtime[serverId] = prev.copyWith(
          isOnline: false,
          isRefreshing: false,
          lastRefreshedAt: _clock().toUtc(),
          lastError: mm.toString(),
          hostKeyMismatch: mm,
        );
      } catch (e) {
        _runtime[serverId] = prev.copyWith(
          isOnline: false,
          isRefreshing: false,
          lastRefreshedAt: _clock().toUtc(),
          lastError: e.toString(),
        );
      }

      // Ejecutar healthchecks HTTP/TCP independientemente de SSH:
      // si cae sshd/puerto 22, seguimos detectando caídas HTTP/TLS reales.
      final hcRules = effectiveHealthChecksFor(server);
      if (hcRules.isNotEmpty) {
        try {
          final hcResults = await _healthChecks.runAll(
            server,
            hcRules,
            templateRuleIds: policy.templateHealthCheckIds,
          );
          _runtime[serverId] =
              runtimeFor(serverId).copyWith(healthCheckResults: hcResults);
        } catch (_) {}
      } else {
        _runtime[serverId] =
            runtimeFor(serverId).copyWith(healthCheckResults: const []);
      }

      _recordFlappingCycleForServer(server);
      if (collectedMetrics != null) {
        _maybeTriggerScheduledAutoUpdate(server, collectedMetrics);
      }
    } finally {
      _refreshingServers.remove(serverId);
    }

    if (notifyAfter) {
      await _processAlertNotifications(notifyNew: true);
    }
    if (emitAfter) {
      _emitStateUpdated(reason: 'server_refreshed');
    }
  }

  Future<void> _recordGlobalHistorySample() async {
    final summary = buildHealthSummaryJson();
    final entry = TimelineHistoryEntry(
      timestamp: _clock().toUtc(),
      avgCpuPercent: (summary['avgCpuPercent'] as num).toDouble(),
      onlineCount: (summary['onlineCount'] as num).toInt(),
      totalCount: _servers.where((s) => !s.monitoringPaused).length,
      alertsCount: (summary['totalAlerts'] as num).toInt(),
      healthScore: (summary['score'] as num).toInt(),
    );
    await _history.append(entry);
  }

  // ---------------------------------------------------------------------------
  // Operaciones de administración (solo rol `admin`)
  // ---------------------------------------------------------------------------

  Future<ServerProfile> addServer(ServerProfile profile) async {
    final p = profile.id.trim().isEmpty
        ? profile.copyWith(id: generateId('srv'))
        : profile;
    _servers = [..._servers, p];
    await _persist();
    _log(p.name, 'Servidor añadido (${p.host}:${p.port})', severity: 'success');
    _emitStateUpdated(reason: 'server_added');
    return p;
  }

  Future<ServerProfile?> updateServer(
    ServerProfile updated, {
    bool clearSshHostKey = false,
  }) async {
    final idx = _servers.indexWhere((s) => s.id == updated.id);
    if (idx < 0) return null;
    final prev = _servers[idx];
    final endpointChanged =
        prev.host != updated.host || prev.port != updated.port;
    final shouldClearHostKey = clearSshHostKey || endpointChanged;
    // Conservar secretos existentes si el cliente envió campos vacíos sin sobrescribir
    final merged = updated.copyWith(
      password: (updated.password == null || updated.password!.isEmpty)
          ? prev.password
          : updated.password,
      passphrase: (updated.passphrase == null || updated.passphrase!.isEmpty)
          ? prev.passphrase
          : updated.passphrase,
      clearSshHostKey: shouldClearHostKey,
      sshHostKeyFingerprint: shouldClearHostKey
          ? null
          : (updated.sshHostKeyFingerprint ?? prev.sshHostKeyFingerprint),
      sshHostKeyType: shouldClearHostKey
          ? null
          : (updated.sshHostKeyType ?? prev.sshHostKeyType),
      sshHostKeySeenAt: shouldClearHostKey
          ? null
          : (updated.sshHostKeySeenAt ?? prev.sshHostKeySeenAt),
    );
    _servers[idx] = merged;
    _ssh.disconnect(merged.id);
    if (merged.monitoringPaused) {
      _notifications.clearServerTracking(merged.id);
    }
    await _persist();
    _log(merged.name, 'Configuración actualizada', severity: 'info');
    _emitStateUpdated(reason: 'server_updated');
    return merged;
  }

  Future<CommandResult> testServerConnection(ServerProfile draft) async {
    var effective = draft;
    if (draft.id.trim().isNotEmpty) {
      final prev = findServer(draft.id);
      if (prev != null) {
        effective = draft.copyWith(
          password: (draft.password == null || draft.password!.isEmpty) &&
                  draft.authMethod == AuthMethod.password
              ? prev.password
              : draft.password,
          passphrase: (draft.passphrase == null || draft.passphrase!.isEmpty) &&
                  draft.authMethod == AuthMethod.privateKey
              ? prev.passphrase
              : draft.passphrase,
          sshHostKeyFingerprint:
              draft.sshHostKeyFingerprint ?? prev.sshHostKeyFingerprint,
          sshHostKeyType: draft.sshHostKeyType ?? prev.sshHostKeyType,
          sshHostKeySeenAt: draft.sshHostKeySeenAt ?? prev.sshHostKeySeenAt,
        );
      }
    }
    return _ssh.testConnection(effective);
  }

  Future<List<String>> discoverServerSshKeys() async {
    final info = await ensureAndGetServerSshInfo();
    return (info['keys'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
  }

  /// Garantiza que `cucusys-server` disponga de un par de claves SSH propio
  /// (por defecto Ed25519 sin passphrase en `<HOME>/.ssh/id_ed25519`) y devuelve
  /// la clave pública y el comando idempotente para autorizarla en servidores destino.
  Future<Map<String, dynamic>> ensureAndGetServerSshInfo({
    bool createIfMissing = true,
  }) async {
    final home = Platform.environment['HOME'];
    final useHome = home != null &&
        home.isNotEmpty &&
        p.canonicalize(home) == p.canonicalize(dataDirectory);
    final sshDir = Directory(p.join(useHome ? home : dataDirectory, '.ssh'));

    if (!await sshDir.exists()) {
      await sshDir.create(recursive: true);
      if (Platform.isLinux || Platform.isMacOS) {
        try {
          await Process.run('chmod', ['700', sshDir.path]);
        } catch (_) {}
      }
    }

    Future<List<String>> listPrivKeys() async {
      const ignored = {
        'config',
        'known_hosts',
        'known_hosts.old',
        'authorized_keys',
        'authorized_keys2',
      };
      final out = <String>[];
      if (!await sshDir.exists()) return out;
      await for (final entity in sshDir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (ignored.contains(name) || name.endsWith('.pub')) continue;
        try {
          final bytes = await entity.openRead(0, 128).expand((c) => c).toList();
          final head = String.fromCharCodes(bytes);
          if (head.contains('PRIVATE KEY')) {
            out.add(entity.path);
          }
        } catch (_) {}
      }
      out.sort();
      return out;
    }

    var keys = await listPrivKeys();
    final defaultPriv = p.join(sshDir.path, 'id_ed25519');

    if (keys.isEmpty && createIfMissing && (Platform.isLinux || Platform.isMacOS)) {
      try {
        final comment = 'cucusys-server@${Platform.localHostname}';
        final res = await Process.run('ssh-keygen', [
          '-t',
          'ed25519',
          '-N',
          '',
          '-C',
          comment,
          '-f',
          defaultPriv,
        ]);
        if (res.exitCode == 0) {
          try {
            await Process.run('chmod', ['600', defaultPriv]);
            await Process.run('chmod', ['644', '$defaultPriv.pub']);
          } catch (_) {}
          keys = await listPrivKeys();
          _log(
            'cucusys-server',
            'Clave SSH Ed25519 generada automáticamente en $defaultPriv',
            severity: 'success',
          );
        }
      } catch (_) {}
    }

    String selectedPriv = '';
    if (keys.contains(defaultPriv)) {
      selectedPriv = defaultPriv;
    } else if (keys.isNotEmpty) {
      selectedPriv = keys.first;
    }

    String publicKey = '';
    if (selectedPriv.isNotEmpty) {
      final pubFile = File('$selectedPriv.pub');
      if (await pubFile.exists()) {
        publicKey = (await pubFile.readAsString()).trim();
      } else {
        try {
          final res = await Process.run(
            'ssh-keygen',
            ['-y', '-P', '', '-f', selectedPriv],
          );
          if (res.exitCode == 0) {
            publicKey = (res.stdout as String).trim();
          }
        } catch (_) {}
      }
    }

    final safePub = publicKey.replaceAll("'", '');
    final authorizeCommand = safePub.isEmpty
        ? ''
        : "mkdir -p ~/.ssh && chmod 700 ~/.ssh && grep -qxF '$safePub' ~/.ssh/authorized_keys 2>/dev/null || echo '$safePub' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys";

    return {
      'keys': keys,
      'keyPath': selectedPriv,
      'publicKey': publicKey,
      'authorizeCommand': authorizeCommand,
    };
  }

  Future<bool> deleteServer(String serverId) async {
    final target = findServer(serverId);
    if (target == null) return false;
    _servers = _servers.where((s) => s.id != serverId).toList();
    _runtime.remove(serverId);
    _mutedAlerts = _mutedAlerts.where((m) => m.serverId != serverId).toList();
    _alertConsecutiveHits.removeWhere((k, _) => k.startsWith('$serverId::'));
    _knownAlertsById.removeWhere((k, _) => k.startsWith('$serverId::'));
    _lastAutoUpdateByServer.remove(serverId);
    _notifications.clearServerTracking(serverId);
    _ssh.disconnect(serverId);
    await _persist();
    _log(target.name, 'Servidor eliminado', severity: 'warning');
    _emitStateUpdated(reason: 'server_deleted');
    return true;
  }

  Future<ServerProfile?> setServerMonitoringPaused(
    String serverId,
    bool paused,
  ) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx < 0) return null;
    final updated = _servers[idx].copyWith(monitoringPaused: paused);
    _servers[idx] = updated;
    if (paused) {
      _notifications.clearServerTracking(serverId);
      _alertConsecutiveHits.removeWhere((k, _) => k.startsWith('$serverId::'));
    }
    await _persist();
    _log(
      updated.name,
      paused ? 'Monitorización pausada' : 'Monitorización reanudada',
    );
    _emitStateUpdated(reason: 'server_paused_changed');
    return updated;
  }

  Future<bool> acceptNewHostKey(String serverId) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx < 0) return false;
    final mm = runtimeFor(serverId).hostKeyMismatch;
    if (mm == null) return false;
    _servers[idx] = _servers[idx].copyWith(
      sshHostKeyFingerprint: mm.actualFingerprint,
      sshHostKeyType: mm.keyType,
      sshHostKeySeenAt: _clock().toUtc(),
    );
    _runtime[serverId] = runtimeFor(serverId).copyWith(
      clearHostKeyMismatch: true,
      clearError: true,
    );
    _ssh.disconnect(serverId);
    await _persist();
    _log(
      _servers[idx].name,
      'Nueva huella SSH aceptada manualmente (${mm.actualFingerprint})',
      severity: 'warning',
    );
    _emitStateUpdated(reason: 'host_key_accepted');
    return true;
  }

  Future<CommandResult> controlService(
    String serverId,
    String unit,
    String action,
  ) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final res = await _inspector.controlService(server, unit, action);
    _log(
      server.name,
      'Servicio $unit -> $action (${res.isSuccess ? 'OK' : 'Error ${res.exitCode}'})',
      severity: res.isSuccess ? 'success' : 'critical',
    );
    _emitStateUpdated(reason: 'service_controlled');
    return res;
  }

  Future<String> fetchServiceLogs(
    String serverId,
    String unit, {
    int lines = 120,
  }) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    return _inspector.fetchServiceLogs(server, unit, lines: lines);
  }

  Future<CommandResult> runCommand(
    String serverId,
    String command, {
    bool withSudo = false,
  }) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final res = await _ssh.runCommand(
      server,
      command,
      withSudo: withSudo,
      timeout: const Duration(seconds: 55),
    );
    _log(
      server.name,
      'Comando ejecutado (exit ${res.exitCode})',
      severity: res.isSuccess ? 'info' : 'warning',
    );
    return res;
  }

  Stream<String> streamRemoteCommand(
    String serverId,
    String command, {
    bool withSudo = true,
  }) {
    final server = findServer(serverId);
    if (server == null) {
      return Stream<String>.error(StateError('Servidor no encontrado'));
    }
    return _ssh.streamCommand(server, command, withSudo: withSudo);
  }

  Future<CommandResult> applySystemUpdates(String serverId) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final buf = StringBuffer();
    await for (final chunk in _inspector.streamSystemUpgrade(server)) {
      buf.write(chunk);
    }
    final out = buf.toString();
    final exitMatch = RegExp(r'CUCUSYS_UPGRADE_EXIT:(\d+)').firstMatch(out);
    final exitCode =
        exitMatch != null ? (int.tryParse(exitMatch.group(1)!) ?? 0) : 0;
    final ok = exitCode == 0;
    _log(
      server.name,
      ok
          ? 'Actualizaciones del sistema aplicadas'
          : 'Error aplicando actualizaciones (código $exitCode)',
      severity: ok ? 'success' : 'critical',
    );
    await refreshServer(serverId, includeModules: false);
    return CommandResult(
      stdout: out,
      stderr: ok ? '' : 'Código de salida $exitCode',
      exitCode: exitCode,
      latencyMs: 0,
    );
  }

  void _maybeTriggerScheduledAutoUpdate(
    ServerProfile server,
    ServerMetrics metrics,
  ) {
    if (_disposed || _autoUpdatingServers.contains(server.id)) return;
    final nowLocal = _clock().toLocal();
    final shouldRun = ServerProfile.shouldTriggerAutoUpdate(
      server: server,
      updatesAvailable: metrics.updatesAvailable,
      daysSinceLastUpdate: metrics.daysSinceLastUpdate,
      updatesWarningThreshold: _settings.updatesWarningThreshold,
      updatesMaxDaysWithoutUpdate: _settings.updatesMaxDaysWithoutUpdate,
      nowLocal: nowLocal,
      lastAutoUpdateAt: _lastAutoUpdateByServer[server.id],
    );
    if (!shouldRun) return;
    _autoUpdatingServers.add(server.id);
    _lastAutoUpdateByServer[server.id] = nowLocal;
    unawaited(_runScheduledAutoUpdate(server, metrics.updatesAvailable ?? 0));
  }

  Future<void> _runScheduledAutoUpdate(
    ServerProfile server,
    int pendingCount,
  ) async {
    _log(
      server.name,
      'Auto-actualización programada iniciada ($pendingCount disponibles · ventana ${server.autoUpdateWindowLabel})',
      severity: 'info',
    );
    try {
      await applySystemUpdates(server.id);
    } catch (e) {
      _log(
        server.name,
        'Error en auto-actualización programada: $e',
        severity: 'critical',
      );
    } finally {
      _autoUpdatingServers.remove(server.id);
    }
  }

  Future<List<SftpEntry>> listDirectory(String serverId, String path) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    return _ssh.listDirectory(server, path);
  }

  Future<String> readRemoteTextFile(String serverId, String path) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    return _ssh.readRemoteTextFile(server, path);
  }

  Future<CommandResult> banFail2BanIp(
    String serverId,
    String jail,
    String ip,
  ) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final res = await _ssh.runCommand(
      server,
      Fail2BanInstallerScript.buildSafeBanCommand(jail, ip),
      withSudo: true,
    );
    _log(
      server.name,
      res.isSuccess
          ? 'IP $ip bloqueada en Fail2Ban [$jail]'
          : 'Error bloqueando $ip: ${res.stderr.trim()}',
      severity: res.isSuccess ? 'success' : 'critical',
    );
    if (res.isSuccess) {
      unawaited(refreshServer(serverId, includeModules: true));
    }
    return res;
  }

  Future<CommandResult> unbanFail2BanIp(
    String serverId,
    String ip, {
    String? jail,
  }) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final cmd = Fail2BanInstallerScript.buildUnbanIpCommand(ip, jail: jail);
    final res = await _ssh.runCommand(server, cmd, withSudo: true);
    final scope = (jail == null || jail.trim().isEmpty || jail == 'all')
        ? 'todas las jails'
        : '[$jail]';
    _log(
      server.name,
      res.isSuccess
          ? 'IP $ip desbloqueada en Fail2Ban ($scope)'
          : 'Error desbloqueando $ip: ${res.stderr.trim()}',
      severity: res.isSuccess ? 'success' : 'warning',
    );
    if (res.isSuccess) {
      unawaited(refreshServer(serverId, includeModules: true));
    }
    return res;
  }

  Future<CommandResult> unbanAllFail2BanIps(
    String serverId, {
    String? jail,
  }) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final cmd = Fail2BanInstallerScript.buildUnbanAllCommand(jail: jail);
    final res = await _ssh.runCommand(server, cmd, withSudo: true);
    final scope = (jail == null || jail.trim().isEmpty || jail == 'all')
        ? 'todas las jails'
        : '[$jail]';
    _log(
      server.name,
      res.isSuccess
          ? 'Todas las IPs desbloqueadas en Fail2Ban ($scope)'
          : 'Error desbloqueando todas las IPs: ${res.stderr.trim()}',
      severity: res.isSuccess ? 'success' : 'warning',
    );
    if (res.isSuccess) {
      unawaited(refreshServer(serverId, includeModules: true));
    }
    return res;
  }

  Future<CommandResult> installFail2Ban(
    String serverId, {
    String extraIgnoreIps = '',
  }) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    _log(
      server.name,
      'Instalando y configurando Fail2Ban automáticamente…',
      severity: 'info',
    );
    final script = Fail2BanInstallerScript.buildInstallScript(
      extraIgnoreIps: extraIgnoreIps,
    );
    final res = await _ssh.runCommand(
      server,
      script,
      withSudo: true,
      timeout: const Duration(minutes: 3),
    );
    _log(
      server.name,
      res.isSuccess
          ? 'Fail2Ban instalado y activado correctamente'
          : 'Error instalando Fail2Ban: ${res.stderr.trim().isNotEmpty ? res.stderr.trim() : 'exitCode ${res.exitCode}'}',
      severity: res.isSuccess ? 'success' : 'critical',
    );
    if (res.isSuccess) {
      await refreshServer(serverId, includeModules: true);
    }
    return res;
  }

  Future<Map<String, dynamic>> readFail2BanJailConfig(
    String serverId,
    String jail,
  ) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final res = await _ssh.runCommand(
      server,
      Fail2BanInstallerScript.buildReadJailConfigScript(jail),
      withSudo: true,
    );
    return Fail2BanInstallerScript.parseReadJailConfig(
      res.stdout,
      fallbackJail: jail,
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
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    final script = Fail2BanInstallerScript.buildUpdateJailConfigScript(
      jail: jail,
      maxretry: maxretry,
      findtime: findtime,
      bantime: bantime,
      ignoreip: ignoreip,
    );
    final res = await _ssh.runCommand(
      server,
      script,
      withSudo: true,
      timeout: const Duration(seconds: 45),
    );
    _log(
      server.name,
      res.isSuccess
          ? 'Fail2Ban [$jail] actualizado (maxretry=$maxretry, findtime=$findtime, bantime=$bantime)'
          : 'Error actualizando Fail2Ban [$jail]: ${res.stderr.trim()}',
      severity: res.isSuccess ? 'success' : 'critical',
    );
    if (res.isSuccess) {
      await refreshServer(serverId, includeModules: true);
    }
    return res;
  }

  Future<CommandResult> installUnattendedUpgrades(String serverId) async {
    final server = findServer(serverId);
    if (server == null) throw StateError('Servidor no encontrado');
    _log(
      server.name,
      'Instalando y activando actualizaciones automáticas de seguridad…',
      severity: 'info',
    );
    final res = await _ssh.runCommand(
      server,
      UnattendedUpgradesInstallerScript.buildInstallScript(),
      withSudo: true,
      timeout: const Duration(minutes: 3),
    );
    _log(
      server.name,
      res.isSuccess
          ? 'Unattended-upgrades instalado y activado correctamente'
          : 'Error activando unattended-upgrades: ${res.stderr.trim().isNotEmpty ? res.stderr.trim() : 'exitCode ${res.exitCode}'}',
      severity: res.isSuccess ? 'success' : 'critical',
    );
    if (res.isSuccess) {
      await refreshServer(serverId, includeModules: true);
    }
    return res;
  }

  Future<MutedAlertRule> acknowledgeAlert({
    required String serverId,
    required String alertKey,
    String alertTitle = '',
    Duration? snoozeDuration,
    String note = '',
  }) async {
    final server = findServer(serverId);
    final serverName = server?.name ?? serverId;
    _mutedAlerts = _mutedAlerts
        .where(
          (r) =>
              !(r.serverId == serverId && r.alertKey == alertKey) &&
              !r.isExpired,
        )
        .toList();

    final rule = MutedAlertRule(
      id: generateId('mute'),
      serverId: serverId,
      serverName: serverName,
      alertKey: alertKey,
      alertTitle: alertTitle.isEmpty ? alertKey : alertTitle,
      createdAt: _clock().toUtc(),
      expiresAt: snoozeDuration != null
          ? _clock().toUtc().add(snoozeDuration)
          : null,
      note: note.trim(),
    );
    _mutedAlerts = [..._mutedAlerts, rule];
    _notifications.clearAlertTracking(serverId, alertKey);
    await _persist();
    _log(serverName, 'Alerta reconocida: ${rule.alertTitle}');
    _emitStateUpdated(reason: 'alert_acknowledged');
    return rule;
  }

  Future<bool> unmuteAlertRule(String ruleId) async {
    final before = _mutedAlerts.length;
    _mutedAlerts = _mutedAlerts.where((r) => r.id != ruleId).toList();
    if (_mutedAlerts.length == before) return false;
    await _persist();
    _emitStateUpdated(reason: 'alert_unmuted');
    return true;
  }

  Future<AppSettings> updateSettings(AppSettings next) async {
    _settings = next;
    _restartAutoRefreshTimer();
    await _persist();
    _log('Ajustes', 'Configuración global actualizada');
    _emitStateUpdated(reason: 'settings_updated');
    return _settings;
  }

  Future<MonitoringTemplate> upsertTemplate(MonitoringTemplate tpl) async {
    final idx = _templates.indexWhere((t) => t.id == tpl.id);
    if (idx >= 0) {
      _templates[idx] = tpl;
    } else {
      _templates = [..._templates, tpl];
    }
    await _persist();
    _emitStateUpdated(reason: 'template_saved');
    return tpl;
  }

  Future<bool> deleteTemplate(String templateId) async {
    final before = _templates.length;
    _templates = _templates.where((t) => t.id != templateId).toList();
    if (_templates.length == before) return false;
    await _persist();
    _emitStateUpdated(reason: 'template_deleted');
    return true;
  }

  Future<NotificationChannelConfig> upsertNotificationChannel(
    NotificationChannelConfig channel,
  ) async {
    final idx = _notificationChannels.indexWhere((c) => c.id == channel.id);
    NotificationChannelConfig effective = channel;
    if (idx >= 0) {
      final prev = _notificationChannels[idx];
      effective = channel.copyWith(
        telegramBotToken: (channel.telegramBotToken?.trim().isNotEmpty == true)
            ? channel.telegramBotToken
            : prev.telegramBotToken,
        ntfyAuthToken: (channel.ntfyAuthToken?.trim().isNotEmpty == true)
            ? channel.ntfyAuthToken
            : prev.ntfyAuthToken,
        webhookAuthHeader:
            (channel.webhookAuthHeader?.trim().isNotEmpty == true)
                ? channel.webhookAuthHeader
                : prev.webhookAuthHeader,
        smtpPassword: (channel.smtpPassword?.isNotEmpty == true)
            ? channel.smtpPassword
            : prev.smtpPassword,
      );
      _notificationChannels[idx] = effective;
    } else {
      _notificationChannels = [..._notificationChannels, effective];
    }
    await _persist();
    _emitStateUpdated(reason: 'channel_saved');
    return effective;
  }

  Future<bool> deleteNotificationChannel(String channelId) async {
    final before = _notificationChannels.length;
    _notificationChannels =
        _notificationChannels.where((c) => c.id != channelId).toList();
    if (_notificationChannels.length == before) return false;
    await _persist();
    _emitStateUpdated(reason: 'channel_deleted');
    return true;
  }

  Future<void> testNotificationChannel(
    NotificationChannelConfig channel,
  ) async {
    final existing =
        _notificationChannels.where((c) => c.id == channel.id).firstOrNull;
    final effective = existing == null
        ? channel
        : channel.copyWith(
            telegramBotToken:
                (channel.telegramBotToken?.trim().isNotEmpty == true)
                    ? channel.telegramBotToken
                    : existing.telegramBotToken,
            ntfyAuthToken: (channel.ntfyAuthToken?.trim().isNotEmpty == true)
                ? channel.ntfyAuthToken
                : existing.ntfyAuthToken,
            webhookAuthHeader:
                (channel.webhookAuthHeader?.trim().isNotEmpty == true)
                    ? channel.webhookAuthHeader
                    : existing.webhookAuthHeader,
            smtpPassword: (channel.smtpPassword?.isNotEmpty == true)
                ? channel.smtpPassword
                : existing.smtpPassword,
          );
    final sample = SystemAlert(
      key: 'test:notification',
      server: const ServerProfile(
        id: 'cucusys-server',
        name: 'cucusys-server',
        host: '127.0.0.1',
      ),
      title: 'Mensaje de prueba enviado desde cucusys-server',
      category: 'Prueba',
      isCritical: true,
    );
    await _notifications.sendTestNotification(effective, sample);
  }

  // ---------------------------------------------------------------------------
  // Snapshot completo serializable (con redacción estricta para rol `monitor`)
  // ---------------------------------------------------------------------------

  Map<String, dynamic> buildStateSnapshot({
    required RemoteServerRole role,
    int historyHours = 24,
    bool redactSecrets = false,
  }) {
    final includeSecrets = role == RemoteServerRole.admin && !redactSecrets;
    final now = _clock().toUtc();
    return {
      'serverInfo': {
        'app': 'cucusys-server',
        'version': appVersion,
        'role': role.wireValue,
        'startedAt': startedAt.toIso8601String(),
        'uptimeSeconds': now.difference(startedAt).inSeconds,
        'isRefreshingAll': _isRefreshingAll,
      },
      'healthSummary': buildHealthSummaryJson(),
      'servers':
          _servers.map((s) => s.toJson(includeSecrets: includeSecrets)).toList(),
      'runtime': {
        for (final s in _servers)
          s.id: runtimeFor(s.id).toJson(moduleRegistry),
      },
      'alerts': activeAlerts.map((a) => a.toJson()).toList(),
      'mutedAlerts': mutedAlerts.map((m) => m.toJson()).toList(),
      'settings': _settings.toJson(),
      'templates': _templates.map((t) => t.toJson()).toList(),
      'notificationChannels': _notificationChannels
          .map((c) => c.toJson(includeSecrets: includeSecrets))
          .toList(),
      'activityLog': _activityLog.take(60).map((e) => e.toJson()).toList(),
      'history': _history
          .query(window: Duration(hours: historyHours))
          .map((e) => e.toJson())
          .toList(),
    };
  }
}
