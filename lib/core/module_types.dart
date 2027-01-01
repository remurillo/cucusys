import '../models/server_profile.dart';
import '../services/ssh_executor.dart';

enum ModuleHealth {
  healthy,
  warning,
  critical,
  unknown;

  String get wireValue => name;

  static ModuleHealth fromWire(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'healthy' => ModuleHealth.healthy,
      'warning' => ModuleHealth.warning,
      'critical' => ModuleHealth.critical,
      _ => ModuleHealth.unknown,
    };
  }
}

class ModuleAlert {
  const ModuleAlert({
    required this.key,
    required this.message,
    this.isCritical = false,
  });

  /// Clave estable dentro del módulo (p. ej. `service:ufw`, `cert:ejemplo.es`, `unbanned:1.2.3.4`).
  final String key;
  final String message;
  final bool isCritical;

  Map<String, dynamic> toJson() => {
        'key': key,
        'message': message,
        'isCritical': isCritical,
      };

  factory ModuleAlert.fromJson(Map<String, dynamic> json) => ModuleAlert(
        key: (json['key'] as String?) ?? '',
        message: (json['message'] as String?) ?? '',
        isCritical: (json['isCritical'] as bool?) ?? false,
      );
}

class ModuleInspectionResult {
  const ModuleInspectionResult({
    required this.moduleId,
    required this.detected,
    required this.collectedAt,
    this.health = ModuleHealth.unknown,
    this.summary = '',
    this.alerts = const [],
    this.data,
    this.error,
  });

  final String moduleId;
  final bool detected;
  final DateTime collectedAt;
  final ModuleHealth health;
  final String summary;
  final List<ModuleAlert> alerts;
  final Object? data;
  final String? error;

  factory ModuleInspectionResult.notDetected(String moduleId) =>
      ModuleInspectionResult(
        moduleId: moduleId,
        detected: false,
        collectedAt: DateTime.now(),
        health: ModuleHealth.unknown,
      );

  factory ModuleInspectionResult.failed(String moduleId, String error) =>
      ModuleInspectionResult(
        moduleId: moduleId,
        detected: true,
        collectedAt: DateTime.now(),
        health: ModuleHealth.critical,
        summary: 'Error al inspeccionar',
        alerts: [
          ModuleAlert(
            key: 'inspect_error',
            message: error,
            isCritical: true,
          ),
        ],
        error: error,
      );

  Map<String, dynamic> toJson({Object? Function(Object? data)? encodeData}) => {
        'moduleId': moduleId,
        'detected': detected,
        'collectedAt': collectedAt.toUtc().toIso8601String(),
        'health': health.wireValue,
        'summary': summary,
        'alerts': alerts.map((a) => a.toJson()).toList(),
        if (error != null) 'error': error,
        if (data != null && encodeData != null) 'data': encodeData(data),
      };

  factory ModuleInspectionResult.fromJson(
    Map<String, dynamic> json, {
    Object? Function(Object? rawData)? decodeData,
  }) {
    final rawAlerts = (json['alerts'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ModuleAlert.fromJson)
        .toList();
    return ModuleInspectionResult(
      moduleId: (json['moduleId'] as String?) ?? '',
      detected: (json['detected'] as bool?) ?? false,
      collectedAt:
          DateTime.tryParse((json['collectedAt'] as String?) ?? '')?.toLocal() ??
              DateTime.now(),
      health: ModuleHealth.fromWire(json['health'] as String?),
      summary: (json['summary'] as String?) ?? '',
      alerts: rawAlerts,
      error: json['error'] as String?,
      data: (json.containsKey('data') && decodeData != null)
          ? decodeData(json['data'])
          : null,
    );
  }
}

/// Contrato Dart puro (sin Flutter) para inspeccionar y serializar un módulo en `cucusys-server`.
abstract class CoreModuleInspector {
  const CoreModuleInspector();

  String get id;
  String get name;
  String get category;

  Future<ModuleInspectionResult> inspect(ServerProfile server, SshExecutor ssh);

  Object? encodeData(Object? data) => null;
  Object? decodeData(Object? raw) => null;
}
