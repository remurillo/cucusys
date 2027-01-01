import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/server_profile.dart';
import '../../modules/cucusys_module.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

class TopologyView extends StatefulWidget {
  const TopologyView({
    super.key,
    required this.controller,
    required this.onAddServer,
    required this.onOpenSettings,
    required this.onOpenAlerts,
  });

  final CucuSysController controller;
  final VoidCallback onAddServer;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenAlerts;

  @override
  State<TopologyView> createState() => _TopologyViewState();
}

class _TopologyViewState extends State<TopologyView> {
  final _searchCtrl = TextEditingController();
  String _filterTag = 'all';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matchesFilter(ServerProfile s, ServerRuntimeState st) {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      final hit = s.name.toLowerCase().contains(q) ||
          s.host.toLowerCase().contains(q) ||
          s.group.toLowerCase().contains(q);
      if (!hit) return false;
    }

    switch (_filterTag) {
      case 'all':
        return true;
      case 'online':
        return !s.monitoringPaused && st.isOnline == true;
      case 'paused':
        return s.monitoringPaused;
      case 'alerts':
        return widget.controller.serverHasCritical(s.id) ||
            widget.controller.serverHasWarning(s.id);
      case 'updates_warn':
        return widget.controller.serverUpdatesHealth(s.id) ==
                ModuleHealth.warning ||
            widget.controller.serverUpdatesHealth(s.id) ==
                ModuleHealth.critical;
      default:
        return st.moduleResults[_filterTag]?.detected == true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final allServers = widget.controller.servers;
    if (allServers.isEmpty) {
      return _EmptyTopologyWelcome(
        canAdminister: widget.controller.canAdminister,
        onAddServer: widget.onAddServer,
        onImportSsh: () async {
          try {
            final count = await widget.controller.importFromLocalSshConfig();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  count > 0
                      ? 'Importados $count servidor(es) desde ~/.ssh/config'
                      : 'No se encontraron hosts nuevos en ~/.ssh/config',
                ),
              ),
            );
          } catch (e) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Error al importar ~/.ssh/config: $e')),
            );
          }
        },
        onOpenSettings: widget.onOpenSettings,
      );
    }

    final visibleServers = allServers
        .where((s) => _matchesFilter(s, widget.controller.runtimeFor(s.id)))
        .toList();

    final alerts = widget.controller.activeAlerts;

    return Stack(
      children: [
        // Grafo interactivo central
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final height = constraints.maxHeight;
              final center = Offset(width * 0.44, height * 0.50);
              final innerRadius = math.min(width * 0.23, height * 0.28).clamp(124.0, 225.0);
              final outerRadius = (innerRadius + 105).clamp(220.0, 345.0);

              final serverPositions = <String, Offset>{};
              for (int i = 0; i < visibleServers.length; i++) {
                final angle = -math.pi / 2 +
                    (2 * math.pi * i / math.max(visibleServers.length, 1));
                serverPositions[visibleServers[i].id] = Offset(
                  center.dx + innerRadius * math.cos(angle),
                  center.dy + innerRadius * math.sin(angle),
                );
              }

              // Satélites de módulos detectados + estado de actualizaciones en la órbita exterior
              final satelliteNodes = <_SatelliteNode>[];
              for (int i = 0; i < visibleServers.length; i++) {
                final srv = visibleServers[i];
                if (srv.monitoringPaused) continue;
                final st = widget.controller.runtimeFor(srv.id);
                final detected = st.detectedModules;

                final specs = <({
                  String label,
                  IconData icon,
                  Color baseColor,
                  ModuleHealth health,
                  String tooltip,
                })>[];

                // Icono de estado de actualizaciones (visible para cada servidor con métricas)
                if (st.metrics != null) {
                  final m = st.metrics!;
                  final updCount = m.updatesAvailable;
                  final updHealth =
                      widget.controller.serverUpdatesHealth(srv.id);
                  final rebootWarnActive = m.needsReboot &&
                      widget.controller
                          .activeAlertsForServer(srv)
                          .any((a) => a.key == 'updates:reboot');
                  final updLabel = (updCount == null || updCount == 0)
                      ? (rebootWarnActive
                          ? 'reboot'
                          : (updCount == 0 ? 'al día' : 'upd'))
                      : '$updCount upd';
                  specs.add((
                    label: updLabel,
                    icon: Icons.system_update_alt,
                    baseColor: NocPalette.green,
                    health: updHealth,
                    tooltip:
                        '${srv.name} · Actualizaciones: ${widget.controller.serverUpdatesSummary(srv.id)}',
                  ));
                }

                for (int j = 0; j < detected.length && j < 3; j++) {
                  final mod = widget.controller.moduleRegistry
                      .byId(detected[j].moduleId);
                  if (mod == null) continue;
                  specs.add((
                    label: mod.id,
                    icon: mod.icon,
                    baseColor: mod.accentColor,
                    health: widget.controller
                        .effectiveModuleHealth(srv.id, detected[j]),
                    tooltip:
                        '${srv.name} · ${mod.name}: ${detected[j].summary}',
                  ));
                }

                if (specs.isEmpty) continue;

                final baseAngle = -math.pi / 2 +
                    (2 * math.pi * i / math.max(visibleServers.length, 1));
                final spread = specs.length >= 4 ? 0.18 : 0.22;
                for (int j = 0; j < specs.length; j++) {
                  final spec = specs[j];
                  final offsetAngle =
                      baseAngle + (j - (specs.length - 1) / 2) * spread;
                  final pos = Offset(
                    center.dx + outerRadius * math.cos(offsetAngle),
                    center.dy + outerRadius * math.sin(offsetAngle),
                  );
                  satelliteNodes.add(
                    _SatelliteNode(
                      server: srv,
                      serverPos: serverPositions[srv.id]!,
                      pos: pos,
                      label: spec.label,
                      icon: spec.icon,
                      baseColor: spec.baseColor,
                      health: spec.health,
                      tooltip: spec.tooltip,
                    ),
                  );
                }
              }

              return InteractiveViewer(
                minScale: 0.65,
                maxScale: 2.0,
                boundaryMargin: const EdgeInsets.all(140),
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Líneas, flechas y perímetro punteado
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _TopologyEdgesPainter(
                            center: center,
                            perimeterRadius: innerRadius + 28,
                            servers: visibleServers,
                            serverPositions: serverPositions,
                            controller: widget.controller,
                            satellites: satelliteNodes,
                          ),
                        ),
                      ),
                      // Etiqueta superior del perímetro
                      Positioned(
                        left: center.dx - 110,
                        top: center.dy - innerRadius - 48,
                        width: 220,
                        child: const Text(
                          'INFRAESTRUCTURA LINUX',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10.5,
                            letterSpacing: 2.2,
                            fontWeight: FontWeight.w600,
                            color: Color(0xAAFDA4AF),
                          ),
                        ),
                      ),
                      // Nodo central CucuSys: Anillo de Salud Global de la Infraestructura
                      Positioned(
                        left: center.dx - 56,
                        top: center.dy - 56,
                        child: _CentralHubNode(
                          summary: widget.controller.healthSummary,
                          totalCount: allServers.length -
                              widget.controller.healthSummary.pausedCount,
                          onTap: widget.onOpenAlerts,
                        ),
                      ),
                      // Nodos satélite (actualizaciones + módulos detectados en órbita exterior)
                      for (final sat in satelliteNodes)
                        Positioned(
                          left: sat.pos.dx - 26,
                          top: sat.pos.dy - 18,
                          child: _ModuleSatelliteWidget(
                            satellite: sat,
                            onTap: () =>
                                widget.controller.selectServer(sat.server.id),
                          ),
                        ),
                      // Nodos de servidores (órbita principal)
                      for (final srv in visibleServers)
                        Positioned(
                          left: serverPositions[srv.id]!.dx - 52,
                          top: serverPositions[srv.id]!.dy - 30,
                          child: _ServerTopologyNode(
                            server: srv,
                            runtime: widget.controller.runtimeFor(srv.id),
                            hasCritical:
                                widget.controller.serverHasCritical(srv.id),
                            hasWarning:
                                widget.controller.serverHasWarning(srv.id),
                            onTap: () => widget.controller.selectServer(srv.id),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        // Panel flotante derecho: buscador, filtros y leyenda (como en model_interfaz.jpeg)
        Positioned(
          top: 14,
          right: 14,
          width: 225,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NocGlassCard(
                padding: const EdgeInsets.all(10),
                borderRadius: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 16),
                        hintText: 'Buscar host, IP, grupo…',
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: [
                        _filterChip('Todos', 'all'),
                        _filterChip('Online', 'online'),
                        if (allServers.any((s) => s.monitoringPaused))
                          _filterChip('Pausados', 'paused'),
                        _filterChip('Alertas', 'alerts'),
                        _filterChip('Updates', 'updates_warn'),
                        _filterChip('Nginx', 'nginx'),
                        _filterChip('Apache', 'apache'),
                        _filterChip('SSL', 'letsencrypt'),
                        _filterChip('Correo', 'mail'),
                        _filterChip('Fail2Ban', 'fail2ban'),
                        _filterChip('Relays', 'relays'),
                        _filterChip('VPN', 'wireguard'),
                        _filterChip('Docker', 'docker'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              NocGlassCard(
                padding: const EdgeInsets.all(12),
                borderRadius: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 5),
                      child: Row(
                        children: [
                          Icon(
                            Icons.system_update_alt,
                            size: 13,
                            color: NocPalette.green,
                          ),
                          SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              'Actualizaciones',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (final mod in widget.controller.moduleRegistry.allModules)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          children: [
                            Icon(mod.icon, size: 13, color: mod.accentColor),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                mod.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const Divider(height: 14),
                    const _LegendRingRow(NocPalette.green, 'anillo verde = sano'),
                    const _LegendRingRow(NocPalette.amber, 'anillo ámbar = aviso'),
                    const _LegendRingRow(NocPalette.red, 'anillo rojo = crítico / offline'),
                    const _LegendRingRow(Colors.grey, 'gris = sin comprobar / pausado'),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Banner flotante de alerta destacada abajo a la izquierda
        if (alerts.isNotEmpty)
          Positioned(
            left: 14,
            bottom: 14,
            child: NocGlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              borderRadius: 10,
              borderColor: (alerts.first.isCritical
                      ? NocPalette.red
                      : NocPalette.amber)
                  .withValues(alpha: 0.55),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: () {
                      final first = alerts.first;
                      if (first.moduleId != null &&
                          first.moduleId!.isNotEmpty) {
                        widget.controller.openModuleFullscreen(
                          first.moduleId!,
                          serverId: first.server.id,
                        );
                      } else {
                        widget.controller.selectServer(first.server.id);
                      }
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: alerts.first.isCritical
                              ? NocPalette.red
                              : NocPalette.amber,
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'ALERTA · ${alerts.first.server.name.toUpperCase()}',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: alerts.first.isCritical
                                    ? NocPalette.red
                                    : NocPalette.amber,
                              ),
                            ),
                            Text(
                              alerts.first.title,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (alerts.first.moduleId != null &&
                      alerts.first.moduleId!.isNotEmpty)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => widget.controller.openModuleFullscreen(
                        alerts.first.moduleId!,
                        serverId: alerts.first.server.id,
                      ),
                      icon: const Icon(Icons.open_in_new, size: 13),
                      label: const Text(
                        'Ir al módulo',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  if (widget.controller.canAdminister)
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () =>
                          widget.controller.acknowledgeAlert(alerts.first),
                      child: const Text(
                        'Reconocer',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: widget.onOpenAlerts,
                    child: Text(
                      alerts.length > 1
                          ? 'Ver todas (${alerts.length})'
                          : 'Opciones',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _filterChip(String label, String key) {
    final selected = _filterTag == key;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => setState(() => _filterTag = key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: selected
              ? NocPalette.blue.withValues(alpha: 0.25)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected
                ? NocPalette.blue.withValues(alpha: 0.7)
                : Colors.white.withValues(alpha: 0.09),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            color: selected ? Colors.white : null,
          ),
        ),
      ),
    );
  }
}

class _LegendRingRow extends StatelessWidget {
  const _LegendRingRow(this.color, this.text);

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: color, width: 2),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 10.5)),
          ),
        ],
      ),
    );
  }
}

