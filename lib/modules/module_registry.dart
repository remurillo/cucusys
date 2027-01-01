import '../models/monitoring_models.dart';
import '../models/server_profile.dart';
import 'builtins/apache_module.dart';
import 'builtins/auth_audit_module.dart';
import 'builtins/docker_module.dart';
import 'builtins/exposed_ports_module.dart';
import 'builtins/fail2ban_module.dart';
import 'builtins/mail_module.dart';
import 'builtins/letsencrypt_module.dart';
import 'builtins/linux_apps_module.dart';
import 'builtins/logstalgia_module.dart';
import 'builtins/nginx_module.dart';
import 'builtins/relays_module.dart';
import 'builtins/ssh_access_module.dart';
import 'builtins/storage_health_module.dart';
import 'builtins/wireguard_module.dart';
import 'cucusys_module.dart';

/// Registro central de módulos de CucuSys.
///
/// Para ampliar CucuSys con nuevos módulos en el futuro (p. ej. MySQL, Fail2Ban,
/// Proxmox, CrowdSec, Kubernetes…), añade la nueva instancia a [_modules] o
/// llámala mediante [register].
class ModuleRegistry {
  ModuleRegistry({List<CucuSysModule>? initialModules})
      : _modules = List<CucuSysModule>.from(
          initialModules ?? builtInModules,
        );

  static const List<CucuSysModule> builtInModules = [
    NginxModule(),
    ApacheModule(),
    LetsEncryptModule(),
    MailModule(),
    Fail2BanModule(),
    SshAccessModule(),
    ExposedPortsModule(),
    AuthAuditModule(),
    RelaysModule(),
    WireGuardModule(),
    DockerModule(),
    StorageHealthModule(),
    LogstalgiaModule(),
    LinuxAppsModule(),
  ];

  final List<CucuSysModule> _modules;

  List<CucuSysModule> get allModules => List.unmodifiable(_modules);

  void register(CucuSysModule module) {
    _modules.removeWhere((m) => m.id == module.id);
    _modules.add(module);
  }

  /// Normaliza IDs de módulos heredados de versiones anteriores para mantener
  /// compatibilidad con bóvedas ya guardadas.
  static String normalizeModuleId(String id) {
    final trimmed = id.trim();
    if (trimmed == 'iredmail') return 'mail';
    return trimmed;
  }

  CucuSysModule? byId(String id) {
    final normalized = normalizeModuleId(id);
    for (final m in _modules) {
      if (m.id == normalized) return m;
    }
    return null;
  }

  /// Devuelve los módulos a inspeccionar para un servidor concreto.
  /// Respeta primero `server.enabledModules`; si está vacío y hay plantilla con
  /// `recommendedModules`, usa los de la plantilla; si ambos están vacíos, autodetecta todos.
  List<CucuSysModule> modulesForServer(
    ServerProfile server, {
    MonitoringTemplate? template,
  }) {
    final effective = server.enabledModules.isNotEmpty
        ? server.enabledModules
        : (template?.recommendedModules ?? const <String>[]);
    if (effective.isEmpty) {
      return allModules;
    }
    final enabledSet = effective.map(normalizeModuleId).toSet();
    return _modules.where((m) => enabledSet.contains(m.id)).toList();
  }
}
