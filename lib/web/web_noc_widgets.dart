import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'web_api_client.dart';

class WebPalette {
  static const Color canvas = Color(0xFF080A0F);
  static const Color panel = Color(0xFF11151E);
  static const Color border = Color(0x18FFFFFF);
  static const Color green = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color red = Color(0xFFEF4444);
  static const Color blue = Color(0xFF3B82F6);
  static const Color cyan = Color(0xFF38BDF8);
  static const Color violet = Color(0xFF8B5CF6);
}

class WebModuleMeta {
  const WebModuleMeta({
    required this.id,
    required this.name,
    required this.category,
    required this.description,
    required this.icon,
    required this.color,
  });

  final String id;
  final String name;
  final String category;
  final String description;
  final IconData icon;
  final Color color;
}

const List<WebModuleMeta> kWebModulesCatalog = [
  WebModuleMeta(
    id: 'nginx',
    name: 'Nginx',
    category: 'Web',
    description: 'Proxy inverso, sitios activos, validación nginx -t y estado.',
    icon: Icons.public,
    color: Color(0xFF10B981),
  ),
  WebModuleMeta(
    id: 'apache',
    name: 'Apache HTTP',
    category: 'Web',
    description: 'VirtualHosts, módulos activos y validación apachectl.',
    icon: Icons.language,
    color: Color(0xFFF97316),
  ),
  WebModuleMeta(
    id: 'letsencrypt',
    name: 'Let\'s Encrypt',
    category: 'SSL/TLS',
    description: 'Certificados Certbot, días restantes y renovaciones.',
    icon: Icons.verified_user_outlined,
    color: Color(0xFF38BDF8),
  ),
  WebModuleMeta(
    id: 'mail',
    name: 'Correo (Postfix/Dovecot)',
    category: 'Correo',
    description: 'Servicios SMTP/IMAP, cola mailq y buzones /var/vmail.',
    icon: Icons.mail_outline,
    color: Color(0xFF818CF8),
  ),
  WebModuleMeta(
    id: 'fail2ban',
    name: 'Fail2Ban',
    category: 'Seguridad',
    description: 'Jails activas, IPs baneadas y detección de ataques lentos.',
    icon: Icons.shield_outlined,
    color: Color(0xFFEF4444),
  ),
  WebModuleMeta(
    id: 'ssh_access',
    name: 'Seguridad y Acceso SSH',
    category: 'Seguridad',
    description:
        'Reglas de bloqueo en /etc/hosts.deny (sshd: ALL), hosts.allow, firewall y sshd_config.',
    icon: Icons.security,
    color: Color(0xFF14B8A6),
  ),
  WebModuleMeta(
    id: 'exposed_ports',
    name: 'Puertos Expuestos',
    category: 'Seguridad',
    description:
        'Analiza puertos públicos vs locales y alerta sobre servicios críticos expuestos (DB, Redis, Docker API…).',
    icon: Icons.radar,
    color: Color(0xFF0EA5E9),
  ),
  WebModuleMeta(
    id: 'auth_audit',
    name: 'Auditoría de Accesos y Sistema',
    category: 'Seguridad',
    description:
        'Sesiones SSH, UID 0, AppArmor/SELinux, auto-updates y bloqueo en 1 clic de atacantes con Fail2Ban.',
    icon: Icons.policy_outlined,
    color: Color(0xFF8B5CF6),
  ),
  WebModuleMeta(
    id: 'relays',
    name: 'Relays y Proxies',
    category: 'Red',
    description: 'coturn, ntfy, haproxy, caddy, mosquitto, cloudflared, tailscale.',
    icon: Icons.alt_route,
    color: Color(0xFF22D3EE),
  ),
  WebModuleMeta(
    id: 'wireguard',
    name: 'WireGuard VPN',
    category: 'VPN',
    description: 'Interfaces wg*, peers, último handshake y tráfico RX/TX.',
    icon: Icons.vpn_lock_outlined,
    color: Color(0xFFA855F7),
  ),
  WebModuleMeta(
    id: 'docker',
    name: 'Docker',
    category: 'Contenedores',
    description: 'Contenedores activos/detenidos, puertos, imágenes y salud.',
    icon: Icons.inventory_2_outlined,
    color: Color(0xFF3B82F6),
  ),
  WebModuleMeta(
    id: 'storage_health',
    name: 'Salud de Discos',
    category: 'Almacenamiento',
    description: 'Arrays RAID mdadm, pools ZFS y sensores SMART/temperatura.',
    icon: Icons.storage_outlined,
    color: Color(0xFFF59E0B),
  ),
  WebModuleMeta(
    id: 'logstalgia',
    name: 'Tráfico Live',
    category: 'Logs',
    description: 'Accesos web, correo y Fail2Ban en vivo sobre SSH.',
    icon: Icons.insights,
    color: Color(0xFFEC4899),
  ),
  WebModuleMeta(
    id: 'linux_apps',
    name: 'Apps Linux',
    category: 'Servicios',
    description: 'Bases de datos, UFW, Redis, Jellyfin y unidades fijadas.',
    icon: Icons.apps,
    color: Color(0xFF14B8A6),
  ),
];

