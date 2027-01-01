import 'monitoring_models.dart';

class AppSettings {
  const AppSettings({
    this.darkMode = true,
    this.autoRefreshSeconds = 30,
    this.preferredTerminal = 'auto',
    this.closeToTray = true,
    this.startWithSystem = false,
    this.startupWindowMode = 'remember',
    this.desktopNotifications = true,
    this.updatesWarningThreshold = 10,
    this.updatesMaxDaysWithoutUpdate = 30,
    this.rebootWarningUptimeDays = 30,
    this.defaultCpuWarningPercent = 85,
    this.defaultCpuCriticalPercent = 95,
    this.defaultCpuEvaluationMode = CpuEvaluationMode.windowAverage,
    this.defaultCpuWindowMinutes = 5,
    this.defaultSwapWarningPercent = 50,
    this.defaultSwapCriticalPercent = 80,
    this.defaultSwapMinAbsoluteMb = 0,
    this.defaultDiskWarningPercent = 82,
    this.defaultDiskCriticalPercent = 92,
    this.defaultInodeWarningPercent = 85,
    this.defaultInodeCriticalPercent = 95,
    this.defaultAntiFlappingCycles = 1,
    this.defaultAutoDetectWebsites = false,
  });

  final bool darkMode;
  final int autoRefreshSeconds;
  final String preferredTerminal;
  final bool closeToTray;
  final bool startWithSystem;

  /// Valores válidos: `remember`, `normal`, `maximized`, `minimized`.
  final String startupWindowMode;
  final bool desktopNotifications;

  /// Avisa en amarillo cuando un servidor supera este número de actualizaciones pendientes (0 = desactivado).
  final int updatesWarningThreshold;

  /// Avisa en amarillo cuando un servidor lleva estos días o más sin actualizar (0 = desactivado).
  final int updatesMaxDaysWithoutUpdate;

  /// Avisa en amarillo cuando requiere reinicio / tiene un kernel nuevo pendiente
  /// y lleva estos días o más encendido sin reiniciar (0 = desactivado).
  final int rebootWarningUptimeDays;

  /// Umbrales predeterminados globales de CPU, SWAP y Disco (nivel 1 de herencia).
  final double defaultCpuWarningPercent;
  final double defaultCpuCriticalPercent;
  final CpuEvaluationMode defaultCpuEvaluationMode;
  final int defaultCpuWindowMinutes;
  final double defaultSwapWarningPercent;
  final double defaultSwapCriticalPercent;
  final int defaultSwapMinAbsoluteMb;
  final double defaultDiskWarningPercent;
  final double defaultDiskCriticalPercent;
  final double defaultInodeWarningPercent;
  final double defaultInodeCriticalPercent;

  /// Número de ciclos consecutivos por encima del umbral antes de escalar alerta (1 = inmediato).
  final int defaultAntiFlappingCycles;

  /// Si es `true`, CucuSys detecta automáticamente webs en Nginx/Apache/Caddy/Let's Encrypt
  /// y comprueba que cada página responda OK (200) extremo a extremo.
  final bool defaultAutoDetectWebsites;

