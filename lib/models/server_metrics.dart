class DiskUsage {
  const DiskUsage({
    required this.filesystem,
    required this.size,
    required this.used,
    required this.available,
    required this.usedPercent,
    required this.mountPoint,
    this.sizeBytes = 0,
    this.usedBytes = 0,
    this.availableBytes = 0,
    this.inodesTotal = 0,
    this.inodesUsed = 0,
    this.inodesUsedPercent,
    this.isReadOnly = false,
  });

  final String filesystem;
  final String size;
  final String used;
  final String available;
  final double usedPercent;
  final String mountPoint;
  final int sizeBytes;
  final int usedBytes;
  final int availableBytes;
  final int inodesTotal;
  final int inodesUsed;
  final double? inodesUsedPercent;
  final bool isReadOnly;

  Map<String, dynamic> toJson() => {
        'filesystem': filesystem,
        'size': size,
        'used': used,
        'available': available,
        'usedPercent': usedPercent,
        'mountPoint': mountPoint,
        'sizeBytes': sizeBytes,
        'usedBytes': usedBytes,
        'availableBytes': availableBytes,
        'inodesTotal': inodesTotal,
        'inodesUsed': inodesUsed,
        if (inodesUsedPercent != null) 'inodesUsedPercent': inodesUsedPercent,
        'isReadOnly': isReadOnly,
      };

  factory DiskUsage.fromJson(Map<String, dynamic> json) => DiskUsage(
        filesystem: (json['filesystem'] as String?) ?? '',
        size: (json['size'] as String?) ?? '',
        used: (json['used'] as String?) ?? '',
        available: (json['available'] as String?) ?? '',
        usedPercent: (json['usedPercent'] as num?)?.toDouble() ?? 0,
        mountPoint: (json['mountPoint'] as String?) ?? '',
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        usedBytes: (json['usedBytes'] as num?)?.toInt() ?? 0,
        availableBytes: (json['availableBytes'] as num?)?.toInt() ?? 0,
        inodesTotal: (json['inodesTotal'] as num?)?.toInt() ?? 0,
        inodesUsed: (json['inodesUsed'] as num?)?.toInt() ?? 0,
        inodesUsedPercent: (json['inodesUsedPercent'] as num?)?.toDouble(),
        isReadOnly: (json['isReadOnly'] as bool?) ?? false,
      );
}

/// Sitio web descubierto automáticamente en el VPS (Nginx, Apache, Caddy y/o Let's Encrypt).
class DiscoveredWebsite {
  const DiscoveredWebsite({
    required this.domain,
    required this.url,
    required this.hasTls,
    this.sources = const [],
  });

  final String domain;
  final String url;
  final bool hasTls;
  final List<String> sources;

  Map<String, dynamic> toJson() => {
        'domain': domain,
        'url': url,
        'hasTls': hasTls,
        'sources': sources,
      };