WebModuleMeta webModuleMetaFor(String moduleId) {
  for (final m in kWebModulesCatalog) {
    if (m.id == moduleId) return m;
  }
  return WebModuleMeta(
    id: moduleId,
    name: moduleId,
    category: 'Módulo',
    description: 'Módulo detectado en el servidor.',
    icon: Icons.extension_outlined,
    color: WebPalette.cyan,
  );
}

String formatUptimeShort(int seconds) {
  if (seconds <= 0) return '—';
  final d = seconds ~/ 86400;
  final h = (seconds % 86400) ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  if (d > 0) return '${d}d ${h}h';
  if (h > 0) return '${h}h ${m}m';
  return '${m}m';
}

Color healthColorForScore(int score) {
  if (score >= 90) return WebPalette.green;
  if (score >= 70) return WebPalette.cyan;
  if (score >= 45) return WebPalette.amber;
  return WebPalette.red;
}

String healthLabelForScore(int score) {
  if (score >= 90) return 'EXCELENTE';
  if (score >= 70) return 'ESTABLE';
  if (score >= 45) return 'ATENCIÓN';
  return 'CRÍTICO';
}

class WebGlassCard extends StatelessWidget {
  const WebGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: WebPalette.panel.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor ?? WebPalette.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

class WebMetricBar extends StatelessWidget {
  const WebMetricBar({
    super.key,
    required this.label,
    required this.percent,
    required this.color,
    this.trailing,
  });

  final String label;
  final double percent;
  final Color color;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final p = percent.clamp(0.0, 100.0);
    final effectiveColor = p >= 90
        ? WebPalette.red
        : (p >= 78 ? WebPalette.amber : color);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: Colors.white70),
              ),
            ),
            Text(
              trailing ?? '${p.toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: effectiveColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: p / 100.0,
            minHeight: 5.5,
            backgroundColor: Colors.white10,
            valueColor: AlwaysStoppedAnimation<Color>(effectiveColor),
          ),
        ),
      ],
    );
  }
}

/// Vista Topología NOC interactiva para CucuSys Web (anillo central Salud Global + nodos orbitales).
class WebTopologyView extends StatelessWidget {
  const WebTopologyView({
    super.key,
    required this.servers,
    required this.runtime,
    required this.alerts,
    required this.health,
    required this.onSelectServer,
    this.onAddServer,
  });

  final List<Map<String, dynamic>> servers;
  final Map<String, dynamic> runtime;
  final List<Map<String, dynamic>> alerts;
  final Map<String, dynamic> health;
  final void Function(String serverId, {int initialTab}) onSelectServer;
  final VoidCallback? onAddServer;

