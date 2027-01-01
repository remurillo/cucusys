import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import '../dialogs/about_cucusys_dialog.dart';
import '../dialogs/alerts_center_dialog.dart';
import '../dialogs/batch_updates_dialog.dart';
import '../dialogs/help_center_dialog.dart';
import '../dialogs/monitoring_templates_dialog.dart';
import '../dialogs/server_editor_dialog.dart';
import '../widgets/noc_chrome.dart';
import 'module_fullscreen_view.dart';
import 'modules_catalog_view.dart';
import 'overview_dashboard.dart';
import 'server_detail_view.dart';
import 'settings_view.dart';
import 'topology_view.dart';

class HomeShell extends StatelessWidget {
  const HomeShell({super.key, required this.controller});

  final CucuSysController controller;

  Future<void> _openAddServer(BuildContext context) async {
    final created = await showDialog<ServerProfile>(
      context: context,
      builder: (_) => ServerEditorDialog(controller: controller),
    );
    if (created != null) {
      await controller.addServer(created);
    }
  }

  Future<void> _openEditServer(
    BuildContext context,
    ServerProfile server,
  ) async {
    final updated = await showDialog<ServerProfile>(
      context: context,
      builder: (_) => ServerEditorDialog(
        controller: controller,
        existing: server,
      ),
    );
    if (updated != null) {
      await controller.updateServer(updated);
    }
  }

  Future<void> _confirmDeleteServer(
    BuildContext context,
    ServerProfile server,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar servidor'),
        content: Text(
          '¿Seguro que quieres eliminar "${server.name}" (${server.host}) de CucuSys?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteServer(server.id);
    }
  }

  void _openSettings({int tabIndex = 0}) {
    controller.setWorkspaceView(
      WorkspaceView.settings,
      settingsTabIndex: tabIndex,
    );
  }

