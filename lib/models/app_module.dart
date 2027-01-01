class WebServerSnapshot {
  const WebServerSnapshot({
    required this.engine,
    required this.serviceName,
    required this.serviceActive,
    required this.configValid,
    required this.configMessage,
    required this.enabledSites,
  });

  final String engine; // Apache / Nginx
  final String serviceName;
  final bool serviceActive;
  final bool configValid;
  final String configMessage;
  final List<String> enabledSites;
}

class WireGuardPeer {
  const WireGuardPeer({
    required this.interfaceName,
    required this.publicKey,
    required this.endpoint,
    required this.allowedIps,
    required this.latestHandshakeEpoch,
    required this.rxBytes,
    required this.txBytes,
  });

  final String interfaceName;
  final String publicKey;
  final String endpoint;
  final String allowedIps;
  final int latestHandshakeEpoch;
  final int rxBytes;
  final int txBytes;

  bool get isRecentlyActive {
    if (latestHandshakeEpoch <= 0) return false;
    final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - latestHandshakeEpoch;
    return age < 180; // < 3 minutos
  }

  String get shortKey =>
      publicKey.length > 14 ? '${publicKey.substring(0, 12)}…' : publicKey;

  Map<String, dynamic> toJson() => {
        'interfaceName': interfaceName,
        'publicKey': publicKey,
        'endpoint': endpoint,
        'allowedIps': allowedIps,
        'latestHandshakeEpoch': latestHandshakeEpoch,
        'rxBytes': rxBytes,
        'txBytes': txBytes,
      };

  factory WireGuardPeer.fromJson(Map<String, dynamic> json) => WireGuardPeer(
        interfaceName: (json['interfaceName'] as String?) ?? '',
        publicKey: (json['publicKey'] as String?) ?? '',
        endpoint: (json['endpoint'] as String?) ?? '',
        allowedIps: (json['allowedIps'] as String?) ?? '',
        latestHandshakeEpoch:
            (json['latestHandshakeEpoch'] as num?)?.toInt() ?? 0,
        rxBytes: (json['rxBytes'] as num?)?.toInt() ?? 0,
        txBytes: (json['txBytes'] as num?)?.toInt() ?? 0,
      );
}

class WireGuardSnapshot {
  const WireGuardSnapshot({
    required this.interfaces,
    required this.peers,
  });

  final List<String> interfaces;
  final List<WireGuardPeer> peers;

  Map<String, dynamic> toJson() => {
        'interfaces': interfaces,
        'peers': peers.map((p) => p.toJson()).toList(),
      };

  factory WireGuardSnapshot.fromJson(Map<String, dynamic> json) =>
      WireGuardSnapshot(
        interfaces: (json['interfaces'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        peers: (json['peers'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(WireGuardPeer.fromJson)
            .toList(),
      );
}

class MailServerSnapshot {
  const MailServerSnapshot({
    required this.detectedStack,
    required this.services,
    required this.queueCount,
    required this.vmailUsage,
  });

  final String detectedStack;
  final Map<String, String> services; // service -> state
  final int queueCount;
  final String? vmailUsage;
}

class DockerContainerInfo {
  const DockerContainerInfo({
    required this.id,
    required this.name,
    required this.image,
    required this.status,
    required this.state,
    required this.ports,
  });

  final String id;
  final String name;
  final String image;
  final String status;
  final String state;
  final String ports;

  bool get isRunning => state.toLowerCase() == 'running';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'image': image,
        'status': status,
        'state': state,
        'ports': ports,
      };

  factory DockerContainerInfo.fromJson(Map<String, dynamic> json) =>
      DockerContainerInfo(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        image: (json['image'] as String?) ?? '',
        status: (json['status'] as String?) ?? '',
        state: (json['state'] as String?) ?? '',
        ports: (json['ports'] as String?) ?? '',
      );
}

class DetectedAppEntry {
  const DetectedAppEntry({
    required this.name,
    required this.category,
    required this.serviceName,
    required this.status,
    this.details,
  });

  final String name;
  final String category;
  final String serviceName;
  final String status;
  final String? details;

  bool get isActive => status == 'active';

  Map<String, dynamic> toJson() => {
        'name': name,
        'category': category,
        'serviceName': serviceName,
        'status': status,
        if (details != null) 'details': details,
      };

  factory DetectedAppEntry.fromJson(Map<String, dynamic> json) =>
      DetectedAppEntry(
        name: (json['name'] as String?) ?? '',
        category: (json['category'] as String?) ?? '',
        serviceName: (json['serviceName'] as String?) ?? '',
        status: (json['status'] as String?) ?? '',
        details: json['details'] as String?,
      );
}

class ServerApplicationsSnapshot {
  const ServerApplicationsSnapshot({
    required this.collectedAt,
    this.webServers = const [],
    this.wireGuard,
    this.mailServer,
    this.dockerContainers = const [],
    this.dockerAvailable = false,
    this.otherApps = const [],
  });

  final DateTime collectedAt;
  final List<WebServerSnapshot> webServers;
  final WireGuardSnapshot? wireGuard;
  final MailServerSnapshot? mailServer;
  final List<DockerContainerInfo> dockerContainers;
  final bool dockerAvailable;
  final List<DetectedAppEntry> otherApps;

  bool get isEmpty =>
      webServers.isEmpty &&
      wireGuard == null &&
      mailServer == null &&
      !dockerAvailable &&
      otherApps.isEmpty;
}
