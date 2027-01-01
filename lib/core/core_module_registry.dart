import '../models/monitoring_models.dart';
import '../models/server_profile.dart';
import 'module_types.dart';
import 'modules/infra_inspectors.dart';
import 'modules/security_audit_inspectors.dart';
import 'modules/security_network_inspectors.dart';
import 'modules/web_mail_inspectors.dart';

/// Registro Dart puro (sin Flutter/GTK) de los 14 inspectores de módulos acoplables.
class CoreModuleRegistry {
  CoreModuleRegistry({List<CoreModuleInspector>? initialInspectors})
      : _inspectors = List<CoreModuleInspector>.from(
          initialInspectors ?? builtInInspectors,
        );

  static const List<CoreModuleInspector> builtInInspectors = [
    NginxInspector(),
    ApacheInspector(),
    LetsEncryptInspector(),
    MailInspector(),
    Fail2BanInspector(),
    SshAccessInspector(),
    ExposedPortsInspector(),
    AuthAuditInspector(),
    RelaysInspector(),
    WireGuardInspector(),
    DockerInspector(),
    StorageHealthInspector(),
    LogstalgiaInspector(),
    LinuxAppsInspector(),
  ];

  final List<CoreModuleInspector> _inspectors;

  List<CoreModuleInspector> get allInspectors => List.unmodifiable(_inspectors);

  static String normalizeModuleId(String id) {
    final trimmed = id.trim();
    if (trimmed == 'iredmail') return 'mail';
    return trimmed;
  }

  CoreModuleInspector? byId(String id) {
    final normalized = normalizeModuleId(id);
    for (final m in _inspectors) {
      if (m.id == normalized) return m;
    }
    return null;
  }

  List<CoreModuleInspector> inspectorsForServer(
    ServerProfile server, {
    MonitoringTemplate? template,
  }) {
    final effective = server.enabledModules.isNotEmpty
        ? server.enabledModules
        : (template?.recommendedModules ?? const <String>[]);
    if (effective.isEmpty) {
      return allInspectors;
    }
    final enabledSet = effective.map(normalizeModuleId).toSet();
    return _inspectors.where((m) => enabledSet.contains(m.id)).toList();
  }

  Map<String, dynamic> encodeResult(ModuleInspectionResult result) {
    final insp = byId(result.moduleId);
    return result.toJson(encodeData: insp?.encodeData);
  }

  ModuleInspectionResult decodeResult(Map<String, dynamic> json) {
    final modId = (json['moduleId'] as String?) ?? '';
    final insp = byId(modId);
    return ModuleInspectionResult.fromJson(
      json,
      decodeData: insp?.decodeData,
    );
  }
}
