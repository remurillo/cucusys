import 'package:flutter/material.dart';

import '../../models/server_profile.dart';
import '../../modules/builtins/module_card_frame.dart';
import '../../modules/cucusys_module.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/metric_widgets.dart';
import '../widgets/noc_chrome.dart';
import 'logstalgia_live_view.dart';

class ModuleFullscreenView extends StatefulWidget {
  const ModuleFullscreenView({
    super.key,
    required this.controller,
    required this.moduleId,
    this.initialServerId,
    this.initialTarget,
  });

  final CucuSysController controller;
  final String moduleId;
  final String? initialServerId;
  final String? initialTarget;

  @override
  State<ModuleFullscreenView> createState() => _ModuleFullscreenViewState();
}

class _ModuleFullscreenViewState extends State<ModuleFullscreenView> {
  String? _filterServerId;

  @override
  void initState() {
    super.initState();
    _filterServerId = widget.initialServerId;
  }

  @override
  void didUpdateWidget(covariant ModuleFullscreenView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.moduleId != widget.moduleId ||
        oldWidget.initialServerId != widget.initialServerId) {
      _filterServerId = widget.initialServerId;
    }
  }

  ModuleActionContext _actionsFor(ServerProfile server, String moduleId) {
    return ModuleActionContext(
      runCommand: (cmd, {withSudo = false}) => widget.controller.runAdHocCommand(
        server.id,
        cmd,
        withSudo: withSudo,
      ),
      controlService: (unit, action) =>
          widget.controller.controlService(server.id, unit, action),
      showLogs: (title, loader) {
        showDialog<void>(
          context: context,
          builder: (_) => LogViewerDialog(title: title, loader: loader),
        );
      },
      refreshModule: () =>
          widget.controller.refreshSingleModule(server.id, moduleId),
      openModule: (targetModuleId) => widget.controller.openModuleFullscreen(
        targetModuleId,
        serverId: server.id,
      ),
      installFail2Ban: widget.controller.canAdminister
          ? ({String extraIgnoreIps = ''}) => widget.controller.installFail2Ban(
                server.id,
                extraIgnoreIps: extraIgnoreIps,
              )
          : null,
      readFail2BanJailConfig: widget.controller.canAdminister
          ? (jail) => widget.controller.readFail2BanJailConfig(
                server.id,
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
                  server.id,
                  jail: jail,
                  maxretry: maxretry,
                  findtime: findtime,
                  bantime: bantime,
                  ignoreip: ignoreip,
                )
          : null,
      installUnattendedUpgrades: widget.controller.canAdminister
          ? () => widget.controller.installUnattendedUpgrades(server.id)
          : null,
      acknowledgeAlert: widget.controller.canAdminister
          ? (alertKey, alertTitle) => widget.controller.acknowledgeAlertByKey(
                server,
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

  @override
  Widget build(BuildContext context) {
    if (widget.moduleId == 'logstalgia') {
      return LogstalgiaLiveView(
        controller: widget.controller,
        initialServerId: _filterServerId,
        initialLogPath: widget.initialTarget,
        onBack: widget.controller.closeModuleFullscreen,
      );
    }

    final mod = widget.controller.moduleRegistry.byId(widget.moduleId);
    if (mod == null) {
      return Center(
        child: FilledButton(
          onPressed: widget.controller.closeModuleFullscreen,
          child: const Text('Volver'),
        ),
      );
    }

    final servers = widget.controller.servers;
    final targetServers = _filterServerId == null
        ? servers
        : servers.where((s) => s.id == _filterServerId).toList();

    final detectedPairs = <(ServerProfile, ModuleInspectionResult)>[];
    for (final s in targetServers) {
      final res = widget.controller.runtimeFor(s.id).moduleResults[mod.id];
      if (res != null && res.detected) {
        detectedPairs.add((s, res));
      }
    }

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NocGlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Volver',
                  icon: const Icon(Icons.arrow_back, size: 19),
                  onPressed: widget.controller.closeModuleFullscreen,
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: mod.accentColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: mod.accentColor.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Icon(mod.icon, color: mod.accentColor, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        mod.name,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        mod.description,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (servers.isNotEmpty)
                  SizedBox(
                    width: 220,
                    child: DropdownButtonFormField<String?>(
                      initialValue: _filterServerId,
                      isDense: true,
                      decoration: const InputDecoration(
                        labelText: 'Servidor',
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Todos los servidores'),
                        ),
                        for (final s in servers)
                          DropdownMenuItem<String?>(
                            value: s.id,
                            child: Text(
                              s.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _filterServerId = v),
                    ),
                  ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: () {
                    for (final s in targetServers) {
                      widget.controller.refreshSingleModule(s.id, mod.id);
                    }
                  },
                  icon: const Icon(Icons.refresh, size: 17),
                  label: const Text('Reescanear'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: detectedPairs.isEmpty
                ? Center(
                    child: NocGlassCard(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(mod.icon, size: 36, color: mod.accentColor),
                          const SizedBox(height: 10),
                          Text(
                            'No se ha detectado ${mod.name} en los servidores seleccionados.',
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              for (final s in targetServers) {
                                widget.controller
                                    .refreshSingleModule(s.id, mod.id);
                              }
                            },
                            icon: const Icon(Icons.radar, size: 17),
                            label: const Text('Escanear ahora'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: detectedPairs.length,
                    itemBuilder: (context, index) {
                      final (srv, res) = detectedPairs[index];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.dns_outlined,
                                  size: 14,
                                  color: NocPalette.cyan,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${srv.name} (${srv.host})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: NocPalette.cyan,
                                  ),
                                ),
                                const Spacer(),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () =>
                                      widget.controller.selectServer(srv.id),
                                  child: const Text(
                                    'Abrir servidor →',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ModuleAlertsScope(
                            isMuted: (fullKey) =>
                                widget.controller.isAlertMuted(srv.id, fullKey),
                            onAcknowledge: widget.controller.canAdminister
                                ? (fullKey, title, {snoozeDuration}) =>
                                    widget.controller.acknowledgeAlertByKey(
                                      srv,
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
                            child: mod.buildCard(
                              context,
                              srv,
                              res,
                              _actionsFor(srv, mod.id),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
