import 'package:flutter/material.dart';

import '../../../models/server_profile.dart';
import '../../../modules/builtins/module_card_frame.dart';
import '../../../modules/cucusys_module.dart';
import '../../../state/cucusys_controller.dart';
import '../../widgets/metric_widgets.dart';

class ApplicationsTab extends StatefulWidget {
  const ApplicationsTab({
    super.key,
    required this.controller,
    required this.server,
  });

  final CucuSysController controller;
  final ServerProfile server;

  @override
  State<ApplicationsTab> createState() => _ApplicationsTabState();
}

class _ApplicationsTabState extends State<ApplicationsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final st = widget.controller.runtimeFor(widget.server.id);
      if (st.moduleResults.isEmpty && !st.modulesLoading) {
        widget.controller.loadModules(widget.server.id);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ApplicationsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id) {
      final st = widget.controller.runtimeFor(widget.server.id);
      if (st.moduleResults.isEmpty && !st.modulesLoading) {
        widget.controller.loadModules(widget.server.id);
      }
    }
  }

  ModuleActionContext _actionsFor(String moduleId) {
    return ModuleActionContext(
      runCommand: (cmd, {withSudo = false}) => widget.controller.runAdHocCommand(
        widget.server.id,
        cmd,
        withSudo: withSudo,
      ),
      controlService: (unit, action) => widget.controller.controlService(
        widget.server.id,
        unit,
        action,
      ),
      showLogs: (title, loader) {
        showDialog<void>(
          context: context,
          builder: (_) => LogViewerDialog(title: title, loader: loader),
        );
      },
      refreshModule: () =>
          widget.controller.refreshSingleModule(widget.server.id, moduleId),
      openFullscreen: () => widget.controller.openModuleFullscreen(
        moduleId,
        serverId: widget.server.id,
      ),
      openFullscreenTarget: (target) => widget.controller.openModuleFullscreen(
        moduleId,
        serverId: widget.server.id,
        target: target,
      ),
      openModule: (targetModuleId) => widget.controller.openModuleFullscreen(
        targetModuleId,
        serverId: widget.server.id,
      ),
      installFail2Ban: widget.controller.canAdminister
          ? ({String extraIgnoreIps = ''}) => widget.controller.installFail2Ban(
                widget.server.id,
                extraIgnoreIps: extraIgnoreIps,
              )
          : null,
      readFail2BanJailConfig: widget.controller.canAdminister
          ? (jail) => widget.controller.readFail2BanJailConfig(
                widget.server.id,
                jail,
              )
          : null,
      updateFail2BanJailConfig: widget.controller.canAdminister
          ? ({
              required String jail,
              required int maxretry,
              required String findtime,
              required String bantime,
              String? ignoreip,
            }) =>
                widget.controller.updateFail2BanJailConfig(
                  widget.server.id,
                  jail: jail,
                  maxretry: maxretry,
                  findtime: findtime,
                  bantime: bantime,
                  ignoreip: ignoreip,
                )
          : null,
      installUnattendedUpgrades: widget.controller.canAdminister
          ? () => widget.controller.installUnattendedUpgrades(widget.server.id)
          : null,
      acknowledgeAlert: widget.controller.canAdminister
          ? (alertKey, alertTitle) => widget.controller.acknowledgeAlertByKey(
                widget.server,
                alertKey: alertKey,
                alertTitle: alertTitle,
              )
          : null,
      notify: (message, {isError = false}) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
          ),
        );
      },
    );
  }

  void _openModuleSelector() {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) {
            final srv = widget.controller.servers
                .firstWhere((s) => s.id == widget.server.id, orElse: () => widget.server);
            final isAuto = srv.enabledModules.isEmpty;
            final all = widget.controller.moduleRegistry.allModules;

            return AlertDialog(
              title: Text('Módulos de ${srv.name}'),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            isAuto
                                ? 'Modo actual: Autodetección de todos los módulos'
                                : 'Modo actual: Selección personalizada (${srv.enabledModules.length})',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        if (!isAuto)
                          TextButton(
                            onPressed: () => widget.controller
                                .resetServerModulesToAuto(srv.id),
                            child: const Text('Volver a auto'),
                          ),
                      ],
                    ),
                    const Divider(),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: all.map((mod) {
                          final enabled = isAuto ||
                              srv.enabledModules.contains(mod.id);
                          return SwitchListTile(
                            dense: true,
                            secondary: Icon(mod.icon, color: mod.accentColor),
                            title: Text(mod.name),
                            subtitle: Text(mod.description),
                            value: enabled,
                            onChanged: (v) => widget.controller
                                .toggleServerModule(srv.id, mod.id, v),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cerrar'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.controller.runtimeFor(widget.server.id);
    final configuredModules =
        widget.controller.modulesForServer(widget.server);

    final detectedWidgets = <Widget>[];
    for (final mod in configuredModules) {
      final result = runtime.moduleResults[mod.id];
      if (result != null && result.detected) {
        detectedWidgets.add(
          ModuleAlertsScope(
            isMuted: (fullKey) =>
                widget.controller.isAlertMuted(widget.server.id, fullKey),
            onAcknowledge: widget.controller.canAdminister
                ? (fullKey, title, {snoozeDuration}) =>
                    widget.controller.acknowledgeAlertByKey(
                      widget.server,
                      alertKey: fullKey,
                      alertTitle: title,
                      snoozeDuration: snoozeDuration,
                    )
                : null,
            onNotify: (msg) {
              if (!mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(msg)));
            },
            child: ModuleExpandScope(
              onExpand: () => widget.controller.openModuleFullscreen(
                mod.id,
                serverId: widget.server.id,
              ),
              child: mod.buildCard(
                context,
                widget.server,
                result,
                _actionsFor(mod.id),
              ),
            ),
          ),
        );
      }
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Módulos activos en ${widget.server.name}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    widget.server.enabledModules.isEmpty
                        ? 'Autodetección activa (${detectedWidgets.length}/${configuredModules.length} detectados)'
                        : '${detectedWidgets.length} detectados de ${configuredModules.length} habilitados',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              const Spacer(),
              if (widget.controller.canAdminister) ...[
                OutlinedButton.icon(
                  onPressed: _openModuleSelector,
                  icon: const Icon(Icons.extension_outlined, size: 18),
                  label: const Text('Configurar módulos'),
                ),
                const SizedBox(width: 8),
              ],
              FilledButton.tonalIcon(
                onPressed: runtime.modulesLoading
                    ? null
                    : () => widget.controller.loadModules(widget.server.id),
                icon: runtime.modulesLoading
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.radar, size: 18),
                label: const Text('Reescanear'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: runtime.modulesLoading && detectedWidgets.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : detectedWidgets.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'No se detectaron módulos instalados en este servidor.',
                            ),
                            if (widget.controller.canAdminister) ...[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: _openModuleSelector,
                                icon: const Icon(Icons.extension_outlined),
                                label:
                                    const Text('Revisar catálogo de módulos'),
                              ),
                            ],
                          ],
                        ),
                      )
                    : ListView(children: detectedWidgets),
          ),
        ],
      ),
    );
  }
}
