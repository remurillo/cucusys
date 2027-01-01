import 'package:flutter/material.dart';

import '../../core/modules/web_mail_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/web_mail_inspectors.dart'
    show LetsEncryptCert, LetsEncryptData;

class LetsEncryptModule extends CucuSysModule {
  const LetsEncryptModule();

  static const _inspector = LetsEncryptInspector();

  @override
  String get id => 'letsencrypt';

  @override
  String get name => "Let's Encrypt (SSL/TLS)";

  @override
  String get description =>
      'Certificados Certbot, días hasta caducidad y renovación automática';

  @override
  String get category => 'Seguridad / SSL';

  @override
  IconData get icon => Icons.verified_user_outlined;

  @override
  Color get accentColor => const Color(0xFF38BDF8);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      LetsEncryptInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as LetsEncryptData?;
    if (data == null) return const SizedBox.shrink();

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        if (data.certbotAvailable) ...[
          OutlinedButton(
            onPressed: () => actions.showLogs(
              "Let's Encrypt Dry-Run (${server.name})",
              () async {
                final r = await actions.runCommand(
                  'certbot renew --dry-run 2>&1',
                  withSudo: true,
                );
                return '${r.stdout}\n${r.stderr}'.trim();
              },
            ),
            child: const Text('Dry-run'),
          ),
          const SizedBox(width: 6),
          FilledButton.tonal(
            onPressed: () async {
              final r = await actions.runCommand(
                'certbot renew 2>&1',
                withSudo: true,
              );
              actions.notify(
                r.isSuccess
                    ? 'Renovación de certificados completada'
                    : 'Error renovando: ${r.stderr.trim()}',
                isError: !r.isSuccess,
              );
              await actions.refreshModule();
            },
            child: const Text('Renovar'),
          ),
        ],
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Ver log de Certbot',
          icon: const Icon(Icons.article_outlined, size: 19),
          onPressed: () => actions.showLogs(
            'Logs Certbot (${server.name})',
            () async {
              final r = await actions.runCommand(
                'tail -n 120 /var/log/letsencrypt/letsencrypt.log 2>&1',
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
          Row(
            children: [
              Icon(
                data.timerActive ? Icons.autorenew : Icons.warning_amber_rounded,
                size: 15,
                color: data.timerActive
                    ? const Color(0xFF10B981)
                    : const Color(0xFFF59E0B),
              ),
              const SizedBox(width: 6),
              Text(
                data.timerActive
                    ? 'Auto-renovación systemd timer activa'
                    : 'Timer systemd de renovación inactivo o gestionado por cron',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (data.certificates.isEmpty)
            const Text('No se encontraron certificados registrados en certbot.')
          else
            for (final cert in data.certificates)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.07),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      cert.isValid ? Icons.lock_outline : Icons.lock_open,
                      size: 16,
                      color: cert.daysRemaining <= 7 || !cert.isValid
                          ? const Color(0xFFEF4444)
                          : (cert.daysRemaining <= 20
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF10B981)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cert.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontFamily: 'monospace',
                            ),
                          ),
                          Text(
                            cert.domains.join(', '),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          cert.isValid
                              ? '${cert.daysRemaining} días'
                              : 'CADUCADO',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                            color: cert.daysRemaining <= 7 || !cert.isValid
                                ? const Color(0xFFEF4444)
                                : (cert.daysRemaining <= 20
                                    ? const Color(0xFFF59E0B)
                                    : const Color(0xFF10B981)),
                          ),
                        ),
                        if (cert.expiryRaw.isNotEmpty)
                          Text(
                            cert.expiryRaw,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
