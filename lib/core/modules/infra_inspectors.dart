import 'dart:convert';

import '../../models/app_module.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../module_types.dart';

// ─────────────────────────────── DOCKER ───────────────────────────────

class DockerInspector extends CoreModuleInspector {
  const DockerInspector();

  @override
  String get id => 'docker';
  @override
  String get name => 'Docker';
  @override
  String get category => 'Contenedores';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
if ! command -v docker >/dev/null 2>&1; then
  echo "NOT_FOUND"
  exit 0
fi
echo "FOUND:1"
docker ps -a --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.State}}\t{{.Ports}}' 2>/dev/null
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    if (!output.contains('FOUND:1')) {
      return ModuleInspectionResult.notDetected('docker');
    }

    final containers = <DockerContainerInfo>[];
    for (final line in const LineSplitter().convert(output)) {
      if (line.startsWith('FOUND:') || line.trim().isEmpty) continue;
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

    final running = containers.where((c) => c.isRunning).length;
    final stopped = containers.length - running;

    return ModuleInspectionResult(
      moduleId: 'docker',
      detected: true,
      collectedAt: DateTime.now(),
      health: containers.isEmpty
          ? ModuleHealth.healthy
          : (stopped > 0 ? ModuleHealth.warning : ModuleHealth.healthy),
      summary: '$running/${containers.length} activos',
      data: containers,
    );
  }

  @override
  Object? encodeData(Object? data) => data is List<DockerContainerInfo>
      ? data.map((c) => c.toJson()).toList()
      : null;

  @override
  Object? decodeData(Object? raw) => raw is List<dynamic>
      ? raw
          .whereType<Map<String, dynamic>>()
          .map(DockerContainerInfo.fromJson)
          .toList()
      : null;
}

// ─────────────────────────────── STORAGE HEALTH ───────────────────────────────

class MdRaidArrayInfo {
  const MdRaidArrayInfo({
    required this.device,
    required this.level,
    required this.state,
    required this.memberMask,
    required this.degraded,
    this.rebuilding = false,
    this.detail = '',
  });

  final String device;
  final String level;
  final String state;
  final String memberMask;
  final bool degraded;
  final bool rebuilding;
  final String detail;

  Map<String, dynamic> toJson() => {
        'device': device,
        'level': level,
        'state': state,
        'memberMask': memberMask,
        'degraded': degraded,
        'rebuilding': rebuilding,
        'detail': detail,
      };

  factory MdRaidArrayInfo.fromJson(Map<String, dynamic> json) =>
      MdRaidArrayInfo(
        device: (json['device'] as String?) ?? '',
        level: (json['level'] as String?) ?? '',
        state: (json['state'] as String?) ?? '',
        memberMask: (json['memberMask'] as String?) ?? '',
        degraded: (json['degraded'] as bool?) ?? false,
        rebuilding: (json['rebuilding'] as bool?) ?? false,
        detail: (json['detail'] as String?) ?? '',
      );
}

class ZfsPoolInfo {
  const ZfsPoolInfo({
    required this.name,
    required this.size,
    required this.alloc,
    required this.free,
    required this.cap,
    required this.health,
  });

  final String name;
  final String size;
  final String alloc;
  final String free;
  final String cap;
  final String health;

  bool get isHealthy => health.toUpperCase() == 'ONLINE';
  bool get isDegraded => health.toUpperCase() == 'DEGRADED';

  Map<String, dynamic> toJson() => {
        'name': name,
        'size': size,
        'alloc': alloc,
        'free': free,
        'cap': cap,
        'health': health,
      };

  factory ZfsPoolInfo.fromJson(Map<String, dynamic> json) => ZfsPoolInfo(
        name: (json['name'] as String?) ?? '',
        size: (json['size'] as String?) ?? '',
        alloc: (json['alloc'] as String?) ?? '',
        free: (json['free'] as String?) ?? '',
        cap: (json['cap'] as String?) ?? '',
        health: (json['health'] as String?) ?? '',
      );
}

class SmartDiskHealthInfo {
  const SmartDiskHealthInfo({
    required this.device,
    required this.status,
    required this.passed,
    this.failed = false,
  });

  final String device;
  final String status;
  final bool passed;
  final bool failed;

