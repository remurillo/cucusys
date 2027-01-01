import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../models/app_mode_models.dart';
import '../models/server_profile.dart';

/// Token de acceso para la API REST / WebSocket de `cucusys-server`.
///
/// Por seguridad, nunca se almacena el token en texto claro: únicamente su hash SHA-256
/// y un prefijo corto para identificarlo en la interfaz o CLI.
class ServerApiToken {
  const ServerApiToken({
    required this.id,
    required this.name,
    required this.role,
    required this.tokenHash,
    required this.tokenPrefix,
    required this.createdAt,
    this.lastUsedAt,
    this.revoked = false,
  });

  final String id;
  final String name;
  final RemoteServerRole role;
  final String tokenHash;
  final String tokenPrefix;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final bool revoked;

  bool get isAdmin => !revoked && role == RemoteServerRole.admin;
  bool get isMonitor => !revoked && role == RemoteServerRole.monitor;

  static String hashPlaintext(String plaintext) {
    return sha256.convert(utf8.encode(plaintext.trim())).toString();
  }

  /// Genera un par `(ServerApiToken, plaintextToken)` criptográficamente seguro.
  static (ServerApiToken token, String plaintext) generate({
    required String name,
    required RemoteServerRole role,
  }) {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final raw = base64UrlEncode(bytes).replaceAll('=', '');
    final rolePrefix = role == RemoteServerRole.admin ? 'adm' : 'mon';
    final plaintext = 'cucusys_${rolePrefix}_$raw';
    final prefix = plaintext.substring(0, 18);
    final tok = ServerApiToken(
      id: generateId('tok'),
      name: name.trim().isEmpty ? role.label : name.trim(),
      role: role,
      tokenHash: hashPlaintext(plaintext),
      tokenPrefix: '$prefix…',
      createdAt: DateTime.now().toUtc(),
    );
    return (tok, plaintext);
  }

  bool matchesPlaintext(String candidate) {
    if (revoked || candidate.trim().isEmpty) return false;
    final candidateHash = hashPlaintext(candidate);
    if (candidateHash.length != tokenHash.length) return false;
    var diff = 0;
    for (int i = 0; i < tokenHash.length; i++) {
      diff |= candidateHash.codeUnitAt(i) ^ tokenHash.codeUnitAt(i);
    }
    return diff == 0;
  }

  ServerApiToken copyWith({
    String? name,
    RemoteServerRole? role,
    DateTime? lastUsedAt,
    bool? revoked,
  }) {
    return ServerApiToken(
      id: id,
      name: name ?? this.name,
      role: role ?? this.role,
      tokenHash: tokenHash,
      tokenPrefix: tokenPrefix,
      createdAt: createdAt,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      revoked: revoked ?? this.revoked,
    );
  }

  Map<String, dynamic> toJson({bool includeHash = true}) => {
        'id': id,
        'name': name,
        'role': role.wireValue,
        if (includeHash) 'tokenHash': tokenHash,
        'tokenPrefix': tokenPrefix,
        'createdAt': createdAt.toUtc().toIso8601String(),
        if (lastUsedAt != null)
          'lastUsedAt': lastUsedAt!.toUtc().toIso8601String(),
        'revoked': revoked,
      };

  factory ServerApiToken.fromJson(Map<String, dynamic> json) => ServerApiToken(
        id: (json['id'] as String?) ?? generateId('tok'),
        name: (json['name'] as String?) ?? 'Token',
        role: RemoteServerRole.fromWire(json['role'] as String?),
        tokenHash: (json['tokenHash'] as String?) ?? '',
        tokenPrefix: (json['tokenPrefix'] as String?) ?? '',
        createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.now().toUtc(),
        lastUsedAt: json['lastUsedAt'] != null
            ? DateTime.tryParse(json['lastUsedAt'] as String)
            : null,
        revoked: (json['revoked'] as bool?) ?? false,
      );
}

/// Muestra persistida del historial/timeline global (horas / días / semanas).
class TimelineHistoryEntry {
  const TimelineHistoryEntry({
    required this.timestamp,
    required this.avgCpuPercent,
    required this.onlineCount,
    required this.totalCount,
    required this.alertsCount,
    required this.healthScore,
  });

  final DateTime timestamp;
  final double avgCpuPercent;
  final int onlineCount;
  final int totalCount;
  final int alertsCount;
  final int healthScore;

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toUtc().toIso8601String(),
        'avgCpuPercent': double.parse(avgCpuPercent.toStringAsFixed(2)),
        'onlineCount': onlineCount,
        'totalCount': totalCount,
        'alertsCount': alertsCount,
        'healthScore': healthScore,
      };

  factory TimelineHistoryEntry.fromJson(Map<String, dynamic> json) =>
      TimelineHistoryEntry(
        timestamp:
            DateTime.tryParse((json['timestamp'] as String?) ?? '')?.toLocal() ??
                DateTime.now(),
        avgCpuPercent: (json['avgCpuPercent'] as num?)?.toDouble() ?? 0,
        onlineCount: (json['onlineCount'] as num?)?.toInt() ?? 0,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        alertsCount: (json['alertsCount'] as num?)?.toInt() ?? 0,
        healthScore: (json['healthScore'] as num?)?.toInt() ?? 100,
      );
}
