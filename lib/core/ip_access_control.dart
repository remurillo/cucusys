import 'dart:io';

/// Regla de red IP individual o subred CIDR (IPv4 e IPv6).
///
/// Soporta:
/// - IPv4 exacta: `203.0.113.10`
/// - IPv4 CIDR: `192.168.1.0/24`, `10.8.0.0/16`
/// - IPv6 exacta: `::1`, `2001:db8::1`
/// - IPv6 CIDR: `fd00::/8`, `2001:db8::/32`
/// - Direcciones IPv4-mapped IPv6 (`::ffff:192.168.1.5`) normalizadas a IPv4.
class IpCidrRule {
  IpCidrRule._({
    required this.raw,
    required this.networkBytes,
    required this.prefixLength,
    required this.isIpv4,
  });

  final String raw;
  final List<int> networkBytes;
  final int prefixLength;
  final bool isIpv4;

  static String normalizeIpString(String rawIp) {
    var clean = rawIp.trim();
    if (clean.startsWith('[') && clean.endsWith(']')) {
      clean = clean.substring(1, clean.length - 1);
    }
    // Quitar scope id de IPv6 (ej. fe80::1%eth0)
    final pct = clean.indexOf('%');
    if (pct > 0) {
      clean = clean.substring(0, pct);
    }
    final low = clean.toLowerCase();
    if (low.startsWith('::ffff:')) {
      final mapped = clean.substring(7);
      final parsed = InternetAddress.tryParse(mapped);
      if (parsed != null && parsed.type == InternetAddressType.IPv4) {
        return parsed.address;
      }
    }
    return clean;
  }

  static IpCidrRule? tryParse(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    final slashIdx = trimmed.indexOf('/');
    final ipPart =
        slashIdx >= 0 ? trimmed.substring(0, slashIdx).trim() : trimmed;
    final prefixPart =
        slashIdx >= 0 ? trimmed.substring(slashIdx + 1).trim() : null;

    final normalizedIp = normalizeIpString(ipPart);
    final addr = InternetAddress.tryParse(normalizedIp);
    if (addr == null) return null;

    final isV4 = addr.type == InternetAddressType.IPv4;
    final maxBits = isV4 ? 32 : 128;
    final prefix = prefixPart == null ? maxBits : int.tryParse(prefixPart);
    if (prefix == null || prefix < 0 || prefix > maxBits) return null;

    return IpCidrRule._(
      raw: trimmed,
      networkBytes: addr.rawAddress,
      prefixLength: prefix,
      isIpv4: isV4,
    );
  }

  bool matchesIp(String candidateIp) {
    final normalized = normalizeIpString(candidateIp);
    final addr = InternetAddress.tryParse(normalized);
    if (addr == null) return false;
    final candidateV4 = addr.type == InternetAddressType.IPv4;
    if (candidateV4 != isIpv4) return false;

    final bytes = addr.rawAddress;
    final fullBytes = prefixLength ~/ 8;
    final remainingBits = prefixLength % 8;

    for (int i = 0; i < fullBytes; i++) {
      if (bytes[i] != networkBytes[i]) return false;
    }
    if (remainingBits > 0) {
      final mask = (0xFF << (8 - remainingBits)) & 0xFF;
      if ((bytes[fullBytes] & mask) != (networkBytes[fullBytes] & mask)) {
        return false;
      }
    }
    return true;
  }
}

/// Control de acceso por lista blanca de IPs/CIDR con soporte seguro para proxies inversos.
class IpAccessControl {
  IpAccessControl({
    List<IpCidrRule> allowedRules = const [],
    List<IpCidrRule> trustedProxyRules = const [],
  })  : allowedRules = List.unmodifiable(allowedRules),
        trustedProxyRules = List.unmodifiable(trustedProxyRules);

  factory IpAccessControl.fromStrings({
    Iterable<String> allowedCidrs = const [],
    Iterable<String> trustedProxies = const [],
  }) {
    final allow = <IpCidrRule>[];
    for (final raw in allowedCidrs) {
      for (final token in raw.split(RegExp(r'[\s,;]+'))) {
        if (token.trim().isEmpty) continue;
        final rule = IpCidrRule.tryParse(token);
        if (rule == null) {
          throw FormatException('IP o CIDR inválido en allow-ips: "$token"');
        }
        allow.add(rule);
      }
    }

    final proxies = <IpCidrRule>[];
    for (final raw in trustedProxies) {
      for (final token in raw.split(RegExp(r'[\s,;]+'))) {
        if (token.trim().isEmpty) continue;
        final rule = IpCidrRule.tryParse(token);
        if (rule == null) {
          throw FormatException(
            'IP o CIDR inválido en trusted-proxies: "$token"',
          );
        }
        proxies.add(rule);
      }
    }

    return IpAccessControl(
      allowedRules: allow,
      trustedProxyRules: proxies,
    );
  }

  final List<IpCidrRule> allowedRules;
  final List<IpCidrRule> trustedProxyRules;

  bool get isAllowListActive => allowedRules.isNotEmpty;

