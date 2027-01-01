import 'package:flutter/material.dart';

import '../../core/modules/security_audit_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../ui/dialogs/unattended_upgrades_dialog.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

class AuthAuditModule extends CucuSysModule {
  const AuthAuditModule();

  static const _inspector = AuthAuditInspector();

  @override
  String get id => 'auth_audit';

  @override
  String get name => 'Auditoría de Accesos y Sistema';

  @override
  String get description =>
      'Sesiones activas, últimos accesos, UID 0, AppArmor/SELinux, parches automáticos e instalación de Fail2Ban en 1 clic';

  @override
  String get category => 'Seguridad';

  @override
  IconData get icon => Icons.policy_outlined;

  @override
  Color get accentColor => const Color(0xFF8B5CF6);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  Future<void> _confirmAndInstallFail2Ban(
    BuildContext context,
    ServerProfile server,
    ModuleActionContext actions,
  ) async {
    final installFn = actions.installFail2Ban;
    if (installFn == null) return;

    final extraCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.security, color: Color(0xFF10B981)),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Instalar Fail2Ban en ${server.name}'),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CucuSys instalará y configurará Fail2Ban automáticamente en este servidor:',
                  style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 10),
                const Text(
                  '• Instala fail2ban (y python3-systemd en Debian/Ubuntu) con el gestor de paquetes del sistema.\n'
                  '• Detecta automáticamente nftables/iptables y el puerto SSH real.\n'
                  '• Crea /etc/fail2ban/jail.local (haciendo copia de seguridad si ya existe) con jaulas para SSH, recidive y los servicios detectados (Nginx, Apache, Postfix, Dovecot).\n'
                  '• Protege automáticamente 127.0.0.1/8, ::1 y la IP actual de conexión SSH en ignoreip para evitar autobloqueos.\n'
                  '• Valida con fail2ban-client -t y activa el servicio.',
                  style: TextStyle(fontSize: 12.5, height: 1.45),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: extraCtrl,
                  decoration: const InputDecoration(
                    labelText: 'IPs o rangos adicionales en ignoreip (opcional)',
                    hintText: 'Ej.: 203.0.113.10 198.51.100.0/24',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.download_done, size: 17),
            label: const Text('Instalar y activar'),
          ),
        ],
      ),
    );

    final extraIgnoreIps = extraCtrl.text.trim();
    extraCtrl.dispose();
    if (confirmed != true || !context.mounted) return;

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
                      'Instalando Fail2Ban en ${server.name}…',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Instalando paquetes, detectando servicios y validando jaulas (20–60 s).',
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

    CommandResult? result;
    String? errorMsg;
    try {
      result = await installFn(extraIgnoreIps: extraIgnoreIps);
    } catch (e) {
      errorMsg = e.toString();
    } finally {
      if (progressCtx != null && progressCtx!.mounted) {
        Navigator.of(progressCtx!).pop();
      }
    }

    final ok = errorMsg == null && (result?.isSuccess ?? false);
    actions.notify(
      ok
          ? 'Fail2Ban instalado y activado en ${server.name}'
          : 'Error al instalar Fail2Ban: ${errorMsg ?? (result?.stderr.trim().isNotEmpty == true ? result!.stderr.trim() : 'código ${result?.exitCode}')}',
      isError: !ok,
    );

    if (!context.mounted) return;
    final output = [
      if (result != null && result.stdout.trim().isNotEmpty)
        result.stdout.trim(),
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
                    ? 'Fail2Ban instalado en ${server.name}'
                    : 'Error instalando Fail2Ban en ${server.name}',
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 640,
          height: 360,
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

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as AuthAuditData?;
    if (data == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final unbanned = data.unbannedAttackers;

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        if (!data.fail2banAvailable && actions.installFail2Ban != null)
          FilledButton.icon(
            onPressed: () =>
                _confirmAndInstallFail2Ban(context, server, actions),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.security, size: 15),
            label: const Text('Instalar Fail2Ban (1 clic)'),
          ),
        if (data.fail2banAvailable && actions.openModule != null)
          OutlinedButton.icon(
            onPressed: () => actions.openModule!('fail2ban'),
            icon: const Icon(Icons.shield_outlined, size: 15),
            label: const Text('Abrir Fail2Ban'),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _AuditPill(
                icon: Icons.person_outline,
                label: 'Sesiones activas: ${data.activeSessions.length}',
                color: const Color(0xFF38BDF8),
              ),
              _AuditPill(
                icon: Icons.admin_panel_settings_outlined,
                label: data.extraUid0Users.isEmpty
                    ? 'UID 0: solo root'
                    : 'UID 0 extra: ${data.extraUid0Users.join(', ')}',
                color: data.extraUid0Users.isEmpty
                    ? const Color(0xFF10B981)
                    : const Color(0xFFEF4444),
              ),
              if (data.emptyPasswordUsers.isNotEmpty)
                _AuditPill(
                  icon: Icons.lock_open,
                  label:
                      'Sin contraseña: ${data.emptyPasswordUsers.join(', ')}',
                  color: const Color(0xFFEF4444),
                ),
              _AuditPill(
                icon: Icons.verified_user_outlined,
                label: data.macFramework != 'none'
                    ? '${data.macFramework.toUpperCase()}: ${data.macStatus}'
                    : 'Sin AppArmor/SELinux',
                color: data.macStatus == 'enforcing'
                    ? const Color(0xFF10B981)
                    : scheme.onSurfaceVariant,
              ),
              if (data.unattendedUpgradesActive != null)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => showUnattendedUpgradesDialog(
                    context,
                    serverName: server.name,
                    isActive: data.unattendedUpgradesActive!,
                    statusLabel: data.unattendedUpgradesActive!
                        ? 'Activo'
                        : 'Inactivo / No instalado',
                    onInstall: actions.installUnattendedUpgrades != null
                        ? () async {
                            final r =
                                await actions.installUnattendedUpgrades!();
                            return (
                              ok: r.isSuccess,
                              stdout: r.stdout,
                              stderr: r.stderr,
                            );
                          }
                        : null,
                    onNotify: actions.notify,
                  ),
                  child: _AuditPill(
                    icon: Icons.system_update_alt,
                    label: data.unattendedUpgradesActive!
                        ? 'Auto-updates: activo (i)'
                        : (actions.installUnattendedUpgrades != null
                            ? 'Auto-updates: inactivo · Activar (1 clic)'
                            : 'Auto-updates: inactivo (i)'),
                    color: data.unattendedUpgradesActive!
                        ? const Color(0xFF10B981)
                        : const Color(0xFFF59E0B),
                  ),
                ),
              if (data.sudoUsers.isNotEmpty)
                _AuditPill(
                  icon: Icons.group_outlined,
                  label: 'sudo: ${data.sudoUsers.join(', ')}',
                  color: scheme.onSurfaceVariant,
                ),
              if (data.hostsAllowAgeDays != null)
                _AuditPill(
                  icon: data.hostsAllowTrusted
                      ? Icons.verified_outlined
                      : Icons.history_toggle_off,
                  label: data.hostsAllowTrusted
                      ? 'hosts.allow: fiable (${data.hostsAllowAgeDays}d)'
                      : 'hosts.allow: modificado hace ${data.hostsAllowAgeDays}d (<30d)',
                  color: data.hostsAllowTrusted
                      ? const Color(0xFF10B981)
                      : const Color(0xFFF59E0B),
                ),
            ],
          ),
          if (data.newSshLogins.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444).withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.notification_important_outlined,
                        size: 17,
                        color: Color(0xFFEF4444),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Accesos SSH desde IP nueva (${data.newSshLogins.length}) — sin logins previos',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                            color: Color(0xFFF87171),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final login in data.newSshLogins)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest
                            .withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: const Color(0xFFEF4444)
                              .withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText(
                                  '${login.ip}  ·  ${login.user} (${login.method})'
                                  '${login.timestamp.isNotEmpty ? ' · ${login.timestamp}' : ''}',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                                if (login.inHostsAllow)
                                  Text(
                                    'En /etc/hosts.allow, pero el fichero se modificó hace ${login.hostsAllowAgeDays ?? 0} día(s) (< 30 días)',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFFFBBF24),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (actions.acknowledgeAlert != null)
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () async {
                                await actions.acknowledgeAlert!(
                                  'module:auth_audit:new_ssh_login_ip:${login.ip}',
                                  'Acceso SSH desde IP nueva ${login.ip}',
                                );
                                actions.notify(
                                  'Acceso desde ${login.ip} reconocido y silenciado.',
                                );
                              },
                              icon: const Icon(Icons.check, size: 14),
                              label: const Text('Es mía'),
                            ),
                          if (data.fail2banAvailable) ...[
                            const SizedBox(width: 6),
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                backgroundColor: const Color(0xFFEF4444)
                                    .withValues(alpha: 0.2),
                                foregroundColor: const Color(0xFFF87171),
                              ),
                              onPressed: () async {
                                final r = await actions.runCommand(
                                  Fail2BanInstallerScript.buildSafeBanCommand(
                                    data.fail2banSshJail,
                                    login.ip,
                                  ),
                                  withSudo: true,
                                );
                                actions.notify(
                                  r.isSuccess
                                      ? 'IP ${login.ip} bloqueada en Fail2Ban (${data.fail2banSshJail})'
                                      : 'No se pudo bloquear ${login.ip}: ${r.stderr.trim()}',
                                  isError: !r.isSuccess,
                                );
                                await actions.refreshModule();
                              },
                              icon: const Icon(Icons.block, size: 14),
                              label: const Text('Bloquear'),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          // Cuando Fail2Ban está instalado, evitamos duplicar alertas y bloqueos aquí
          // (el módulo Fail2Ban es la única consola de intrusiones y bloqueos).
          if (data.fail2banAvailable)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: const Color(0xFF10B981).withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_user_outlined,
                    size: 16,
                    color: Color(0xFF10B981),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Protección contra intrusiones SSH gestionada por Fail2Ban (jail ${data.fail2banSshJail}). Consulta y bloquea IPs desde el módulo Fail2Ban.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (actions.openModule != null) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => actions.openModule!('fail2ban'),
                      child: const Text('Ir a Fail2Ban →'),
                    ),
                  ],
                ],
              ),
            )
          else ...[
            Row(
              children: [
                const Icon(
                  Icons.shield_outlined,
                  size: 16,
                  color: Color(0xFFF59E0B),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'IPs con intentos SSH fallidos (24h): ${data.failedIps.length}'
                    '${unbanned.isNotEmpty ? ' · sin Fail2Ban' : ''}',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                if (actions.installFail2Ban != null)
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        _confirmAndInstallFail2Ban(context, server, actions),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.security, size: 14),
                    label: const Text('Instalar Fail2Ban (1 clic)'),
                  )
                else
                  Text(
                    'Fail2Ban no detectado',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (data.failedIps.isEmpty)
              Text(
                'Sin picos de intentos SSH fallidos en las últimas 24h.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: const Color(0xFF10B981),
                    ),
              )
            else
              Column(
                children: [
                  for (final entry in data.failedIps.take(15))
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest
                            .withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: const Color(0xFFF59E0B)
                              .withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: Color(0xFFF59E0B),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SelectableText(
                              entry.ip,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                          Text(
                            '${entry.attempts} intento(s)',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(width: 10),
                          const Text(
                            'Sin Fail2Ban',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
          if (data.activeSessions.isNotEmpty ||
              data.recentLogins.isNotEmpty) ...[
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                'Sesiones activas (${data.activeSessions.length}) y últimos accesos (${data.recentLogins.length})',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              children: [
                if (data.activeSessions.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Sesiones activas (who):',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final s in data.activeSessions)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SelectableText(
                        s,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
                if (data.recentLogins.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Últimos accesos (last):',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final l in data.recentLogins)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SelectableText(
                        l,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AuditPill extends StatelessWidget {
  const _AuditPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