  void _openAbout(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => AboutCucuSysDialog(controller: controller),
    );
  }

  void _openHelp(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => HelpCenterDialog(controller: controller),
    );
  }

  Future<void> _quickExport(BuildContext context) async {
    final jsonText = controller.exportProfilesJson();
    final chosenPath = await controller.saveJsonFile(
      suggestedName: 'cucusys_servers_export.json',
    );
    if (chosenPath == null) return;
    final finalPath = chosenPath.toLowerCase().endsWith('.json')
        ? chosenPath
        : '$chosenPath.json';
    final outFile = File(finalPath);
    await outFile.writeAsString(jsonText);
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Exportado sin secretos a ${outFile.path} (y copiado al portapapeles).',
        ),
      ),
    );
  }

  void _openAlertsDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertsCenterDialog(controller: controller),
    );
  }

  void _openTemplatesDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => MonitoringTemplatesDialog(controller: controller),
    );
  }

  void _openBatchUpdates(BuildContext context) {
    final candidates = controller.servers.map((srv) {
      final st = controller.runtimeFor(srv.id);
      return BatchUpdateCandidate(
        id: srv.id,
        name: srv.name,
        host: srv.host,
        pendingUpdates: st.metrics?.updatesAvailable ?? 0,
        hasUpdatesAlert: controller.serverHasUpdatesAlert(srv.id),
        isOnline: st.isOnline == true,
        isPaused: srv.monitoringPaused,
        autoUpdateWindow:
            srv.autoUpdateOnThreshold ? srv.autoUpdateWindowLabel : null,
      );
    }).toList();
    showBatchUpdatesDialog(
      context,
      candidates: candidates,
      warningThreshold: controller.settings.updatesWarningThreshold,
      onApplyServer: (serverId) async {
        final res = await controller.applySystemUpdatesOnce(serverId);
        return (
          ok: res.isSuccess,
          message: res.isSuccess
              ? 'Actualizaciones aplicadas correctamente'
              : (res.stderr.trim().isNotEmpty
                  ? res.stderr.trim()
                  : 'Error (código ${res.exitCode})'),
        );
      },
      onAllDone: () => controller.refreshAllServers(includeModules: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedServer;
    final health = controller.healthSummary;
    final filtered = controller.filteredServers;
    final sparklineValues =
        controller.timeline.map((e) => e.avgCpuPercent).toList();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f1): () => _openHelp(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: NocBackdrop(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              // COLUMNA IZQUIERDA (estilo model_interfaz.jpeg)
              SizedBox(
                width: 286,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Cabecera CUCUSYS
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
                      child: Row(
                        children: [
                          Image.asset(
                            'assets/icons/cucusys.png',
                            width: 30,
                            height: 30,
                            filterQuality: FilterQuality.medium,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      'CUCUSYS',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.5,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Tooltip(
                                      message:
                                          'Cambiar modo de operación (Local / Monitor)',
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: controller.openModeSelector,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: (controller.isMonitorMode
                                                    ? NocPalette.cyan
                                                    : NocPalette.green)
                                                .withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                              color: (controller.isMonitorMode
                                                      ? NocPalette.cyan
                                                      : NocPalette.green)
                                                  .withValues(alpha: 0.45),
                                            ),
                                          ),
                                          child: Text(
                                            controller
                                                .operationMode.shortLabel,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: controller.isMonitorMode
                                                  ? NocPalette.cyan
                                                  : NocPalette.green,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Text(
                                  controller.isMonitorMode &&
                                          controller.activeRemoteProfile != null
                                      ? 'Monitor · ${controller.activeRemoteProfile!.name}'
                                      : 'Control modular de sistemas Linux',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(fontSize: 10.5),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Bloque compacto de KPIs + Sparkline (el anillo de Salud Global
                    // se muestra en el centro de la Topología para dejar más sitio
                    // a la lista completa de servidores en la barra lateral).
                    NocGlassCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          _MiniStat(
                            value: '${health.onlineCount}',
                            label: 'Online',
                            color: NocPalette.green,
                          ),
                          const SizedBox(width: 10),
                          _MiniStat(
                            value: '${health.detectedModulesCount}',
                            label: 'Módulos',
                            color: NocPalette.cyan,
                          ),
                          const SizedBox(width: 10),
                          _MiniStat(
                            value: '${health.avgCpuPercent.toStringAsFixed(0)}%',
                            label: 'CPU',
                            color: Colors.white,
                          ),
                          const Spacer(),
                          MiniSparkline(values: sparklineValues),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Lista de servidores Linux (prioritaria para ver todos de un vistazo)
                    Expanded(
                      flex: 5,
                      child: NocGlassCard(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'SERVIDORES (${controller.servers.length})',
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(letterSpacing: 1.0),
                                ),
                                const Spacer(),
                                Tooltip(
                                  message:
                                      'Salud global: ${health.score}% (${health.label})',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () => _openAlertsDialog(context),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: (health.score >= 85
                                                ? NocPalette.green
                                                : (health.score >= 60
                                                    ? NocPalette.amber
                                                    : NocPalette.red))
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: (health.score >= 85
                                                  ? NocPalette.green
                                                  : (health.score >= 60
                                                      ? NocPalette.amber
                                                      : NocPalette.red))
                                              .withValues(alpha: 0.42),
                                        ),
                                      ),
                                      child: Text(
                                        '${health.score}%',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: health.score >= 85
                                              ? NocPalette.green
                                              : (health.score >= 60
                                                  ? NocPalette.amber
                                                  : NocPalette.red),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (controller.canAdminister) ...[
                                  const SizedBox(width: 6),
                                  InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () => _openAddServer(context),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(Icons.add, size: 17),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              onChanged: controller.setSidebarQuery,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(
                                prefixIcon: Icon(Icons.search, size: 15),
                                hintText: 'Filtrar…',
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 7,
                                ),
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Expanded(
                              child: filtered.isEmpty
                                  ? Center(
                                      child: Text(
                                        controller.servers.isEmpty
                                            ? 'Sin servidores'
                                            : 'Sin coincidencias',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    )
                                  : ListView.builder(
                                      itemCount: filtered.length,
                                      itemBuilder: (context, index) {
                                        final srv = filtered[index];
                                        final st = controller.runtimeFor(srv.id);
                                        final isSel = selected?.id == srv.id;
                                        final srvAlerts =
                                            controller.activeAlertsForServer(srv);
                                        return _NocServerRow(
                                          server: srv,
                                          runtime: st,
                                          hasCritical: controller
                                              .serverHasCritical(srv.id),
                                          hasWarning: controller
                                              .serverHasWarning(srv.id),
                                          alertCount: srvAlerts.length,
                                          selected: isSel,
                                          onTap: () =>
                                              controller.selectServer(srv.id),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Bloque inferior: Actividad reciente
                    Expanded(
                      flex: 2,
                      child: NocGlassCard(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ACTIVIDAD RECIENTE',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(letterSpacing: 1.0),
                            ),
                            const SizedBox(height: 6),
                            Expanded(
                              child: controller.recentEvents.isEmpty
                                  ? Text(
                                      'Esperando eventos…',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    )
                                  : ListView.builder(
                                      itemCount:
                                          controller.recentEvents.length.clamp(0, 15),
                                      itemBuilder: (context, index) {
                                        final ev =
                                            controller.recentEvents[index];
                                        final color = switch (ev.severity) {
                                          ActivitySeverity.success =>
                                            NocPalette.green,
                                          ActivitySeverity.warning =>
                                            NocPalette.amber,
                                          ActivitySeverity.critical =>
                                            NocPalette.red,
                                          ActivitySeverity.info =>
                                            NocPalette.cyan,
                                        };
                                        final hh = ev.timestamp.hour
                                            .toString()
                                            .padLeft(2, '0');
                                        final mm = ev.timestamp.minute
                                            .toString()
                                            .padLeft(2, '0');
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 4),
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '› ',
                                                style: TextStyle(
                                                  color: color,
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 11,
                                                ),
                                              ),
                                              Expanded(
                                                child: Text(
                                                  '${ev.source}: ${ev.message}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: color.withValues(
                                                      alpha: 0.9,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                '$hh:$mm',
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.white38,
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // ÁREA PRINCIPAL (Barra de pills superior + contenido + Timeline inferior)
              Expanded(
                child: Column(
                  children: [
                    // Barra superior tipo pills flotantes (model_interfaz.jpeg)
                    _TopPillsBar(
                      controller: controller,
                      onAddServer: () => _openAddServer(context),
                      onBatchUpdates: () => _openBatchUpdates(context),
                      onTemplates: () => _openTemplatesDialog(context),
                      onExport: () => _quickExport(context),
                      onAlerts: () => _openAlertsDialog(context),
                      onSettings: _openSettings,
                      onHelp: () => _openHelp(context),
                      onAbout: () => _openAbout(context),
                    ),
                    const SizedBox(height: 10),
                    if (controller.isMonitorMode &&
                        controller.activeRemoteProfile != null &&
                        controller.activeView != WorkspaceView.settings) ...[
                      Builder(
                        builder: (context) {
                          final connState = controller.remoteConnectionState;
                          final isConn =
                              connState == RemoteConnectionState.connected;
                          final isErr =
                              connState == RemoteConnectionState.error;
                          final statusColor = isConn
                              ? NocPalette.green
                              : (isErr ? NocPalette.red : NocPalette.amber);
                          final effectiveRoleLabel =
                              controller.remoteRole.label != 'Desconocido'
                                  ? controller.remoteRole.label
                                  : controller
                                      .activeRemoteProfile!.roleHint.label;
                          final verPart = controller.remoteServerVersion != null
                              ? ' · v${controller.remoteServerVersion}'
                              : '';
                          final errPart =
                              controller.remoteError != null && !isConn
                                  ? ' · ${controller.remoteError}'
                                  : '';
                          return NocGlassCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            borderColor: statusColor.withValues(alpha: 0.45),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.circle,
                                  size: 9,
                                  color: statusColor,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Modo Monitor · ${controller.activeRemoteProfile!.name}$verPart · ${connState.label} · $effectiveRoleLabel$errPart',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                if (!isConn) ...[
                                  TextButton.icon(
                                    onPressed:
                                        controller.connectToActiveRemoteServer,
                                    icon: const Icon(Icons.refresh, size: 15),
                                    label: const Text('Reconectar'),
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                TextButton(
                                  onPressed: controller.openModeSelector,
                                  child: const Text('Cambiar modo / perfil'),
                                ),
                                const SizedBox(width: 4),
                                OutlinedButton(
                                  onPressed: () =>
                                      controller.activateLocalMode(),
                                  child: const Text('Pasar a Local'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                    ],
                    // Contenido central
                    Expanded(
                      child: controller.focusedModuleId != null
                          ? ModuleFullscreenView(
                              controller: controller,
                              moduleId: controller.focusedModuleId!,
                              initialServerId:
                                  controller.focusedModuleServerId,
                              initialTarget: controller.focusedModuleTarget,
                            )
                          : selected != null
                              ? ServerDetailView(
                                  controller: controller,
                                  server: selected,
                                  onEditServer: () =>
                                      _openEditServer(context, selected),
                                  onDeleteServer: () =>
                                      _confirmDeleteServer(context, selected),
                                )
                              : switch (controller.activeView) {
                                  WorkspaceView.topology => TopologyView(
                                      controller: controller,
                                      onAddServer: () =>
                                          _openAddServer(context),
                                      onOpenSettings: () =>
                                          _openSettings(tabIndex: 5),
                                      onOpenAlerts: () =>
                                          _openAlertsDialog(context),
                                    ),
                                  WorkspaceView.dashboard => OverviewDashboard(
                                      controller: controller,
                                      onAddServer: () =>
                                          _openAddServer(context),
                                      onOpenSettings: () =>
                                          _openSettings(tabIndex: 5),
                                    ),
                                  WorkspaceView.modules => ModulesCatalogView(
                                      controller: controller,
                                    ),
                                  WorkspaceView.settings => SettingsView(
                                      key: ValueKey(
                                        'settings_tab_${controller.settingsTabIndex}',
                                      ),
                                      controller: controller,
                                      initialTabIndex:
                                          controller.settingsTabIndex,
                                      onBack: controller.closeSettings,
                                    ),
                                },
                    ),
                    const SizedBox(height: 10),
                    // Timeline inferior
                    TimelineFooterBar(controller: controller),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
        ),
      ),
    );
  }
}

class _TopPillsBar extends StatelessWidget {
  const _TopPillsBar({
    required this.controller,
    required this.onAddServer,
    required this.onBatchUpdates,
    required this.onTemplates,
    required this.onExport,
    required this.onAlerts,
    required this.onSettings,
    required this.onHelp,
    required this.onAbout,
  });

  final CucuSysController controller;
  final VoidCallback onAddServer;
  final VoidCallback onBatchUpdates;
  final VoidCallback onTemplates;
  final VoidCallback onExport;
  final VoidCallback onAlerts;
  final VoidCallback onSettings;
  final VoidCallback onHelp;
  final VoidCallback onAbout;

  @override
  Widget build(BuildContext context) {
    final alertsCount = controller.activeAlerts.length;
    final serversWithUpdates = controller.servers.where((s) {
      if (s.monitoringPaused) return false;
      final st = controller.runtimeFor(s.id);
      return st.isOnline == true && (st.metrics?.updatesAvailable ?? 0) > 0;
    }).length;
    final serversWithUpdatesAlert = controller.servers
        .where((s) => controller.serverHasUpdatesAlert(s.id))
        .length;
    final view = controller.activeView;
    final viewingGlobal = controller.selectedServerId == null;

    return Align(
      alignment: Alignment.centerRight,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Selector de vistas principal
        NocGlassCard(
          padding: const EdgeInsets.all(4),
          borderRadius: 10,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ViewPill(
                icon: Icons.hub_outlined,
                label: 'Topología',
                selected: viewingGlobal && view == WorkspaceView.topology,
                onTap: () => controller.setWorkspaceView(WorkspaceView.topology),
              ),
              _ViewPill(
                icon: Icons.grid_view_outlined,
                label: 'Panel',
                selected: viewingGlobal && view == WorkspaceView.dashboard,
                onTap: () => controller.setWorkspaceView(WorkspaceView.dashboard),
              ),
              _ViewPill(
                icon: Icons.extension_outlined,
                label: 'Módulos',
                selected: viewingGlobal && view == WorkspaceView.modules,
                onTap: () => controller.setWorkspaceView(WorkspaceView.modules),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        // Acciones rápidas
        if (controller.canAdminister) ...[
          _ActionPill(
            icon: Icons.add,
            label: 'Servidor',
            onTap: onAddServer,
          ),
          const SizedBox(width: 6),
          if (serversWithUpdates > 0) ...[
            Tooltip(
              message:
                  'Actualización global ($serversWithUpdates servidor(es) con pendientes · $serversWithUpdatesAlert con aviso)',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onBatchUpdates,
                child: NocGlassCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  borderRadius: 10,
                  borderColor: (serversWithUpdatesAlert > 0
                          ? NocPalette.amber
                          : NocPalette.green)
                      .withValues(alpha: 0.45),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.system_update_alt,
                        size: 15,
                        color: serversWithUpdatesAlert > 0
                            ? NocPalette.amber
                            : NocPalette.green,
                      ),
                      const SizedBox(width: 5),
                      const Text(
                        'Actualizar',
                        style: TextStyle(fontSize: 12),
                      ),
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: (serversWithUpdatesAlert > 0
                                  ? NocPalette.amber
                                  : NocPalette.green)
                              .withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$serversWithUpdates',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: serversWithUpdatesAlert > 0
                                ? NocPalette.amber
                                : NocPalette.green,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          _ActionPill(
            icon: Icons.layers_outlined,
            label: 'Plantillas',
            onTap: onTemplates,
          ),
          const SizedBox(width: 6),
        ],
        _ActionPill(
          icon: Icons.file_upload_outlined,
          label: 'Exportar',
          onTap: onExport,
        ),
        const SizedBox(width: 6),
        _ActionPill(
          icon: Icons.refresh,
          label: 'Refrescar',
          onTap: () => controller.refreshAllServers(includeModules: true),
        ),
        const SizedBox(width: 6),
        // Botón visible de Centro de Alertas (activas + reconocidas/pospuestas)
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onAlerts,
          child: NocGlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            borderRadius: 10,
            borderColor: alertsCount > 0
                ? NocPalette.red.withValues(alpha: 0.5)
                : (controller.mutedAlerts.isNotEmpty
                    ? NocPalette.cyan.withValues(alpha: 0.35)
                    : null),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.notifications_none,
                  size: 16,
                  color: alertsCount > 0
                      ? NocPalette.amber
                      : (controller.mutedAlerts.isNotEmpty
                          ? NocPalette.cyan
                          : null),
                ),
                const SizedBox(width: 5),
                const Text('Alertas', style: TextStyle(fontSize: 12)),
                if (alertsCount > 0) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: NocPalette.red,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$alertsCount',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
                if (controller.mutedAlerts.isNotEmpty) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: NocPalette.cyan.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${controller.mutedAlerts.length} rec.',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: NocPalette.cyan,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: 'Ajustes',
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onSettings,
            child: NocGlassCard(
              padding: const EdgeInsets.all(7),
              borderRadius: 10,
              borderColor: viewingGlobal && view == WorkspaceView.settings
                  ? NocPalette.blue
                  : null,
              child: Icon(
                Icons.settings_outlined,
                size: 16,
                color: viewingGlobal && view == WorkspaceView.settings
                    ? NocPalette.cyan
                    : null,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: 'Ayuda de CucuSys (F1)',
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onHelp,
            child: const NocGlassCard(
              padding: EdgeInsets.all(7),
              borderRadius: 10,
              child: Icon(Icons.help_outline, size: 16),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: 'Acerca de CucuSys y Licencias',
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onAbout,
            child: const NocGlassCard(
              padding: EdgeInsets.all(7),
              borderRadius: 10,
              child: Icon(Icons.info_outline, size: 16),
            ),
          ),
        ),
        const SizedBox(width: 6),
        // Indicador Live / Pausa (como el punto verde Live de model_interfaz.jpeg)
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: controller.toggleLive,
          child: NocGlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            borderRadius: 10,
            borderColor: (controller.isLive ? NocPalette.green : Colors.grey)
                .withValues(alpha: 0.45),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.circle,
                  size: 8,
                  color: controller.isLive ? NocPalette.green : Colors.grey,
                ),
                const SizedBox(width: 6),
                Text(
                  controller.isLive ? 'Live' : 'Pausa',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: controller.isLive ? NocPalette.green : Colors.grey,
                  ),
                ),
              ],
            ),
          ),
        ),
          ],
        ),
      ),
    );
  }
}

class _ViewPill extends StatelessWidget {
  const _ViewPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? NocPalette.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: selected ? Colors.white : null),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                color: selected ? Colors.white : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: NocGlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        borderRadius: 10,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15),
            const SizedBox(width: 5),
            Text(label, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.value,
    required this.label,
    required this.color,
  });

  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10),
        ),
      ],
    );
  }
}

class _NocServerRow extends StatelessWidget {
  const _NocServerRow({
    required this.server,
    required this.runtime,
    required this.hasCritical,
    required this.hasWarning,
    required this.alertCount,
    required this.selected,
    required this.onTap,
  });

  final ServerProfile server;
  final ServerRuntimeState runtime;
  final bool hasCritical;
  final bool hasWarning;
  final int alertCount;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final String statusText;
    final Color statusColor;
    if (server.monitoringPaused) {
      statusText = 'pausado';
      statusColor = const Color(0xFF94A3B8);
    } else if (runtime.isRefreshing) {
      statusText = 'sync…';
      statusColor = NocPalette.cyan;
    } else if (runtime.isOnline == null) {
      statusText = 'idle';
      statusColor = Colors.grey;
    } else if (!runtime.isOnline!) {
      statusText = 'offline';
      statusColor = NocPalette.red;
    } else if (hasCritical) {
      statusText = 'crítico';
      statusColor = NocPalette.red;
    } else if (hasWarning) {
      statusText = 'aviso';
      statusColor = NocPalette.amber;
    } else {
      statusText = 'online';
      statusColor = NocPalette.green;
    }

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        margin: const EdgeInsets.only(bottom: 3),
        decoration: BoxDecoration(
          color: selected
              ? NocPalette.blue.withValues(alpha: 0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: selected
              ? Border.all(color: NocPalette.blue.withValues(alpha: 0.5))
              : null,
        ),
        child: Row(
          children: [
            Icon(
              server.monitoringPaused
                  ? Icons.pause_circle_outline
                  : Icons.dns_outlined,
              size: 16,
              color: server.monitoringPaused
                  ? const Color(0xFF94A3B8)
                  : (selected ? NocPalette.cyan : Colors.white54),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    server.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: server.monitoringPaused ? Colors.white60 : null,
                    ),
                  ),
                  Text(
                    '${server.group} · ${server.host}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.5, color: Colors.white54),
                  ),
                ],
              ),
            ),
            if (!server.monitoringPaused && alertCount > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
                decoration: BoxDecoration(
                  color: hasCritical ? NocPalette.red : NocPalette.amber,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$alertCount',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: hasCritical ? Colors.white : Colors.black,
                  ),
                ),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              statusText,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: statusColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
