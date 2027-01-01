import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_module.dart';
import '../../models/monitoring_models.dart';
import '../../models/server_metrics.dart';
import '../../models/server_profile.dart';
import '../../modules/builtins/apache_module.dart';
import '../../modules/builtins/fail2ban_module.dart';
import '../../modules/builtins/mail_module.dart';
import '../../modules/builtins/letsencrypt_module.dart';
import '../../modules/builtins/nginx_module.dart';
import '../../modules/builtins/relays_module.dart';
import '../../state/cucusys_controller.dart';
import '../../utils/formatters.dart';
import '../dialogs/apply_updates_dialog.dart';
import '../dialogs/discover_websites_dialog.dart';
import '../dialogs/host_key_mismatch_dialog.dart';
import '../dialogs/monitoring_editor_widgets.dart';
import '../dialogs/server_monitoring_dialog.dart';
import '../dialogs/unattended_upgrades_dialog.dart';
import '../widgets/metric_widgets.dart';
import '../widgets/noc_chrome.dart';
import 'tabs/applications_tab.dart';
import 'tabs/console_tab.dart';
import 'tabs/services_tab.dart';
import 'tabs/sftp_tab.dart';

class ServerDetailView extends StatelessWidget {
  const ServerDetailView({
    super.key,
    required this.controller,
    required this.server,
    required this.onEditServer,
    required this.onDeleteServer,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final VoidCallback onEditServer;
  final VoidCallback onDeleteServer;

  Future<void> _openMonitoringDialog(BuildContext context) async {
    final res = await showDialog<ServerMonitoringResult>(
      context: context,
      builder: (_) => ServerMonitoringDialog(
        controller: controller,
        server: server,
      ),
    );
    if (res == null) return;
    await controller.updateServerMonitoring(
      server.id,
      templateId: res.templateId,
      updateTemplateId: true,
      monitoringConfig: res.monitoringConfig,
      clearMonitoringConfig: res.monitoringConfig == null,
      monitoringPaused: res.monitoringPaused,
    );
  }

  @override
  Widget build(BuildContext context) {
    final runtime = controller.runtimeFor(server.id);
    final metrics = runtime.metrics;
    final policy = controller.effectivePolicyFor(server);
    final canAdmin = controller.canAdminister;
    final tabCount = canAdmin ? 5 : 3;

    return DefaultTabController(
      key: ValueKey('srv_tabs_${server.id}_$tabCount'),
      length: tabCount,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: NocGlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Volver a vista general',
                    icon: const Icon(Icons.arrow_back, size: 19),
                    onPressed: () => controller.selectServer(null),
                  ),
                  const SizedBox(width: 4),
                  StatusDot(
                    isOnline: runtime.isOnline,
                    isRefreshing: runtime.isRefreshing,
                    hasCritical: controller.serverHasCritical(server.id),
                    hasWarning: controller.serverHasWarning(server.id),
                    isPaused: server.monitoringPaused,
                    size: 11,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                server.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                server.group,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            if (server.monitoringPaused) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF94A3B8)
                                      .withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: const Color(0xFF94A3B8)
                                        .withValues(alpha: 0.5),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.pause_circle_outline,
                                      size: 11,
                                      color: Color(0xFFCBD5E1),
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Pausada',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFFCBD5E1),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (policy.templateName != null) ...[
                              const SizedBox(width: 6),
                              InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: canAdmin
                                    ? () => _openMonitoringDialog(context)
                                    : null,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: NocPalette.cyan
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: NocPalette.cyan
                                          .withValues(alpha: 0.4),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.layers_outlined,
                                        size: 11,
                                        color: NocPalette.cyan,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        policy.templateName!,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: NocPalette.cyan,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            if (metrics != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                '${metrics.latencyMs} ms · ${formatRelativeTime(metrics.collectedAt)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                        Text(
                          '${server.username}@${server.host}:${server.port} · ${server.authMethod.label} · ${server.defaultRemotePath}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (controller.isLocalMode) ...[
                    OutlinedButton.icon(
                      onPressed: () => controller.openSystemTerminal(server.id),
                      icon: const Icon(Icons.terminal, size: 16),
                      label: const Text('SSH'),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: () => controller.openSystemSftp(server.id),
                      icon: const Icon(Icons.folder_open, size: 16),
                      label: const Text('SFTP'),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (server.monitoringPaused && canAdmin)
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          controller.setServerMonitoringPaused(server.id, false),
                      icon: const Icon(Icons.play_arrow_rounded, size: 17),
                      label: const Text('Reanudar'),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: runtime.isRefreshing
                          ? null
                          : () => controller.refreshServer(
                                server.id,
                                includeModules: true,
                              ),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text(canAdmin ? 'Refrescar' : 'Sincronizar'),
                    ),
                  if (canAdmin) ...[
                    const SizedBox(width: 4),
                    PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'toggle_pause') {
                          controller.toggleServerMonitoringPaused(server.id);
                        }
                        if (value == 'monitoring') {
                          _openMonitoringDialog(context);
                        }
                        if (value == 'edit') onEditServer();
                        if (value == 'delete') onDeleteServer();
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'toggle_pause',
                          child: ListTile(
                            dense: true,
                            leading: Icon(
                              server.monitoringPaused
                                  ? Icons.play_arrow_rounded
                                  : Icons.pause_circle_outline,
                              color: server.monitoringPaused
                                  ? NocPalette.green
                                  : NocPalette.amber,
                            ),
                            title: Text(
                              server.monitoringPaused
                                  ? 'Reanudar monitorización'
                                  : 'Pausar monitorización',
                            ),
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'monitoring',
                          child: ListTile(
                            dense: true,
                            leading: Icon(Icons.tune),
                            title: Text('Monitorización y umbrales'),
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'edit',
                          child: ListTile(
                            dense: true,
                            leading: Icon(Icons.edit_outlined),
                            title: Text('Editar servidor'),
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.delete_outline,
                              color: Colors.red,
                            ),
                            title: Text('Eliminar servidor'),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    const SizedBox(width: 8),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(
                        Icons.visibility_outlined,
                        size: 14,
                        color: NocPalette.cyan,
                      ),
                      label: const Text(
                        'Solo lectura',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(
                icon: Icon(Icons.dashboard_outlined, size: 17),
                text: 'Resumen',
              ),
              Tab(
                icon: const Icon(Icons.extension_outlined, size: 17),
                text: 'Módulos (${runtime.detectedModules.length})',
              ),
              const Tab(
                icon: Icon(Icons.miscellaneous_services, size: 17),
                text: 'Servicios systemd',
              ),
              if (canAdmin)
                const Tab(
                  icon: Icon(Icons.folder_outlined, size: 17),
                  text: 'Archivos (SFTP)',
                ),
              if (canAdmin)
                const Tab(
                  icon: Icon(Icons.terminal_outlined, size: 17),
                  text: 'Consola y Comandos',
                ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _SummaryTab(
                  controller: controller,
                  server: server,
                  runtime: runtime,
                  onRetry: () => controller.refreshServer(
                    server.id,
                    includeModules: true,
                  ),
                ),
                ApplicationsTab(controller: controller, server: server),
                ServicesTab(controller: controller, server: server),
                if (canAdmin) SftpTab(controller: controller, server: server),
                if (canAdmin) ConsoleTab(controller: controller, server: server),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryTab extends StatelessWidget {
  const _SummaryTab({
    required this.controller,
    required this.server,
    required this.runtime,
    required this.onRetry,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerRuntimeState runtime;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final m = runtime.metrics;
    if (m == null) {
      if (server.monitoringPaused) {
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: NocGlassCard(
              padding: const EdgeInsets.all(24),
              borderColor: const Color(0xFF94A3B8).withValues(alpha: 0.45),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.pause_circle_outline,
                    size: 42,
                    color: Color(0xFF94A3B8),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Monitorización pausada',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'No se están realizando comprobaciones automáticas, healthchecks ni generando alertas para ${server.name}.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (controller.canAdminister) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () =>
                          controller.setServerMonitoringPaused(server.id, false),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Reanudar monitorización'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }
      if (runtime.isRefreshing) {
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: NocGlassCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.cloud_off,
                  size: 40,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 12),
                Text(
                  runtime.lastError ?? 'No se han cargado métricas todavía.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                if (runtime.hostKeyMismatch != null &&
                    controller.canAdminister) ...[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: NocPalette.red,
                    ),
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (_) => HostKeyMismatchDialog(
                          controller: controller,
                          server: server,
                          mismatch: runtime.hostKeyMismatch!,
                        ),
                      );
                    },
                    icon: const Icon(Icons.gpp_bad_outlined),
                    label: const Text('Revisar huella SSH cambiada'),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Conectar y comprobar'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final serverAlerts = controller.activeAlertsForServer(server);
    final activeMaintenance = controller.activeMaintenanceWindowFor(server);
    final pendingFlapping = controller.pendingFlappingAlertsForServer(server);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (server.monitoringPaused) ...[
            NocGlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              borderColor: const Color(0xFF94A3B8).withValues(alpha: 0.5),
              child: Row(
                children: [
                  const Icon(
                    Icons.pause_circle_outline,
                    size: 18,
                    color: Color(0xFFCBD5E1),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Monitorización pausada para ${server.name} · No se ejecutan comprobaciones automáticas ni alertas (se muestran los últimos datos capturados).',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFCBD5E1),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (controller.canAdminister) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => controller.setServerMonitoringPaused(
                        server.id,
                        false,
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 16),
                      label: const Text('Reanudar'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (runtime.hostKeyMismatch != null) ...[
            NocGlassCard(
              padding: const EdgeInsets.all(12),
              borderColor: NocPalette.red.withValues(alpha: 0.7),
              child: Row(
                children: [
                  const Icon(
                    Icons.gpp_bad_outlined,
                    color: NocPalette.red,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'ALERTA SEGURIDAD SSH: La huella del host ha cambiado (${runtime.hostKeyMismatch!.actualFingerprint}). Confirma antes de reconectar.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (controller.canAdminister) ...[
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: NocPalette.red,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () {
                        showDialog<void>(
                          context: context,
                          builder: (_) => HostKeyMismatchDialog(
                            controller: controller,
                            server: server,
                            mismatch: runtime.hostKeyMismatch!,
                          ),
                        );
                      },
                      icon: const Icon(Icons.verified_user_outlined, size: 15),
                      label: const Text('Revisar clave'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (activeMaintenance != null) ...[
            NocGlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              borderColor: NocPalette.cyan.withValues(alpha: 0.5),
              child: Row(
                children: [
                  const Icon(
                    Icons.event_busy_outlined,
                    size: 17,
                    color: NocPalette.cyan,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Ventana de mantenimiento activa: "${activeMaintenance.name}" (${activeMaintenance.scheduleLabel}) · Alertas silenciadas automáticamente hasta finalizar.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: NocPalette.cyan,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (pendingFlapping.isNotEmpty) ...[
            NocGlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              borderColor: NocPalette.amber.withValues(alpha: 0.35),
              child: Row(
                children: [
                  const Icon(
                    Icons.hourglass_top,
                    size: 15,
                    color: NocPalette.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Anti-flapping: ${pendingFlapping.length} aviso(s) en observación (${pendingFlapping.first.hits}/${pendingFlapping.first.required} ciclos consecutivos antes de escalar).',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (serverAlerts.isNotEmpty) ...[
            NocGlassCard(
              padding: const EdgeInsets.all(12),
              borderColor: (serverAlerts.any((a) => a.isCritical)
                      ? NocPalette.red
                      : NocPalette.amber)
                  .withValues(alpha: 0.45),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 17,
                        color: serverAlerts.any((a) => a.isCritical)
                            ? NocPalette.red
                            : NocPalette.amber,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Avisos activos en ${server.name} (${serverAlerts.length})',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final alert in serverAlerts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Icon(
                            Icons.circle,
                            size: 7,
                            color: alert.isCritical
                                ? NocPalette.red
                                : NocPalette.amber,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${alert.category}: ${alert.title}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          if (alert.moduleId != null &&
                              alert.moduleId!.isNotEmpty)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => controller.openModuleFullscreen(
                                alert.moduleId!,
                                serverId: server.id,
                              ),
                              icon: const Icon(Icons.open_in_new, size: 13.5),
                              label: const Text(
                                'Ir al módulo',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          if (controller.canAdminister) ...[
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () =>
                                  controller.acknowledgeAlert(alert),
                              child: const Text(
                                'Reconocer',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                            PopupMenuButton<int>(
                              tooltip: 'Recordar en X días',
                              onSelected: (days) => controller.acknowledgeAlert(
                                alert,
                                snoozeDuration: Duration(days: days),
                              ),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 1,
                                  child: Text('Recordar en 1 día'),
                                ),
                                PopupMenuItem(
                                  value: 3,
                                  child: Text('Recordar en 3 días'),
                                ),
                                PopupMenuItem(
                                  value: 7,
                                  child: Text('Recordar en 7 días'),
                                ),
                                PopupMenuItem(
                                  value: 15,
                                  child: Text('Recordar en 15 días'),
                                ),
                                PopupMenuItem(
                                  value: 30,
                                  child: Text('Recordar en 30 días'),
                                ),
                              ],
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.snooze, size: 14),
                                    SizedBox(width: 3),
                                    Text(
                                      'Recordar…',
                                      style: TextStyle(fontSize: 11.5),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          _SystemInfoBanner(
            metrics: m,
            controller: controller,
            server: server,
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCols = constraints.maxWidth >= 780;
              final resourcesCard = _ResourcesCard(
                controller: controller,
                server: server,
                metrics: m,
              );
              final disksCard = _DisksCard(
                controller: controller,
                server: server,
                metrics: m,
              );
              if (twoCols) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: resourcesCard),
                    const SizedBox(width: 14),
                    Expanded(child: disksCard),
                  ],
                );
              }
              return Column(
                children: [
                  resourcesCard,
                  const SizedBox(height: 14),
                  disksCard,
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          _WatchedProcessesCard(
            controller: controller,
            server: server,
          ),
          const SizedBox(height: 14),
          _HealthChecksCard(
            controller: controller,
            server: server,
            runtime: runtime,
          ),
          const SizedBox(height: 14),
          // Servicios importantes + Certificados SSL (solo si Certbot está detectado)
          Builder(
            builder: (context) {
              final hasCerts =
                  runtime.moduleResults['letsencrypt']?.detected == true;
              final servicesCard = _KeyServicesSummaryCard(
                controller: controller,
                server: server,
                runtime: runtime,
              );
              if (!hasCerts) return servicesCard;

              final certsCard = _CertificatesSummaryCard(
                controller: controller,
                server: server,
                runtime: runtime,
              );
              return LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 780) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: servicesCard),
                        const SizedBox(width: 14),
                        Expanded(child: certsCard),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      servicesCard,
                      const SizedBox(height: 14),
                      certsCard,
                    ],
                  );
                },
              );
            },
          ),
          // Fail2Ban: solo si está detectado en este servidor
          if (runtime.moduleResults['fail2ban']?.detected == true) ...[
            const SizedBox(height: 14),
            _Fail2BanLiveSummaryCard(
              controller: controller,
              server: server,
              runtime: runtime,
            ),
          ],
          const SizedBox(height: 14),
          _NetworkCard(metrics: m),
          if (server.notes.isNotEmpty) ...[
            const SizedBox(height: 14),
            NocGlassCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Notas del servidor',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(server.notes),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _KeyServiceItem {
  const _KeyServiceItem({
    required this.label,
    required this.unit,
    required this.active,
    required this.stateLabel,
  });

  final String label;
  final String unit;
  final bool active;
  final String stateLabel;
}

class _KeyServicesSummaryCard extends StatelessWidget {
  const _KeyServicesSummaryCard({
    required this.controller,
    required this.server,
    required this.runtime,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerRuntimeState runtime;

  List<_KeyServiceItem> _collectKeyServices() {
    final seen = <String>{};
    final items = <_KeyServiceItem>[];

    void addItem(String label, String unit, bool active, String state) {
      if (seen.contains(unit)) return;
      seen.add(unit);
      items.add(
        _KeyServiceItem(
          label: label,
          unit: unit,
          active: active,
          stateLabel: state,
        ),
      );
    }

    final nginx = runtime.moduleResults['nginx']?.data as NginxData?;
    if (nginx != null) {
      addItem('Nginx', 'nginx', nginx.active, nginx.active ? 'active' : 'inactive');
    }

    final apache = runtime.moduleResults['apache']?.data as ApacheData?;
    if (apache != null) {
      addItem(
        'Apache (${apache.serviceName})',
        apache.serviceName,
        apache.active,
        apache.active ? 'active' : 'inactive',
      );
    }

    final mail = runtime.moduleResults['mail']?.data as MailServerData?;
    if (mail != null) {
      for (final e in mail.services.entries) {
        addItem(e.key, e.key, e.value == 'active', e.value);
      }
    }

    final wg = runtime.moduleResults['wireguard']?.data as WireGuardSnapshot?;
    if (wg != null) {
      for (final iface in wg.interfaces) {
        addItem('WireGuard ($iface)', 'wg-quick@$iface', true, 'active');
      }
    }

    final f2b = runtime.moduleResults['fail2ban']?.data as Fail2BanData?;
    if (f2b != null) {
      addItem(
        'Fail2Ban',
        'fail2ban',
        f2b.serviceActive,
        f2b.serviceActive ? 'active' : 'inactive',
      );
    }

    final relays =
        runtime.moduleResults['relays']?.data as List<DetectedRelayEntry>?;
    if (relays != null) {
      for (final rel in relays) {
        addItem(rel.name, rel.unit, rel.isActive, rel.status);
      }
    }

    final apps = runtime.moduleResults['linux_apps']?.data as List<DetectedAppEntry>?;
    if (apps != null) {
      for (final app in apps) {
        addItem(app.name, app.serviceName, app.isActive, app.status);
      }
    }

    return items;
  }

  Future<void> _action(
    BuildContext context,
    String unit,
    String action,
  ) async {
    try {
      final r = await controller.controlService(server.id, unit, action);
      await controller.loadModules(server.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            r.isSuccess
                ? '$unit: $action completado'
                : 'Error en $unit: ${r.stderr.trim()}',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _collectKeyServices();

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.miscellaneous_services,
                size: 18,
                color: NocPalette.cyan,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Servicios importantes',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
              if (runtime.modulesLoading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  tooltip: 'Reescanear servicios clave',
                  icon: const Icon(Icons.refresh, size: 17),
                  onPressed: () => controller.loadModules(server.id),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (items.isEmpty)
            Text(
              runtime.modulesLoading
                  ? 'Detectando servicios importantes…'
                  : 'Sin servicios detectados todavía. Pulsa refrescar o fija servicios en la pestaña Servicios.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 9,
                      color: item.active ? NocPalette.green : NocPalette.red,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Text(
                      item.stateLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: item.active ? NocPalette.green : NocPalette.red,
                      ),
                    ),
                    if (controller.canAdminister) ...[
                      const SizedBox(width: 6),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Reiniciar ${item.unit}',
                        icon: const Icon(Icons.restart_alt, size: 16),
                        onPressed: () => _action(context, item.unit, 'restart'),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Ver logs de ${item.unit}',
                        icon: const Icon(Icons.article_outlined, size: 16),
                        onPressed: () {
                          showDialog<void>(
                            context: context,
                            builder: (_) => LogViewerDialog(
                              title: 'Logs ${item.unit} (${server.name})',
                              loader: () => controller.fetchServiceLogs(
                                server.id,
                                item.unit,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _CertificatesSummaryCard extends StatelessWidget {
  const _CertificatesSummaryCard({
    required this.controller,
    required this.server,
    required this.runtime,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerRuntimeState runtime;

  @override
  Widget build(BuildContext context) {
    final res = runtime.moduleResults['letsencrypt'];
    final data = res?.data as LetsEncryptData?;

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.verified_user_outlined,
                size: 18,
                color: NocPalette.cyan,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  "Certificados SSL (Let's Encrypt)",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
              IconButton(
                tooltip: 'Comprobar certificados',
                icon: const Icon(Icons.refresh, size: 17),
                onPressed: () =>
                    controller.refreshSingleModule(server.id, 'letsencrypt'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (res == null && runtime.modulesLoading)
            Text(
              'Inspeccionando certificados…',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (data == null || !res!.detected)
            Text(
              'No se ha detectado Certbot / Let\'s Encrypt en este servidor.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (data.certificates.isEmpty)
            Text(
              'Certbot instalado sin certificados registrados.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else ...[
            Row(
              children: [
                Icon(
                  data.timerActive
                      ? Icons.autorenew
                      : Icons.warning_amber_rounded,
                  size: 14,
                  color: data.timerActive ? NocPalette.green : NocPalette.amber,
                ),
                const SizedBox(width: 6),
                Text(
                  data.timerActive
                      ? 'Auto-renovación activa'
                      : 'Timer systemd inactivo',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final cert in data.certificates)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Icon(
                      cert.isValid ? Icons.lock_outline : Icons.lock_open,
                      size: 15,
                      color: !cert.isValid || cert.daysRemaining <= 7
                          ? NocPalette.red
                          : (cert.daysRemaining <= 20
                              ? NocPalette.amber
                              : NocPalette.green),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cert.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w600,
                              fontSize: 12.5,
                            ),
                          ),
                          Text(
                            cert.domains.join(', '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: (!cert.isValid || cert.daysRemaining <= 7
                                ? NocPalette.red
                                : (cert.daysRemaining <= 20
                                    ? NocPalette.amber
                                    : NocPalette.green))
                            .withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        cert.isValid ? '${cert.daysRemaining} días' : 'CADUCADO',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: !cert.isValid || cert.daysRemaining <= 7
                              ? NocPalette.red
                              : (cert.daysRemaining <= 20
                                  ? NocPalette.amber
                                  : NocPalette.green),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Fail2BanLiveSummaryCard extends StatefulWidget {
  const _Fail2BanLiveSummaryCard({
    required this.controller,
    required this.server,
    required this.runtime,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerRuntimeState runtime;

  @override
  State<_Fail2BanLiveSummaryCard> createState() =>
      _Fail2BanLiveSummaryCardState();
}

class _Fail2BanLiveSummaryCardState extends State<_Fail2BanLiveSummaryCard> {
  bool _liveWatch = false;
  Timer? _timer;

  @override
  void didUpdateWidget(covariant _Fail2BanLiveSummaryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id) {
      _stopLive();
    }
  }

  void _toggleLive() {
    if (_liveWatch) {
      _stopLive();
    } else {
      setState(() => _liveWatch = true);
      widget.controller.refreshSingleModule(widget.server.id, 'fail2ban');
      _timer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted) {
          widget.controller.refreshSingleModule(widget.server.id, 'fail2ban');
        }
      });
    }
  }

  void _stopLive() {
    _timer?.cancel();
    _timer = null;
    if (mounted) setState(() => _liveWatch = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final res = widget.runtime.moduleResults['fail2ban'];
    final data = res?.data as Fail2BanData?;
    final unbannedDanger = data?.unbannedAttackers
            .where((a) => a.isActionableThreat)
            .toList() ??
        const <UnbannedAttacker>[];
    final hasDanger = data != null &&
        (!data.serviceActive || unbannedDanger.isNotEmpty);

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      borderColor: hasDanger ? NocPalette.red.withValues(alpha: 0.45) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 18,
                color: data == null
                    ? Colors.grey
                    : (!data.serviceActive
                        ? NocPalette.red
                        : (unbannedDanger.isNotEmpty
                            ? NocPalette.amber
                            : NocPalette.green)),
              ),
              const SizedBox(width: 8),
              const Text(
                'Seguridad · Fail2Ban (ataques en tiempo real)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const Spacer(),
              if (data != null) ...[
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    Icons.circle,
                    size: 8,
                    color: _liveWatch ? NocPalette.green : Colors.grey,
                  ),
                  label: Text(
                    _liveWatch ? 'En vivo (5s)' : 'Monitor 5s',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  selected: _liveWatch,
                  onSelected: (_) => _toggleLive(),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Ver log completo de Fail2Ban',
                  icon: const Icon(Icons.article_outlined, size: 18),
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => LogViewerDialog(
                        title: 'Fail2Ban log (${widget.server.name})',
                        loader: () async {
                          final r = await widget.controller.runAdHocCommand(
                            widget.server.id,
                            'tail -n 150 /var/log/fail2ban.log 2>/dev/null || journalctl -u fail2ban -n 150 --no-pager 2>&1',
                            withSudo: true,
                          );
                          return r.stdout.isNotEmpty ? r.stdout : r.stderr;
                        },
                      ),
                    );
                  },
                ),
              ],
              IconButton(
                tooltip: 'Actualizar Fail2Ban',
                icon: const Icon(Icons.refresh, size: 17),
                onPressed: () => widget.controller
                    .refreshSingleModule(widget.server.id, 'fail2ban'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (res == null && widget.runtime.modulesLoading)
            Text(
              'Comprobando estado de Fail2Ban…',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (data == null || !res!.detected)
            Text(
              'Fail2Ban no detectado en este servidor.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else ...[
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _SecurityStatBadge(
                  label: 'Estado',
                  value: data.serviceActive ? 'PROTEGIDO' : 'DETENIDO',
                  color: data.serviceActive ? NocPalette.green : NocPalette.red,
                ),
                _SecurityStatBadge(
                  label: unbannedDanger.isNotEmpty
                      ? 'Atacando sin bloquear'
                      : 'Intentos leves (<umbral)',
                  value: '${data.unbannedAttackers.length}',
                  color: unbannedDanger.isNotEmpty
                      ? NocPalette.red
                      : (data.unbannedAttackers.isNotEmpty
                          ? NocPalette.amber
                          : NocPalette.green),
                ),
                _SecurityStatBadge(
                  label: 'Ya bloqueadas (seguro)',
                  value: '${data.totalCurrentlyBanned}',
                  color: NocPalette.cyan,
                ),
                _SecurityStatBadge(
                  label: 'Total histórico',
                  value: '${data.totalHistoricalBanned}',
                  color: NocPalette.blue,
                ),
                if (widget.controller.canAdminister &&
                    data.totalCurrentlyBanned > 0)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: const Color(0xFF34D399),
                    ),
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Desbloquear todas las IPs'),
                          content: Text(
                            'Se desbloquearán ${data.totalCurrentlyBanned} IP(s) bloqueadas en todas las jails de ${widget.server.name}.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('Cancelar'),
                            ),
                            FilledButton.icon(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              icon: const Icon(Icons.lock_open, size: 16),
                              label: const Text('Desbloquear todas'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true || !context.mounted) return;
                      final res = await widget.controller
                          .unbanAllFail2BanIps(widget.server.id);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            res.isSuccess
                                ? 'Todas las IPs desbloqueadas en Fail2Ban.'
                                : 'Error al desbloquear: ${res.stderr.trim()}',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.lock_open, size: 14),
                    label: Text(
                      'Desbloquear todas (${data.totalCurrentlyBanned})',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
            if (data.unbannedAttackers.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (unbannedDanger.isNotEmpty
                          ? NocPalette.red
                          : NocPalette.amber)
                      .withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: (unbannedDanger.isNotEmpty
                            ? NocPalette.red
                            : NocPalette.amber)
                        .withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            unbannedDanger.isNotEmpty
                                ? 'IPs con intentos fallidos aún NO bloqueadas:'
                                : 'Intentos leves detectados (bajo umbral automático de Fail2Ban):',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: unbannedDanger.isNotEmpty
                                  ? const Color(0xFFF87171)
                                  : NocPalette.amber,
                            ),
                          ),
                        ),
                        if (widget.controller.canAdminister &&
                            unbannedDanger.length >= 2)
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              backgroundColor:
                                  NocPalette.red.withValues(alpha: 0.22),
                              foregroundColor: const Color(0xFFFCA5A5),
                            ),
                            onPressed: () async {
                              final count =
                                  await widget.controller.banAllFail2BanIps(
                                widget.server.id,
                                unbannedDanger
                                    .map((a) => (a.jail, a.ip))
                                    .toList(),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Bloqueadas $count/${unbannedDanger.length} amenaza(s) en Fail2Ban.',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.gpp_bad_outlined, size: 14),
                            label: Text(
                              'Bloquear amenazas (${unbannedDanger.length})',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final a in data.unbannedAttackers.take(6))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Text(
                              a.ip,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '[${a.jailsLabel}] · ${a.attempts} intento(s)${a.shortLastSeen.isNotEmpty ? " · últ. ${a.shortLastSeen}" : ""}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Colors.white70,
                              ),
                            ),
                            const Spacer(),
                            if (widget.controller.canAdminister)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () {
                                  showDialog<void>(
                                    context: context,
                                    builder: (_) => LogViewerDialog(
                                      title:
                                          'Detalle de ataque · ${a.ip} (${widget.server.name})',
                                      loader: () async {
                                        final r = await widget.controller
                                            .runAdHocCommand(
                                          widget.server.id,
                                          Fail2BanModule.buildIpDetailCommand(
                                              a.ip),
                                          withSudo: true,
                                        );
                                        return r.stdout.isNotEmpty
                                            ? r.stdout
                                            : r.stderr;
                                      },
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.manage_search, size: 14),
                                label: const Text(
                                  'Detalle',
                                  style: TextStyle(fontSize: 11),
                                ),
                              ),
                            if (widget.controller.canAdminister) ...[
                              const SizedBox(width: 6),
                              FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor:
                                      NocPalette.red.withValues(alpha: 0.2),
                                  foregroundColor: const Color(0xFFF87171),
                                ),
                                onPressed: () async {
                                  final r = await widget.controller.banFail2BanIp(
                                    widget.server.id,
                                    a.jail,
                                    a.ip,
                                  );
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        r.isSuccess
                                            ? 'IP ${a.ip} bloqueada en ${a.jail}'
                                            : 'Error: ${r.stderr.trim()}',
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.block, size: 14),
                                label: const Text(
                                  'Bloquear',
                                  style: TextStyle(fontSize: 11),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (data.recentAttackLines.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 140),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A0D14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: data.recentAttackLines.take(12).length,
                  itemBuilder: (_, idx) {
                    final line = data.recentAttackLines[idx];
                    final isBan = line.contains(' Ban ');
                    final isUnban = line.contains(' Unban ');
                    final color = isBan
                        ? const Color(0xFF38BDF8)
                        : (isUnban
                            ? const Color(0xFF34D399)
                            : const Color(0xFFFBBF24));
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: SelectableText(
                        line,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: color,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _SecurityStatBadge extends StatelessWidget {
  const _SecurityStatBadge({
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 10, color: Colors.white70),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _SystemInfoBanner extends StatelessWidget {
  const _SystemInfoBanner({
    required this.metrics,
    required this.controller,
    required this.server,
  });

  final ServerMetrics metrics;
  final CucuSysController controller;
  final ServerProfile server;

  void _openExplanationDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => _UpdateExplanationDialog(
        controller: controller,
        server: server,
        metrics: metrics,
      ),
    );
  }

  void _openApplyUpdatesDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => ApplyUpdatesDialog(
        controller: controller,
        server: server,
        metrics: metrics,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final serverId = server.id;
    final settings = controller.settings;
    final updates = metrics.updatesAvailable;
    final updatesWarn = updates != null &&
        settings.updatesWarningThreshold > 0 &&
        updates > settings.updatesWarningThreshold &&
        !controller.isAlertMuted(serverId, 'updates:pending');
    final daysWithoutUpdate = metrics.daysSinceLastUpdate;
    final staleWarn = daysWithoutUpdate != null &&
        settings.updatesMaxDaysWithoutUpdate > 0 &&
        daysWithoutUpdate >= settings.updatesMaxDaysWithoutUpdate &&
        !controller.isAlertMuted(serverId, 'updates:stale');
    final upDays = metrics.uptimeDays;
    final rebootWarn = metrics.needsReboot &&
        settings.rebootWarningUptimeDays > 0 &&
        upDays != null &&
        upDays >= settings.rebootWarningUptimeDays &&
        !controller.isAlertMuted(serverId, 'updates:reboot');

    String formatDays(int days) {
      if (days == 0) return 'Hoy';
      if (days == 1) return 'Hace 1 día';
      return 'Hace $days días';
    }

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 24,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _InfoItem('Hostname', metrics.hostname),
          _InfoItem('Sistema operativo', metrics.osPrettyName),
          _InfoItem('Kernel', '${metrics.kernel} (${metrics.architecture})'),
          _InfoItem(
            'Uptime',
            metrics.uptimeHuman,
            valueColor: rebootWarn ? NocPalette.amber : null,
          ),
          _InfoItem(
            'Carga (1/5/15m)',
            '${metrics.load1.toStringAsFixed(2)} / ${metrics.load5.toStringAsFixed(2)} / ${metrics.load15.toStringAsFixed(2)}',
          ),
          _InfoItem(
            'Servicios fallidos',
            '${metrics.failedServicesCount}',
            valueColor: metrics.failedServicesCount > 0 ? NocPalette.red : null,
          ),
          if (updates != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Actualizaciones',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      updates == 0 ? 'Al día (0)' : '$updates disponibles',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: updatesWarn
                                ? NocPalette.amber
                                : (updates == 0 ? NocPalette.green : null),
                          ),
                    ),
                    if (updates > 0 && controller.canAdminister) ...[
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _openApplyUpdatesDialog(context),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: NocPalette.green.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: NocPalette.green.withValues(alpha: 0.5),
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.system_update_alt,
                                size: 12,
                                color: NocPalette.green,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Actualizar',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: NocPalette.green,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (metrics.hasUpdateExplanation) ...[
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(5),
                        onTap: () => _openExplanationDialog(context),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 12,
                                color: NocPalette.cyan.withValues(alpha: 0.9),
                              ),
                              const SizedBox(width: 3),
                              Text(
                                'Ver explicación',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: NocPalette.cyan.withValues(alpha: 0.9),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (server.autoUpdateOnThreshold) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message:
                            'Auto-actualización programada al alcanzar el umbral de aviso (${server.autoUpdateWindowLabel})',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: NocPalette.cyan.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: NocPalette.cyan.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.schedule,
                                size: 12,
                                color: NocPalette.cyan,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Auto ${server.autoUpdateWindowLabel}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: NocPalette.cyan,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          if (metrics.unattendedUpgradesStatus !=
              UnattendedUpgradesStatus.unknown)
            _UnattendedUpgradesStatusItem(
              status: metrics.unattendedUpgradesStatus,
              canInstall: controller.canAdminister,
              onOpenDialog: () => showUnattendedUpgradesDialog(
                context,
                serverName: server.name,
                isActive: metrics.unattendedUpgradesStatus ==
                    UnattendedUpgradesStatus.active,
                statusLabel: metrics.unattendedUpgradesStatus.label,
                onInstall: controller.canAdminister
                    ? () async {
                        final res = await controller
                            .installUnattendedUpgrades(server.id);
                        return (
                          ok: res.isSuccess,
                          stdout: res.stdout,
                          stderr: res.stderr,
                        );
                      }
                    : null,
                onNotify: (msg, {isError = false}) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(msg),
                      backgroundColor: isError
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
                  );
                },
              ),
            ),
          if (daysWithoutUpdate != null)
            _InfoItem(
              'Última actualización',
              formatDays(daysWithoutUpdate),
              valueColor: staleWarn ? NocPalette.amber : null,
            ),
          if (metrics.needsReboot)
            _RebootRequiredStatusItem(
              pendingKernel: metrics.hasNewerKernel ? metrics.pendingKernel : null,
              uptimeDays: upDays,
              isWarning: rebootWarn,
              onTap: () => _openExplanationDialog(context),
            ),
        ],
      ),
    );
  }
}

class _UpdateExplanationDialog extends StatelessWidget {
  const _UpdateExplanationDialog({
    required this.controller,
    required this.server,
    required this.metrics,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final summary = metrics.buildUpdateSummarySentence(
      '${server.name} (${server.host})',
    );
    final reasons = metrics.buildUpdateReasons();
    final suites = metrics.updatesBySuite.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final pkgList = metrics.notableUpdatePackages.isNotEmpty
        ? metrics.notableUpdatePackages
        : metrics.sampleUpdatePackages;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(
            Icons.system_update_alt,
            size: 20,
            color: NocPalette.cyan,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Estado de actualizaciones · ${server.name}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.1),
                  ),
                ),
                child: Text(
                  summary,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (reasons.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'Por qué ocurre esto',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 6),
                for (final r in reasons)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 5),
                          child: Icon(
                            Icons.circle,
                            size: 6,
                            color: NocPalette.cyan,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            r,
                            style: const TextStyle(fontSize: 12.5, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (suites.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Desglose por repositorio',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: suites.map((e) {
                    final isSec = e.key.toLowerCase().contains('security');
                    final c = isSec ? NocPalette.amber : NocPalette.blue;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: c.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: c.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        '${e.key}: ${e.value}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: c,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
              if (pkgList.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  metrics.notableUpdatePackages.isNotEmpty
                      ? 'Paquetes destacados'
                      : 'Algunos paquetes pendientes',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: pkgList
                      .map(
                        (pkg) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Text(
                            pkg,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if ((metrics.updatesAvailable ?? 0) > 0 && controller.canAdminister)
          FilledButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              showDialog<void>(
                context: context,
                builder: (_) => ApplyUpdatesDialog(
                  controller: controller,
                  server: server,
                  metrics: metrics,
                ),
              );
            },
            icon: const Icon(Icons.system_update_alt, size: 17),
            label: const Text('Aplicar actualizaciones'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}

class _RebootRequiredStatusItem extends StatelessWidget {
  const _RebootRequiredStatusItem({
    required this.pendingKernel,
    required this.uptimeDays,
    required this.isWarning,
    this.onTap,
  });

  final String? pendingKernel;
  final int? uptimeDays;
  final bool isWarning;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = isWarning ? NocPalette.amber : NocPalette.cyan;
    final detail = pendingKernel != null
        ? 'Kernel $pendingKernel'
        : 'Requerido';
    final labelText =
        uptimeDays != null && uptimeDays! > 0 ? '$detail (${uptimeDays}d)' : detail;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Reinicio pendiente',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 2),
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.restart_alt, size: 13, color: color),
                const SizedBox(width: 5),
                Text(
                  labelText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _UnattendedUpgradesStatusItem extends StatelessWidget {
  const _UnattendedUpgradesStatusItem({
    required this.status,
    required this.canInstall,
    required this.onOpenDialog,
  });

  final UnattendedUpgradesStatus status;
  final bool canInstall;
  final VoidCallback onOpenDialog;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color) = switch (status) {
      UnattendedUpgradesStatus.active => (
          Icons.verified_outlined,
          NocPalette.green,
        ),
      UnattendedUpgradesStatus.inactive => (
          Icons.pause_circle_outline,
          NocPalette.amber,
        ),
      UnattendedUpgradesStatus.notInstalled => (
          Icons.info_outline,
          NocPalette.amber,
        ),
      UnattendedUpgradesStatus.unknown => (
          Icons.help_outline,
          Colors.white54,
        ),
    };
    final needsActivation = status == UnattendedUpgradesStatus.notInstalled ||
        status == UnattendedUpgradesStatus.inactive;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Unattended-upgrades',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: onOpenDialog,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: color.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 13, color: color),
                    const SizedBox(width: 5),
                    Text(
                      status.label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (needsActivation && canInstall) ...[
              const SizedBox(width: 6),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: onOpenDialog,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: NocPalette.green.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: NocPalette.green.withValues(alpha: 0.45),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.download_done,
                        size: 13,
                        color: NocPalette.green,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'Activar',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: NocPalette.green,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(width: 6),
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: onOpenDialog,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 13,
                      color: NocPalette.cyan.withValues(alpha: 0.85),
                    ),
                    const SizedBox(width: 3),
                    Text(
                      'Qué es',
                      style: TextStyle(
                        fontSize: 11,
                        color: NocPalette.cyan.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _InfoItem extends StatelessWidget {
  const _InfoItem(this.label, this.value, {this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: valueColor,
              ),
        ),
      ],
    );
  }
}

class _ResourcesCard extends StatelessWidget {
  const _ResourcesCard({
    required this.controller,
    required this.server,
    required this.metrics,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerMetrics metrics;

  Future<void> _openMonitoring(BuildContext context) async {
    final res = await showDialog<ServerMonitoringResult>(
      context: context,
      builder: (_) => ServerMonitoringDialog(
        controller: controller,
        server: server,
      ),
    );
    if (res == null) return;
    await controller.updateServerMonitoring(
      server.id,
      templateId: res.templateId,
      updateTemplateId: true,
      monitoringConfig: res.monitoringConfig,
      clearMonitoringConfig: res.monitoringConfig == null,
      monitoringPaused: res.monitoringPaused,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cpuEval = controller.evaluatedCpuFor(server)!;
    final swapEval = controller.evaluatedSwapFor(server)!;

    final cpuModeText = cpuEval.mode == CpuEvaluationMode.realtime
        ? 'Tiempo real'
        : (cpuEval.usedLoad5Fallback
            ? 'Media 5m (load5): ${cpuEval.evaluatedPercent.toStringAsFixed(1)}%'
            : 'Media ${cpuEval.windowMinutes}m: ${cpuEval.evaluatedPercent.toStringAsFixed(1)}%');
    final cpuTrailing = cpuEval.mode == CpuEvaluationMode.realtime
        ? '${metrics.cpuUsagePercent.toStringAsFixed(1)}% · W:${cpuEval.warningPercent.toStringAsFixed(0)}% C:${cpuEval.criticalPercent.toStringAsFixed(0)}%'
        : '$cpuModeText · actual ${metrics.cpuUsagePercent.toStringAsFixed(1)}%';

    final swapMinText = swapEval.minAbsoluteMb > 0
        ? ' · mín ${formatMegabytes(swapEval.minAbsoluteMb)}'
        : '';
    final swapSuppressedText =
        swapEval.suppressedByMinAbsolute ? ' (bajo mín.)' : '';
    final swapTrailing = metrics.swapTotalMb == 0
        ? 'Sin swap'
        : '${formatMegabytes(metrics.swapUsedMb)} / ${formatMegabytes(metrics.swapTotalMb)} (${metrics.swapUsedPercent.toStringAsFixed(0)}%$swapMinText$swapSuppressedText)';

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'CPU y Memoria',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
              if (controller.canAdminister)
                Tooltip(
                  message: 'Configurar umbrales de CPU, SWAP y monitorización',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => _openMonitoring(context),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.tune, size: 16, color: NocPalette.cyan),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          MetricBar(
            label:
                'CPU (${metrics.cpuCores} núcleos · W:${cpuEval.warningPercent.toStringAsFixed(0)}% C:${cpuEval.criticalPercent.toStringAsFixed(0)}%)',
            percent: cpuEval.evaluatedPercent,
            overrideColor: severityColor(cpuEval.status),
            trailing: cpuTrailing,
          ),
          const SizedBox(height: 14),
          MetricBar(
            label: 'Memoria RAM',
            percent: metrics.memUsedPercent,
            warningThreshold: 88,
            criticalThreshold: 95,
            trailing:
                '${formatMegabytes(metrics.memUsedMb)} / ${formatMegabytes(metrics.memTotalMb)} (${metrics.memUsedPercent.toStringAsFixed(0)}%)',
          ),
          const SizedBox(height: 14),
          MetricBar(
            label:
                'Swap (W:${swapEval.warningPercent.toStringAsFixed(0)}% C:${swapEval.criticalPercent.toStringAsFixed(0)}%)',
            percent: metrics.swapUsedPercent,
            overrideColor: metrics.swapTotalMb == 0
                ? NocPalette.green
                : severityColor(swapEval.status),
            trailing: swapTrailing,
          ),
        ],
      ),
    );
  }
}

class _DisksCard extends StatelessWidget {
  const _DisksCard({
    required this.controller,
    required this.server,
    required this.metrics,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerMetrics metrics;

  Future<void> _configureMount(
    BuildContext context,
    EvaluatedDisk evaluated,
  ) async {
    final policy = controller.effectivePolicyFor(server);
    final res = await showDialog<FilesystemRuleEditorResult>(
      context: context,
      builder: (_) => FilesystemRuleEditorDialog(
        existing: evaluated.rule,
        initialMountPoint: evaluated.disk.mountPoint,
        availableGroups: policy.filesystemGroups,
        detectedMountPoints: metrics.disks.map((d) => d.mountPoint).toList(),
        defaultWarningPercent: policy.diskDefaultWarningPercent,
        defaultCriticalPercent: policy.diskDefaultCriticalPercent,
        defaultInodeWarningPercent: policy.inodeDefaultWarningPercent,
        defaultInodeCriticalPercent: policy.inodeDefaultCriticalPercent,
      ),
    );
    if (res == null) return;
    await controller.upsertFilesystemRule(
      server.id,
      res.rule,
      newGroup: res.newGroup,
    );
  }

  Future<void> _openMonitoring(BuildContext context) async {
    final res = await showDialog<ServerMonitoringResult>(
      context: context,
      builder: (_) => ServerMonitoringDialog(
        controller: controller,
        server: server,
      ),
    );
    if (res == null) return;
    await controller.updateServerMonitoring(
      server.id,
      templateId: res.templateId,
      updateTemplateId: true,
      monitoringConfig: res.monitoringConfig,
      clearMonitoringConfig: res.monitoringConfig == null,
      monitoringPaused: res.monitoringPaused,
    );
  }

  @override
  Widget build(BuildContext context) {
    final fsEval = controller.evaluatedFilesystemsFor(server);
    final groupedMounts = <String>{
      for (final g in fsEval.groups)
        for (final d in g.members) normalizeMountPoint(d.mountPoint),
    };
    final evalByMount = {
      for (final d in fsEval.disks) normalizeMountPoint(d.disk.mountPoint): d,
    };
    final standaloneDisks = fsEval.disks
        .where((d) => !groupedMounts.contains(normalizeMountPoint(d.disk.mountPoint)))
        .toList();

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Almacenamiento',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
              if (controller.canAdminister)
                Tooltip(
                  message: 'Configurar conjuntos lógicos y umbrales de FS',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => _openMonitoring(context),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.tune, size: 16, color: NocPalette.cyan),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (metrics.disks.isEmpty && fsEval.missingMounts.isEmpty)
            const Text('No se detectaron particiones.')
          else ...[
            // 0. Puntos de montaje esperados que NO están montados
            for (final missing in fsEval.missingMounts) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: NocPalette.red.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: NocPalette.red.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.disc_full,
                      size: 16,
                      color: NocPalette.red,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Desmontado: ${missing.mountPoint} (esperado montado)',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: NocPalette.red,
                        ),
                      ),
                    ),
                    const _StatusBadge(status: MonitorSeverity.critical),
                  ],
                ),
              ),
            ],
            // 1. Conjuntos lógicos de FS (cálculo agregado en bytes exactos)
            for (final group in fsEval.groups) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: severityColor(group.status).withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: severityColor(group.status).withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.folder_copy_outlined,
                          size: 15,
                          color: severityColor(group.status),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Conjunto: ${group.group.name} (${group.members.length} FS)',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                        _StatusBadge(status: group.status),
                      ],
                    ),
                    const SizedBox(height: 6),
                    MetricBar(
                      label:
                          'Ocupación global (W:${group.group.warningPercent.toStringAsFixed(0)}% C:${group.group.criticalPercent.toStringAsFixed(0)}%)',
                      percent: group.usedPercent,
                      overrideColor: severityColor(group.status),
                      trailing:
                          '${formatBytes(group.usedBytes)} / ${formatBytes(group.totalBytes)} (${group.usedPercent.toStringAsFixed(1)}%)',
                    ),
                    const SizedBox(height: 8),
                    for (final member in group.members) ...[
                      Builder(
                        builder: (context) {
                          final ev = evalByMount[
                              normalizeMountPoint(member.mountPoint)];
                          return Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Row(
                              children: [
                                const SizedBox(width: 6),
                                const Icon(
                                  Icons.subdirectory_arrow_right,
                                  size: 13,
                                  color: Colors.white54,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    '${member.mountPoint} (${member.filesystem})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                ),
                                Text(
                                  '${member.used} / ${member.size} (${member.usedPercent.toStringAsFixed(0)}%)',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(fontSize: 11),
                                ),
                                if (ev != null && controller.canAdminister) ...[
                                  const SizedBox(width: 4),
                                  InkWell(
                                    borderRadius: BorderRadius.circular(4),
                                    onTap: () => _configureMount(context, ev),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.tune,
                                        size: 13,
                                        color: Colors.white54,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
            // 2. Sistemas de archivos independientes
            for (final ev in standaloneDisks) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MetricBar(
                          label:
                              '${ev.disk.mountPoint} (${ev.disk.filesystem})${ev.excluded ? ' · Excluido' : (ev.hasCustomThresholds ? ' · W:${ev.warningPercent.toStringAsFixed(0)}% C:${ev.criticalPercent.toStringAsFixed(0)}%' : '')}',
                          percent: ev.disk.usedPercent,
                          overrideColor: ev.readOnlyAlert
                              ? NocPalette.red
                              : (ev.excluded
                                  ? Colors.grey
                                  : severityColor(ev.status)),
                          trailing:
                              '${ev.disk.used} / ${ev.disk.size} (${ev.disk.usedPercent.toStringAsFixed(0)}%)',
                        ),
                        if (ev.isReadOnly ||
                            (ev.disk.inodesUsedPercent != null &&
                                (ev.disk.inodesUsedPercent! >= 50 ||
                                    !ev.inodeStatus.isOk))) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              if (ev.isReadOnly)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        NocPalette.red.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color:
                                          NocPalette.red.withValues(alpha: 0.5),
                                    ),
                                  ),
                                  child: const Text(
                                    'SOLO LECTURA (ro)',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                      color: NocPalette.red,
                                    ),
                                  ),
                                ),
                              if (ev.disk.inodesUsedPercent != null &&
                                  (ev.disk.inodesUsedPercent! >= 50 ||
                                      !ev.inodeStatus.isOk))
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: severityColor(ev.inodeStatus)
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: severityColor(ev.inodeStatus)
                                          .withValues(alpha: 0.4),
                                    ),
                                  ),
                                  child: Text(
                                    'Inodos ${ev.disk.inodesUsedPercent!.toStringAsFixed(0)}% (W:${ev.inodeWarningPercent.toStringAsFixed(0)}% C:${ev.inodeCriticalPercent.toStringAsFixed(0)}%)',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600,
                                      color: severityColor(ev.inodeStatus),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (controller.canAdminister) ...[
                    const SizedBox(width: 6),
                    Tooltip(
                      message:
                          'Configurar umbrales, inodos o agrupar ${ev.disk.mountPoint}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _configureMount(context, ev),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(
                            Icons.tune,
                            size: 15,
                            color: Colors.white60,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 11),
            ],
          ],
        ],
      ),
    );
  }
}

class _WatchedProcessesCard extends StatelessWidget {
  const _WatchedProcessesCard({
    required this.controller,
    required this.server,
  });

  final CucuSysController controller;
  final ServerProfile server;

  Future<void> _addOrEditProcess(
    BuildContext context, [
    ProcessMonitorRule? existing,
  ]) async {
    final result = await showDialog<ProcessMonitorRule>(
      context: context,
      builder: (_) => ProcessRuleEditorDialog(existing: existing),
    );
    if (result == null) return;
    await controller.upsertProcessRule(server.id, result);
  }

  @override
  Widget build(BuildContext context) {
    final processes = controller.evaluatedProcessesFor(server);

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.account_tree_outlined,
                size: 18,
                color: NocPalette.cyan,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Procesos supervisados${processes.isNotEmpty ? ' (${processes.length})' : ''}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              if (controller.canAdminister)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _addOrEditProcess(context),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Añadir proceso', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (processes.isEmpty)
            Text(
              'Sin procesos personalizados configurados. Añade procesos con rango min/max de instancias o asigna una plantilla de monitorización.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final pe in processes)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 9,
                      color: pe.pendingCheck
                          ? Colors.grey
                          : severityColor(pe.status),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  pe.rule.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (pe.fromTemplate) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: NocPalette.cyan
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    'Plantilla',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      color: NocPalette.cyan,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Text(
                            '${pe.rule.matchFullCommand ? 'pgrep -f' : 'pgrep -x'} "${pe.rule.pattern}" · esperado: ${pe.rule.expectedRangeLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      pe.pendingCheck
                          ? 'Pendiente…'
                          : '${pe.actualCount} inst.',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: pe.pendingCheck
                            ? Colors.white60
                            : severityColor(pe.status),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!pe.pendingCheck) _StatusBadge(status: pe.status),
                    if (controller.canAdminister) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: pe.fromTemplate
                            ? 'Sobrescribir regla en este servidor'
                            : 'Editar proceso',
                        icon: const Icon(Icons.edit_outlined, size: 15),
                        onPressed: () => _addOrEditProcess(context, pe.rule),
                      ),
                      if (!pe.fromTemplate)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Eliminar regla',
                          icon: const Icon(Icons.delete_outline, size: 15),
                          onPressed: () => controller.removeProcessRule(
                            server.id,
                            pe.rule.id,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _HealthChecksCard extends StatelessWidget {
  const _HealthChecksCard({
    required this.controller,
    required this.server,
    required this.runtime,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerRuntimeState runtime;

  Future<void> _addOrEdit(
    BuildContext context, [
    HealthCheckRule? existing,
  ]) async {
    final res = await showDialog<HealthCheckRule>(
      context: context,
      builder: (_) => HealthCheckRuleEditorDialog(existing: existing),
    );
    if (res == null) return;
    await controller.upsertHealthCheckRule(server.id, res);
  }

  Future<void> _openDiscoverDialog(BuildContext context) async {
    final discovered = controller.discoveredWebsitesFor(server);
    final policy = controller.effectivePolicyFor(server);
    final monitoredHosts = <String>{};
    for (final h in policy.activeHealthChecks) {
      if (h.type != HealthCheckType.http) continue;
      final resolved = h.resolveTarget(server.host).toLowerCase();
      final norm = resolved.contains('://') ? resolved : 'https://$resolved';
      final uri = Uri.tryParse(norm);
      if (uri != null && uri.host.isNotEmpty) {
        monitoredHosts.add(uri.host.toLowerCase());
      }
    }
    final chosen = await showDialog<List<HealthCheckRule>>(
      context: context,
      builder: (_) => DiscoverWebsitesDialog(
        controller: controller,
        server: server,
        candidates: discovered,
        alreadyMonitoredHosts: monitoredHosts,
      ),
    );
    if (chosen != null && chosen.isNotEmpty) {
      await controller.addHealthCheckRules(server.id, chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final policy = controller.effectivePolicyFor(server);
    final rules = controller.effectiveHealthChecksFor(server);
    final discovered = controller.discoveredWebsitesFor(server);
    final resultById = {
      for (final r in runtime.healthCheckResults) r.rule.id: r,
    };

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.language_outlined,
                    size: 18,
                    color: NocPalette.cyan,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Webs del VPS y Healthchecks${rules.isNotEmpty ? ' (${rules.length})' : ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
              if (controller.canAdminister) ...[
                Tooltip(
                  message: policy.autoDetectWebsites
                      ? 'Autodetección automática activa (Nginx / Apache / Caddy / Let\'s Encrypt). Pulsa para elegir manualmente.'
                      : 'Modo controlado (sin falsos positivos). Pulsa "Detectar webs" para elegir las del VPS o activa Auto-web.',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => controller.setAutoDetectWebsites(
                      server.id,
                      !policy.autoDetectWebsites,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: (policy.autoDetectWebsites
                                ? NocPalette.cyan
                                : Colors.grey)
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: (policy.autoDetectWebsites
                                  ? NocPalette.cyan
                                  : Colors.grey)
                              .withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            policy.autoDetectWebsites
                                ? Icons.auto_awesome
                                : Icons.auto_awesome_outlined,
                            size: 13,
                            color: policy.autoDetectWebsites
                                ? NocPalette.cyan
                                : Colors.grey,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            policy.autoDetectWebsites
                                ? 'Auto-web: ON'
                                : 'Auto-web: OFF',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: policy.autoDetectWebsites
                                  ? NocPalette.cyan
                                  : Colors.grey,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (discovered.isNotEmpty)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _openDiscoverDialog(context),
                    icon: const Icon(Icons.travel_explore, size: 15),
                    label: Text(
                      'Detectar webs (${discovered.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
              if (rules.isNotEmpty)
                IconButton(
                  tooltip: 'Comprobar webs y healthchecks ahora',
                  icon: runtime.healthChecksLoading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 17),
                  onPressed: runtime.healthChecksLoading
                      ? null
                      : () => controller.runHealthChecks(server.id),
                ),
              if (controller.canAdminister)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _addOrEdit(context),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text(
                    'Añadir URL',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (rules.isEmpty)
            Text(
              discovered.isNotEmpty
                  ? 'Se detectaron ${discovered.length} dominio(s) en este VPS. Pulsa "Detectar webs (${discovered.length})" para probarlos y elegir cuáles monitorizar, activa "Auto-web" o añade una URL manual.'
                  : 'Sin webs ni healthchecks configurados. Pulsa "+ Añadir URL" para vigilar una página HTTP/HTTPS o un puerto TCP.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final rule in rules) ...[
              Builder(
                builder: (context) {
                  final res = resultById[rule.id];
                  final fromTpl =
                      policy.templateHealthCheckIds.contains(rule.id);
                  final isAuto = rule.autoDetected;
                  final sourceTag = isAuto
                      ? (rule.discoverySources.isNotEmpty
                          ? 'Auto · ${rule.discoverySources.join(' + ')}'
                          : 'Auto')
                      : (fromTpl
                          ? 'Plantilla'
                          : (rule.type == HealthCheckType.http ? 'HTTP' : 'TCP'));
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 9,
                          color: res == null
                              ? Colors.grey
                              : severityColor(res.status),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      rule.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (isAuto
                                              ? NocPalette.cyan
                                              : Colors.white)
                                          .withValues(alpha: isAuto ? 0.14 : 0.08),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      sourceTag,
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        color: isAuto ? NocPalette.cyan : null,
                                        fontWeight: isAuto
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                res != null
                                    ? '${res.resolvedTarget} · ${res.detailSummary}'
                                    : '${rule.resolveTarget(server.host)} · Comprobando…',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (res != null) _StatusBadge(status: res.status),
                        if (controller.canAdminister) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: isAuto
                                ? 'Personalizar esta web como URL manual'
                                : (fromTpl
                                    ? 'Sobrescribir en este servidor'
                                    : 'Editar URL / healthcheck'),
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            onPressed: () => _addOrEdit(context, rule),
                          ),
                          if (isAuto)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Ocultar / ignorar esta web autodetectada',
                              icon: const Icon(
                                Icons.visibility_off_outlined,
                                size: 15,
                              ),
                              onPressed: () => controller.ignoreAutoWebsite(
                                server.id,
                                rule.name,
                              ),
                            )
                          else if (!fromTpl)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Eliminar healthcheck',
                              icon: const Icon(Icons.delete_outline, size: 15),
                              onPressed: () => controller.removeHealthCheckRule(
                                server.id,
                                rule.id,
                              ),
                            ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
          if (policy.ignoredWebUrls.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '${policy.ignoredWebUrls.length} web(s) autodetectada(s) ocultada(s)',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(fontSize: 11),
                ),
                if (controller.canAdminister) ...[
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => controller.restoreIgnoredWebsites(server.id),
                    child: const Text(
                      'Restaurar',
                      style: TextStyle(
                        fontSize: 11,
                        color: NocPalette.cyan,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final MonitorSeverity status;

  @override
  Widget build(BuildContext context) {
    final c = severityColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: c.withValues(alpha: 0.45)),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: c,
        ),
      ),
    );
  }
}

class _NetworkCard extends StatelessWidget {
  const _NetworkCard({required this.metrics});

  final ServerMetrics metrics;

  @override
  Widget build(BuildContext context) {
    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Interfaces de red',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
          const SizedBox(height: 10),
          if (metrics.networkInterfaces.isEmpty)
            const Text('No se detectaron interfaces globales IPv4.')
          else
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: metrics.networkInterfaces.map((nic) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${nic.name} · ${nic.ipAddress}',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'RX ↓ ${formatBytes(nic.rxBytes)}   TX ↑ ${formatBytes(nic.txBytes)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}
