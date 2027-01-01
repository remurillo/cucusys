import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../ip_access_control.dart';
import '../module_types.dart';

// =============================================================================
// 1. PUERTOS EXPUESTOS Y SUPERFICIE DE ATAQUE (`exposed_ports`)
// =============================================================================

class ExposedPortEntry {
  const ExposedPortEntry({
    required this.protocol,
    required this.bindAddress,
    required this.port,
    required this.processName,
    required this.isPublic,
    required this.risk, // 'critical' | 'warning' | 'ok'
    this.riskReason,
  });

  final String protocol; // tcp | udp
  final String bindAddress;
  final int port;
  final String processName;
  final bool isPublic;
  final String risk;
  final String? riskReason;

  Map<String, dynamic> toJson() => {
        'protocol': protocol,
        'bindAddress': bindAddress,
        'port': port,
        'processName': processName,
        'isPublic': isPublic,
        'risk': risk,
        if (riskReason != null) 'riskReason': riskReason,
      };

  factory ExposedPortEntry.fromJson(Map<String, dynamic> j) => ExposedPortEntry(
        protocol: (j['protocol'] as String?) ?? 'tcp',
        bindAddress: (j['bindAddress'] as String?) ?? '',
        port: (j['port'] as num?)?.toInt() ?? 0,
        processName: (j['processName'] as String?) ?? '',
        isPublic: (j['isPublic'] as bool?) ?? false,
        risk: (j['risk'] as String?) ?? 'ok',
        riskReason: j['riskReason'] as String?,
      );
}

class ExposedPortsData {
  const ExposedPortsData({
    required this.publicPorts,
    required this.localPorts,
    required this.criticalCount,
    required this.warningCount,
  });

  final List<ExposedPortEntry> publicPorts;
  final List<ExposedPortEntry> localPorts;
  final int criticalCount;
  final int warningCount;

  Map<String, dynamic> toJson() => {
        'publicPorts': publicPorts.map((e) => e.toJson()).toList(),
        'localPorts': localPorts.map((e) => e.toJson()).toList(),
        'criticalCount': criticalCount,
        'warningCount': warningCount,
      };

  factory ExposedPortsData.fromJson(Map<String, dynamic> j) => ExposedPortsData(
        publicPorts: (j['publicPorts'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ExposedPortEntry.fromJson)
            .toList(),
        localPorts: (j['localPorts'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ExposedPortEntry.fromJson)
            .toList(),
        criticalCount: (j['criticalCount'] as num?)?.toInt() ?? 0,
        warningCount: (j['warningCount'] as num?)?.toInt() ?? 0,
      );
}

class ExposedPortsInspector extends CoreModuleInspector {
  const ExposedPortsInspector();

  @override
  String get id => 'exposed_ports';
  @override
  String get name => 'Puertos Expuestos';
  @override
  String get category => 'Seguridad';

  static const Map<int, String> _criticalPorts = {
    23: 'Telnet sin cifrar expuesto al exterior',
    445: 'SMB/CIFS expuesto al exterior',
    2375: 'Docker Daemon API sin TLS expuesto (control root remoto)',
    2379: 'etcd sin aislamiento de red',
    6379: 'Redis expuesto al exterior',
    9200: 'Elasticsearch expuesto al exterior',
    11211: 'Memcached expuesto al exterior (riesgo amplificación DDoS)',
    27017: 'MongoDB expuesto al exterior',
  };

  static const Map<int, String> _warningPorts = {
    21: 'FTP clásico expuesto al exterior',
    873: 'Rsync daemon expuesto al exterior',
    3306: 'MySQL / MariaDB escuchando en interfaz pública',
    3389: 'RDP expuesto al exterior',
    5432: 'PostgreSQL escuchando en interfaz pública',
    5900: 'VNC expuesto al exterior',
    5901: 'VNC (:1) expuesto al exterior',
    8086: 'InfluxDB expuesto al exterior',
    8123: 'ClickHouse HTTP expuesto al exterior',
  };

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
echo "===PORTS==="
if command -v ss >/dev/null 2>&1; then
  ss -H -tulpn 2>/dev/null || ss -H -tuln 2>/dev/null || true
elif command -v netstat >/dev/null 2>&1; then
  netstat -tulpn 2>/dev/null | tail -n +3 || true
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

  static bool _isLoopbackOrPrivateAddress(String addr) {
    var a = addr.trim().toLowerCase();
    if (a.startsWith('[') && a.endsWith(']')) {
      a = a.substring(1, a.length - 1);
    }
    if (a.contains('%')) {
      final iface = a.split('%').last;
      if (iface == 'lo') return true;
      a = a.split('%').first;
    }
    if (a.startsWith('::ffff:')) {
      a = a.substring('::ffff:'.length);
    }
    if (a == '::1' || a == 'localhost') return true;
    if (a.startsWith('127.')) return true;
    // IPv6 privadas / link-local (ULA fc00::/7, fe80::/10)
    if (a.startsWith('fe80:') || a.startsWith('fc') || a.startsWith('fd')) {
      return true;
    }
    // IPv4 privadas / LAN / VPN / Docker / Tailscale (RFC1918, RFC6598, link-local)
    final v4 = a.split('.');
    if (v4.length == 4) {
      final o1 = int.tryParse(v4[0]);
      final o2 = int.tryParse(v4[1]);
      if (o1 != null && o2 != null) {
        if (o1 == 10) return true; // 10.0.0.0/8 (LAN / WireGuard)
        if (o1 == 172 && o2 >= 16 && o2 <= 31) return true; // 172.16.0.0/12 (Docker / LAN)
        if (o1 == 192 && o2 == 168) return true; // 192.168.0.0/16 (LAN)
        if (o1 == 100 && o2 >= 64 && o2 <= 127) return true; // 100.64.0.0/10 (Tailscale / CGNAT)
        if (o1 == 169 && o2 == 254) return true; // 169.254.0.0/16 (link-local)
      }
    }
    return false;
  }

  static (String addr, int? port) _splitHostPort(String localField) {
    final clean = localField.trim();
    final lastColon = clean.lastIndexOf(':');
    if (lastColon <= 0 || lastColon == clean.length - 1) {
      return (clean, null);
    }
    final hostPart = clean.substring(0, lastColon);
    final portPart = clean.substring(lastColon + 1);
    return (hostPart, int.tryParse(portPart));
  }

  static String _extractProcessName(String line) {
    final m = RegExp(r'users:\(\("([^"]+)"').firstMatch(line);
    if (m != null) return m.group(1) ?? '';
    final netstatMatch = RegExp(r'\s\d+/([^\s:]+)').firstMatch(line);
    if (netstatMatch != null) return netstatMatch.group(1) ?? '';
    return '';
  }

  static ModuleInspectionResult parseOutput(String output) {
    if (!output.contains('===PORTS===')) {
      return ModuleInspectionResult.notDetected('exposed_ports');
    }

    final lines = output.split('\n');
    var inSection = false;
    final seen = <String>{};
    final publicPorts = <ExposedPortEntry>[];
    final localPorts = <ExposedPortEntry>[];

    for (final raw in lines) {
      final line = raw.trim();
      if (line == '===PORTS===') {
        inSection = true;
        continue;
      }
      if (line == '===END===') break;
      if (!inSection || line.isEmpty) continue;

      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 5) continue;
      final protoRaw = parts[0].toLowerCase();
      if (!protoRaw.startsWith('tcp') && !protoRaw.startsWith('udp')) continue;
      final proto = protoRaw.startsWith('tcp') ? 'tcp' : 'udp';

      // Formato `ss -H -tulpn`:
      // tcp LISTEN 0 511 0.0.0.0:80 0.0.0.0:* users:(("nginx",pid=1,fd=6))
      // udp UNCONN 0 0 0.0.0.0:51820 0.0.0.0:*
      // Formato `netstat -tulpn`:
      // tcp 0 0 0.0.0.0:22 0.0.0.0:* LISTEN 123/sshd
      String localField = parts[4];
      if (parts[1] != 'LISTEN' && parts[1] != 'UNCONN') {
        // Probable netstat (cols: proto recvq sendq local foreign [state] [pid/prog])
        if (parts.length >= 4 && parts[3].contains(':')) {
          localField = parts[3];
        }
      }

      final (addr, port) = _splitHostPort(localField);
      if (port == null || port <= 0) continue;

      final isPublic = !_isLoopbackOrPrivateAddress(addr);
      final proc = _extractProcessName(line);
      final dedupeKey = '$proto|$port|${isPublic ? 'pub' : 'loc'}';
      if (!seen.add(dedupeKey)) continue;

      String risk = 'ok';
      String? reason;
      if (isPublic) {
        if (_criticalPorts.containsKey(port)) {
          risk = 'critical';
          reason = _criticalPorts[port];
        } else if (_warningPorts.containsKey(port)) {
          risk = 'warning';
          reason = _warningPorts[port];
        }
      }

      final entry = ExposedPortEntry(
        protocol: proto,
        bindAddress: addr,
        port: port,
        processName: proc,
        isPublic: isPublic,
        risk: risk,
        riskReason: reason,
      );
      if (isPublic) {
        publicPorts.add(entry);
      } else {
        localPorts.add(entry);
      }
    }

    int riskRank(String r) => r == 'critical' ? 0 : (r == 'warning' ? 1 : 2);
    publicPorts.sort((a, b) {
      final rc = riskRank(a.risk).compareTo(riskRank(b.risk));
      if (rc != 0) return rc;
      return a.port.compareTo(b.port);
    });
    localPorts.sort((a, b) => a.port.compareTo(b.port));

    final alerts = <ModuleAlert>[];
    var critCount = 0;
    var warnCount = 0;
    for (final p in publicPorts) {
      if (p.risk == 'critical') {
        critCount++;
        final procTag = p.processName.isNotEmpty ? ' (${p.processName})' : '';
        alerts.add(
          ModuleAlert(
            key: 'exposed_${p.protocol}_${p.port}',
            message:
                'Puerto crítico expuesto ${p.protocol.toUpperCase()}/${p.port}$procTag: ${p.riskReason}',
            isCritical: true,
          ),
        );
      } else if (p.risk == 'warning') {
        warnCount++;
        final procTag = p.processName.isNotEmpty ? ' (${p.processName})' : '';
        alerts.add(
          ModuleAlert(
            key: 'exposed_${p.protocol}_${p.port}',
            message:
                'Servicio sensible expuesto ${p.protocol.toUpperCase()}/${p.port}$procTag: ${p.riskReason}',
            isCritical: false,
          ),
        );
      }
    }

    final health = critCount > 0
        ? ModuleHealth.critical
        : (warnCount > 0 ? ModuleHealth.warning : ModuleHealth.healthy);

    final summary = critCount > 0
        ? '$critCount puerto(s) crítico(s) expuesto(s) · ${publicPorts.length} públicos'
        : (warnCount > 0
            ? '$warnCount servicio(s) sensible(s) expuesto(s) · ${publicPorts.length} públicos'
            : '${publicPorts.length} puerto(s) públicos · ${localPorts.length} locales');

    return ModuleInspectionResult(
      moduleId: 'exposed_ports',
      detected: true,
      collectedAt: DateTime.now(),
      health: health,
      summary: summary,
      alerts: alerts,
      data: ExposedPortsData(
        publicPorts: publicPorts,
        localPorts: localPorts,
        criticalCount: critCount,
        warningCount: warnCount,
      ),
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is ExposedPortsData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? ExposedPortsData.fromJson(raw) : null;
}

// =============================================================================
// 2. AUDITORÍA DE ACCESOS E INTRUSIONES (`auth_audit`)
// =============================================================================

class AuthFailedIpEntry {
  const AuthFailedIpEntry({
    required this.ip,
    required this.attempts,
    required this.isBanned,
    required this.jail,
  });

  final String ip;
  final int attempts;
  final bool isBanned;
  final String jail;

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'attempts': attempts,
        'isBanned': isBanned,
        'jail': jail,
      };

  factory AuthFailedIpEntry.fromJson(Map<String, dynamic> j) =>
      AuthFailedIpEntry(
        ip: (j['ip'] as String?) ?? '',
        attempts: (j['attempts'] as num?)?.toInt() ?? 0,
        isBanned: (j['isBanned'] as bool?) ?? false,
        jail: (j['jail'] as String?) ?? 'sshd',
      );
}

class NewSshLoginEntry {
  const NewSshLoginEntry({
    required this.ip,
    required this.user,
    required this.method,
    required this.timestamp,
    this.inHostsAllow = false,
    this.hostsAllowAgeDays,
  });

  final String ip;
  final String user;
  final String method; // publickey | password | wtmp | ssh
  final String timestamp;
  final bool inHostsAllow;
  final int? hostsAllowAgeDays;

  String get hostsAllowNote {
    if (!inHostsAllow) return '';
    final d = hostsAllowAgeDays;
    if (d == null) {
      return ' · en /etc/hosts.allow (antigüedad desconocida < 30 días)';
    }
    return ' · en /etc/hosts.allow pero modificado hace $d día(s) (< 30 días)';
  }

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'user': user,
        'method': method,
        'timestamp': timestamp,
        'inHostsAllow': inHostsAllow,
        if (hostsAllowAgeDays != null) 'hostsAllowAgeDays': hostsAllowAgeDays,
      };

  factory NewSshLoginEntry.fromJson(Map<String, dynamic> j) => NewSshLoginEntry(
        ip: (j['ip'] as String?) ?? '',
        user: (j['user'] as String?) ?? 'unknown',
        method: (j['method'] as String?) ?? 'ssh',
        timestamp: (j['timestamp'] as String?) ?? '',
        inHostsAllow: (j['inHostsAllow'] as bool?) ?? false,
        hostsAllowAgeDays: (j['hostsAllowAgeDays'] as num?)?.toInt(),
      );
}

class AuthAuditData {
  const AuthAuditData({
    required this.activeSessions,
    required this.recentLogins,
    required this.extraUid0Users,
    required this.emptyPasswordUsers,
    required this.sudoUsers,
    required this.macFramework, // apparmor | selinux | none
    required this.macStatus, // enforcing | complain | disabled | none
    required this.unattendedUpgradesActive,
    required this.fail2banAvailable,
    required this.fail2banSshJail,
    required this.failedIps,
    this.newSshLogins = const [],
    this.hostsAllowAgeDays,
    this.hostsAllowTrusted = false,
  });