  AppSettings copyWith({
    bool? darkMode,
    int? autoRefreshSeconds,
    String? preferredTerminal,
    bool? closeToTray,
    bool? startWithSystem,
    String? startupWindowMode,
    bool? desktopNotifications,
    int? updatesWarningThreshold,
    int? updatesMaxDaysWithoutUpdate,
    int? rebootWarningUptimeDays,
    double? defaultCpuWarningPercent,
    double? defaultCpuCriticalPercent,
    CpuEvaluationMode? defaultCpuEvaluationMode,
    int? defaultCpuWindowMinutes,
    double? defaultSwapWarningPercent,
    double? defaultSwapCriticalPercent,
    int? defaultSwapMinAbsoluteMb,
    double? defaultDiskWarningPercent,
    double? defaultDiskCriticalPercent,
    double? defaultInodeWarningPercent,
    double? defaultInodeCriticalPercent,
    int? defaultAntiFlappingCycles,
    bool? defaultAutoDetectWebsites,
  }) {
    return AppSettings(
      darkMode: darkMode ?? this.darkMode,
      autoRefreshSeconds: autoRefreshSeconds ?? this.autoRefreshSeconds,
      preferredTerminal: preferredTerminal ?? this.preferredTerminal,
      closeToTray: closeToTray ?? this.closeToTray,
      startWithSystem: startWithSystem ?? this.startWithSystem,
      startupWindowMode: startupWindowMode ?? this.startupWindowMode,
      desktopNotifications: desktopNotifications ?? this.desktopNotifications,
      updatesWarningThreshold:
          updatesWarningThreshold ?? this.updatesWarningThreshold,
      updatesMaxDaysWithoutUpdate:
          updatesMaxDaysWithoutUpdate ?? this.updatesMaxDaysWithoutUpdate,
      rebootWarningUptimeDays:
          rebootWarningUptimeDays ?? this.rebootWarningUptimeDays,
      defaultCpuWarningPercent:
          defaultCpuWarningPercent ?? this.defaultCpuWarningPercent,
      defaultCpuCriticalPercent:
          defaultCpuCriticalPercent ?? this.defaultCpuCriticalPercent,
      defaultCpuEvaluationMode:
          defaultCpuEvaluationMode ?? this.defaultCpuEvaluationMode,
      defaultCpuWindowMinutes:
          defaultCpuWindowMinutes ?? this.defaultCpuWindowMinutes,
      defaultSwapWarningPercent:
          defaultSwapWarningPercent ?? this.defaultSwapWarningPercent,
      defaultSwapCriticalPercent:
          defaultSwapCriticalPercent ?? this.defaultSwapCriticalPercent,
      defaultSwapMinAbsoluteMb:
          defaultSwapMinAbsoluteMb ?? this.defaultSwapMinAbsoluteMb,
      defaultDiskWarningPercent:
          defaultDiskWarningPercent ?? this.defaultDiskWarningPercent,
      defaultDiskCriticalPercent:
          defaultDiskCriticalPercent ?? this.defaultDiskCriticalPercent,
      defaultInodeWarningPercent:
          defaultInodeWarningPercent ?? this.defaultInodeWarningPercent,
      defaultInodeCriticalPercent:
          defaultInodeCriticalPercent ?? this.defaultInodeCriticalPercent,
      defaultAntiFlappingCycles:
          defaultAntiFlappingCycles ?? this.defaultAntiFlappingCycles,
      defaultAutoDetectWebsites:
          defaultAutoDetectWebsites ?? this.defaultAutoDetectWebsites,
    );
  }

