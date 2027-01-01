import 'package:flutter/material.dart';

import '../../models/monitoring_models.dart';
import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import '../../utils/formatters.dart';
import '../dialogs/monitoring_editor_widgets.dart';
import '../widgets/metric_widgets.dart';

class OverviewDashboard extends StatelessWidget {
  const OverviewDashboard({
    super.key,
    required this.controller,
    required this.onAddServer,
    required this.onOpenSettings,
  });

  final CucuSysController controller;
  final VoidCallback onAddServer;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final servers = controller.servers;
    if (servers.isEmpty) {
      return _EmptyWelcomeState(
        canAdminister: controller.canAdminister,
        onAddServer: onAddServer,
        onImportSsh: () async {
          try {
            final count = await controller.importFromLocalSshConfig();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  count > 0
                      ? 'Se importaron $count servidor(es) desde ~/.ssh/config.'
                      : 'No se encontraron entradas utilizables en ~/.ssh/config.',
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
        onOpenSettings: onOpenSettings,
      );
    }

    int online = 0;
    int offline = 0;
    int alerts = 0;
    int paused = 0;
    for (final s in servers) {
      if (s.monitoringPaused) {
        paused++;
        continue;
      }
      final st = controller.runtimeFor(s.id);
      if (st.isOnline == true) {
        online++;
        if (controller.serverHasCritical(s.id) ||
            controller.serverHasWarning(s.id)) {
          alerts++;
        }
      } else if (st.isOnline == false) {
        offline++;
      }
    }

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Panel general de infraestructura',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Estado en tiempo real de tus servidores Linux gestionados',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: controller.refreshAllServers,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Refrescar todos'),
              ),
              if (controller.canAdminister) ...[
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: onAddServer,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Nuevo servidor'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _KpiCard(
                label: 'Total servidores',
                value: '${servers.length}',
                icon: Icons.dns_outlined,
                accent: Theme.of(context).colorScheme.primary,
              ),
              _KpiCard(
                label: 'En línea',
                value: '$online',
                icon: Icons.check_circle_outline,
                accent: const Color(0xFF10B981),
              ),
              _KpiCard(
                label: 'Sin conexión',
                value: '$offline',
                icon: Icons.error_outline,
                accent: offline > 0
                    ? const Color(0xFFEF4444)
                    : const Color(0xFF10B981),
              ),
              _KpiCard(
                label: 'Con alertas',
                value: '$alerts',
                icon: Icons.warning_amber_rounded,
                accent: alerts > 0
                    ? const Color(0xFFF59E0B)
                    : const Color(0xFF10B981),
              ),
              if (paused > 0)
                _KpiCard(
                  label: 'Pausados',
                  value: '$paused',
                  icon: Icons.pause_circle_outline,
                  accent: const Color(0xFF94A3B8),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 1200
                    ? 3
                    : (constraints.maxWidth >= 760 ? 2 : 1);
                return GridView.builder(
                  itemCount: servers.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: 235,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemBuilder: (context, index) {
                    final server = servers[index];
                    return _ServerSummaryCard(
                      controller: controller,
                      server: server,
                      runtime: controller.runtimeFor(server.id),
                      hasCritical: controller.serverHasCritical(server.id),
                      hasWarning: controller.serverHasWarning(server.id),
                      onOpen: () => controller.selectServer(server.id),
                      onRefresh: () => controller.refreshServer(server.id),
                      onTogglePause: () =>
                          controller.toggleServerMonitoringPaused(server.id),
                      onOpenTerminal: () =>
                          controller.openSystemTerminal(server.id),
                      onOpenSftp: () => controller.openSystemSftp(server.id),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerSummaryCard extends StatelessWidget {
  const _ServerSummaryCard({
    required this.controller,
    required this.server,
    required this.runtime,
    required this.hasCritical,
    required this.hasWarning,
    required this.onOpen,
    required this.onRefresh,
    required this.onTogglePause,
    required this.onOpenTerminal,
    required this.onOpenSftp,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerRuntimeState runtime;
  final bool hasCritical;
  final bool hasWarning;
  final VoidCallback onOpen;
  final VoidCallback onRefresh;
  final VoidCallback onTogglePause;
  final VoidCallback onOpenTerminal;
  final VoidCallback onOpenSftp;

  @override
  Widget build(BuildContext context) {
    final m = runtime.metrics;
    final scheme = Theme.of(context).colorScheme;
    final cpuEval = m != null ? controller.evaluatedCpuFor(server) : null;
    final fsEval = m != null ? controller.evaluatedFilesystemsFor(server) : null;

    double diskPercent = m?.maxDiskPercent ?? 0;
    Color? diskColor;
    if (fsEval != null) {
      MonitorSeverity worst = MonitorSeverity.ok;
      double maxPct = 0;
      for (final g in fsEval.groups) {
        if (g.usedPercent > maxPct) maxPct = g.usedPercent;
        if (g.status.index > worst.index) worst = g.status;
      }
      for (final d in fsEval.disks) {
        if (!d.generatesIndividualAlert) continue;
        if (d.disk.usedPercent > maxPct) maxPct = d.disk.usedPercent;
        if (d.status.index > worst.index) worst = d.status;
      }
      diskPercent = maxPct;
      diskColor = severityColor(worst);
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusDot(
                    isOnline: runtime.isOnline,
                    isRefreshing: runtime.isRefreshing,
                    hasCritical: hasCritical,
                    hasWarning: hasWarning,
                    isPaused: server.monitoringPaused,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          server.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${server.username}@${server.host}${server.port == 22 ? '' : ':${server.port}'} · ${server.group}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (controller.canAdminister)
                    IconButton(
                      tooltip: server.monitoringPaused
                          ? 'Reanudar monitorización'
                          : 'Pausar monitorización',
                      icon: Icon(
                        server.monitoringPaused
                            ? Icons.play_arrow_rounded
                            : Icons.pause_circle_outline,
                        size: 18,
                        color: server.monitoringPaused
                            ? const Color(0xFF10B981)
                            : null,
                      ),
                      onPressed: onTogglePause,
                    ),
                  if (controller.isLocalMode) ...[
                    IconButton(
                      tooltip: 'Terminal SSH',
                      icon: const Icon(Icons.terminal, size: 18),
                      onPressed: onOpenTerminal,
                    ),
                    IconButton(
                      tooltip: 'Abrir SFTP',
                      icon: const Icon(Icons.folder_open, size: 18),
                      onPressed: onOpenSftp,
                    ),
                  ],
                  IconButton(
                    tooltip: server.monitoringPaused
                        ? 'Monitorización pausada'
                        : 'Refrescar',
                    icon: const Icon(Icons.refresh, size: 18),
                    onPressed:
                        (runtime.isRefreshing || server.monitoringPaused)
                            ? null
                            : onRefresh,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (m != null) ...[
                MetricBar(
                  label: 'CPU (${m.cpuCores} cores)',
                  percent: cpuEval?.evaluatedPercent ?? m.cpuUsagePercent,
                  overrideColor:
                      cpuEval != null ? severityColor(cpuEval.status) : null,
                  trailing:
                      '${m.cpuUsagePercent.toStringAsFixed(1)}% · load ${m.load1.toStringAsFixed(2)}',
                ),
                const SizedBox(height: 8),
                MetricBar(
                  label: 'RAM',
                  percent: m.memUsedPercent,
                  warningThreshold: 88,
                  criticalThreshold: 95,
                  trailing:
                      '${formatMegabytes(m.memUsedMb)} / ${formatMegabytes(m.memTotalMb)}',
                ),
                const SizedBox(height: 8),
                MetricBar(
                  label: 'Disco (máx.)',
                  percent: diskPercent,
                  overrideColor: diskColor,
                  trailing: '${diskPercent.toStringAsFixed(0)}%',
                ),
                const Spacer(),
                Row(
                  children: [
                    Icon(
                      Icons.schedule,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        m.uptimeHuman,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    if (server.monitoringPaused)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF94A3B8)
                              .withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Pausada',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFFCBD5E1),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    else if (m.failedServicesCount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.errorContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${m.failedServicesCount} fallido(s)',
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onErrorContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    else
                      Text(
                        '${m.latencyMs} ms',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ] else if (server.monitoringPaused) ...[
                const Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.pause_circle_outline,
                          size: 28,
                          color: Color(0xFF94A3B8),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Monitorización pausada',
                          style: TextStyle(color: Color(0xFF94A3B8)),
                        ),
                      ],
                    ),
                  ),
                ),
              ] else if (runtime.lastError != null) ...[
                Expanded(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      runtime.lastError!,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: scheme.error),
                    ),
                  ),
                ),
              ] else ...[
                const Expanded(
                  child: Center(
                    child: Text('Pendiente de comprobación…'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyWelcomeState extends StatelessWidget {
  const _EmptyWelcomeState({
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
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.hub_outlined,
                    size: 40,
                    color: scheme.onPrimaryContainer,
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
                  'Añade tus servidores Linux para monitorizar recursos, controlar servicios systemd, inspeccionar aplicaciones (Nginx, Apache, WireGuard, Correo, Docker, Emby, ZoneMinder…) y gestionar archivos por SFTP.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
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
                    'Conectado en modo solo lectura (MONITOR). Un administrador debe registrar servidores en cucusys-server.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
