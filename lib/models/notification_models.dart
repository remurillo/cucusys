import 'server_profile.dart';

enum NotificationChannelType {
  telegram('telegram', 'Telegram Bot'),
  ntfy('ntfy', 'ntfy / UnifiedPush'),
  webhook('webhook', 'Webhook JSON'),
  smtp('smtp', 'Correo SMTP');

  const NotificationChannelType(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static NotificationChannelType fromWire(String? value) {
    return NotificationChannelType.values.firstWhere(
      (t) => t.wireValue == value,
      orElse: () => NotificationChannelType.webhook,
    );
  }
}

enum NotificationMinSeverity {
  criticalOnly('critical_only', 'Solo alertas CRITICAL'),
  warningAndCritical('warning_and_critical', 'WARNING y CRITICAL');

  const NotificationMinSeverity(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static NotificationMinSeverity fromWire(String? value) {
    return NotificationMinSeverity.values.firstWhere(
      (s) => s.wireValue == value,
      orElse: () => NotificationMinSeverity.criticalOnly,
    );
  }

  bool matches({required bool isCritical}) {
    if (this == NotificationMinSeverity.warningAndCritical) return true;
    return isCritical;
  }
}

/// Configuración de un canal de notificación externo guardado cifrado en `vault.enc`.
class NotificationChannelConfig {
  const NotificationChannelConfig({
    required this.id,
    required this.name,
    required this.type,
    this.enabled = true,
    this.minSeverity = NotificationMinSeverity.criticalOnly,
    this.cooldownMinutes = 15,
    this.notifyOnRecovery = true,
    // Telegram
    this.telegramBotToken,
    this.telegramChatId,
    // ntfy / UnifiedPush
    this.ntfyServerUrl = 'https://ntfy.sh',
    this.ntfyTopic,
    this.ntfyAuthToken,
    // Webhook JSON
    this.webhookUrl,
    this.webhookAuthHeader,
    // Correo SMTP
    this.smtpHost,
    this.smtpPort = 587,
    this.smtpUseTls = true,
    this.smtpUsername,
    this.smtpPassword,
    this.smtpFrom,
    this.smtpTo,
  });

  final String id;
  final String name;
  final NotificationChannelType type;
  final bool enabled;
  final NotificationMinSeverity minSeverity;

  /// Tiempo mínimo (en minutos) entre envíos repetidos de la misma alerta por este canal.
  final int cooldownMinutes;

  /// Si es `true`, envía un aviso `[OK / RECUPERADO]` cuando una alerta previamente notificada se resuelve.
  final bool notifyOnRecovery;

  final String? telegramBotToken;
  final String? telegramChatId;

  final String ntfyServerUrl;
  final String? ntfyTopic;
  final String? ntfyAuthToken;

  final String? webhookUrl;
  final String? webhookAuthHeader;

  final String? smtpHost;
  final int smtpPort;
  final bool smtpUseTls;
  final String? smtpUsername;
  final String? smtpPassword;
  final String? smtpFrom;
  final String? smtpTo;

  String get targetSummary {
    switch (type) {
      case NotificationChannelType.telegram:
        return 'Chat ${telegramChatId ?? '(sin chat_id)'}';
      case NotificationChannelType.ntfy:
        final base = ntfyServerUrl.endsWith('/')
            ? ntfyServerUrl.substring(0, ntfyServerUrl.length - 1)
            : ntfyServerUrl;
        return '$base/${ntfyTopic ?? '(sin topic)'}';
      case NotificationChannelType.webhook:
        return webhookUrl ?? '(sin URL)';
      case NotificationChannelType.smtp:
        return '${smtpTo ?? '(sin destino)'} vía ${smtpHost ?? '?'}:$smtpPort';
    }
  }

  NotificationChannelConfig copyWith({
    String? id,
    String? name,
    NotificationChannelType? type,
    bool? enabled,
    NotificationMinSeverity? minSeverity,
    int? cooldownMinutes,
    bool? notifyOnRecovery,
    String? telegramBotToken,
    String? telegramChatId,
    String? ntfyServerUrl,
    String? ntfyTopic,
    String? ntfyAuthToken,
    String? webhookUrl,
    String? webhookAuthHeader,
    String? smtpHost,
    int? smtpPort,
    bool? smtpUseTls,
    String? smtpUsername,
    String? smtpPassword,
    String? smtpFrom,
    String? smtpTo,
  }) {
    return NotificationChannelConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      enabled: enabled ?? this.enabled,
      minSeverity: minSeverity ?? this.minSeverity,
      cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
      notifyOnRecovery: notifyOnRecovery ?? this.notifyOnRecovery,
      telegramBotToken: telegramBotToken ?? this.telegramBotToken,
      telegramChatId: telegramChatId ?? this.telegramChatId,
      ntfyServerUrl: ntfyServerUrl ?? this.ntfyServerUrl,
      ntfyTopic: ntfyTopic ?? this.ntfyTopic,
      ntfyAuthToken: ntfyAuthToken ?? this.ntfyAuthToken,
      webhookUrl: webhookUrl ?? this.webhookUrl,
      webhookAuthHeader: webhookAuthHeader ?? this.webhookAuthHeader,
      smtpHost: smtpHost ?? this.smtpHost,
      smtpPort: smtpPort ?? this.smtpPort,
      smtpUseTls: smtpUseTls ?? this.smtpUseTls,
      smtpUsername: smtpUsername ?? this.smtpUsername,
      smtpPassword: smtpPassword ?? this.smtpPassword,
      smtpFrom: smtpFrom ?? this.smtpFrom,
      smtpTo: smtpTo ?? this.smtpTo,
    );
  }

