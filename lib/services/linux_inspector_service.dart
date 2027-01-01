import 'dart:convert';

import '../models/app_module.dart';
import '../models/monitoring_models.dart';
import '../models/server_metrics.dart';
import '../models/server_profile.dart';
import '../models/systemd_service.dart';
import '../utils/formatters.dart';
import 'ssh_executor.dart';

class LinuxInspectorService {
  LinuxInspectorService(this._ssh);

  final SshExecutor _ssh;

  static const Set<String> allowedServiceActions = {
    'start',
    'stop',
    'restart',
    'reload',
    'enable',
    'disable',
  };

  /// Recolecta en un único comando SSH todas las métricas generales del servidor Linux
  /// (incluyendo bytes exactos de FS y conteos de procesos personalizados si existen).
  Future<ServerMetrics> collectMetrics(
    ServerProfile server, {
    List<ProcessMonitorRule> watchedProcesses = const [],
  }) async {
    final activeProcs = watchedProcesses
        .where((p) => p.enabled && p.pattern.trim().isNotEmpty)
        .toList();

    final procBuffer = StringBuffer();
    if (activeProcs.isNotEmpty) {
      procBuffer.writeln('echo "===PROCESSES==="');
      procBuffer.writeln(r'''
check_proc() {
  RID="$1"; MODE="$2"; B64="$3"
  PAT=$(printf '%s' "$B64" | base64 -d 2>/dev/null)
  if [ -z "$PAT" ]; then
    echo "PROC|$RID|0"
    return
  fi
  if command -v pgrep >/dev/null 2>&1; then
    if [ "$MODE" = "x" ]; then
      CNT=$(pgrep -x -- "$PAT" 2>/dev/null | grep -vxE "^($$|$PPID)$" | wc -l)
    else
      CNT=$(pgrep -f -- "$PAT" 2>/dev/null | grep -vxE "^($$|$PPID)$" | wc -l)
    fi
  else
    if [ "$MODE" = "x" ]; then
      CNT=$(ps -eo pid=,ppid=,comm= 2>/dev/null | awk -v me="$$" -v par="$PPID" -v pat="$PAT" '$1!=me && $2!=me && $1!=par && $3==pat {c++} END {print c+0}')
    else
      CNT=$(ps -eo pid=,ppid=,args= 2>/dev/null | awk -v me="$$" -v par="$PPID" -v pat="$PAT" '$1!=me && $2!=me && $1!=par && index($0, pat)>0 {c++} END {print c+0}')
    fi
  fi
  echo "PROC|$RID|${CNT:-0}"
}
''');
      for (final rule in activeProcs) {
        final mode = rule.matchFullCommand ? 'f' : 'x';
        final b64 = base64Encode(utf8.encode(rule.pattern.trim()));
        procBuffer.writeln(
          'check_proc ${shellQuote(rule.id)} $mode ${shellQuote(b64)}',
        );
      }
    }

    const baseScript = r'''
export LC_ALL=C
echo "===HOST==="
hostname 2>/dev/null || cat /etc/hostname 2>/dev/null
echo "===OS==="
if [ -r /etc/os-release ]; then
  . /etc/os-release
  echo "${PRETTY_NAME:-Linux}"
else
  uname -s
fi
echo "===KERNEL==="
uname -r
echo "===ARCH==="
uname -m
echo "===UPTIME==="
uptime -p 2>/dev/null || awk '{d=int($1/86400); h=int(($1%86400)/3600); m=int(($1%3600)/60); printf "up %dd %dh %dm\n", d, h, m}' /proc/uptime
echo "===UPTIME_SEC==="
awk '{print int($1)}' /proc/uptime 2>/dev/null || echo -1
echo "===LOAD==="
cat /proc/loadavg 2>/dev/null
echo "===CORES==="
nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo 2>/dev/null || echo 1
echo "===CPU==="
awk '/^cpu / {print $2,$3,$4,$5,$6,$7,$8}' /proc/stat
sleep 0.15
awk '/^cpu / {print $2,$3,$4,$5,$6,$7,$8}' /proc/stat
echo "===MEM==="
free -m 2>/dev/null | awk '/^Mem:/ {print "MEM",$2,$3} /^Swap:/ {print "SWAP",$2,$3}'
echo "===DISK==="
df -P -h -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | tail -n +2
echo "===DISK_BYTES==="
df -P -B1 -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | tail -n +2
echo "===DISK_INODES==="
df -P -i -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | tail -n +2
echo "===MOUNTS==="
cat /proc/mounts 2>/dev/null
echo "===NET==="
ip -o -4 addr show scope global 2>/dev/null | awk '{print $2, $4}'
echo "===NETDEV==="
cat /proc/net/dev 2>/dev/null | tail -n +3
echo "===FAILED==="
if command -v systemctl >/dev/null 2>&1; then
  systemctl list-units --state=failed --no-legend --no-pager 2>/dev/null | wc -l
else
  echo 0
fi
echo "===UPDATES==="
if [ -x /usr/lib/update-notifier/apt-check ]; then
  /usr/lib/update-notifier/apt-check 2>&1 | cut -d';' -f1
elif [ -d /var/lib/apt/lists ] && command -v apt >/dev/null 2>&1; then
  apt list --upgradable 2>/dev/null | tail -n +2 | wc -l
else
  echo -1
fi
echo "===UNATTENDED==="
if command -v dpkg-query >/dev/null 2>&1; then
  if dpkg-query -W -f='${Status}' unattended-upgrades 2>/dev/null | grep -q '^install ok installed$'; then
    UA_CFG=$(apt-config dump 2>/dev/null | awk -F'"' '/^APT::Periodic::Unattended-Upgrade / {print $2}' | tail -n 1)
    UA_TIMER=$(systemctl is-enabled apt-daily-upgrade.timer 2>/dev/null || echo "")
    if [ "$UA_CFG" = "1" ] && [ "$UA_TIMER" != "disabled" ] && [ "$UA_TIMER" != "masked" ]; then
      echo "ACTIVE"
    else
      echo "INACTIVE"
    fi
  else
    echo "NOT_INSTALLED"
  fi
elif command -v dnf >/dev/null 2>&1; then
  if systemctl is-active dnf-automatic.timer >/dev/null 2>&1 || systemctl is-enabled dnf-automatic.timer >/dev/null 2>&1; then
    echo "ACTIVE"
  else
    echo "NOT_INSTALLED"
  fi
else
  echo "UNKNOWN"
fi
echo "===LAST_UPDATE==="
LAST_TS=0
for f in /var/lib/dpkg/status /var/lib/apt/periodic/unattended-upgrades-stamp /var/lib/apt/periodic/upgrade-stamp; do
  if [ -e "$f" ]; then
    T=$(stat -c %Y "$f" 2>/dev/null || echo 0)
    if [ "$T" -gt "$LAST_TS" ] 2>/dev/null; then
      LAST_TS="$T"
    fi
  fi
done
if [ "$LAST_TS" = "0" ] && command -v rpm >/dev/null 2>&1; then
  LAST_TS=$(rpm -qa --qf '%{INSTALLTIME}\n' 2>/dev/null | sort -nr | head -n 1 || echo 0)
fi
echo "${LAST_TS:-0}"
echo "===REBOOT==="
REBOOT_REQ=0
[ -f /var/run/reboot-required ] && REBOOT_REQ=1
CUR_K=$(uname -r)
NEW_K=""
if [ -L /vmlinuz ] || [ -L /boot/vmlinuz ]; then
  LINK_TARGET=$(readlink -e /vmlinuz 2>/dev/null || readlink -e /boot/vmlinuz 2>/dev/null || true)
  K_FROM_LINK=$(basename "$LINK_TARGET" 2>/dev/null | sed 's/^vmlinuz-//')
  if [ -n "$K_FROM_LINK" ] && [ "$K_FROM_LINK" != "vmlinuz" ] && [ "$K_FROM_LINK" != "$CUR_K" ]; then
    NEW_K="$K_FROM_LINK"
  fi
fi
if [ -z "$NEW_K" ]; then
  LATEST_K=$(ls -1 /boot/vmlinuz-* 2>/dev/null | grep -v rescue | sed 's|.*/vmlinuz-||' | sort -V | tail -n 1)
  if [ -n "$LATEST_K" ] && [ "$LATEST_K" != "$CUR_K" ]; then
    NEW_K="$LATEST_K"
  fi
fi
[ -n "$NEW_K" ] && REBOOT_REQ=1
echo "REQUIRED:$REBOOT_REQ"
echo "PENDING_KERNEL:$NEW_K"
echo "===UPDATES_DETAIL==="
if command -v apt >/dev/null 2>&1 && [ -d /var/lib/apt/lists ]; then
  UA_ORIGINS=$(apt-config dump 2>/dev/null | awk -F'"' '/^Unattended-Upgrade::(Allowed-Origins|Origins-Pattern)::/ {print $2}' | tr '\n' '|' | sed 's/|$//')
  [ -n "$UA_ORIGINS" ] && echo "UA_ORIGINS:$UA_ORIGINS"
  UP_LINES=$(apt list --upgradable 2>/dev/null | tail -n +2)
  if [ -n "$UP_LINES" ]; then
    echo "$UP_LINES" | awk -F'[ /]' '{print $2}' | sort | uniq -c | sort -rn | head -n 6 | awk '{print "SUITE:"$2"="$1}'
    NOTABLE=$(echo "$UP_LINES" | awk -F'/' '{print $1}' | grep -E '^(linux-image|systemd$|libc6$|openssl$|openssh-server$|nginx$|apache2$|mysql-server|mariadb-server|php[0-9]|docker|containerd$|runc$|postfix|dovecot|sogo$|zoneminder$|dbus$|curl$|bind9)' | head -n 8 | tr '\n' ',' | sed 's/,$//')
    [ -n "$NOTABLE" ] && echo "NOTABLE:$NOTABLE"
    SAMPLE=$(echo "$UP_LINES" | awk -F'/' '{print $1}' | head -n 10 | tr '\n' ',' | sed 's/,$//')
    [ -n "$SAMPLE" ] && echo "SAMPLE:$SAMPLE"
  fi
fi
echo "===WEB_SITES==="
for f in /etc/nginx/sites-enabled/* /etc/nginx/conf.d/*.conf; do
  [ -r "$f" ] && [ -f "$f" ] || continue
  awk '
    {
      sub(/#.*/, "")
      line = $0
      if (!in_srv && line ~ /(^|[[:space:];])server[[:space:]]*\{/) {
        in_srv = 1; depth = 0; ssl = 0; drop = 0; names = ""
      }
      if (in_srv) {
        tmp = line; n_open = gsub(/\{/, "{", tmp)
        tmp = line; n_close = gsub(/\}/, "}", tmp)
        depth += n_open - n_close
        if (line ~ /listen[[:space:]]+[^;]*443/ || line ~ /ssl_certificate[[:space:]]/) ssl = 1
        if (depth == 1 && line ~ /return[[:space:]]+444([[:space:];]|$)/) drop = 1
        if (line ~ /server_name[[:space:]]+/) {
          s = line
          sub(/.*server_name[[:space:]]+/, "", s)
          sub(/;.*/, "", s)
          names = names " " s
        }
        if (depth <= 0) {
          if (!drop && names != "") print "NGINX|" ssl "|" names
          in_srv = 0
        }
      }
    }
  ' "$f" 2>/dev/null
done
for f in /etc/apache2/sites-enabled/*.conf /etc/httpd/conf.d/*.conf; do
  [ -r "$f" ] && [ -f "$f" ] || continue
  awk '
    {
      sub(/#.*/, "")
      line = $0
      low = tolower(line)
      if (low ~ /<virtualhost[[:space:]]/) {
        in_vh = 1; ssl = (low ~ /:443/) ? 1 : 0; names = ""
      }
      if (in_vh) {
        if (low ~ /sslengine[[:space:]]+on/) ssl = 1
        if (low ~ /^[[:space:]]*(servername|serveralias)[[:space:]]+/) {
          s = line
          sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+/, "", s)
          names = names " " s
        }
        if (low ~ /<\/virtualhost>/) {
          if (names != "") print "APACHE|" ssl "|" names
          in_vh = 0
        }
      }
    }
  ' "$f" 2>/dev/null
done
if [ -r /etc/caddy/Caddyfile ]; then
  CADDY_NAMES=$(sed 's/#.*//' /etc/caddy/Caddyfile 2>/dev/null | grep -E '^[[:space:]]*[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}[[:space:]]*\{' | sed 's/{.*//' | tr '\n' ' ')
  [ -n "$CADDY_NAMES" ] && echo "CADDY|1|$CADDY_NAMES"
fi
if [ -d /etc/letsencrypt/live ]; then
  for d in /etc/letsencrypt/live/*; do
    [ -d "$d" ] || continue
    BN=$(basename "$d")
    echo "LETSENCRYPT|1|$BN"
  done
fi
''';

    final script =
        procBuffer.isEmpty ? baseScript : '$baseScript\n$procBuffer';
    final res = await _ssh.runCommand(server, script);
    return parseMetricsOutput(res.stdout, latencyMs: res.latencyMs);
  }

