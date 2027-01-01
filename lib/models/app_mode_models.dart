import 'server_profile.dart';

/// Modos de operación de la aplicación cliente CucuSys.
///
/// - [local]: bóveda local, conexiones SSH directas y alertas en este equipo.
/// - [monitor]: cliente conectado de forma remota a una instancia de `cucusys-server`.
enum AppOperationMode {
  local,
  monitor;

  String get wireValue => name;

  String get label => switch (this) {
        AppOperationMode.local => 'Modo Local',
        AppOperationMode.monitor => 'Modo Monitor',
      };

  String get shortLabel => switch (this) {
        AppOperationMode.local => 'Local',
        AppOperationMode.monitor => 'Monitor',
      };

  static AppOperationMode fromWire(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'monitor' => AppOperationMode.monitor,
      _ => AppOperationMode.local,
    };
  }
}

/// Rol asociado a un token en `cucusys-server`.
enum RemoteServerRole {
  monitor,
  admin,
  unknown;

  String get wireValue => name;

  String get label => switch (this) {
        RemoteServerRole.monitor => 'Monitor (solo lectura)',
        RemoteServerRole.admin => 'Administrador',
        RemoteServerRole.unknown => 'Pendiente de verificar',
      };

  static RemoteServerRole fromWire(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'monitor' => RemoteServerRole.monitor,
      'admin' => RemoteServerRole.admin,
      _ => RemoteServerRole.unknown,
    };
  }
}

/// Perfil de conexión remota hacia un daemon `cucusys-server`.
class RemoteServerProfile {
  const RemoteServerProfile({
    required this.id,
    required this.name,
    required this.serverUrl,
    this.token = '',
    this.roleHint = RemoteServerRole.unknown,
    this.allowInsecureTls = false,
    this.lastConnectedAt,
  });

  final String id;
  final String name;
  final String serverUrl;

  /// Token de acceso guardado cifrado dentro de `vault.enc`.
  final String token;
  final RemoteServerRole roleHint;
  final bool allowInsecureTls;
  final DateTime? lastConnectedAt;

  /// Normaliza la URL eliminando barras finales sobrantes.
  static String normalizeUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  RemoteServerProfile copyWith({
    String? id,
    String? name,
    String? serverUrl,
    String? token,
    RemoteServerRole? roleHint,
    bool? allowInsecureTls,
    DateTime? lastConnectedAt,
    bool clearLastConnectedAt = false,
  }) {
    return RemoteServerProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      serverUrl: serverUrl != null ? normalizeUrl(serverUrl) : this.serverUrl,
      token: token ?? this.token,
      roleHint: roleHint ?? this.roleHint,
      allowInsecureTls: allowInsecureTls ?? this.allowInsecureTls,
      lastConnectedAt: clearLastConnectedAt
          ? null
          : (lastConnectedAt ?? this.lastConnectedAt),
    );
  }

  Map<String, dynamic> toJson({bool includeSecrets = true}) {
    final map = <String, dynamic>{
      'id': id,
      'name': name,
      'serverUrl': normalizeUrl(serverUrl),
      'roleHint': roleHint.wireValue,
      'allowInsecureTls': allowInsecureTls,
      if (lastConnectedAt != null)
        'lastConnectedAt': lastConnectedAt!.toIso8601String(),
    };
    if (includeSecrets && token.isNotEmpty) {
      map['token'] = token;
    }
    return map;
  }

  factory RemoteServerProfile.fromJson(Map<String, dynamic> json) {
    final rawUrl = normalizeUrl((json['serverUrl'] as String?) ?? '');
    final rawName = ((json['name'] as String?) ?? '').trim();
    final rawLast = json['lastConnectedAt'] as String?;
    return RemoteServerProfile(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : generateId('remote'),
      name: rawName.isNotEmpty ? rawName : rawUrl,
      serverUrl: rawUrl,
      token: (json['token'] as String?) ?? '',
      roleHint: RemoteServerRole.fromWire(json['roleHint'] as String?),
      allowInsecureTls: (json['allowInsecureTls'] as bool?) ?? false,
      lastConnectedAt: rawLast != null ? DateTime.tryParse(rawLast) : null,
    );
  }
}

/// Configuración persistida del modo de operación y perfiles de servidor remoto.
class AppModeConfig {
  const AppModeConfig({
    this.configured = false,
    this.mode = AppOperationMode.local,
    this.rememberChoice = true,
    this.activeRemoteProfileId,
    this.remoteProfiles = const [],
  });

  /// `false` en una instalación nueva para mostrar el selector inicial de modo.
  final bool configured;
  final AppOperationMode mode;

  /// Si es `false`, muestra el selector de modo al abrir la aplicación.
  final bool rememberChoice;
  final String? activeRemoteProfileId;
  final List<RemoteServerProfile> remoteProfiles;

  RemoteServerProfile? get activeRemoteProfile {
    if (remoteProfiles.isEmpty) return null;
    if (activeRemoteProfileId != null) {
      for (final p in remoteProfiles) {
        if (p.id == activeRemoteProfileId) return p;
      }
    }
    return remoteProfiles.first;
  }

  AppModeConfig copyWith({
    bool? configured,
    AppOperationMode? mode,
    bool? rememberChoice,
    String? activeRemoteProfileId,
    bool clearActiveRemoteProfileId = false,
    List<RemoteServerProfile>? remoteProfiles,
  }) {
    return AppModeConfig(
      configured: configured ?? this.configured,
      mode: mode ?? this.mode,
      rememberChoice: rememberChoice ?? this.rememberChoice,
      activeRemoteProfileId: clearActiveRemoteProfileId
          ? null
          : (activeRemoteProfileId ?? this.activeRemoteProfileId),
      remoteProfiles: remoteProfiles ?? this.remoteProfiles,
    );
  }

  Map<String, dynamic> toJson({bool includeSecrets = true}) => {
        'configured': configured,
        'mode': mode.wireValue,
        'rememberChoice': rememberChoice,
        if (activeRemoteProfileId != null)
          'activeRemoteProfileId': activeRemoteProfileId,
        'remoteProfiles': remoteProfiles
            .map((p) => p.toJson(includeSecrets: includeSecrets))
            .toList(),
      };

  factory AppModeConfig.fromJson(Map<String, dynamic> json) {
    final profiles = (json['remoteProfiles'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(RemoteServerProfile.fromJson)
        .where((p) => p.serverUrl.isNotEmpty)
        .toList();
    return AppModeConfig(
      configured: (json['configured'] as bool?) ?? true,
      mode: AppOperationMode.fromWire(json['mode'] as String?),
      rememberChoice: (json['rememberChoice'] as bool?) ?? true,
      activeRemoteProfileId: json['activeRemoteProfileId'] as String?,
      remoteProfiles: profiles,
    );
  }
}
