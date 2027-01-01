import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/modules/security_audit_inspectors.dart';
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
import '../modules/builtins/letsencrypt_module.dart';
import '../modules/cucusys_module.dart';
import '../modules/module_registry.dart';
import '../services/desktop_integration_service.dart';
import '../services/health_check_service.dart';
import '../services/linux_inspector_service.dart';
import '../services/notification_dispatcher_service.dart';
import '../services/remote_server_client.dart';
import '../services/remote_server_probe_service.dart';
import '../services/ssh_executor.dart';
import '../services/vault_storage_service.dart';
import '../utils/formatters.dart';

enum RemoteConnectionState {
  disconnected('Desconectado'),
  connecting('Conectando…'),
  connected('Conectado'),
  reconnecting('Reconectando…'),
  error('Error de conexión');

  const RemoteConnectionState(this.label);
  final String label;
}

enum WorkspaceView {
  topology,
  dashboard,
  modules,
  settings,
}

enum ActivitySeverity { info, success, warning, critical }

class ActivityEvent {
  const ActivityEvent({
    required this.timestamp,
    required this.source,
    required this.message,
    this.severity = ActivitySeverity.info,
  });

  final DateTime timestamp;
  final String source;
  final String message;
  final ActivitySeverity severity;
}

class TimelinePoint {
  const TimelinePoint({
    required this.timestamp,
    required this.avgCpuPercent,
    required this.onlineCount,
    required this.totalCount,
    required this.alertCount,
  });

  final DateTime timestamp;
  final double avgCpuPercent;
  final int onlineCount;
  final int totalCount;
  final int alertCount;
}

class HealthFactor {
  const HealthFactor({
    required this.label,
    required this.penalty,
    required this.isCritical,
  });

  final String label;
  final int penalty;
  final bool isCritical;
}

class InfrastructureHealthSummary {
  const InfrastructureHealthSummary({
    required this.score,
    required this.label,
    required this.factors,
    required this.onlineCount,
    required this.offlineCount,
    this.pausedCount = 0,
    required this.totalAlerts,
    required this.mutedAlertsCount,
    required this.detectedModulesCount,
    required this.avgCpuPercent,
  });

  final int score;
  final String label;
  final List<HealthFactor> factors;
  final int onlineCount;
  final int offlineCount;
  final int pausedCount;
  final int totalAlerts;
  final int mutedAlertsCount;
  final int detectedModulesCount;
  final double avgCpuPercent;
}

class ServerRuntimeState {
  const ServerRuntimeState({
    this.isRefreshing = false,
    this.isOnline,
    this.lastError,
    this.metrics,
    this.cpuHistory = const [],
    this.services = const [],
    this.servicesLoading = false,
    this.servicesError,
    this.moduleResults = const {},
    this.modulesLoading = false,
    this.healthCheckResults = const [],
    this.healthChecksLoading = false,
    this.hostKeyMismatch,
  });

  final bool isRefreshing;
  final bool? isOnline;
  final String? lastError;
  final ServerMetrics? metrics;
  final List<CpuSample> cpuHistory;
  final List<SystemdService> services;
  final bool servicesLoading;
  final String? servicesError;
  final Map<String, ModuleInspectionResult> moduleResults;
  final bool modulesLoading;
  final List<HealthCheckResult> healthCheckResults;
  final bool healthChecksLoading;
  final HostKeyMismatchException? hostKeyMismatch;

  List<ModuleInspectionResult> get detectedModules =>
      moduleResults.values.where((r) => r.detected).toList();

  ServerRuntimeState copyWith({
    bool? isRefreshing,
    bool? isOnline,
    String? lastError,
    bool clearLastError = false,
    ServerMetrics? metrics,
    List<CpuSample>? cpuHistory,
    List<SystemdService>? services,
    bool? servicesLoading,
    String? servicesError,
    bool clearServicesError = false,
    Map<String, ModuleInspectionResult>? moduleResults,
    bool? modulesLoading,
    List<HealthCheckResult>? healthCheckResults,
    bool? healthChecksLoading,
    HostKeyMismatchException? hostKeyMismatch,
    bool clearHostKeyMismatch = false,
  }) {
    return ServerRuntimeState(
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isOnline: isOnline ?? this.isOnline,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      metrics: metrics ?? this.metrics,
      cpuHistory: cpuHistory ?? this.cpuHistory,
      services: services ?? this.services,
      servicesLoading: servicesLoading ?? this.servicesLoading,
      servicesError:
          clearServicesError ? null : (servicesError ?? this.servicesError),
      moduleResults: moduleResults ?? this.moduleResults,
      modulesLoading: modulesLoading ?? this.modulesLoading,
      healthCheckResults: healthCheckResults ?? this.healthCheckResults,
      healthChecksLoading: healthChecksLoading ?? this.healthChecksLoading,
      hostKeyMismatch: clearHostKeyMismatch
          ? null
          : (hostKeyMismatch ?? this.hostKeyMismatch),
    );
  }
}

class CucuSysController extends ChangeNotifier {
  CucuSysController({
    VaultStorageService? vault,
    SshExecutor? ssh,
    LinuxInspectorService? inspector,
    ModuleRegistry? moduleRegistry,
    DesktopIntegrationService? desktop,
    HealthCheckService? healthChecks,
    NotificationDispatcherService? notifications,
    RemoteServerProbeService? remoteProbe,
    DateTime Function()? clock,
  })  : _vault = vault ?? VaultStorageService(),
        _ssh = ssh ?? SshExecutor(),
        moduleRegistry = moduleRegistry ?? ModuleRegistry(),
        _desktop = desktop ?? DesktopIntegrationService(),
        _healthChecks = healthChecks ?? HealthCheckService(),
        _notifications = notifications ?? NotificationDispatcherService(),
        _remoteProbe = remoteProbe ?? const RemoteServerProbeService(),
        _clock = clock ?? DateTime.now {
    _inspector = inspector ?? LinuxInspectorService(_ssh);
    _ssh.onHostKeyObserved = _handleHostKeyObserved;
    _ssh.onHostKeyMismatch = _handleHostKeyMismatch;
  }

  final VaultStorageService _vault;
  final SshExecutor _ssh;
  final ModuleRegistry moduleRegistry;
  final DesktopIntegrationService _desktop;
  final HealthCheckService _healthChecks;
  final NotificationDispatcherService _notifications;
  final RemoteServerProbeService _remoteProbe;
  final DateTime Function() _clock;
  late final LinuxInspectorService _inspector;

  bool _isInitializing = true;
  bool _isLocked = false;
  bool _hasMasterPassword = false;
  bool _disposed = false;
  String? _activeMasterPassword;
  String? _unlockError;

  List<ServerProfile> _servers = [];
  AppSettings _settings = const AppSettings();
  AppModeConfig _modeConfig = const AppModeConfig();
  bool _modeSelectionDismissedForSession = false;
  bool _forceShowModeSelector = false;
  List<MutedAlertRule> _mutedAlerts = [];
  List<MonitoringTemplate> _templates = [];
  List<NotificationChannelConfig> _notificationChannels = [];

  // Respaldo de la bóveda local para no sobrescribirla al conectar en Modo Monitor
  List<ServerProfile> _localServers = [];
  AppSettings _localSettings = const AppSettings();
  List<MutedAlertRule> _localMutedAlerts = [];
  List<MonitoringTemplate> _localTemplates = [];
  List<NotificationChannelConfig> _localNotificationChannels = [];

  // Estado de conexión remota (Modo Monitor -> cucusys-server)
  RemoteServerClient? _remoteClient;
  RemoteConnectionState _remoteConnectionState =
      RemoteConnectionState.disconnected;
  String? _remoteError;
  String? _remoteServerVersion;
  RemoteServerRole _remoteRole = RemoteServerRole.unknown;
  List<ServerApiToken> _remoteTokens = [];
  bool _remoteTokensLoading = false;
  Map<String, dynamic>? _remoteWebAccess;
  bool _remoteWebAccessLoading = false;
  Map<String, dynamic>? _remoteSshInfo;
  bool _remoteSshInfoLoading = false;
  Timer? _remoteReconnectTimer;
  Timer? _remoteDebounceTimer;
  int _remoteReconnectAttempt = 0;
  bool _remoteSyncInFlight = false;
  final Map<String, int> _alertConsecutiveHits = {};
  WorkspaceView _activeView = WorkspaceView.topology;
  WorkspaceView _previousNonSettingsView = WorkspaceView.topology;
  int _settingsTabIndex = 0;
  String? _selectedServerId;
  String? _focusedModuleId;
  String? _focusedModuleServerId;
  String? _focusedModuleTarget;
  String _sidebarQuery = '';
  bool _isLive = true;

  final Map<String, ServerRuntimeState> _runtime = {};
  final List<ActivityEvent> _events = [];
  final List<TimelinePoint> _timeline = [];
  final Map<String, SystemAlert> _knownAlertsById = {};
  Timer? _autoRefreshTimer;

  bool get isInitializing => _isInitializing;
  bool get isLocked => _isLocked;
  bool get hasMasterPassword => _hasMasterPassword;
  String? get unlockError => _unlockError;
  List<ServerProfile> get servers => List.unmodifiable(_servers);
  AppSettings get settings => _settings;
  AppModeConfig get modeConfig => _modeConfig;
  AppOperationMode get operationMode => _modeConfig.mode;
  bool get isLocalMode => _modeConfig.mode == AppOperationMode.local;
  bool get isMonitorMode => _modeConfig.mode == AppOperationMode.monitor;
  RemoteConnectionState get remoteConnectionState => _remoteConnectionState;
  String? get remoteError => _remoteError;
  String? get remoteServerVersion => _remoteServerVersion;
  RemoteServerRole get remoteRole => _remoteRole;
  bool get canAdminister =>
      isLocalMode || (isMonitorMode && _remoteRole == RemoteServerRole.admin);
  bool get isReadOnlyMonitor => isMonitorMode && !canAdminister;
  List<ServerApiToken> get remoteTokens => List.unmodifiable(_remoteTokens);
  bool get remoteTokensLoading => _remoteTokensLoading;
  Map<String, dynamic>? get remoteWebAccess => _remoteWebAccess;
  bool get remoteWebAccessLoading => _remoteWebAccessLoading;
  Map<String, dynamic>? get remoteSshInfo => _remoteSshInfo;
  bool get remoteSshInfoLoading => _remoteSshInfoLoading;
  List<RemoteServerProfile> get remoteServerProfiles =>
      List.unmodifiable(_modeConfig.remoteProfiles);
  RemoteServerProfile? get activeRemoteProfile =>
      _modeConfig.activeRemoteProfile;
  bool get needsModeSelection =>
      _forceShowModeSelector ||
      (!_modeSelectionDismissedForSession &&
          (!_modeConfig.configured || !_modeConfig.rememberChoice));
  List<MonitoringTemplate> get templates => List.unmodifiable(_templates);
  List<NotificationChannelConfig> get notificationChannels =>
      List.unmodifiable(_notificationChannels);
  WorkspaceView get activeView => _activeView;
  WorkspaceView get previousNonSettingsView => _previousNonSettingsView;
  int get settingsTabIndex => _settingsTabIndex;
  String? get selectedServerId => _selectedServerId;
  String? get focusedModuleId => _focusedModuleId;
  String? get focusedModuleServerId => _focusedModuleServerId;
  String? get focusedModuleTarget => _focusedModuleTarget;
  String get sidebarQuery => _sidebarQuery;
  bool get isLive => _isLive;
  String get vaultPath => _vault.vaultFile.path;
  List<ActivityEvent> get recentEvents => List.unmodifiable(_events);
  List<TimelinePoint> get timeline => List.unmodifiable(_timeline);

  List<MutedAlertRule> get mutedAlerts =>
      _mutedAlerts.where((r) => !r.isExpired).toList();

  ServerProfile? get selectedServer {
    if (_selectedServerId == null) return null;
    for (final s in _servers) {
      if (s.id == _selectedServerId) return s;
    }
    return null;
  }

  List<ServerProfile> get filteredServers {
    final q = _sidebarQuery.trim().toLowerCase();
    if (q.isEmpty) return _servers;
    return _servers.where((s) {
      return s.name.toLowerCase().contains(q) ||
          s.host.toLowerCase().contains(q) ||
          s.group.toLowerCase().contains(q) ||
          s.tags.any((t) => t.toLowerCase().contains(q));
    }).toList();
  }

  ServerRuntimeState runtimeFor(String serverId) =>
      _runtime[serverId] ?? const ServerRuntimeState();

  MonitoringTemplate? templateById(String? templateId) {
    if (templateId == null || templateId.isEmpty) return null;
    for (final t in _templates) {
      if (t.id == templateId) return t;
    }
    return null;
  }

  /// Resuelve la política efectiva de monitorización para un servidor
  /// aplicando la herencia en 3 niveles: Global -> Plantilla -> Servidor.
  EffectiveMonitoringPolicy effectivePolicyFor(ServerProfile server) {
    return MonitoringPolicyResolver.resolve(
      settings: _settings,
      server: server,
      template: templateById(server.monitoringTemplateId),
    );
  }

  List<CucuSysModule> modulesForServer(ServerProfile server) {
    return moduleRegistry.modulesForServer(
      server,
      template: templateById(server.monitoringTemplateId),
    );
  }

  EvaluatedCpu? evaluatedCpuFor(ServerProfile server) {
    final st = runtimeFor(server.id);
    final m = st.metrics;
    if (m == null) return null;
    return effectivePolicyFor(server).evaluateCpu(m, st.cpuHistory);
  }

  EvaluatedSwap? evaluatedSwapFor(ServerProfile server) {
    final m = runtimeFor(server.id).metrics;
    if (m == null) return null;
    return effectivePolicyFor(server).evaluateSwap(m);
  }

  List<EvaluatedProcess> evaluatedProcessesFor(ServerProfile server) {
    final m = runtimeFor(server.id).metrics;
    final policy = effectivePolicyFor(server);
    return policy.evaluateProcesses(m?.processCounts ?? const {});
  }

  ({
    List<EvaluatedFilesystemGroup> groups,
    List<EvaluatedDisk> disks,
    List<MissingMountEvaluation> missingMounts,
  }) evaluatedFilesystemsFor(ServerProfile server) {
    final m = runtimeFor(server.id).metrics;
    if (m == null) {
      return (
        groups: const <EvaluatedFilesystemGroup>[],
        disks: const <EvaluatedDisk>[],
        missingMounts: const <MissingMountEvaluation>[],
      );
    }
    return effectivePolicyFor(server).evaluateFilesystems(m.disks);
  }

  MaintenanceWindow? activeMaintenanceWindowFor(ServerProfile server) {
    return effectivePolicyFor(server).activeMaintenanceWindowAt(_clock());
  }