  Map<String, dynamic> toJson() => {
        'device': device,
        'status': status,
        'passed': passed,
        'failed': failed,
      };

  factory SmartDiskHealthInfo.fromJson(Map<String, dynamic> json) =>
      SmartDiskHealthInfo(
        device: (json['device'] as String?) ?? '',
        status: (json['status'] as String?) ?? '',
        passed: (json['passed'] as bool?) ?? false,
        failed: (json['failed'] as bool?) ?? false,
      );
}

class StorageHealthData {
  const StorageHealthData({
    this.mdArrays = const [],
    this.zfsPools = const [],
    this.smartDisks = const [],
  });

  final List<MdRaidArrayInfo> mdArrays;
  final List<ZfsPoolInfo> zfsPools;
  final List<SmartDiskHealthInfo> smartDisks;

  int get totalItems => mdArrays.length + zfsPools.length + smartDisks.length;

  Map<String, dynamic> toJson() => {
        'mdArrays': mdArrays.map((e) => e.toJson()).toList(),
        'zfsPools': zfsPools.map((e) => e.toJson()).toList(),
        'smartDisks': smartDisks.map((e) => e.toJson()).toList(),
      };

  factory StorageHealthData.fromJson(Map<String, dynamic> json) =>
      StorageHealthData(
        mdArrays: (json['mdArrays'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(MdRaidArrayInfo.fromJson)
            .toList(),
        zfsPools: (json['zfsPools'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ZfsPoolInfo.fromJson)
            .toList(),
        smartDisks: (json['smartDisks'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SmartDiskHealthInfo.fromJson)
            .toList(),
      );
}

class StorageHealthInspector extends CoreModuleInspector {
  const StorageHealthInspector();

  @override
  String get id => 'storage_health';
  @override
  String get name => 'Salud RAID / ZFS / SMART';
  @override
  String get category => 'Almacenamiento';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
echo "===MDSTAT==="
if [ -r /proc/mdstat ]; then
  cat /proc/mdstat 2>/dev/null
fi
echo "===ZFS==="
if command -v zpool >/dev/null 2>&1; then
  zpool list -H -o name,size,alloc,free,cap,health 2>/dev/null
fi
echo "===SMART==="
if command -v smartctl >/dev/null 2>&1; then
  DEVS=$(smartctl --scan-open 2>/dev/null | awk '{print $1}' | sort -u)
  for dev in $DEVS; do
    OUT=$(smartctl -H "$dev" 2>/dev/null | grep -iE 'overall-health|SMART Health Status' | tail -n 1)
    if [ -n "$OUT" ]; then
      echo "SMART|$dev|$OUT"
    fi
  done
fi
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    final sections = <String, StringBuffer>{};
    String? current;
    for (final line in const LineSplitter().convert(output)) {
      final m = RegExp(r'^===([A-Z0-9_]+)===$').firstMatch(line.trim());
      if (m != null) {
        current = m.group(1)!;
        sections[current] = StringBuffer();
      } else if (current != null) {
        sections[current]!.writeln(line);
      }
    }

    final mdArrays = <MdRaidArrayInfo>[];
    final mdLines =
        const LineSplitter().convert(sections['MDSTAT']?.toString() ?? '');
    for (int i = 0; i < mdLines.length; i++) {
      final line = mdLines[i].trim();
      final hdr = RegExp(
        r'^(md\d+)\s*:\s*(\S+)\s+(?:\([^)]+\)\s+)?(\S+)(.*)$',
      ).firstMatch(line);
      if (hdr == null) continue;
      final dev = hdr.group(1)!;
      final state = hdr.group(2)!;
      final level = hdr.group(3)!;
      String memberMask = '';
      bool degraded = state.toLowerCase() != 'active';
      bool rebuilding = false;
      final details = <String>[];

      int j = i + 1;
      while (j < mdLines.length && mdLines[j].trim().isNotEmpty) {
        final sub = mdLines[j].trim();
        if (RegExp(r'^md\d+\s*:').hasMatch(sub)) break;
        final maskMatch = RegExp(r'\[([U_]+)\]').firstMatch(sub);
        if (maskMatch != null) {
          memberMask = maskMatch.group(1)!;
          if (memberMask.contains('_')) degraded = true;
        }
        if (sub.contains('recovery') ||
            sub.contains('resync') ||
            sub.contains('reshape')) {
          rebuilding = true;
          details.add(sub);
        }
        j++;
      }

      mdArrays.add(
        MdRaidArrayInfo(
          device: dev,
          level: level,
          state: state,
          memberMask: memberMask,
          degraded: degraded,
          rebuilding: rebuilding,
          detail: details.join(' · '),
        ),
      );
    }

    final zfsPools = <ZfsPoolInfo>[];
    for (final raw
        in const LineSplitter().convert(sections['ZFS']?.toString() ?? '')) {
      final line = raw.trim();
      if (line.isEmpty || line.toLowerCase().contains('no pools available')) {
        continue;
      }
      final cols = line.split(RegExp(r'\s+'));
      if (cols.length < 6) continue;
      zfsPools.add(
        ZfsPoolInfo(
          name: cols[0],
          size: cols[1],
          alloc: cols[2],
          free: cols[3],
          cap: cols[4],
          health: cols[5],
        ),
      );
    }

    final smartDisks = <SmartDiskHealthInfo>[];
    for (final raw
        in const LineSplitter().convert(sections['SMART']?.toString() ?? '')) {
      final line = raw.trim();
      if (!line.startsWith('SMART|')) continue;
      final parts = line.split('|');
      if (parts.length < 3) continue;
      final dev = parts[1].trim();
      final msg = parts.sublist(2).join('|').trim();
      final upper = msg.toUpperCase();
      final passed = upper.contains('PASSED') || upper.contains(': OK');
      final failed = upper.contains('FAILED') || upper.contains('FAILING');
      smartDisks.add(
        SmartDiskHealthInfo(
          device: dev,
          status: passed ? 'PASSED' : (failed ? 'FAILED' : msg),
          passed: passed,
          failed: failed,
        ),
      );
    }

    final data = StorageHealthData(
      mdArrays: mdArrays,
      zfsPools: zfsPools,
      smartDisks: smartDisks,
    );
    if (data.totalItems == 0) {
      return ModuleInspectionResult.notDetected('storage_health');
    }

    final alerts = <ModuleAlert>[];
    for (final a in mdArrays) {
      if (a.degraded) {
        alerts.add(
          ModuleAlert(
            key: 'raid:${a.device}',
            message:
                'RAID ${a.device} (${a.level}) DEGRADADO [${a.memberMask.isEmpty ? a.state : a.memberMask}]',
            isCritical: true,
          ),
        );
      } else if (a.rebuilding) {
        alerts.add(
          ModuleAlert(
            key: 'raid:${a.device}:rebuild',
            message: 'RAID ${a.device} reconstruyendo (${a.detail})',
            isCritical: false,
          ),
        );
      }
    }

    for (final z in zfsPools) {
      if (!z.isHealthy) {
        alerts.add(
          ModuleAlert(
            key: 'zfs:${z.name}',
            message: 'Pool ZFS "${z.name}" en estado ${z.health} (${z.cap})',
            isCritical: !z.isDegraded,
          ),
        );
      }
    }

    for (final d in smartDisks) {
      if (d.failed) {
        alerts.add(
          ModuleAlert(
            key: 'smart:${d.device}',
            message: 'SMART FAILED en disco físico ${d.device}',
            isCritical: true,
          ),
        );
      } else if (!d.passed) {
        alerts.add(
          ModuleAlert(
            key: 'smart:${d.device}',
            message: 'Estado SMART anómalo en ${d.device}: ${d.status}',
            isCritical: false,
          ),
        );
      }
    }

    final health = alerts.any((a) => a.isCritical)
        ? ModuleHealth.critical
        : (alerts.isNotEmpty ? ModuleHealth.warning : ModuleHealth.healthy);

    final parts = <String>[];
    if (mdArrays.isNotEmpty) parts.add('${mdArrays.length} RAID');
    if (zfsPools.isNotEmpty) parts.add('${zfsPools.length} ZFS');
    if (smartDisks.isNotEmpty) parts.add('${smartDisks.length} SMART');

    return ModuleInspectionResult(
      moduleId: 'storage_health',
      detected: true,
      collectedAt: DateTime.now(),
      health: health,
      summary: alerts.isEmpty
          ? '${parts.join(' · ')} OK'
          : '${alerts.length} incidencia(s) · ${parts.join(' · ')}',
      alerts: alerts,
      data: data,
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is StorageHealthData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? StorageHealthData.fromJson(raw) : null;
}

// ─────────────────────────────── LINUX APPS ───────────────────────────────

class LinuxAppsInspector extends CoreModuleInspector {
  const LinuxAppsInspector();

  @override
  String get id => 'linux_apps';
  @override
  String get name => 'Apps y Servicios Fijados';
  @override
  String get category => 'Servicios';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    final pinned = server.pinnedServices
        .map((e) => e.trim().replaceAll(RegExp(r'[^a-zA-Z0-9@._:-]'), ''))
        .where((e) => e.isNotEmpty)
        .join(' ');

    final script = '''
check_app() {
  label="\$1"; catg="\$2"; unit="\$3"
  uf_state=\$(systemctl list-unit-files "\${unit}.service" --no-legend --no-pager 2>/dev/null | awk 'NR==1 {print \$2}')
  [ "\$uf_state" = "alias" ] && return
  if [ -n "\$uf_state" ] || systemctl status "\$unit" >/dev/null 2>&1; then
    st=\$(systemctl is-active "\$unit" 2>/dev/null || true); [ -z "\$st" ] && st=inactive
    en=\$(systemctl is-enabled "\$unit" 2>/dev/null || true); [ -z "\$en" ] && en=disabled
    if [ "\$st" = "active" ] || [ "\$st" = "activating" ] || [ "\$st" = "failed" ] || [ "\$en" = "enabled" ]; then
      echo "APP|\$label|\$catg|\$unit|\$st"
    fi
  fi
}
check_app "Emby Server" "Multimedia" "emby-server"
check_app "Jellyfin" "Multimedia" "jellyfin"
check_app "Plex Media Server" "Multimedia" "plexmediaserver"
check_app "aMule Daemon" "Descargas" "amuled"
check_app "aMule Daemon" "Descargas" "amule-daemon"
check_app "ZoneMinder" "Videovigilancia" "zoneminder"
check_app "MariaDB" "Base de datos" "mariadb"
check_app "MySQL" "Base de datos" "mysql"
check_app "PostgreSQL" "Base de datos" "postgresql"
check_app "Redis" "Base de datos" "redis-server"
check_app "Fail2Ban" "Seguridad" "fail2ban"
check_app "UFW Firewall" "Seguridad" "ufw"
for custom in $pinned; do
  st=\$(systemctl is-active "\$custom" 2>/dev/null || echo unknown)
  echo "APP|\$custom|Fijado|\$custom|\$st"
done
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    final seen = <String>{};
    final apps = <DetectedAppEntry>[];

    for (final line in const LineSplitter().convert(output)) {
      if (!line.startsWith('APP|')) continue;
      final parts = line.split('|');
      if (parts.length < 5) continue;
      final unit = parts[3].trim();
      if (unit.isEmpty || seen.contains(unit)) continue;
      seen.add(unit);
      apps.add(
        DetectedAppEntry(
          name: parts[1].trim(),
          category: parts[2].trim(),
          serviceName: unit,
          status: parts[4].trim(),
        ),
      );
    }

    if (apps.isEmpty) {
      return ModuleInspectionResult.notDetected('linux_apps');
    }

    final down = apps.where((a) => !a.isActive).toList();
    return ModuleInspectionResult(
      moduleId: 'linux_apps',
      detected: true,
      collectedAt: DateTime.now(),
      health: down.isEmpty ? ModuleHealth.healthy : ModuleHealth.warning,
      summary: '${apps.length - down.length}/${apps.length} activas',
      alerts: down
          .map(
            (a) => ModuleAlert(
              key: 'service:${a.serviceName}',
              message: '${a.name} (${a.status})',
              isCritical: false,
            ),
          )
          .toList(),
      data: apps,
    );
  }

  @override
  Object? encodeData(Object? data) => data is List<DetectedAppEntry>
      ? data.map((a) => a.toJson()).toList()
      : null;

  @override
  Object? decodeData(Object? raw) => raw is List<dynamic>
      ? raw
          .whereType<Map<String, dynamic>>()
          .map(DetectedAppEntry.fromJson)
          .toList()
      : null;
}
