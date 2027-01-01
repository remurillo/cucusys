import 'server_profile.dart';

class SystemAlert {
  const SystemAlert({
    required this.key,
    required this.server,
    required this.title,
    required this.category,
    required this.isCritical,
    this.moduleId,
  });

  /// Clave estable dentro del servidor (ej. `disk:/mnt/media`, `module:linux_apps:ufw`).
  final String key;
  final ServerProfile server;
  final String title;
  final String category;
  final bool isCritical;
  final String? moduleId;

  Map<String, dynamic> toJson() => {
        'key': key,
        'serverId': server.id,
        'serverName': server.name,
        'serverHost': server.host,
        'title': title,
        'category': category,
        'isCritical': isCritical,
        if (moduleId != null) 'moduleId': moduleId,
      };

  factory SystemAlert.fromJson(
    Map<String, dynamic> json, {
    ServerProfile? resolvedServer,
  }) {
    final srv = resolvedServer ??
        ServerProfile(
          id: (json['serverId'] as String?) ?? '',
          name: (json['serverName'] as String?) ?? '',
          host: (json['serverHost'] as String?) ?? '',
        );
    return SystemAlert(
      key: (json['key'] as String?) ?? '',
      server: srv,
      title: (json['title'] as String?) ?? '',
      category: (json['category'] as String?) ?? '',
      isCritical: (json['isCritical'] as bool?) ?? false,
      moduleId: json['moduleId'] as String?,
    );
  }
}

class MutedAlertRule {
  const MutedAlertRule({
    required this.id,
    required this.serverId,
    required this.serverName,
    required this.alertKey,
    required this.alertTitle,
    required this.createdAt,
    this.expiresAt,
    this.note = '',
  });

  final String id;
  final String serverId;
  final String serverName;
  final String alertKey;
  final String alertTitle;
  final DateTime createdAt;

  /// Si es `null`, la alerta está reconocida/silenciada permanentemente.
  /// Si tiene fecha, volverá a avisar automáticamente al vencer.
  final DateTime? expiresAt;
  final String note;

  bool get isPermanent => expiresAt == null;

  bool get isExpired =>
      expiresAt != null && DateTime.now().isAfter(expiresAt!);

  String get statusLabel {
    if (expiresAt == null) return 'Reconocida (silenciada)';
    final diff = expiresAt!.difference(DateTime.now());
    if (diff.isNegative) return 'Expirada';
    if (diff.inDays >= 1) return 'Recordar en ${diff.inDays}d';
    if (diff.inHours >= 1) return 'Recordar en ${diff.inHours}h';
    return 'Recordar en <1h';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'serverId': serverId,
        'serverName': serverName,
        'alertKey': alertKey,
        'alertTitle': alertTitle,
        'createdAt': createdAt.toIso8601String(),
        if (expiresAt != null) 'expiresAt': expiresAt!.toIso8601String(),
        'note': note,
      };

  factory MutedAlertRule.fromJson(Map<String, dynamic> json) => MutedAlertRule(
        id: (json['id'] as String?) ?? generateId('mute'),
        serverId: (json['serverId'] as String?) ?? '',
        serverName: (json['serverName'] as String?) ?? '',
        alertKey: (json['alertKey'] as String?) ?? '',
        alertTitle: (json['alertTitle'] as String?) ?? '',
        createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.now(),
        expiresAt: json['expiresAt'] != null
            ? DateTime.tryParse(json['expiresAt'] as String)
            : null,
        note: (json['note'] as String?) ?? '',
      );
}