  /// Devuelve las webs descubiertas en este servidor combinando Nginx/Apache/Caddy
  /// con los dominios de certificados Let's Encrypt detectados por el módulo SSL.
  List<DiscoveredWebsite> discoveredWebsitesFor(ServerProfile server) {
    final st = runtimeFor(server.id);
    final base = st.metrics?.discoveredWebsites ?? const <DiscoveredWebsite>[];
    final leData = st.moduleResults['letsencrypt']?.data as LetsEncryptData?;
    if (leData == null || leData.certificates.isEmpty) {
      return base;
    }
    final leDomains = <String>[
      for (final cert in leData.certificates) ...cert.domains,
    ];
    return LinuxInspectorService.mergeDiscoveredWebsites(base, leDomains);
  }

  /// Devuelve la lista efectiva de healthchecks (manuales + plantilla + webs autodetectadas).
  List<HealthCheckRule> effectiveHealthChecksFor(ServerProfile server) {
    final policy = effectivePolicyFor(server);
    return policy.effectiveHealthChecksWithDiscovered(
      discoveredWebsitesFor(server),
      serverHost: server.host,
    );
  }

  List<({SystemAlert alert, int hits, int required})>
      pendingFlappingAlertsForServer(ServerProfile server) {
    if (server.monitoringPaused) return const [];
    final policy = effectivePolicyFor(server);
    if (policy.antiFlappingCycles <= 1) return const [];
    if (activeMaintenanceWindowFor(server) != null) return const [];
    final pending = <({SystemAlert alert, int hits, int required})>[];
    for (final a in rawAlertsForServer(server)) {
      if (a.key == 'ssh:host_key_changed') continue;
      if (isAlertMuted(server.id, a.key)) continue;
      final hits = _alertConsecutiveHits['${server.id}::${a.key}'] ?? 0;
      if (hits > 0 && hits < policy.antiFlappingCycles) {
        pending.add((alert: a, hits: hits, required: policy.antiFlappingCycles));
      }
    }
    return pending;
  }

  bool isAlertMuted(String serverId, String alertKey) {
    return _mutedAlerts.any(
      (r) => r.serverId == serverId && r.alertKey == alertKey && !r.isExpired,
    );
  }

  /// Genera todas las alertas detectadas en un servidor (antes de aplicar silencios).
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

      // Sistemas de archivos individuales y conjuntos lógicos (cálculo en bytes exactos)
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

      // CPU (tiempo real o media temporal en ventana deslizante / load5)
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

      // Memoria RAM
      if (m.memUsedPercent >= 95) {
        list.add(
          SystemAlert(
            key: 'mem:critical',
            server: s,
            title: 'RAM al ${m.memUsedPercent.toStringAsFixed(0)}%',
            category: 'Memoria',
            isCritical: true,
          ),
        );
      } else if (m.memUsedPercent >= 88) {
        list.add(
          SystemAlert(
            key: 'mem:warning',
            server: s,
            title: 'RAM al ${m.memUsedPercent.toStringAsFixed(0)}%',
            category: 'Memoria',
            isCritical: false,
          ),
        );
      }

      // SWAP (% y umbral mínimo absoluto opcional en MB)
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

      // Procesos personalizados (min / max instancias)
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

    // Healthchecks activos HTTP/HTTPS y TCP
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