  Map<String, dynamic> toJson({bool includeSecrets = true}) {
    final map = <String, dynamic>{
      'id': id,
      'name': name,
      'type': type.wireValue,
      'enabled': enabled,
      'minSeverity': minSeverity.wireValue,
      'cooldownMinutes': cooldownMinutes,
      'notifyOnRecovery': notifyOnRecovery,
      if (telegramChatId != null && telegramChatId!.isNotEmpty)
        'telegramChatId': telegramChatId,
      'ntfyServerUrl': ntfyServerUrl,
      if (ntfyTopic != null && ntfyTopic!.isNotEmpty) 'ntfyTopic': ntfyTopic,
      if (webhookUrl != null && webhookUrl!.isNotEmpty) 'webhookUrl': webhookUrl,
      if (smtpHost != null && smtpHost!.isNotEmpty) 'smtpHost': smtpHost,
      'smtpPort': smtpPort,
      'smtpUseTls': smtpUseTls,
      if (smtpUsername != null && smtpUsername!.isNotEmpty)
        'smtpUsername': smtpUsername,
      if (smtpFrom != null && smtpFrom!.isNotEmpty) 'smtpFrom': smtpFrom,
      if (smtpTo != null && smtpTo!.isNotEmpty) 'smtpTo': smtpTo,
    };
    if (includeSecrets) {
      if (telegramBotToken != null && telegramBotToken!.isNotEmpty) {
        map['telegramBotToken'] = telegramBotToken;
      }
      if (ntfyAuthToken != null && ntfyAuthToken!.isNotEmpty) {
        map['ntfyAuthToken'] = ntfyAuthToken;
      }
      if (webhookAuthHeader != null && webhookAuthHeader!.isNotEmpty) {
        map['webhookAuthHeader'] = webhookAuthHeader;
      }
      if (smtpPassword != null && smtpPassword!.isNotEmpty) {
        map['smtpPassword'] = smtpPassword;
      }
    }
    return map;
  }

  factory NotificationChannelConfig.fromJson(Map<String, dynamic> json) {
    final type = NotificationChannelType.fromWire(json['type'] as String?);
    final rawName = (json['name'] as String?)?.trim();
    return NotificationChannelConfig(
      id: (json['id'] as String?) ?? generateId('notif'),
      name: (rawName != null && rawName.isNotEmpty) ? rawName : type.label,
      type: type,
      enabled: (json['enabled'] as bool?) ?? true,
      minSeverity:
          NotificationMinSeverity.fromWire(json['minSeverity'] as String?),
      cooldownMinutes:
          ((json['cooldownMinutes'] as num?)?.toInt() ?? 15).clamp(0, 1440),
      notifyOnRecovery: (json['notifyOnRecovery'] as bool?) ?? true,
      telegramBotToken: json['telegramBotToken'] as String?,
      telegramChatId: json['telegramChatId'] as String?,
      ntfyServerUrl: (json['ntfyServerUrl'] as String?)?.trim().isNotEmpty == true
          ? (json['ntfyServerUrl'] as String).trim()
          : 'https://ntfy.sh',
      ntfyTopic: json['ntfyTopic'] as String?,
      ntfyAuthToken: json['ntfyAuthToken'] as String?,
      webhookUrl: json['webhookUrl'] as String?,
      webhookAuthHeader: json['webhookAuthHeader'] as String?,
      smtpHost: json['smtpHost'] as String?,
      smtpPort: ((json['smtpPort'] as num?)?.toInt() ?? 587).clamp(1, 65535),
      smtpUseTls: (json['smtpUseTls'] as bool?) ?? true,
      smtpUsername: json['smtpUsername'] as String?,
      smtpPassword: json['smtpPassword'] as String?,
      smtpFrom: json['smtpFrom'] as String?,
      smtpTo: json['smtpTo'] as String?,
    );
  }
}
