import 'package:flutter/material.dart';

import '../../core/modules/web_mail_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/web_mail_inspectors.dart' show ApacheData;

class ApacheModule extends CucuSysModule {
  const ApacheModule();

  static const _inspector = ApacheInspector();

  @override
  String get id => 'apache';

  @override
  String get name => 'Apache HTTP';

  @override
  String get description => 'VirtualHosts, a2ensite/a2dissite, validación y recarga';

  @override
  String get category => 'Web';

  @override
  IconData get icon => Icons.public_outlined;

  @override
  Color get accentColor => const Color(0xFF3B82F6);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      ApacheInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as ApacheData?;
    if (data == null) return const SizedBox.shrink();

    final allSites = <String>{...data.availableSites, ...data.enabledSites}.toList()
      ..sort();

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        OutlinedButton(
          onPressed: () async {
            final r = await actions.controlService(data.serviceName, 'reload');
            actions.notify(
              r.isSuccess ? 'Apache recargado' : 'Error: ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Reload'),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          onPressed: () async {
            final r = await actions.controlService(data.serviceName, 'restart');
            actions.notify(
              r.isSuccess ? 'Apache reiniciado' : 'Error: ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Restart'),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Ver logs de Apache',
          icon: const Icon(Icons.article_outlined, size: 19),
          onPressed: () => actions.showLogs(
            'Logs ${data.serviceName} (${server.name})',
            () async {
              final r = await actions.runCommand(
                'journalctl -u ${shellQuote(data.serviceName)} -n 120 --no-pager 2>&1',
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
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: allSites.map((site) {
                final isEnabled = data.enabledSites.contains(site);
                return FilterChip(
                  visualDensity: VisualDensity.compact,
                  selected: isEnabled,
                  label: Text(site, style: const TextStyle(fontSize: 12)),
                  onSelected: !data.hasA2Tools
                      ? null
                      : (enable) async {
                          final cmd = enable
                              ? 'a2ensite ${shellQuote(site)} && apache2ctl -t && systemctl reload ${shellQuote(data.serviceName)}'
                              : 'a2dissite ${shellQuote(site)} && apache2ctl -t && systemctl reload ${shellQuote(data.serviceName)}';
                          final r = await actions.runCommand(cmd, withSudo: true);
                          actions.notify(
                            r.isSuccess
                                ? 'VirtualHost $site ${enable ? "activado" : "desactivado"}'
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