  bool isTrustedProxy(String ip) {
    final norm = IpCidrRule.normalizeIpString(ip);
    return trustedProxyRules.any((r) => r.matchesIp(norm));
  }

  /// Determina la IP real del cliente de forma segura contra suplantación de cabeceras.
  ///
  /// - Si el peer TCP directo NO está en [trustedProxyRules], se ignora por completo
  ///   `X-Forwarded-For` y `X-Real-IP` (evita spoofing).
  /// - Si el peer TCP directo SÍ es un proxy de confianza (p. ej. Nginx/Caddy en
  ///   `127.0.0.1`), se extrae la primera IP no-proxy leyendo `X-Forwarded-For`
  ///   de derecha a izquierda, o bien `X-Real-IP`.
  String resolveClientIp({
    required String remoteAddress,
    String? xForwardedFor,
    String? xRealIp,
  }) {
    final peer = IpCidrRule.normalizeIpString(remoteAddress);
    if (!isTrustedProxy(peer)) {
      return peer;
    }

    if (xForwardedFor != null && xForwardedFor.trim().isNotEmpty) {
      final chain = xForwardedFor
          .split(',')
          .map(IpCidrRule.normalizeIpString)
          .where((ip) => InternetAddress.tryParse(ip) != null)
          .toList();
      // Recorrer de derecha a izquierda saltando proxies de confianza encadenados
      for (int i = chain.length - 1; i >= 0; i--) {
        if (!isTrustedProxy(chain[i])) {
          return chain[i];
        }
      }
      if (chain.isNotEmpty) return chain.first;
    }

    if (xRealIp != null && xRealIp.trim().isNotEmpty) {
      final norm = IpCidrRule.normalizeIpString(xRealIp);
      if (InternetAddress.tryParse(norm) != null) {
        return norm;
      }
    }

    return peer;
  }

  bool isIpAllowed(String clientIp) {
    if (!isAllowListActive) return true;
    final norm = IpCidrRule.normalizeIpString(clientIp);
    return allowedRules.any((r) => r.matchesIp(norm));
  }

  static bool isLoopbackIp(String ip) {
    final norm = IpCidrRule.normalizeIpString(ip);
    final addr = InternetAddress.tryParse(norm);
    return addr != null && addr.isLoopback;
  }

  Map<String, dynamic> toStatusJson() => {
        'allowListEnabled': isAllowListActive,
        'allowedCidrs': allowedRules.map((r) => r.raw).toList(),
        'trustedProxies': trustedProxyRules.map((r) => r.raw).toList(),
      };
}

/// Limitador de tasa anti fuerza bruta por IP para intentos de autenticación fallidos.
class AuthRateLimiter {
  AuthRateLimiter({
    this.maxFailures = 10,
    this.window = const Duration(minutes: 5),
    this.blockDuration = const Duration(minutes: 15),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final int maxFailures;
  final Duration window;
  final Duration blockDuration;
  final DateTime Function() _clock;

  final Map<String, List<DateTime>> _failuresByIp = {};
  final Map<String, DateTime> _blockedUntilByIp = {};

  bool get isEnabled => maxFailures > 0;

  /// Si la IP está bloqueada temporalmente, devuelve los segundos restantes (> 0).
  int? retryAfterSeconds(String clientIp) {
    if (!isEnabled) return null;
    final ip = IpCidrRule.normalizeIpString(clientIp);
    final until = _blockedUntilByIp[ip];
    if (until == null) return null;
    final now = _clock();
    if (!now.isBefore(until)) {
      _blockedUntilByIp.remove(ip);
      _failuresByIp.remove(ip);
      return null;
    }
    final remaining = until.difference(now).inSeconds;
    return remaining < 1 ? 1 : remaining;
  }

  /// Registra un fallo de autenticación (`401`). Devuelve `true` si la IP acaba de quedar bloqueada.
  bool recordFailure(String clientIp) {
    if (!isEnabled) return false;
    final ip = IpCidrRule.normalizeIpString(clientIp);
    final now = _clock();
    final cutoff = now.subtract(window);
    final list = (_failuresByIp[ip] ?? <DateTime>[])
      ..removeWhere((t) => t.isBefore(cutoff))
      ..add(now);
    _failuresByIp[ip] = list;

    if (list.length >= maxFailures) {
      _blockedUntilByIp[ip] = now.add(blockDuration);
      return true;
    }
    return false;
  }

  void recordSuccess(String clientIp) {
    final ip = IpCidrRule.normalizeIpString(clientIp);
    _failuresByIp.remove(ip);
    _blockedUntilByIp.remove(ip);
  }

  int get currentlyBlockedCount {
    final now = _clock();
    _blockedUntilByIp.removeWhere((_, until) => !now.isBefore(until));
    return _blockedUntilByIp.length;
  }

  Map<String, dynamic> toStatusJson() => {
        'enabled': isEnabled,
        'maxFailures': maxFailures,
        'windowSeconds': window.inSeconds,
        'blockDurationSeconds': blockDuration.inSeconds,
        'currentlyBlockedIps': currentlyBlockedCount,
      };
}
