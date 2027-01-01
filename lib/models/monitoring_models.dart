import 'dart:math' as math;

import 'app_settings.dart';
import 'server_metrics.dart';
import 'server_profile.dart';

/// Estado homogéneo de monitorización en toda la herramienta.
enum MonitorSeverity {
  ok('OK'),
  warning('WARNING'),
  critical('CRITICAL');

  const MonitorSeverity(this.label);
  final String label;

  bool get isOk => this == MonitorSeverity.ok;
  bool get isWarning => this == MonitorSeverity.warning;
  bool get isCritical => this == MonitorSeverity.critical;
}

/// Modo de evaluación del uso de CPU para alertas.
enum CpuEvaluationMode {
  windowAverage('window_average', 'Media temporal (ventana deslizante)'),
  realtime('realtime', 'Tiempo real (última muestra)');

  const CpuEvaluationMode(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static CpuEvaluationMode fromWire(String? value) {
    return CpuEvaluationMode.values.firstWhere(
      (m) => m.wireValue == value,
      orElse: () => CpuEvaluationMode.windowAverage,
    );
  }
}

/// Regla para monitorizar un proceso personalizado en un servidor Linux.
class ProcessMonitorRule {
  const ProcessMonitorRule({
    required this.id,
    required this.name,
    required this.pattern,
    this.matchFullCommand = true,
    this.minInstances = 1,
    this.maxInstances,
    this.criticalWhenZero = false,
    this.enabled = true,
  });

  final String id;
  final String name;

  /// Patrón para `pgrep -f` (si [matchFullCommand] es true) o nombre exacto para `pgrep -x`.
  final String pattern;
  final bool matchFullCommand;
  final int minInstances;

  /// Si es `null`, no hay límite superior. Si `maxInstances == minInstances`, exige número exacto.
  final int? maxInstances;

  /// Si es `true` y [minInstances] > 0, caer a 0 instancias genera estado `CRITICAL` en lugar de `WARNING`.
  final bool criticalWhenZero;
  final bool enabled;

  String get expectedRangeLabel {
    if (maxInstances == null) {
      return '≥ $minInstances';
    }
    if (maxInstances == minInstances) {
      return '$minInstances exacto${minInstances == 1 ? '' : 's'}';
    }
    return '$minInstances..$maxInstances';
  }

  String get matchModeLabel =>
      matchFullCommand ? 'Comando (pgrep -f)' : 'Binario exacto (pgrep -x)';

  /// Evalúa el estado homogéneo según las reglas de CucuSys:
  /// - `CRITICAL`: `actual == 0` con [criticalWhenZero] activo (si `min > 0`), o `actual > max`.
  /// - `WARNING`: `actual < min`.
  /// - `OK`: `min <= actual <= max` (o `actual >= min` si `max == null`).
  MonitorSeverity evaluate(int actualCount) {
    if (!enabled) return MonitorSeverity.ok;
    if (actualCount <= 0 && minInstances > 0 && criticalWhenZero) {
      return MonitorSeverity.critical;
    }
    if (maxInstances != null && actualCount > maxInstances!) {
      return MonitorSeverity.critical;
    }
    if (actualCount < minInstances) {
      return MonitorSeverity.warning;
    }
    return MonitorSeverity.ok;
  }

