import 'dart:convert';

import '../../models/app_module.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../module_types.dart';

// ─────────────────────────────── FAIL2BAN ───────────────────────────────

class Fail2BanJailStatus {
  const Fail2BanJailStatus({
    required this.name,
    required this.currentlyFailed,
    required this.totalFailed,
    required this.currentlyBanned,
    required this.totalBanned,
    required this.bannedIps,
  });

  final String name;
  final int currentlyFailed;
  final int totalFailed;
  final int currentlyBanned;
  final int totalBanned;
  final List<String> bannedIps;

  Map<String, dynamic> toJson() => {
        'name': name,
        'currentlyFailed': currentlyFailed,
        'totalFailed': totalFailed,
        'currentlyBanned': currentlyBanned,
        'totalBanned': totalBanned,
        'bannedIps': bannedIps,
      };

  factory Fail2BanJailStatus.fromJson(Map<String, dynamic> json) =>
      Fail2BanJailStatus(
        name: (json['name'] as String?) ?? '',
        currentlyFailed: (json['currentlyFailed'] as num?)?.toInt() ?? 0,
        totalFailed: (json['totalFailed'] as num?)?.toInt() ?? 0,
        currentlyBanned: (json['currentlyBanned'] as num?)?.toInt() ?? 0,
        totalBanned: (json['totalBanned'] as num?)?.toInt() ?? 0,
        bannedIps: (json['bannedIps'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class UnbannedAttacker {
  const UnbannedAttacker({
    required this.ip,
    required this.jail,
    required this.attempts,
    required this.lastSeen,
    this.recentHourAttempts = 0,
    this.jails = const [],
  });

  final String ip;
  final String jail;
  final int attempts;
  final String lastSeen;
  final int recentHourAttempts;

  /// Todas las jails distintas que han registrado intentos de esta IP en 24h.
  final List<String> jails;

  /// Etiqueta legible de jails (ej. `nginx-botsearch + nginx-bad-request`).
  String get jailsLabel {
    if (jails.length > 1) return jails.join(' + ');
    if (jails.length == 1) return jails.first;
    return jail;
  }

  /// True si todos los avisos de esta IP provienen únicamente de `nginx-limit-req`.
  bool get isRateLimitOnly {
    final list = jails.isNotEmpty
        ? jails
        : (jail.isNotEmpty ? [jail] : const <String>[]);
    return list.isNotEmpty && list.every((j) => j == 'nginx-limit-req');
  }

  /// Umbral mínimo en 24h para alertar por un goteo muy lento sin ráfaga reciente.
  static const int slowDripWarningThreshold = 20;

  /// Amenaza accionable (Warning): evita ruido por intentos leves o goteos
  /// muy lentos (~1 intento/hora) que Fail2Ban gestiona según su propia ventana.
  /// Alerta ante ráfaga reciente (`recentHourAttempts >= 5`), actividad
  /// sostenida activa (`attempts >= 8 && recentHourAttempts >= 3`) o goteo
  /// persistente elevado (`attempts >= 20` en 24h).
  bool get isActionableThreat =>
      recentHourAttempts >= 5 ||
      (attempts >= 8 && recentHourAttempts >= 3) ||
      attempts >= slowDripWarningThreshold;

  /// Amenaza severa (Critical): nunca marca CRITICAL tráfico solo de rate-limit
  /// ni goteos lentos sin ráfaga reciente.
  bool get isSevereThreat =>
      !isRateLimitOnly &&
      (recentHourAttempts >= 10 ||
          (attempts >= 15 && recentHourAttempts >= 5));

  /// Devuelve el prefijo /24 si es IPv4 (ej. `198.51.100.0/24`), o null si es IPv6.
  String? get ipv4Slash24 {
    final parts = ip.split('.');
    if (parts.length != 4) return null;
    return '${parts[0]}.${parts[1]}.${parts[2]}.0/24';
  }

  /// Hora corta `HH:mm` extraída de `YYYY-MM-DD HH:mm:ss`.
  String get shortLastSeen {
    final parts = lastSeen.split(' ');
    if (parts.length >= 2 && parts[1].length >= 5) {
      return parts[1].substring(0, 5);
    }
    return lastSeen;
  }

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'jail': jail,
        'jails': jails.isNotEmpty
            ? jails
            : (jail.isNotEmpty ? [jail] : const <String>[]),
        'attempts': attempts,
        'lastSeen': lastSeen,
        'recentHourAttempts': recentHourAttempts,
      };

  factory UnbannedAttacker.fromJson(Map<String, dynamic> json) {
    final primaryJail = (json['jail'] as String?) ?? '';
    final parsedJails = (json['jails'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .where((s) => s.isNotEmpty)
        .toList();
    return UnbannedAttacker(
      ip: (json['ip'] as String?) ?? '',
      jail: primaryJail,
      jails: parsedJails.isNotEmpty
          ? parsedJails
          : (primaryJail.isNotEmpty ? [primaryJail] : const []),
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      lastSeen: (json['lastSeen'] as String?) ?? '',
      recentHourAttempts: (json['recentHourAttempts'] as num?)?.toInt() ?? 0,
    );
  }
}

class Fail2BanData {
  const Fail2BanData({
    required this.serviceActive,
    required this.jails,
    required this.recentAttackLines,
    required this.unbannedAttackers,
  });

  final bool serviceActive;
  final List<Fail2BanJailStatus> jails;
  final List<String> recentAttackLines;
  final List<UnbannedAttacker> unbannedAttackers;

  int get totalCurrentlyBanned =>
      jails.fold(0, (sum, j) => sum + j.currentlyBanned);

  int get totalCurrentlyFailed =>
      jails.fold(0, (sum, j) => sum + j.currentlyFailed);

  int get totalHistoricalBanned =>
      jails.fold(0, (sum, j) => sum + j.totalBanned);

  Set<String> get allBannedIps => {
        for (final j in jails) ...j.bannedIps,
      };

  Map<String, dynamic> toJson() => {
        'serviceActive': serviceActive,
        'jails': jails.map((j) => j.toJson()).toList(),
        'recentAttackLines': recentAttackLines,
        'unbannedAttackers': unbannedAttackers.map((a) => a.toJson()).toList(),
      };

  factory Fail2BanData.fromJson(Map<String, dynamic> json) => Fail2BanData(
        serviceActive: (json['serviceActive'] as bool?) ?? false,
        jails: (json['jails'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(Fail2BanJailStatus.fromJson)
            .toList(),
        recentAttackLines:
            (json['recentAttackLines'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
        unbannedAttackers:
            (json['unbannedAttackers'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(UnbannedAttacker.fromJson)
                .toList(),
      );
}

class Fail2BanInspector extends CoreModuleInspector {
  const Fail2BanInspector();

  @override
  String get id => 'fail2ban';
  @override
  String get name => 'Fail2Ban (Protección y Ataques)';
  @override
  String get category => 'Seguridad';

  static String buildIpDetailCommand(String ip) {
    final q = shellQuote(ip);
    return '''
printf '=== RESUMEN DE LOGS PARA %s ===\\n' $q
echo ""
echo "--- Dovecot / Mail (protocolo, usuario, TLS) ---"
grep -F $q /var/log/dovecot/*.log /var/log/mail.log 2>/dev/null | tail -n 20 || true
echo ""
echo "--- SSH / Auth ---"
grep -F $q /var/log/auth.log /var/log/secure 2>/dev/null | tail -n 15 || true
echo ""
echo "--- Web (Nginx / Apache) ---"
grep -F $q /var/log/nginx/access.log /var/log/nginx/error.log /var/log/apache2/access.log /var/log/apache2/error.log 2>/dev/null | tail -n 15 || true
echo ""
echo "--- Historial Fail2Ban ---"
grep -F $q /var/log/fail2ban.log 2>/dev/null | tail -n 20 || true
echo ""
echo "--- Puertos abiertos escuchando en este servidor ---"
ss -tulnp 2>/dev/null | awk 'NR==1 || /LISTEN/' | head -n 25 || true
''';
  }

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
if ! command -v fail2ban-client >/dev/null 2>&1 && ! systemctl list-unit-files fail2ban.service 2>/dev/null | grep -q fail2ban; then
  echo "NOT_FOUND"
  exit 0
fi
echo "FOUND:1"
echo "NOW_EPOCH:$(date +%s)"
echo "NOW_LOCAL:$(date '+%Y-%m-%d %H:%M:%S')"
echo "ACTIVE:$(systemctl is-active fail2ban 2>/dev/null || echo inactive)"
JAILS=$(fail2ban-client status 2>/dev/null | awk -F':' '/Jail list/ {print $2}' | tr ',' ' ')
for j in $JAILS; do
  j=$(echo "$j" | tr -d '[:space:]')
  [ -z "$j" ] && continue
  echo "===JAIL:$j==="
  fail2ban-client status "$j" 2>/dev/null
done
echo "===FOUND_HISTORY==="
if [ -r /var/log/fail2ban.log ]; then
  grep -E ' (Found|Ban|Unban) ' /var/log/fail2ban.log 2>/dev/null | tail -n 400
fi
echo "===EVENTS==="
if [ -r /var/log/fail2ban.log ]; then
  grep -E 'NOTICE|WARNING|Ban |Unban |Found ' /var/log/fail2ban.log 2>/dev/null | tail -n 30
else
  journalctl -u fail2ban -n 30 --no-pager -o short-iso 2>/dev/null
fi
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(
    String output, {
    DateTime? nowOverride,
  }) {
    if (!output.contains('FOUND:1')) {
      return ModuleInspectionResult.notDetected('fail2ban');
    }

    bool active = false;
    DateTime? serverNow;
    DateTime? serverLocalNow;
    final jails = <Fail2BanJailStatus>[];
    final historyLines = <String>[];
    final events = <String>[];

    String? currentJail;
    int curFailed = 0, totFailed = 0, curBanned = 0, totBanned = 0;
    List<String> bannedIps = const [];
    String section = 'main';

    void flushJail() {
      if (currentJail == null) return;
      jails.add(
        Fail2BanJailStatus(
          name: currentJail!,
          currentlyFailed: curFailed,
          totalFailed: totFailed,
          currentlyBanned: curBanned,
          totalBanned: totBanned,
          bannedIps: bannedIps,
        ),
      );
      currentJail = null;
      curFailed = 0;
      totFailed = 0;
      curBanned = 0;
      totBanned = 0;
      bannedIps = const [];
    }

    for (final raw in const LineSplitter().convert(output)) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      if (line == '===FOUND_HISTORY===') {
        flushJail();
        section = 'found';
        continue;
      }
      if (line == '===EVENTS===') {
        flushJail();
        section = 'events';
        continue;
      }

      if (section == 'found') {
        historyLines.add(line);
        continue;
      }
      if (section == 'events') {
        events.add(line);
        continue;
      }

      if (line.startsWith('NOW_EPOCH:')) {
        final epoch = int.tryParse(line.substring(10).trim());
        if (epoch != null && epoch > 0) {
          serverNow = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
        }
      } else if (line.startsWith('NOW_LOCAL:')) {
        final rawLocal = line.substring(10).trim();
        final parsed = DateTime.tryParse(rawLocal.replaceFirst(' ', 'T'));
        if (parsed != null) {
          serverLocalNow = parsed;
        }
      } else if (line.startsWith('ACTIVE:')) {
        active = line.substring(7).trim() == 'active';
      } else if (line.startsWith('===JAIL:') && line.endsWith('===')) {
        flushJail();
        currentJail = line.substring(8, line.length - 3).trim();
      } else if (currentJail != null) {
        if (line.contains('Currently failed:')) {
          curFailed = _extractInt(line);
        } else if (line.contains('Total failed:')) {
          totFailed = _extractInt(line);
        } else if (line.contains('Currently banned:')) {
          curBanned = _extractInt(line);
        } else if (line.contains('Total banned:')) {
          totBanned = _extractInt(line);
        } else if (line.contains('Banned IP list:')) {
          final after = line.split('Banned IP list:').last.trim();
          bannedIps = after.isEmpty
              ? const []
              : after
                  .split(RegExp(r'\s+'))
                  .where((ip) => ip.isNotEmpty)
                  .toList();
        }
      }
    }
    flushJail();

    final bannedSet = <String>{for (final j in jails) ...j.bannedIps};
    final referenceNow = nowOverride ?? serverLocalNow ?? serverNow;

    final eventRegex = RegExp(
      r'^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}).*\[([^\]]+)\]\s+(Found|Ban|Unban)\s+([0-9a-fA-F:.]+)',
    );
    final counts = <String, int>{};
    final recentHourCounts = <String, int>{};
    final jailByIp = <String, String>{};
    final jailsByIp = <String, List<String>>{};
    final lastSeenByIp = <String, String>{};

    final linesToAnalyze = historyLines.isNotEmpty ? historyLines : events;
    for (final line in linesToAnalyze) {
      // Con `bantime.increment = true`, fail2ban.observer emite un segundo
      // "Found <ip>, bad" por cada intento ya contado por fail2ban.filter.
      if (line.contains('fail2ban.observer')) continue;
      final m = eventRegex.firstMatch(line);
      if (m == null) continue;
      final tsStr = m.group(1)!;
      final jail = m.group(2)!;
      final kind = m.group(3)!;
      final ip = m.group(4)!;

      if (kind == 'Ban' || kind == 'Unban') {
        counts.remove(ip);
        recentHourCounts.remove(ip);
        jailsByIp.remove(ip);
        continue;
      }

      if (bannedSet.contains(ip)) continue;

      bool withinLastHour = false;
      if (referenceNow != null) {
        final parsedTs = DateTime.tryParse(tsStr.replaceFirst(' ', 'T'));
        if (parsedTs != null) {
          final age = referenceNow.difference(parsedTs);
          if (age.inHours > 24) continue;
          if (age.inMinutes <= 60 && !age.isNegative) {
            withinLastHour = true;
          }
        }
      }

      counts[ip] = (counts[ip] ?? 0) + 1;
      if (withinLastHour) {
        recentHourCounts[ip] = (recentHourCounts[ip] ?? 0) + 1;
      }
      jailByIp[ip] = jail;
      final seenJails = jailsByIp.putIfAbsent(ip, () => <String>[]);
      if (!seenJails.contains(jail)) {
        seenJails.add(jail);
      }
      lastSeenByIp[ip] = tsStr;
    }

    final unbannedAttackers = counts.entries
        .map(
          (e) {
            final primary =
                jailByIp[e.key] ?? (jails.isNotEmpty ? jails.first.name : 'sshd');
            final list = jailsByIp[e.key];
            return UnbannedAttacker(
              ip: e.key,
              jail: primary,
              jails: list != null && list.isNotEmpty
                  ? List<String>.unmodifiable(list)
                  : [primary],
              attempts: e.value,
              lastSeen: lastSeenByIp[e.key] ?? '',
              recentHourAttempts: recentHourCounts[e.key] ?? 0,
            );
          },
        )
        .toList()
      ..sort((a, b) => b.attempts.compareTo(a.attempts));

    final data = Fail2BanData(
      serviceActive: active,
      jails: jails,
      recentAttackLines: events.reversed.toList(),
      unbannedAttackers: unbannedAttackers,
    );

    final alerts = <ModuleAlert>[];
    ModuleHealth health = ModuleHealth.healthy;

    if (!active) {
      health = ModuleHealth.critical;
      alerts.add(
        const ModuleAlert(
          key: 'service_down',
          message: 'Fail2Ban está detenido',
          isCritical: true,
        ),
      );
    } else {
      final dangerous =
          unbannedAttackers.where((a) => a.isActionableThreat).toList();
      if (dangerous.isNotEmpty) {
        final severe = dangerous.any((a) => a.isSevereThreat);
        health = severe ? ModuleHealth.critical : ModuleHealth.warning;
        for (final attacker in dangerous.take(5)) {
          final timeSuffix = attacker.shortLastSeen.isNotEmpty
              ? ' · últ. ${attacker.shortLastSeen}'
              : '';
          alerts.add(
            ModuleAlert(
              key: 'unbanned:${attacker.jail}:${attacker.ip}',
              message:
                  'IP ${attacker.ip} atacando [${attacker.jailsLabel}] (${attacker.attempts} intentos/24h sin bloquear$timeSuffix)',
              isCritical: attacker.isSevereThreat,
            ),
          );
        }
      }
    }

    final dangerousCount =
        unbannedAttackers.where((a) => a.isActionableThreat).length;
    final summary = !active
        ? 'Detenido'
        : (dangerousCount > 0
            ? '$dangerousCount IP(s) sin bloquear · ${data.totalCurrentlyBanned} bloqueadas'
            : 'Protegido · ${data.totalCurrentlyBanned} bloqueadas (${jails.length} jails)');

    return ModuleInspectionResult(
      moduleId: 'fail2ban',
      detected: true,
      collectedAt: DateTime.now(),
      health: health,
      summary: summary,
      alerts: alerts,
      data: data,
    );
  }

  static int _extractInt(String line) {
    final m = RegExp(r':\s*(\d+)').firstMatch(line);
    return m != null ? (int.tryParse(m.group(1)!) ?? 0) : 0;
  }

  @override
  Object? encodeData(Object? data) =>
      data is Fail2BanData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? Fail2BanData.fromJson(raw) : null;
}

// ─────────────────────────────── RELAYS ───────────────────────────────

class DetectedRelayEntry {
  const DetectedRelayEntry({
    required this.name,
    required this.kind,
    required this.unit,
    required this.status,
  });

  final String name;
  final String kind;
  final String unit;
  final String status;

  bool get isActive => status == 'active';

  Map<String, dynamic> toJson() => {
        'name': name,
        'kind': kind,
        'unit': unit,
        'status': status,
      };

  factory DetectedRelayEntry.fromJson(Map<String, dynamic> json) =>
      DetectedRelayEntry(
        name: (json['name'] as String?) ?? '',
        kind: (json['kind'] as String?) ?? '',
        unit: (json['unit'] as String?) ?? '',
        status: (json['status'] as String?) ?? 'inactive',
      );
}

class RelaysInspector extends CoreModuleInspector {
  const RelaysInspector();

  @override
  String get id => 'relays';
  @override
  String get name => 'Relays, Proxies y Túneles';
  @override
  String get category => 'Red / Relay';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
check_relay() {
  label="$1"; kind="$2"; unit="$3"
  if systemctl list-unit-files "${unit}.service" 2>/dev/null | grep -q "^${unit}\.service"; then
    st=$(systemctl is-active "$unit" 2>/dev/null || true); [ -z "$st" ] && st=inactive
    en=$(systemctl is-enabled "$unit" 2>/dev/null || true); [ -z "$en" ] && en=disabled
    if [ "$st" = "active" ] || [ "$st" = "activating" ] || [ "$st" = "failed" ] || [ "$en" = "enabled" ]; then
      echo "RELAY|$label|$kind|$unit|$st"
    fi
  fi
}

check_relay "Coturn (TURN/STUN)" "TURN/STUN Relay" "coturn"
check_relay "ntfy Push Server" "Push Relay" "ntfy"
check_relay "HAProxy" "Load Balancer / Proxy" "haproxy"
check_relay "Caddy" "Reverse Proxy" "caddy"
check_relay "Mosquitto MQTT" "MQTT Broker/Relay" "mosquitto"
check_relay "Matrix Synapse" "Messaging Relay" "matrix-synapse"
check_relay "Cloudflare Tunnel" "Tunnel" "cloudflared"
check_relay "Tailscale" "Mesh VPN / DERP" "tailscaled"
check_relay "Tailscale DERP" "DERP Relay" "derper"
check_relay "FRP Server" "Reverse Tunnel" "frps"
check_relay "FRP Client" "Reverse Tunnel" "frpc"
check_relay "Tor" "Onion Relay/Proxy" "tor"
check_relay "STunnel" "TLS Proxy" "stunnel4"
check_relay "Squid" "HTTP Proxy" "squid"
check_relay "Tinyproxy" "HTTP Proxy" "tinyproxy"

for u in $(systemctl list-unit-files --type=service --no-legend --no-pager 2>/dev/null | awk '{print $1}' | grep -iE '(relay|proxy|tunnel)' | sed 's/\.service$//'); do
  case "$u" in
    *@|systemd-*|dbus-*|snap.*|coturn|ntfy|haproxy|caddy|mosquitto|matrix-synapse|cloudflared|tailscaled|derper|frps|frpc|tor|stunnel4|squid|tinyproxy)
      continue ;;
  esac
  st=$(systemctl is-active "$u" 2>/dev/null || true); [ -z "$st" ] && st=inactive
  en=$(systemctl is-enabled "$u" 2>/dev/null || true); [ -z "$en" ] && en=disabled
  if [ "$st" = "active" ] || [ "$st" = "activating" ] || [ "$st" = "failed" ] || [ "$en" = "enabled" ]; then
    echo "RELAY|$u|Relay/Proxy personalizado|$u|$st"
  fi
done
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    final seen = <String>{};
    final items = <DetectedRelayEntry>[];

    for (final line in const LineSplitter().convert(output)) {
      if (!line.startsWith('RELAY|')) continue;
      final parts = line.split('|');
      if (parts.length < 5) continue;
      final unit = parts[3].trim();
      if (unit.isEmpty || unit.endsWith('@') || seen.contains(unit)) continue;
      seen.add(unit);
      items.add(
        DetectedRelayEntry(
          name: parts[1].trim(),
          kind: parts[2].trim(),
          unit: unit,
          status: parts[4].trim(),
        ),
      );
    }

    if (items.isEmpty) {
      return ModuleInspectionResult.notDetected('relays');
    }

    final down = items.where((e) => !e.isActive).toList();
    return ModuleInspectionResult(
      moduleId: 'relays',
      detected: true,
      collectedAt: DateTime.now(),
      health: down.isEmpty ? ModuleHealth.healthy : ModuleHealth.warning,
      summary: '${items.length - down.length}/${items.length} activos',
      alerts: down
          .map(
            (e) => ModuleAlert(
              key: 'unit:${e.unit}',
              message: '${e.name} (${e.status})',
              isCritical: false,
            ),
          )
          .toList(),
      data: items,
    );
  }

  @override
  Object? encodeData(Object? data) => data is List<DetectedRelayEntry>
      ? data.map((e) => e.toJson()).toList()
      : null;

  @override
  Object? decodeData(Object? raw) => raw is List<dynamic>
      ? raw
          .whereType<Map<String, dynamic>>()
          .map(DetectedRelayEntry.fromJson)
          .toList()
      : null;
}

// ─────────────────────────────── WIREGUARD ───────────────────────────────

class WireGuardInspector extends CoreModuleInspector {
  const WireGuardInspector();

  @override
  String get id => 'wireguard';
  @override
  String get name => 'WireGuard VPN';
  @override
  String get category => 'VPN';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
if ! command -v wg >/dev/null 2>&1; then
  echo "NOT_FOUND"
  exit 0
fi
echo "FOUND:1"
wg show interfaces 2>/dev/null | sed 's/^/IFACES:/'
wg show all dump 2>/dev/null | sed 's/^/DUMP:/'
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    if (!output.contains('FOUND:1')) {
      return ModuleInspectionResult.notDetected('wireguard');
    }

    final ifaces = <String>[];
    final peers = <WireGuardPeer>[];

    for (final line in const LineSplitter().convert(output)) {
      if (line.startsWith('IFACES:')) {
        ifaces.addAll(
          line
              .substring(7)
              .trim()
              .split(RegExp(r'\s+'))
              .where((e) => e.isNotEmpty),
        );
      } else if (line.startsWith('DUMP:')) {
        final cols = line.substring(5).split('\t');
        if (cols.length >= 8) {
          peers.add(
            WireGuardPeer(
              interfaceName: cols[0],
              publicKey: cols[1],
              endpoint: cols[3],
              allowedIps: cols[4],
              latestHandshakeEpoch: int.tryParse(cols[5]) ?? 0,
              rxBytes: int.tryParse(cols[6]) ?? 0,
              txBytes: int.tryParse(cols[7]) ?? 0,
            ),
          );
        }
      }
    }

    final activePeers = peers.where((p) => p.isRecentlyActive).length;
    final alerts = ifaces.isEmpty
        ? const [
            ModuleAlert(
              key: 'no_interfaces',
              message: 'WireGuard instalado sin interfaces activas',
              isCritical: false,
            ),
          ]
        : const <ModuleAlert>[];

    return ModuleInspectionResult(
      moduleId: 'wireguard',
      detected: true,
      collectedAt: DateTime.now(),
      health: ifaces.isEmpty ? ModuleHealth.warning : ModuleHealth.healthy,
      summary:
          '${ifaces.isEmpty ? "0 ifaces" : ifaces.join(", ")} · $activePeers/${peers.length} peers activos',
      alerts: alerts,
      data: WireGuardSnapshot(interfaces: ifaces, peers: peers),
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is WireGuardSnapshot ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? WireGuardSnapshot.fromJson(raw) : null;
}

// ─────────────────────────────── LOGSTALGIA ───────────────────────────────

class LogSourceEntry {
  const LogSourceEntry({
    required this.path,
    this.source = 'system',
    this.domains = const [],
  });

  final String path;
  final String source;
  final List<String> domains;

  bool get isWebLog =>
      source == 'nginx' || source == 'apache' || source == 'caddy';

  bool get isDefaultWebLog =>
      path == '/var/log/nginx/access.log' ||
      path == '/var/log/apache2/access.log' ||
      path == '/var/log/httpd/access_log';

  String get shortPath {
    for (final prefix in const [
      '/var/log/nginx/',
      '/var/log/apache2/',
      '/var/log/httpd/',
      '/var/log/caddy/',
    ]) {
      if (path.startsWith(prefix) && path.length > prefix.length) {
        return path.substring(prefix.length);
      }
    }
    final idx = path.lastIndexOf('/');
    return idx >= 0 && idx < path.length - 1 ? path.substring(idx + 1) : path;
  }

  String get displayTitle {
    if (domains.isNotEmpty) {
      if (domains.length <= 2) return domains.join(', ');
      return '${domains.take(2).join(', ')} (+${domains.length - 2})';
    }
    if (path == '/var/log/nginx/access.log') return 'Nginx (por defecto)';
    if (path == '/var/log/apache2/access.log' ||
        path == '/var/log/httpd/access_log') {
      return 'Apache (por defecto)';
    }
    if (path == '/var/log/apache2/other_vhosts_access.log') {
      return 'Apache (otros vhosts)';
    }
    if (source == 'mail') return 'Correo ($shortPath)';
    if (source == 'fail2ban') return 'Fail2Ban';
    return shortPath;
  }

  String get shortTag {
    if (domains.isNotEmpty) return domains.first;
    if (path == '/var/log/nginx/access.log') return 'nginx';
    if (path == '/var/log/apache2/access.log' ||
        path == '/var/log/httpd/access_log') {
      return 'apache';
    }
    var name = shortPath.replaceAll('/', ':');
    for (final suffix in const [
      '.access.log',
      '-access.log',
      '_access.log',
      '.access_log',
      '-access_log',
      '_access_log',
      '.log',
      '_log',
    ]) {
      if (name.toLowerCase().endsWith(suffix) && name.length > suffix.length) {
        name = name.substring(0, name.length - suffix.length);
        break;
      }
    }
    return name.isEmpty ? shortPath : name;
  }

  static String inferSource(String path) {
    final low = path.toLowerCase();
    if (low.contains('/nginx/')) return 'nginx';
    if (low.contains('/apache2/') || low.contains('/httpd/')) return 'apache';
    if (low.contains('/caddy/')) return 'caddy';
    if (low.contains('fail2ban')) return 'fail2ban';
    if (low.contains('mail') || low.contains('dovecot') || low.contains('postfix')) {
      return 'mail';
    }
    return 'system';
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'source': source,
        'domains': domains,
      };

  factory LogSourceEntry.fromJson(Map<String, dynamic> json) => LogSourceEntry(
        path: (json['path'] as String?) ?? '',
        source: (json['source'] as String?) ?? 'system',
        domains: (json['domains'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class LogstalgiaData {
  LogstalgiaData({
    required this.availableLogs,
    List<LogSourceEntry>? sources,
  }) : sources = sources ??
            availableLogs
                .map(
                  (p) => LogSourceEntry(
                    path: p,
                    source: LogSourceEntry.inferSource(p),
                  ),
                )
                .toList();

  final List<String> availableLogs;
  final List<LogSourceEntry> sources;

  List<LogSourceEntry> get webSources =>
      sources.where((s) => s.isWebLog).toList();

  LogSourceEntry? sourceForPath(String path) {
    for (final s in sources) {
      if (s.path == path) return s;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'availableLogs': availableLogs,
        'sources': sources.map((s) => s.toJson()).toList(),
      };

  factory LogstalgiaData.fromJson(Map<String, dynamic> json) => LogstalgiaData(
        availableLogs: (json['availableLogs'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        sources: (json['sources'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LogSourceEntry.fromJson)
            .toList(),
      );
}

class LogTrafficEvent {
  const LogTrafficEvent({
    required this.timestamp,
    required this.sourceIp,
    required this.method,
    required this.targetPath,
    required this.statusCode,
    required this.bytes,
    required this.rawLine,
    this.vhost,
  });

  final DateTime timestamp;
  final String sourceIp;
  final String method;
  final String targetPath;
  final int statusCode;
  final int bytes;
  final String rawLine;
  final String? vhost;

  static LogTrafficEvent? tryParse(String rawLine) {
    final line = rawLine.trim();
    if (line.isEmpty) return null;

    final httpMatch = RegExp(
      r'^(?:([^\s\[]+)\s+)?((?:\d{1,3}\.){3}\d{1,3}|[0-9a-fA-F]*:[0-9a-fA-F:.]+)\s+\S+\s+\S+\s+\[[^\]]+\]\s+"([A-Z]+)\s+([^\s"]+)[^"]*"\s+(\d{3})\s+(\d+|-)',
    ).firstMatch(line);

    if (httpMatch != null) {
      final rawVhost = httpMatch.group(1);
      final ip = httpMatch.group(2)!;
      final method = httpMatch.group(3)!;
      final rawPath = httpMatch.group(4)!;
      final status = int.tryParse(httpMatch.group(5)!) ?? 200;
      final bytes = int.tryParse(httpMatch.group(6)!) ?? 512;
      final vhost = _cleanVhost(rawVhost);
      return LogTrafficEvent(
        timestamp: DateTime.now(),
        sourceIp: ip,
        method: method,
        targetPath: _normalizeTarget(rawPath),
        statusCode: status,
        bytes: bytes,
        rawLine: line,
        vhost: vhost,
      );
    }

    if (line.startsWith('{') && line.endsWith('}')) {
      try {
        final decoded = jsonDecode(line);
        if (decoded is Map<String, dynamic>) {
          final req = decoded['request'];
          final status = decoded['status'];
          if (req is Map<String, dynamic> && status is int) {
            final ip = (req['client_ip'] ?? req['remote_ip'] ?? '').toString();
            if (ip.isNotEmpty) {
              final method = (req['method'] ?? 'GET').toString().toUpperCase();
              final uri = (req['uri'] ?? '/').toString();
              final host = _cleanVhost(req['host']?.toString());
              final size = decoded['size'] is num
                  ? (decoded['size'] as num).toInt()
                  : 512;
              return LogTrafficEvent(
                timestamp: DateTime.now(),
                sourceIp: ip,
                method: method,
                targetPath: _normalizeTarget(uri),
                statusCode: status,
                bytes: size,
                rawLine: line,
                vhost: host,
              );
            }
          }
        }
      } catch (_) {}
    }

    final dovecotMatch = RegExp(r'rip=([0-9a-fA-F:.]+)').firstMatch(line);
    if (dovecotMatch != null) {
      final ip = dovecotMatch.group(1)!;
      final failed = line.contains('auth failed') || line.contains('Disconnected');
      final svc = line.contains('imap-login')
          ? 'imap-login'
          : (line.contains('pop3-login') ? 'pop3-login' : 'dovecot');
      return LogTrafficEvent(
        timestamp: DateTime.now(),
        sourceIp: ip,
        method: 'MAIL',
        targetPath: svc,
        statusCode: failed ? 401 : 200,
        bytes: 1024,
        rawLine: line,
      );
    }

    final f2bMatch = RegExp(
      r'\[([^\]]+)\]\s+(Found|Ban|Unban)\s+([0-9a-fA-F:.]+)',
    ).firstMatch(line);
    if (f2bMatch != null) {
      final jail = f2bMatch.group(1)!;
      final kind = f2bMatch.group(2)!;
      final ip = f2bMatch.group(3)!;
      final code = kind == 'Ban' ? 503 : (kind == 'Found' ? 403 : 200);
      return LogTrafficEvent(
        timestamp: DateTime.now(),
        sourceIp: ip,
        method: kind.toUpperCase(),
        targetPath: '[$jail]',
        statusCode: code,
        bytes: 1536,
        rawLine: line,
      );
    }

    final bracketIp = RegExp(r'\[(\d{1,3}(?:\.\d{1,3}){3})\]').firstMatch(line);
    if (bracketIp != null) {
      final ip = bracketIp.group(1)!;
      final isErr = line.contains('reject') ||
          line.contains('failed') ||
          line.contains('denied');
      return LogTrafficEvent(
        timestamp: DateTime.now(),
        sourceIp: ip,
        method: 'SMTP',
        targetPath: line.contains('smtpd') ? 'postfix/smtpd' : 'mail',
        statusCode: isErr ? 403 : 200,
        bytes: 768,
        rawLine: line,
      );
    }

    return null;
  }

  static String? _cleanVhost(String? raw) {
    if (raw == null) return null;
    var v = raw.trim();
    if (v.isEmpty || v == '-' || v == '_') return null;
    final colonIdx = v.lastIndexOf(':');
    if (colonIdx > 0 && RegExp(r'^\d+$').hasMatch(v.substring(colonIdx + 1))) {
      v = v.substring(0, colonIdx);
    }
    return v.isEmpty ? null : v;
  }

  static String _normalizeTarget(String rawPath) {
    final clean = rawPath.split('?').first;
    if (clean.isEmpty || clean == '/') return '/';
    final segs = clean.split('/').where((s) => s.isNotEmpty).toList();
    if (segs.isEmpty) return '/';
    if (segs.length == 1) return '/${segs[0]}';
    return '/${segs[0]}/${segs[1]}';
  }
}

class LogstalgiaInspector extends CoreModuleInspector {
  const LogstalgiaInspector();

  @override
  String get id => 'logstalgia';
  @override
  String get name => 'Tráfico Live';
  @override
  String get category => 'Tráfico en vivo';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
_parse_nginx() {
  awk '
    {
      sub(/#.*/, "")
      line = $0
      if (!in_srv && line ~ /(^|[[:space:];])server[[:space:]]*\{/) {
        in_srv = 1; depth = 0; names = ""; log_count = 0; in_sn = 0
      }
      if (in_srv) {
        tmp = line; n_open = gsub(/\{/, "{", tmp)
        tmp = line; n_close = gsub(/\}/, "}", tmp)
        depth += n_open - n_close
        if (in_sn) {
          s = line
          if (index(s, ";") > 0) { sub(/;.*/, "", s); in_sn = 0 }
          names = names " " s
        } else if (line ~ /(^|[[:space:];])server_name[[:space:]]+/) {
          s = line
          sub(/.*server_name[[:space:]]+/, "", s)
          if (index(s, ";") > 0) { sub(/;.*/, "", s) } else { in_sn = 1 }
          names = names " " s
        }
        if (line ~ /(^|[[:space:];])access_log[[:space:]]+/) {
          l = line
          sub(/.*access_log[[:space:]]+/, "", l)
          sub(/;.*/, "", l)
          gsub(/^[[:space:]]+/, "", l)
          if (l ~ /^"/) { sub(/^"/, "", l); sub(/".*/, "", l) }
          else if (l ~ /^\047/) { sub(/^\047/, "", l); sub(/\047.*/, "", l) }
          else { sub(/[[:space:]].*/, "", l) }
          if (l != "" && l != "off" && l !~ /^syslog:/ && l != "/dev/null" && l !~ /\$/) {
            logs[++log_count] = l
          }
        }
        if (depth <= 0) {
          for (i = 1; i <= log_count; i++) { print logs[i] "|" names }
          in_srv = 0; in_sn = 0
        }
      } else if (line ~ /(^|[[:space:];])access_log[[:space:]]+/) {
        l = line
        sub(/.*access_log[[:space:]]+/, "", l)
        sub(/;.*/, "", l)
        gsub(/^[[:space:]]+/, "", l)
        if (l ~ /^"/) { sub(/^"/, "", l); sub(/".*/, "", l) }
        else if (l ~ /^\047/) { sub(/^\047/, "", l); sub(/\047.*/, "", l) }
        else { sub(/[[:space:]].*/, "", l) }
        if (l != "" && l != "off" && l !~ /^syslog:/ && l != "/dev/null" && l !~ /\$/) {
          print l "|"
        }
      }
    }
  '
}

_parse_apache() {
  awk -v logdir="$1" '
    {
      sub(/#.*/, "")
      line = $0
      low = tolower(line)
      if (low ~ /<virtualhost[[:space:]]/) {
        in_vh = 1; names = ""; log_count = 0
      }
      if (in_vh) {
        if (low ~ /^[[:space:]]*(servername|serveralias)[[:space:]]+/) {
          s = line
          sub(/^[[:space:]]*[A-Za-z]+[[:space:]]+/, "", s)
          names = names " " s
        }
        if (low ~ /^[[:space:]]*customlog[[:space:]]+/) {
          l = line
          sub(/^[[:space:]]*[A-Za-z]+[[:space:]]+/, "", l)
          gsub(/^[[:space:]]+/, "", l)
          if (l ~ /^"/) { sub(/^"/, "", l); sub(/".*/, "", l) }
          else if (l ~ /^\047/) { sub(/^\047/, "", l); sub(/\047.*/, "", l) }
          else { sub(/[[:space:]].*/, "", l) }
          gsub(/\$\{APACHE_LOG_DIR\}/, logdir, l)
          if (l != "" && l !~ /^\|/ && l != "/dev/null" && l !~ /\$/) {
            logs[++log_count] = l
          }
        }
        if (low ~ /<\/virtualhost>/) {
          for (i = 1; i <= log_count; i++) { print logs[i] "|" names }
          in_vh = 0
        }
      }
    }
  '
}

if command -v nginx >/dev/null 2>&1 || [ -d /etc/nginx ]; then
  if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
    nginx -T 2>/dev/null | _parse_nginx
  else
    for f in /etc/nginx/nginx.conf /etc/nginx/sites-enabled/* /etc/nginx/conf.d/*.conf /etc/nginx/vhosts.d/*.conf; do
      [ -f "$f" ] && [ -r "$f" ] && _parse_nginx < "$f"
    done
  fi | while IFS='|' read -r p names; do
    [ -n "$p" ] || continue
    if [ -f "$p" ] && [ -r "$p" ]; then echo "VHOST|nginx|$p|$names"
    elif [ -f "/var/log/nginx/$p" ] && [ -r "/var/log/nginx/$p" ]; then echo "VHOST|nginx|/var/log/nginx/$p|$names"
    elif [ -f "/etc/nginx/$p" ] && [ -r "/etc/nginx/$p" ]; then echo "VHOST|nginx|/etc/nginx/$p|$names"
    fi
  done
fi

APACHE_DIR="/var/log/apache2"
[ -d /var/log/httpd ] && [ ! -d /var/log/apache2 ] && APACHE_DIR="/var/log/httpd"
for f in /etc/apache2/sites-enabled/*.conf /etc/httpd/conf.d/*.conf /etc/apache2/apache2.conf /etc/httpd/conf/httpd.conf; do
  [ -f "$f" ] && [ -r "$f" ] || continue
  _parse_apache "$APACHE_DIR" < "$f"
done | while IFS='|' read -r p names; do
  [ -n "$p" ] || continue
  if [ -f "$p" ] && [ -r "$p" ]; then echo "VHOST|apache|$p|$names"
  elif [ -f "$APACHE_DIR/$p" ] && [ -r "$APACHE_DIR/$p" ]; then echo "VHOST|apache|$APACHE_DIR/$p|$names"
  fi
done

if [ -f /etc/caddy/Caddyfile ] && [ -r /etc/caddy/Caddyfile ]; then
  awk '
    {
      sub(/#.*/, "")
      if ($0 ~ /output[[:space:]]+file[[:space:]]+/) {
        l = $0
        sub(/.*output[[:space:]]+file[[:space:]]+/, "", l)
        gsub(/^[[:space:]]+/, "", l)
        if (l ~ /^"/) { sub(/^"/, "", l); sub(/".*/, "", l) }
        else { sub(/[[:space:]].*/, "", l) }
        if (l != "") print l
      }
    }
  ' /etc/caddy/Caddyfile 2>/dev/null | while IFS= read -r p; do
    [ -f "$p" ] && [ -r "$p" ] && echo "VHOST|caddy|$p|"
  done
fi

for pair in \
  "nginx:/var/log/nginx/access.log" \
  "apache:/var/log/apache2/access.log" \
  "apache:/var/log/apache2/other_vhosts_access.log" \
  "apache:/var/log/httpd/access_log" \
  "mail:/var/log/mail.log" \
  "mail:/var/log/dovecot/imap.log" \
  "fail2ban:/var/log/fail2ban.log"; do
  src="${pair%%:*}"; f="${pair#*:}"
  [ -f "$f" ] && [ -r "$f" ] && echo "LOG|$src|$f"
done

for pair in \
  "nginx:/var/log/nginx" \
  "apache:/var/log/apache2" \
  "apache:/var/log/httpd" \
  "caddy:/var/log/caddy"; do
  src="${pair%%:*}"; dir="${pair#*:}"
  [ -d "$dir" ] || continue
  find -L "$dir" -maxdepth 3 -type f 2>/dev/null | sort | while IFS= read -r f; do
    [ -r "$f" ] || continue
    base=$(basename "$f")
    low=$(printf '%s' "$base" | tr 'A-Z' 'a-z')
    case "$low" in
      .*|*.gz|*.xz|*.bz2|*.zst|*.zip|*.old|*.bak|*.tmp|*.pid|*.[0-9]|*.[0-9][0-9]|*-20[0-9][0-9]*|*.20[0-9][0-9]*|*error*|*err.log*)
        continue ;;
    esac
    echo "LOG|$src|$f"
  done
done
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    final byPath = <String, _MutableLogSource>{};

    void record(String path, String source, Iterable<String> domains) {
      final cleanPath = path.trim();
      if (cleanPath.isEmpty || cleanPath.contains('*')) return;
      final existing = byPath[cleanPath];
      if (existing == null) {
        final m = _MutableLogSource(path: cleanPath, source: source);
        m.addDomains(domains);
        byPath[cleanPath] = m;
      } else {
        if (existing.source == 'system' && source != 'system') {
          existing.source = source;
        }
        existing.addDomains(domains);
      }
    }

    for (final rawLine in const LineSplitter().convert(output)) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('VHOST|')) {
        final parts = line.split('|');
        if (parts.length >= 3) {
          final src = parts[1].trim();
          final path = parts[2].trim();
          final rawNames = parts.length >= 4 ? parts.sublist(3).join(' ') : '';
          record(
            path,
            src.isEmpty ? LogSourceEntry.inferSource(path) : src,
            _extractValidDomains(rawNames),
          );
        }
      } else if (line.startsWith('LOG|')) {
        final parts = line.split('|');
        if (parts.length >= 3) {
          final src = parts[1].trim();
          final path = parts.sublist(2).join('|').trim();
          record(
            path,
            src.isEmpty ? LogSourceEntry.inferSource(path) : src,
            const [],
          );
        }
      } else if (line.startsWith('LOG:')) {
        final path = line.substring(4).trim();
        record(path, LogSourceEntry.inferSource(path), const []);
      }
    }

    if (byPath.isEmpty) {
      return ModuleInspectionResult.notDetected('logstalgia');
    }

    final entries = byPath.values
        .map(
          (m) => LogSourceEntry(
            path: m.path,
            source: m.source,
            domains: m.domains.toList(),
          ),
        )
        .toList();

    entries.sort((a, b) {
      final rankA = _sortRank(a);
      final rankB = _sortRank(b);
      if (rankA != rankB) return rankA.compareTo(rankB);
      final keyA = a.domains.isNotEmpty
          ? a.domains.first.toLowerCase()
          : a.path.toLowerCase();
      final keyB = b.domains.isNotEmpty
          ? b.domains.first.toLowerCase()
          : b.path.toLowerCase();
      return keyA.compareTo(keyB);
    });

    final logs = entries.map((e) => e.path).toList();
    final webCount = entries.where((e) => e.isWebLog).length;
    final summary = webCount > 1
        ? '${logs.length} log(s) ($webCount web) listos para streaming'
        : '${logs.length} log(s) listos para streaming';

    return ModuleInspectionResult(
      moduleId: 'logstalgia',
      detected: true,
      collectedAt: DateTime.now(),
      health: ModuleHealth.healthy,
      summary: summary,
      data: LogstalgiaData(availableLogs: logs, sources: entries),
    );
  }

  static int _sortRank(LogSourceEntry e) {
    if (e.isDefaultWebLog) return 0;
    if (e.isWebLog && e.domains.isNotEmpty) return 1;
    if (e.isWebLog) return 2;
    if (e.source == 'mail') return 3;
    if (e.source == 'fail2ban') return 4;
    return 5;
  }

  static Iterable<String> _extractValidDomains(String rawNames) {
    final result = <String>[];
    for (final token in rawNames.split(RegExp(r'\s+'))) {
      final clean = token.trim().replaceAll('"', '').replaceAll("'", '');
      if (clean.isEmpty) continue;
      if (clean == '_' ||
          clean == 'localhost' ||
          clean == 'default_server' ||
          clean.startsWith('~') ||
          clean.contains(r'$')) {
        continue;
      }
      if (!clean.contains('.')) continue;
      result.add(clean);
    }
    return result;
  }

  @override
  Object? encodeData(Object? data) =>
      data is LogstalgiaData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? LogstalgiaData.fromJson(raw) : null;
}

class _MutableLogSource {
  _MutableLogSource({
    required this.path,
    required this.source,
  });

  final String path;
  String source;
  final Set<String> domains = <String>{};

  void addDomains(Iterable<String> values) {
    for (final d in values) {
      if (d.isNotEmpty) domains.add(d);
    }
  }
}

/// Estado de seguridad y control de acceso SSH (`/etc/hosts.deny`, `/etc/hosts.allow`,
/// firewall y endurecimiento básico de `sshd_config`).
class SshAccessData {
  const SshAccessData({
    required this.hostsDenyExists,
    required this.hostsDenyRules,
    required this.hostsAllowRules,
    required this.hasSshdDenyRule,
    required this.sshdUsesLibwrap,
    required this.firewallType,
    required this.firewallActive,
    required this.firewallRulesCount,
    required this.sshPort,
    required this.passwordAuth,
    required this.permitRootLogin,
  });

  final bool hostsDenyExists;
  final List<String> hostsDenyRules;
  final List<String> hostsAllowRules;
  final bool hasSshdDenyRule;
  final bool? sshdUsesLibwrap;
  final String firewallType; // ufw | firewalld | nftables | iptables | none
  final bool firewallActive;
  final int firewallRulesCount;
  final int sshPort;
  final String passwordAuth; // yes | no | unknown
  final String permitRootLogin; // yes | prohibit-password | no | unknown

  Map<String, dynamic> toJson() => {
        'hostsDenyExists': hostsDenyExists,
        'hostsDenyRules': hostsDenyRules,
        'hostsAllowRules': hostsAllowRules,
        'hasSshdDenyRule': hasSshdDenyRule,
        if (sshdUsesLibwrap != null) 'sshdUsesLibwrap': sshdUsesLibwrap,
        'firewallType': firewallType,
        'firewallActive': firewallActive,
        'firewallRulesCount': firewallRulesCount,
        'sshPort': sshPort,
        'passwordAuth': passwordAuth,
        'permitRootLogin': permitRootLogin,
      };

  factory SshAccessData.fromJson(Map<String, dynamic> j) => SshAccessData(
        hostsDenyExists: (j['hostsDenyExists'] as bool?) ?? false,
        hostsDenyRules: (j['hostsDenyRules'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        hostsAllowRules: (j['hostsAllowRules'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        hasSshdDenyRule: (j['hasSshdDenyRule'] as bool?) ?? false,
        sshdUsesLibwrap: j['sshdUsesLibwrap'] as bool?,
        firewallType: (j['firewallType'] as String?) ?? 'none',
        firewallActive: (j['firewallActive'] as bool?) ?? false,
        firewallRulesCount: (j['firewallRulesCount'] as num?)?.toInt() ?? 0,
        sshPort: (j['sshPort'] as num?)?.toInt() ?? 22,
        passwordAuth: (j['passwordAuth'] as String?) ?? 'unknown',
        permitRootLogin: (j['permitRootLogin'] as String?) ?? 'unknown',
      );
}

class SshAccessInspector extends CoreModuleInspector {
  const SshAccessInspector();

  @override
  String get id => 'ssh_access';
  @override
  String get name => 'Seguridad y Acceso SSH';
  @override
  String get category => 'Seguridad';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
if [ -f /etc/hosts.deny ]; then echo "DENY_EXISTS=1"; else echo "DENY_EXISTS=0"; fi
echo "===DENY==="
if [ -r /etc/hosts.deny ]; then
  sed 's/#.*$//' /etc/hosts.deny | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' || true
fi
echo "===ALLOW==="
if [ -r /etc/hosts.allow ]; then
  sed 's/#.*$//' /etc/hosts.allow | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' || true
fi
echo "===LIBWRAP==="
SSHD_BIN="$(command -v sshd 2>/dev/null || echo /usr/sbin/sshd)"
if command -v ldd >/dev/null 2>&1; then
  WRAP_FOUND=0
  for BIN in "$SSHD_BIN" /usr/lib/openssh/sshd-session /usr/libexec/openssh/sshd-session; do
    if [ -x "$BIN" ] && ldd "$BIN" 2>/dev/null | grep -qi libwrap; then
      WRAP_FOUND=1
      break
    fi
  done
  if [ "$WRAP_FOUND" = "1" ]; then
    echo "yes"
  elif [ -x "$SSHD_BIN" ]; then
    echo "no"
  else
    echo "unknown"
  fi
else
  echo "unknown"
fi
echo "===FIREWALL==="
if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep -qi "Status: active"; then
  CNT="$(LC_ALL=C ufw status 2>/dev/null | grep -cE 'ALLOW|DENY|REJECT|LIMIT' || true)"
  echo "ufw|active|$CNT"
elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state 2>/dev/null | grep -qi "running"; then
  echo "firewalld|active|1"
elif command -v nft >/dev/null 2>&1 && [ "$(nft list ruleset 2>/dev/null | grep -c 'chain ' || echo 0)" -gt 0 ]; then
  CNT="$(nft list ruleset 2>/dev/null | grep -cE 'accept|drop|reject' || true)"
  echo "nftables|active|$CNT"
elif command -v iptables >/dev/null 2>&1 && [ "$(iptables -S 2>/dev/null | grep -cE '^-A ' || echo 0)" -gt 0 ]; then
  CNT="$(iptables -S 2>/dev/null | grep -cE '^-A ' || true)"
  echo "iptables|active|$CNT"
else
  echo "none|inactive|0"
fi
echo "===SSHD==="
if command -v sshd >/dev/null 2>&1 && sshd -T 2>/dev/null | grep -iE '^(port|passwordauthentication|permitrootlogin) ' ; then
  true
elif [ -r /etc/ssh/sshd_config ]; then
  grep -hiE '^[[:space:]]*(Port|PasswordAuthentication|PermitRootLogin)[[:space:]]+' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null || true
fi
echo "===END==="
''';

    final res = await ssh.runCommand(
      server,
      script,
      withSudo: server.useSudo,
      timeout: const Duration(seconds: 12),
    );
    return parseOutput(res.stdout);
  }

  static bool _ruleCoversSshd(String rule) {
    final colon = rule.indexOf(':');
    if (colon <= 0) return false;
    final daemonsPart = rule.substring(0, colon).toLowerCase();
    final targetPart = rule.substring(colon + 1).trim();
    if (targetPart.isEmpty) return false;
    final daemons = daemonsPart
        .split(RegExp(r'[\s,]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    for (final d in daemons) {
      if (d == 'all' || d == 'sshd') return true;
    }
    return false;
  }

  static ModuleInspectionResult parseOutput(String output) {
    final lines = output.split('\n').map((l) => l.trim()).toList();
    if (!lines.any((l) => l.startsWith('DENY_EXISTS='))) {
      return ModuleInspectionResult.notDetected('ssh_access');
    }

    var hostsDenyExists = false;
    final hostsDenyRules = <String>[];
    final hostsAllowRules = <String>[];
    bool? sshdUsesLibwrap;
    var firewallType = 'none';
    var firewallActive = false;
    var firewallRulesCount = 0;
    var sshPort = 22;
    var passwordAuth = 'unknown';
    var permitRootLogin = 'unknown';

    var section = '';
    for (final line in lines) {
      if (line.isEmpty) continue;
      if (line.startsWith('DENY_EXISTS=')) {
        hostsDenyExists = line.endsWith('=1');
        continue;
      }
      if (line == '===DENY===' ||
          line == '===ALLOW===' ||
          line == '===LIBWRAP===' ||
          line == '===FIREWALL===' ||
          line == '===SSHD===' ||
          line == '===END===') {
        section = line;
        continue;
      }

      switch (section) {
        case '===DENY===':
          if (!line.startsWith('#') && line.contains(':')) {
            hostsDenyRules.add(line);
          }
          break;
        case '===ALLOW===':
          if (!line.startsWith('#') && line.contains(':')) {
            hostsAllowRules.add(line);
          }
          break;
        case '===LIBWRAP===':
          if (line == 'yes') sshdUsesLibwrap = true;
          if (line == 'no') sshdUsesLibwrap = false;
          break;
        case '===FIREWALL===':
          final parts = line.split('|');
          if (parts.length >= 3) {
            firewallType = parts[0].trim();
            firewallActive = parts[1].trim() == 'active';
            firewallRulesCount = int.tryParse(parts[2].trim()) ?? 0;
          }
          break;
        case '===SSHD===':
          final m = RegExp(r'^(\S+)\s+(.+)$').firstMatch(line);
          if (m != null) {
            final key = m.group(1)!.toLowerCase();
            final val = m.group(2)!.trim().toLowerCase();
            if (key == 'port') {
              sshPort = int.tryParse(val) ?? sshPort;
            } else if (key == 'passwordauthentication') {
              passwordAuth = val;
            } else if (key == 'permitrootlogin') {
              permitRootLogin = val;
            }
          }
          break;
      }
    }

    final hasSshdDeny = hostsDenyRules.any(_ruleCoversSshd);
    final alerts = <ModuleAlert>[];

    // Solo alertar por /etc/hosts.deny cuando sshd soporta TCP Wrappers (libwrap)
    // o no se pudo determinar. En RHEL/Rocky/Alma/Fedora y Ubuntu 24.10+ sshd
    // ya no se compila con libwrap y /etc/hosts.deny no tiene efecto.
    if (sshdUsesLibwrap != false) {
      if (hostsDenyRules.isEmpty) {
        alerts.add(
          const ModuleAlert(
            key: 'hosts_deny_empty',
            message:
                'Sin reglas de bloqueo activas en /etc/hosts.deny (ej. sshd: ALL)',
          ),
        );
      } else if (!hasSshdDeny) {
        alerts.add(
          ModuleAlert(
            key: 'hosts_deny_no_sshd',
            message:
                '/etc/hosts.deny tiene ${hostsDenyRules.length} regla(s), pero ninguna protege sshd ni ALL',
          ),
        );
      }
    }

    if (!firewallActive) {
      alerts.add(
        const ModuleAlert(
          key: 'firewall_inactive',
          message:
              'No se detecta ningún firewall activo (UFW, firewalld, nftables o iptables)',
        ),
      );
    }

    if (passwordAuth == 'yes' && permitRootLogin == 'yes') {
      alerts.add(
        const ModuleAlert(
          key: 'ssh_root_password',
          message:
              'SSH permite login de root con contraseña (PermitRootLogin yes + PasswordAuthentication yes)',
        ),
      );
    }

    final health =
        alerts.isNotEmpty ? ModuleHealth.warning : ModuleHealth.healthy;

    final denySummary = sshdUsesLibwrap == false
        ? 'hosts.deny N/A (sin libwrap)'
        : (hasSshdDeny
            ? 'hosts.deny OK (${hostsDenyRules.length})'
            : (hostsDenyRules.isEmpty
                ? 'hosts.deny sin bloqueo'
                : 'hosts.deny sin sshd/ALL'));
    final fwSummary = firewallActive
        ? '${firewallType.toUpperCase()} activo'
        : 'Sin firewall';

    final data = SshAccessData(
      hostsDenyExists: hostsDenyExists,
      hostsDenyRules: hostsDenyRules,
      hostsAllowRules: hostsAllowRules,
      hasSshdDenyRule: hasSshdDeny,
      sshdUsesLibwrap: sshdUsesLibwrap,
      firewallType: firewallType,
      firewallActive: firewallActive,
      firewallRulesCount: firewallRulesCount,
      sshPort: sshPort,
      passwordAuth: passwordAuth,
      permitRootLogin: permitRootLogin,
    );

    return ModuleInspectionResult(
      moduleId: 'ssh_access',
      detected: true,
      collectedAt: DateTime.now(),
      health: health,
      summary: '$denySummary · $fwSummary · SSH :$sshPort',
      alerts: alerts,
      data: data,
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is SshAccessData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? SshAccessData.fromJson(raw) : null;
}
