import 'package:flutter/material.dart';

import '../../core/modules/infra_inspectors.dart';
import '../../models/app_module.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

class LinuxAppsModule extends CucuSysModule {
  const LinuxAppsModule();

  static const _inspector = LinuxAppsInspector();

  @override
  String get id => 'linux_apps';

  @override
  String get name => 'Apps y Servicios Fijados';

  @override
  String get description =>
      'Emby, ZoneMinder, bases de datos, seguridad y servicios personalizados';

  @override
  String get category => 'Servicios';

  @override
  IconData get icon => Icons.widgets_outlined;

  @override
  Color get accentColor => const Color(0xFF60A5FA);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      LinuxAppsInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final apps = (result.data as List<DetectedAppEntry>?) ?? const [];

    return ModuleCardFrame(
      module: this,
      result: result,
      child: Column(
        children: apps.map((app) {
          return ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.circle,
              size: 10,
              color: app.isActive
                  ? const Color(0xFF10B981)
                  : const Color(0xFFEF4444),
            ),
            title: Text(app.name),
            subtitle: Text('${app.category} · ${app.serviceName} (${app.status})'),
            trailing: Wrap(
              spacing: 4,
              children: [
                IconButton(
                  tooltip: app.isActive ? 'Reiniciar' : 'Iniciar',
                  icon: Icon(
                    app.isActive ? Icons.restart_alt : Icons.play_arrow,
                    size: 18,
                  ),
                  onPressed: () async {
                    final act = app.isActive ? 'restart' : 'start';
                    final r = await actions.controlService(app.serviceName, act);
                    actions.notify(
                      r.isSuccess
                          ? '${app.name}: $act OK'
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
                    'Logs ${app.serviceName} (${server.name})',
                    () async {
                      final r = await actions.runCommand(
                        'journalctl -u ${shellQuote(app.serviceName)} -n 120 --no-pager 2>&1',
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