  final List<String> activeSessions;
  final List<String> recentLogins;
  final List<String> extraUid0Users;
  final List<String> emptyPasswordUsers;
  final List<String> sudoUsers;
  final String macFramework;
  final String macStatus;
  final bool? unattendedUpgradesActive;
  final bool fail2banAvailable;
  final String fail2banSshJail;
  final List<AuthFailedIpEntry> failedIps;
  final List<NewSshLoginEntry> newSshLogins;
  final int? hostsAllowAgeDays;
  final bool hostsAllowTrusted;

  List<AuthFailedIpEntry> get unbannedAttackers =>
      failedIps.where((e) => !e.isBanned).toList();

  Map<String, dynamic> toJson() => {
        'activeSessions': activeSessions,
        'recentLogins': recentLogins,
        'extraUid0Users': extraUid0Users,
        'emptyPasswordUsers': emptyPasswordUsers,
        'sudoUsers': sudoUsers,
        'macFramework': macFramework,
        'macStatus': macStatus,
        if (unattendedUpgradesActive != null)
          'unattendedUpgradesActive': unattendedUpgradesActive,
        'fail2banAvailable': fail2banAvailable,
        'fail2banSshJail': fail2banSshJail,
        'failedIps': failedIps.map((e) => e.toJson()).toList(),
        'newSshLogins': newSshLogins.map((e) => e.toJson()).toList(),
        if (hostsAllowAgeDays != null) 'hostsAllowAgeDays': hostsAllowAgeDays,
        'hostsAllowTrusted': hostsAllowTrusted,
      };