  Map<String, dynamic> toJson() => {
        'darkMode': darkMode,
        'autoRefreshSeconds': autoRefreshSeconds,
        'preferredTerminal': preferredTerminal,
        'closeToTray': closeToTray,
        'startWithSystem': startWithSystem,
        'startupWindowMode': startupWindowMode,
        'desktopNotifications': desktopNotifications,
        'updatesWarningThreshold': updatesWarningThreshold,
        'updatesMaxDaysWithoutUpdate': updatesMaxDaysWithoutUpdate,
        'rebootWarningUptimeDays': rebootWarningUptimeDays,
        'defaultCpuWarningPercent': defaultCpuWarningPercent,
        'defaultCpuCriticalPercent': defaultCpuCriticalPercent,
        'defaultCpuEvaluationMode': defaultCpuEvaluationMode.wireValue,
        'defaultCpuWindowMinutes': defaultCpuWindowMinutes,
        'defaultSwapWarningPercent': defaultSwapWarningPercent,
        'defaultSwapCriticalPercent': defaultSwapCriticalPercent,
        'defaultSwapMinAbsoluteMb': defaultSwapMinAbsoluteMb,
        'defaultDiskWarningPercent': defaultDiskWarningPercent,
        'defaultDiskCriticalPercent': defaultDiskCriticalPercent,
        'defaultInodeWarningPercent': defaultInodeWarningPercent,
        'defaultInodeCriticalPercent': defaultInodeCriticalPercent,
        'defaultAntiFlappingCycles': defaultAntiFlappingCycles,
        'defaultAutoDetectWebsites': defaultAutoDetectWebsites,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final cpuWarn =
        ((json['defaultCpuWarningPercent'] as num?)?.toDouble() ?? 85)
            .clamp(1.0, 100.0);
    final cpuCrit =
        ((json['defaultCpuCriticalPercent'] as num?)?.toDouble() ?? 95)
            .clamp(cpuWarn, 100.0);
    final swapWarn =
        ((json['defaultSwapWarningPercent'] as num?)?.toDouble() ?? 50)
            .clamp(1.0, 100.0);
    final swapCrit =
        ((json['defaultSwapCriticalPercent'] as num?)?.toDouble() ?? 80)
            .clamp(swapWarn, 100.0);
    final diskWarn =
        ((json['defaultDiskWarningPercent'] as num?)?.toDouble() ?? 82)
            .clamp(1.0, 100.0);
    final diskCrit =
        ((json['defaultDiskCriticalPercent'] as num?)?.toDouble() ?? 92)
            .clamp(diskWarn, 100.0);
    final inodeWarn =
        ((json['defaultInodeWarningPercent'] as num?)?.toDouble() ?? 85)
            .clamp(1.0, 100.0);
    final inodeCrit =
        ((json['defaultInodeCriticalPercent'] as num?)?.toDouble() ?? 95)
            .clamp(inodeWarn, 100.0);

    return AppSettings(
      darkMode: (json['darkMode'] as bool?) ?? true,
      autoRefreshSeconds:
          ((json['autoRefreshSeconds'] as num?)?.toInt() ?? 30).clamp(0, 86400),
      preferredTerminal: (json['preferredTerminal'] as String?) ?? 'auto',
      closeToTray: (json['closeToTray'] as bool?) ?? true,
      startWithSystem: (json['startWithSystem'] as bool?) ?? false,
      startupWindowMode: (json['startupWindowMode'] as String?) ?? 'remember',
      desktopNotifications: (json['desktopNotifications'] as bool?) ?? true,
      updatesWarningThreshold:
          ((json['updatesWarningThreshold'] as num?)?.toInt() ?? 10)
              .clamp(0, 9999),
      updatesMaxDaysWithoutUpdate:
          ((json['updatesMaxDaysWithoutUpdate'] as num?)?.toInt() ?? 30)
              .clamp(0, 3650),
      rebootWarningUptimeDays:
          ((json['rebootWarningUptimeDays'] as num?)?.toInt() ?? 30)
              .clamp(0, 3650),
      defaultCpuWarningPercent: cpuWarn,
      defaultCpuCriticalPercent: cpuCrit,
      defaultCpuEvaluationMode: CpuEvaluationMode.fromWire(
        json['defaultCpuEvaluationMode'] as String?,
      ),
      defaultCpuWindowMinutes:
          ((json['defaultCpuWindowMinutes'] as num?)?.toInt() ?? 5)
              .clamp(1, 60),
      defaultSwapWarningPercent: swapWarn,
      defaultSwapCriticalPercent: swapCrit,
      defaultSwapMinAbsoluteMb:
          ((json['defaultSwapMinAbsoluteMb'] as num?)?.toInt() ?? 0)
              .clamp(0, 1048576),
      defaultDiskWarningPercent: diskWarn,
      defaultDiskCriticalPercent: diskCrit,
      defaultInodeWarningPercent: inodeWarn,
      defaultInodeCriticalPercent: inodeCrit,
      defaultAntiFlappingCycles:
          ((json['defaultAntiFlappingCycles'] as num?)?.toInt() ?? 1)
              .clamp(1, 20),
      defaultAutoDetectWebsites:
          (json['defaultAutoDetectWebsites'] as bool?) ?? false,
    );
  }
}