class _CentralHubNode extends StatelessWidget {
  const _CentralHubNode({
    required this.summary,
    required this.totalCount,
    required this.onTap,
  });

  final InfrastructureHealthSummary summary;
  final int totalCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scoreColor = summary.score >= 85
        ? NocPalette.green
        : (summary.score >= 60 ? NocPalette.amber : NocPalette.red);
    final tooltipText = summary.factors.isEmpty
        ? 'Salud de la infraestructura: ${summary.score}% (${summary.label})\n'
            '${summary.onlineCount}/$totalCount servidores online · Sin factores de riesgo'
        : 'Salud de la infraestructura: ${summary.score}% (${summary.label})\n'
            '${summary.factors.take(4).map((f) => '• ${f.label} (-${f.penalty})').join('\n')}\n'
            'Haz clic para abrir el Centro de Alertas';

    return Tooltip(
      message: tooltipText,
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: SizedBox(
            width: 112,
            height: 112,
            child: CustomPaint(
              painter: _HubHealthRingPainter(
                percent: summary.score / 100.0,
                color: scoreColor,
              ),
              child: Container(
                margin: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xEE0D121F),
                  boxShadow: [
                    BoxShadow(
                      color: scoreColor.withValues(alpha: 0.30),
                      blurRadius: 20,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'SALUD',
                      style: TextStyle(
                        fontSize: 8.5,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w700,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                    Text(
                      '${summary.score}%',
                      style: TextStyle(
                        fontSize: 22,
                        height: 1.08,
                        fontWeight: FontWeight.w800,
                        color: scoreColor,
                      ),
                    ),
                    Text(
                      summary.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: scoreColor.withValues(alpha: 0.92),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${summary.onlineCount}/$totalCount online',
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: Colors.white60,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HubHealthRingPainter extends CustomPainter {
  const _HubHealthRingPainter({
    required this.percent,
    required this.color,
  });

  final double percent;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 4;
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.5;
    canvas.drawCircle(center, radius, trackPaint);

    final sweep = 2 * math.pi * percent.clamp(0.0, 1.0);
    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _HubHealthRingPainter old) =>
      old.percent != percent || old.color != color;
}

class _ServerTopologyNode extends StatelessWidget {
  const _ServerTopologyNode({
    required this.server,
    required this.runtime,
    required this.hasCritical,
    required this.hasWarning,
    required this.onTap,
  });

  final ServerProfile server;
  final ServerRuntimeState runtime;
  final bool hasCritical;
  final bool hasWarning;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ringColor = server.monitoringPaused
        ? const Color(0xFF64748B)
        : (runtime.isOnline == null
            ? Colors.grey
            : (hasCritical
                ? NocPalette.red
                : (hasWarning ? NocPalette.amber : NocPalette.green)));

    final icon = server.monitoringPaused
        ? Icons.pause_rounded
        : _pickIcon(server, runtime);

    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Opacity(
          opacity: server.monitoringPaused ? 0.68 : 1.0,
          child: SizedBox(
            width: 104,
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFF171C28),
                    shape: BoxShape.circle,
                    border: Border.all(color: ringColor, width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: ringColor.withValues(alpha: 0.35),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: (!server.monitoringPaused && runtime.isRefreshing)
                      ? const Padding(
                          padding: EdgeInsets.all(11),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          icon,
                          size: 20,
                          color: server.monitoringPaused
                              ? const Color(0xFFCBD5E1)
                              : Colors.white,
                        ),
                ),
                const SizedBox(height: 5),
                Text(
                  server.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  server.monitoringPaused
                      ? '${server.host} · pausado'
                      : (runtime.metrics != null
                          ? '${server.host} · ${runtime.metrics!.cpuUsagePercent.toStringAsFixed(0)}%'
                          : server.host),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _pickIcon(ServerProfile s, ServerRuntimeState st) {
    if (st.moduleResults['wireguard']?.detected == true) {
      return Icons.vpn_lock_outlined;
    }
    if (st.moduleResults['mail']?.detected == true) {
      return Icons.mail_outline;
    }
    if (st.moduleResults['nginx']?.detected == true ||
        st.moduleResults['apache']?.detected == true) {
      return Icons.public_outlined;
    }
    if (st.moduleResults['docker']?.detected == true) {
      return Icons.inventory_2_outlined;
    }
    return Icons.dns_outlined;
  }
}

class _SatelliteNode {
  const _SatelliteNode({
    required this.server,
    required this.serverPos,
    required this.pos,
    required this.label,
    required this.icon,
    required this.baseColor,
    required this.health,
    required this.tooltip,
  });

  final ServerProfile server;
  final Offset serverPos;
  final Offset pos;
  final String label;
  final IconData icon;
  final Color baseColor;
  final ModuleHealth health;
  final String tooltip;

  Color get displayColor => switch (health) {
        ModuleHealth.critical => NocPalette.red,
        ModuleHealth.warning => NocPalette.amber,
        ModuleHealth.healthy => baseColor,
        ModuleHealth.unknown => Colors.grey,
      };
}

class _ModuleSatelliteWidget extends StatelessWidget {
  const _ModuleSatelliteWidget({
    required this.satellite,
    required this.onTap,
  });

  final _SatelliteNode satellite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = satellite.displayColor;

    return Tooltip(
      message: satellite.tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: SizedBox(
            width: 52,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: borderColor.withValues(alpha: 0.22),
                    shape: BoxShape.circle,
                    border: Border.all(color: borderColor, width: 1.5),
                  ),
                  child: Icon(satellite.icon, size: 14, color: borderColor),
                ),
                const SizedBox(height: 2),
                Text(
                  satellite.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 9.5, color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopologyEdgesPainter extends CustomPainter {
  const _TopologyEdgesPainter({
    required this.center,
    required this.perimeterRadius,
    required this.servers,
    required this.serverPositions,
    required this.controller,
    required this.satellites,
  });

  final Offset center;
  final double perimeterRadius;
  final List<ServerProfile> servers;
  final Map<String, Offset> serverPositions;
  final CucuSysController controller;
  final List<_SatelliteNode> satellites;

  @override
  void paint(Canvas canvas, Size size) {
    // Perímetro circular punteado estilo "LOCAL NETWORK" de model_interfaz.jpeg
    final dashPaint = Paint()
      ..color = const Color(0x45FDA4AF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    const segments = 72;
    const step = (2 * math.pi) / segments;
    for (int i = 0; i < segments; i += 2) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: perimeterRadius),
        i * step,
        step * 0.8,
        false,
        dashPaint,
      );
    }

    // Líneas entre hub central y servidores
    for (final s in servers) {
      final pos = serverPositions[s.id]!;
      final st = controller.runtimeFor(s.id);
      final isCrit = controller.serverHasCritical(s.id);
      final isWarn = controller.serverHasWarning(s.id);
      final color = (s.monitoringPaused || st.isOnline == null)
          ? Colors.white.withValues(alpha: 0.14)
          : (isCrit
              ? NocPalette.red.withValues(alpha: 0.55)
              : (isWarn
                  ? NocPalette.amber.withValues(alpha: 0.6)
                  : NocPalette.green.withValues(alpha: 0.5)));

      canvas.drawLine(
        center,
        pos,
        Paint()
          ..color = color
          ..strokeWidth = (!s.monitoringPaused && st.isOnline == true) ? 1.8 : 1.0,
      );
    }

    // Líneas entre servidores y satélites (actualizaciones y módulos)
    for (final sat in satellites) {
      canvas.drawLine(
        sat.serverPos,
        sat.pos,
        Paint()
          ..color = sat.displayColor.withValues(alpha: 0.35)
          ..strokeWidth = 1.2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TopologyEdgesPainter oldDelegate) => true;
}

class _EmptyTopologyWelcome extends StatelessWidget {
  const _EmptyTopologyWelcome({
    required this.canAdminister,
    required this.onAddServer,
    required this.onImportSsh,
    required this.onOpenSettings,
  });

  final bool canAdminister;
  final VoidCallback onAddServer;
  final VoidCallback onImportSsh;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: NocGlassCard(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: NocPalette.blue.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: NocPalette.blue.withValues(alpha: 0.5),
                  ),
                ),
                child: const Icon(
                  Icons.hub_outlined,
                  size: 40,
                  color: NocPalette.cyan,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Bienvenido a CucuSys',
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Añade tus servidores Linux para visualizar su topología en vivo, controlar servicios systemd y activar módulos acoplables (Nginx, Apache, Let\'s Encrypt, Correo, WireGuard, Docker…).',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 24),
              if (canAdminister)
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: onAddServer,
                      icon: const Icon(Icons.add),
                      label: const Text('Añadir primer servidor'),
                    ),
                    OutlinedButton.icon(
                      onPressed: onImportSsh,
                      icon: const Icon(Icons.terminal),
                      label: const Text('Importar de ~/.ssh/config'),
                    ),
                    OutlinedButton.icon(
                      onPressed: onOpenSettings,
                      icon: const Icon(Icons.file_download_outlined),
                      label: const Text('Importar JSON'),
                    ),
                  ],
                )
              else
                Text(
                  'Conectado en modo solo lectura (MONITOR). Un administrador debe añadir servidores en cucusys-server.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