  /// Parser puro y testeable de la salida de métricas.
  static ServerMetrics parseMetricsOutput(
    String output, {
    required int latencyMs,
    DateTime? collectedAt,
  }) {
    final sections = _splitSections(output);

    final hostname = _firstLine(sections['HOST']) ?? 'linux';
    final osPretty = _firstLine(sections['OS']) ?? 'Linux';
    final kernel = _firstLine(sections['KERNEL']) ?? '';
    final arch = _firstLine(sections['ARCH']) ?? '';
    final uptime = _firstLine(sections['UPTIME']) ?? 'Desconocido';

    final loadParts = (_firstLine(sections['LOAD']) ?? '').split(RegExp(r'\s+'));
    final load1 = loadParts.isNotEmpty ? (double.tryParse(loadParts[0]) ?? 0) : 0.0;
    final load5 = loadParts.length > 1 ? (double.tryParse(loadParts[1]) ?? 0) : 0.0;
    final load15 = loadParts.length > 2 ? (double.tryParse(loadParts[2]) ?? 0) : 0.0;

    final cores = int.tryParse(_firstLine(sections['CORES']) ?? '') ?? 1;
    final cpuUsage = _parseCpuPercent(sections['CPU'] ?? '');

    int memTotal = 0, memUsed = 0, swapTotal = 0, swapUsed = 0;
    for (final line in const LineSplitter().convert(sections['MEM'] ?? '')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length >= 3 && parts[0] == 'MEM') {
        memTotal = int.tryParse(parts[1]) ?? 0;
        memUsed = int.tryParse(parts[2]) ?? 0;
      } else if (parts.length >= 3 && parts[0] == 'SWAP') {
        swapTotal = int.tryParse(parts[1]) ?? 0;
        swapUsed = int.tryParse(parts[2]) ?? 0;
      }
    }

