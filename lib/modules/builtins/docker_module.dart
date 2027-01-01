import 'package:flutter/material.dart';

import '../../core/modules/infra_inspectors.dart';
import '../../models/app_module.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

class DockerModule extends CucuSysModule {
  const DockerModule();

  static const _inspector = DockerInspector();

  @override
  String get id => 'docker';

  @override
  String get name => 'Docker';

  @override
  String get description => 'Contenedores, estado, puertos, control y logs';

  @override
  String get category => 'Contenedores';

  @override
  IconData get icon => Icons.inventory_2_outlined;

  @override
  Color get accentColor => const Color(0xFF0EA5E9);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      DockerInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final containers = (result.data as List<DockerContainerInfo>?) ?? const [];

    return ModuleCardFrame(
      module: this,
      result: result,
      child: containers.isEmpty
          ? const Text('Docker instalado sin contenedores creados.')
          : Column(
              children: containers.map((c) {
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.circle,
                    size: 10,
                    color: c.isRunning
                        ? const Color(0xFF10B981)
                        : const Color(0xFFEF4444),
                  ),
                  title: Text('${c.name}  (${c.image})'),
                  subtitle: Text(
                    '${c.status}${c.ports.isNotEmpty ? " · ${c.ports}" : ""}',
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      IconButton(
                        tooltip: c.isRunning ? 'Detener' : 'Iniciar',
                        icon: Icon(
                          c.isRunning ? Icons.stop : Icons.play_arrow,
                          size: 18,
                        ),
                        onPressed: () async {
                          final act = c.isRunning ? 'stop' : 'start';
                          final r = await actions.runCommand(
                            'docker $act ${shellQuote(c.id)}',
                            withSudo: true,
                          );
                          actions.notify(
                            r.isSuccess
                                ? 'Contenedor ${c.name}: $act OK'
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
                          final r = await actions.runCommand(
                            'docker restart ${shellQuote(c.id)}',
                            withSudo: true,
                          );
                          actions.notify(
                            r.isSuccess
                                ? 'Contenedor ${c.name} reiniciado'
                                : 'Error: ${r.stderr.trim()}',
                            isError: !r.isSuccess,
                          );
                          await actions.refreshModule();
                        },
                      ),
                      IconButton(
                        tooltip: 'Logs del contenedor',
                        icon: const Icon(Icons.article_outlined, size: 18),
                        onPressed: () => actions.showLogs(
                          'Docker logs: ${c.name}',
                          () async {
                            final r = await actions.runCommand(
                              'docker logs --tail 120 ${shellQuote(c.id)} 2>&1',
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
