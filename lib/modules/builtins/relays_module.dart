import 'package:flutter/material.dart';

import '../../core/modules/security_network_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/security_network_inspectors.dart'
    show DetectedRelayEntry;

class RelaysModule extends CucuSysModule {
  const RelaysModule();

  static const _inspector = RelaysInspector();

  @override
  String get id => 'relays';

  @override
  String get name => 'Relays, Proxies y Túneles';

  @override
  String get description =>
      'Detección universal de Coturn, ntfy, HAProxy, Caddy, Mosquitto, Cloudflared, FRP, Tailscale y servicios *relay*/*proxy*/*tunnel*';

  @override
  String get category => 'Red / Relay';

  @override
  IconData get icon => Icons.router_outlined;

  @override
  Color get accentColor => const Color(0xFF818CF8);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      RelaysInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final items = (result.data as List<DetectedRelayEntry>?) ?? const [];

    return ModuleCardFrame(
      module: this,
      result: result,
      child: Column(
        children: items.map((item) {
          final color = item.isActive
              ? const Color(0xFF10B981)
              : const Color(0xFFEF4444);
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.07),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.circle, size: 9, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        '${item.kind} · ${item.unit}.service (${item.status})',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: item.isActive ? 'Detener' : 'Iniciar',
                  icon: Icon(
                    item.isActive ? Icons.stop : Icons.play_arrow,
                    size: 18,
                    color: color,
                  ),
                  onPressed: () async {
                    final act = item.isActive ? 'stop' : 'start';
                    final r = await actions.controlService(item.unit, act);
                    actions.notify(
                      r.isSuccess
                          ? '${item.name}: $act OK'
                          : 'Error: ${r.stderr.trim()}',
                      isError: !r.isSuccess,
                    );
                    await actions.refreshModule();
                  },
                ),
                IconButton(
                  tooltip: 'Reiniciar',
                  icon: const Icon(Icons.restart_alt, size: 18),
                  onPressed: () async {
                    final r = await actions.controlService(item.unit, 'restart');
                    actions.notify(
                      r.isSuccess
                          ? '${item.name} reiniciado'
                          : 'Error: ${r.stderr.trim()}',
                      isError: !r.isSuccess,
                    );
                    await actions.refreshModule();
                  },
                ),
                IconButton(
                  tooltip: 'Ver logs',
                  icon: const Icon(Icons.article_outlined, size: 18),
                  onPressed: () => actions.showLogs(
                    'Logs ${item.unit} (${server.name})',
                    () async {
                      final r = await actions.runCommand(
                        'journalctl -u ${shellQuote(item.unit)} -n 120 --no-pager 2>&1',
                        withSudo: true,
                      );
                      return r.stdout.isNotEmpty ? r.stdout : r.stderr;
                    },
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
