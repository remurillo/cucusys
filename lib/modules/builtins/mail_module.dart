import 'package:flutter/material.dart';

import '../../core/modules/web_mail_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/web_mail_inspectors.dart' show MailServerData;

class MailModule extends CucuSysModule {
  const MailModule();

  static const _inspector = MailInspector();

  @override
  String get id => 'mail';

  @override
  String get name => 'Servidor de Correo';

  @override
  String get description =>
      'Postfix, Dovecot, Amavis/Rspamd, cola mailq y espacio en /var/vmail';

  @override
  String get category => 'Correo';

  @override
  IconData get icon => Icons.mail_outline;

  @override
  Color get accentColor => const Color(0xFFA855F7);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      MailInspector.parseOutput(output);

  Future<void> _runServiceAction(
    String serviceName,
    String action,
    ModuleActionContext actions,
  ) async {
    final r = await actions.controlService(serviceName, action);
    actions.notify(
      r.isSuccess
          ? '$serviceName: "$action" ejecutado correctamente'
          : 'Error en $serviceName ($action): ${r.stderr.trim()}',
      isError: !r.isSuccess,
    );
    await actions.refreshModule();
  }

  void _openServiceLogs(
    String serviceName,
    ServerProfile server,
    ModuleActionContext actions,
  ) {
    actions.showLogs(
      'Logs $serviceName (${server.name})',
      () async {
        final r = await actions.runCommand(
          'journalctl -u ${shellQuote(serviceName)} -n 140 --no-pager 2>&1',
          withSudo: true,
        );
        return r.stdout.isNotEmpty ? r.stdout : r.stderr;
      },
    );
  }

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as MailServerData?;
    if (data == null) return const SizedBox.shrink();

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        OutlinedButton(
          onPressed: () => actions.showLogs(
            'Cola de correo (${server.name})',
            () async {
              final r = await actions.runCommand(
                'postqueue -p 2>&1',
                withSudo: true,
              );
              return r.stdout.isNotEmpty ? r.stdout : r.stderr;
            },
          ),
          child: Text('Cola (${data.queueCount})'),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          onPressed: () async {
            final r = await actions.runCommand('postqueue -f', withSudo: true);
            actions.notify(
              r.isSuccess
                  ? 'Reintento de cola lanzado (postqueue -f)'
                  : 'Error: ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Flush cola'),
        ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: 'Ver /var/log/mail.log',
          icon: const Icon(Icons.article_outlined, size: 19),
          onPressed: () => actions.showLogs(
            'Mail log (${server.name})',
            () async {
              final r = await actions.runCommand(
                'tail -n 150 /var/log/mail.log 2>/dev/null || journalctl -u postfix -u dovecot -n 150 --no-pager 2>&1',
                withSudo: true,
              );
              return r.stdout.isNotEmpty ? r.stdout : r.stderr;
            },
          ),
        ),
      ],
      child: Column(
        children: data.services.entries.map((entry) {
          final svc = entry.key;
          final state = entry.value;
          final active = state == 'active';
          final color = active
              ? const Color(0xFF10B981)
              : const Color(0xFFEF4444);

          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: active
                    ? Colors.white.withValues(alpha: 0.07)
                    : const Color(0xFFEF4444).withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.circle, size: 9, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: PopupMenuButton<String>(
                    tooltip: 'Opciones de $svc',
                    onSelected: (action) {
                      if (action == 'logs') {
                        _openServiceLogs(svc, server, actions);
                      } else {
                        _runServiceAction(svc, action, actions);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'restart',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.restart_alt, size: 18),
                          title: Text('Reiniciar servicio'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'reload',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.sync, size: 18),
                          title: Text('Recargar configuración'),
                        ),
                      ),
                      PopupMenuItem(
                        value: active ? 'stop' : 'start',
                        child: ListTile(
                          dense: true,
                          leading: Icon(
                            active ? Icons.stop : Icons.play_arrow,
                            size: 18,
                            color: active
                                ? const Color(0xFFEF4444)
                                : const Color(0xFF10B981),
                          ),
                          title: Text(active ? 'Detener servicio' : 'Iniciar servicio'),
                        ),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'logs',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.article_outlined, size: 18),
                          title: Text('Ver logs (journalctl)'),
                        ),
                      ),
                    ],
                    child: Row(
                      children: [
                        Text(
                          svc,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            state,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.arrow_drop_down,
                          size: 16,
                          color: Colors.white54,
                        ),
                      ],
                    ),
                  ),
                ),
                // Botones directos rápidos
                IconButton(
                  tooltip: active ? 'Detener $svc' : 'Iniciar $svc',
                  icon: Icon(
                    active ? Icons.stop : Icons.play_arrow,
                    size: 18,
                    color: active
                        ? const Color(0xFFEF4444)
                        : const Color(0xFF10B981),
                  ),
                  onPressed: () =>
                      _runServiceAction(svc, active ? 'stop' : 'start', actions),
                ),
                IconButton(
                  tooltip: 'Reiniciar $svc',
                  icon: const Icon(Icons.restart_alt, size: 18),
                  onPressed: () => _runServiceAction(svc, 'restart', actions),
                ),
                IconButton(
                  tooltip: 'Ver logs de $svc',
                  icon: const Icon(Icons.article_outlined, size: 18),
                  onPressed: () => _openServiceLogs(svc, server, actions),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
