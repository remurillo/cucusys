import 'package:flutter/material.dart';

/// Muestra el diálogo explicativo de `unattended-upgrades` / `dnf-automatic`
/// (qué es, qué SÍ hace y qué NO hace) con opción de instalarlo y activarlo
/// en 1 clic si [onInstall] está disponible y aún no está activo.
Future<void> showUnattendedUpgradesDialog(
  BuildContext context, {
  required String serverName,
  required bool isActive,
  required String statusLabel,
  Future<({bool ok, String stdout, String stderr})> Function()? onInstall,
  void Function(String message, {bool isError})? onNotify,
}) async {
  final canInstall = !isActive && onInstall != null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          Icon(
            isActive ? Icons.verified_outlined : Icons.system_update_alt,
            color: isActive ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Unattended-upgrades · $serverName'),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: (isActive
                          ? const Color(0xFF10B981)
                          : const Color(0xFFF59E0B))
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: (isActive
                            ? const Color(0xFF10B981)
                            : const Color(0xFFF59E0B))
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isActive
                          ? Icons.check_circle_outline
                          : Icons.info_outline,
                      size: 16,
                      color: isActive
                          ? const Color(0xFF10B981)
                          : const Color(0xFFF59E0B),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isActive
                            ? 'Estado actual: $statusLabel (parches de seguridad automáticos habilitados).'
                            : 'Estado actual: $statusLabel (aviso informativo: las actualizaciones de seguridad deben aplicarse manualmente).',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const _SectionTitle(
                icon: Icons.help_outline,
                color: Color(0xFF38BDF8),
                title: '¿Qué es y para qué sirve?',
              ),
              const SizedBox(height: 4),
              const Text(
                'Es el servicio oficial de Debian/Ubuntu (unattended-upgrades) y RHEL/Rocky/Fedora (dnf-automatic) que descarga e instala automáticamente cada día los parches de seguridad críticos en segundo plano, reduciendo la exposición frente a vulnerabilidades (CVE) sin tener que entrar por SSH.',
                style: TextStyle(fontSize: 12.5, height: 1.42),
              ),
              const SizedBox(height: 12),
              const _SectionTitle(
                icon: Icons.check_circle_outline,
                color: Color(0xFF10B981),
                title: 'Qué SÍ hace (configuración segura de CucuSys)',
              ),
              const SizedBox(height: 4),
              const Text(
                '• Aplica solo actualizaciones de seguridad (OpenSSH, OpenSSL, Nginx, kernel, librerías del sistema).\n'
                '• Conserva tus ficheros de configuración actuales si hay cambios (--force-confold).\n'
                '• Habilita los timers diarios y guarda registro en /var/log/unattended-upgrades/.\n'
                '• Valida la configuración al finalizar con unattended-upgrade --dry-run.',
                style: TextStyle(fontSize: 12.5, height: 1.42),
              ),
              const SizedBox(height: 12),
              const _SectionTitle(
                icon: Icons.warning_amber_rounded,
                color: Color(0xFFF59E0B),
                title: 'Qué NO hace (y precauciones)',
              ),
              const SizedBox(height: 4),
              const Text(
                '• NO actualiza de versión mayor del sistema operativo (no salta de Debian 12 a 13 ni de Ubuntu 22.04 a 24.04).\n'
                '• NO reinicia el servidor automáticamente (Automatic-Reboot "false"): si un parche de kernel requiere reinicio, CucuSys te avisará para que decidas cuándo hacerlo.\n'
                '• Ten en cuenta: al parchear un servicio concreto (p. ej. MariaDB, PHP o Nginx), el gestor de paquetes puede reiniciarlo unos segundos o instalar dependencias nuevas. Si prefieres control manual en producción crítica, puedes dejarlo desactivado sin afectar a la salud global.',
                style: TextStyle(fontSize: 12.5, height: 1.42),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(canInstall ? 'Cerrar' : 'Entendido'),
        ),
        if (canInstall)
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.download_done, size: 17),
            label: const Text('Instalar y activar (1 clic)'),
          ),
      ],
    ),
  );

  if (confirmed != true || onInstall == null || !context.mounted) return;

  BuildContext? progressCtx;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      progressCtx = ctx;
      return AlertDialog(
        content: Row(
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Activando unattended-upgrades en $serverName…',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Instalando paquete, escribiendo configuración segura y validando (15–45 s).',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  ({bool ok, String stdout, String stderr})? result;
  String? errorMsg;
  try {
    result = await onInstall();
  } catch (e) {
    errorMsg = e.toString();
  } finally {
    if (progressCtx != null && progressCtx!.mounted) {
      Navigator.of(progressCtx!).pop();
    }
  }

  final ok = errorMsg == null && (result?.ok ?? false);
  onNotify?.call(
    ok
        ? 'Unattended-upgrades activado en $serverName'
        : 'Error activando unattended-upgrades: ${errorMsg ?? (result?.stderr.trim().isNotEmpty == true ? result!.stderr.trim() : 'falló la instalación')}',
    isError: !ok,
  );

  if (!context.mounted) return;
  final output = [
    if (result != null && result.stdout.trim().isNotEmpty) result.stdout.trim(),
    if (result != null && result.stderr.trim().isNotEmpty)
      '--- stderr ---\n${result.stderr.trim()}',
    if (errorMsg != null) errorMsg,
  ].join('\n\n');

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            color: ok ? const Color(0xFF10B981) : const Color(0xFFEF4444),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              ok
                  ? 'Unattended-upgrades activo en $serverName'
                  : 'Error activando unattended-upgrades',
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 640,
        height: 340,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF060A13),
            borderRadius: BorderRadius.circular(8),
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              output.isNotEmpty ? output : '(Sin salida)',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                color: Colors.white70,
              ),
            ),
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.icon,
    required this.color,
    required this.title,
  });

  final IconData icon;
  final Color color;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: color,
          ),
        ),
      ],
    );
  }
}
