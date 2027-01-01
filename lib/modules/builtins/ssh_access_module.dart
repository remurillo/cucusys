import 'package:flutter/material.dart';

import '../../core/modules/security_network_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

class SshAccessModule extends CucuSysModule {
  const SshAccessModule();

  static const _inspector = SshAccessInspector();

  @override
  String get id => 'ssh_access';

  @override
  String get name => 'Seguridad y Acceso SSH';

  @override
  String get description =>
      'Verifica reglas de bloqueo en /etc/hosts.deny (ej. sshd: ALL), hosts.allow, firewall activo y sshd_config';

  @override
  String get category => 'Seguridad';

  @override
  IconData get icon => Icons.security;

  @override
  Color get accentColor => const Color(0xFF14B8A6);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as SshAccessData?;
    if (data == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final denyOk = data.hasSshdDenyRule;
    final fwOk = data.firewallActive;
    final rootPassRisk =
        data.passwordAuth == 'yes' && data.permitRootLogin == 'yes';

    return ModuleCardFrame(
      module: this,
      result: result,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatusPill(
                icon: denyOk
                    ? Icons.verified_user_outlined
                    : Icons.warning_amber_rounded,
                label: denyOk
                    ? 'hosts.deny protegido (${data.hostsDenyRules.length})'
                    : (data.hostsDenyRules.isEmpty
                        ? 'hosts.deny sin reglas de bloqueo'
                        : 'hosts.deny sin sshd / ALL'),
                color: denyOk
                    ? const Color(0xFF10B981)
                    : const Color(0xFFF59E0B),
              ),
              _StatusPill(
                icon: fwOk ? Icons.shield_outlined : Icons.gpp_maybe_outlined,
                label: fwOk
                    ? 'Firewall ${data.firewallType.toUpperCase()} activo (${data.firewallRulesCount})'
                    : 'Sin firewall activo',
                color:
                    fwOk ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
              ),
              _StatusPill(
                icon: Icons.terminal,
                label: 'SSH :${data.sshPort}',
                color: const Color(0xFF38BDF8),
              ),
              _StatusPill(
                icon: Icons.password_outlined,
                label: 'PasswordAuth: ${data.passwordAuth}',
                color: data.passwordAuth == 'no'
                    ? const Color(0xFF10B981)
                    : (rootPassRisk
                        ? const Color(0xFFF59E0B)
                        : scheme.onSurfaceVariant),
              ),
              _StatusPill(
                icon: Icons.admin_panel_settings_outlined,
                label: 'PermitRoot: ${data.permitRootLogin}',
                color: data.permitRootLogin == 'no' ||
                        data.permitRootLogin == 'prohibit-password'
                    ? const Color(0xFF10B981)
                    : (rootPassRisk
                        ? const Color(0xFFF59E0B)
                        : scheme.onSurfaceVariant),
              ),
              if (data.sshdUsesLibwrap != null)
                _StatusPill(
                  icon: Icons.link,
                  label: data.sshdUsesLibwrap!
                      ? 'sshd + libwrap'
                      : 'sshd sin libwrap',
                  color: data.sshdUsesLibwrap!
                      ? const Color(0xFF10B981)
                      : scheme.onSurfaceVariant,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _RulesBox(
                  title: '/etc/hosts.deny (${data.hostsDenyRules.length})',
                  emptyText: data.hostsDenyExists
                      ? 'Sin reglas activas (solo comentarios o vacío). Ejemplo recomendado: sshd: ALL'
                      : 'Archivo /etc/hosts.deny no encontrado.',
                  rules: data.hostsDenyRules,
                  borderColor: denyOk
                      ? const Color(0xFF10B981).withValues(alpha: 0.35)
                      : const Color(0xFFF59E0B).withValues(alpha: 0.45),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _RulesBox(
                  title: '/etc/hosts.allow (${data.hostsAllowRules.length})',
                  emptyText: 'Sin excepciones activas en /etc/hosts.allow.',
                  rules: data.hostsAllowRules,
                  borderColor: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
          if (data.hostsDenyRules.isNotEmpty &&
              data.sshdUsesLibwrap == false) ...[
            const SizedBox(height: 8),
            Text(
              'Nota: el binario sshd de esta distribución no está enlazado con libwrap; las reglas de hosts.deny aplican solo a servicios con soporte TCP Wrappers (usa firewall o CUCUSYS_ALLOW_IPS como defensa adicional).',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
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

class _RulesBox extends StatelessWidget {
  const _RulesBox({
    required this.title,
    required this.emptyText,
    required this.rules,
    required this.borderColor,
  });

  final String title;
  final String emptyText;
  final List<String> rules;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 6),
          if (rules.isEmpty)
            Text(
              emptyText,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            )
          else
            for (final r in rules.take(12))
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: SelectableText(
                  r,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                  ),
                ),
              ),
          if (rules.length > 12)
            Text(
              '… y ${rules.length - 12} regla(s) más',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