    final diskBytesByMount = <String, ({String fs, int total, int used, int avail, double pct})>{};
    for (final line in const LineSplitter().convert(sections['DISK_BYTES'] ?? '')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 6) continue;
      final totalB = int.tryParse(parts[1]);
      final usedB = int.tryParse(parts[2]);
      final availB = int.tryParse(parts[3]);
      if (totalB == null || usedB == null || availB == null) continue;
      final pctRaw = parts[4].replaceAll('%', '');
      final pct = double.tryParse(pctRaw) ??
          (totalB > 0 ? (usedB / totalB * 100.0) : 0.0);
      final mount = parts.sublist(5).join(' ');
      if (mount.startsWith('/snap/') || mount.startsWith('/run/')) continue;
      diskBytesByMount[mount] = (
        fs: parts[0],
        total: totalB,
        used: usedB,
        avail: availB,
        pct: pct.clamp(0, 100),
      );
    }

    final inodesByMount = <String, ({int total, int used, double? pct})>{};
    for (final line in const LineSplitter().convert(sections['DISK_INODES'] ?? '')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 6) continue;
      final mount = parts.sublist(5).join(' ');
      if (mount.startsWith('/snap/') || mount.startsWith('/run/')) continue;
      final totalI = int.tryParse(parts[1]) ?? 0;
      final usedI = int.tryParse(parts[2]) ?? 0;
      final pctRaw = parts[4].replaceAll('%', '').trim();
      final pct = pctRaw == '-' ? null : double.tryParse(pctRaw)?.clamp(0.0, 100.0);
      inodesByMount[mount] = (total: totalI, used: usedI, pct: pct);
    }

    const ignoredRoFsTypes = {'squashfs', 'iso9660', 'udf', 'cramfs'};
    final readOnlyMounts = <String>{};
    for (final line in const LineSplitter().convert(sections['MOUNTS'] ?? '')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 4) continue;
      // /proc/mounts escapa espacios como \040
      final mount = parts[1].replaceAll(r'\040', ' ');
      final fsType = parts[2].toLowerCase();
      final opts = parts[3].split(',');
      if (ignoredRoFsTypes.contains(fsType)) continue;
      if (opts.contains('ro')) {
        readOnlyMounts.add(mount);
      } else if (opts.contains('rw')) {
        readOnlyMounts.remove(mount);
      }
    }

    final disks = <DiskUsage>[];
    final seenMounts = <String>{};
    for (final line in const LineSplitter().convert(sections['DISK'] ?? '')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 6) continue;
      final pctRaw = parts[4].replaceAll('%', '');
      final pct = double.tryParse(pctRaw) ?? 0;
      final mount = parts.sublist(5).join(' ');
      if (mount.startsWith('/snap/') || mount.startsWith('/run/')) continue;
      seenMounts.add(mount);
      final exact = diskBytesByMount[mount];
      final inodes = inodesByMount[mount];
      disks.add(
        DiskUsage(
          filesystem: parts[0],
          size: parts[1],
          used: parts[2],
          available: parts[3],
          usedPercent: pct.clamp(0, 100),
          mountPoint: mount,
          sizeBytes: exact?.total ?? parseHumanSizeToBytes(parts[1]),
          usedBytes: exact?.used ?? parseHumanSizeToBytes(parts[2]),
          availableBytes: exact?.avail ?? parseHumanSizeToBytes(parts[3]),
          inodesTotal: inodes?.total ?? 0,
          inodesUsed: inodes?.used ?? 0,
          inodesUsedPercent: inodes?.pct,
          isReadOnly: readOnlyMounts.contains(mount),
        ),
      );
    }
    // Si solo llegó DISK_BYTES (sin DISK), construir los DiskUsage desde bytes exactos.
    for (final entry in diskBytesByMount.entries) {
      if (seenMounts.contains(entry.key)) continue;
      final b = entry.value;
      final inodes = inodesByMount[entry.key];
      disks.add(
        DiskUsage(
          filesystem: b.fs,
          size: formatBytes(b.total),
          used: formatBytes(b.used),
          available: formatBytes(b.avail),
          usedPercent: b.pct,
          mountPoint: entry.key,
          sizeBytes: b.total,
          usedBytes: b.used,
          availableBytes: b.avail,
          inodesTotal: inodes?.total ?? 0,
          inodesUsed: inodes?.used ?? 0,
          inodesUsedPercent: inodes?.pct,
          isReadOnly: readOnlyMounts.contains(entry.key),
        ),
      );
    }

    final processCounts = <String, int>{};
    for (final line in const LineSplitter().convert(sections['PROCESSES'] ?? '')) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('PROC|')) continue;
      final parts = trimmed.split('|');
      if (parts.length < 3) continue;
      final ruleId = parts[1].trim();
      final count = int.tryParse(parts[2].trim()) ?? 0;
      if (ruleId.isNotEmpty) {
        processCounts[ruleId] = count < 0 ? 0 : count;
      }
    }

    final rxTx = <String, (int, int)>{};
    for (final line in const LineSplitter().convert(sections['NETDEV'] ?? '')) {
      if (!line.contains(':')) continue;
      final split = line.split(':');
      final iface = split[0].trim();
      final nums = split[1].trim().split(RegExp(r'\s+'));
      if (nums.length >= 9) {
        final rx = int.tryParse(nums[0]) ?? 0;
        final tx = int.tryParse(nums[8]) ?? 0;
        rxTx[iface] = (rx, tx);
      }
    }

    final netInterfaces = <NetworkInterfaceInfo>[];
    for (final line in const LineSplitter().convert(sections['NET'] ?? '')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final iface = parts[0];
      final ip = parts[1];
      final counters = rxTx[iface] ?? (0, 0);
      netInterfaces.add(
        NetworkInterfaceInfo(
          name: iface,
          ipAddress: ip,
          rxBytes: counters.$1,
          txBytes: counters.$2,
        ),
      );
    }

    final failedCount =
        int.tryParse((_firstLine(sections['FAILED']) ?? '').trim()) ?? 0;
    final updatesRaw =
        int.tryParse((_firstLine(sections['UPDATES']) ?? '').trim());
    final updates = (updatesRaw != null && updatesRaw >= 0) ? updatesRaw : null;

    final unattendedRaw =
        (_firstLine(sections['UNATTENDED']) ?? '').trim().toUpperCase();
    final unattendedStatus = switch (unattendedRaw) {
      'ACTIVE' => UnattendedUpgradesStatus.active,
      'INACTIVE' => UnattendedUpgradesStatus.inactive,
      'NOT_INSTALLED' => UnattendedUpgradesStatus.notInstalled,
      _ => UnattendedUpgradesStatus.unknown,
    };

    final lastUpdateEpoch =
        int.tryParse((_firstLine(sections['LAST_UPDATE']) ?? '').trim());
    final lastSystemUpdateAt =
        (lastUpdateEpoch != null && lastUpdateEpoch > 0)
            ? DateTime.fromMillisecondsSinceEpoch(lastUpdateEpoch * 1000)
            : null;

    final uptimeSecRaw =
        int.tryParse((_firstLine(sections['UPTIME_SEC']) ?? '').trim());
    final uptimeSeconds =
        (uptimeSecRaw != null && uptimeSecRaw >= 0) ? uptimeSecRaw : null;

    bool rebootRequired = false;
    String? pendingKernel;
    for (final line in const LineSplitter().convert(sections['REBOOT'] ?? '')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('REQUIRED:')) {
        rebootRequired = trimmed.substring(9).trim() == '1';
      } else if (trimmed.startsWith('PENDING_KERNEL:')) {
        final k = trimmed.substring(15).trim();
        if (k.isNotEmpty && k != kernel) {
          pendingKernel = k;
        }
      }
    }

    final updatesBySuite = <String, int>{};
    final notableUpdatePackages = <String>[];
    final sampleUpdatePackages = <String>[];
    final unattendedOrigins = <String>[];
    for (final line
        in const LineSplitter().convert(sections['UPDATES_DETAIL'] ?? '')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('UA_ORIGINS:')) {
        final raw = trimmed.substring(11).trim();
        if (raw.isNotEmpty) {
          unattendedOrigins.addAll(
            raw.split('|').map((e) => e.trim()).where((e) => e.isNotEmpty),
          );
        }
      } else if (trimmed.startsWith('SUITE:')) {
        final body = trimmed.substring(6).trim();
        final eq = body.lastIndexOf('=');
        if (eq > 0) {
          final suite = body.substring(0, eq).trim();
          final cnt = int.tryParse(body.substring(eq + 1).trim());
          if (suite.isNotEmpty && cnt != null && cnt > 0) {
            updatesBySuite[suite] = cnt;
          }
        }
      } else if (trimmed.startsWith('NOTABLE:')) {
        final raw = trimmed.substring(8).trim();
        if (raw.isNotEmpty) {
          notableUpdatePackages.addAll(
            raw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
          );
        }
      } else if (trimmed.startsWith('SAMPLE:')) {
        final raw = trimmed.substring(7).trim();
        if (raw.isNotEmpty) {
          sampleUpdatePackages.addAll(
            raw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
          );
        }
      }
    }

    final discoveredWebsites =
        parseDiscoveredWebsites(sections['WEB_SITES'] ?? '');

    return ServerMetrics(
      collectedAt: collectedAt ?? DateTime.now(),
      latencyMs: latencyMs,
      hostname: hostname,
      osPrettyName: osPretty,
      kernel: kernel,
      architecture: arch,
      uptimeHuman: uptime,
      load1: load1,
      load5: load5,
      load15: load15,
      cpuCores: cores,
      cpuUsagePercent: cpuUsage,
      memTotalMb: memTotal,
      memUsedMb: memUsed,
      swapTotalMb: swapTotal,
      swapUsedMb: swapUsed,
      disks: disks,
      networkInterfaces: netInterfaces,
      failedServicesCount: failedCount,
      updatesAvailable: updates,
      unattendedUpgradesStatus: unattendedStatus,
      lastSystemUpdateAt: lastSystemUpdateAt,
      uptimeSeconds: uptimeSeconds,
      rebootRequired: rebootRequired,
      pendingKernel: pendingKernel,
      updatesBySuite: updatesBySuite,
      notableUpdatePackages: notableUpdatePackages,
      sampleUpdatePackages: sampleUpdatePackages,
      unattendedOrigins: unattendedOrigins,
      processCounts: processCounts,
      discoveredWebsites: discoveredWebsites,
    );
  }

  /// Subdominios técnicos/de protocolo que no corresponden a páginas web navegables.
  static const Set<String> _nonWebSubdomainPrefixes = {
    'autoconfig',
    'autodiscover',
    'mta-sts',
    'wpad',
    'imap',
    'imap4',
    'smtp',
    'pop',
    'pop3',
    'mx',
    'mx1',
    'mx2',
    'ns',
    'ns1',
    'ns2',
    'ns3',
    'dns',
    'ftp',
    'sftp',
    'vpn',
    'wg',
    'turn',
    'stun',
    'coturn',
    'ntfy',
  };

  /// Parsea la sección `===WEB_SITES===` (Nginx, Apache, Caddy y Let's Encrypt)
  /// y devuelve una lista limpia y deduplicada de sitios web a comprobar.
  static List<DiscoveredWebsite> parseDiscoveredWebsites(
    String block, {
    List<String> extraLetsEncryptDomains = const [],
  }) {
    final sourcesByDomain = <String, Set<String>>{};
    final tlsByDomain = <String, bool>{};
    final wildcardTlsParents = <String>{};

    bool isValidWebDomain(String raw) {
      final d = raw.trim().toLowerCase();
      if (d.isEmpty || d == '_' || d == 'localhost') return false;
      if (d.startsWith('~') || d.contains('*') || d.contains(r'$')) {
        return false;
      }
      if (d.endsWith('.local') ||
          d.endsWith('.localhost') ||
          d.endsWith('.internal')) {
        return false;
      }
      if (!d.contains('.')) return false;
      // Descartar IPs puras (v4 o v6)
      if (RegExp(r'^[0-9.]+$').hasMatch(d) || d.contains(':')) return false;
      if (!RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$')
          .hasMatch(d)) {
        return false;
      }
      // Descartar subdominios técnicos de correo/DNS/VPN (autoconfig.*, autodiscover.*, etc.)
      final labels = d.split('.');
      if (labels.length >= 3 && _nonWebSubdomainPrefixes.contains(labels.first)) {
        return false;
      }
      return true;
    }

    void recordToken(String rawToken, String source, bool ssl) {
      var token = rawToken
          .trim()
          .toLowerCase()
          .replaceAll(';', '')
          .replaceAll(',', '');
      if (token.isEmpty) return;
      // Quitar esquema si vino en Caddyfile o similar
      token = token.replaceFirst(RegExp(r'^https?://'), '');
      token = token.split('/').first;
      // Quitar puerto opcional si vino como dominio:443
      if (token.contains(':')) {
        final parts = token.split(':');
        if (parts.length == 2 && int.tryParse(parts[1]) != null) {
          if (parts[1] == '443') ssl = true;
          token = parts[0];
        }
      }
      if (token.startsWith('*.') && token.length > 2) {
        if (ssl) wildcardTlsParents.add(token.substring(2));
        return;
      }
      if (!isValidWebDomain(token)) return;
      sourcesByDomain.putIfAbsent(token, () => <String>{}).add(source);
      if (ssl) {
        tlsByDomain[token] = true;
      } else {
        tlsByDomain.putIfAbsent(token, () => false);
      }
    }

    for (final raw in const LineSplitter().convert(block)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final parts = line.split('|');
      if (parts.length < 3) continue;
      final srcTag = parts[0].trim().toUpperCase();
      final ssl = parts[1].trim() == '1';
      final namesRaw = parts.sublist(2).join(' ');
      final sourceLabel = switch (srcTag) {
        'NGINX' => 'Nginx',
        'APACHE' => 'Apache',
        'CADDY' => 'Caddy',
        'LETSENCRYPT' => "Let's Encrypt",
        _ => srcTag,
      };
      for (final tok in namesRaw.split(RegExp(r'\s+'))) {
        recordToken(tok, sourceLabel, ssl);
      }
    }

    for (final dom in extraLetsEncryptDomains) {
      recordToken(dom, "Let's Encrypt", true);
    }

    // Aplicar certificados wildcard (*.dominio.es) a subdominios descubiertos
    for (final dom in sourcesByDomain.keys) {
      for (final parent in wildcardTlsParents) {
        if (dom == parent || dom.endsWith('.$parent')) {
          tlsByDomain[dom] = true;
          sourcesByDomain[dom]!.add("Let's Encrypt");
        }
      }
    }

    // Deduplicar `www.<dom>` si `<dom>` ya existe en el mismo servidor
    final allDomains = sourcesByDomain.keys.toSet();
    final filtered = allDomains.where((d) {
      if (d.startsWith('www.')) {
        final apex = d.substring(4);
        if (allDomains.contains(apex)) {
          // Heredar TLS/fuentes del www al apex antes de descartar duplicado
          if (tlsByDomain[d] == true) tlsByDomain[apex] = true;
          sourcesByDomain[apex]!.addAll(sourcesByDomain[d]!);
          return false;
        }
      }
      return true;
    }).toList()
      ..sort();

    return filtered.map((d) {
      final hasTls = tlsByDomain[d] ?? false;
      final sources = sourcesByDomain[d]!.toList()..sort();
      return DiscoveredWebsite(
        domain: d,
        url: '${hasTls ? 'https' : 'http'}://$d',
        hasTls: hasTls,
        sources: sources,
      );
    }).toList();
  }

  /// Combina webs descubiertas desde Nginx/Apache/Caddy con dominios de certificados Let's Encrypt.
  static List<DiscoveredWebsite> mergeDiscoveredWebsites(
    List<DiscoveredWebsite> base,
    List<String> letsEncryptDomains,
  ) {
    if (letsEncryptDomains.isEmpty) return base;
    final buf = StringBuffer();
    for (final site in base) {
      for (final src in site.sources) {
        final tag = switch (src) {
          'Nginx' => 'NGINX',
          'Apache' => 'APACHE',
          'Caddy' => 'CADDY',
          "Let's Encrypt" => 'LETSENCRYPT',
          _ => src.toUpperCase(),
        };
        buf.writeln('$tag|${site.hasTls ? 1 : 0}|${site.domain}');
      }
      if (site.sources.isEmpty) {
        buf.writeln('WEB|${site.hasTls ? 1 : 0}|${site.domain}');
      }
    }
    return parseDiscoveredWebsites(
      buf.toString(),
      extraLetsEncryptDomains: letsEncryptDomains,
    );
  }

  /// Construye un comando POSIX seguro y no interactivo para aplicar actualizaciones
  /// pendientes en Debian/Ubuntu (apt-get), RHEL/Fedora (dnf/yum), openSUSE (zypper) o Arch (pacman).
  static String buildSystemUpgradeCommand() {
    return r'''
(
  set -o pipefail 2>/dev/null || true
  if command -v apt-get >/dev/null 2>&1; then
    echo "[CucuSys] Gestor detectado: APT (Debian/Ubuntu)"
    export DEBIAN_FRONTEND=noninteractive
    export NEEDRESTART_MODE=a
    apt-get update && apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" upgrade --with-new-pkgs
    RC=$?
  elif command -v dnf >/dev/null 2>&1; then
    echo "[CucuSys] Gestor detectado: DNF (Fedora/RHEL/Rocky/Alma)"
    dnf -y upgrade
    RC=$?
  elif command -v yum >/dev/null 2>&1; then
    echo "[CucuSys] Gestor detectado: YUM"
    yum -y update
    RC=$?
  elif command -v zypper >/dev/null 2>&1; then
    echo "[CucuSys] Gestor detectado: Zypper (openSUSE)"
    zypper --non-interactive update
    RC=$?
  elif command -v pacman >/dev/null 2>&1; then
    echo "[CucuSys] Gestor detectado: Pacman (Arch)"
    pacman -Syu --noconfirm
    RC=$?
  else
    echo "[CucuSys] No se detectó un gestor de paquetes compatible (apt/dnf/yum/zypper/pacman)."
    RC=127
  fi
  echo "CUCUSYS_UPGRADE_EXIT:$RC"
  exit $RC
) 2>&1
''';
  }

  /// Aplica actualizaciones pendientes del sistema en streaming en vivo por SSH.
  Stream<String> streamSystemUpgrade(ServerProfile server) {
    return _ssh.streamCommand(
      server,
      buildSystemUpgradeCommand(),
      withSudo: true,
    );
  }

  /// Lista todos los servicios systemd del servidor.
  Future<List<SystemdService>> listServices(ServerProfile server) async {
    const cmd =
        'LC_ALL=C systemctl list-units --type=service --all --no-pager --no-legend --plain 2>/dev/null';
    final res = await _ssh.runCommand(server, cmd);
    return parseSystemdUnits(res.stdout);
  }

  static List<SystemdService> parseSystemdUnits(String output) {
    final services = <SystemdService>[];
    for (final raw in const LineSplitter().convert(output)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final match = RegExp(
        r'^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s*(.*)$',
      ).firstMatch(line);
      if (match == null) continue;
      services.add(
        SystemdService(
          unit: match.group(1)!,
          loadState: match.group(2)!,
          activeState: match.group(3)!,
          subState: match.group(4)!,
          description: match.group(5)!.trim(),
        ),
      );
    }
    return services;
  }

  /// Ejecuta una acción sobre una unidad systemd.
  Future<CommandResult> controlService(
    ServerProfile server,
    String unit,
    String action,
  ) async {
    if (!allowedServiceActions.contains(action)) {
      throw ArgumentError('Acción de servicio no permitida: $action');
    }
    final sanitizedUnit = _sanitizeUnitName(unit);
    return _ssh.runCommand(
      server,
      'systemctl $action ${shellQuote(sanitizedUnit)}',
      withSudo: true,
    );
  }

  /// Obtiene las últimas líneas de logs de un servicio mediante journalctl.
  Future<String> fetchServiceLogs(
    ServerProfile server,
    String unit, {
    int lines = 120,
  }) async {
    final sanitizedUnit = _sanitizeUnitName(unit);
    final res = await _ssh.runCommand(
      server,
      'journalctl -u ${shellQuote(sanitizedUnit)} -n $lines --no-pager 2>&1',
      withSudo: true,
    );
    return res.stdout.isNotEmpty ? res.stdout : res.stderr;
  }

  /// Autodetecta aplicaciones instaladas en cualquier servidor Linux (Web, WireGuard, Correo, Docker, etc.).
  Future<ServerApplicationsSnapshot> inspectApplications(
    ServerProfile server,
  ) async {
    final pinnedList = server.pinnedServices
        .map(_sanitizeUnitName)
        .where((e) => e.isNotEmpty)
        .join(' ');

    final script = '''
echo "===WEB_APACHE==="
if command -v apache2ctl >/dev/null 2>&1 || command -v httpd >/dev/null 2>&1; then
  SVC="apache2"
  systemctl list-unit-files httpd.service 2>/dev/null | grep -q httpd && SVC="httpd"
  echo "PRESENT:\$SVC"
  echo "ACTIVE:\$(systemctl is-active \$SVC 2>/dev/null || echo unknown)"
  if command -v apache2ctl >/dev/null 2>&1; then
    CFG=\$(apache2ctl -t 2>&1); RC=\$?
  else
    CFG=\$(httpd -t 2>&1); RC=\$?
  fi
  echo "CFG_RC:\$RC"
  echo "CFG_MSG:\$(echo "\$CFG" | tr '\\n' ' ')"
  if [ -d /etc/apache2/sites-enabled ]; then
    ls -1 /etc/apache2/sites-enabled 2>/dev/null | sed 's/^/SITE:/'
  elif [ -d /etc/httpd/conf.d ]; then
    ls -1 /etc/httpd/conf.d 2>/dev/null | sed 's/^/SITE:/'
  fi
fi

echo "===WEB_NGINX==="
if command -v nginx >/dev/null 2>&1; then
  echo "PRESENT:nginx"
  echo "ACTIVE:\$(systemctl is-active nginx 2>/dev/null || echo unknown)"
  CFG=\$(nginx -t 2>&1); RC=\$?
  echo "CFG_RC:\$RC"
  echo "CFG_MSG:\$(echo "\$CFG" | tr '\\n' ' ')"
  if [ -d /etc/nginx/sites-enabled ]; then
    ls -1 /etc/nginx/sites-enabled 2>/dev/null | sed 's/^/SITE:/'
  elif [ -d /etc/nginx/conf.d ]; then
    ls -1 /etc/nginx/conf.d 2>/dev/null | sed 's/^/SITE:/'
  fi
fi

echo "===WIREGUARD==="
if command -v wg >/dev/null 2>&1; then
  echo "PRESENT:1"
  wg show interfaces 2>/dev/null | sed 's/^/IFACES:/'
  wg show all dump 2>/dev/null | sed 's/^/DUMP:/'
fi

echo "===MAIL==="
if command -v postqueue >/dev/null 2>&1 || [ -d /var/vmail ] || systemctl list-unit-files postfix.service 2>/dev/null | grep -q postfix; then
  STACK="Postfix / Mail"
  echo "STACK:\$STACK"
  for s in postfix dovecot amavis rspamd opendkim clamav-daemon fail2ban; do
    if systemctl list-unit-files "\${s}.service" 2>/dev/null | grep -q "\$s"; then
      echo "SVC:\$s:\$(systemctl is-active \$s 2>/dev/null || echo unknown)"
    fi
  done
  QCOUNT=\$(mailq 2>/dev/null | grep -c '^[A-Za-z0-9]\\{8,\\}' || true)
  echo "QUEUE:\$QCOUNT"
  if [ -d /var/vmail ]; then
    echo "VMAIL:\$(du -sh /var/vmail 2>/dev/null | awk '{print \$1}')"
  fi
fi

echo "===DOCKER==="
if command -v docker >/dev/null 2>&1; then
  echo "PRESENT:1"
  docker ps -a --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.State}}\t{{.Ports}}' 2>/dev/null
fi

echo "===OTHER_APPS==="
check_app() {
  label="\$1"; catg="\$2"; unit="\$3"
  if systemctl list-unit-files "\${unit}.service" 2>/dev/null | grep -q "\$unit" || systemctl status "\$unit" >/dev/null 2>&1; then
    st=\$(systemctl is-active "\$unit" 2>/dev/null || echo inactive)
    echo "\$label|\$catg|\$unit|\$st"
  fi
}
check_app "Emby Server" "Multimedia" "emby-server"
check_app "Jellyfin" "Multimedia" "jellyfin"
check_app "Plex Media Server" "Multimedia" "plexmediaserver"
check_app "ZoneMinder" "Videovigilancia" "zoneminder"
check_app "MariaDB" "Base de datos" "mariadb"
check_app "MySQL" "Base de datos" "mysql"
check_app "PostgreSQL" "Base de datos" "postgresql"
check_app "Redis" "Base de datos" "redis-server"
check_app "Fail2Ban" "Seguridad" "fail2ban"
check_app "UFW Firewall" "Seguridad" "ufw"
for custom in $pinnedList; do
  st=\$(systemctl is-active "\$custom" 2>/dev/null || echo unknown)
  echo "\$custom|Servicio fijado|\$custom|\$st"
done
''';

    final res = await _ssh.runCommand(server, script, withSudo: true);
    return parseApplicationsOutput(res.stdout);
  }

  static ServerApplicationsSnapshot parseApplicationsOutput(
    String output, {
    DateTime? collectedAt,
  }) {
    final sections = _splitSections(output);
    final webServers = <WebServerSnapshot>[];

    for (final key in ['WEB_APACHE', 'WEB_NGINX']) {
      final block = sections[key] ?? '';
      if (!block.contains('PRESENT:')) continue;
      final engine = key == 'WEB_APACHE' ? 'Apache' : 'Nginx';
      String serviceName = engine.toLowerCase();
      bool active = false;
      bool cfgValid = true;
      String cfgMsg = '';
      final sites = <String>[];

      for (final line in const LineSplitter().convert(block)) {
        if (line.startsWith('PRESENT:')) {
          serviceName = line.substring(8).trim();
        } else if (line.startsWith('ACTIVE:')) {
          active = line.substring(7).trim() == 'active';
        } else if (line.startsWith('CFG_RC:')) {
          cfgValid = line.substring(7).trim() == '0';
        } else if (line.startsWith('CFG_MSG:')) {
          cfgMsg = line.substring(8).trim();
        } else if (line.startsWith('SITE:')) {
          final site = line.substring(5).trim();
          if (site.isNotEmpty) sites.add(site);
        }
      }

      webServers.add(
        WebServerSnapshot(
          engine: engine,
          serviceName: serviceName,
          serviceActive: active,
          configValid: cfgValid,
          configMessage: cfgMsg,
          enabledSites: sites,
        ),
      );
    }

    WireGuardSnapshot? wgSnapshot;
    final wgBlock = sections['WIREGUARD'] ?? '';
    if (wgBlock.contains('PRESENT:1')) {
      final ifaces = <String>[];
      final peers = <WireGuardPeer>[];
      for (final line in const LineSplitter().convert(wgBlock)) {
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
          // En `wg show all dump`, las líneas de peer tienen 9 columnas:
          // iface, pubkey, psk, endpoint, allowed-ips, handshake, rx, tx, keepalive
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
      wgSnapshot = WireGuardSnapshot(interfaces: ifaces, peers: peers);
    }

    MailServerSnapshot? mailSnapshot;
    final mailBlock = sections['MAIL'] ?? '';
    if (mailBlock.contains('STACK:')) {
      String stack = 'Mail';
      final services = <String, String>{};
      int queueCount = 0;
      String? vmailUsage;
      for (final line in const LineSplitter().convert(mailBlock)) {
        if (line.startsWith('STACK:')) {
          stack = line.substring(6).trim();
        } else if (line.startsWith('SVC:')) {
          final parts = line.substring(4).split(':');
          if (parts.length >= 2) {
            services[parts[0]] = parts[1].trim();
          }
        } else if (line.startsWith('QUEUE:')) {
          queueCount = int.tryParse(line.substring(6).trim()) ?? 0;
        } else if (line.startsWith('VMAIL:')) {
          vmailUsage = line.substring(6).trim();
        }
      }
      mailSnapshot = MailServerSnapshot(
        detectedStack: stack,
        services: services,
        queueCount: queueCount,
        vmailUsage: vmailUsage,
      );
    }

    final dockerBlock = sections['DOCKER'] ?? '';
    final dockerAvailable = dockerBlock.contains('PRESENT:1');
    final containers = <DockerContainerInfo>[];
    if (dockerAvailable) {
      for (final line in const LineSplitter().convert(dockerBlock)) {
        if (line.startsWith('PRESENT:') || line.trim().isEmpty) continue;
        final cols = line.split('\t');
        if (cols.length >= 5) {
          containers.add(
            DockerContainerInfo(
              id: cols[0],
              name: cols[1],
              image: cols[2],
              status: cols[3],
              state: cols[4],
              ports: cols.length > 5 ? cols[5] : '',
            ),
          );
        }
      }
    }

    final seenUnits = <String>{};
    final otherApps = <DetectedAppEntry>[];
    for (final line in const LineSplitter().convert(sections['OTHER_APPS'] ?? '')) {
      final parts = line.split('|');
      if (parts.length < 4) continue;
      final unit = parts[2].trim();
      if (unit.isEmpty || seenUnits.contains(unit)) continue;
      seenUnits.add(unit);
      otherApps.add(
        DetectedAppEntry(
          name: parts[0].trim(),
          category: parts[1].trim(),
          serviceName: unit,
          status: parts[3].trim(),
        ),
      );
    }

    return ServerApplicationsSnapshot(
      collectedAt: collectedAt ?? DateTime.now(),
      webServers: webServers,
      wireGuard: wgSnapshot,
      mailServer: mailSnapshot,
      dockerContainers: containers,
      dockerAvailable: dockerAvailable,
      otherApps: otherApps,
    );
  }

  /// Acciones Docker (start/stop/restart) y logs.
  Future<CommandResult> controlDockerContainer(
    ServerProfile server,
    String containerId,
    String action,
  ) {
    if (!{'start', 'stop', 'restart'}.contains(action)) {
      throw ArgumentError('Acción Docker no permitida: $action');
    }
    return _ssh.runCommand(
      server,
      'docker $action ${shellQuote(containerId)}',
      withSudo: true,
    );
  }

  Future<String> fetchDockerLogs(
    ServerProfile server,
    String containerId, {
    int lines = 120,
  }) async {
    final res = await _ssh.runCommand(
      server,
      'docker logs --tail $lines ${shellQuote(containerId)} 2>&1',
      withSudo: true,
    );
    return res.stdout.isNotEmpty ? res.stdout : res.stderr;
  }

  static Map<String, String> _splitSections(String output) {
    final map = <String, StringBuffer>{};
    String? current;
    for (final line in const LineSplitter().convert(output)) {
      final match = RegExp(r'^===([A-Z0-9_]+)===$').firstMatch(line.trim());
      if (match != null) {
        current = match.group(1)!;
        map[current] = StringBuffer();
      } else if (current != null) {
        map[current]!.writeln(line);
      }
    }
    return map.map((k, v) => MapEntry(k, v.toString()));
  }

  static String? _firstLine(String? block) {
    if (block == null) return null;
    for (final line in const LineSplitter().convert(block)) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  static double _parseCpuPercent(String block) {
    final lines = const LineSplitter()
        .convert(block)
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.length < 2) return 0;

    List<int> parseRow(String row) => row
        .split(RegExp(r'\s+'))
        .map((s) => int.tryParse(s) ?? 0)
        .toList();

    final a = parseRow(lines[0]);
    final b = parseRow(lines[1]);
    if (a.length < 4 || b.length < 4) return 0;

    final totalA = a.reduce((x, y) => x + y);
    final totalB = b.reduce((x, y) => x + y);
    final idleA = a[3] + (a.length > 4 ? a[4] : 0);
    final idleB = b[3] + (b.length > 4 ? b[4] : 0);

    final totalDiff = totalB - totalA;
    final idleDiff = idleB - idleA;
    if (totalDiff <= 0) return 0;
    return (((totalDiff - idleDiff) / totalDiff) * 100).clamp(0, 100);
  }

  static String _sanitizeUnitName(String unit) {
    return unit.trim().replaceAll(RegExp(r'[^a-zA-Z0-9@._:-]'), '');
  }
}
