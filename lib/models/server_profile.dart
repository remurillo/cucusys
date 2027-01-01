import 'dart:math';

import 'monitoring_models.dart';

enum AuthMethod {
  sshAgent('ssh_agent', 'Agente SSH / ~/.ssh/config'),
  privateKey('private_key', 'Clave privada SSH'),
  password('password', 'Contraseña');

  const AuthMethod(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static AuthMethod fromWire(String? value) {
    return AuthMethod.values.firstWhere(
      (m) => m.wireValue == value,
      orElse: () => AuthMethod.sshAgent,
    );
  }
}

class QuickCommand {
  const QuickCommand({
    required this.id,
    required this.label,
    required this.command,
    this.confirmBeforeRun = false,
  });

  final String id;
  final String label;
  final String command;
  final bool confirmBeforeRun;

  QuickCommand copyWith({
    String? id,
    String? label,
    String? command,
    bool? confirmBeforeRun,
  }) {
    return QuickCommand(
      id: id ?? this.id,
      label: label ?? this.label,
      command: command ?? this.command,
      confirmBeforeRun: confirmBeforeRun ?? this.confirmBeforeRun,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'command': command,
        'confirmBeforeRun': confirmBeforeRun,
      };

  factory QuickCommand.fromJson(Map<String, dynamic> json) => QuickCommand(
        id: (json['id'] as String?) ?? generateId('cmd'),
        label: (json['label'] as String?) ?? 'Comando',
        command: (json['command'] as String?) ?? '',
        confirmBeforeRun: (json['confirmBeforeRun'] as bool?) ?? false,
      );
}

class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.host,
    this.port = 22,
    this.username = 'root',
    this.group = 'General',
    this.tags = const [],
    this.authMethod = AuthMethod.sshAgent,
    this.privateKeyPath,
    this.password,
    this.passphrase,
    this.useSudo = false,
    this.defaultRemotePath = '/',
    this.pinnedServices = const [],
    this.enabledModules = const [],
    this.quickCommands = const [],
    this.notes = '',
    this.monitoringTemplateId,
    this.monitoringConfig,
    this.monitoringPaused = false,
    this.autoUpdateOnThreshold = false,
    this.autoUpdateWindowStartHour = 3,
    this.autoUpdateWindowEndHour = 5,
    this.sshHostKeyFingerprint,
    this.sshHostKeyType,
    this.sshHostKeySeenAt,
  });

  final String id;
  final String name;
  final String host;
  final int port;
  final String username;
  final String group;
  final List<String> tags;
  final AuthMethod authMethod;
  final String? privateKeyPath;
  final String? password;
  final String? passphrase;
  final bool useSudo;
  final String defaultRemotePath;
  final List<String> pinnedServices;
  /// Lista de IDs de módulos activos para este servidor.
  /// Si está vacía, CucuSys autodetecta automáticamente todos los módulos registrados.
  final List<String> enabledModules;
  final List<QuickCommand> quickCommands;
  final String notes;
  final String? monitoringTemplateId;
  final MonitoringConfig? monitoringConfig;
  /// Si es `true`, se pausan el auto-refresco, los healthchecks y las alertas de este servidor.
  final bool monitoringPaused;
  /// Si es `true`, CucuSys aplica actualizaciones del sistema automáticamente
  /// cuando el servidor alcanza el umbral de aviso y la hora actual está dentro
  /// del tramo horario configurado (`autoUpdateWindowStartHour`–`autoUpdateWindowEndHour`).
  final bool autoUpdateOnThreshold;
  /// Hora de inicio (0..23) del tramo horario permitido para auto-actualización.
  final int autoUpdateWindowStartHour;
  /// Hora de fin (0..23) del tramo horario permitido para auto-actualización.
  final int autoUpdateWindowEndHour;

  String get autoUpdateWindowLabel {
    final s = autoUpdateWindowStartHour.clamp(0, 23).toString().padLeft(2, '0');
    final e = autoUpdateWindowEndHour.clamp(0, 23).toString().padLeft(2, '0');
    return '$s:00–$e:00';
  }

  /// Devuelve `true` si [nowLocal] cae dentro del tramo horario configurado.
  /// Soporta tramos nocturnos que cruzan medianoche (ej. 23:00–04:00).
  bool isWithinAutoUpdateWindow(DateTime nowLocal) {
    final h = nowLocal.hour;
    final start = autoUpdateWindowStartHour.clamp(0, 23);
    final end = autoUpdateWindowEndHour.clamp(0, 23);
    if (start == end) return h == start;
    if (start < end) return h >= start && h < end;
    return h >= start || h < end;
  }

  /// Evalúa si procede lanzar una auto-actualización programada para [server].
  static bool shouldTriggerAutoUpdate({
    required ServerProfile server,
    required int? updatesAvailable,
    required int? daysSinceLastUpdate,
    required int updatesWarningThreshold,
    required int updatesMaxDaysWithoutUpdate,
    required DateTime nowLocal,
    DateTime? lastAutoUpdateAt,
    Duration cooldown = const Duration(hours: 18),
  }) {
    if (!server.autoUpdateOnThreshold || server.monitoringPaused) return false;
    if (updatesAvailable == null || updatesAvailable <= 0) return false;

    final exceedsCount = updatesWarningThreshold > 0 &&
        updatesAvailable > updatesWarningThreshold;
    final exceedsDays = updatesMaxDaysWithoutUpdate > 0 &&
        daysSinceLastUpdate != null &&
        daysSinceLastUpdate >= updatesMaxDaysWithoutUpdate;
    if (!exceedsCount && !exceedsDays) return false;

    if (!server.isWithinAutoUpdateWindow(nowLocal)) return false;

    if (lastAutoUpdateAt != null &&
        nowLocal.difference(lastAutoUpdateAt) < cooldown) {
      return false;
    }
    return true;
  }

  /// Huella SSH almacenada mediante TOFU (Trust On First Use), ej. `SHA256:...`.
  final String? sshHostKeyFingerprint;
  final String? sshHostKeyType;
  final DateTime? sshHostKeySeenAt;

  String get sftpUri {
    final normalizedPath =
        defaultRemotePath.isEmpty ? '/' : (defaultRemotePath.startsWith('/') ? defaultRemotePath : '/$defaultRemotePath');
    final portPart = port == 22 ? '' : ':$port';
    return 'sftp://$username@$host$portPart$normalizedPath';
  }

  String get sshTarget => '$username@$host';

  ServerProfile copyWith({
    String? id,
    String? name,
    String? host,
    int? port,
    String? username,
    String? group,
    List<String>? tags,
    AuthMethod? authMethod,
    String? privateKeyPath,
    bool clearPrivateKeyPath = false,
    String? password,
    bool clearPassword = false,
    String? passphrase,
    bool clearPassphrase = false,
    bool? useSudo,
    String? defaultRemotePath,
    List<String>? pinnedServices,
    List<String>? enabledModules,
    List<QuickCommand>? quickCommands,
    String? notes,
    String? monitoringTemplateId,
    bool clearMonitoringTemplateId = false,
    MonitoringConfig? monitoringConfig,
    bool clearMonitoringConfig = false,
    bool? monitoringPaused,
    bool? autoUpdateOnThreshold,
    int? autoUpdateWindowStartHour,
    int? autoUpdateWindowEndHour,
    String? sshHostKeyFingerprint,
    String? sshHostKeyType,
    DateTime? sshHostKeySeenAt,
    bool clearSshHostKey = false,
  }) {
    return ServerProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      group: group ?? this.group,
      tags: tags ?? this.tags,
      authMethod: authMethod ?? this.authMethod,
      privateKeyPath:
          clearPrivateKeyPath ? null : (privateKeyPath ?? this.privateKeyPath),
      password: clearPassword ? null : (password ?? this.password),
      passphrase: clearPassphrase ? null : (passphrase ?? this.passphrase),
      useSudo: useSudo ?? this.useSudo,
      defaultRemotePath: defaultRemotePath ?? this.defaultRemotePath,
      pinnedServices: pinnedServices ?? this.pinnedServices,
      enabledModules: enabledModules ?? this.enabledModules,
      quickCommands: quickCommands ?? this.quickCommands,
      notes: notes ?? this.notes,
      monitoringTemplateId: clearMonitoringTemplateId
          ? null
          : (monitoringTemplateId ?? this.monitoringTemplateId),
      monitoringConfig: clearMonitoringConfig
          ? null
          : (monitoringConfig ?? this.monitoringConfig),
      monitoringPaused: monitoringPaused ?? this.monitoringPaused,
      autoUpdateOnThreshold:
          autoUpdateOnThreshold ?? this.autoUpdateOnThreshold,
      autoUpdateWindowStartHour:
          (autoUpdateWindowStartHour ?? this.autoUpdateWindowStartHour)
              .clamp(0, 23),
      autoUpdateWindowEndHour:
          (autoUpdateWindowEndHour ?? this.autoUpdateWindowEndHour)
              .clamp(0, 23),
      sshHostKeyFingerprint: clearSshHostKey
          ? null
          : (sshHostKeyFingerprint ?? this.sshHostKeyFingerprint),
      sshHostKeyType: clearSshHostKey
          ? null
          : (sshHostKeyType ?? this.sshHostKeyType),
      sshHostKeySeenAt: clearSshHostKey
          ? null
          : (sshHostKeySeenAt ?? this.sshHostKeySeenAt),
    );
  }

  Map<String, dynamic> toJson({bool includeSecrets = true}) {
    final map = <String, dynamic>{
      'id': id,
      'name': name,
      'host': host,
      'port': port,
      'username': username,
      'group': group,
      'tags': tags,
      'authMethod': authMethod.wireValue,
      'privateKeyPath': privateKeyPath,
      'useSudo': useSudo,
      'defaultRemotePath': defaultRemotePath,
      'pinnedServices': pinnedServices,
      'enabledModules': enabledModules,
      'quickCommands': quickCommands.map((c) => c.toJson()).toList(),
      'notes': notes,
      if (monitoringTemplateId != null && monitoringTemplateId!.isNotEmpty)
        'monitoringTemplateId': monitoringTemplateId,
      if (monitoringConfig != null && !monitoringConfig!.isEmpty)
        'monitoringConfig': monitoringConfig!.toJson(),
      'monitoringPaused': monitoringPaused,
      'autoUpdateOnThreshold': autoUpdateOnThreshold,
      'autoUpdateWindowStartHour': autoUpdateWindowStartHour.clamp(0, 23),
      'autoUpdateWindowEndHour': autoUpdateWindowEndHour.clamp(0, 23),
      if (sshHostKeyFingerprint != null && sshHostKeyFingerprint!.isNotEmpty)
        'sshHostKeyFingerprint': sshHostKeyFingerprint,
      if (sshHostKeyType != null && sshHostKeyType!.isNotEmpty)
        'sshHostKeyType': sshHostKeyType,
      if (sshHostKeySeenAt != null)
        'sshHostKeySeenAt': sshHostKeySeenAt!.toIso8601String(),
    };
    if (includeSecrets) {
      if (password != null && password!.isNotEmpty) {
        map['password'] = password;
      }
      if (passphrase != null && passphrase!.isNotEmpty) {
        map['passphrase'] = passphrase;
      }
    }
    return map;
  }

  factory ServerProfile.fromJson(Map<String, dynamic> json) {
    final rawGroup = (json['group'] as String?)?.trim();
    return ServerProfile(
      id: (json['id'] as String?) ?? generateId('srv'),
      name: (json['name'] as String?) ?? (json['host'] as String?) ?? 'Servidor',
      host: (json['host'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 22,
      username: (json['username'] as String?) ?? 'root',
      group: (rawGroup == null || rawGroup.isEmpty) ? 'General' : rawGroup,
      tags: (json['tags'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList() ??
          const [],
      authMethod: AuthMethod.fromWire(json['authMethod'] as String?),
      privateKeyPath: json['privateKeyPath'] as String?,
      password: json['password'] as String?,
      passphrase: json['passphrase'] as String?,
      useSudo: (json['useSudo'] as bool?) ?? false,
      defaultRemotePath: (json['defaultRemotePath'] as String?) ?? '/',
      pinnedServices: (json['pinnedServices'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      enabledModules: (json['enabledModules'] as List<dynamic>?)
              ?.map((e) {
                final v = e.toString().trim();
                return v == 'iredmail' ? 'mail' : v;
              })
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList() ??
          const [],
      quickCommands: (json['quickCommands'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(QuickCommand.fromJson)
              .toList() ??
          const [],
      notes: (json['notes'] as String?) ?? '',
      monitoringTemplateId:
          ((json['monitoringTemplateId'] as String?)?.trim().isNotEmpty == true)
              ? (json['monitoringTemplateId'] as String).trim()
              : null,
      monitoringConfig: json['monitoringConfig'] is Map<String, dynamic>
          ? MonitoringConfig.fromJson(
              json['monitoringConfig'] as Map<String, dynamic>,
            )
          : null,
      monitoringPaused: (json['monitoringPaused'] as bool?) ?? false,
      autoUpdateOnThreshold: (json['autoUpdateOnThreshold'] as bool?) ?? false,
      autoUpdateWindowStartHour:
          ((json['autoUpdateWindowStartHour'] as num?)?.toInt() ?? 3)
              .clamp(0, 23),
      autoUpdateWindowEndHour:
          ((json['autoUpdateWindowEndHour'] as num?)?.toInt() ?? 5)
              .clamp(0, 23),
      sshHostKeyFingerprint:
          ((json['sshHostKeyFingerprint'] as String?)?.trim().isNotEmpty == true)
              ? (json['sshHostKeyFingerprint'] as String).trim()
              : null,
      sshHostKeyType:
          ((json['sshHostKeyType'] as String?)?.trim().isNotEmpty == true)
              ? (json['sshHostKeyType'] as String).trim()
              : null,
      sshHostKeySeenAt: json['sshHostKeySeenAt'] != null
          ? DateTime.tryParse(json['sshHostKeySeenAt'] as String)
          : null,
    );
  }
}

final _rng = Random.secure();

String generateId(String prefix) {
  final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final rand = _rng.nextInt(1 << 30).toRadixString(36);
  return '${prefix}_${ts}_$rand';
}