  /// Alertas activas (respetando pausa, ventanas de mantenimiento, anti-flapping y silencios).
  List<SystemAlert> activeAlertsForServer(ServerProfile s) {
    if (s.monitoringPaused) return const [];
    final policy = effectivePolicyFor(s);
    final inMaintenance = policy.activeMaintenanceWindowAt(_clock()) != null;
    final requiredCycles = policy.antiFlappingCycles;

    return rawAlertsForServer(s).where((a) {
      // Las alertas de seguridad TOFU nunca se ocultan por ventana de mantenimiento ni anti-flapping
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

  void _recordFlappingCycleForServer(ServerProfile server) {
    final prefix = '${server.id}::';
    final currentKeys = rawAlertsForServer(server)
        .map((a) => '$prefix${a.key}')
        .toSet();
    _alertConsecutiveHits.removeWhere(
      (k, _) => k.startsWith(prefix) && !currentKeys.contains(k),
    );
    for (final key in currentKeys) {
      _alertConsecutiveHits[key] = (_alertConsecutiveHits[key] ?? 0) + 1;
    }
  }

  @visibleForTesting
  void recordFlappingCycleForTesting(String serverId) {
    final srv = _findServer(serverId);
    if (srv == null) return;
    _recordFlappingCycleForServer(srv);
    _safeNotify();
  }

  /// Alertas activas globales (no silenciadas).
  List<SystemAlert> get activeAlerts => [
        for (final s in _servers) ...activeAlertsForServer(s),
      ];

  /// Estado efectivo de salud de un servidor (respetando alertas reconocidas).
  bool serverHasCritical(String serverId) {
    final s = _findServer(serverId);
    if (s == null) return false;
    return activeAlertsForServer(s).any((a) => a.isCritical);
  }

  bool serverHasWarning(String serverId) {
    final s = _findServer(serverId);
    if (s == null) return false;
    final alerts = activeAlertsForServer(s);
    return alerts.isNotEmpty && !alerts.any((a) => a.isCritical);
  }

  /// Estado de salud de actualizaciones de un servidor (respetando alertas reconocidas).
  ModuleHealth serverUpdatesHealth(String serverId) {
    final s = _findServer(serverId);
    if (s == null) return ModuleHealth.unknown;
    final m = runtimeFor(serverId).metrics;
    if (m == null ||
        (m.updatesAvailable == null &&
            m.lastSystemUpdateAt == null &&
            !m.needsReboot)) {
      return ModuleHealth.unknown;
    }
    final updateAlerts = activeAlertsForServer(s)
        .where((a) => a.key.startsWith('updates:'))
        .toList();
    if (updateAlerts.any((a) => a.isCritical)) return ModuleHealth.critical;
    if (updateAlerts.isNotEmpty) return ModuleHealth.warning;
    return ModuleHealth.healthy;
  }

  /// Salud efectiva de un módulo respetando alertas reconocidas/pospuestas.
  ModuleHealth effectiveModuleHealth(
    String serverId,
    ModuleInspectionResult result,
  ) {
    if (!result.detected) return ModuleHealth.unknown;
    if (result.alerts.isEmpty) return result.health;
    final activeModuleAlerts = result.alerts.where(
      (a) => !isAlertMuted(serverId, 'module:${result.moduleId}:${a.key}'),
    );
    if (activeModuleAlerts.any((a) => a.isCritical)) {
      return ModuleHealth.critical;
    }
    if (activeModuleAlerts.isNotEmpty) {
      return ModuleHealth.warning;
    }
    return ModuleHealth.healthy;
  }

  /// Resumen legible del estado de actualizaciones para tooltips y vistas.
  String serverUpdatesSummary(String serverId) {
    final m = runtimeFor(serverId).metrics;
    if (m == null) return 'Sin comprobar';
    final parts = <String>[];
    if (m.updatesAvailable != null) {
      parts.add(
        m.updatesAvailable == 0
            ? 'Al día (0 pendientes)'
            : '${m.updatesAvailable} pendientes',
      );
    }
    final days = m.daysSinceLastUpdate;
    if (days != null) {
      parts.add(
        days == 0
            ? 'última act.: hoy'
            : (days == 1 ? 'última act.: hace 1 día' : 'última act.: hace ${days}d'),
      );
    }
    if (m.unattendedUpgradesStatus != UnattendedUpgradesStatus.unknown) {
      parts.add('auto-updates: ${m.unattendedUpgradesStatus.label}');
    }
    if (m.needsReboot) {
      final up = m.uptimeDays != null ? ', ${m.uptimeDays}d uptime' : '';
      if (m.hasNewerKernel) {
        parts.add('reinicio pendiente (kernel ${m.pendingKernel}$up)');
      } else {
        parts.add('reinicio pendiente$up');
      }
    }
    return parts.isEmpty ? 'Sin datos de actualizaciones' : parts.join(' · ');
  }

  @visibleForTesting
  void setRuntimeForTesting(String serverId, ServerRuntimeState state) {
    _runtime[serverId] = state;
    notifyListeners();
  }

  /// Calcula la salud global (0-100) respetando las alertas reconocidas/pospuestas.
  InfrastructureHealthSummary get healthSummary {
    if (_servers.isEmpty) {
      return const InfrastructureHealthSummary(
        score: 100,
        label: 'Listo',
        factors: [],
        onlineCount: 0,
        offlineCount: 0,
        totalAlerts: 0,
        mutedAlertsCount: 0,
        detectedModulesCount: 0,
        avgCpuPercent: 0,
      );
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
    int offlineAlerts = 0;
    int securityCritical = 0;
    int diskCritical = 0;
    int diskWarn = 0;
    int hcCritical = 0;
    int hcWarn = 0;
    int procCritical = 0;
    int procWarn = 0;
    int resourceCritical = 0;
    int resourceWarn = 0;
    int systemdAlerts = 0;
    int updatesWarn = 0;
    int moduleCritical = 0;
    int moduleWarn = 0;

    for (final a in currentAlerts) {
      if (a.key == 'ssh:host_key_changed') {
        securityCritical++;
      } else if (a.key == 'offline') {
        offlineAlerts++;
      } else if (a.key == 'systemd:failed') {
        systemdAlerts++;
      } else if (a.key.startsWith('disk:') ||
          a.key.startsWith('fsgroup:') ||
          a.key.startsWith('inodes:') ||
          a.key.startsWith('mount_')) {
        if (a.isCritical) {
          diskCritical++;
        } else {
          diskWarn++;
        }
      } else if (a.key.startsWith('hc:')) {
        if (a.isCritical) {
          hcCritical++;
        } else {
          hcWarn++;
        }
      } else if (a.key.startsWith('proc:')) {
        if (a.isCritical) {
          procCritical++;
        } else {
          procWarn++;
        }
      } else if (a.key.startsWith('cpu:') ||
          a.key.startsWith('swap:') ||
          a.key.startsWith('mem:')) {
        if (a.isCritical) {
          resourceCritical++;
        } else {
          resourceWarn++;
        }
      } else if (a.key.startsWith('updates:')) {
        updatesWarn++;
      } else if (a.isCritical) {
        moduleCritical++;
      } else {
        moduleWarn++;
      }
    }

    final factors = <HealthFactor>[];
    if (securityCritical > 0) {
      final p = (securityCritical * 25).clamp(0, 50);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$securityCritical alerta(s) de huella SSH cambiada',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (offlineAlerts > 0) {
      final p = (offlineAlerts * 18).clamp(0, 45);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$offlineAlerts servidor(es) sin conexión',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (hcCritical > 0) {
      final p = (hcCritical * 10).clamp(0, 25);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$hcCritical healthcheck(s) fallido(s)',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (systemdAlerts > 0) {
      final p = (systemdAlerts * 8).clamp(0, 20);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$systemdAlerts servidor(es) con fallos systemd',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (procCritical > 0) {
      final p = (procCritical * 10).clamp(0, 25);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$procCritical proceso(s) en crítico',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (diskCritical > 0) {
      final p = (diskCritical * 12).clamp(0, 24);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$diskCritical disco(s)/conjunto(s) en crítico',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (resourceCritical > 0) {
      final p = (resourceCritical * 10).clamp(0, 20);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$resourceCritical alerta(s) crítica(s) CPU/RAM/SWAP',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (moduleCritical > 0) {
      final p = (moduleCritical * 10).clamp(0, 25);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$moduleCritical alerta(s) crítica(s) en módulos',
          penalty: p,
          isCritical: true,
        ),
      );
    }
    if (procWarn > 0) {
      final p = (procWarn * 5).clamp(0, 15);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$procWarn proceso(s) con aviso',
          penalty: p,
          isCritical: false,
        ),
      );
    }
    if (resourceWarn > 0) {
      final p = (resourceWarn * 4).clamp(0, 12);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$resourceWarn aviso(s) de CPU/RAM/SWAP',
          penalty: p,
          isCritical: false,
        ),
      );
    }
    if (moduleWarn > 0) {
      final p = (moduleWarn * 4).clamp(0, 12);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$moduleWarn aviso(s) en módulos / seguridad',
          penalty: p,
          isCritical: false,
        ),
      );
    }
    if (hcWarn > 0) {
      final p = (hcWarn * 4).clamp(0, 12);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$hcWarn aviso(s) en healthchecks/TLS',
          penalty: p,
          isCritical: false,
        ),
      );
    }
    if (diskWarn > 0) {
      final p = (diskWarn * 4).clamp(0, 10);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$diskWarn disco(s)/conjunto(s) en aviso',
          penalty: p,
          isCritical: false,
        ),
      );
    }
    if (updatesWarn > 0) {
      final p = (updatesWarn * 3).clamp(0, 9);
      score -= p;
      factors.add(
        HealthFactor(
          label: '$updatesWarn aviso(s) de actualizaciones',
          penalty: p,
          isCritical: false,
        ),
      );
    }

    score = score.clamp(0, 100);
    final label = score >= 90
        ? 'Excelente'
        : (score >= 70 ? 'Estable' : (score >= 45 ? 'Atención' : 'Crítico'));

    return InfrastructureHealthSummary(
      score: score,
      label: label,
      factors: factors,
      onlineCount: online,
      offlineCount: offline,
      pausedCount: paused,
      totalAlerts: currentAlerts.length,
      mutedAlertsCount: mutedAlerts.length,
      detectedModulesCount: detectedModules,
      avgCpuPercent: cpuSamples > 0 ? cpuSum / cpuSamples : 0,
    );
  }

  /// Reconoce o pospone una alerta concreta durante `snoozeDuration` (null = permanente).
  Future<void> acknowledgeAlertByKey(
    ServerProfile server, {
    required String alertKey,
    required String alertTitle,
    String category = 'Seguridad',
    Duration? snoozeDuration,
    String note = '',
  }) {
    return acknowledgeAlert(
      SystemAlert(
        key: alertKey,
        server: server,
        title: alertTitle,
        category: category,
        isCritical: true,
      ),
      snoozeDuration: snoozeDuration,
      note: note,
    );
  }

  Future<void> acknowledgeAlert(
    SystemAlert alert, {
    Duration? snoozeDuration,
    String note = '',
  }) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.acknowledgeAlert(
        serverId: alert.server.id,
        alertKey: alert.key,
        alertTitle: alert.title,
        snoozeDuration: snoozeDuration,
        note: note,
      );
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _mutedAlerts = _mutedAlerts
        .where(
          (r) =>
              !(r.serverId == alert.server.id && r.alertKey == alert.key) &&
              !r.isExpired,
        )
        .toList();

    final rule = MutedAlertRule(
      id: generateId('mute'),
      serverId: alert.server.id,
      serverName: alert.server.name,
      alertKey: alert.key,
      alertTitle: alert.title,
      createdAt: DateTime.now(),
      expiresAt:
          snoozeDuration != null ? DateTime.now().add(snoozeDuration) : null,
      note: note.trim(),
    );

    _mutedAlerts = [..._mutedAlerts, rule];
    _notifications.clearAlertTracking(alert.server.id, alert.key);
    await _persist();
    _logEvent(
      alert.server.name,
      snoozeDuration == null
          ? 'Alerta reconocida: ${alert.title}'
          : 'Alerta pospuesta (${snoozeDuration.inDays}d): ${alert.title}',
      severity: ActivitySeverity.info,
    );
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
  }

  /// Reactiva una alerta previamente reconocida o pospuesta.
  Future<void> unmuteAlertRule(String ruleId) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.unmuteAlertRule(ruleId);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final target = _mutedAlerts.where((r) => r.id == ruleId).firstOrNull;
    _mutedAlerts = _mutedAlerts.where((r) => r.id != ruleId).toList();
    await _persist();
    if (target != null) {
      _logEvent(
        target.serverName,
        'Alerta reactivada: ${target.alertTitle}',
        severity: ActivitySeverity.info,
      );
    }
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
  }

  /// Bloquea una IP en una jail de Fail2Ban desde cualquier vista (Resumen, Módulos, Alertas).
  Future<CommandResult> banFail2BanIp(
    String serverId,
    String jail,
    String ip,
  ) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      final res = await _remoteClient!.banFail2BanIp(serverId, jail, ip);
      await syncRemoteState(notifyNewAlerts: false);
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    final res = await _ssh.runCommand(
      server,
      Fail2BanInstallerScript.buildSafeBanCommand(jail, ip),
      withSudo: true,
    );
    _logEvent(
      server.name,
      res.isSuccess
          ? 'IP $ip bloqueada en Fail2Ban [$jail]'
          : 'Error bloqueando $ip: ${res.stderr.trim()}',
      severity:
          res.isSuccess ? ActivitySeverity.success : ActivitySeverity.critical,
    );
    unawaited(refreshSingleModule(serverId, 'fail2ban'));
    notifyListeners();
    return res;
  }

  /// Desbloquea una IP en una jail concreta o en todas las jails de Fail2Ban.
  Future<CommandResult> unbanFail2BanIp(
    String serverId,
    String ip, {
    String? jail,
  }) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      final res = await _remoteClient!.unbanFail2BanIp(
        serverId,
        ip,
        jail: jail,
      );
      await syncRemoteState(notifyNewAlerts: false);
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    final cmd = Fail2BanInstallerScript.buildUnbanIpCommand(ip, jail: jail);
    final res = await _ssh.runCommand(server, cmd, withSudo: true);
    final scope = (jail == null || jail.trim().isEmpty || jail == 'all')
        ? 'todas las jails'
        : '[$jail]';
    _logEvent(
      server.name,
      res.isSuccess
          ? 'IP $ip desbloqueada en Fail2Ban ($scope)'
          : 'Error desbloqueando $ip: ${res.stderr.trim()}',
      severity:
          res.isSuccess ? ActivitySeverity.success : ActivitySeverity.warning,
    );
    unawaited(refreshSingleModule(serverId, 'fail2ban'));
    notifyListeners();
    return res;
  }

  /// Desbloquea todas las IPs bloqueadas en Fail2Ban (global o en una jail).
  Future<CommandResult> unbanAllFail2BanIps(
    String serverId, {
    String? jail,
  }) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      final res = await _remoteClient!.unbanAllFail2BanIps(
        serverId,
        jail: jail,
      );
      await syncRemoteState(notifyNewAlerts: false);
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    final cmd = Fail2BanInstallerScript.buildUnbanAllCommand(jail: jail);
    final res = await _ssh.runCommand(server, cmd, withSudo: true);
    final scope = (jail == null || jail.trim().isEmpty || jail == 'all')
        ? 'todas las jails'
        : '[$jail]';
    _logEvent(
      server.name,
      res.isSuccess
          ? 'Todas las IPs desbloqueadas en Fail2Ban ($scope)'
          : 'Error desbloqueando todas las IPs: ${res.stderr.trim()}',
      severity:
          res.isSuccess ? ActivitySeverity.success : ActivitySeverity.warning,
    );
    unawaited(refreshSingleModule(serverId, 'fail2ban'));
    notifyListeners();
    return res;
  }

  /// Instala y autoconfigura Fail2Ban en 1 clic (en modo local o vía cucusys-server).
  Future<CommandResult> installFail2Ban(
    String serverId, {
    String extraIgnoreIps = '',
  }) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      final res = await _remoteClient!.installFail2Ban(
        serverId,
        extraIgnoreIps: extraIgnoreIps,
      );
      await syncRemoteState(notifyNewAlerts: false);
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    _logEvent(
      server.name,
      'Instalando y configurando Fail2Ban automáticamente…',
      severity: ActivitySeverity.info,
    );
    notifyListeners();
    final script = Fail2BanInstallerScript.buildInstallScript(
      extraIgnoreIps: extraIgnoreIps,
    );
    final res = await _ssh.runCommand(
      server,
      script,
      withSudo: true,
      timeout: const Duration(minutes: 3),
    );
    _logEvent(
      server.name,
      res.isSuccess
          ? 'Fail2Ban instalado y activado correctamente'
          : 'Error instalando Fail2Ban: ${res.stderr.trim().isNotEmpty ? res.stderr.trim() : 'exitCode ${res.exitCode}'}',
      severity:
          res.isSuccess ? ActivitySeverity.success : ActivitySeverity.critical,
    );
    if (res.isSuccess) {
      await loadModules(serverId);
    }
    notifyListeners();
    return res;
  }

  Future<Map<String, dynamic>> readFail2BanJailConfig(
    String serverId,
    String jail,
  ) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      return _remoteClient!.readFail2BanJailConfig(serverId, jail);
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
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
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      final res = await _remoteClient!.updateFail2BanJailConfig(
        serverId,
        jail: jail,
        maxretry: maxretry,
        findtime: findtime,
        bantime: bantime,
        ignoreip: ignoreip,
      );
      await syncRemoteState(notifyNewAlerts: false);
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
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
    _logEvent(
      server.name,
      res.isSuccess
          ? 'Fail2Ban [$jail] actualizado (maxretry=$maxretry, findtime=$findtime, bantime=$bantime)'
          : 'Error actualizando Fail2Ban [$jail]: ${res.stderr.trim()}',
      severity:
          res.isSuccess ? ActivitySeverity.success : ActivitySeverity.critical,
    );
    if (res.isSuccess) {
      await refreshSingleModule(serverId, 'fail2ban');
    }
    notifyListeners();
    return res;
  }

  /// Instala y activa actualizaciones automáticas de seguridad en 1 clic.
  Future<CommandResult> installUnattendedUpgrades(String serverId) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      final res = await _remoteClient!.installUnattendedUpgrades(serverId);
      await syncRemoteState(notifyNewAlerts: false);
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    _logEvent(
      server.name,
      'Instalando y activando actualizaciones automáticas de seguridad…',
      severity: ActivitySeverity.info,
    );
    notifyListeners();
    final res = await _ssh.runCommand(
      server,
      UnattendedUpgradesInstallerScript.buildInstallScript(),
      withSudo: true,
      timeout: const Duration(minutes: 3),
    );
    _logEvent(
      server.name,
      res.isSuccess
          ? 'Unattended-upgrades instalado y activado correctamente'
          : 'Error activando unattended-upgrades: ${res.stderr.trim().isNotEmpty ? res.stderr.trim() : 'exitCode ${res.exitCode}'}',
      severity:
          res.isSuccess ? ActivitySeverity.success : ActivitySeverity.critical,
    );
    if (res.isSuccess) {
      await refreshServer(serverId, includeModules: true, force: true);
    }
    notifyListeners();
    return res;
  }

  /// Bloquea de una vez varias IPs en sus respectivas jails de Fail2Ban.
  Future<int> banAllFail2BanIps(
    String serverId,
    List<(String jail, String ip)> targets,
  ) async {
    if (targets.isEmpty) return 0;
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción solo disponible con rol admin');
      }
      var okCount = 0;
      for (final t in targets) {
        try {
          final res = await _remoteClient!.banFail2BanIp(serverId, t.$1, t.$2);
          if (res.isSuccess) okCount++;
        } catch (_) {}
      }
      await syncRemoteState(notifyNewAlerts: false);
      return okCount;
    }
    final server = _findServer(serverId);
    if (server == null) return 0;
    final script = Fail2BanInstallerScript.buildSafeBanManyScript(targets);
    final res = await _ssh.runCommand(server, script, withSudo: true);
    final okCount = res.stdout
        .split('\n')
        .where((l) => l.trim().startsWith('OK:'))
        .length;
    _logEvent(
      server.name,
      'Bloqueadas $okCount/${targets.length} IP(s) sin bloquear en Fail2Ban',
      severity: okCount > 0
          ? ActivitySeverity.success
          : ActivitySeverity.critical,
    );
    unawaited(refreshSingleModule(serverId, 'fail2ban'));
    notifyListeners();
    return okCount;
  }

  Future<void> initialize({bool autoRefresh = true}) async {
    _isInitializing = true;
    _safeNotify();
    try {
      _hasMasterPassword = await _vault.requiresMasterPassword();
      if (_hasMasterPassword) {
        _isLocked = true;
      } else {
        final data = await _vault.loadVault();
        _servers = data.servers;
        _settings = data.settings;
        _modeConfig = data.modeConfig;
        _mutedAlerts = data.mutedAlerts.where((r) => !r.isExpired).toList();
        _templates = data.templates;
        _notificationChannels = data.notificationChannels;
        _snapshotLocalBackup();
        _isLocked = false;
        _logEvent(
          'CucuSys',
          'Bóveda cargada (${_servers.length} servidores · ${_modeConfig.mode.label})',
          severity: ActivitySeverity.info,
        );
        _desktop.registerCallbacks(
          onTrayRefreshRequested: () =>
              unawaited(refreshAllServers(includeModules: true)),
        );
        unawaited(_desktop.applySettings(_settings));
        _restartAutoRefreshTimer();
        _syncTrayAndNotifications(notifyNew: false);
        if (autoRefresh && !needsModeSelection) {
          if (isLocalMode && _servers.isNotEmpty) {
            unawaited(refreshAllServers(includeModules: true));
          } else if (isMonitorMode && activeRemoteProfile != null) {
            unawaited(connectToActiveRemoteServer());
          }
        }
      }
    } catch (e) {
      _unlockError = e.toString();
      _isLocked = _hasMasterPassword;
    } finally {
      _isInitializing = false;
      _safeNotify();
    }
  }

  Future<bool> unlockVault(String masterPassword) async {
    _unlockError = null;
    notifyListeners();
    try {
      final data = await _vault.loadVault(masterPassword: masterPassword);
      _activeMasterPassword = masterPassword;
      _servers = data.servers;
      _settings = data.settings;
      _modeConfig = data.modeConfig;
      _mutedAlerts = data.mutedAlerts.where((r) => !r.isExpired).toList();
      _templates = data.templates;
      _notificationChannels = data.notificationChannels;
      _snapshotLocalBackup();
      _isLocked = false;
      _logEvent(
        'Bóveda',
        'Desbloqueada correctamente',
        severity: ActivitySeverity.success,
      );
      _desktop.registerCallbacks(
        onTrayRefreshRequested: () =>
            unawaited(refreshAllServers(includeModules: true)),
      );
      unawaited(_desktop.applySettings(_settings));
      _restartAutoRefreshTimer();
      _syncTrayAndNotifications(notifyNew: false);
      notifyListeners();
      if (!needsModeSelection) {
        if (isLocalMode && _servers.isNotEmpty) {
          unawaited(refreshAllServers(includeModules: true));
        } else if (isMonitorMode && activeRemoteProfile != null) {
          unawaited(connectToActiveRemoteServer());
        }
      }
      return true;
    } catch (e) {
      _unlockError = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<void> setMasterPassword(String? newPassword) async {
    final clean = newPassword?.trim();
    _activeMasterPassword = (clean != null && clean.isNotEmpty) ? clean : null;
    _hasMasterPassword = _activeMasterPassword != null;
    await _persist();
    _logEvent(
      'Seguridad',
      _hasMasterPassword
          ? 'Contraseña maestra activada'
          : 'Contraseña maestra eliminada',
    );
    notifyListeners();
  }

  void setWorkspaceView(WorkspaceView view, {int? settingsTabIndex}) {
    if (_activeView != WorkspaceView.settings &&
        view == WorkspaceView.settings) {
      _previousNonSettingsView = _activeView;
    } else if (view != WorkspaceView.settings) {
      _previousNonSettingsView = view;
    }
    if (view == WorkspaceView.settings) {
      _settingsTabIndex = (settingsTabIndex ?? 0).clamp(0, 5);
    }
    _activeView = view;
    _selectedServerId = null;
    _focusedModuleId = null;
    _focusedModuleServerId = null;
    _focusedModuleTarget = null;
    notifyListeners();
  }

  void closeSettings() {
    setWorkspaceView(_previousNonSettingsView);
  }

  /// Prueba la conectividad y validez del token contra un `cucusys-server` remoto.
  Future<RemoteProbeResult> probeRemoteServer({
    required String serverUrl,
    required String token,
    bool allowInsecureTls = false,
  }) {
    return _remoteProbe.probeServer(
      serverUrl: serverUrl,
      token: token,
      allowInsecureTls: allowInsecureTls,
    );
  }

  void _snapshotLocalBackup() {
    _localServers = List<ServerProfile>.from(_servers);
    _localSettings = _settings;
    _localMutedAlerts = List<MutedAlertRule>.from(_mutedAlerts);
    _localTemplates = List<MonitoringTemplate>.from(_templates);
    _localNotificationChannels =
        List<NotificationChannelConfig>.from(_notificationChannels);
  }

  void _restoreLocalBackup() {
    _servers = List<ServerProfile>.from(_localServers);
    _settings = _localSettings;
    _mutedAlerts = List<MutedAlertRule>.from(_localMutedAlerts);
    _templates = List<MonitoringTemplate>.from(_localTemplates);
    _notificationChannels =
        List<NotificationChannelConfig>.from(_localNotificationChannels);
    _runtime.clear();
    _timeline.clear();
    _knownAlertsById.clear();
  }

  /// Activa el Modo Local (gestión directa en este equipo) y guarda la preferencia.
  Future<void> activateLocalMode({bool? rememberChoice}) async {
    final wasMonitor = isMonitorMode;
    await disconnectFromRemoteServer(notify: false);
    if (wasMonitor) {
      _restoreLocalBackup();
    }
    _modeConfig = _modeConfig.copyWith(
      configured: true,
      mode: AppOperationMode.local,
      rememberChoice: rememberChoice ?? _modeConfig.rememberChoice,
    );
    _modeSelectionDismissedForSession = true;
    _forceShowModeSelector = false;
    _restartAutoRefreshTimer();
    _logEvent(
      'Modo',
      'Modo Local activado',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
    await _persist();
    if (_servers.isNotEmpty) {
      unawaited(refreshAllServers(includeModules: true));
    }
  }

  /// Activa el Modo Monitor con un perfil de `cucusys-server` (guardándolo cifrado en la bóveda).
  Future<void> activateMonitorMode({
    required RemoteServerProfile profile,
    bool? rememberChoice,
  }) async {
    if (isLocalMode) {
      _snapshotLocalBackup();
    }
    final normalized = profile.copyWith(
      name: profile.name.trim().isEmpty
          ? RemoteServerProfile.normalizeUrl(profile.serverUrl)
          : profile.name.trim(),
      serverUrl: RemoteServerProfile.normalizeUrl(profile.serverUrl),
      token: profile.token.trim(),
    );
    final updatedProfiles = <RemoteServerProfile>[
      ..._modeConfig.remoteProfiles.where((p) => p.id != normalized.id),
      normalized,
    ];
    _modeConfig = _modeConfig.copyWith(
      configured: true,
      mode: AppOperationMode.monitor,
      rememberChoice: rememberChoice ?? _modeConfig.rememberChoice,
      activeRemoteProfileId: normalized.id,
      remoteProfiles: updatedProfiles,
    );
    _modeSelectionDismissedForSession = true;
    _forceShowModeSelector = false;
    _selectedServerId = null;
    _focusedModuleId = null;
    _servers = [];
    _runtime.clear();
    _timeline.clear();
    _knownAlertsById.clear();
    _remoteRole = normalized.roleHint;
    _remoteTokens = [];
    _restartAutoRefreshTimer();
    _logEvent(
      'Modo',
      'Modo Monitor seleccionado (${normalized.name} · ${normalized.serverUrl})',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
    await _persist();
    unawaited(connectToActiveRemoteServer());
  }

  /// Conecta el cliente REST + WebSocket al perfil remoto activo (`cucusys-server`).
  Future<void> connectToActiveRemoteServer() async {
    if (_disposed || !isMonitorMode) return;
    final profile = activeRemoteProfile;
    if (profile == null) return;

    await disconnectFromRemoteServer(notify: false);
    if (_disposed || !isMonitorMode) return;

    _remoteConnectionState = RemoteConnectionState.connecting;
    _remoteError = null;
    _remoteReconnectAttempt = 0;
    _safeNotify();

    final client = RemoteServerClient(profile: profile);
    _remoteClient = client;

    try {
      final auth = await client.fetchAuthMe();
      if (_disposed || _remoteClient != client) return;
      _remoteRole = auth.role;
      _remoteServerVersion = auth.version;

      // Actualizar metadatos del perfil remoto (último rol y fecha de conexión)
      final updatedProfiles = _modeConfig.remoteProfiles.map((p) {
        if (p.id == profile.id) {
          return p.copyWith(
            roleHint: auth.role,
            lastConnectedAt: _clock().toUtc(),
          );
        }
        return p;
      }).toList();
      _modeConfig = _modeConfig.copyWith(remoteProfiles: updatedProfiles);
      await _persist();
      if (_disposed || _remoteClient != client) return;

      await syncRemoteState(notifyNewAlerts: false);
      if (_disposed || _remoteClient != client) return;

      _remoteConnectionState = RemoteConnectionState.connected;
      _remoteError = null;
      _logEvent(
        profile.name,
        'Conectado a cucusys-server v${auth.version} (${auth.role.label})',
        severity: ActivitySeverity.success,
      );
      _safeNotify();

      if (auth.role == RemoteServerRole.admin) {
        unawaited(fetchRemoteTokens());
        unawaited(fetchRemoteWebAccess());
        unawaited(fetchRemoteServerSshInfo());
      }

      // Abrir WebSocket para actualizaciones en tiempo real
      unawaited(_openRemoteWebSocket(client));
    } catch (e) {
      if (_disposed || _remoteClient != client) return;
      _remoteConnectionState = RemoteConnectionState.error;
      _remoteError = _cleanError(e);
      _logEvent(
        profile.name,
        'No se pudo conectar con cucusys-server: $_remoteError',
        severity: ActivitySeverity.critical,
      );
      _safeNotify();
      _scheduleRemoteReconnect(client);
    }
  }

  Future<void> _openRemoteWebSocket(RemoteServerClient client) async {
    try {
      await client.connectWebSocket(
        onEvent: (event) {
          if (_disposed || _remoteClient != client) return;
          final type = event['type'] as String?;
          if (type == 'state_update') {
            if (!_isLive) return;
            _remoteDebounceTimer?.cancel();
            _remoteDebounceTimer = Timer(const Duration(milliseconds: 250), () {
              if (!_isLive) return;
              unawaited(syncRemoteState(notifyNewAlerts: true));
            });
          } else if (type == 'activity' && event['entry'] is Map) {
            final e = event['entry'] as Map<String, dynamic>;
            final sevRaw = (e['severity'] as String?) ?? 'info';
            final sev = ActivitySeverity.values.firstWhere(
              (s) => s.name == sevRaw,
              orElse: () => ActivitySeverity.info,
            );
            _logEvent(
              (e['source'] as String?) ?? 'cucusys-server',
              (e['message'] as String?) ?? '',
              severity: sev,
            );
            _safeNotify();
          }
        },
        onDisconnected: (err) {
          if (_disposed || _remoteClient != client || !isMonitorMode) return;
          _remoteConnectionState = RemoteConnectionState.reconnecting;
          _remoteError = err != null ? _cleanError(err) : 'Conexión perdida';
          _safeNotify();
          _scheduleRemoteReconnect(client);
        },
      );
    } catch (e) {
      if (_disposed || _remoteClient != client || !isMonitorMode) return;
      _remoteConnectionState = RemoteConnectionState.reconnecting;
      _remoteError = _cleanError(e);
      _safeNotify();
      _scheduleRemoteReconnect(client);
    }
  }

  void _scheduleRemoteReconnect(RemoteServerClient expectedClient) {
    _remoteReconnectTimer?.cancel();
    if (_disposed || !isMonitorMode || _remoteClient != expectedClient) return;
    _remoteReconnectAttempt++;
    final delaySecs = _remoteReconnectAttempt <= 1
        ? 3
        : (_remoteReconnectAttempt == 2 ? 6 : 12);
    _remoteReconnectTimer = Timer(Duration(seconds: delaySecs), () {
      if (_disposed || !isMonitorMode || _remoteClient != expectedClient) return;
      unawaited(connectToActiveRemoteServer());
    });
  }

  Future<void> disconnectFromRemoteServer({bool notify = true}) async {
    _remoteReconnectTimer?.cancel();
    _remoteReconnectTimer = null;
    _remoteDebounceTimer?.cancel();
    _remoteDebounceTimer = null;
    final old = _remoteClient;
    _remoteClient = null;
    _remoteConnectionState = RemoteConnectionState.disconnected;
    _remoteError = null;
    _remoteServerVersion = null;
    _remoteRole = RemoteServerRole.unknown;
    _remoteTokens = [];
    _remoteWebAccess = null;
    _remoteSshInfo = null;
    if (old != null) {
      await old.dispose();
    }
    if (notify) _safeNotify();
  }

  /// Descarga el snapshot completo desde `cucusys-server` y actualiza toda la UI local.
  Future<void> syncRemoteState({bool notifyNewAlerts = true}) async {
    final client = _remoteClient;
    if (_disposed || !isMonitorMode || client == null) return;
    if (_remoteSyncInFlight) return;
    _remoteSyncInFlight = true;
    try {
      final snap = await client.fetchState(historyHours: 24);
      if (_disposed || _remoteClient != client) return;

      _remoteServerVersion = snap.serverVersion;
      _remoteRole = snap.role;
      _servers = snap.servers;
      _mutedAlerts = snap.mutedAlerts;
      _settings = snap.settings.copyWith(
        darkMode: _localSettings.darkMode,
        closeToTray: _localSettings.closeToTray,
        startWithSystem: _localSettings.startWithSystem,
        desktopNotifications: _localSettings.desktopNotifications,
        startupWindowMode: _localSettings.startupWindowMode,
        preferredTerminal: _localSettings.preferredTerminal,
      );
      _templates = snap.templates;
      _notificationChannels = snap.notificationChannels;

      _runtime.clear();
      for (final entry in snap.runtime.entries) {
        final r = entry.value;
        _runtime[entry.key] = ServerRuntimeState(
          isOnline: r.isOnline,
          isRefreshing: r.isRefreshing,
          lastError: r.lastError,
          hostKeyMismatch: r.hostKeyMismatch,
          metrics: r.metrics,
          services: r.services,
          moduleResults: r.moduleResults,
          cpuHistory: r.cpuHistory,
          healthCheckResults: r.healthCheckResults,
        );
      }

      if (_selectedServerId != null &&
          !_servers.any((s) => s.id == _selectedServerId)) {
        _selectedServerId = null;
      }

      _timeline
        ..clear()
        ..addAll(
          snap.history.map(
            (h) => TimelinePoint(
              timestamp: h.timestamp,
              avgCpuPercent: h.avgCpuPercent,
              onlineCount: h.onlineCount,
              totalCount: h.totalCount,
              alertCount: h.alertsCount,
            ),
          ),
        );

      if (_remoteConnectionState != RemoteConnectionState.connected) {
        _remoteConnectionState = RemoteConnectionState.connected;
        _remoteError = null;
      }
      _syncTrayAndNotifications(notifyNew: notifyNewAlerts);
      _safeNotify();
    } catch (e) {
      if (_disposed || _remoteClient != client) return;
      _remoteError = _cleanError(e);
      if (e is RemoteApiException && e.isUnauthorized) {
        _remoteConnectionState = RemoteConnectionState.error;
      }
      _safeNotify();
    } finally {
      _remoteSyncInFlight = false;
    }
  }

  // --- Gestión remota de tokens de `cucusys-server` (solo cuando rol == admin) ---

  Future<void> fetchRemoteTokens() async {
    final client = _remoteClient;
    if (!isMonitorMode || !canAdminister || client == null) return;
    _remoteTokensLoading = true;
    _safeNotify();
    try {
      _remoteTokens = await client.listTokens();
    } catch (e) {
      _logEvent(
        'Tokens',
        'No se pudieron cargar los tokens remotos: ${_cleanError(e)}',
        severity: ActivitySeverity.warning,
      );
    } finally {
      _remoteTokensLoading = false;
      _safeNotify();
    }
  }

  Future<(ServerApiToken token, String plaintext)> createRemoteToken({
    required String name,
    required RemoteServerRole role,
  }) async {
    final client = _remoteClient;
    if (!isMonitorMode || !canAdminister || client == null) {
      throw Exception('Se requiere estar conectado con rol admin');
    }
    final created = await client.createToken(name: name, role: role);
    await fetchRemoteTokens();
    _logEvent(
      'Tokens',
      'Token remoto "${created.$1.name}" (${role.label}) creado',
      severity: ActivitySeverity.success,
    );
    _safeNotify();
    return created;
  }

  Future<void> revokeRemoteToken(String tokenId) async {
    final client = _remoteClient;
    if (!isMonitorMode || !canAdminister || client == null) {
      throw Exception('Se requiere estar conectado con rol admin');
    }
    await client.revokeToken(tokenId);
    await fetchRemoteTokens();
    _logEvent(
      'Tokens',
      'Token remoto revocado ($tokenId)',
      severity: ActivitySeverity.warning,
    );
    _safeNotify();
  }

  Future<void> fetchRemoteWebAccess() async {
    final client = _remoteClient;
    if (!isMonitorMode || !canAdminister || client == null) return;
    _remoteWebAccessLoading = true;
    _safeNotify();
    try {
      _remoteWebAccess = await client.fetchWebAccess();
    } catch (e) {
      _logEvent(
        'Acceso Web',
        'No se pudo consultar el estado de acceso Web: ${_cleanError(e)}',
        severity: ActivitySeverity.warning,
      );
    } finally {
      _remoteWebAccessLoading = false;
      _safeNotify();
    }
  }

  Future<Map<String, dynamic>> configureRemoteWebDomain({
    required String domain,
    String email = '',
    bool enableSsl = true,
  }) async {
    final client = _remoteClient;
    if (!isMonitorMode || !canAdminister || client == null) {
      throw Exception('Se requiere estar conectado con rol admin');
    }
    final res = await client.configureWebDomain(
      domain: domain,
      email: email,
      enableSsl: enableSsl,
    );
    await fetchRemoteWebAccess();
    _logEvent(
      'Acceso Web',
      res['httpsEnabled'] == true
          ? 'Dominio HTTPS configurado: ${res['url']}'
          : 'Dominio configurado: ${res['url']}',
      severity: res['ok'] == true
          ? ActivitySeverity.success
          : ActivitySeverity.warning,
    );
    _safeNotify();
    return res;
  }

  Future<Map<String, dynamic>> updateRemoteIpFilter({
    required String allowIps,
    String? trustedProxies,
    bool force = false,
  }) async {
    final client = _remoteClient;
    if (!isMonitorMode || !canAdminister || client == null) {
      throw Exception('Se requiere estar conectado con rol admin');
    }
    final res = await client.updateIpFilter(
      allowIps: allowIps,
      trustedProxies: trustedProxies,
      force: force,
    );
    await fetchRemoteWebAccess();
    _logEvent(
      'Seguridad',
      allowIps.trim().isEmpty
          ? 'Filtro IP de cucusys-server desactivado'
          : 'Filtro IP actualizado: ${allowIps.trim()}',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
    return res;
  }

  /// Guarda o actualiza un perfil de `cucusys-server` en la bóveda cifrada.
  Future<void> saveRemoteServerProfile(
    RemoteServerProfile profile, {
    bool activate = false,
  }) async {
    final normalized = profile.copyWith(
      name: profile.name.trim().isEmpty
          ? RemoteServerProfile.normalizeUrl(profile.serverUrl)
          : profile.name.trim(),
      serverUrl: RemoteServerProfile.normalizeUrl(profile.serverUrl),
      token: profile.token.trim(),
    );
    final existingIdx =
        _modeConfig.remoteProfiles.indexWhere((p) => p.id == normalized.id);
    final updated = List<RemoteServerProfile>.from(_modeConfig.remoteProfiles);
    if (existingIdx == -1) {
      updated.add(normalized);
    } else {
      updated[existingIdx] = normalized;
    }

    final wasLocal = isLocalMode;
    if (activate && wasLocal) {
      _snapshotLocalBackup();
    }

    _modeConfig = _modeConfig.copyWith(
      configured: activate ? true : _modeConfig.configured,
      mode: activate ? AppOperationMode.monitor : _modeConfig.mode,
      activeRemoteProfileId:
          activate ? normalized.id : _modeConfig.activeRemoteProfileId,
      remoteProfiles: updated,
    );
    if (activate) {
      _modeSelectionDismissedForSession = true;
      _forceShowModeSelector = false;
      _selectedServerId = null;
      _focusedModuleId = null;
      _servers = [];
      _runtime.clear();
      _timeline.clear();
      _knownAlertsById.clear();
      _remoteRole = normalized.roleHint;
      _remoteTokens = [];
    }
    await _persist();
    _restartAutoRefreshTimer();
    _logEvent(
      'Modo',
      activate
          ? 'Conectado al perfil remoto "${normalized.name}"'
          : 'Perfil remoto "${normalized.name}" guardado',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
    if (activate ||
        (isMonitorMode && _modeConfig.activeRemoteProfileId == normalized.id)) {
      unawaited(connectToActiveRemoteServer());
    }
  }

  /// Elimina un perfil remoto guardado. Si era el perfil activo en Modo Monitor, vuelve a Modo Local si no quedan más.
  Future<void> deleteRemoteServerProfile(String profileId) async {
    final remaining =
        _modeConfig.remoteProfiles.where((p) => p.id != profileId).toList();
    final wasActive = _modeConfig.activeRemoteProfileId == profileId;
    final nextActiveId = wasActive
        ? (remaining.isNotEmpty ? remaining.first.id : null)
        : _modeConfig.activeRemoteProfileId;
    final nextMode =
        (wasActive && remaining.isEmpty && _modeConfig.mode == AppOperationMode.monitor)
            ? AppOperationMode.local
            : _modeConfig.mode;

    if (nextMode == AppOperationMode.local && isMonitorMode) {
      await disconnectFromRemoteServer(notify: false);
      _restoreLocalBackup();
    }
    _modeConfig = _modeConfig.copyWith(
      mode: nextMode,
      activeRemoteProfileId: nextActiveId,
      clearActiveRemoteProfileId: nextActiveId == null,
      remoteProfiles: remaining,
    );
    await _persist();
    _restartAutoRefreshTimer();
    _safeNotify();
    if (wasActive && nextMode == AppOperationMode.monitor && nextActiveId != null) {
      unawaited(connectToActiveRemoteServer());
    }
  }

  Future<void> setRememberModeChoice(bool remember) async {
    _modeConfig = _modeConfig.copyWith(rememberChoice: remember);
    await _persist();
    _safeNotify();
  }

  /// Abre la pantalla del selector de modo desde Ajustes o la cabecera.
  void openModeSelector() {
    _modeSelectionDismissedForSession = false;
    _modeConfig = _modeConfig.copyWith(rememberChoice: _modeConfig.rememberChoice);
    _forceShowModeSelector = true;
    _safeNotify();
  }

  void dismissModeSelector() {
    if (!_modeConfig.configured) return;
    _forceShowModeSelector = false;
    _modeSelectionDismissedForSession = true;
    _safeNotify();
  }

  void openModuleFullscreen(
    String moduleId, {
    String? serverId,
    String? target,
  }) {
    _focusedModuleId = moduleId;
    _focusedModuleServerId = serverId;
    _focusedModuleTarget = target;
    notifyListeners();
    if (serverId != null) {
      unawaited(refreshSingleModule(serverId, moduleId));
    } else if (_servers.isNotEmpty) {
      for (final s in _servers) {
        if (s.monitoringPaused) continue;
        if (runtimeFor(s.id).moduleResults[moduleId] == null) {
          unawaited(refreshSingleModule(s.id, moduleId));
        }
      }
    }
  }

  void closeModuleFullscreen() {
    _focusedModuleId = null;
    _focusedModuleServerId = null;
    _focusedModuleTarget = null;
    notifyListeners();
  }

  void selectServer(String? serverId) {
    _selectedServerId = serverId;
    _focusedModuleId = null;
    _focusedModuleServerId = null;
    _focusedModuleTarget = null;
    notifyListeners();
    if (serverId != null) {
      final srv = _findServer(serverId);
      if (srv != null && srv.monitoringPaused) return;
      final state = runtimeFor(serverId);
      if (state.metrics == null && !state.isRefreshing) {
        unawaited(refreshServer(serverId, includeModules: true));
      } else if (state.moduleResults.isEmpty && !state.modulesLoading) {
        unawaited(loadModules(serverId));
      }
    }
  }

  void toggleLive() {
    _isLive = !_isLive;
    _restartAutoRefreshTimer();
    _logEvent(
      'Monitor',
      _isLive ? 'Auto-refresco Live activado' : 'Auto-refresco en pausa',
    );
    notifyListeners();
    if (_isLive && isMonitorMode) {
      unawaited(syncRemoteState(notifyNewAlerts: false));
    }
  }

  void setSidebarQuery(String query) {
    _sidebarQuery = query;
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings updated) async {
    if (isMonitorMode) {
      if (canAdminister && _remoteClient != null) {
        _settings = await _remoteClient!.updateSettings(updated);
      } else {
        _settings = updated;
      }
      _localSettings = _localSettings.copyWith(
        darkMode: updated.darkMode,
        closeToTray: updated.closeToTray,
        startWithSystem: updated.startWithSystem,
        desktopNotifications: updated.desktopNotifications,
        startupWindowMode: updated.startupWindowMode,
        preferredTerminal: updated.preferredTerminal,
      );
      _settings = _settings.copyWith(
        darkMode: updated.darkMode,
        closeToTray: updated.closeToTray,
        startWithSystem: updated.startWithSystem,
        desktopNotifications: updated.desktopNotifications,
        startupWindowMode: updated.startupWindowMode,
        preferredTerminal: updated.preferredTerminal,
      );
      await _persist();
      await _desktop.applySettings(updated);
      _syncTrayAndNotifications(notifyNew: false);
      _safeNotify();
      return;
    }
    _settings = updated;
    _restartAutoRefreshTimer();
    await _persist();
    await _desktop.applySettings(updated);
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
  }

  Future<void> quitApp() => _desktop.quitApp();

  Future<String?> pickJsonFile() => _desktop.pickJsonFile();

  Future<String?> saveJsonFile({
    String suggestedName = 'cucusys_servers_export.json',
  }) =>
      _desktop.saveJsonFile(suggestedName: suggestedName);

  Future<void> addServer(ServerProfile profile) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      final created = await _remoteClient!.addServer(profile);
      _selectedServerId = created.id;
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _servers = [..._servers, profile];
    await _persist();
    _selectedServerId = profile.id;
    _logEvent(
      profile.name,
      profile.monitoringPaused
          ? 'Servidor añadido en pausa (${profile.host})'
          : 'Servidor añadido (${profile.host})',
      severity: ActivitySeverity.success,
    );
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
    if (!profile.monitoringPaused) {
      unawaited(refreshServer(profile.id, includeModules: true));
    }
  }

  Future<void> updateServer(ServerProfile updated) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.updateServer(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _ssh.disconnect(updated.id);
    _servers = [
      for (final s in _servers)
        if (s.id == updated.id) updated else s,
    ];
    if (updated.monitoringPaused) {
      _alertConsecutiveHits.removeWhere(
        (k, _) => k.startsWith('${updated.id}::'),
      );
      _runtime[updated.id] = runtimeFor(updated.id).copyWith(
        isRefreshing: false,
        modulesLoading: false,
        healthChecksLoading: false,
      );
    }
    await _persist();
    _logEvent(
      updated.name,
      updated.monitoringPaused
          ? 'Perfil actualizado (monitorización pausada)'
          : 'Perfil actualizado',
    );
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
    if (!updated.monitoringPaused) {
      unawaited(refreshServer(updated.id, includeModules: true));
    }
  }

  /// Pausa o reanuda la monitorización de un servidor concreto.
  Future<void> setServerMonitoringPaused(String serverId, bool paused) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.setServerPaused(serverId, paused);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];
    if (srv.monitoringPaused == paused) return;

    final updated = srv.copyWith(monitoringPaused: paused);
    _servers = [
      for (int i = 0; i < _servers.length; i++)
        if (i == idx) updated else _servers[i],
    ];

    if (paused) {
      _ssh.disconnect(serverId);
      _alertConsecutiveHits.removeWhere(
        (k, _) => k.startsWith('$serverId::'),
      );
      _runtime[serverId] = runtimeFor(serverId).copyWith(
        isRefreshing: false,
        modulesLoading: false,
        healthChecksLoading: false,
      );
    }

    _logEvent(
      updated.name,
      paused ? 'Monitorización pausada' : 'Monitorización reanudada',
      severity: paused ? ActivitySeverity.info : ActivitySeverity.success,
    );
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();

    await _persist();

    if (!paused) {
      unawaited(refreshServer(serverId, includeModules: true));
    }
  }

  Future<void> toggleServerMonitoringPaused(String serverId) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    await setServerMonitoringPaused(serverId, !srv.monitoringPaused);
  }

  Future<void> deleteServer(String serverId) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.deleteServer(serverId);
      if (_selectedServerId == serverId) _selectedServerId = null;
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final removed = _findServer(serverId);
    _ssh.disconnect(serverId);
    _servers = _servers.where((s) => s.id != serverId).toList();
    _mutedAlerts = _mutedAlerts.where((r) => r.serverId != serverId).toList();
    _runtime.remove(serverId);
    if (_selectedServerId == serverId) {
      _selectedServerId = null;
    }
    await _persist();
    if (removed != null) {
      _logEvent(
        removed.name,
        'Servidor eliminado',
        severity: ActivitySeverity.warning,
      );
    }
    notifyListeners();
  }

  Future<void> toggleServerModule(
    String serverId,
    String moduleId,
    bool enabled,
  ) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];

    final current = srv.enabledModules.isEmpty
        ? moduleRegistry.allModules.map((m) => m.id).toSet()
        : srv.enabledModules.toSet();

    if (enabled) {
      current.add(moduleId);
    } else {
      current.remove(moduleId);
    }

    final updated = srv.copyWith(enabledModules: current.toList());
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      _servers[idx] = updated;
      notifyListeners();
      await _remoteClient!.updateServer(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _servers[idx] = updated;
    await _persist();
    notifyListeners();
    unawaited(loadModules(serverId));
  }

  Future<void> resetServerModulesToAuto(String serverId) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final updated = _servers[idx].copyWith(enabledModules: const []);
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      _servers[idx] = updated;
      notifyListeners();
      await _remoteClient!.updateServer(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _servers[idx] = updated;
    await _persist();
    notifyListeners();
    unawaited(loadModules(serverId));
  }

  Future<void> togglePinService(String serverId, String unitName) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];
    final clean = unitName.endsWith('.service')
        ? unitName.substring(0, unitName.length - 8)
        : unitName;
    final pinned = [...srv.pinnedServices];
    if (pinned.contains(clean)) {
      pinned.remove(clean);
    } else {
      pinned.add(clean);
    }
    final updated = srv.copyWith(pinnedServices: pinned);
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      _servers[idx] = updated;
      notifyListeners();
      await _remoteClient!.updateServer(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _servers[idx] = updated;
    await _persist();
    notifyListeners();
  }

  Future<void> addQuickCommand(String serverId, QuickCommand cmd) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];
    final updated = srv.copyWith(quickCommands: [...srv.quickCommands, cmd]);
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      _servers[idx] = updated;
      notifyListeners();
      await _remoteClient!.updateServer(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _servers[idx] = updated;
    await _persist();
    notifyListeners();
  }

  Future<void> removeQuickCommand(String serverId, String cmdId) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];
    final updated = srv.copyWith(
      quickCommands: srv.quickCommands.where((c) => c.id != cmdId).toList(),
    );
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      _servers[idx] = updated;
      notifyListeners();
      await _remoteClient!.updateServer(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _servers[idx] = updated;
    await _persist();
    notifyListeners();
  }

  Future<CommandResult> testConnection(ServerProfile draft) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw StateError(
          'Solo un token ADMIN puede probar conexiones SSH desde cucusys-server.',
        );
      }
      return _remoteClient!.testConnection(draft);
    }
    return _ssh.testConnection(draft);
  }

  Future<Map<String, dynamic>?> fetchRemoteServerSshInfo() async {
    final client = _remoteClient;
    if (!isMonitorMode || !canAdminister || client == null) return null;
    _remoteSshInfoLoading = true;
    _safeNotify();
    try {
      _remoteSshInfo = await client.fetchServerSshInfo();
      return _remoteSshInfo;
    } catch (_) {
      return _remoteSshInfo;
    } finally {
      _remoteSshInfoLoading = false;
      _safeNotify();
    }
  }

  /// Usa el acceso SSH que ya funciona desde este PC (tu ~/.ssh y ssh-agent)
  /// para añadir automáticamente la clave pública del `cucusys-server` remoto
  /// a `~/.ssh/authorized_keys` en uno o varios servidores destino.
  Future<({int ok, int skipped, List<String> errors})>
      authorizeRemoteServerKeyFromLocalPc({
    List<ServerProfile>? targets,
  }) async {
    if (!isMonitorMode || !canAdminister || _remoteClient == null) {
      throw StateError(
        'Esta acción solo está disponible en Modo Monitor con token ADMIN.',
      );
    }
    final info = await _remoteClient!.fetchServerSshInfo();
    final pubKey = ((info['publicKey'] as String?) ?? '').trim();
    if (pubKey.isEmpty) {
      throw StateError(
        'El servidor cucusys-server no tiene ninguna clave pública SSH disponible.',
      );
    }
    final safePub = pubKey.replaceAll("'", '');
    final authCmd =
        "mkdir -p ~/.ssh && chmod 700 ~/.ssh && (grep -qxF '$safePub' ~/.ssh/authorized_keys 2>/dev/null || echo '$safePub' >> ~/.ssh/authorized_keys) && chmod 600 ~/.ssh/authorized_keys && echo CUCUSYS_KEY_OK";

    final list = targets ?? _servers;
    var ok = 0;
    var skipped = 0;
    final errors = <String>[];

    for (final s in list) {
      if (s.monitoringPaused && targets == null) {
        skipped++;
        continue;
      }
      // Conectamos desde este PC usando sshAgent (tu ~/.ssh y ssh-agent local)
      final localProbeProfile = s.copyWith(
        authMethod: AuthMethod.sshAgent,
        clearPrivateKeyPath: true,
      );
      try {
        final res = await _ssh.runCommand(
          localProbeProfile,
          authCmd,
          timeout: const Duration(seconds: 12),
        );
        if (res.isSuccess && res.stdout.contains('CUCUSYS_KEY_OK')) {
          ok++;
        } else {
          final err = res.stderr.trim().isNotEmpty
              ? res.stderr.trim()
              : 'código ${res.exitCode}';
          errors.add('${s.name} (${s.host}): $err');
        }
      } catch (e) {
        errors.add(
          '${s.name} (${s.host}): ${e.toString().replaceFirst('Exception: ', '')}',
        );
      }
    }

    if (ok > 0) {
      _logEvent(
        'Clave SSH servidor',
        'Clave pública de cucusys-server autorizada en $ok servidor(es)',
        severity: ActivitySeverity.success,
      );
      unawaited(refreshAllServers(includeModules: true));
    }
    notifyListeners();
    return (ok: ok, skipped: skipped, errors: errors);
  }

  Future<List<String>> discoverLocalSshKeys() async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return const [];
      try {
        return await _remoteClient!.fetchServerSshKeys();
      } catch (_) {
        return const [];
      }
    }
    return _vault.discoverLocalSshKeys();
  }

  Future<int> importFromLocalSshConfig() async {
    final discovered = await _vault.parseLocalSshConfig();
    if (discovered.isEmpty) return 0;
    final existingKeys = _servers
        .map((s) => '${s.username}@${s.host}:${s.port}')
        .toSet();
    final toAdd = discovered
        .where((s) => !existingKeys.contains('${s.username}@${s.host}:${s.port}'))
        .toList();
    if (toAdd.isEmpty) return 0;
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw StateError(
          'Solo un token ADMIN puede importar servidores en cucusys-server.',
        );
      }
      var added = 0;
      for (final s in toAdd) {
        await _remoteClient!.addServer(s);
        added++;
      }
      await syncRemoteState(notifyNewAlerts: false);
      _logEvent(
        'Importación remota',
        '$added servidor(es) desde ~/.ssh/config',
        severity: ActivitySeverity.success,
      );
      notifyListeners();
      return added;
    }
    _servers = [..._servers, ...toAdd];
    await _persist();
    _logEvent(
      'Importación',
      '${toAdd.length} servidor(es) desde ~/.ssh/config',
      severity: ActivitySeverity.success,
    );
    notifyListeners();
    return toAdd.length;
  }

  Future<void> saveTemplate(MonitoringTemplate template) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.upsertTemplate(template);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final idx = _templates.indexWhere((t) => t.id == template.id);
    if (idx >= 0) {
      _templates = [
        for (int i = 0; i < _templates.length; i++)
          if (i == idx) template else _templates[i],
      ];
    } else {
      _templates = [..._templates, template];
    }
    await _persist();
    _logEvent(
      'Plantillas',
      'Plantilla "${template.name}" guardada',
      severity: ActivitySeverity.success,
    );
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
    // Si algún servidor online (y no pausado) usa esta plantilla, refrescar.
    for (final s in _servers) {
      if (!s.monitoringPaused &&
          s.monitoringTemplateId == template.id &&
          runtimeFor(s.id).isOnline == true) {
        unawaited(refreshServer(s.id));
      }
    }
  }

  Future<void> deleteTemplate(String templateId) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.deleteTemplate(templateId);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final removed = templateById(templateId);
    _templates = _templates.where((t) => t.id != templateId).toList();
    _servers = [
      for (final s in _servers)
        if (s.monitoringTemplateId == templateId)
          s.copyWith(clearMonitoringTemplateId: true)
        else
          s,
    ];
    await _persist();
    if (removed != null) {
      _logEvent(
        'Plantillas',
        'Plantilla "${removed.name}" eliminada',
        severity: ActivitySeverity.warning,
      );
    }
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
  }

  Future<void> updateServerMonitoring(
    String serverId, {
    String? templateId,
    bool updateTemplateId = false,
    MonitoringConfig? monitoringConfig,
    bool clearMonitoringConfig = false,
    bool? monitoringPaused,
  }) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];
    final cleanCfg = (monitoringConfig != null && !monitoringConfig.isEmpty)
        ? monitoringConfig
        : null;
    final nextPaused = monitoringPaused ?? srv.monitoringPaused;
    final updated = srv.copyWith(
      monitoringTemplateId: updateTemplateId ? templateId : null,
      clearMonitoringTemplateId:
          updateTemplateId && (templateId == null || templateId.isEmpty),
      monitoringConfig: clearMonitoringConfig ? null : cleanCfg,
      clearMonitoringConfig: clearMonitoringConfig || cleanCfg == null,
      monitoringPaused: nextPaused,
    );
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      _servers = [
        for (int i = 0; i < _servers.length; i++)
          if (i == idx) updated else _servers[i],
      ];
      notifyListeners();
      await _remoteClient!.updateServer(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _servers = [
      for (int i = 0; i < _servers.length; i++)
        if (i == idx) updated else _servers[i],
    ];
    if (nextPaused) {
      _ssh.disconnect(serverId);
      _alertConsecutiveHits.removeWhere(
        (k, _) => k.startsWith('$serverId::'),
      );
      _runtime[serverId] = runtimeFor(serverId).copyWith(
        isRefreshing: false,
        modulesLoading: false,
        healthChecksLoading: false,
      );
    }
    await _persist();
    _logEvent(
      updated.name,
      nextPaused != srv.monitoringPaused
          ? (nextPaused
              ? 'Monitorización pausada y reglas actualizadas'
              : 'Monitorización reanudada y reglas actualizadas')
          : 'Reglas de monitorización actualizadas',
      severity: ActivitySeverity.info,
    );
    _syncTrayAndNotifications(notifyNew: false);
    notifyListeners();
    if (!nextPaused &&
        (srv.monitoringPaused || runtimeFor(serverId).isOnline == true)) {
      unawaited(
        refreshServer(serverId, includeModules: srv.monitoringPaused),
      );
    }
  }

  /// Guarda o actualiza una regla de sistema de archivos para un servidor
  /// (creando también un conjunto lógico nuevo si se pasa [newGroup]).
  Future<void> upsertFilesystemRule(
    String serverId,
    FilesystemRule rule, {
    FilesystemGroup? newGroup,
  }) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig ?? const MonitoringConfig();
    final groups = [...cfg.filesystemGroups];
    if (newGroup != null) {
      final gIdx = groups.indexWhere((g) => g.id == newGroup.id);
      if (gIdx >= 0) {
        groups[gIdx] = newGroup;
      } else {
        groups.add(newGroup);
      }
    }
    final rules = cfg.filesystemRules
        .where((r) => r.normalizedMount != rule.normalizedMount)
        .toList()
      ..add(rule);
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(
        filesystemGroups: groups,
        filesystemRules: rules,
      ),
    );
  }

  Future<void> removeFilesystemRule(String serverId, String mountPoint) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig;
    if (cfg == null) return;
    final norm = normalizeMountPoint(mountPoint);
    final rules =
        cfg.filesystemRules.where((r) => r.normalizedMount != norm).toList();
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(filesystemRules: rules),
    );
  }

  Future<void> upsertProcessRule(
    String serverId,
    ProcessMonitorRule rule,
  ) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig ?? const MonitoringConfig();
    final list = [...cfg.processes];
    final idx = list.indexWhere((p) => p.id == rule.id);
    if (idx >= 0) {
      list[idx] = rule;
    } else {
      list.add(rule);
    }
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(processes: list),
    );
  }

  Future<void> removeProcessRule(String serverId, String ruleId) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig;
    if (cfg == null) return;
    final list = cfg.processes.where((p) => p.id != ruleId).toList();
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(processes: list),
    );
  }

  Future<void> saveNotificationChannel(NotificationChannelConfig channel) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.upsertNotificationChannel(channel);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final idx = _notificationChannels.indexWhere((c) => c.id == channel.id);
    if (idx >= 0) {
      _notificationChannels = [
        for (int i = 0; i < _notificationChannels.length; i++)
          if (i == idx) channel else _notificationChannels[i],
      ];
    } else {
      _notificationChannels = [..._notificationChannels, channel];
    }
    await _persist();
    _logEvent(
      'Notificaciones',
      'Canal "${channel.name}" (${channel.type.label}) guardado',
      severity: ActivitySeverity.success,
    );
    _safeNotify();
  }

  Future<void> deleteNotificationChannel(String channelId) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.deleteNotificationChannel(channelId);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final removed =
        _notificationChannels.where((c) => c.id == channelId).firstOrNull;
    _notificationChannels =
        _notificationChannels.where((c) => c.id != channelId).toList();
    await _persist();
    if (removed != null) {
      _logEvent(
        'Notificaciones',
        'Canal "${removed.name}" eliminado',
        severity: ActivitySeverity.warning,
      );
    }
    _safeNotify();
  }

  Future<void> toggleNotificationChannel(String channelId, bool enabled) async {
    final idx = _notificationChannels.indexWhere((c) => c.id == channelId);
    if (idx == -1) return;
    final updated = _notificationChannels[idx].copyWith(enabled: enabled);
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      _notificationChannels = [
        for (int i = 0; i < _notificationChannels.length; i++)
          if (i == idx) updated else _notificationChannels[i],
      ];
      _safeNotify();
      await _remoteClient!.upsertNotificationChannel(updated);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _notificationChannels = [
      for (int i = 0; i < _notificationChannels.length; i++)
        if (i == idx) updated else _notificationChannels[i],
    ];
    await _persist();
    _safeNotify();
  }

  Future<void> testNotificationChannel(
    NotificationChannelConfig channel,
  ) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Se requiere rol admin para probar notificaciones remotas');
      }
      await _remoteClient!.testNotificationChannel(channel);
      _logEvent(
        'Notificaciones',
        'Prueba remota enviada a "${channel.name}"',
        severity: ActivitySeverity.success,
      );
      _safeNotify();
      return;
    }
    const sampleServer = ServerProfile(
      id: 'cucusys_test',
      name: 'CucuSys Test',
      host: 'localhost',
    );
    const sampleAlert = SystemAlert(
      key: 'test:notification',
      server: sampleServer,
      title: 'Prueba de notificación externa desde CucuSys',
      category: 'Prueba',
      isCritical: true,
    );
    await _notifications.sendTestNotification(channel, sampleAlert);
    _logEvent(
      'Notificaciones',
      'Prueba enviada correctamente a "${channel.name}"',
      severity: ActivitySeverity.success,
    );
    _safeNotify();
  }

  /// Ejecuta los healthchecks activos (manuales + webs autodetectadas HTTP/HTTPS y TCP) de un servidor.
  Future<void> runHealthChecks(String serverId, {bool force = false}) async {
    if (_disposed) return;
    if (isMonitorMode) {
      if (canAdminister && _remoteClient != null) {
        try {
          await _remoteClient!.triggerRefreshServer(
            serverId,
            includeModules: false,
            wait: true,
          );
        } catch (_) {}
      }
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final server = _findServer(serverId);
    if (server == null) return;
    if (server.monitoringPaused && !force) return;
    final policy = effectivePolicyFor(server);
    final active = effectiveHealthChecksFor(server);
    if (active.isEmpty) {
      if (runtimeFor(serverId).healthCheckResults.isNotEmpty) {
        _runtime[serverId] = runtimeFor(serverId).copyWith(
          healthCheckResults: const [],
          healthChecksLoading: false,
        );
        _safeNotify();
      }
      return;
    }

    _runtime[serverId] = runtimeFor(serverId).copyWith(
      healthChecksLoading: true,
    );
    _safeNotify();

    try {
      final results = await _healthChecks.runAll(
        server,
        active,
        templateRuleIds: policy.templateHealthCheckIds,
      );
      if (_disposed) return;
      _runtime[serverId] = runtimeFor(serverId).copyWith(
        healthCheckResults: results,
        healthChecksLoading: false,
      );
      _recordFlappingCycleForServer(server);
      _syncTrayAndNotifications(notifyNew: true);
    } finally {
      if (!_disposed) {
        _runtime[serverId] = runtimeFor(serverId).copyWith(
          healthChecksLoading: false,
        );
        _safeNotify();
      }
    }
  }

  /// Activa o desactiva la autodetección de webs del VPS (Nginx/Apache/Let's Encrypt) para un servidor.
  Future<void> setAutoDetectWebsites(String serverId, bool enabled) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig ?? const MonitoringConfig();
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(autoDetectWebsites: enabled),
    );
    if (!enabled) {
      // Limpiar de inmediato resultados autodetectados si se desactivó el modo automático
      final cur = runtimeFor(serverId);
      _runtime[serverId] = cur.copyWith(
        healthCheckResults:
            cur.healthCheckResults.where((r) => !r.rule.autoDetected).toList(),
      );
      _safeNotify();
    }
    unawaited(runHealthChecks(serverId));
  }

  /// Oculta/ignora una web autodetectada concreta en este servidor para que no vuelva a vigilarse.
  Future<void> ignoreAutoWebsite(String serverId, String domain) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final clean = domain.trim().toLowerCase();
    if (clean.isEmpty) return;
    final cfg = srv.monitoringConfig ?? const MonitoringConfig();
    final nextIgnored = {...cfg.ignoredWebUrls, clean}.toList()..sort();
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(ignoredWebUrls: nextIgnored),
    );
    final cur = runtimeFor(serverId);
    _runtime[serverId] = cur.copyWith(
      healthCheckResults: cur.healthCheckResults
          .where((r) => !(r.rule.autoDetected && r.rule.name.toLowerCase() == clean))
          .toList(),
    );
    _syncTrayAndNotifications(notifyNew: false);
    _safeNotify();
  }

  /// Restaura todas las webs autodetectadas previamente ignoradas en este servidor.
  Future<void> restoreIgnoredWebsites(String serverId) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig ?? const MonitoringConfig();
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(ignoredWebUrls: const []),
    );
    unawaited(runHealthChecks(serverId));
  }

  Future<HealthCheckResult> probeHealthCheck(
    String serverId,
    HealthCheckRule rule,
  ) async {
    final server = _findServer(serverId);
    if (server == null) {
      throw Exception('Servidor no encontrado');
    }
    return _healthChecks.runSingle(server, rule);
  }

  Future<void> addHealthCheckRules(
    String serverId,
    List<HealthCheckRule> rules,
  ) async {
    if (rules.isEmpty) return;
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig ?? const MonitoringConfig();
    final existingTargets = cfg.healthChecks
        .map((h) => h.target.trim().toLowerCase())
        .toSet();
    final toAdd = rules
        .where((r) => !existingTargets.contains(r.target.trim().toLowerCase()))
        .toList();
    if (toAdd.isEmpty) return;
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(
        healthChecks: [...cfg.healthChecks, ...toAdd],
      ),
    );
    unawaited(runHealthChecks(serverId));
  }

  Future<void> upsertHealthCheckRule(
    String serverId,
    HealthCheckRule rule,
  ) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig ?? const MonitoringConfig();
    final list = [...cfg.healthChecks];
    final idx = list.indexWhere((h) => h.id == rule.id);
    if (idx >= 0) {
      list[idx] = rule;
    } else {
      list.add(rule);
    }
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(healthChecks: list),
    );
    unawaited(runHealthChecks(serverId));
  }

  Future<void> removeHealthCheckRule(String serverId, String ruleId) async {
    final srv = _findServer(serverId);
    if (srv == null) return;
    final cfg = srv.monitoringConfig;
    if (cfg == null) return;
    final list = cfg.healthChecks.where((h) => h.id != ruleId).toList();
    await updateServerMonitoring(
      serverId,
      monitoringConfig: cfg.copyWith(healthChecks: list),
    );
    unawaited(runHealthChecks(serverId));
  }

  Future<void> _handleHostKeyObserved(
    String serverId,
    String fingerprint,
    String keyType,
  ) async {
    if (_disposed) return;
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];
    if (srv.sshHostKeyFingerprint == fingerprint) return;
    _servers = [
      for (int i = 0; i < _servers.length; i++)
        if (i == idx)
          srv.copyWith(
            sshHostKeyFingerprint: fingerprint,
            sshHostKeyType: keyType,
            sshHostKeySeenAt: _clock(),
          )
        else
          _servers[i],
    ];
    await _persist();
    _logEvent(
      srv.name,
      'Huella SSH registrada (TOFU): $fingerprint ($keyType)',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
  }

  void _handleHostKeyMismatch(HostKeyMismatchException mismatch) {
    if (_disposed) return;
    _runtime[mismatch.serverId] = runtimeFor(mismatch.serverId).copyWith(
      isRefreshing: false,
      isOnline: false,
      lastError: mismatch.toString(),
      hostKeyMismatch: mismatch,
    );
    final srv = _findServer(mismatch.serverId);
    if (srv != null) {
      _logEvent(
        srv.name,
        'ALERTA SEGURIDAD SSH: Huella de host cambiada (${mismatch.actualFingerprint})',
        severity: ActivitySeverity.critical,
      );
    }
    _syncTrayAndNotifications(notifyNew: true);
    _safeNotify();
  }

  /// Acepta explícitamente la nueva huella SSH tras confirmación del administrador.
  Future<void> acceptNewHostKey(String serverId) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      await _remoteClient!.acceptHostKey(serverId);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final mismatch = runtimeFor(serverId).hostKeyMismatch;
    final srv = _servers[idx];
    _ssh.disconnect(serverId);
    if (mismatch != null) {
      _servers = [
        for (int i = 0; i < _servers.length; i++)
          if (i == idx)
            srv.copyWith(
              sshHostKeyFingerprint: mismatch.actualFingerprint,
              sshHostKeyType: mismatch.keyType,
              sshHostKeySeenAt: _clock(),
            )
          else
            _servers[i],
      ];
      _logEvent(
        srv.name,
        'Nueva huella SSH aceptada por el administrador: ${mismatch.actualFingerprint}',
        severity: ActivitySeverity.warning,
      );
    } else {
      _servers = [
        for (int i = 0; i < _servers.length; i++)
          if (i == idx) srv.copyWith(clearSshHostKey: true) else _servers[i],
      ];
    }
    _runtime[serverId] = runtimeFor(serverId).copyWith(
      clearHostKeyMismatch: true,
      clearLastError: true,
    );
    await _persist();
    _safeNotify();
    unawaited(refreshServer(serverId, includeModules: true));
  }

  /// Borra la huella SSH almacenada para volver a registrarla en la próxima conexión (TOFU).
  Future<void> clearHostKeyFingerprint(String serverId) async {
    final idx = _servers.indexWhere((s) => s.id == serverId);
    if (idx == -1) return;
    final srv = _servers[idx];
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) return;
      final updated = srv.copyWith(clearSshHostKey: true);
      await _remoteClient!.updateServer(updated, clearSshHostKey: true);
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    _ssh.disconnect(serverId);
    _servers = [
      for (int i = 0; i < _servers.length; i++)
        if (i == idx) srv.copyWith(clearSshHostKey: true) else _servers[i],
    ];
    _runtime[serverId] = runtimeFor(serverId).copyWith(
      clearHostKeyMismatch: true,
    );
    await _persist();
    _logEvent(
      srv.name,
      'Huella SSH restablecida (se volverá a registrar en la próxima conexión)',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
  }

  String exportTemplatesJson() => _vault.exportTemplatesJson(_templates);

  Future<int> importTemplatesJson(String rawJson) async {
    final parsed = _vault.parseImportedTemplatesJson(rawJson);
    if (parsed.isEmpty) return 0;
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw StateError(
          'Solo un token ADMIN puede importar plantillas en cucusys-server.',
        );
      }
      for (final t in parsed) {
        await _remoteClient!.upsertTemplate(t);
      }
      await syncRemoteState(notifyNewAlerts: false);
      _logEvent(
        'Plantillas',
        '${parsed.length} plantilla(s) importada(s) en cucusys-server',
        severity: ActivitySeverity.success,
      );
      notifyListeners();
      return parsed.length;
    }
    final existingById = {for (final t in _templates) t.id: t};
    for (final t in parsed) {
      existingById[t.id] = t;
    }
    _templates = existingById.values.toList();
    await _persist();
    _logEvent(
      'Plantillas',
      '${parsed.length} plantilla(s) importada(s) desde JSON',
      severity: ActivitySeverity.success,
    );
    notifyListeners();
    return parsed.length;
  }

  String exportProfilesJson() =>
      _vault.exportProfilesJson(_servers, templates: _templates);

  Future<int> importProfilesJson(String rawJson) async {
    final parsed = _vault.parseImportedProfilesJson(rawJson);
    // Si el JSON también incluye plantillas, importarlas sin duplicar IDs.
    var importedTemplates = <MonitoringTemplate>[];
    try {
      importedTemplates = _vault.parseImportedTemplatesJson(rawJson);
    } catch (_) {
      // El JSON puede contener solo servidores, sin clave "templates".
    }
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw StateError(
          'Solo un token ADMIN puede importar perfiles en cucusys-server.',
        );
      }
      final existingTplIds = _templates.map((t) => t.id).toSet();
      for (final t in importedTemplates) {
        if (!existingTplIds.contains(t.id)) {
          await _remoteClient!.upsertTemplate(t);
        }
      }
      if (parsed.isEmpty) {
        if (importedTemplates.isNotEmpty) {
          await syncRemoteState(notifyNewAlerts: false);
        }
        return 0;
      }
      for (final s in parsed) {
        await _remoteClient!.addServer(s);
      }
      await syncRemoteState(notifyNewAlerts: false);
      _logEvent(
        'Importación remota',
        '${parsed.length} servidor(es) desde JSON',
        severity: ActivitySeverity.success,
      );
      notifyListeners();
      return parsed.length;
    }
    if (importedTemplates.isNotEmpty) {
      final byId = {for (final t in _templates) t.id: t};
      for (final t in importedTemplates) {
        byId.putIfAbsent(t.id, () => t);
      }
      _templates = byId.values.toList();
    }
    if (parsed.isEmpty) return 0;
    _servers = [..._servers, ...parsed];
    await _persist();
    _logEvent(
      'Importación',
      '${parsed.length} servidor(es) desde JSON',
      severity: ActivitySeverity.success,
    );
    notifyListeners();
    return parsed.length;
  }

  Future<void> refreshAllServers({bool includeModules = false}) async {
    if (_disposed) return;
    if (isMonitorMode) {
      if (canAdminister && _remoteClient != null) {
        try {
          await _remoteClient!.triggerRefreshAll(
            includeModules: includeModules,
          );
        } catch (_) {}
      }
      await syncRemoteState(notifyNewAlerts: true);
      return;
    }
    if (_servers.isEmpty) return;
    final activeServers = _servers.where((s) => !s.monitoringPaused).toList();
    if (activeServers.isEmpty) return;
    await Future.wait(
      activeServers.map(
        (s) => refreshServer(s.id, includeModules: includeModules),
      ),
    );
    if (_disposed) return;
    _recordTimelineSample();
  }

  Future<void> refreshServer(
    String serverId, {
    bool includeModules = false,
    bool force = false,
  }) async {
    if (_disposed) return;
    if (isMonitorMode) {
      if (canAdminister && _remoteClient != null) {
        try {
          await _remoteClient!.triggerRefreshServer(
            serverId,
            includeModules: includeModules,
          );
        } catch (_) {}
      }
      await syncRemoteState(notifyNewAlerts: true);
      return;
    }
    final server = _findServer(serverId);
    if (server == null) return;
    if (server.monitoringPaused && !force) return;

    _runtime[serverId] = runtimeFor(serverId).copyWith(
      isRefreshing: true,
      clearLastError: true,
    );
    _safeNotify();

    try {
      final policy = effectivePolicyFor(server);
      final metrics = await _inspector.collectMetrics(
        server,
        watchedProcesses: policy.activeProcesses,
      );
      if (_disposed) return;
      // Si se pausó mientras estaba en vuelo, descartar el cambio de estado de alerta.
      final latestServer = _findServer(serverId);
      if (latestServer == null || (latestServer.monitoringPaused && !force)) {
        _runtime[serverId] = runtimeFor(serverId).copyWith(isRefreshing: false);
        _safeNotify();
        return;
      }
      final prevState = runtimeFor(serverId);
      final prevOnline = prevState.isOnline;
      final cutoff = metrics.collectedAt.subtract(const Duration(minutes: 60));
      final nextCpuHistory = [
        ...prevState.cpuHistory.where((s) => !s.timestamp.isBefore(cutoff)),
        CpuSample(
          timestamp: metrics.collectedAt,
          cpuPercent: metrics.cpuUsagePercent,
        ),
      ];
      if (nextCpuHistory.length > 240) {
        nextCpuHistory.removeRange(0, nextCpuHistory.length - 240);
      }
      _runtime[serverId] = prevState.copyWith(
        isRefreshing: false,
        isOnline: true,
        metrics: metrics,
        cpuHistory: nextCpuHistory,
        clearLastError: true,
        clearHostKeyMismatch: true,
      );
      if (prevOnline != true) {
        _logEvent(
          server.name,
          'Conectado (${metrics.latencyMs} ms)',
          severity: ActivitySeverity.success,
        );
      }
      _recordFlappingCycleForServer(server);
      _syncTrayAndNotifications(notifyNew: true);
      if (!isMonitorMode) {
        _maybeTriggerScheduledAutoUpdate(latestServer, metrics);
      }
      if (effectiveHealthChecksFor(server).isNotEmpty) {
        unawaited(runHealthChecks(serverId));
      }
      if (includeModules) {
        unawaited(loadModules(serverId));
      }
    } on HostKeyMismatchException catch (mm) {
      if (_disposed) return;
      _handleHostKeyMismatch(mm);
    } catch (e) {
      if (_disposed) return;
      final latestServer = _findServer(serverId);
      if (latestServer != null && latestServer.monitoringPaused && !force) {
        _runtime[serverId] = runtimeFor(serverId).copyWith(isRefreshing: false);
        _safeNotify();
        return;
      }
      final msg = _cleanError(e);
      _runtime[serverId] = runtimeFor(serverId).copyWith(
        isRefreshing: false,
        isOnline: false,
        lastError: msg,
      );
      _logEvent(
        server.name,
        'Error SSH: $msg',
        severity: ActivitySeverity.critical,
      );
      _recordFlappingCycleForServer(server);
      _syncTrayAndNotifications(notifyNew: true);
    }
    _safeNotify();
  }

  Future<void> loadModules(String serverId, {bool force = false}) async {
    if (_disposed) return;
    if (isMonitorMode) {
      if (canAdminister && _remoteClient != null) {
        try {
          await _remoteClient!.triggerRefreshServer(
            serverId,
            includeModules: true,
            wait: true,
          );
        } catch (_) {}
      }
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final server = _findServer(serverId);
    if (server == null) return;
    if (server.monitoringPaused && !force) return;

    _runtime[serverId] = runtimeFor(serverId).copyWith(modulesLoading: true);
    _safeNotify();

    final policy = effectivePolicyFor(server);
    final effectiveServer = server.copyWith(
      pinnedServices: policy.effectivePinnedServices,
    );
    final modules = modulesForServer(server);
    final results = <String, ModuleInspectionResult>{};

    await Future.wait(
      modules.map((mod) async {
        try {
          final res = await mod.inspect(effectiveServer, _ssh);
          results[mod.id] = res;
        } catch (e) {
          results[mod.id] =
              ModuleInspectionResult.failed(mod.id, _cleanError(e));
        }
      }),
    );

    if (_disposed) return;
    _runtime[serverId] = runtimeFor(serverId).copyWith(
      modulesLoading: false,
      moduleResults: results,
    );
    _recordFlappingCycleForServer(server);
    _syncTrayAndNotifications(notifyNew: true);
    if (policy.autoDetectWebsites &&
        effectiveHealthChecksFor(server).isNotEmpty) {
      unawaited(runHealthChecks(serverId));
    }
    _safeNotify();
  }

  Future<void> refreshSingleModule(String serverId, String moduleId) async {
    if (isMonitorMode) {
      if (canAdminister && _remoteClient != null) {
        try {
          await _remoteClient!.triggerRefreshServer(
            serverId,
            includeModules: true,
            wait: true,
          );
        } catch (_) {}
      }
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final server = _findServer(serverId);
    final mod = moduleRegistry.byId(moduleId);
    if (server == null || mod == null) return;

    try {
      final policy = effectivePolicyFor(server);
      final effectiveServer = server.copyWith(
        pinnedServices: policy.effectivePinnedServices,
      );
      final res = await mod.inspect(effectiveServer, _ssh);
      final map = Map<String, ModuleInspectionResult>.from(
        runtimeFor(serverId).moduleResults,
      );
      map[moduleId] = res;
      _runtime[serverId] = runtimeFor(serverId).copyWith(moduleResults: map);
      _syncTrayAndNotifications(notifyNew: true);
      notifyListeners();
    } catch (e) {
      _logEvent(
        server.name,
        'Error módulo ${mod.name}: ${_cleanError(e)}',
        severity: ActivitySeverity.warning,
      );
      notifyListeners();
    }
  }

  Future<void> loadServices(String serverId) async {
    if (isMonitorMode) {
      if (canAdminister && _remoteClient != null) {
        try {
          await _remoteClient!.triggerRefreshServer(
            serverId,
            includeModules: false,
            wait: true,
          );
        } catch (_) {}
      }
      await syncRemoteState(notifyNewAlerts: false);
      return;
    }
    final server = _findServer(serverId);
    if (server == null) return;

    _runtime[serverId] = runtimeFor(serverId).copyWith(
      servicesLoading: true,
      clearServicesError: true,
    );
    notifyListeners();

    try {
      final list = await _inspector.listServices(server);
      _runtime[serverId] = runtimeFor(serverId).copyWith(
        servicesLoading: false,
        services: list,
        isOnline: true,
        clearServicesError: true,
      );
    } catch (e) {
      _runtime[serverId] = runtimeFor(serverId).copyWith(
        servicesLoading: false,
        servicesError: _cleanError(e),
      );
    }
    notifyListeners();
  }

  Future<CommandResult> controlService(
    String serverId,
    String unit,
    String action,
  ) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Acción denegada en modo monitor (solo lectura)');
      }
      final res = await _remoteClient!.controlService(serverId, unit, action);
      unawaited(syncRemoteState(notifyNewAlerts: false));
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    final res = await _inspector.controlService(server, unit, action);
    _logEvent(
      server.name,
      'systemctl $action $unit → ${res.isSuccess ? "OK" : "error"}',
      severity:
          res.isSuccess ? ActivitySeverity.success : ActivitySeverity.critical,
    );
    unawaited(loadServices(serverId));
    unawaited(refreshServer(serverId));
    return res;
  }

  Future<String> fetchServiceLogs(
    String serverId,
    String unit, {
    int lines = 150,
  }) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Los logs de servicio requieren rol admin');
      }
      return _remoteClient!.fetchServiceLogs(serverId, unit, lines: lines);
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    return _inspector.fetchServiceLogs(server, unit, lines: lines);
  }

  Future<CommandResult> runAdHocCommand(
    String serverId,
    String command, {
    bool withSudo = false,
  }) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('La ejecución de comandos requiere rol admin');
      }
      return _remoteClient!.runCommand(serverId, command, withSudo: withSudo);
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    return _ssh.runCommand(
      server,
      command,
      withSudo: withSudo,
      timeout: const Duration(seconds: 30),
    );
  }

  Stream<String> streamRemoteCommand(
    String serverId,
    String command, {
    bool withSudo = false,
  }) {
    if (isMonitorMode) {
      final client = _remoteClient;
      if (client == null) {
        return Stream<String>.error(Exception('No conectado a cucusys-server'));
      }
      // Si es streaming de un log bajo /var/log/ (Tráfico Live), usar el WebSocket dedicado
      final logMatch = RegExp(r'(/var/log/[^\s"'"'"']+)').firstMatch(command);
      if (logMatch != null) {
        return client.streamRemoteLog(serverId, logMatch.group(1)!);
      }
      return Stream<String>.error(
        Exception('Streaming arbitrario no disponible en Modo Monitor'),
      );
    }
    final server = _findServer(serverId);
    if (server == null) {
      return Stream<String>.error(Exception('Servidor no encontrado'));
    }
    return _ssh.streamCommand(server, command, withSudo: withSudo);
  }

  /// Inicia la actualización de paquetes pendientes del servidor en streaming en vivo.
  Stream<String> streamSystemUpgrade(String serverId) {
    if (isMonitorMode) {
      final client = _remoteClient;
      if (!canAdminister || client == null) {
        return Stream<String>.error(
          Exception('Aplicar actualizaciones requiere rol admin'),
        );
      }
      return (() async* {
        final r = await client.applyUpdates(serverId);
        if (r.stdout.isNotEmpty) yield r.stdout;
        if (r.stderr.isNotEmpty) yield '\n${r.stderr}';
        if (!r.stdout.contains('CUCUSYS_UPGRADE_EXIT:')) {
          yield '\nCUCUSYS_UPGRADE_EXIT:${r.exitCode}\n';
        }
      })();
    }
    final server = _findServer(serverId);
    if (server == null) {
      return Stream<String>.error(Exception('Servidor no encontrado'));
    }
    _logEvent(
      server.name,
      'Iniciando aplicación de actualizaciones del sistema…',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
    return _inspector.streamSystemUpgrade(server);
  }

  final Set<String> _autoUpdatingServers = <String>{};
  final Map<String, DateTime> _lastAutoUpdateByServer = <String, DateTime>{};

  /// Indica si un servidor tiene aviso activo de actualizaciones (umbral de
  /// paquetes pendientes o demasiados días sin actualizar).
  bool serverHasUpdatesAlert(String serverId) {
    final srv = _findServer(serverId);
    if (srv == null || srv.monitoringPaused) return false;
    final st = runtimeFor(serverId);
    final m = st.metrics;
    if (m == null) return false;
    final pending = m.updatesAvailable ?? 0;
    if (pending <= 0) return false;
    final exceedsCount = _settings.updatesWarningThreshold > 0 &&
        pending > _settings.updatesWarningThreshold &&
        !isAlertMuted(serverId, 'updates:pending');
    final days = m.daysSinceLastUpdate;
    final exceedsDays = _settings.updatesMaxDaysWithoutUpdate > 0 &&
        days != null &&
        days >= _settings.updatesMaxDaysWithoutUpdate &&
        !isAlertMuted(serverId, 'updates:stale');
    return exceedsCount || exceedsDays;
  }

  /// Aplica actualizaciones del sistema en un servidor (modo local o remoto)
  /// y devuelve el resultado consolidado. Útil para lotes globales y auto-updates.
  Future<CommandResult> applySystemUpdatesOnce(String serverId) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('Se requiere rol admin para aplicar actualizaciones');
      }
      final res = await _remoteClient!.applyUpdates(serverId);
      await syncRemoteState(notifyNewAlerts: false);
      return res;
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    _logEvent(
      server.name,
      'Iniciando aplicación de actualizaciones del sistema…',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
    final buf = StringBuffer();
    try {
      await for (final chunk in _inspector.streamSystemUpgrade(server)) {
        buf.write(chunk);
      }
      final out = buf.toString();
      final exitMatch = RegExp(r'CUCUSYS_UPGRADE_EXIT:(\d+)').firstMatch(out);
      final exitCode =
          exitMatch != null ? (int.tryParse(exitMatch.group(1)!) ?? 0) : 0;
      final ok = exitCode == 0;
      await onSystemUpgradeCompleted(
        serverId,
        success: ok,
        exitCode: exitCode,
      );
      return CommandResult(
        stdout: out,
        stderr: ok ? '' : 'Código de salida $exitCode',
        exitCode: exitCode,
        latencyMs: 0,
      );
    } catch (e) {
      await onSystemUpgradeCompleted(serverId, success: false, exitCode: 1);
      return CommandResult(
        stdout: buf.toString(),
        stderr: e.toString(),
        exitCode: 1,
        latencyMs: 0,
      );
    }
  }

  void _maybeTriggerScheduledAutoUpdate(
    ServerProfile server,
    ServerMetrics metrics,
  ) {
    if (_disposed || isMonitorMode || _autoUpdatingServers.contains(server.id)) {
      return;
    }
    final nowLocal = DateTime.now();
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
    unawaited(_runLocalScheduledAutoUpdate(server, metrics.updatesAvailable ?? 0));
  }

  Future<void> _runLocalScheduledAutoUpdate(
    ServerProfile server,
    int pendingCount,
  ) async {
    _logEvent(
      server.name,
      'Auto-actualización programada iniciada ($pendingCount disponibles · ventana ${server.autoUpdateWindowLabel})',
      severity: ActivitySeverity.info,
    );
    _safeNotify();
    try {
      await applySystemUpdatesOnce(server.id);
    } finally {
      _autoUpdatingServers.remove(server.id);
    }
  }

  /// Registra el resultado de aplicar actualizaciones y refresca las métricas del servidor.
  Future<void> onSystemUpgradeCompleted(
    String serverId, {
    required bool success,
    int? exitCode,
  }) async {
    final server = _findServer(serverId);
    if (server == null) return;
    _logEvent(
      server.name,
      success
          ? 'Actualizaciones del sistema aplicadas correctamente'
          : 'Error al aplicar actualizaciones (código ${exitCode ?? "?"})',
      severity: success ? ActivitySeverity.success : ActivitySeverity.critical,
    );
    _safeNotify();
    unawaited(refreshServer(serverId, includeModules: true));
  }

  Future<bool> isLocalBinaryAvailable(String binary) =>
      _ssh.isLocalBinaryAvailable(binary);

  Future<void> launchExternalLogstalgia(
    String serverId,
    String remoteLogPath, {
    List<String>? remoteLogPaths,
  }) async {
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    await _ssh.launchExternalLogstalgia(
      server,
      remoteLogPath,
      remoteLogPaths: remoteLogPaths,
    );
  }

  Future<List<SftpEntry>> listDirectory(String serverId, String path) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('El explorador SFTP requiere rol admin');
      }
      return _remoteClient!.listDirectory(serverId, path);
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    return _ssh.listDirectory(server, path);
  }

  Future<String> readRemoteFile(String serverId, String path) async {
    if (isMonitorMode) {
      if (!canAdminister || _remoteClient == null) {
        throw Exception('La lectura de ficheros remotos requiere rol admin');
      }
      return _remoteClient!.readRemoteTextFile(serverId, path);
    }
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    return _ssh.readRemoteTextFile(server, path);
  }

  Future<File> downloadRemoteFile(
    String serverId,
    String remotePath,
    String localDir,
  ) async {
    final server = _findServer(serverId);
    if (server == null) throw Exception('Servidor no encontrado');
    return _ssh.downloadRemoteFile(server, remotePath, localDir);
  }

  Future<void> openSystemSftp(String serverId, {String? remotePath}) async {
    final server = _findServer(serverId);
    if (server == null) return;
    await _ssh.openSystemSftp(server, remotePath: remotePath);
  }

  Future<void> openSystemTerminal(String serverId) async {
    final server = _findServer(serverId);
    if (server == null) return;
    await _ssh.openSystemTerminal(
      server,
      preferredTerminal: _settings.preferredTerminal,
    );
  }

  void _recordTimelineSample() {
    final h = healthSummary;
    final activeTotal = _servers.where((s) => !s.monitoringPaused).length;
    _timeline.add(
      TimelinePoint(
        timestamp: DateTime.now(),
        avgCpuPercent: h.avgCpuPercent,
        onlineCount: h.onlineCount,
        totalCount: activeTotal,
        alertCount: h.totalAlerts,
      ),
    );
    if (_timeline.length > 48) {
      _timeline.removeAt(0);
    }
    _syncTrayAndNotifications(notifyNew: true);
    notifyListeners();
  }

  void _syncTrayAndNotifications({required bool notifyNew}) {
    final alerts = activeAlerts;
    final hasCritical = alerts.any((a) => a.isCritical);
    final status =
        hasCritical ? 'alert' : (alerts.isNotEmpty ? 'warn' : 'ok');
    final h = healthSummary;
    final activeTotal = _servers.length - h.pausedCount;
    final pausedSuffix =
        h.pausedCount > 0 ? ' · ${h.pausedCount} pausado(s)' : '';
    final tooltip = alerts.isEmpty
        ? 'CucuSys · ${h.onlineCount}/$activeTotal online$pausedSuffix · Todo OK'
        : 'CucuSys · ${alerts.length} aviso(s) activo(s) · Salud ${h.score}/100';
    final label = alerts.isEmpty ? '' : '${alerts.length}';

    unawaited(
      _desktop.updateTrayStatus(
        status: status,
        tooltip: tooltip,
        label: label,
        count: alerts.length,
      ),
    );

    final currentById = <String, SystemAlert>{
      for (final a in alerts) '${a.server.id}::${a.key}': a,
    };
    final newlyAppeared = alerts
        .where((a) => !_knownAlertsById.containsKey('${a.server.id}::${a.key}'))
        .toList();

    // Alertas genuinamente resueltas (excluir servidores eliminados/pausados o alertas silenciadas)
    final resolvedAlerts = <SystemAlert>[];
    for (final entry in _knownAlertsById.entries) {
      if (currentById.containsKey(entry.key)) continue;
      final prev = entry.value;
      final srv = _findServer(prev.server.id);
      if (srv == null || srv.monitoringPaused) {
        _notifications.clearServerTracking(prev.server.id);
        continue;
      }
      if (isAlertMuted(prev.server.id, prev.key)) {
        _notifications.clearAlertTracking(prev.server.id, prev.key);
        continue;
      }
      resolvedAlerts.add(prev);
    }

    _knownAlertsById
      ..clear()
      ..addAll(currentById);

    if (notifyNew && _settings.desktopNotifications && newlyAppeared.isNotEmpty) {
      final first = newlyAppeared.first;
      final extra = newlyAppeared.length > 1
          ? ' (+${newlyAppeared.length - 1} más)'
          : '';
      unawaited(
        _desktop.sendDesktopNotification(
          title: first.isCritical
              ? 'Alerta crítica · ${first.server.name}'
              : 'Aviso · ${first.server.name}',
          body: '${first.title}$extra',
          urgent: first.isCritical,
        ),
      );
    } else if (notifyNew &&
        _settings.desktopNotifications &&
        resolvedAlerts.isNotEmpty) {
      final first = resolvedAlerts.first;
      final extra = resolvedAlerts.length > 1
          ? ' (+${resolvedAlerts.length - 1} más)'
          : '';
      unawaited(
        _desktop.sendDesktopNotification(
          title: 'OK / Recuperado · ${first.server.name}',
          body: '${first.title}$extra',
          urgent: false,
        ),
      );
    }

    // En Modo Monitor, cucusys-server ya despacha los canales externos;
    // el cliente solo muestra notificaciones locales de escritorio e icono de bandeja.
    if (isLocalMode && notifyNew && _notificationChannels.any((c) => c.enabled)) {
      if (alerts.isNotEmpty) {
        unawaited(_dispatchExternalNotifications(alerts));
      }
      if (resolvedAlerts.isNotEmpty) {
        unawaited(_dispatchExternalRecoveries(resolvedAlerts));
      }
    }
  }

  Future<void> _dispatchExternalNotifications(List<SystemAlert> alerts) async {
    final report = await _notifications.dispatchAlerts(
      channels: _notificationChannels,
      alerts: alerts,
      nowOverride: _clock(),
    );
    if (_disposed) return;
    if (report.errors.isNotEmpty) {
      _logEvent(
        'Notificaciones',
        'Error enviando aviso externo: ${report.errors.first}',
        severity: ActivitySeverity.warning,
      );
      _safeNotify();
    }
  }

  Future<void> _dispatchExternalRecoveries(
    List<SystemAlert> resolvedAlerts,
  ) async {
    final report = await _notifications.dispatchRecoveries(
      channels: _notificationChannels,
      resolvedAlerts: resolvedAlerts,
    );
    if (_disposed) return;
    if (report.recoveredCount > 0) {
      _logEvent(
        'Notificaciones',
        'Enviados ${report.recoveredCount} aviso(s) de recuperación [OK]',
        severity: ActivitySeverity.success,
      );
      _safeNotify();
    }
    if (report.errors.isNotEmpty) {
      _logEvent(
        'Notificaciones',
        'Error enviando recuperación: ${report.errors.first}',
        severity: ActivitySeverity.warning,
      );
      _safeNotify();
    }
  }

  void _logEvent(
    String source,
    String message, {
    ActivitySeverity severity = ActivitySeverity.info,
  }) {
    _events.insert(
      0,
      ActivityEvent(
        timestamp: DateTime.now(),
        source: source,
        message: message,
        severity: severity,
      ),
    );
    if (_events.length > 60) {
      _events.removeLast();
    }
  }

  ServerProfile? _findServer(String id) {
    for (final s in _servers) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<void> _persist() async {
    if (_disposed) return;
    _mutedAlerts = _mutedAlerts.where((r) => !r.isExpired).toList();
    if (isLocalMode) {
      _snapshotLocalBackup();
    }
    await _vault.saveVault(
      VaultData(
        servers: _localServers,
        settings: _localSettings,
        mutedAlerts: _localMutedAlerts.where((r) => !r.isExpired).toList(),
        templates: _localTemplates,
        notificationChannels: _localNotificationChannels,
        modeConfig: _modeConfig,
      ),
      masterPassword: _activeMasterPassword,
    );
  }

  void _restartAutoRefreshTimer() {
    _autoRefreshTimer?.cancel();
    if (_isLive && isLocalMode && _settings.autoRefreshSeconds > 0) {
      _autoRefreshTimer = Timer.periodic(
        Duration(seconds: _settings.autoRefreshSeconds),
        (_) {
          if (!_isLocked &&
              isLocalMode &&
              !needsModeSelection &&
              _servers.isNotEmpty) {
            unawaited(refreshAllServers());
          }
        },
      );
    }
  }

  String _cleanError(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    return text.length > 260 ? '${text.substring(0, 260)}…' : text;
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _autoRefreshTimer?.cancel();
    _remoteReconnectTimer?.cancel();
    _remoteDebounceTimer?.cancel();
    unawaited(_remoteClient?.dispose());
    _ssh.disposeAll();
    super.dispose();
  }
}