  @override
  Widget build(BuildContext context) {
    final score = (health['score'] as num?)?.toInt() ?? 100;
    final onlineCount = (health['onlineCount'] as num?)?.toInt() ?? 0;
    final offlineCount = (health['offlineCount'] as num?)?.toInt() ?? 0;
    final avgCpu = (health['avgCpuPercent'] as num?)?.toDouble() ?? 0;

    if (servers.isEmpty) {
      return WebGlassCard(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.hub_outlined, size: 52, color: WebPalette.cyan),
              const SizedBox(height: 12),
              const Text(
                'Tu topología NOC está lista',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'Añade tu primer servidor Linux para visualizar nodos, módulos y salud en vivo.',
                style: TextStyle(color: Colors.white60, fontSize: 13),
              ),
              if (onAddServer != null) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onAddServer,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Añadir servidor'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return WebGlassCard(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          final canOrbit = w >= 720 && h >= 440 && servers.length <= 12;

          if (!canOrbit) {
            return _buildCompactTopology(
              score: score,
              onlineCount: onlineCount,
              offlineCount: offlineCount,
              avgCpu: avgCpu,
            );
          }

          final center = Offset(w / 2, h / 2);
          final cardW = servers.length <= 6 ? 214.0 : 192.0;
          final cardH = servers.length <= 6 ? 112.0 : 100.0;
          final rx = math.max(170.0, (w - cardW) / 2 - 22);
          final ry = math.max(135.0, (h - cardH) / 2 - 18);

          final nodePositions = <Offset>[];
          final nodeColors = <Color>[];
          for (var i = 0; i < servers.length; i++) {
            final angle = -math.pi / 2 + (2 * math.pi * i / servers.length);
            nodePositions.add(
              Offset(
                center.dx + rx * math.cos(angle),
                center.dy + ry * math.sin(angle),
              ),
            );
            final s = servers[i];
            final sid = s['id'] as String;
            final rt = runtime[sid] as Map<String, dynamic>? ?? const {};
            final paused = (s['monitoringPaused'] as bool?) ?? false;
            final isOnline = rt['isOnline'] as bool?;
            final srvAlerts =
                alerts.where((a) => a['serverId'] == sid).toList();
            final hasCrit = srvAlerts.any((a) => a['isCritical'] == true);
            nodeColors.add(
              paused
                  ? Colors.grey
                  : (isOnline == true
                      ? (hasCrit
                          ? WebPalette.red
                          : (srvAlerts.isNotEmpty
                              ? WebPalette.amber
                              : WebPalette.green))
                      : (isOnline == false
                          ? WebPalette.red
                          : Colors.white30)),
            );
          }

          return Stack(
            children: [
              // Fondo radial y conexiones
              Positioned.fill(
                child: CustomPaint(
                  painter: _TopologyCanvasPainter(
                    center: center,
                    nodes: nodePositions,
                    colors: nodeColors,
                    ringColor: healthColorForScore(score),
                  ),
                ),
              ),
              // Cabecera flotante ligera
              Positioned(
                left: 16,
                top: 12,
                child: Row(
                  children: [
                    const Icon(
                      Icons.radar,
                      size: 15,
                      color: WebPalette.cyan,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'TOPOLOGÍA NOC · ${servers.length} NODO(S)',
                      style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w700,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
              // Hub central: Anillo Salud Global 0-100
              Positioned(
                left: center.dx - 86,
                top: center.dy - 86,
                width: 172,
                height: 172,
                child: _GlobalHealthRingHub(
                  score: score,
                  onlineCount: onlineCount,
                  totalCount: servers.length,
                  alertsCount: alerts.length,
                  avgCpu: avgCpu,
                ),
              ),
              // Nodos orbitales de servidores
              for (var i = 0; i < servers.length; i++)
                Positioned(
                  left: (nodePositions[i].dx - cardW / 2)
                      .clamp(8.0, w - cardW - 8.0),
                  top: (nodePositions[i].dy - cardH / 2)
                      .clamp(34.0, h - cardH - 8.0),
                  width: cardW,
                  height: cardH,
                  child: _TopologyServerNodeCard(
                    server: servers[i],
                    rt: runtime[servers[i]['id']] as Map<String, dynamic>? ??
                        const {},
                    serverAlerts: alerts
                        .where((a) => a['serverId'] == servers[i]['id'])
                        .toList(),
                    accent: nodeColors[i],
                    onTap: () => onSelectServer(servers[i]['id'] as String),
                    onTapModules: () => onSelectServer(
                      servers[i]['id'] as String,
                      initialTab: 1,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCompactTopology({
    required int score,
    required int onlineCount,
    required int offlineCount,
    required double avgCpu,
  }) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Center(
          child: SizedBox(
            width: 168,
            height: 168,
            child: _GlobalHealthRingHub(
              score: score,
              onlineCount: onlineCount,
              totalCount: servers.length,
              alertsCount: alerts.length,
              avgCpu: avgCpu,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.center,
          children: [
            for (final s in servers)
              Builder(
                builder: (_) {
                  final sid = s['id'] as String;
                  final rt = runtime[sid] as Map<String, dynamic>? ?? const {};
                  final paused = (s['monitoringPaused'] as bool?) ?? false;
                  final isOnline = rt['isOnline'] as bool?;
                  final srvAlerts =
                      alerts.where((a) => a['serverId'] == sid).toList();
                  final hasCrit = srvAlerts.any((a) => a['isCritical'] == true);
                  final accent = paused
                      ? Colors.grey
                      : (isOnline == true
                          ? (hasCrit
                              ? WebPalette.red
                              : (srvAlerts.isNotEmpty
                                  ? WebPalette.amber
                                  : WebPalette.green))
                          : (isOnline == false
                              ? WebPalette.red
                              : Colors.white30));
                  return SizedBox(
                    width: 240,
                    height: 112,
                    child: _TopologyServerNodeCard(
                      server: s,
                      rt: rt,
                      serverAlerts: srvAlerts,
                      accent: accent,
                      onTap: () => onSelectServer(sid),
                      onTapModules: () =>
                          onSelectServer(sid, initialTab: 1),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}

class _TopologyCanvasPainter extends CustomPainter {
  const _TopologyCanvasPainter({
    required this.center,
    required this.nodes,
    required this.colors,
    required this.ringColor,
  });

  final Offset center;
  final List<Offset> nodes;
  final List<Color> colors;
  final Color ringColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.04)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    for (final r in [115.0, 195.0, 285.0]) {
      canvas.drawCircle(center, r, gridPaint);
    }

    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          ringColor.withValues(alpha: 0.14),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: 150));
    canvas.drawCircle(center, 150, glowPaint);

    for (var i = 0; i < nodes.length; i++) {
      final p = nodes[i];
      final c = colors[i];
      final linePaint = Paint()
        ..color = c.withValues(alpha: 0.32)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke;
      canvas.drawLine(center, p, linePaint);

      final dotPaint = Paint()..color = c.withValues(alpha: 0.8);
      final mid = Offset.lerp(center, p, 0.45)!;
      canvas.drawCircle(mid, 2.5, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TopologyCanvasPainter oldDelegate) => true;
}

class _GlobalHealthRingHub extends StatelessWidget {
  const _GlobalHealthRingHub({
    required this.score,
    required this.onlineCount,
    required this.totalCount,
    required this.alertsCount,
    required this.avgCpu,
  });

  final int score;
  final int onlineCount;
  final int totalCount;
  final int alertsCount;
  final double avgCpu;

  @override
  Widget build(BuildContext context) {
    final color = healthColorForScore(score);
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF0B101C),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.18),
            blurRadius: 24,
            spreadRadius: 2,
          ),
        ],
      ),
      child: CustomPaint(
        painter: _HealthRingPainter(score: score, color: color),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'SALUD GLOBAL',
                style: TextStyle(
                  fontSize: 9.5,
                  letterSpacing: 1.1,
                  color: Colors.white54,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '$score',
                style: TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                  color: color,
                ),
              ),
              Text(
                healthLabelForScore(score),
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.0,
                  fontWeight: FontWeight.w700,
                  color: color.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$onlineCount/$totalCount online · CPU ${avgCpu.toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 10, color: Colors.white60),
              ),
              if (alertsCount > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '$alertsCount alerta(s)',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: WebPalette.amber,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HealthRingPainter extends CustomPainter {
  const _HealthRingPainter({required this.score, required this.color});
  final int score;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 8;

    final track = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7;
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    final sweep = 2 * math.pi * (score.clamp(0, 100) / 100.0);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _HealthRingPainter oldDelegate) =>
      oldDelegate.score != score || oldDelegate.color != color;
}

class _TopologyServerNodeCard extends StatelessWidget {
  const _TopologyServerNodeCard({
    required this.server,
    required this.rt,
    required this.serverAlerts,
    required this.accent,
    required this.onTap,
    required this.onTapModules,
  });

  final Map<String, dynamic> server;
  final Map<String, dynamic> rt;
  final List<Map<String, dynamic>> serverAlerts;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback onTapModules;

  @override
  Widget build(BuildContext context) {
    final metrics = rt['metrics'] as Map<String, dynamic>?;
    final paused = (server['monitoringPaused'] as bool?) ?? false;
    final cpu = (metrics?['cpuUsagePercent'] as num?)?.toDouble() ?? 0;
    final memTotal = (metrics?['memTotalMb'] as num?)?.toDouble() ?? 0;
    final memUsed = (metrics?['memUsedMb'] as num?)?.toDouble() ?? 0;
    final memPct = memTotal > 0 ? (memUsed / memTotal * 100) : 0.0;
    final modResults = (rt['moduleResults'] as Map<String, dynamic>? ?? const {});
    final detectedMods = modResults.entries
        .where((e) => e.value is Map && (e.value as Map)['detected'] == true)
        .map((e) => e.key)
        .toList();

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF0E1422).withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: 0.12),
              blurRadius: 12,
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.circle, size: 8, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    (server['name'] as String?) ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                if (serverAlerts.isNotEmpty)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: WebPalette.red.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${serverAlerts.length}',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFFF87171),
                      ),
                    ),
                  ),
              ],
            ),
            Text(
              '${server['host']} · ${metrics?['latencyMs'] ?? '—'} ms',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: Colors.white54),
            ),
            const Spacer(),
            if (paused)
              const Text(
                'Pausado',
                style: TextStyle(fontSize: 10.5, color: Colors.white54),
              )
            else if (metrics != null)
              Row(
                children: [
                  _MiniStatPill(
                    label: 'CPU',
                    value: '${cpu.toStringAsFixed(0)}%',
                    color: WebPalette.cyan,
                  ),
                  const SizedBox(width: 6),
                  _MiniStatPill(
                    label: 'RAM',
                    value: '${memPct.toStringAsFixed(0)}%',
                    color: WebPalette.blue,
                  ),
                ],
              )
            else
              Text(
                (rt['lastError'] as String?) ?? 'Desconectado',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10, color: Color(0xFFF87171)),
              ),
            if (detectedMods.isNotEmpty) ...[
              const SizedBox(height: 5),
              GestureDetector(
                onTap: onTapModules,
                child: Row(
                  children: [
                    for (final mid in detectedMods.take(5))
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Tooltip(
                          message: webModuleMetaFor(mid).name,
                          child: Icon(
                            webModuleMetaFor(mid).icon,
                            size: 13,
                            color: webModuleMetaFor(mid).color,
                          ),
                        ),
                      ),
                    if (detectedMods.length > 5)
                      Text(
                        '+${detectedMods.length - 5}',
                        style: const TextStyle(
                          fontSize: 9.5,
                          color: Colors.white54,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MiniStatPill extends StatelessWidget {
  const _MiniStatPill({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$label $value',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

/// Catálogo global de los 11 módulos acoplables para CucuSys Web.
class WebModulesCatalogView extends StatelessWidget {
  const WebModulesCatalogView({
    super.key,
    required this.servers,
    required this.runtime,
    required this.alerts,
    required this.onSelectServer,
    this.onScanAll,
  });

  final List<Map<String, dynamic>> servers;
  final Map<String, dynamic> runtime;
  final List<Map<String, dynamic>> alerts;
  final void Function(String serverId, {int initialTab}) onSelectServer;
  final VoidCallback? onScanAll;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WebGlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Catálogo de Módulos Acoplables',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Autodetectados por SSH en tu flota Linux desde cucusys-server',
                      style: TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                  ],
                ),
              ),
              if (onScanAll != null)
                FilledButton.tonalIcon(
                  onPressed: onScanAll,
                  icon: const Icon(Icons.radar, size: 17),
                  label: const Text('Escanear módulos'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 1020
                  ? 3
                  : (constraints.maxWidth >= 640 ? 2 : 1);
              return GridView.builder(
                itemCount: kWebModulesCatalog.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisExtent: 205,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemBuilder: (context, i) {
                  final mod = kWebModulesCatalog[i];
                  final detectedServers = <Map<String, dynamic>>[];
                  for (final s in servers) {
                    final sid = s['id'] as String;
                    final rt = runtime[sid] as Map<String, dynamic>? ?? const {};
                    final mr = rt['moduleResults'] as Map<String, dynamic>? ??
                        const {};
                    final m = mr[mod.id] as Map<String, dynamic>?;
                    if (m != null && m['detected'] == true) {
                      detectedServers.add({'server': s, 'result': m});
                    }
                  }
                  final modAlerts = alerts
                      .where((a) => a['moduleId'] == mod.id)
                      .length;

                  return WebGlassCard(
                    padding: const EdgeInsets.all(14),
                    borderColor: modAlerts > 0
                        ? WebPalette.amber.withValues(alpha: 0.45)
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: mod.color.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: mod.color.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Icon(mod.icon, color: mod.color, size: 19),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    mod.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                    ),
                                  ),
                                  Text(
                                    '${mod.category} · ${detectedServers.length} servidor(es)',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.white54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (modAlerts > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: WebPalette.red.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '$modAlerts alerta(s)',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFFF87171),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          mod.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white70,
                          ),
                        ),
                        const Spacer(),
                        if (detectedServers.isEmpty)
                          const Text(
                            'No detectado en la flota actual',
                            style:
                                TextStyle(fontSize: 11, color: Colors.white38),
                          )
                        else
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final entry in detectedServers.take(4))
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    ((entry['server'] as Map)['name']
                                            as String?) ??
                                        '',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  onPressed: () => onSelectServer(
                                    (entry['server'] as Map)['id'] as String,
                                    initialTab: 1,
                                  ),
                                ),
                              if (detectedServers.length > 4)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    '+${detectedServers.length - 4}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.white54,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Barra inferior Timeline en vivo (sparkline CPU/Salud + último evento).
class WebTimelineFooter extends StatelessWidget {
  const WebTimelineFooter({
    super.key,
    required this.history,
    required this.activity,
    required this.onOpenHistory,
  });

  final List<Map<String, dynamic>> history;
  final List<Map<String, dynamic>> activity;
  final VoidCallback onOpenHistory;

  @override
  Widget build(BuildContext context) {
    final lastEvt = activity.isNotEmpty ? activity.first : null;
    return InkWell(
      onTap: onOpenHistory,
      borderRadius: BorderRadius.circular(12),
      child: WebGlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          children: [
            const Icon(Icons.timeline, size: 16, color: WebPalette.cyan),
            const SizedBox(width: 8),
            const Text(
              'TIMELINE',
              style: TextStyle(
                fontSize: 10.5,
                letterSpacing: 1.0,
                fontWeight: FontWeight.w700,
                color: Colors.white60,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 130,
              height: 22,
              child: CustomPaint(
                painter: _MiniSparklinePainter(history: history),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: lastEvt != null
                  ? Text(
                      '[${lastEvt['source'] ?? 'CucuSys'}] ${lastEvt['message'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 11.5, color: Colors.white70),
                    )
                  : const Text(
                      'Monitorización 24/7 activa · Pulsa para ver historial completo',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: Colors.white54),
                    ),
            ),
            Text(
              '${history.length} muestras',
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniSparklinePainter extends CustomPainter {
  const _MiniSparklinePainter({required this.history});
  final List<Map<String, dynamic>> history;

  @override
  void paint(Canvas canvas, Size size) {
    final baseLine = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      baseLine,
    );

    if (history.length < 2) return;
    final slice =
        history.length > 40 ? history.sublist(history.length - 40) : history;
    final path = Path();
    for (var i = 0; i < slice.length; i++) {
      final cpu = ((slice[i]['avgCpuPercent'] as num?)?.toDouble() ?? 0)
          .clamp(0.0, 100.0);
      final x = (i / (slice.length - 1)) * size.width;
      final y = size.height - 2 - (cpu / 100.0) * (size.height - 4);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final stroke = Paint()
      ..color = WebPalette.cyan
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(covariant _MiniSparklinePainter oldDelegate) => true;
}

/// Diálogo Añadir / Editar servidor en CucuSys Web (solo rol admin).
class WebServerEditorDialog extends StatefulWidget {
  const WebServerEditorDialog({
    super.key,
    required this.client,
    this.existing,
  });

  final CucuSysWebApiClient client;
  final Map<String, dynamic>? existing;

  @override
  State<WebServerEditorDialog> createState() => _WebServerEditorDialogState();
}

class _WebServerEditorDialogState extends State<WebServerEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _keyPathCtrl;
  late final TextEditingController _passCtrl;
  String _authMethod = 'ssh_agent';
  bool _useSudo = false;
  bool _autoUpdateOnThreshold = false;
  int _autoUpdateStartHour = 3;
  int _autoUpdateEndHour = 5;
  bool _saving = false;
  bool _testing = false;
  String? _statusMsg;
  bool _statusOk = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: (e?['name'] as String?) ?? '');
    _hostCtrl = TextEditingController(text: (e?['host'] as String?) ?? '');
    _portCtrl = TextEditingController(text: '${e?['port'] ?? 22}');
    _userCtrl = TextEditingController(text: (e?['username'] as String?) ?? 'root');
    _groupCtrl =
        TextEditingController(text: (e?['group'] as String?) ?? 'General');
    _keyPathCtrl =
        TextEditingController(text: (e?['privateKeyPath'] as String?) ?? '');
    _passCtrl = TextEditingController();
    _authMethod = (e?['authMethod'] as String?) ?? 'ssh_agent';
    _useSudo = (e?['useSudo'] as bool?) ?? false;
    _autoUpdateOnThreshold = (e?['autoUpdateOnThreshold'] as bool?) ?? false;
    _autoUpdateStartHour =
        ((e?['autoUpdateWindowStartHour'] as num?)?.toInt() ?? 3).clamp(0, 23);
    _autoUpdateEndHour =
        ((e?['autoUpdateWindowEndHour'] as num?)?.toInt() ?? 5).clamp(0, 23);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _groupCtrl.dispose();
    _keyPathCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildPayload() {
    final existing = widget.existing;
    return {
      if (existing != null) ...existing,
      'name': _nameCtrl.text.trim(),
      'host': _hostCtrl.text.trim(),
      'port': int.tryParse(_portCtrl.text.trim()) ?? 22,
      'username': _userCtrl.text.trim(),
      'group': _groupCtrl.text.trim().isEmpty
          ? 'General'
          : _groupCtrl.text.trim(),
      'authMethod': _authMethod,
      if (_authMethod == 'private_key')
        'privateKeyPath': _keyPathCtrl.text.trim(),
      if (_authMethod == 'password' && _passCtrl.text.isNotEmpty)
        'password': _passCtrl.text,
      'useSudo': _useSudo,
      'autoUpdateOnThreshold': _autoUpdateOnThreshold,
      'autoUpdateWindowStartHour': _autoUpdateStartHour,
      'autoUpdateWindowEndHour': _autoUpdateEndHour,
    };
  }

  Future<void> _testSsh() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _testing = true;
      _statusMsg = null;
    });
    try {
      final res = await widget.client.testServerConnection(_buildPayload());
      if (!mounted) return;
      final ok = res['ok'] == true;
      setState(() {
        _testing = false;
        _statusOk = ok;
        _statusMsg = ok
            ? 'Conexión SSH OK (${res['latencyMs'] ?? 0} ms): ${(res['stdout'] as String? ?? '').trim()}'
            : 'Error (${res['exitCode']}): ${(res['stderr'] as String? ?? 'Fallo de conexión').trim()}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusOk = false;
        _statusMsg = e.toString();
      });
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _statusMsg = null;
    });
    try {
      final payload = _buildPayload();
      if (widget.existing != null) {
        await widget.client.updateServer(
          widget.existing!['id'] as String,
          payload,
        );
      } else {
        await widget.client.addServer(payload);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusOk = false;
        _statusMsg = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return AlertDialog(
      title: Text(isEdit ? 'Editar servidor' : 'Añadir servidor Linux'),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nombre *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Requerido' : null,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _hostCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Host o IP *',
                          hintText: '127.0.0.1 o servidor.ejemplo.es',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Requerido'
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Puerto',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Usuario SSH *',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Requerido'
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        controller: _groupCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Grupo',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _authMethod,
                  decoration: const InputDecoration(
                    labelText: 'Autenticación SSH (desde cucusys-server)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'ssh_agent',
                      child: Text('Clave SSH de cucusys-server (recomendado)'),
                    ),
                    DropdownMenuItem(
                      value: 'private_key',
                      child: Text('Ruta de clave privada en el servidor'),
                    ),
                    DropdownMenuItem(
                      value: 'password',
                      child: Text('Contraseña SSH'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _authMethod = v);
                  },
                ),
                if (_authMethod == 'private_key') ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _keyPathCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Ruta clave privada en cucusys-server',
                      hintText: '/var/lib/cucusys-server/.ssh/id_ed25519',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                if (_authMethod == 'password') ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _passCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: isEdit
                          ? 'Nueva contraseña SSH (vacío = conservar)'
                          : 'Contraseña SSH',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Usar sudo para acciones administrativas'),
                  value: _useSudo,
                  onChanged: (v) => setState(() => _useSudo = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text(
                    'Auto-actualizar al alcanzar el umbral de aviso',
                  ),
                  subtitle: const Text(
                    'Solo dentro del tramo horario configurado (sin reinicio automático)',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: _autoUpdateOnThreshold,
                  onChanged: (v) => setState(() => _autoUpdateOnThreshold = v),
                ),
                if (_autoUpdateOnThreshold) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: _autoUpdateStartHour,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Desde (hora)',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (int h = 0; h < 24; h++)
                              DropdownMenuItem(
                                value: h,
                                child: Text(
                                  '${h.toString().padLeft(2, '0')}:00',
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _autoUpdateStartHour = v);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: _autoUpdateEndHour,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Hasta (hora)',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (int h = 0; h < 24; h++)
                              DropdownMenuItem(
                                value: h,
                                child: Text(
                                  '${h.toString().padLeft(2, '0')}:00',
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _autoUpdateEndHour = v);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                if (_statusMsg != null) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _statusMsg!,
                      style: TextStyle(
                        fontSize: 12,
                        color: _statusOk
                            ? WebPalette.green
                            : const Color(0xFFFCA5A5),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: (_testing || _saving) ? null : _testSsh,
          icon: const Icon(Icons.network_check, size: 16),
          label: Text(_testing ? 'Probando…' : 'Probar SSH'),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Guardando…' : 'Guardar'),
        ),
      ],
    );
  }
}