  factory AuthAuditData.fromJson(Map<String, dynamic> j) => AuthAuditData(
        activeSessions: (j['activeSessions'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        recentLogins: (j['recentLogins'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        extraUid0Users: (j['extraUid0Users'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        emptyPasswordUsers:
            (j['emptyPasswordUsers'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
        sudoUsers: (j['sudoUsers'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        macFramework: (j['macFramework'] as String?) ?? 'none',
        macStatus: (j['macStatus'] as String?) ?? 'none',
        unattendedUpgradesActive: j['unattendedUpgradesActive'] as bool?,
        fail2banAvailable: (j['fail2banAvailable'] as bool?) ?? false,
        fail2banSshJail: (j['fail2banSshJail'] as String?) ?? 'sshd',
        failedIps: (j['failedIps'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(AuthFailedIpEntry.fromJson)
            .toList(),
        newSshLogins: (j['newSshLogins'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(NewSshLoginEntry.fromJson)
            .toList(),
        hostsAllowAgeDays: (j['hostsAllowAgeDays'] as num?)?.toInt(),
        hostsAllowTrusted: (j['hostsAllowTrusted'] as bool?) ?? false,
      );
}

class AuthAuditInspector extends CoreModuleInspector {
  const AuthAuditInspector();

  /// Días mínimos sin modificar `/etc/hosts.allow` para considerarlo lista blanca fiable.
  static const int hostsAllowTrustMinDays = 30;

  @override
  String get id => 'auth_audit';
  @override
  String get name => 'Auditoría de Accesos y Sistema';
  @override
  String get category => 'Seguridad';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
echo "===WHO==="
who 2>/dev/null | head -n 12 || true
echo "===LAST==="
last -n 8 -i -w 2>/dev/null | grep -vE '^(wtmp|reboot|$)' | head -n 8 || true
echo "===UID0==="
awk -F: '$3 == 0 && $1 != "root" {print $1}' /etc/passwd 2>/dev/null || true
echo "===EMPTYPASS==="
if [ -r /etc/shadow ]; then
  awk -F: '$2 == "" {print $1}' /etc/shadow 2>/dev/null || true
fi
echo "===SUDOERS==="
getent group sudo wheel 2>/dev/null | awk -F: '$4 != "" {print $4}' | tr ',' '\n' | sort -u || true
echo "===MAC==="
if command -v getenforce >/dev/null 2>&1; then
  echo "selinux|$(getenforce 2>/dev/null | tr 'A-Z' 'a-z')"
elif [ -f /sys/module/apparmor/parameters/enabled ] && grep -qi '^Y' /sys/module/apparmor/parameters/enabled 2>/dev/null; then
  echo "apparmor|enforcing"
elif command -v aa-enabled >/dev/null 2>&1 && aa-enabled >/dev/null 2>&1; then
  echo "apparmor|enforcing"
else
  echo "none|disabled"
fi
echo "===AUTOUPD==="
if command -v dpkg-query >/dev/null 2>&1; then
  if dpkg-query -W -f='${Status}' unattended-upgrades 2>/dev/null | grep -q '^install ok installed$' && { systemctl is-active unattended-upgrades >/dev/null 2>&1 || { [ -f /etc/apt/apt.conf.d/20auto-upgrades ] && grep -qE 'Unattended-Upgrade[[:space:]]+"1"' /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null; }; }; then
    echo "active"
  else
    echo "inactive"
  fi
elif command -v dnf >/dev/null 2>&1; then
  if systemctl is-active dnf-automatic.timer >/dev/null 2>&1 || systemctl is-enabled dnf-automatic.timer >/dev/null 2>&1; then
    echo "active"
  else
    echo "inactive"
  fi
else
  echo "unknown"
fi
echo "===F2B==="
SELF_IP="$(printf '%s' "${SSH_CLIENT:-${CUCUSYS_SSH_CLIENT:-}}" | awk '{print $1}')"
if [ -n "$SELF_IP" ]; then
  echo "SELF_SSH_IP=$SELF_IP"
  echo "IGNORE_IP=$SELF_IP"
fi
if command -v fail2ban-client >/dev/null 2>&1 && fail2ban-client ping >/dev/null 2>&1; then
  JAILS="$(fail2ban-client status 2>/dev/null | awk -F: '/Jail list:/ {gsub(/[[:space:]]/, "", $2); print $2}')"
  SSH_JAIL="$(printf '%s' "$JAILS" | tr ',' '\n' | grep -E '^sshd$' | head -n1 || true)"
  if [ -z "$SSH_JAIL" ]; then
    SSH_JAIL="$(printf '%s' "$JAILS" | tr ',' '\n' | grep -i 'ssh' | head -n1 || true)"
  fi
  if [ -z "$SSH_JAIL" ]; then
    SSH_JAIL="$(printf '%s' "$JAILS" | tr ',' '\n' | head -n1 || true)"
  fi
  echo "F2B_OK=1"
  echo "F2B_JAIL=${SSH_JAIL:-sshd}"
  if [ -n "$SSH_JAIL" ]; then
    fail2ban-client get "$SSH_JAIL" ignoreip 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | while read -r ig; do
      echo "IGNORE_IP=$ig"
    done
    fail2ban-client status "$SSH_JAIL" 2>/dev/null | sed -n 's/.*Banned IP list:[[:space:]]*//p' | tr ' \t' '\n' | grep -E '^[0-9a-fA-F:.]+$' || true
  fi
else
  echo "F2B_OK=0"
  echo "F2B_JAIL=sshd"
fi
echo "===FAILED==="
{
  if command -v journalctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    journalctl -u 'ssh*' -u 'sshd*' --since "24 hours ago" --no-pager -o cat 2>/dev/null || true
  elif [ -r /var/log/auth.log ]; then
    tail -n 2500 /var/log/auth.log 2>/dev/null || true
  elif [ -r /var/log/secure ]; then
    tail -n 2500 /var/log/secure 2>/dev/null || true
  fi
} | grep -iE 'Failed password|Invalid user|authentication failure|maximum authentication attempts|Connection closed by authenticating user|Disconnected from authenticating user' \
  | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' \
  | grep -vE '^(127\.|0\.0\.0\.0)' \
  | sort | uniq -c | sort -rn | head -n 25 || true
echo "===HOSTS_ALLOW_META==="
date +%s 2>/dev/null | sed 's/^/NOW_EPOCH=/' || true
if [ -r /etc/hosts.allow ]; then
  MT="$(stat -c %Y /etc/hosts.allow 2>/dev/null || stat -f %m /etc/hosts.allow 2>/dev/null || true)"
  if [ -n "$MT" ]; then
    echo "MTIME=$MT"
  fi
  sed 's/#.*$//' /etc/hosts.allow | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' | sed 's/^/RULE=/' || true
fi
echo "===SSH_RECENT_LOGINS==="
if command -v journalctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  journalctl -u 'ssh*' -u 'sshd*' --since "24 hours ago" --no-pager -o short-iso 2>/dev/null \
    | grep -E 'Accepted (publickey|password|keyboard-interactive|gssapi)' \
    | tail -n 120 \
    | sed 's/^/J|/' || true
elif [ -r /var/log/auth.log ]; then
  tail -n 2000 /var/log/auth.log 2>/dev/null \
    | grep -E 'Accepted (publickey|password|keyboard-interactive|gssapi)' \
    | tail -n 80 \
    | sed 's/^/L|/' || true
elif [ -r /var/log/secure ]; then
  tail -n 2000 /var/log/secure 2>/dev/null \
    | grep -E 'Accepted (publickey|password|keyboard-interactive|gssapi)' \
    | tail -n 80 \
    | sed 's/^/L|/' || true
fi
echo "===SSH_WTMP_HISTORY==="
LC_ALL=C last -i -F -n 400 2>/dev/null | grep -vE '^(wtmp|reboot|$)' | sed 's/^/W|/' || true
if [ -r /var/log/wtmp.1 ]; then
  LC_ALL=C last -i -F -f /var/log/wtmp.1 -n 400 2>/dev/null | grep -vE '^(wtmp|reboot|$)' | sed 's/^/W|/' || true
fi
if command -v journalctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  journalctl -u 'ssh*' -u 'sshd*' --since "30 days ago" --until "24 hours ago" --no-pager -o cat 2>/dev/null \
    | grep -E 'Accepted (publickey|password|keyboard-interactive|gssapi)' \
    | grep -oE 'from ([0-9]{1,3}\.){3}[0-9]{1,3}|from [0-9a-fA-F:]+:[0-9a-fA-F:]+' \
    | awk '{print "OLD_IP="$2}' | sort -u || true
fi
if [ -r /var/log/auth.log.1 ]; then
  grep -E 'Accepted (publickey|password|keyboard-interactive|gssapi)' /var/log/auth.log.1 2>/dev/null \
    | grep -oE 'from ([0-9]{1,3}\.){3}[0-9]{1,3}|from [0-9a-fA-F:]+:[0-9a-fA-F:]+' \
    | awk '{print "OLD_IP="$2}' | sort -u || true
elif [ -r /var/log/secure.1 ]; then
  grep -E 'Accepted (publickey|password|keyboard-interactive|gssapi)' /var/log/secure.1 2>/dev/null \
    | grep -oE 'from ([0-9]{1,3}\.){3}[0-9]{1,3}|from [0-9a-fA-F:]+:[0-9a-fA-F:]+' \
    | awk '{print "OLD_IP="$2}' | sort -u || true
fi
echo "===END==="
''';

    final res = await ssh.runCommand(
      server,
      script,
      withSudo: server.useSudo,
      timeout: const Duration(seconds: 15),
    );
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    if (!output.contains('===WHO===')) {
      return ModuleInspectionResult.notDetected('auth_audit');
    }

    final activeSessions = <String>[];
    final recentLogins = <String>[];
    final extraUid0Users = <String>[];
    final emptyPasswordUsers = <String>[];
    final sudoUsers = <String>[];
    var macFramework = 'none';
    var macStatus = 'disabled';
    bool? unattendedActive;
    var f2bOk = false;
    var f2bJail = 'sshd';
    final bannedIps = <String>{};
    final ignoredIps = <String>{};
    final failedCounts = <String, int>{};
    String? selfSshIp;
    int? nowEpoch;
    int? hostsAllowMtime;
    final hostsAllowRules = <String>[];
    final recentSuccessByIp = <String, ({String user, String method, String timestamp})>{};
    final historicalLoginIps = <String>{};
    final wtmpLines = <String>[];

    var section = '';
    for (final raw in output.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line == '===WHO===' ||
          line == '===LAST===' ||
          line == '===UID0===' ||
          line == '===EMPTYPASS===' ||
          line == '===SUDOERS===' ||
          line == '===MAC===' ||
          line == '===AUTOUPD===' ||
          line == '===F2B===' ||
          line == '===FAILED===' ||
          line == '===HOSTS_ALLOW_META===' ||
          line == '===SSH_RECENT_LOGINS===' ||
          line == '===SSH_WTMP_HISTORY===' ||
          line == '===END===') {
        section = line;
        continue;
      }

      switch (section) {
        case '===WHO===':
          activeSessions.add(line);
          break;
        case '===LAST===':
          recentLogins.add(line);
          break;
        case '===UID0===':
          if (line != 'root') extraUid0Users.add(line);
          break;
        case '===EMPTYPASS===':
          emptyPasswordUsers.add(line);
          break;
        case '===SUDOERS===':
          sudoUsers.add(line);
          break;
        case '===MAC===':
          final parts = line.split('|');
          if (parts.length >= 2) {
            macFramework = parts[0].trim();
            macStatus = parts[1].trim();
          }
          break;
        case '===AUTOUPD===':
          if (line == 'active') unattendedActive = true;
          if (line == 'inactive') unattendedActive = false;
          break;
        case '===F2B===':
          if (line.startsWith('F2B_OK=')) {
            f2bOk = line.endsWith('=1');
          } else if (line.startsWith('F2B_JAIL=')) {
            final j = line.substring('F2B_JAIL='.length).trim();
            if (j.isNotEmpty) f2bJail = j;
          } else if (line.startsWith('SELF_SSH_IP=')) {
            final s = line.substring('SELF_SSH_IP='.length).trim();
            if (s.isNotEmpty) selfSshIp = IpCidrRule.normalizeIpString(s);
          } else if (line.startsWith('IGNORE_IP=')) {
            final ig = line.substring('IGNORE_IP='.length).trim();
            if (ig.isNotEmpty) ignoredIps.add(ig);
          } else {
            bannedIps.add(line);
          }
          break;
        case '===FAILED===':
          final m = RegExp(r'^(\d+)\s+([0-9a-fA-F:.]+)$').firstMatch(line);
          if (m != null) {
            final count = int.tryParse(m.group(1)!) ?? 0;
            final ip = m.group(2)!;
            if (count >= 2) {
              failedCounts[ip] = (failedCounts[ip] ?? 0) + count;
            }
          }
          break;
        case '===HOSTS_ALLOW_META===':
          if (line.startsWith('NOW_EPOCH=')) {
            nowEpoch = int.tryParse(line.substring('NOW_EPOCH='.length).trim());
          } else if (line.startsWith('MTIME=')) {
            hostsAllowMtime = int.tryParse(line.substring('MTIME='.length).trim());
          } else if (line.startsWith('RULE=')) {
            final rule = line.substring('RULE='.length).trim();
            if (rule.isNotEmpty) hostsAllowRules.add(rule);
          }
          break;
        case '===SSH_RECENT_LOGINS===':
          if (line.startsWith('J|')) {
            final content = line.substring(2);
            final m = RegExp(
              r'^(\S+)\s+.*Accepted\s+(\S+)\s+for\s+(\S+)\s+from\s+([0-9a-fA-F:.]+)',
            ).firstMatch(content);
            if (m != null) {
              final ts = _shortIsoTimestamp(m.group(1)!);
              final method = m.group(2)!;
              final user = m.group(3)!;
              final ip = IpCidrRule.normalizeIpString(m.group(4)!);
              recentSuccessByIp[ip] = (user: user, method: method, timestamp: ts);
            }
          } else if (line.startsWith('L|')) {
            final content = line.substring(2);
            final m = RegExp(
              r'Accepted\s+(\S+)\s+for\s+(\S+)\s+from\s+([0-9a-fA-F:.]+)',
            ).firstMatch(content);
            if (m != null) {
              final method = m.group(1)!;
              final user = m.group(2)!;
              final ip = IpCidrRule.normalizeIpString(m.group(3)!);
              final tsPrefix = content.length >= 15
                  ? content.substring(0, 15).trim()
                  : '';
              recentSuccessByIp[ip] = (
                user: user,
                method: method,
                timestamp: tsPrefix,
              );
            }
          }
          break;
        case '===SSH_WTMP_HISTORY===':
          if (line.startsWith('OLD_IP=')) {
            final ip = line.substring('OLD_IP='.length).trim();
            if (ip.isNotEmpty) {
              historicalLoginIps.add(IpCidrRule.normalizeIpString(ip));
            }
          } else if (line.startsWith('W|')) {
            wtmpLines.add(line.substring(2));
          }
          break;
      }
    }

    final effectiveNowEpoch =
        nowEpoch ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final nowDt =
        DateTime.fromMillisecondsSinceEpoch(effectiveNowEpoch * 1000, isUtc: true);

    // Procesar historial wtmp (`last -i -F`): separa logins antiguos (>24h) vs recientes (<=24h).
    final wtmpRe = RegExp(
      r'^(\S+)\s+\S+\s+([0-9a-fA-F:.]+)\s+(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)\s+([A-Z][a-z]{2})\s+(\d{1,2})\s+(\d{2}):(\d{2}):(\d{2})\s+(\d{4})',
    );
    for (final wline in wtmpLines) {
      final m = wtmpRe.firstMatch(wline);
      if (m == null) continue;
      final user = m.group(1)!;
      final ip = IpCidrRule.normalizeIpString(m.group(2)!);
      final month = _monthIndex(m.group(3)!);
      final day = int.tryParse(m.group(4)!);
      final hh = int.tryParse(m.group(5)!);
      final mm = int.tryParse(m.group(6)!);
      final ss = int.tryParse(m.group(7)!);
      final year = int.tryParse(m.group(8)!);
      if (month == null ||
          day == null ||
          hh == null ||
          mm == null ||
          ss == null ||
          year == null) {
        continue;
      }
      final dt = DateTime.utc(year, month, day, hh, mm, ss);
      final ageHours = nowDt.difference(dt).inHours;
      if (ageHours >= 24) {
        historicalLoginIps.add(ip);
      } else if (!recentSuccessByIp.containsKey(ip)) {
        final ts =
            '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')} '
            '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
        recentSuccessByIp[ip] = (user: user, method: 'wtmp', timestamp: ts);
      }
    }

    // Regla `/etc/hosts.allow`: solo exime si el fichero lleva >= 30 días sin modificarse.
    final int? hostsAllowAgeDays =
        (hostsAllowMtime != null && effectiveNowEpoch >= hostsAllowMtime)
            ? (effectiveNowEpoch - hostsAllowMtime) ~/ 86400
            : null;
    final hostsAllowTrusted = hostsAllowAgeDays != null &&
        hostsAllowAgeDays >= hostsAllowTrustMinDays;

    final newSshLogins = <NewSshLoginEntry>[];
    for (final entry in recentSuccessByIp.entries) {
      final ip = entry.key;
      if (ip.isEmpty ||
          ip == '127.0.0.1' ||
          ip == '::1' ||
          ip == '0.0.0.0' ||
          ip.startsWith('127.') ||
          (selfSshIp != null && ip == selfSshIp)) {
        continue;
      }
      if (historicalLoginIps.contains(ip)) continue;

      final inHostsAllow = _ipMatchesHostsAllow(ip, hostsAllowRules);
      if (inHostsAllow && hostsAllowTrusted) {
        continue;
      }

      newSshLogins.add(
        NewSshLoginEntry(
          ip: ip,
          user: entry.value.user,
          method: entry.value.method,
          timestamp: entry.value.timestamp,
          inHostsAllow: inHostsAllow,
          hostsAllowAgeDays: hostsAllowAgeDays,
        ),
      );
    }

    final failedIps = failedCounts.entries
        .where((e) => !ignoredIps.contains(e.key))
        .map(
          (e) => AuthFailedIpEntry(
            ip: e.key,
            attempts: e.value,
            isBanned: bannedIps.contains(e.key),
            jail: f2bJail,
          ),
        )
        .toList()
      ..sort((a, b) {
        if (a.isBanned != b.isBanned) return a.isBanned ? 1 : -1;
        return b.attempts.compareTo(a.attempts);
      });

    final unbanned = failedIps.where((e) => !e.isBanned).toList();
    final totalUnbannedAttempts =
        unbanned.fold<int>(0, (acc, e) => acc + e.attempts);

    final alerts = <ModuleAlert>[];
    for (final u in extraUid0Users) {
      alerts.add(
        ModuleAlert(
          key: 'uid0:$u',
          message: 'Usuario adicional con UID 0 (privilegios root): $u',
          isCritical: true,
        ),
      );
    }
    for (final u in emptyPasswordUsers) {
      alerts.add(
        ModuleAlert(
          key: 'empty_pass:$u',
          message: 'Cuenta sin contraseña en /etc/shadow: $u',
          isCritical: true,
        ),
      );
    }
    for (final login in newSshLogins) {
      final tsPart = login.timestamp.isNotEmpty ? ', ${login.timestamp}' : '';
      alerts.add(
        ModuleAlert(
          key: 'new_ssh_login_ip:${login.ip}',
          message:
              'Acceso SSH desde IP nueva ${login.ip} (usuario ${login.user}, ${login.method}$tsPart${login.hostsAllowNote}) — sin logins previos',
          isCritical: true,
        ),
      );
    }
    // Solo alertar por IPs atacando SSH aquí cuando Fail2Ban NO está activo.
    // Si Fail2Ban está instalado, el módulo `fail2ban` es la única fuente de
    // alertas y bloqueos de intrusión para evitar duplicados.
    if (!f2bOk &&
        unbanned.isNotEmpty &&
        (totalUnbannedAttempts >= 5 || unbanned.length >= 2)) {
      alerts.add(
        ModuleAlert(
          key: 'unbanned_ssh_attackers',
          message:
              '${unbanned.length} IP(s) atacando SSH sin Fail2Ban ($totalUnbannedAttempts intentos en 24h)',
          isCritical: false,
        ),
      );
    }

    final hasCrit = alerts.any((a) => a.isCritical);
    final health = hasCrit
        ? ModuleHealth.critical
        : (alerts.isNotEmpty ? ModuleHealth.warning : ModuleHealth.healthy);

    final summaryParts = <String>[
      if (newSshLogins.isNotEmpty)
        '${newSshLogins.length} acceso(s) SSH desde IP nueva',
      '${activeSessions.length} sesión(es) activa(s)',
      if (f2bOk)
        'Fail2Ban activo'
      else if (unbanned.isNotEmpty)
        '${unbanned.length} IP(s) SSH sin Fail2Ban'
      else
        'Sin picos SSH',
      if (macFramework != 'none') '$macFramework: $macStatus',
    ];

    return ModuleInspectionResult(
      moduleId: 'auth_audit',
      detected: true,
      collectedAt: DateTime.now(),
      health: health,
      summary: summaryParts.join(' · '),
      alerts: alerts,
      data: AuthAuditData(
        activeSessions: activeSessions,
        recentLogins: recentLogins,
        extraUid0Users: extraUid0Users,
        emptyPasswordUsers: emptyPasswordUsers,
        sudoUsers: sudoUsers,
        macFramework: macFramework,
        macStatus: macStatus,
        unattendedUpgradesActive: unattendedActive,
        fail2banAvailable: f2bOk,
        fail2banSshJail: f2bJail,
        failedIps: failedIps,
        newSshLogins: newSshLogins,
        hostsAllowAgeDays: hostsAllowAgeDays,
        hostsAllowTrusted: hostsAllowTrusted,
      ),
    );
  }

  static int? _monthIndex(String mon) {
    switch (mon) {
      case 'Jan':
        return 1;
      case 'Feb':
        return 2;
      case 'Mar':
        return 3;
      case 'Apr':
        return 4;
      case 'May':
        return 5;
      case 'Jun':
        return 6;
      case 'Jul':
        return 7;
      case 'Aug':
        return 8;
      case 'Sep':
        return 9;
      case 'Oct':
        return 10;
      case 'Nov':
        return 11;
      case 'Dec':
        return 12;
      default:
        return null;
    }
  }

  static String _shortIsoTimestamp(String raw) {
    // Ej.: 2026-12-30T10:37:09+01:00 -> 2026-12-30 10:37
    final m = RegExp(r'^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})').firstMatch(raw);
    if (m != null) return '${m.group(1)} ${m.group(2)}';
    return raw;
  }

  /// Comprueba si [ip] coincide con alguna regla específica de `sshd:` o `ALL:`
  /// en `/etc/hosts.allow` (IP exacta, CIDR, máscara `ip/255.255.255.0` o prefijo
  /// TCP Wrappers `192.168.1.`). Ignora comodines genéricos (`ALL`, `LOCAL`).
  static bool _ipMatchesHostsAllow(String ip, List<String> rules) {
    final normalized = IpCidrRule.normalizeIpString(ip);
    for (final rawRule in rules) {
      final colonIdx = rawRule.indexOf(':');
      if (colonIdx <= 0) continue;
      final daemonPart = rawRule.substring(0, colonIdx).toLowerCase();
      final daemons = daemonPart
          .split(RegExp(r'[\s,]+'))
          .where((e) => e.isNotEmpty)
          .toList();
      final appliesToSsh = daemons.any((d) => d == 'sshd' || d == 'all');
      if (!appliesToSsh) continue;

      final clientPart = rawRule.substring(colonIdx + 1).trim();
      final tokens = clientPart
          .split(RegExp(r'[\s,]+'))
          .where((e) => e.isNotEmpty)
          .toList();
      for (final rawTok in tokens) {
        final upper = rawTok.toUpperCase();
        if (upper == 'EXCEPT') break;
        if (upper == 'ALL' ||
            upper == 'LOCAL' ||
            upper == 'KNOWN' ||
            upper == 'UNKNOWN' ||
            upper == 'PARANOID') {
          continue;
        }
        var tok = rawTok.trim();
        if (tok.startsWith('[') && tok.endsWith(']')) {
          tok = tok.substring(1, tok.length - 1);
        }
        // Prefijo TCP Wrappers IPv4 (ej. `192.168.1.` o `10.`)
        if (tok.endsWith('.') && RegExp(r'^(\d{1,3}\.){1,3}$').hasMatch(tok)) {
          if (normalized.startsWith(tok)) return true;
          continue;
        }
        // Máscara decimal `192.168.1.0/255.255.255.0` -> convertir a CIDR
        final maskMatch = RegExp(
          r'^((?:\d{1,3}\.){3}\d{1,3})/((?:\d{1,3}\.){3}\d{1,3})$',
        ).firstMatch(tok);
        if (maskMatch != null) {
          final prefix = _dottedMaskToPrefix(maskMatch.group(2)!);
          if (prefix != null) {
            final rule = IpCidrRule.tryParse('${maskMatch.group(1)}/$prefix');
            if (rule != null && rule.matchesIp(normalized)) return true;
          }
          continue;
        }
        final rule = IpCidrRule.tryParse(tok);
        if (rule != null && rule.matchesIp(normalized)) return true;
      }
    }
    return false;
  }

  static int? _dottedMaskToPrefix(String mask) {
    final parts = mask.split('.');
    if (parts.length != 4) return null;
    int bits = 0;
    bool seenZero = false;
    for (final p in parts) {
      final v = int.tryParse(p);
      if (v == null || v < 0 || v > 255) return null;
      for (int b = 7; b >= 0; b--) {
        final isOne = ((v >> b) & 1) == 1;
        if (isOne) {
          if (seenZero) return null;
          bits++;
        } else {
          seenZero = true;
        }
      }
    }
    return bits;
  }

  @override
  Object? encodeData(Object? data) =>
      data is AuthAuditData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? AuthAuditData.fromJson(raw) : null;
}

/// Generador del script idempotente de instalación y configuración automática de
/// Fail2Ban para servidores Linux (Debian/Ubuntu y RHEL/Rocky/Alma/Fedora).
class Fail2BanInstallerScript {
  const Fail2BanInstallerScript._();

  static String sanitizeExtraIgnoreIps(String raw) {
    final tokens = raw
        .split(RegExp(r'[\s,;]+'))
        .map((e) => e.trim())
        .where((e) =>
            e.isNotEmpty && RegExp(r'^[0-9a-fA-F:./]+$').hasMatch(e))
        .toList();
    return tokens.join(' ');
  }

  /// Valida un nombre de jail de Fail2Ban (solo letras, números, `-` y `_`).
  static bool isValidJailName(String jail) =>
      RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(jail.trim());

  /// Valida una dirección IPv4/IPv6 o subred CIDR.
  static bool isValidIpOrCidr(String raw) =>
      IpCidrRule.tryParse(raw.trim()) != null;

  /// Valida una duración de Fail2Ban: segundos (`600`), `-1` (permanente) o con
  /// unidad (`10m`, `2h`, `7d`, `1w`).
  static bool isValidDuration(String raw) =>
      RegExp(r'^(-1|[1-9][0-9]{0,7}[smhdw]?)$').hasMatch(raw.trim());

  /// Convierte segundos enteros devueltos por `fail2ban-client get` en una
  /// duración legible (`600` -> `10m`, `7200` -> `2h`, `86400` -> `1d`).
  static String formatDurationCompact(String raw) {
    final trimmed = raw.trim();
    if (trimmed == '-1') return '-1';
    final secs = int.tryParse(trimmed);
    if (secs == null || secs <= 0) return trimmed;
    if (secs % 86400 == 0) return '${secs ~/ 86400}d';
    if (secs % 3600 == 0) return '${secs ~/ 3600}h';
    if (secs % 60 == 0) return '${secs ~/ 60}m';
    return '${secs}s';
  }

  /// Script de lectura de parámetros activos de una jail (`maxretry`, `findtime`,
  /// `bantime`, `ignoreip`).
  static String buildReadJailConfigScript(String jail) {
    final cleanJail = jail.trim();
    if (!isValidJailName(cleanJail)) {
      throw ArgumentError('Nombre de jail inválido: $jail');
    }
    final qJail = shellQuote(cleanJail);
    return '''
JAIL=$qJail
echo "JAIL=\$JAIL"
echo "MAXRETRY=\$(fail2ban-client get "\$JAIL" maxretry 2>/dev/null | tr -d '[:space:]' || true)"
echo "FINDTIME=\$(fail2ban-client get "\$JAIL" findtime 2>/dev/null | tr -d '[:space:]' || true)"
echo "BANTIME=\$(fail2ban-client get "\$JAIL" bantime 2>/dev/null | tr -d '[:space:]' || true)"
IGN=\$(fail2ban-client get "\$JAIL" ignoreip 2>/dev/null | grep -oE '([0-9]{1,3}\\.){3}[0-9]{1,3}(/[0-9]+)?|::1' | tr '\\n' ' ' | sed 's/[[:space:]]*\$//' || true)
echo "IGNOREIP=\$IGN"
''';
  }

  static Map<String, dynamic> parseReadJailConfig(
    String stdout, {
    required String fallbackJail,
  }) {
    String jail = fallbackJail;
    int maxretry = 5;
    String findtime = '10m';
    String bantime = '2h';
    String ignoreip = '';
    for (final raw in stdout.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('JAIL=')) {
        final v = line.substring(5).trim();
        if (v.isNotEmpty) jail = v;
      } else if (line.startsWith('MAXRETRY=')) {
        final v = int.tryParse(line.substring(9).trim());
        if (v != null && v > 0) maxretry = v;
      } else if (line.startsWith('FINDTIME=')) {
        final v = line.substring(9).trim();
        if (v.isNotEmpty) findtime = formatDurationCompact(v);
      } else if (line.startsWith('BANTIME=')) {
        final v = line.substring(8).trim();
        if (v.isNotEmpty) bantime = formatDurationCompact(v);
      } else if (line.startsWith('IGNOREIP=')) {
        ignoreip = line.substring(9).trim();
      }
    }
    return {
      'jail': jail,
      'maxretry': maxretry,
      'findtime': findtime,
      'bantime': bantime,
      'ignoreip': ignoreip,
    };
  }

  /// Script seguro e idempotente para actualizar `maxretry`, `findtime`, `bantime`
  /// (y opcionalmente `ignoreip`, conservando siempre loopback y `$SSH_CLIENT`)
  /// en `/etc/fail2ban/jail.local` con copia de seguridad, validación `fail2ban-client -t`
  /// (con rollback automático si falla) y recarga en caliente.
  static String buildUpdateJailConfigScript({
    required String jail,
    required int maxretry,
    required String findtime,
    required String bantime,
    String? ignoreip,
  }) {
    final cleanJail = jail.trim();
    final cleanFind = findtime.trim();
    final cleanBan = bantime.trim();
    if (!isValidJailName(cleanJail)) {
      throw ArgumentError('Nombre de jail inválido: $jail');
    }
    if (maxretry < 1 || maxretry > 100) {
      throw ArgumentError('maxretry debe estar entre 1 y 100');
    }
    if (!isValidDuration(cleanFind)) {
      throw ArgumentError(
        'findtime inválido: usa p. ej. 10m, 1h, 24h o segundos',
      );
    }
    if (!isValidDuration(cleanBan)) {
      throw ArgumentError(
        'bantime inválido: usa p. ej. 1h, 24h, 7d, -1 o segundos',
      );
    }
    final cleanIgnore =
        ignoreip != null ? sanitizeExtraIgnoreIps(ignoreip) : null;

    return '''
set -eu
JAIL=${shellQuote(cleanJail)}
MAXRETRY=${shellQuote('$maxretry')}
FINDTIME=${shellQuote(cleanFind)}
BANTIME=${shellQuote(cleanBan)}
SELF_IP="\$(printf '%s' "\${SSH_CLIENT:-\${CUCUSYS_SSH_CLIENT:-}}" | awk '{print \$1}')"
IGNORE_INPUT=${shellQuote(cleanIgnore ?? '')}
HAS_IGNORE=${cleanIgnore != null ? '1' : '0'}

CONF="/etc/fail2ban/jail.local"
BAK=""
if [ -f "\$CONF" ]; then
  BAK="/etc/fail2ban/jail.local.bak.\$(date +%Y%m%d%H%M%S)"
  cp -a "\$CONF" "\$BAK"
fi

python3 - "\$CONF" "\$JAIL" "\$MAXRETRY" "\$FINDTIME" "\$BANTIME" "\$HAS_IGNORE" "\$IGNORE_INPUT" "\$SELF_IP" << 'PY'
import os, re, sys

conf_path, jail, maxretry, findtime, bantime, has_ignore, ignore_raw, self_ip = sys.argv[1:9]
lines = []
if os.path.exists(conf_path):
    with open(conf_path, 'r', encoding='utf-8') as f:
        lines = f.read().splitlines()

updates = {
    'maxretry': maxretry,
    'findtime': findtime,
    'bantime': bantime,
}
if has_ignore == '1':
    tokens = []
    for base in ['127.0.0.1/8', '::1', self_ip] + ignore_raw.split():
        if base and base not in tokens:
            tokens.append(base)
    updates['ignoreip'] = ' '.join(tokens)

sec_re = re.compile(r'^\\s*\\[([^\\]]+)\\]\\s*\$')
kv_re = re.compile(r'^\\s*([a-zA-Z0-9_.-]+)\\s*=')

start_idx = None
end_idx = len(lines)
for i, ln in enumerate(lines):
    m = sec_re.match(ln)
    if m:
        name = m.group(1).strip()
        if start_idx is not None:
            end_idx = i
            break
        if name == jail:
            start_idx = i

if start_idx is None:
    if lines and lines[-1].strip() != '':
        lines.append('')
    lines.append(f'[{jail}]')
    lines.append('enabled = true')
    for k, v in updates.items():
        lines.append(f'{k} = {v}')
else:
    section_lines = lines[start_idx + 1:end_idx]
    seen = set()
    new_sec = []
    for ln in section_lines:
        m = kv_re.match(ln)
        if m and m.group(1).lower() in updates:
            k = m.group(1).lower()
            if k not in seen:
                new_sec.append(f'{k} = {updates[k]}')
                seen.add(k)
        else:
            new_sec.append(ln)
    insert_pos = len(new_sec)
    while insert_pos > 0 and new_sec[insert_pos - 1].strip() == '':
        insert_pos -= 1
    missing = [f'{k} = {v}' for k, v in updates.items() if k not in seen]
    new_sec = new_sec[:insert_pos] + missing + new_sec[insert_pos:]
    lines = lines[:start_idx + 1] + new_sec + lines[end_idx:]

with open(conf_path, 'w', encoding='utf-8') as f:
    f.write('\\n'.join(lines) + '\\n')
PY

if ! fail2ban-client -t >/dev/null 2>&1; then
  echo "ERROR: Configuración inválida en jail.local; restaurando copia de seguridad..." >&2
  if [ -n "\$BAK" ] && [ -f "\$BAK" ]; then
    cp -a "\$BAK" "\$CONF"
  fi
  fail2ban-client -t >&2 || true
  exit 1
fi

fail2ban-client reload "\$JAIL" 2>/dev/null || fail2ban-client reload
echo "OK: Jail [\$JAIL] actualizada:"
echo "  maxretry = \$(fail2ban-client get "\$JAIL" maxretry 2>/dev/null || echo "\$MAXRETRY")"
echo "  findtime = \$(fail2ban-client get "\$JAIL" findtime 2>/dev/null || echo "\$FINDTIME")"
echo "  bantime  = \$(fail2ban-client get "\$JAIL" bantime 2>/dev/null || echo "\$BANTIME")"
''';
  }

  /// Genera un comando seguro para banear una IP en Fail2Ban rechazando
  /// loopback, la IP de la sesión SSH actual (`SSH_CLIENT`) o cualquier IP
  /// presente en `ignoreip` de la jail (evita autobloqueos incluso con `banip`).
  static String buildSafeBanCommand(String jail, String ip) {
    final qJail = shellQuote(jail);
    final qIp = shellQuote(ip);
    return '''
TARGET_IP=$qIp
TARGET_JAIL=$qJail
SELF_IP="\$(printf '%s' "\${SSH_CLIENT:-\${CUCUSYS_SSH_CLIENT:-}}" | awk '{print \$1}')"
if [ "\$TARGET_IP" = "127.0.0.1" ] || [ "\$TARGET_IP" = "::1" ] || { [ -n "\$SELF_IP" ] && [ "\$TARGET_IP" = "\$SELF_IP" ]; }; then
  echo "Bloqueo cancelado: \$TARGET_IP corresponde a la sesión SSH actual o loopback." >&2
  exit 2
fi
if fail2ban-client get "\$TARGET_JAIL" ignoreip 2>/dev/null | grep -oE '([0-9]{1,3}\\.){3}[0-9]{1,3}(/[0-9]+)?' | grep -Fxq "\$TARGET_IP"; then
  echo "Bloqueo cancelado: \$TARGET_IP figura en ignoreip de Fail2Ban (\$TARGET_JAIL)." >&2
  exit 2
fi
fail2ban-client set "\$TARGET_JAIL" banip "\$TARGET_IP"
''';
  }

  /// Genera un script seguro para banear múltiples IPs saltando las protegidas.
  static String buildSafeBanManyScript(List<(String jail, String ip)> targets) {
    final lines = <String>[
      r'''SELF_IP="$(printf '%s' "${SSH_CLIENT:-${CUCUSYS_SSH_CLIENT:-}}" | awk '{print $1}')"''',
    ];
    for (final t in targets) {
      final qJail = shellQuote(t.$1);
      final qIp = shellQuote(t.$2);
      lines.add(
        'TARGET_JAIL=$qJail; TARGET_IP=$qIp; '
        'if [ "\$TARGET_IP" = "127.0.0.1" ] || [ "\$TARGET_IP" = "::1" ] || { [ -n "\$SELF_IP" ] && [ "\$TARGET_IP" = "\$SELF_IP" ]; } || fail2ban-client get "\$TARGET_JAIL" ignoreip 2>/dev/null | grep -oE \'([0-9]{1,3}\\.){3}[0-9]{1,3}(/[0-9]+)?\' | grep -Fxq "\$TARGET_IP"; then '
        'echo "SKIP:\$TARGET_IP"; '
        'else '
        'fail2ban-client set "\$TARGET_JAIL" banip "\$TARGET_IP" >/dev/null 2>&1 && echo "OK:\$TARGET_IP" || echo "ERR:\$TARGET_IP"; '
        'fi',
      );
    }
    return lines.join('\n');
  }

  static String buildInstallScript({String extraIgnoreIps = ''}) {
    final cleanExtra = sanitizeExtraIgnoreIps(extraIgnoreIps);
    return '''
set -eu
export DEBIAN_FRONTEND=noninteractive

echo "[1/4] Instalando Fail2Ban..."
if command -v apt-get >/dev/null 2>&1; then
  apt-get update -qq
  apt-get install -y -qq fail2ban python3-systemd || apt-get install -y -qq fail2ban
elif command -v dnf >/dev/null 2>&1; then
  dnf install -y -q epel-release >/dev/null 2>&1 || true
  dnf install -y -q fail2ban fail2ban-systemd || dnf install -y -q fail2ban
elif command -v yum >/dev/null 2>&1; then
  yum install -y -q epel-release >/dev/null 2>&1 || true
  yum install -y -q fail2ban
else
  echo "ERROR: Gestor de paquetes no soportado (requiere apt-get, dnf o yum)." >&2
  exit 1
fi

echo "[2/4] Detectando servicios, firewall y lista blanca anti auto-bloqueo..."
SELF_IP="\$(printf '%s' "\${SSH_CLIENT:-\${CUCUSYS_SSH_CLIENT:-}}" | awk '{print \$1}')"
IGNORE_IPS="127.0.0.1/8 ::1"
if [ -n "\$SELF_IP" ]; then
  IGNORE_IPS="\$IGNORE_IPS \$SELF_IP"
fi
EXTRA_IPS="$cleanExtra"
if [ -n "\$EXTRA_IPS" ]; then
  IGNORE_IPS="\$IGNORE_IPS \$EXTRA_IPS"
fi

if command -v nft >/dev/null 2>&1 && [ -f /etc/fail2ban/action.d/nftables-multiport.conf ]; then
  BANACTION="nftables-multiport"
  BANACTION_ALL="nftables-allports"
else
  BANACTION="iptables-multiport"
  BANACTION_ALL="iptables-allports"
fi

SSH_PORT="22"
if command -v sshd >/dev/null 2>&1; then
  P="\$(sshd -T 2>/dev/null | awk '/^port / {print \$2; exit}' || true)"
  case "\$P" in ''|*[!0-9]*) ;; *) SSH_PORT="\$P" ;; esac
fi

SSH_BACKEND="auto"
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ] && python3 -c 'import systemd.journal' >/dev/null 2>&1; then
  SSH_BACKEND="systemd"
fi

if [ -f /etc/fail2ban/jail.local ]; then
  BAK="/etc/fail2ban/jail.local.bak.\$(date +%Y%m%d%H%M%S)"
  cp /etc/fail2ban/jail.local "\$BAK"
  echo "Respaldo de configuración previa guardado en \$BAK"
fi

touch /var/log/fail2ban.log
chmod 640 /var/log/fail2ban.log || true

echo "[3/4] Generando /etc/fail2ban/jail.local a medida..."
cat > /etc/fail2ban/jail.local << EOF
[DEFAULT]
ignoreip = \$IGNORE_IPS
banaction = \$BANACTION
banaction_allports = \$BANACTION_ALL
bantime = 1h
bantime.increment = true
bantime.factor = 2
bantime.maxtime = 7d
findtime = 10m
maxretry = 5
backend = auto

[sshd]
enabled = true
port = \$SSH_PORT
mode = aggressive
backend = \$SSH_BACKEND
maxretry = 5
findtime = 24h
bantime = 2h
EOF

# Jaulas de Nginx (solo si existen los logs y el filtro correspondiente)
if [ -f /var/log/nginx/access.log ] || [ -f /var/log/nginx/error.log ]; then
  if [ -f /etc/fail2ban/filter.d/nginx-http-auth.conf ] && [ -f /var/log/nginx/error.log ]; then
    cat >> /etc/fail2ban/jail.local << 'EOF'

[nginx-http-auth]
enabled = true
port = http,https
logpath = /var/log/nginx/error.log
maxretry = 5
findtime = 10m
bantime = 1h
EOF
  fi
  if [ -f /etc/fail2ban/filter.d/nginx-botsearch.conf ] && [ -f /var/log/nginx/access.log ]; then
    cat >> /etc/fail2ban/jail.local << 'EOF'

[nginx-botsearch]
enabled = true
port = http,https
logpath = /var/log/nginx/access.log
maxretry = 3
findtime = 24h
bantime = 6h
EOF
  fi
  if [ -f /etc/fail2ban/filter.d/nginx-bad-request.conf ] && [ -f /var/log/nginx/access.log ]; then
    cat >> /etc/fail2ban/jail.local << 'EOF'

[nginx-bad-request]
enabled = true
port = http,https
logpath = /var/log/nginx/access.log
maxretry = 4
findtime = 24h
bantime = 2h
EOF
  fi
  if [ -f /etc/fail2ban/filter.d/nginx-limit-req.conf ] && [ -f /var/log/nginx/error.log ]; then
    cat >> /etc/fail2ban/jail.local << 'EOF'

[nginx-limit-req]
enabled = true
port = http,https
logpath = /var/log/nginx/error.log
maxretry = 10
findtime = 2m
bantime = 1h
EOF
  fi
  if [ -f /etc/fail2ban/filter.d/nginx-forbidden.conf ] && [ -f /var/log/nginx/error.log ]; then
    cat >> /etc/fail2ban/jail.local << 'EOF'

[nginx-forbidden]
enabled = true
port = http,https
logpath = /var/log/nginx/error.log
maxretry = 6
findtime = 10m
bantime = 2h
EOF
  fi
fi

# Jaulas de Apache
APACHE_ERR=""
if [ -f /var/log/apache2/error.log ]; then
  APACHE_ERR="/var/log/apache2/error.log"
elif [ -f /var/log/httpd/error_log ]; then
  APACHE_ERR="/var/log/httpd/error_log"
fi
if [ -n "\$APACHE_ERR" ]; then
  if [ -f /etc/fail2ban/filter.d/apache-auth.conf ]; then
    cat >> /etc/fail2ban/jail.local << EOF

[apache-auth]
enabled = true
port = http,https
logpath = \$APACHE_ERR
maxretry = 5
findtime = 10m
bantime = 1h
EOF
  fi
  if [ -f /etc/fail2ban/filter.d/apache-noscript.conf ]; then
    cat >> /etc/fail2ban/jail.local << EOF

[apache-noscript]
enabled = true
port = http,https
logpath = \$APACHE_ERR
maxretry = 5
findtime = 10m
bantime = 2h
EOF
  fi
fi

# Jaulas de correo (Postfix / Dovecot) si están activos
if systemctl is-active postfix >/dev/null 2>&1 || [ -f /etc/postfix/main.cf ]; then
  if [ -f /etc/fail2ban/filter.d/postfix-sasl.conf ]; then
    cat >> /etc/fail2ban/jail.local << EOF

[postfix-sasl]
enabled = true
backend = \$SSH_BACKEND
maxretry = 5
findtime = 10m
bantime = 2h
EOF
  fi
fi
if systemctl is-active dovecot >/dev/null 2>&1 || [ -d /etc/dovecot ]; then
  if [ -f /etc/fail2ban/filter.d/dovecot.conf ]; then
    cat >> /etc/fail2ban/jail.local << EOF

[dovecot]
enabled = true
backend = \$SSH_BACKEND
maxretry = 5
findtime = 10m
bantime = 2h
EOF
  fi
fi

# Reincidentes (bloqueo total 7d)
if [ -f /etc/fail2ban/filter.d/recidive.conf ]; then
  cat >> /etc/fail2ban/jail.local << EOF

[recidive]
enabled = true
logpath = /var/log/fail2ban.log
banaction = \$BANACTION_ALL
bantime = 7d
findtime = 1d
maxretry = 3
EOF
fi

echo "[4/4] Validando y arrancando Fail2Ban..."
fail2ban-client -t
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl enable --now fail2ban
  systemctl restart fail2ban
else
  service fail2ban restart
fi
sleep 1
fail2ban-client status
''';
  }

  /// Genera un comando seguro para desbloquear una IP en una jail concreta o
  /// en todas las jails (`jail == null || jail == 'all'`).
  static String buildUnbanIpCommand(String ip, {String? jail}) {
    final cleanIp = ip.trim();
    if (!isValidIpOrCidr(cleanIp)) {
      throw ArgumentError('IP/CIDR inválido para Fail2Ban: $ip');
    }
    final cleanJail = jail?.trim() ?? '';
    if (cleanJail.isEmpty || cleanJail == 'all') {
      return 'fail2ban-client unban ${shellQuote(cleanIp)}';
    }
    if (!isValidJailName(cleanJail)) {
      throw ArgumentError('Nombre de jail inválido: $jail');
    }
    return 'fail2ban-client set ${shellQuote(cleanJail)} unbanip ${shellQuote(cleanIp)}';
  }

  /// Genera un comando seguro para desbloquear todas las IPs bloqueadas
  /// globalmente o solo dentro de una jail concreta.
  static String buildUnbanAllCommand({String? jail}) {
    final cleanJail = jail?.trim() ?? '';
    if (cleanJail.isEmpty || cleanJail == 'all') {
      return 'fail2ban-client unban --all';
    }
    if (!isValidJailName(cleanJail)) {
      throw ArgumentError('Nombre de jail inválido: $jail');
    }
    return 'fail2ban-client set ${shellQuote(cleanJail)} unbanip --all';
  }

  /// Perfil recomendado por tipo de jail para frenar ataques lentos sin
  /// provocar falsos positivos en usuarios legítimos.
  static ({
    int maxretry,
    String findtime,
    String bantime,
    String summary,
    bool warnLongWindow,
  })? recommendedProfileForJail(String jail) {
    final j = jail.trim().toLowerCase();
    if (j == 'nginx-botsearch' || j == 'apache-botsearch') {
      return (
        maxretry: 3,
        findtime: '24h',
        bantime: '6h',
        summary:
            'Escaneo de rutas de bots (/.env, wp-config, phpmyadmin): riesgo mínimo de falso positivo, ideal usar ventana 24h para frenar ataques lentos.',
        warnLongWindow: false,
      );
    }
    if (j == 'nginx-bad-request' || j == 'apache-badbots') {
      return (
        maxretry: 4,
        findtime: '24h',
        bantime: '2h',
        summary:
            'Peticiones HTTP 400 malformadas: ventana 24h con 3–4 reintentos bloquea escáneres lentos evitando falsos positivos puntuales.',
        warnLongWindow: false,
      );
    }
    if (j == 'sshd') {
      return (
        maxretry: 5,
        findtime: '24h',
        bantime: '2h',
        summary:
            'SSH: ventana de 24h con 5 intentos frena ataques lentos de 1 intento/hora sin autobloquear a administradores (tu IP SSH actual queda protegida en ignoreip; baja maxretry a 3 si solo usas claves SSH).',
        warnLongWindow: false,
      );
    }
    if (j == 'nginx-http-auth' ||
        j == 'apache-auth' ||
        j == 'postfix-sasl' ||
        j == 'dovecot') {
      return (
        maxretry: 5,
        findtime: '10m',
        bantime: j == 'postfix-sasl' || j == 'dovecot' ? '2h' : '1h',
        summary:
            'Autenticación de usuarios: mantén una ventana corta (10m–30m) para no bloquear clientes de correo o usuarios reales con contraseñas caducadas.',
        warnLongWindow: true,
      );
    }
    if (j == 'nginx-limit-req') {
      return (
        maxretry: 10,
        findtime: '2m',
        bantime: '1h',
        summary:
            'Control de ráfagas HTTP: requiere ventana corta (2m) para detectar picos abusivos.',
        warnLongWindow: true,
      );
    }
    if (j == 'recidive') {
      return (
        maxretry: 3,
        findtime: '1d',
        bantime: '7d',
        summary:
            'Reincidentes: baneo largo en todos los puertos cuando una IP acumula 3 baneos en 24h.',
        warnLongWindow: false,
      );
    }
    return null;
  }
}

/// Generador del script idempotente de instalación y activación de
/// actualizaciones automáticas de seguridad (`unattended-upgrades` en
/// Debian/Ubuntu o `dnf-automatic` en RHEL/Rocky/Alma/Fedora).
class UnattendedUpgradesInstallerScript {
  const UnattendedUpgradesInstallerScript._();

  static String buildInstallScript() {
    return r'''
set -eu
export DEBIAN_FRONTEND=noninteractive

if command -v apt-get >/dev/null 2>&1; then
  echo "[1/4] Instalando unattended-upgrades..."
  apt-get update -qq
  apt-get install -y -qq unattended-upgrades

  echo "[2/4] Configurando actualización automática de seguridad (sin reinicio automático)..."
  cat > /etc/apt/apt.conf.d/20auto-upgrades << 'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF

  cat > /etc/apt/apt.conf.d/52cucusys-unattended << 'EOF'
// Gestionado por CucuSys: solo parches de seguridad, sin reinicio automático.
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Remove-Unused-Dependencies "false";
Dpkg::Options {
   "--force-confdef";
   "--force-confold";
};
EOF

  echo "[3/4] Habilitando servicio y timers systemd..."
  if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    systemctl enable --now unattended-upgrades 2>/dev/null || true
    systemctl enable --now apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true
  fi

  echo "[4/4] Validando configuración con unattended-upgrade --dry-run..."
  unattended-upgrade --dry-run --debug 2>&1 | tail -n 25 || true
  echo "OK: unattended-upgrades instalado y activo."
elif command -v dnf >/dev/null 2>&1; then
  echo "[1/3] Instalando dnf-automatic..."
  dnf install -y -q dnf-automatic

  echo "[2/3] Configurando parches de seguridad (sin reinicio automático)..."
  if [ -f /etc/dnf/automatic.conf ]; then
    cp -a /etc/dnf/automatic.conf "/etc/dnf/automatic.conf.bak.$(date +%Y%m%d%H%M%S)"
    sed -i 's/^upgrade_type.*/upgrade_type = security/' /etc/dnf/automatic.conf
    sed -i 's/^apply_updates.*/apply_updates = yes/' /etc/dnf/automatic.conf
  fi

  echo "[3/3] Habilitando timer dnf-automatic.timer..."
  systemctl enable --now dnf-automatic.timer
  systemctl status dnf-automatic.timer --no-pager | head -n 12 || true
  echo "OK: dnf-automatic instalado y activo."
else
  echo "ERROR: Gestor de paquetes no soportado (requiere apt-get o dnf)." >&2
  exit 1
fi
''';
  }
}