  factory DiscoveredWebsite.fromJson(Map<String, dynamic> json) =>
      DiscoveredWebsite(
        domain: (json['domain'] as String?) ?? '',
        url: (json['url'] as String?) ?? '',
        hasTls: (json['hasTls'] as bool?) ?? false,
        sources: (json['sources'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class NetworkInterfaceInfo {
  const NetworkInterfaceInfo({
    required this.name,
    required this.ipAddress,
    this.rxBytes = 0,
    this.txBytes = 0,
  });

  final String name;
  final String ipAddress;
  final int rxBytes;
  final int txBytes;

  Map<String, dynamic> toJson() => {
        'name': name,
        'ipAddress': ipAddress,
        'rxBytes': rxBytes,
        'txBytes': txBytes,
      };

  factory NetworkInterfaceInfo.fromJson(Map<String, dynamic> json) =>
      NetworkInterfaceInfo(
        name: (json['name'] as String?) ?? '',
        ipAddress: (json['ipAddress'] as String?) ?? '',
        rxBytes: (json['rxBytes'] as num?)?.toInt() ?? 0,
        txBytes: (json['txBytes'] as num?)?.toInt() ?? 0,
      );
}

enum UnattendedUpgradesStatus {
  active,
  inactive,
  notInstalled,
  unknown;

  String get label {
    switch (this) {
      case UnattendedUpgradesStatus.active:
        return 'Activo';
      case UnattendedUpgradesStatus.inactive:
        return 'Inactivo';
      case UnattendedUpgradesStatus.notInstalled:
        return 'No instalado';
      case UnattendedUpgradesStatus.unknown:
        return 'No detectado';
    }
  }
}

class ServerMetrics {
  const ServerMetrics({
    required this.collectedAt,
    required this.latencyMs,
    required this.hostname,
    required this.osPrettyName,
    required this.kernel,
    required this.architecture,
    required this.uptimeHuman,
    required this.load1,
    required this.load5,
    required this.load15,
    required this.cpuCores,
    required this.cpuUsagePercent,
    required this.memTotalMb,
    required this.memUsedMb,
    required this.swapTotalMb,
    required this.swapUsedMb,
    required this.disks,
    required this.networkInterfaces,
    this.failedServicesCount = 0,
    this.updatesAvailable,
    this.unattendedUpgradesStatus = UnattendedUpgradesStatus.unknown,
    this.lastSystemUpdateAt,
    this.uptimeSeconds,
    this.rebootRequired = false,
    this.pendingKernel,
    this.updatesBySuite = const {},
    this.notableUpdatePackages = const [],
    this.sampleUpdatePackages = const [],
    this.unattendedOrigins = const [],
    this.processCounts = const {},
    this.discoveredWebsites = const [],
  });

  final DateTime collectedAt;
  final int latencyMs;
  final String hostname;
  final String osPrettyName;
  final String kernel;
  final String architecture;
  final String uptimeHuman;
  final double load1;
  final double load5;
  final double load15;
  final int cpuCores;
  final double cpuUsagePercent;
  final int memTotalMb;
  final int memUsedMb;
  final int swapTotalMb;
  final int swapUsedMb;
  final List<DiskUsage> disks;
  final List<NetworkInterfaceInfo> networkInterfaces;
  final int failedServicesCount;
  final int? updatesAvailable;
  final UnattendedUpgradesStatus unattendedUpgradesStatus;
  final DateTime? lastSystemUpdateAt;
  final int? uptimeSeconds;
  final bool rebootRequired;
  final String? pendingKernel;
  final Map<String, int> updatesBySuite;
  final List<String> notableUpdatePackages;
  final List<String> sampleUpdatePackages;
  final List<String> unattendedOrigins;
  /// Conteos observados en este barrido SSH para cada proceso supervisado (`ruleId -> instancias`).
  final Map<String, int> processCounts;

  /// Webs descubiertas automáticamente en Nginx/Apache/Caddy/Let's Encrypt del VPS.
  final List<DiscoveredWebsite> discoveredWebsites;

  Map<String, dynamic> toJson() => {
        'collectedAt': collectedAt.toUtc().toIso8601String(),
        'latencyMs': latencyMs,
        'hostname': hostname,
        'osPrettyName': osPrettyName,
        'kernel': kernel,
        'architecture': architecture,
        'uptimeHuman': uptimeHuman,
        'load1': load1,
        'load5': load5,
        'load15': load15,
        'cpuCores': cpuCores,
        'cpuUsagePercent': cpuUsagePercent,
        'memTotalMb': memTotalMb,
        'memUsedMb': memUsedMb,
        'swapTotalMb': swapTotalMb,
        'swapUsedMb': swapUsedMb,
        'disks': disks.map((d) => d.toJson()).toList(),
        'networkInterfaces': networkInterfaces.map((n) => n.toJson()).toList(),
        'failedServicesCount': failedServicesCount,
        if (updatesAvailable != null) 'updatesAvailable': updatesAvailable,
        'unattendedUpgradesStatus': unattendedUpgradesStatus.name,
        if (lastSystemUpdateAt != null)
          'lastSystemUpdateAt': lastSystemUpdateAt!.toUtc().toIso8601String(),
        if (uptimeSeconds != null) 'uptimeSeconds': uptimeSeconds,
        'rebootRequired': rebootRequired,
        if (pendingKernel != null) 'pendingKernel': pendingKernel,
        'updatesBySuite': updatesBySuite,
        'notableUpdatePackages': notableUpdatePackages,
        'sampleUpdatePackages': sampleUpdatePackages,
        'unattendedOrigins': unattendedOrigins,
        'processCounts': processCounts,
        'discoveredWebsites':
            discoveredWebsites.map((w) => w.toJson()).toList(),
      };

  factory ServerMetrics.fromJson(Map<String, dynamic> json) {
    final statusName = (json['unattendedUpgradesStatus'] as String?) ?? '';
    final uaStatus = UnattendedUpgradesStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => UnattendedUpgradesStatus.unknown,
    );
    return ServerMetrics(
      collectedAt:
          DateTime.tryParse((json['collectedAt'] as String?) ?? '')?.toLocal() ??
              DateTime.now(),
      latencyMs: (json['latencyMs'] as num?)?.toInt() ?? 0,
      hostname: (json['hostname'] as String?) ?? '',
      osPrettyName: (json['osPrettyName'] as String?) ?? '',
      kernel: (json['kernel'] as String?) ?? '',
      architecture: (json['architecture'] as String?) ?? '',
      uptimeHuman: (json['uptimeHuman'] as String?) ?? '',
      load1: (json['load1'] as num?)?.toDouble() ?? 0,
      load5: (json['load5'] as num?)?.toDouble() ?? 0,
      load15: (json['load15'] as num?)?.toDouble() ?? 0,
      cpuCores: (json['cpuCores'] as num?)?.toInt() ?? 1,
      cpuUsagePercent: (json['cpuUsagePercent'] as num?)?.toDouble() ?? 0,
      memTotalMb: (json['memTotalMb'] as num?)?.toInt() ?? 0,
      memUsedMb: (json['memUsedMb'] as num?)?.toInt() ?? 0,
      swapTotalMb: (json['swapTotalMb'] as num?)?.toInt() ?? 0,
      swapUsedMb: (json['swapUsedMb'] as num?)?.toInt() ?? 0,
      disks: (json['disks'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DiskUsage.fromJson)
          .toList(),
      networkInterfaces:
          (json['networkInterfaces'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(NetworkInterfaceInfo.fromJson)
              .toList(),
      failedServicesCount: (json['failedServicesCount'] as num?)?.toInt() ?? 0,
      updatesAvailable: (json['updatesAvailable'] as num?)?.toInt(),
      unattendedUpgradesStatus: uaStatus,
      lastSystemUpdateAt: json['lastSystemUpdateAt'] != null
          ? DateTime.tryParse(json['lastSystemUpdateAt'] as String)?.toLocal()
          : null,
      uptimeSeconds: (json['uptimeSeconds'] as num?)?.toInt(),
      rebootRequired: (json['rebootRequired'] as bool?) ?? false,
      pendingKernel: json['pendingKernel'] as String?,
      updatesBySuite: (json['updatesBySuite'] as Map<String, dynamic>? ?? const {})
          .map((k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0)),
      notableUpdatePackages:
          (json['notableUpdatePackages'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toList(),
      sampleUpdatePackages:
          (json['sampleUpdatePackages'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toList(),
      unattendedOrigins:
          (json['unattendedOrigins'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toList(),
      processCounts: (json['processCounts'] as Map<String, dynamic>? ?? const {})
          .map((k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0)),
      discoveredWebsites:
          (json['discoveredWebsites'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(DiscoveredWebsite.fromJson)
              .toList(),
    );
  }

  int? get uptimeDays =>
      uptimeSeconds != null ? (uptimeSeconds! ~/ 86400) : null;

  bool get hasNewerKernel =>
      pendingKernel != null &&
      pendingKernel!.isNotEmpty &&
      pendingKernel != kernel;

  bool get needsReboot => rebootRequired || hasNewerKernel;

  bool get unattendedIncludesUpdates => unattendedOrigins.any((origin) {
        final low = origin.toLowerCase();
        return low.contains('-updates') || low.contains('label=debian,');
      });

  int get securityUpdatesCount {
    int total = 0;
    for (final e in updatesBySuite.entries) {
      if (e.key.toLowerCase().contains('security')) {
        total += e.value;
      }
    }
    return total;
  }

  int get regularUpdatesCount {
    int total = 0;
    for (final e in updatesBySuite.entries) {
      final k = e.key.toLowerCase();
      if (k.contains('updates') && !k.contains('security')) {
        total += e.value;
      }
    }
    return total;
  }

  int get thirdPartyUpdatesCount {
    int total = 0;
    for (final e in updatesBySuite.entries) {
      final k = e.key.toLowerCase();
      if (!k.contains('updates') && !k.contains('security')) {
        total += e.value;
      }
    }
    return total;
  }

  bool get hasUpdateExplanation => (updatesAvailable ?? 0) > 0 || needsReboot;

  /// Construye una explicación clara y natural en español sobre por qué hay
  /// actualizaciones o un reinicio pendiente en este servidor.
  String buildUpdateSummarySentence(String serverLabel) {
    final count = updatesAvailable ?? 0;
    if (count == 0 && needsReboot) {
      final kPart = hasNewerKernel
          ? 'tiene el nuevo kernel $pendingKernel instalado (activo: $kernel)'
          : 'requiere reiniciar tras actualizaciones';
      final upPart =
          uptimeDays != null ? ' y lleva ${uptimeDays}d sin reiniciar' : '';
      return '$serverLabel ($osPrettyName) está al día en paquetes, pero $kPart$upPart.';
    }

    final details = <String>[];
    if (updatesBySuite.isNotEmpty) {
      final topSuite = updatesBySuite.entries
          .reduce((a, b) => a.value >= b.value ? a : b);
      final topName = topSuite.key;
      final isMostlyUpdates =
          topName.toLowerCase().contains('updates') &&
          !topName.toLowerCase().contains('security') &&
          topSuite.value * 2 >= count;

      if (isMostlyUpdates &&
          unattendedUpgradesStatus == UnattendedUpgradesStatus.active &&
          !unattendedIncludesUpdates) {
        details.add(
          'la mayoría de $topName, ya que unattended-upgrades solo aplica parches de seguridad',
        );
      } else if (thirdPartyUpdatesCount > 0 &&
          thirdPartyUpdatesCount * 2 >= count &&
          unattendedUpgradesStatus == UnattendedUpgradesStatus.active) {
        details.add(
          'la mayoría procedentes de repositorios externos/PPA excluidos por defecto en unattended-upgrades',
        );
      } else {
        details.add('origen principal: $topName (${topSuite.value})');
      }
    } else if (unattendedUpgradesStatus ==
        UnattendedUpgradesStatus.notInstalled) {
      details.add('unattended-upgrades no está instalado');
    } else if (unattendedUpgradesStatus == UnattendedUpgradesStatus.inactive) {
      details.add('unattended-upgrades está desactivado');
    }

    final highlighted = notableUpdatePackages.isNotEmpty
        ? notableUpdatePackages.take(5).join('/')
        : (sampleUpdatePackages.isNotEmpty
            ? sampleUpdatePackages.take(4).join(', ')
            : '');
    if (highlighted.isNotEmpty) {
      details.add(
        notableUpdatePackages.isNotEmpty
            ? 'incluye $highlighted'
            : 'entre otros: $highlighted',
      );
    }

    if (hasNewerKernel) {
      details.add('nuevo kernel $pendingKernel');
    } else if (rebootRequired) {
      details.add('requiere reinicio');
    }

    final suffix = details.isEmpty ? '' : ' (${details.join('; ')})';
    return '$serverLabel ($osPrettyName): tiene $count paquete(s) a actualizar$suffix.';
  }

  /// Lista de razones concretas (bullets) para el diálogo de explicación.
  List<String> buildUpdateReasons() {
    final reasons = <String>[];
    final count = updatesAvailable ?? 0;

    if (count > 0) {
      if (unattendedUpgradesStatus == UnattendedUpgradesStatus.active) {
        if (regularUpdatesCount > 0 && !unattendedIncludesUpdates) {
          reasons.add(
            'unattended-upgrades está activo, pero su configuración solo cubre parches de seguridad (*-security) y excluye $regularUpdatesCount paquete(s) de actualizaciones generales (*-updates).',
          );
        }
        if (thirdPartyUpdatesCount > 0) {
          reasons.add(
            'Hay $thirdPartyUpdatesCount paquete(s) de repositorios externos o PPAs, que unattended-upgrades omite por defecto por precaución.',
          );
        }
        if (securityUpdatesCount > 0) {
          reasons.add(
            'Hay $securityUpdatesCount paquete(s) de seguridad recientes pendientes de la próxima ejecución programada de apt-daily-upgrade (o retenidos por actualización escalonada).',
          );
        }
        if (reasons.isEmpty) {
          reasons.add(
            'unattended-upgrades está activo; estos paquetes esperan la próxima ventana diaria o pertenecen a orígenes no incluidos en su lista blanca.',
          );
        }
      } else if (unattendedUpgradesStatus ==
          UnattendedUpgradesStatus.inactive) {
        reasons.add(
          'unattended-upgrades está instalado pero inactivo/deshabilitado, por lo que las actualizaciones deben aplicarse manualmente.',
        );
      } else if (unattendedUpgradesStatus ==
          UnattendedUpgradesStatus.notInstalled) {
        reasons.add(
          'Este servidor no tiene unattended-upgrades instalado; los paquetes se acumulan hasta ejecutar una actualización manual.',
        );
      }
    }

    if (needsReboot) {
      final kText = hasNewerKernel
          ? 'Se instaló el kernel $pendingKernel pero sigue activo $kernel'
          : 'El sistema solicita reiniciar tras aplicar actualizaciones críticas';
      final upText = uptimeDays != null
          ? ' (lleva ${uptimeDays}d encendido; unattended-upgrades no reinicia automáticamente por defecto).'
          : ' (unattended-upgrades no reinicia automáticamente por defecto).';
      reasons.add('$kText$upText');
    }

    final days = daysSinceLastUpdate;
    if (days != null && days >= 30) {
      reasons.add(
        'Han pasado $days días desde la última actualización de paquetes registrada en el sistema.',
      );
    }

    return reasons;
  }

  int? get daysSinceLastUpdate {
    if (lastSystemUpdateAt == null) return null;
    final days = collectedAt.difference(lastSystemUpdateAt!).inDays;
    return days < 0 ? 0 : days;
  }

  double get memUsedPercent =>
      memTotalMb > 0 ? (memUsedMb / memTotalMb * 100).clamp(0, 100) : 0;

  double get swapUsedPercent =>
      swapTotalMb > 0 ? (swapUsedMb / swapTotalMb * 100).clamp(0, 100) : 0;

  double get maxDiskPercent {
    if (disks.isEmpty) return 0;
    return disks
        .map((d) => d.usedPercent)
        .reduce((a, b) => a > b ? a : b);
  }

  bool get hasCriticalAlert =>
      maxDiskPercent >= 92 ||
      memUsedPercent >= 95 ||
      failedServicesCount > 0;

  bool get hasWarningAlert =>
      !hasCriticalAlert &&
      (maxDiskPercent >= 82 || memUsedPercent >= 85 || cpuUsagePercent >= 85);
}
