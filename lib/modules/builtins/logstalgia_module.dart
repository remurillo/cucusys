import 'package:flutter/material.dart';

import '../../core/modules/security_network_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/security_network_inspectors.dart'
    show LogSourceEntry, LogstalgiaData, LogTrafficEvent;

class LogstalgiaModule extends CucuSysModule {
  const LogstalgiaModule();

  static const _inspector = LogstalgiaInspector();

  @override
  String get id => 'logstalgia';

  @override
  String get name => 'Tráfico Live';

  @override
  String get description =>
      'Visualizador en tiempo real (60 FPS) del tráfico web (dominios y subdominios) y correo por SSH con bloqueo rápido de IPs';

  @override
  String get category => 'Tráfico en vivo';

  @override
  IconData get icon => Icons.graphic_eq_outlined;

  @override
  Color get accentColor => const Color(0xFF34D399);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      LogstalgiaInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as LogstalgiaData?;
    if (data == null) return const SizedBox.shrink();

    final visibleSources = data.sources.take(12).toList();
    final remaining = data.sources.length - visibleSources.length;

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        if (actions.openFullscreen != null)
          FilledButton.icon(
            onPressed: actions.openFullscreen,
            icon: const Icon(Icons.play_arrow, size: 17),
            label: const Text('Abrir visualización Live'),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Fuentes de log detectadas (clic en cualquiera para abrirla en vivo):',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ...visibleSources.map((entry) {
                return Tooltip(
                  message: entry.path,
                  child: ActionChip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      entry.isWebLog
                          ? Icons.language
                          : (entry.source == 'mail'
                              ? Icons.mail_outline
                              : Icons.bolt),
                      size: 14,
                      color: const Color(0xFF34D399),
                    ),
                    label: Text(
                      entry.domains.isNotEmpty
                          ? entry.displayTitle
                          : entry.path,
                      style: TextStyle(
                        fontFamily:
                            entry.domains.isNotEmpty ? null : 'monospace',
                        fontSize: 11.5,
                      ),
                    ),
                    onPressed: () {
                      if (actions.openFullscreenTarget != null) {
                        actions.openFullscreenTarget!(entry.path);
                      } else {
                        actions.openFullscreen?.call();
                      }
                    },
                  ),
                );
              }),
              if (remaining > 0)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.more_horiz, size: 14),
                  label: Text(
                    '+$remaining más',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  onPressed: actions.openFullscreen,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