  ProcessMonitorRule copyWith({
    String? id,
    String? name,
    String? pattern,
    bool? matchFullCommand,
    int? minInstances,
    int? maxInstances,
    bool clearMaxInstances = false,
    bool? criticalWhenZero,
    bool? enabled,
  }) {
    return ProcessMonitorRule(
      id: id ?? this.id,
      name: name ?? this.name,
      pattern: pattern ?? this.pattern,
      matchFullCommand: matchFullCommand ?? this.matchFullCommand,
      minInstances: minInstances ?? this.minInstances,
      maxInstances:
          clearMaxInstances ? null : (maxInstances ?? this.maxInstances),
      criticalWhenZero: criticalWhenZero ?? this.criticalWhenZero,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'pattern': pattern,
        'matchFullCommand': matchFullCommand,
        'minInstances': minInstances,
        if (maxInstances != null) 'maxInstances': maxInstances,
        'criticalWhenZero': criticalWhenZero,
        'enabled': enabled,
      };

  factory ProcessMonitorRule.fromJson(Map<String, dynamic> json) {
    final min = ((json['minInstances'] as num?)?.toInt() ?? 1).clamp(0, 99999);
    final rawMax = (json['maxInstances'] as num?)?.toInt();
    final maxVal = rawMax != null ? math.max(min, rawMax.clamp(0, 99999)) : null;
    final pat = (json['pattern'] as String?)?.trim() ?? '';
    final label = (json['name'] as String?)?.trim();
    return ProcessMonitorRule(
      id: (json['id'] as String?) ?? generateId('proc'),
      name: (label != null && label.isNotEmpty) ? label : pat,
      pattern: pat,
      matchFullCommand: (json['matchFullCommand'] as bool?) ?? true,
      minInstances: min,
      maxInstances: maxVal,
      criticalWhenZero: (json['criticalWhenZero'] as bool?) ?? false,
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// Conjunto lógico de sistemas de archivos (ej. Pool de Almacenamiento, cabina, volúmenes media).
class FilesystemGroup {
  const FilesystemGroup({
    required this.id,
    required this.name,
    this.warningPercent = 82,
    this.criticalPercent = 92,
  });

  final String id;
  final String name;
  final double warningPercent;
  final double criticalPercent;

  FilesystemGroup copyWith({
    String? id,
    String? name,
    double? warningPercent,
    double? criticalPercent,
  }) {
    return FilesystemGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      warningPercent: warningPercent ?? this.warningPercent,
      criticalPercent: criticalPercent ?? this.criticalPercent,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'warningPercent': warningPercent,
        'criticalPercent': criticalPercent,
      };

  factory FilesystemGroup.fromJson(Map<String, dynamic> json) {
    final warn =
        ((json['warningPercent'] as num?)?.toDouble() ?? 82).clamp(1.0, 100.0);
    final crit = ((json['criticalPercent'] as num?)?.toDouble() ?? 92)
        .clamp(warn, 100.0);
    return FilesystemGroup(
      id: (json['id'] as String?) ?? generateId('fsg'),
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : 'Conjunto FS',
      warningPercent: warn,
      criticalPercent: crit,
    );
  }
}

/// Normaliza un punto de montaje para comparaciones consistentes (`/var/vmail/` -> `/var/vmail`).
String normalizeMountPoint(String mount) {
  final trimmed = mount.trim();
  if (trimmed.isEmpty) return '/';
  if (trimmed == '/') return '/';
  var out = trimmed;
  while (out.length > 1 && out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

/// Regla personalizada por punto de montaje (umbrales, inodos, montaje, exclusión o conjunto lógico).
class FilesystemRule {
  const FilesystemRule({
    required this.mountPoint,
    this.warningPercent,
    this.criticalPercent,
    this.inodeWarningPercent,
    this.inodeCriticalPercent,
    this.expectedMounted = false,
    this.alertOnReadOnly = true,
    this.excluded = false,
    this.groupId,
    this.evaluateIndividually = false,
  });

  final String mountPoint;
  final double? warningPercent;
  final double? criticalPercent;
  final double? inodeWarningPercent;
  final double? inodeCriticalPercent;

  /// Si es `true`, genera alerta CRITICAL si este punto de montaje no está montado.
  final bool expectedMounted;

  /// Si es `true`, genera alerta CRITICAL si este FS pasa a solo lectura (`ro`) en `/proc/mounts`.
  final bool alertOnReadOnly;
  final bool excluded;

  /// Si es no nulo, este FS pertenece al conjunto lógico con este `id`.
  final String? groupId;

  /// Cuando pertenece a un conjunto, por defecto su alerta se evalúa solo a nivel del conjunto.
  /// Activa esto si además quieres alertas individuales para este punto de montaje.
  final bool evaluateIndividually;

  String get normalizedMount => normalizeMountPoint(mountPoint);

  FilesystemRule copyWith({
    String? mountPoint,
    double? warningPercent,
    bool clearWarningPercent = false,
    double? criticalPercent,
    bool clearCriticalPercent = false,
    double? inodeWarningPercent,
    bool clearInodeWarningPercent = false,
    double? inodeCriticalPercent,
    bool clearInodeCriticalPercent = false,
    bool? expectedMounted,
    bool? alertOnReadOnly,
    bool? excluded,
    String? groupId,
    bool clearGroupId = false,
    bool? evaluateIndividually,
  }) {
    return FilesystemRule(
      mountPoint: mountPoint ?? this.mountPoint,
      warningPercent:
          clearWarningPercent ? null : (warningPercent ?? this.warningPercent),
      criticalPercent: clearCriticalPercent
          ? null
          : (criticalPercent ?? this.criticalPercent),
      inodeWarningPercent: clearInodeWarningPercent
          ? null
          : (inodeWarningPercent ?? this.inodeWarningPercent),
      inodeCriticalPercent: clearInodeCriticalPercent
          ? null
          : (inodeCriticalPercent ?? this.inodeCriticalPercent),
      expectedMounted: expectedMounted ?? this.expectedMounted,
      alertOnReadOnly: alertOnReadOnly ?? this.alertOnReadOnly,
      excluded: excluded ?? this.excluded,
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      evaluateIndividually: evaluateIndividually ?? this.evaluateIndividually,
    );
  }

  Map<String, dynamic> toJson() => {
        'mountPoint': normalizedMount,
        if (warningPercent != null) 'warningPercent': warningPercent,
        if (criticalPercent != null) 'criticalPercent': criticalPercent,
        if (inodeWarningPercent != null)
          'inodeWarningPercent': inodeWarningPercent,
        if (inodeCriticalPercent != null)
          'inodeCriticalPercent': inodeCriticalPercent,
        'expectedMounted': expectedMounted,
        'alertOnReadOnly': alertOnReadOnly,
        'excluded': excluded,
        if (groupId != null && groupId!.isNotEmpty) 'groupId': groupId,
        'evaluateIndividually': evaluateIndividually,
      };

  factory FilesystemRule.fromJson(Map<String, dynamic> json) {
    final warn = (json['warningPercent'] as num?)?.toDouble().clamp(1.0, 100.0);
    final rawCrit =
        (json['criticalPercent'] as num?)?.toDouble().clamp(1.0, 100.0);
    final crit = (rawCrit != null && warn != null && rawCrit < warn)
        ? warn
        : rawCrit;
    final inodeWarn =
        (json['inodeWarningPercent'] as num?)?.toDouble().clamp(1.0, 100.0);
    final rawInodeCrit =
        (json['inodeCriticalPercent'] as num?)?.toDouble().clamp(1.0, 100.0);
    final inodeCrit =
        (rawInodeCrit != null && inodeWarn != null && rawInodeCrit < inodeWarn)
            ? inodeWarn
            : rawInodeCrit;
    final rawGroup = (json['groupId'] as String?)?.trim();
    return FilesystemRule(
      mountPoint: normalizeMountPoint((json['mountPoint'] as String?) ?? '/'),
      warningPercent: warn,
      criticalPercent: crit,
      inodeWarningPercent: inodeWarn,
      inodeCriticalPercent: inodeCrit,
      expectedMounted: (json['expectedMounted'] as bool?) ?? false,
      alertOnReadOnly: (json['alertOnReadOnly'] as bool?) ?? true,
      excluded: (json['excluded'] as bool?) ?? false,
      groupId: (rawGroup != null && rawGroup.isNotEmpty) ? rawGroup : null,
      evaluateIndividually: (json['evaluateIndividually'] as bool?) ?? false,
    );
  }
}

/// Ventana de mantenimiento recurrente donde las alertas quedan silenciadas automáticamente.
class MaintenanceWindow {
  const MaintenanceWindow({
    required this.id,
    required this.name,
    this.weekdays = const [],
    this.startHour = 2,
    this.startMinute = 0,
    this.endHour = 4,
    this.endMinute = 0,
    this.enabled = true,
  });

  final String id;
  final String name;

  /// Días de la semana ISO (`1` = lunes .. `7` = domingo). Vacío = todos los días.
  final List<int> weekdays;
  final int startHour;
  final int startMinute;
  final int endHour;
  final int endMinute;
  final bool enabled;

  /// Determina si la ventana está activa en el instante [dt], soportando cruces de medianoche.
  bool isActiveAt(DateTime dt) {
    if (!enabled) return false;
    final startTotal = startHour * 60 + startMinute;
    final endTotal = endHour * 60 + endMinute;
    final nowTotal = dt.hour * 60 + dt.minute;

    bool matchesDay(int weekday) =>
        weekdays.isEmpty || weekdays.contains(weekday);

    if (startTotal == endTotal) {
      // Franja de 24h en los días seleccionados
      return matchesDay(dt.weekday);
    }

    if (startTotal < endTotal) {
      return matchesDay(dt.weekday) &&
          nowTotal >= startTotal &&
          nowTotal < endTotal;
    }

    // Cruza medianoche (ej. 23:00 -> 03:00)
    if (nowTotal >= startTotal) {
      return matchesDay(dt.weekday);
    }
    if (nowTotal < endTotal) {
      final prevDay = dt.weekday == DateTime.monday
          ? DateTime.sunday
          : dt.weekday - 1;
      return matchesDay(prevDay);
    }
    return false;
  }

  String get timeRangeLabel {
    String fmt(int h, int m) =>
        '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
    return '${fmt(startHour, startMinute)}–${fmt(endHour, endMinute)}';
  }

  String get scheduleLabel {
    const names = {
      1: 'Lun',
      2: 'Mar',
      3: 'Mié',
      4: 'Jue',
      5: 'Vie',
      6: 'Sáb',
      7: 'Dom',
    };
    final daysStr = weekdays.isEmpty
        ? 'Todos los días'
        : weekdays
            .where((d) => d >= 1 && d <= 7)
            .map((d) => names[d]!)
            .join(', ');
    return '$daysStr · $timeRangeLabel';
  }

  MaintenanceWindow copyWith({
    String? id,
    String? name,
    List<int>? weekdays,
    int? startHour,
    int? startMinute,
    int? endHour,
    int? endMinute,
    bool? enabled,
  }) {
    return MaintenanceWindow(
      id: id ?? this.id,
      name: name ?? this.name,
      weekdays: weekdays ?? this.weekdays,
      startHour: startHour ?? this.startHour,
      startMinute: startMinute ?? this.startMinute,
      endHour: endHour ?? this.endHour,
      endMinute: endMinute ?? this.endMinute,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'weekdays': weekdays,
        'startHour': startHour,
        'startMinute': startMinute,
        'endHour': endHour,
        'endMinute': endMinute,
        'enabled': enabled,
      };

  factory MaintenanceWindow.fromJson(Map<String, dynamic> json) {
    final rawName = (json['name'] as String?)?.trim();
    return MaintenanceWindow(
      id: (json['id'] as String?) ?? generateId('mw'),
      name: (rawName != null && rawName.isNotEmpty) ? rawName : 'Mantenimiento',
      weekdays: (json['weekdays'] as List<dynamic>? ?? const [])
          .map((e) => (e as num).toInt())
          .where((d) => d >= 1 && d <= 7)
          .toSet()
          .toList()
        ..sort(),
      startHour: ((json['startHour'] as num?)?.toInt() ?? 2).clamp(0, 23),
      startMinute: ((json['startMinute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      endHour: ((json['endHour'] as num?)?.toInt() ?? 4).clamp(0, 23),
      endMinute: ((json['endMinute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

enum HealthCheckType {
  http('http', 'HTTP / HTTPS'),
  tcp('tcp', 'Puerto TCP');

  const HealthCheckType(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static HealthCheckType fromWire(String? value) {
    return HealthCheckType.values.firstWhere(
      (t) => t.wireValue == value,
      orElse: () => HealthCheckType.http,
    );
  }
}

/// Comprobación activa HTTP/HTTPS o TCP por servidor o plantilla.
class HealthCheckRule {
  const HealthCheckRule({
    required this.id,
    required this.name,
    required this.type,
    required this.target,
    this.expectedStatusCodes = const [200],
    this.followRedirects = true,
    this.timeoutSeconds = 8,
    this.tlsWarningDays = 20,
    this.tlsCriticalDays = 7,
    this.enabled = true,
    this.autoDetected = false,
    this.discoverySources = const [],
  });

  final String id;
  final String name;
  final HealthCheckType type;

  /// Para HTTP/HTTPS: URL completa (ej. `https://miweb.es/health` o `https://{{host}}`).
  /// Para TCP: `puerto` (usa `server.host`) o `host:puerto` (ej. `5432`, `10.0.0.10:25`).
  final String target;
  final List<int> expectedStatusCodes;

  /// Si es `true` (por defecto), sigue redirecciones 301/302/307/308 para verificar que
  /// la página final realmente responde OK (evitando falsos OK ante un `301 -> 502`).
  final bool followRedirects;
  final int timeoutSeconds;
  final int tlsWarningDays;
  final int tlsCriticalDays;
  final bool enabled;

  /// Indica si esta comprobación fue sintetizada automáticamente al descubrir webs del VPS.
  final bool autoDetected;
  final List<String> discoverySources;

  /// Resuelve marcadores `{{host}}` usando el host del servidor.
  String resolveTarget(String serverHost) {
    final trimmed = target.trim();
    if (trimmed.contains('{{host}}')) {
      return trimmed.replaceAll('{{host}}', serverHost);
    }
    return trimmed;
  }

  HealthCheckRule copyWith({
    String? id,
    String? name,
    HealthCheckType? type,
    String? target,
    List<int>? expectedStatusCodes,
    bool? followRedirects,
    int? timeoutSeconds,
    int? tlsWarningDays,
    int? tlsCriticalDays,
    bool? enabled,
    bool? autoDetected,
    List<String>? discoverySources,
  }) {
    return HealthCheckRule(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      target: target ?? this.target,
      expectedStatusCodes: expectedStatusCodes ?? this.expectedStatusCodes,
      followRedirects: followRedirects ?? this.followRedirects,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
      tlsWarningDays: tlsWarningDays ?? this.tlsWarningDays,
      tlsCriticalDays: tlsCriticalDays ?? this.tlsCriticalDays,
      enabled: enabled ?? this.enabled,
      autoDetected: autoDetected ?? this.autoDetected,
      discoverySources: discoverySources ?? this.discoverySources,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.wireValue,
        'target': target,
        'expectedStatusCodes': expectedStatusCodes,
        'followRedirects': followRedirects,
        'timeoutSeconds': timeoutSeconds,
        'tlsWarningDays': tlsWarningDays,
        'tlsCriticalDays': tlsCriticalDays,
        'enabled': enabled,
      };

  factory HealthCheckRule.fromJson(Map<String, dynamic> json) {
    final type = HealthCheckType.fromWire(json['type'] as String?);
    final rawTarget = (json['target'] as String?)?.trim() ?? '';
    final rawName = (json['name'] as String?)?.trim();
    final codes = (json['expectedStatusCodes'] as List<dynamic>?)
            ?.map((e) => (e as num).toInt())
            .where((c) => c >= 100 && c <= 599)
            .toList() ??
        const [200];
    final tlsWarn =
        ((json['tlsWarningDays'] as num?)?.toInt() ?? 20).clamp(0, 365);
    final tlsCrit =
        ((json['tlsCriticalDays'] as num?)?.toInt() ?? 7).clamp(0, tlsWarn);
    return HealthCheckRule(
      id: (json['id'] as String?) ?? generateId('hc'),
      name: (rawName != null && rawName.isNotEmpty) ? rawName : rawTarget,
      type: type,
      target: rawTarget,
      expectedStatusCodes: codes.isEmpty ? const [200] : codes,
      followRedirects: (json['followRedirects'] as bool?) ?? true,
      timeoutSeconds:
          ((json['timeoutSeconds'] as num?)?.toInt() ?? 8).clamp(1, 60),
      tlsWarningDays: tlsWarn,
      tlsCriticalDays: tlsCrit,
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// Resultado de ejecutar un [HealthCheckRule] HTTP/HTTPS o TCP.
class HealthCheckResult {
  const HealthCheckResult({
    required this.rule,
    required this.resolvedTarget,
    required this.checkedAt,
    required this.status,
    required this.latencyMs,
    this.statusCode,
    this.finalUrl,
    this.redirectCount = 0,
    this.tlsDaysRemaining,
    this.tlsExpiryDate,
    this.errorMessage,
    this.fromTemplate = false,
  });

  final HealthCheckRule rule;
  final String resolvedTarget;
  final DateTime checkedAt;
  final MonitorSeverity status;
  final int latencyMs;
  final int? statusCode;
  final String? finalUrl;
  final int redirectCount;
  final int? tlsDaysRemaining;
  final DateTime? tlsExpiryDate;
  final String? errorMessage;
  final bool fromTemplate;

  bool get isOk => status.isOk;

  String get detailSummary {
    if (errorMessage != null && errorMessage!.isNotEmpty) {
      return errorMessage!;
    }
    final parts = <String>[];
    if (rule.type == HealthCheckType.http) {
      if (statusCode != null) {
        parts.add(
          redirectCount > 0 ? 'HTTP $statusCode ($redirectCount redir.)' : 'HTTP $statusCode',
        );
      }
      parts.add('$latencyMs ms');
      if (tlsDaysRemaining != null) {
        parts.add(
          tlsDaysRemaining! < 0
              ? 'TLS caducado hace ${-tlsDaysRemaining!}d'
              : 'TLS ${tlsDaysRemaining}d',
        );
      }
    } else {
      parts.add('TCP abierto · $latencyMs ms');
    }
    return parts.join(' · ');
  }

  String get alertTitle {
    if (errorMessage != null && errorMessage!.isNotEmpty) {
      return '${rule.name} ($resolvedTarget): $errorMessage';
    }
    if (rule.type == HealthCheckType.http &&
        statusCode != null &&
        !rule.expectedStatusCodes.contains(statusCode)) {
      return '${rule.name}: HTTP $statusCode inesperado (esperado ${rule.expectedStatusCodes.join('/')})';
    }
    if (tlsDaysRemaining != null) {
      if (tlsDaysRemaining! <= 0) {
        return '${rule.name}: certificado TLS caducado ($resolvedTarget)';
      }
      return '${rule.name}: certificado TLS caduca en ${tlsDaysRemaining}d ($resolvedTarget)';
    }
    return '${rule.name}: fallo de comprobación ($resolvedTarget)';
  }

  Map<String, dynamic> toJson() => {
        'rule': rule.toJson(),
        'resolvedTarget': resolvedTarget,
        'checkedAt': checkedAt.toIso8601String(),
        'status': status.name,
        'latencyMs': latencyMs,
        if (statusCode != null) 'statusCode': statusCode,
        if (finalUrl != null) 'finalUrl': finalUrl,
        'redirectCount': redirectCount,
        if (tlsDaysRemaining != null) 'tlsDaysRemaining': tlsDaysRemaining,
        if (tlsExpiryDate != null)
          'tlsExpiryDate': tlsExpiryDate!.toIso8601String(),
        if (errorMessage != null) 'errorMessage': errorMessage,
        'fromTemplate': fromTemplate,
      };

  factory HealthCheckResult.fromJson(Map<String, dynamic> json) =>
      HealthCheckResult(
        rule: HealthCheckRule.fromJson(
          (json['rule'] as Map<String, dynamic>?) ?? const {},
        ),
        resolvedTarget: (json['resolvedTarget'] as String?) ?? '',
        checkedAt:
            DateTime.tryParse((json['checkedAt'] as String?) ?? '') ??
                DateTime.now(),
        status: MonitorSeverity.values.firstWhere(
          (s) => s.name == json['status'],
          orElse: () => MonitorSeverity.ok,
        ),
        latencyMs: (json['latencyMs'] as num?)?.toInt() ?? 0,
        statusCode: (json['statusCode'] as num?)?.toInt(),
        finalUrl: json['finalUrl'] as String?,
        redirectCount: (json['redirectCount'] as num?)?.toInt() ?? 0,
        tlsDaysRemaining: (json['tlsDaysRemaining'] as num?)?.toInt(),
        tlsExpiryDate: json['tlsExpiryDate'] != null
            ? DateTime.tryParse(json['tlsExpiryDate'] as String)
            : null,
        errorMessage: json['errorMessage'] as String?,
        fromTemplate: (json['fromTemplate'] as bool?) ?? false,
      );
}

/// Sobrescritura de umbrales de CPU y modo de evaluación temporal.
class CpuThresholdConfig {
  const CpuThresholdConfig({
    this.warningPercent,
    this.criticalPercent,
    this.evaluationMode,
    this.windowMinutes,
  });

  final double? warningPercent;
  final double? criticalPercent;
  final CpuEvaluationMode? evaluationMode;
  final int? windowMinutes;

  bool get isEmpty =>
      warningPercent == null &&
      criticalPercent == null &&
      evaluationMode == null &&
      windowMinutes == null;

  CpuThresholdConfig copyWith({
    double? warningPercent,
    bool clearWarningPercent = false,
    double? criticalPercent,
    bool clearCriticalPercent = false,
    CpuEvaluationMode? evaluationMode,
    bool clearEvaluationMode = false,
    int? windowMinutes,
    bool clearWindowMinutes = false,
  }) {
    return CpuThresholdConfig(
      warningPercent:
          clearWarningPercent ? null : (warningPercent ?? this.warningPercent),
      criticalPercent: clearCriticalPercent
          ? null
          : (criticalPercent ?? this.criticalPercent),
      evaluationMode:
          clearEvaluationMode ? null : (evaluationMode ?? this.evaluationMode),
      windowMinutes:
          clearWindowMinutes ? null : (windowMinutes ?? this.windowMinutes),
    );
  }

  Map<String, dynamic> toJson() => {
        if (warningPercent != null) 'warningPercent': warningPercent,
        if (criticalPercent != null) 'criticalPercent': criticalPercent,
        if (evaluationMode != null) 'evaluationMode': evaluationMode!.wireValue,
        if (windowMinutes != null) 'windowMinutes': windowMinutes,
      };

  factory CpuThresholdConfig.fromJson(Map<String, dynamic> json) {
    return CpuThresholdConfig(
      warningPercent:
          (json['warningPercent'] as num?)?.toDouble().clamp(1.0, 100.0),
      criticalPercent:
          (json['criticalPercent'] as num?)?.toDouble().clamp(1.0, 100.0),
      evaluationMode: json['evaluationMode'] != null
          ? CpuEvaluationMode.fromWire(json['evaluationMode'] as String?)
          : null,
      windowMinutes: (json['windowMinutes'] as num?)?.toInt().clamp(1, 60),
    );
  }
}

/// Sobrescritura de umbrales de SWAP (% y umbral mínimo absoluto en MB).
class SwapThresholdConfig {
  const SwapThresholdConfig({
    this.warningPercent,
    this.criticalPercent,
    this.minAbsoluteMb,
  });

  final double? warningPercent;
  final double? criticalPercent;

  /// Umbral mínimo absoluto en MB ocupados para que salte la alerta (0 = sin mínimo absoluto).
  final int? minAbsoluteMb;

  bool get isEmpty =>
      warningPercent == null &&
      criticalPercent == null &&
      minAbsoluteMb == null;

  SwapThresholdConfig copyWith({
    double? warningPercent,
    bool clearWarningPercent = false,
    double? criticalPercent,
    bool clearCriticalPercent = false,
    int? minAbsoluteMb,
    bool clearMinAbsoluteMb = false,
  }) {
    return SwapThresholdConfig(
      warningPercent:
          clearWarningPercent ? null : (warningPercent ?? this.warningPercent),
      criticalPercent: clearCriticalPercent
          ? null
          : (criticalPercent ?? this.criticalPercent),
      minAbsoluteMb:
          clearMinAbsoluteMb ? null : (minAbsoluteMb ?? this.minAbsoluteMb),
    );
  }

  Map<String, dynamic> toJson() => {
        if (warningPercent != null) 'warningPercent': warningPercent,
        if (criticalPercent != null) 'criticalPercent': criticalPercent,
        if (minAbsoluteMb != null) 'minAbsoluteMb': minAbsoluteMb,
      };

  factory SwapThresholdConfig.fromJson(Map<String, dynamic> json) {
    return SwapThresholdConfig(
      warningPercent:
          (json['warningPercent'] as num?)?.toDouble().clamp(1.0, 100.0),
      criticalPercent:
          (json['criticalPercent'] as num?)?.toDouble().clamp(1.0, 100.0),
      minAbsoluteMb: (json['minAbsoluteMb'] as num?)?.toInt().clamp(0, 1048576),
    );
  }
}

/// Bloque de configuración de monitorización reutilizable tanto en [MonitoringTemplate]
/// como en las sobrescrituras específicas de [ServerProfile].
class MonitoringConfig {
  const MonitoringConfig({
    this.processes = const [],
    this.filesystemGroups = const [],
    this.filesystemRules = const [],
    this.cpu,
    this.swap,
    this.diskDefaultWarningPercent,
    this.diskDefaultCriticalPercent,
    this.inodeDefaultWarningPercent,
    this.inodeDefaultCriticalPercent,
    this.antiFlappingCycles,
    this.maintenanceWindows = const [],
    this.healthChecks = const [],
    this.autoDetectWebsites,
    this.ignoredWebUrls = const [],
  });

  final List<ProcessMonitorRule> processes;
  final List<FilesystemGroup> filesystemGroups;
  final List<FilesystemRule> filesystemRules;
  final CpuThresholdConfig? cpu;
  final SwapThresholdConfig? swap;
  final double? diskDefaultWarningPercent;
  final double? diskDefaultCriticalPercent;
  final double? inodeDefaultWarningPercent;
  final double? inodeDefaultCriticalPercent;
  final int? antiFlappingCycles;
  final List<MaintenanceWindow> maintenanceWindows;
  final List<HealthCheckRule> healthChecks;
  final bool? autoDetectWebsites;
  final List<String> ignoredWebUrls;

  bool get isEmpty =>
      processes.isEmpty &&
      filesystemGroups.isEmpty &&
      filesystemRules.isEmpty &&
      (cpu == null || cpu!.isEmpty) &&
      (swap == null || swap!.isEmpty) &&
      diskDefaultWarningPercent == null &&
      diskDefaultCriticalPercent == null &&
      inodeDefaultWarningPercent == null &&
      inodeDefaultCriticalPercent == null &&
      antiFlappingCycles == null &&
      maintenanceWindows.isEmpty &&
      healthChecks.isEmpty &&
      autoDetectWebsites == null &&
      ignoredWebUrls.isEmpty;

  MonitoringConfig copyWith({
    List<ProcessMonitorRule>? processes,
    List<FilesystemGroup>? filesystemGroups,
    List<FilesystemRule>? filesystemRules,
    CpuThresholdConfig? cpu,
    bool clearCpu = false,
    SwapThresholdConfig? swap,
    bool clearSwap = false,
    double? diskDefaultWarningPercent,
    bool clearDiskDefaultWarning = false,
    double? diskDefaultCriticalPercent,
    bool clearDiskDefaultCritical = false,
    double? inodeDefaultWarningPercent,
    bool clearInodeDefaultWarning = false,
    double? inodeDefaultCriticalPercent,
    bool clearInodeDefaultCritical = false,
    int? antiFlappingCycles,
    bool clearAntiFlappingCycles = false,
    List<MaintenanceWindow>? maintenanceWindows,
    List<HealthCheckRule>? healthChecks,
    bool? autoDetectWebsites,
    bool clearAutoDetectWebsites = false,
    List<String>? ignoredWebUrls,
  }) {
    return MonitoringConfig(
      processes: processes ?? this.processes,
      filesystemGroups: filesystemGroups ?? this.filesystemGroups,
      filesystemRules: filesystemRules ?? this.filesystemRules,
      cpu: clearCpu ? null : (cpu ?? this.cpu),
      swap: clearSwap ? null : (swap ?? this.swap),
      diskDefaultWarningPercent: clearDiskDefaultWarning
          ? null
          : (diskDefaultWarningPercent ?? this.diskDefaultWarningPercent),
      diskDefaultCriticalPercent: clearDiskDefaultCritical
          ? null
          : (diskDefaultCriticalPercent ?? this.diskDefaultCriticalPercent),
      inodeDefaultWarningPercent: clearInodeDefaultWarning
          ? null
          : (inodeDefaultWarningPercent ?? this.inodeDefaultWarningPercent),
      inodeDefaultCriticalPercent: clearInodeDefaultCritical
          ? null
          : (inodeDefaultCriticalPercent ?? this.inodeDefaultCriticalPercent),
      antiFlappingCycles: clearAntiFlappingCycles
          ? null
          : (antiFlappingCycles ?? this.antiFlappingCycles),
      maintenanceWindows: maintenanceWindows ?? this.maintenanceWindows,
      healthChecks: healthChecks ?? this.healthChecks,
      autoDetectWebsites: clearAutoDetectWebsites
          ? null
          : (autoDetectWebsites ?? this.autoDetectWebsites),
      ignoredWebUrls: ignoredWebUrls ?? this.ignoredWebUrls,
    );
  }

  Map<String, dynamic> toJson() => {
        if (processes.isNotEmpty)
          'processes': processes.map((p) => p.toJson()).toList(),
        if (filesystemGroups.isNotEmpty)
          'filesystemGroups': filesystemGroups.map((g) => g.toJson()).toList(),
        if (filesystemRules.isNotEmpty)
          'filesystemRules': filesystemRules.map((r) => r.toJson()).toList(),
        if (cpu != null && !cpu!.isEmpty) 'cpu': cpu!.toJson(),
        if (swap != null && !swap!.isEmpty) 'swap': swap!.toJson(),
        if (diskDefaultWarningPercent != null)
          'diskDefaultWarningPercent': diskDefaultWarningPercent,
        if (diskDefaultCriticalPercent != null)
          'diskDefaultCriticalPercent': diskDefaultCriticalPercent,
        if (inodeDefaultWarningPercent != null)
          'inodeDefaultWarningPercent': inodeDefaultWarningPercent,
        if (inodeDefaultCriticalPercent != null)
          'inodeDefaultCriticalPercent': inodeDefaultCriticalPercent,
        if (antiFlappingCycles != null)
          'antiFlappingCycles': antiFlappingCycles,
        if (maintenanceWindows.isNotEmpty)
          'maintenanceWindows':
              maintenanceWindows.map((w) => w.toJson()).toList(),
        if (healthChecks.isNotEmpty)
          'healthChecks': healthChecks.map((h) => h.toJson()).toList(),
        if (autoDetectWebsites != null)
          'autoDetectWebsites': autoDetectWebsites,
        if (ignoredWebUrls.isNotEmpty) 'ignoredWebUrls': ignoredWebUrls,
      };

  factory MonitoringConfig.fromJson(Map<String, dynamic> json) {
    final cpuMap = json['cpu'] as Map<String, dynamic>?;
    final swapMap = json['swap'] as Map<String, dynamic>?;
    final cpuCfg = cpuMap != null ? CpuThresholdConfig.fromJson(cpuMap) : null;
    final swapCfg =
        swapMap != null ? SwapThresholdConfig.fromJson(swapMap) : null;

    return MonitoringConfig(
      processes: (json['processes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ProcessMonitorRule.fromJson)
          .where((p) => p.pattern.isNotEmpty)
          .toList(),
      filesystemGroups:
          (json['filesystemGroups'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(FilesystemGroup.fromJson)
              .toList(),
      filesystemRules: (json['filesystemRules'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(FilesystemRule.fromJson)
          .toList(),
      cpu: (cpuCfg != null && !cpuCfg.isEmpty) ? cpuCfg : null,
      swap: (swapCfg != null && !swapCfg.isEmpty) ? swapCfg : null,
      diskDefaultWarningPercent: (json['diskDefaultWarningPercent'] as num?)
          ?.toDouble()
          .clamp(1.0, 100.0),
      diskDefaultCriticalPercent: (json['diskDefaultCriticalPercent'] as num?)
          ?.toDouble()
          .clamp(1.0, 100.0),
      inodeDefaultWarningPercent: (json['inodeDefaultWarningPercent'] as num?)
          ?.toDouble()
          .clamp(1.0, 100.0),
      inodeDefaultCriticalPercent: (json['inodeDefaultCriticalPercent'] as num?)
          ?.toDouble()
          .clamp(1.0, 100.0),
      antiFlappingCycles:
          (json['antiFlappingCycles'] as num?)?.toInt().clamp(1, 20),
      maintenanceWindows:
          (json['maintenanceWindows'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(MaintenanceWindow.fromJson)
              .toList(),
      healthChecks: (json['healthChecks'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(HealthCheckRule.fromJson)
          .where((h) => h.target.isNotEmpty)
          .toList(),
      autoDetectWebsites: json['autoDetectWebsites'] as bool?,
      ignoredWebUrls: (json['ignoredWebUrls'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList(),
    );
  }
}

/// Plantilla de monitorización reutilizable guardada en la bóveda y exportable en JSON.
class MonitoringTemplate {
  const MonitoringTemplate({
    required this.id,
    required this.name,
    this.description = '',
    this.monitoring = const MonitoringConfig(),
    this.recommendedModules = const [],
    this.pinnedServices = const [],
  });

  final String id;
  final String name;
  final String description;
  final MonitoringConfig monitoring;
  final List<String> recommendedModules;
  final List<String> pinnedServices;

  MonitoringTemplate copyWith({
    String? id,
    String? name,
    String? description,
    MonitoringConfig? monitoring,
    List<String>? recommendedModules,
    List<String>? pinnedServices,
  }) {
    return MonitoringTemplate(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      monitoring: monitoring ?? this.monitoring,
      recommendedModules: recommendedModules ?? this.recommendedModules,
      pinnedServices: pinnedServices ?? this.pinnedServices,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'monitoring': monitoring.toJson(),
        'recommendedModules': recommendedModules,
        'pinnedServices': pinnedServices,
      };

  factory MonitoringTemplate.fromJson(Map<String, dynamic> json) {
    final monMap = json['monitoring'] as Map<String, dynamic>?;
    return MonitoringTemplate(
      id: (json['id'] as String?) ?? generateId('tpl'),
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : 'Plantilla sin nombre',
      description: (json['description'] as String?) ?? '',
      monitoring: monMap != null
          ? MonitoringConfig.fromJson(monMap)
          : const MonitoringConfig(),
      recommendedModules:
          (json['recommendedModules'] as List<dynamic>? ?? const [])
              .map((e) {
                final v = e.toString().trim();
                return v == 'iredmail' ? 'mail' : v;
              })
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList(),
      pinnedServices: (json['pinnedServices'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(),
    );
  }

  /// Plantillas predefinibles de ejemplo listas para usar o personalizar.
  static List<MonitoringTemplate> builtInPresets() => const [
        MonitoringTemplate(
          id: 'tpl_linux_general',
          name: 'Linux General',
          description:
              'Configuración equilibrada para servidores Linux estándar con evaluación de CPU en ventana de 5 min y SWAP protegida.',
          monitoring: MonitoringConfig(
            cpu: CpuThresholdConfig(
              warningPercent: 85,
              criticalPercent: 95,
              evaluationMode: CpuEvaluationMode.windowAverage,
              windowMinutes: 5,
            ),
            swap: SwapThresholdConfig(
              warningPercent: 50,
              criticalPercent: 80,
              minAbsoluteMb: 512,
            ),
            diskDefaultWarningPercent: 82,
            diskDefaultCriticalPercent: 92,
          ),
        ),
        MonitoringTemplate(
          id: 'tpl_storage_backup',
          name: 'Servidor de Almacenamiento / Backup',
          description:
              'Agrupa volúmenes en un conjunto lógico Pool de Almacenamiento, supervisa la salud de discos/RAID/ZFS y evita falsos avisos por picos puntuales.',
          monitoring: MonitoringConfig(
            filesystemGroups: [
              FilesystemGroup(
                id: 'fsg_storage_pool',
                name: 'Pool de Almacenamiento',
                warningPercent: 85,
                criticalPercent: 95,
              ),
            ],
            cpu: CpuThresholdConfig(
              warningPercent: 85,
              criticalPercent: 95,
              evaluationMode: CpuEvaluationMode.windowAverage,
              windowMinutes: 5,
            ),
            swap: SwapThresholdConfig(
              warningPercent: 50,
              criticalPercent: 80,
              minAbsoluteMb: 2048,
            ),
            diskDefaultWarningPercent: 85,
            diskDefaultCriticalPercent: 94,
          ),
          recommendedModules: ['storage_health', 'linux_apps'],
        ),
        MonitoringTemplate(
          id: 'tpl_database',
          name: 'Servidor de Bases de Datos',
          description:
              'Umbrales más estrictos en disco y SWAP para servidores MariaDB / MySQL / PostgreSQL.',
          monitoring: MonitoringConfig(
            cpu: CpuThresholdConfig(
              warningPercent: 80,
              criticalPercent: 92,
              evaluationMode: CpuEvaluationMode.windowAverage,
              windowMinutes: 5,
            ),
            swap: SwapThresholdConfig(
              warningPercent: 40,
              criticalPercent: 70,
              minAbsoluteMb: 1024,
            ),
            diskDefaultWarningPercent: 80,
            diskDefaultCriticalPercent: 90,
          ),
          recommendedModules: ['linux_apps', 'fail2ban'],
          pinnedServices: ['mariadb', 'postgresql'],
        ),
        MonitoringTemplate(
          id: 'tpl_web_mail',
          name: 'Servidor Web / Correo',
          description:
              'Plantilla orientada a servidores con Nginx/Apache, certificados Let\'s Encrypt, servidor de correo (Postfix/Dovecot) y Fail2Ban.',
          monitoring: MonitoringConfig(
            cpu: CpuThresholdConfig(
              warningPercent: 85,
              criticalPercent: 95,
              evaluationMode: CpuEvaluationMode.windowAverage,
              windowMinutes: 5,
            ),
            swap: SwapThresholdConfig(
              warningPercent: 50,
              criticalPercent: 80,
              minAbsoluteMb: 1024,
            ),
            diskDefaultWarningPercent: 82,
            diskDefaultCriticalPercent: 92,
          ),
          recommendedModules: [
            'nginx',
            'apache',
            'letsencrypt',
            'mail',
            'fail2ban',
            'linux_apps',
          ],
        ),
      ];
}

/// Muestra histórica de CPU por servidor para la ventana deslizante temporal.
class CpuSample {
  const CpuSample({
    required this.timestamp,
    required this.cpuPercent,
  });

  final DateTime timestamp;
  final double cpuPercent;

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'cpuPercent': cpuPercent,
      };

  factory CpuSample.fromJson(Map<String, dynamic> json) => CpuSample(
        timestamp:
            DateTime.tryParse((json['timestamp'] as String?) ?? '') ??
                DateTime.now(),
        cpuPercent: (json['cpuPercent'] as num?)?.toDouble() ?? 0,
      );
}

class EvaluatedProcess {
  const EvaluatedProcess({
    required this.rule,
    required this.actualCount,
    required this.status,
    required this.fromTemplate,
    this.pendingCheck = false,
  });

  final ProcessMonitorRule rule;
  final int actualCount;
  final MonitorSeverity status;
  final bool fromTemplate;
  final bool pendingCheck;

  String get alertTitle {
    if (status == MonitorSeverity.critical) {
      if (actualCount <= 0 && rule.criticalWhenZero) {
        return 'Proceso "${rule.name}" detenido (0 instancias; esperado ${rule.expectedRangeLabel})';
      }
      return 'Proceso "${rule.name}" excede el máximo ($actualCount instancias; máximo ${rule.maxInstances})';
    }
    if (status == MonitorSeverity.warning) {
      return 'Proceso "${rule.name}" por debajo del mínimo ($actualCount instancias; esperado ${rule.expectedRangeLabel})';
    }
    return 'Proceso "${rule.name}" OK ($actualCount instancias)';
  }
}

class EvaluatedDisk {
  const EvaluatedDisk({
    required this.disk,
    this.rule,
    this.group,
    required this.warningPercent,
    required this.criticalPercent,
    required this.inodeWarningPercent,
    required this.inodeCriticalPercent,
    required this.inodeStatus,
    required this.isReadOnly,
    required this.readOnlyAlert,
    required this.excluded,
    required this.evaluateIndividually,
    required this.status,
  });

  final DiskUsage disk;
  final FilesystemRule? rule;
  final FilesystemGroup? group;
  final double warningPercent;
  final double criticalPercent;
  final double inodeWarningPercent;
  final double inodeCriticalPercent;
  final MonitorSeverity inodeStatus;
  final bool isReadOnly;
  final bool readOnlyAlert;
  final bool excluded;
  final bool evaluateIndividually;
  final MonitorSeverity status;

  bool get generatesIndividualAlert =>
      !excluded && (group == null || evaluateIndividually);

  bool get generatesInodeAlert => !excluded && !inodeStatus.isOk;

  bool get hasCustomThresholds =>
      rule != null &&
      (rule!.warningPercent != null || rule!.criticalPercent != null);
}

class MissingMountEvaluation {
  const MissingMountEvaluation({
    required this.rule,
    required this.mountPoint,
  });

  final FilesystemRule rule;
  final String mountPoint;
}

class EvaluatedFilesystemGroup {
  const EvaluatedFilesystemGroup({
    required this.group,
    required this.members,
    required this.usedBytes,
    required this.totalBytes,
    required this.usedPercent,
    required this.status,
  });

  final FilesystemGroup group;
  final List<DiskUsage> members;
  final int usedBytes;
  final int totalBytes;
  final double usedPercent;
  final MonitorSeverity status;
}

class EvaluatedCpu {
  const EvaluatedCpu({
    required this.evaluatedPercent,
    required this.realtimePercent,
    required this.mode,
    required this.windowMinutes,
    required this.sampleCount,
    required this.usedLoad5Fallback,
    required this.warningPercent,
    required this.criticalPercent,
    required this.status,
  });

  final double evaluatedPercent;
  final double realtimePercent;
  final CpuEvaluationMode mode;
  final int windowMinutes;
  final int sampleCount;
  final bool usedLoad5Fallback;
  final double warningPercent;
  final double criticalPercent;
  final MonitorSeverity status;
}

class EvaluatedSwap {
  const EvaluatedSwap({
    required this.usedPercent,
    required this.usedMb,
    required this.totalMb,
    required this.warningPercent,
    required this.criticalPercent,
    required this.minAbsoluteMb,
    required this.suppressedByMinAbsolute,
    required this.status,
  });

  final double usedPercent;
  final int usedMb;
  final int totalMb;
  final double warningPercent;
  final double criticalPercent;
  final int minAbsoluteMb;
  final bool suppressedByMinAbsolute;
  final MonitorSeverity status;
}

/// Política efectiva de monitorización resultante de la herencia en 3 niveles:
/// 1. Valores predeterminados globales ([AppSettings])
/// 2. Plantilla asignada al servidor ([MonitoringTemplate], opcional)
/// 3. Sobrescrituras específicas del servidor ([ServerProfile.monitoringConfig])
class EffectiveMonitoringPolicy {
  const EffectiveMonitoringPolicy({
    this.templateId,
    this.templateName,
    required this.cpuWarningPercent,
    required this.cpuCriticalPercent,
    required this.cpuEvaluationMode,
    required this.cpuWindowMinutes,
    required this.swapWarningPercent,
    required this.swapCriticalPercent,
    required this.swapMinAbsoluteMb,
    required this.diskDefaultWarningPercent,
    required this.diskDefaultCriticalPercent,
    required this.inodeDefaultWarningPercent,
    required this.inodeDefaultCriticalPercent,
    required this.antiFlappingCycles,
    required this.maintenanceWindows,
    required this.healthChecks,
    required this.templateHealthCheckIds,
    required this.autoDetectWebsites,
    required this.ignoredWebUrls,
    required this.processes,
    required this.templateProcessIds,
    required this.filesystemGroups,
    required this.filesystemRulesByMount,
    required this.effectivePinnedServices,
    required this.effectiveEnabledModules,
  });

  final String? templateId;
  final String? templateName;

  final double cpuWarningPercent;
  final double cpuCriticalPercent;
  final CpuEvaluationMode cpuEvaluationMode;
  final int cpuWindowMinutes;

  final double swapWarningPercent;
  final double swapCriticalPercent;
  final int swapMinAbsoluteMb;

  final double diskDefaultWarningPercent;
  final double diskDefaultCriticalPercent;
  final double inodeDefaultWarningPercent;
  final double inodeDefaultCriticalPercent;
  final int antiFlappingCycles;
  final List<MaintenanceWindow> maintenanceWindows;
  final List<HealthCheckRule> healthChecks;
  final Set<String> templateHealthCheckIds;
  final bool autoDetectWebsites;
  final Set<String> ignoredWebUrls;

  final List<ProcessMonitorRule> processes;
  final Set<String> templateProcessIds;
  final List<FilesystemGroup> filesystemGroups;
  final Map<String, FilesystemRule> filesystemRulesByMount;
  final List<String> effectivePinnedServices;
  final List<String> effectiveEnabledModules;

  List<ProcessMonitorRule> get activeProcesses =>
      processes.where((p) => p.enabled && p.pattern.trim().isNotEmpty).toList();

  List<HealthCheckRule> get activeHealthChecks =>
      healthChecks.where((h) => h.enabled && h.target.trim().isNotEmpty).toList();

  /// Combina los healthchecks manuales/plantilla con las webs descubiertas automáticamente
  /// en el VPS (cuando [autoDetectWebsites] es `true`), evitando duplicados y respetando
  /// [ignoredWebUrls].
  List<HealthCheckRule> effectiveHealthChecksWithDiscovered(
    List<DiscoveredWebsite> discoveredWebsites, {
    required String serverHost,
  }) {
    final manual = activeHealthChecks;
    if (!autoDetectWebsites || discoveredWebsites.isEmpty) {
      return manual;
    }

    final coveredHosts = <String>{};
    final coveredUrls = <String>{};
    for (final h in manual) {
      if (h.type != HealthCheckType.http) continue;
      final resolved = h.resolveTarget(serverHost).toLowerCase();
      coveredUrls.add(resolved);
      final normalized =
          resolved.contains('://') ? resolved : 'https://$resolved';
      final uri = Uri.tryParse(normalized);
      if (uri != null && uri.host.isNotEmpty) {
        coveredHosts.add(uri.host.toLowerCase());
      }
    }

    final result = <HealthCheckRule>[...manual];
    for (final site in discoveredWebsites) {
      final dom = site.domain.toLowerCase();
      final url = site.url.toLowerCase();
      if (ignoredWebUrls.contains(dom) || ignoredWebUrls.contains(url)) {
        continue;
      }
      if (coveredHosts.contains(dom) || coveredUrls.contains(url)) {
        continue;
      }
      result.add(
        HealthCheckRule(
          id: 'auto_web_$dom',
          name: site.domain,
          type: HealthCheckType.http,
          target: site.url,
          expectedStatusCodes: const [200],
          followRedirects: true,
          timeoutSeconds: 8,
          tlsWarningDays: 20,
          tlsCriticalDays: 7,
          enabled: true,
          autoDetected: true,
          discoverySources: site.sources,
        ),
      );
    }
    return result;
  }

  /// Devuelve la ventana de mantenimiento activa en [at], o `null` si no hay ninguna.
  MaintenanceWindow? activeMaintenanceWindowAt(DateTime at) {
    for (final w in maintenanceWindows) {
      if (w.isActiveAt(at)) return w;
    }
    return null;
  }

  /// Evalúa la CPU respetando el modo configurado (tiempo real vs ventana deslizante).
  EvaluatedCpu evaluateCpu(
    ServerMetrics metrics,
    List<CpuSample> history, {
    DateTime? now,
  }) {
    final refTime = now ?? metrics.collectedAt;
    final realtime = metrics.cpuUsagePercent.clamp(0.0, 100.0);

    double evaluated;
    int sampleCount = 1;
    bool usedLoad5Fallback = false;

    if (cpuEvaluationMode == CpuEvaluationMode.realtime) {
      evaluated = realtime;
    } else {
      final cutoff = refTime.subtract(Duration(minutes: cpuWindowMinutes));
      final windowSamples = history
          .where((s) => !s.timestamp.isBefore(cutoff))
          .toList();

      if (windowSamples.length >= 2) {
        final sum =
            windowSamples.fold<double>(0.0, (acc, s) => acc + s.cpuPercent);
        evaluated = (sum / windowSamples.length).clamp(0.0, 100.0);
        sampleCount = windowSamples.length;
      } else {
        // Sin suficientes muestras históricas en la ventana: usar load5 / cpuCores
        // para evitar falsas alarmas por picos puntuales de 1 segundo.
        final cores = math.max(1, metrics.cpuCores);
        evaluated = ((metrics.load5 / cores) * 100.0).clamp(0.0, 100.0);
        sampleCount = windowSamples.length;
        usedLoad5Fallback = true;
      }
    }

    final status = evaluated >= cpuCriticalPercent
        ? MonitorSeverity.critical
        : (evaluated >= cpuWarningPercent
            ? MonitorSeverity.warning
            : MonitorSeverity.ok);

    return EvaluatedCpu(
      evaluatedPercent: evaluated,
      realtimePercent: realtime,
      mode: cpuEvaluationMode,
      windowMinutes: cpuWindowMinutes,
      sampleCount: sampleCount,
      usedLoad5Fallback: usedLoad5Fallback,
      warningPercent: cpuWarningPercent,
      criticalPercent: cpuCriticalPercent,
      status: status,
    );
  }

  /// Evalúa la SWAP combinando porcentaje y umbral mínimo absoluto opcional en MB.
  EvaluatedSwap evaluateSwap(ServerMetrics metrics) {
    final total = metrics.swapTotalMb;
    final used = metrics.swapUsedMb;
    final pct = metrics.swapUsedPercent;

    if (total <= 0) {
      return EvaluatedSwap(
        usedPercent: 0,
        usedMb: 0,
        totalMb: 0,
        warningPercent: swapWarningPercent,
        criticalPercent: swapCriticalPercent,
        minAbsoluteMb: swapMinAbsoluteMb,
        suppressedByMinAbsolute: false,
        status: MonitorSeverity.ok,
      );
    }

    final exceedsPct = pct >= swapWarningPercent;
    final suppressed =
        exceedsPct && swapMinAbsoluteMb > 0 && used < swapMinAbsoluteMb;

    MonitorSeverity status;
    if (suppressed) {
      status = MonitorSeverity.ok;
    } else if (pct >= swapCriticalPercent) {
      status = MonitorSeverity.critical;
    } else if (pct >= swapWarningPercent) {
      status = MonitorSeverity.warning;
    } else {
      status = MonitorSeverity.ok;
    }

    return EvaluatedSwap(
      usedPercent: pct,
      usedMb: used,
      totalMb: total,
      warningPercent: swapWarningPercent,
      criticalPercent: swapCriticalPercent,
      minAbsoluteMb: swapMinAbsoluteMb,
      suppressedByMinAbsolute: suppressed,
      status: status,
    );
  }

  /// Evalúa todos los procesos supervisados activos usando el mapa `ruleId -> count`.
  List<EvaluatedProcess> evaluateProcesses(Map<String, int> observedCounts) {
    return activeProcesses.map((rule) {
      final hasSample = observedCounts.containsKey(rule.id);
      final count = observedCounts[rule.id] ?? 0;
      return EvaluatedProcess(
        rule: rule,
        actualCount: count,
        status: hasSample ? rule.evaluate(count) : MonitorSeverity.ok,
        fromTemplate: templateProcessIds.contains(rule.id),
        pendingCheck: !hasSample,
      );
    }).toList();
  }

  /// Evalúa sistemas de archivos individuales, inodos, estado solo-lectura, montajes ausentes
  /// y conjuntos lógicos en bytes exactos.
  ({
    List<EvaluatedFilesystemGroup> groups,
    List<EvaluatedDisk> disks,
    List<MissingMountEvaluation> missingMounts,
  }) evaluateFilesystems(List<DiskUsage> disks) {
    final groupById = {for (final g in filesystemGroups) g.id: g};
    final membersByGroupId = <String, List<DiskUsage>>{};
    final evaluatedDisks = <EvaluatedDisk>[];
    final presentMounts = <String>{};

    for (final disk in disks) {
      final normMount = normalizeMountPoint(disk.mountPoint);
      presentMounts.add(normMount);
      final rule = filesystemRulesByMount[normMount];
      final excluded = rule?.excluded ?? false;
      final group =
          (rule?.groupId != null) ? groupById[rule!.groupId!] : null;
      final evaluateIndividually = rule?.evaluateIndividually ?? false;

      final warn = (rule?.warningPercent ?? diskDefaultWarningPercent)
          .clamp(1.0, 100.0);
      final crit = (rule?.criticalPercent ?? diskDefaultCriticalPercent)
          .clamp(warn, 100.0);
      final inodeWarn =
          (rule?.inodeWarningPercent ?? inodeDefaultWarningPercent)
              .clamp(1.0, 100.0);
      final inodeCrit =
          (rule?.inodeCriticalPercent ?? inodeDefaultCriticalPercent)
              .clamp(inodeWarn, 100.0);
      final alertOnRo = rule?.alertOnReadOnly ?? true;

      if (!excluded && group != null) {
        membersByGroupId.putIfAbsent(group.id, () => []).add(disk);
      }

      MonitorSeverity status;
      if (excluded) {
        status = MonitorSeverity.ok;
      } else if (disk.usedPercent >= crit) {
        status = MonitorSeverity.critical;
      } else if (disk.usedPercent >= warn) {
        status = MonitorSeverity.warning;
      } else {
        status = MonitorSeverity.ok;
      }

      MonitorSeverity inodeStatus = MonitorSeverity.ok;
      if (!excluded && disk.inodesUsedPercent != null) {
        final iPct = disk.inodesUsedPercent!;
        if (iPct >= inodeCrit) {
          inodeStatus = MonitorSeverity.critical;
        } else if (iPct >= inodeWarn) {
          inodeStatus = MonitorSeverity.warning;
        }
      }

      final roAlert = !excluded && alertOnRo && disk.isReadOnly;

      evaluatedDisks.add(
        EvaluatedDisk(
          disk: disk,
          rule: rule,
          group: group,
          warningPercent: warn,
          criticalPercent: crit,
          inodeWarningPercent: inodeWarn,
          inodeCriticalPercent: inodeCrit,
          inodeStatus: inodeStatus,
          isReadOnly: disk.isReadOnly,
          readOnlyAlert: roAlert,
          excluded: excluded,
          evaluateIndividually: evaluateIndividually,
          status: status,
        ),
      );
    }

    final missingMounts = <MissingMountEvaluation>[];
    for (final entry in filesystemRulesByMount.entries) {
      final r = entry.value;
      if (!r.excluded &&
          r.expectedMounted &&
          !presentMounts.contains(entry.key)) {
        missingMounts.add(
          MissingMountEvaluation(rule: r, mountPoint: entry.key),
        );
      }
    }

    final evaluatedGroups = <EvaluatedFilesystemGroup>[];
    for (final group in filesystemGroups) {
      final members = membersByGroupId[group.id] ?? const <DiskUsage>[];
      if (members.isEmpty) continue;

      int usedBytes = 0;
      int totalBytes = 0;
      for (final d in members) {
        final dTotal =
            d.sizeBytes > 0 ? d.sizeBytes : parseHumanSizeToBytes(d.size);
        final dUsed =
            d.usedBytes > 0 ? d.usedBytes : parseHumanSizeToBytes(d.used);
        totalBytes += dTotal;
        usedBytes += dUsed;
      }

      final pct = totalBytes > 0
          ? ((usedBytes / totalBytes) * 100.0).clamp(0.0, 100.0)
          : 0.0;

      final status = pct >= group.criticalPercent
          ? MonitorSeverity.critical
          : (pct >= group.warningPercent
              ? MonitorSeverity.warning
              : MonitorSeverity.ok);

      evaluatedGroups.add(
        EvaluatedFilesystemGroup(
          group: group,
          members: members,
          usedBytes: usedBytes,
          totalBytes: totalBytes,
          usedPercent: pct,
          status: status,
        ),
      );
    }

    return (
      groups: evaluatedGroups,
      disks: evaluatedDisks,
      missingMounts: missingMounts,
    );
  }
}

/// Resuelve la herencia en 3 niveles: Global -> Plantilla -> Servidor.
class MonitoringPolicyResolver {
  static EffectiveMonitoringPolicy resolve({
    required AppSettings settings,
    required ServerProfile server,
    MonitoringTemplate? template,
  }) {
    final tplMon = template?.monitoring;
    final srvMon = server.monitoringConfig;

    // 1. CPU
    final cpuWarn = (srvMon?.cpu?.warningPercent ??
            tplMon?.cpu?.warningPercent ??
            settings.defaultCpuWarningPercent)
        .clamp(1.0, 100.0);
    final cpuCrit = (srvMon?.cpu?.criticalPercent ??
            tplMon?.cpu?.criticalPercent ??
            settings.defaultCpuCriticalPercent)
        .clamp(cpuWarn, 100.0);
    final cpuMode = srvMon?.cpu?.evaluationMode ??
        tplMon?.cpu?.evaluationMode ??
        settings.defaultCpuEvaluationMode;
    final cpuWindow = (srvMon?.cpu?.windowMinutes ??
            tplMon?.cpu?.windowMinutes ??
            settings.defaultCpuWindowMinutes)
        .clamp(1, 60);

    // 2. SWAP
    final swapWarn = (srvMon?.swap?.warningPercent ??
            tplMon?.swap?.warningPercent ??
            settings.defaultSwapWarningPercent)
        .clamp(1.0, 100.0);
    final swapCrit = (srvMon?.swap?.criticalPercent ??
            tplMon?.swap?.criticalPercent ??
            settings.defaultSwapCriticalPercent)
        .clamp(swapWarn, 100.0);
    final swapMinMb = (srvMon?.swap?.minAbsoluteMb ??
            tplMon?.swap?.minAbsoluteMb ??
            settings.defaultSwapMinAbsoluteMb)
        .clamp(0, 1048576);

    // 3. Umbrales por defecto de Disco, Inodos y Anti-flapping
    final diskWarn = (srvMon?.diskDefaultWarningPercent ??
            tplMon?.diskDefaultWarningPercent ??
            settings.defaultDiskWarningPercent)
        .clamp(1.0, 100.0);
    final diskCrit = (srvMon?.diskDefaultCriticalPercent ??
            tplMon?.diskDefaultCriticalPercent ??
            settings.defaultDiskCriticalPercent)
        .clamp(diskWarn, 100.0);
    final inodeWarn = (srvMon?.inodeDefaultWarningPercent ??
            tplMon?.inodeDefaultWarningPercent ??
            settings.defaultInodeWarningPercent)
        .clamp(1.0, 100.0);
    final inodeCrit = (srvMon?.inodeDefaultCriticalPercent ??
            tplMon?.inodeDefaultCriticalPercent ??
            settings.defaultInodeCriticalPercent)
        .clamp(inodeWarn, 100.0);
    final antiFlapping = (srvMon?.antiFlappingCycles ??
            tplMon?.antiFlappingCycles ??
            settings.defaultAntiFlappingCycles)
        .clamp(1, 20);

    // 3b. Ventanas de mantenimiento (plantilla + servidor por id)
    final mwById = <String, MaintenanceWindow>{};
    if (tplMon != null) {
      for (final w in tplMon.maintenanceWindows) {
        mwById[w.id] = w;
      }
    }
    if (srvMon != null) {
      for (final w in srvMon.maintenanceWindows) {
        mwById[w.id] = w;
      }
    }

    // 3c. Healthchecks HTTP/HTTPS y TCP (plantilla + servidor por id)
    final mergedHealthChecks = <HealthCheckRule>[];
    final templateHcIds = <String>{};
    if (tplMon != null) {
      for (final h in tplMon.healthChecks) {
        mergedHealthChecks.add(h);
        templateHcIds.add(h.id);
      }
    }
    if (srvMon != null) {
      for (final h in srvMon.healthChecks) {
        final idx = mergedHealthChecks.indexWhere((x) => x.id == h.id);
        if (idx >= 0) {
          templateHcIds.remove(mergedHealthChecks[idx].id);
          mergedHealthChecks[idx] = h;
        } else {
          mergedHealthChecks.add(h);
        }
      }
    }

    final autoDetectWeb = srvMon?.autoDetectWebsites ??
        tplMon?.autoDetectWebsites ??
        settings.defaultAutoDetectWebsites;
    final ignoredWebs = <String>{
      ...?tplMon?.ignoredWebUrls.map((e) => e.toLowerCase()),
      ...?srvMon?.ignoredWebUrls.map((e) => e.toLowerCase()),
    };

    // 4. Procesos supervisados (plantilla + sobrescrituras del servidor por id o patrón)
    final mergedProcesses = <ProcessMonitorRule>[];
    final templateProcessIds = <String>{};
    if (tplMon != null) {
      for (final p in tplMon.processes) {
        mergedProcesses.add(p);
        templateProcessIds.add(p.id);
      }
    }
    if (srvMon != null) {
      for (final srvProc in srvMon.processes) {
        final idx = mergedProcesses.indexWhere(
          (p) =>
              p.id == srvProc.id ||
              (p.pattern.toLowerCase() == srvProc.pattern.toLowerCase() &&
                  p.matchFullCommand == srvProc.matchFullCommand),
        );
        if (idx >= 0) {
          templateProcessIds.remove(mergedProcesses[idx].id);
          mergedProcesses[idx] = srvProc;
        } else {
          mergedProcesses.add(srvProc);
        }
      }
    }

    // 5. Conjuntos lógicos de FS (plantilla + servidor por id)
    final groupsById = <String, FilesystemGroup>{};
    if (tplMon != null) {
      for (final g in tplMon.filesystemGroups) {
        groupsById[g.id] = g;
      }
    }
    if (srvMon != null) {
      for (final g in srvMon.filesystemGroups) {
        groupsById[g.id] = g;
      }
    }

    // 6. Reglas de FS por punto de montaje (servidor sobrescribe plantilla)
    final rulesByMount = <String, FilesystemRule>{};
    if (tplMon != null) {
      for (final r in tplMon.filesystemRules) {
        rulesByMount[r.normalizedMount] = r;
      }
    }
    if (srvMon != null) {
      for (final r in srvMon.filesystemRules) {
        rulesByMount[r.normalizedMount] = r;
      }
    }

    // 7. Servicios fijados efectivos (unión plantilla + servidor)
    final pinnedSet = <String>{
      ...?template?.pinnedServices,
      ...server.pinnedServices,
    };

    // 8. Módulos efectivos (si el servidor define módulos explícitos, mandan;
    // si está vacío y la plantilla recomienda módulos, usa los de la plantilla)
    final effectiveModules = server.enabledModules.isNotEmpty
        ? server.enabledModules
        : (template?.recommendedModules ?? const <String>[]);

    return EffectiveMonitoringPolicy(
      templateId: template?.id,
      templateName: template?.name,
      cpuWarningPercent: cpuWarn,
      cpuCriticalPercent: cpuCrit,
      cpuEvaluationMode: cpuMode,
      cpuWindowMinutes: cpuWindow,
      swapWarningPercent: swapWarn,
      swapCriticalPercent: swapCrit,
      swapMinAbsoluteMb: swapMinMb,
      diskDefaultWarningPercent: diskWarn,
      diskDefaultCriticalPercent: diskCrit,
      inodeDefaultWarningPercent: inodeWarn,
      inodeDefaultCriticalPercent: inodeCrit,
      antiFlappingCycles: antiFlapping,
      maintenanceWindows: mwById.values.toList(),
      healthChecks: mergedHealthChecks,
      templateHealthCheckIds: templateHcIds,
      autoDetectWebsites: autoDetectWeb,
      ignoredWebUrls: ignoredWebs,
      processes: mergedProcesses,
      templateProcessIds: templateProcessIds,
      filesystemGroups: groupsById.values.toList(),
      filesystemRulesByMount: rulesByMount,
      effectivePinnedServices: pinnedSet.toList(),
      effectiveEnabledModules: effectiveModules,
    );
  }
}

/// Convierte cadenas humanas de `df -h` (ej. `500G`, `1.5T`, `400M`) a bytes como fallback.
int parseHumanSizeToBytes(String raw) {
  final cleaned = raw.trim().toUpperCase().replaceAll(',', '.');
  final match = RegExp(r'^([0-9]+(?:\.[0-9]+)?)\s*([KMGTP]?)(?:I?B)?$')
      .firstMatch(cleaned);
  if (match == null) return 0;
  final value = double.tryParse(match.group(1)!) ?? 0;
  final unit = match.group(2) ?? '';
  final multiplier = switch (unit) {
    'K' => 1024.0,
    'M' => 1024.0 * 1024,
    'G' => 1024.0 * 1024 * 1024,
    'T' => 1024.0 * 1024 * 1024 * 1024,
    'P' => 1024.0 * 1024 * 1024 * 1024 * 1024,
    _ => 1.0,
  };
  return (value * multiplier).round();
}
