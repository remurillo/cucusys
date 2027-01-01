import 'package:flutter/material.dart';

import '../../core/modules/web_mail_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/web_mail_inspectors.dart' show NginxData;

class NginxModule extends CucuSysModule {
  const NginxModule();

  static const _inspector = NginxInspector();

  @override
  String get id => 'nginx';

  @override
  String get name => 'Nginx';

  @override
  String get description => 'Servidor web y proxy inverso: vhosts, sintaxis y recarga';

  @override
  String get category => 'Web';

  @override
  IconData get icon => Icons.language_outlined;

  @override
  Color get accentColor => const Color(0xFF10B981);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      NginxInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as NginxData?;
    if (data == null) return const SizedBox.shrink();

    final allSites = <String>{...data.availableSites, ...data.enabledSites}.toList()
      ..sort();

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        OutlinedButton(
          onPressed: () async {
            final r = await actions.runCommand('nginx -t 2>&1', withSudo: true);
            actions.notify(
              r.isSuccess
                  ? 'nginx -t OK'
                  : 'Error en configuración: ${r.stdout.trim()} ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Test -t'),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          onPressed: () async {
            final r = await actions.controlService('nginx', 'reload');
            actions.notify(
              r.isSuccess ? 'Nginx recargado' : 'Error: ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Reload'),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          onPressed: () async {
            final r = await actions.controlService('nginx', 'restart');
            actions.notify(
              r.isSuccess ? 'Nginx reiniciado' : 'Error: ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Restart'),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Ver logs de Nginx',
          icon: const Icon(Icons.article_outlined, size: 19),
          onPressed: () => actions.showLogs(
            'Logs Nginx (${server.name})',
            () async {
              final r = await actions.runCommand(
                'journalctl -u nginx -n 120 --no-pager 2>&1',
                withSudo: true,
              );
              return r.stdout.isNotEmpty ? r.stdout : r.stderr;
            },
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data.version.isNotEmpty)
            Text(
              data.version,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
            ),
          if (data.configMessage.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              data.configMessage,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                color: data.configValid
                    ? const Color(0xFF10B981)
                    : const Color(0xFFEF4444),
              ),
            ),
          ],
          if (allSites.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              data.hasSitesDirs
                  ? 'Sitios (clic para activar/desactivar)'
                  : 'Sitios / archivos en conf.d',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: allSites.map((site) {
                final isEnabled = data.enabledSites.contains(site);
                return FilterChip(
                  visualDensity: VisualDensity.compact,
                  selected: isEnabled,
                  label: Text(site, style: const TextStyle(fontSize: 12)),
                  onSelected: !data.hasSitesDirs
                      ? null
                      : (enable) async {
                          final cmd = enable
                              ? 'ln -sfn /etc/nginx/sites-available/${shellQuote(site)} /etc/nginx/sites-enabled/${shellQuote(site)} && nginx -t && systemctl reload nginx'
                              : 'rm -f /etc/nginx/sites-enabled/${shellQuote(site)} && nginx -t && systemctl reload nginx';
                          final r = await actions.runCommand(cmd, withSudo: true);
                          actions.notify(
                            r.isSuccess
                                ? 'Sitio $site ${enable ? "activado" : "desactivado"}'
                                : 'Error: ${r.stderr.trim()}',
                            isError: !r.isSuccess,
                          );
                          await actions.refreshModule();
                        },
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }
}
