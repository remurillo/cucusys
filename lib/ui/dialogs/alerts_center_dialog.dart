import 'package:flutter/material.dart';

import '../../models/alert_models.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';
import 'apply_updates_dialog.dart';
import 'host_key_mismatch_dialog.dart';

class AlertsCenterDialog extends StatelessWidget {
  const AlertsCenterDialog({super.key, required this.controller});

  final CucuSysController controller;

  Future<void> _acknowledgeWithOptionalNote(
    BuildContext context,
    SystemAlert alert, {
    Duration? snoozeDuration,
  }) async {
    final noteCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          snoozeDuration == null
              ? 'Reconocer y silenciar alerta'
              : 'Posponer alerta (${snoozeDuration.inDays} días)',
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${alert.server.name} · ${alert.title}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Motivo / nota (opcional)',
                  hintText: 'Ej. UFW desactivado a propósito, disco externo multimedia…',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              snoozeDuration == null ? 'Reconocer' : 'Posponer',
            ),
          ),
        ],
      ),
    );
    final note = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (confirmed == true) {
      await controller.acknowledgeAlert(
        alert,
        snoozeDuration: snoozeDuration,
        note: note,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final active = controller.activeAlerts;
        final muted = controller.mutedAlerts;

        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.notifications_active_outlined, size: 20),
              SizedBox(width: 8),
              Text('Centro de Alertas y Avisos'),
            ],
          ),
          content: SizedBox(
            width: 720,
            height: 460,
            child: DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  TabBar(
                    tabs: [
                      Tab(text: 'Activas (${active.length})'),
                      Tab(text: 'Reconocidas / Pospuestas (${muted.length})'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: TabBarView(
                      children: [
                        // Pestaña 1: Alertas activas
                        active.isEmpty
                            ? const Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.check_circle_outline,
                                      size: 40,
                                      color: NocPalette.green,
                                    ),
                                    SizedBox(height: 10),
                                    Text(
                                      'Todo en orden. No hay alertas activas sin reconocer.',
                                    ),
                                  ],
                                ),
                              )
                            : ListView.separated(
                                itemCount: active.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final alert = active[index];
                                  final color = alert.isCritical
                                      ? NocPalette.red
                                      : NocPalette.amber;
                                  final banTarget = _extractBanTarget(alert);
                                  void navigateToAlertSource() {
                                    Navigator.of(context).pop();
                                    if (alert.moduleId != null &&
                                        alert.moduleId!.isNotEmpty) {
                                      controller.openModuleFullscreen(
                                        alert.moduleId!,
                                        serverId: alert.server.id,
                                      );
                                    } else {
                                      controller.selectServer(alert.server.id);
                                    }
                                  }

                                  return ListTile(
                                    dense: true,
                                    onTap: navigateToAlertSource,
                                    leading: Icon(
                                      alert.isCritical
                                          ? Icons.error_outline
                                          : Icons.warning_amber_rounded,
                                      color: color,
                                    ),
                                    title: Text(
                                      alert.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${alert.server.name} (${alert.server.host}) · ${alert.category}',
                                    ),
                                    trailing: !controller.canAdminister
                                        ? Wrap(
                                            spacing: 6,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              TextButton.icon(
                                                style: TextButton.styleFrom(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                ),
                                                onPressed:
                                                    navigateToAlertSource,
                                                icon: const Icon(
                                                  Icons.open_in_new,
                                                  size: 14,
                                                ),
                                                label: Text(
                                                  alert.moduleId != null
                                                      ? 'Ir al módulo'
                                                      : 'Ver servidor',
                                                ),
                                              ),
                                              const Chip(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                label: Text(
                                                  'Solo lectura',
                                                  style:
                                                      TextStyle(fontSize: 11),
                                                ),
                                              ),
                                            ],
                                          )
                                        : Wrap(
                                      spacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        TextButton.icon(
                                          style: TextButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          onPressed: navigateToAlertSource,
                                          icon: const Icon(
                                            Icons.open_in_new,
                                            size: 14,
                                          ),
                                          label: Text(
                                            alert.moduleId != null
                                                ? 'Ir al módulo'
                                                : 'Ver servidor',
                                          ),
                                        ),
                                        if (alert.key == 'updates:pending')
                                          FilledButton.tonalIcon(
                                            style: FilledButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              backgroundColor: NocPalette.green
                                                  .withValues(alpha: 0.18),
                                              foregroundColor: NocPalette.green,
                                            ),
                                            onPressed: () {
                                              showDialog<void>(
                                                context: context,
                                                builder: (_) =>
                                                    ApplyUpdatesDialog(
                                                  controller: controller,
                                                  server: alert.server,
                                                ),
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.system_update_alt,
                                              size: 14,
                                            ),
                                            label: const Text('Actualizar'),
                                          ),
                                        if (alert.key == 'ssh:host_key_changed')
                                          FilledButton.tonalIcon(
                                            style: FilledButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              backgroundColor: NocPalette.red
                                                  .withValues(alpha: 0.2),
                                              foregroundColor:
                                                  const Color(0xFFF87171),
                                            ),
                                            onPressed: () {
                                              final mm = controller
                                                  .runtimeFor(alert.server.id)
                                                  .hostKeyMismatch;
                                              if (mm == null) return;
                                              showDialog<void>(
                                                context: context,
                                                builder: (_) =>
                                                    HostKeyMismatchDialog(
                                                  controller: controller,
                                                  server: alert.server,
                                                  mismatch: mm,
                                                ),
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.gpp_bad_outlined,
                                              size: 14,
                                            ),
                                            label: const Text('Revisar clave'),
                                          ),
                                        if (banTarget != null)
                                          FilledButton.tonalIcon(
                                            style: FilledButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              backgroundColor: NocPalette.red
                                                  .withValues(alpha: 0.2),
                                              foregroundColor:
                                                  const Color(0xFFF87171),
                                            ),
                                            onPressed: () async {
                                              final r = await controller
                                                  .banFail2BanIp(
                                                alert.server.id,
                                                banTarget.$1,
                                                banTarget.$2,
                                              );
                                              if (!context.mounted) return;
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    r.isSuccess
                                                        ? 'IP ${banTarget.$2} bloqueada en ${banTarget.$1}'
                                                        : 'Error: ${r.stderr.trim()}',
                                                  ),
                                                ),
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.block,
                                              size: 14,
                                            ),
                                            label: const Text('Bloquear'),
                                          ),
                                        OutlinedButton(
                                          style: OutlinedButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          onPressed: () =>
                                              _acknowledgeWithOptionalNote(
                                            context,
                                            alert,
                                          ),
                                          child: const Text('Reconocer'),
                                        ),
                                        PopupMenuButton<int>(
                                          tooltip: 'Recordar en X días',
                                          onSelected: (days) =>
                                              _acknowledgeWithOptionalNote(
                                            context,
                                            alert,
                                            snoozeDuration:
                                                Duration(days: days),
                                          ),
                                          itemBuilder: (_) => const [
                                            PopupMenuItem(
                                              value: 1,
                                              child: Text('Recordar en 1 día'),
                                            ),
                                            PopupMenuItem(
                                              value: 3,
                                              child: Text('Recordar en 3 días'),
                                            ),
                                            PopupMenuItem(
                                              value: 7,
                                              child: Text('Recordar en 7 días'),
                                            ),
                                            PopupMenuItem(
                                              value: 15,
                                              child: Text('Recordar en 15 días'),
                                            ),
                                            PopupMenuItem(
                                              value: 30,
                                              child: Text('Recordar en 30 días'),
                                            ),
                                          ],
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: Colors.white
                                                    .withValues(alpha: 0.2),
                                              ),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.snooze,
                                                  size: 15,
                                                ),
                                                SizedBox(width: 4),
                                                Text(
                                                  'Posponer',
                                                  style:
                                                      TextStyle(fontSize: 12),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Ir al servidor',
                                          icon: const Icon(
                                            Icons.open_in_new,
                                            size: 17,
                                          ),
                                          onPressed: () {
                                            Navigator.of(context).pop();
                                            controller
                                                .selectServer(alert.server.id);
                                          },
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                        // Pestaña 2: Reconocidas / Pospuestas
                        muted.isEmpty
                            ? const Center(
                                child: Text(
                                  'No hay alertas reconocidas ni pospuestas.',
                                ),
                              )
                            : ListView.separated(
                                itemCount: muted.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final rule = muted[index];
                                  return ListTile(
                                    dense: true,
                                    leading: Icon(
                                      rule.isPermanent
                                          ? Icons.notifications_off_outlined
                                          : Icons.snooze,
                                      color: NocPalette.cyan,
                                    ),
                                    title: Text(
                                      '${rule.serverName} · ${rule.alertTitle}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${rule.statusLabel}${rule.note.isNotEmpty ? " · Nota: ${rule.note}" : ""}',
                                    ),
                                    trailing: controller.canAdminister
                                        ? TextButton.icon(
                                            onPressed: () => controller
                                                .unmuteAlertRule(rule.id),
                                            icon: const Icon(
                                              Icons
                                                  .notifications_active_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('Reactivar'),
                                          )
                                        : const Chip(
                                            visualDensity:
                                                VisualDensity.compact,
                                            label: Text(
                                              'Solo lectura',
                                              style: TextStyle(fontSize: 11),
                                            ),
                                          ),
                                  );
                                },
                              ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        );
      },
    );
  }

  /// Si la alerta corresponde a una IP sin bloquear de Fail2Ban, extrae (jail, ip).
  (String, String)? _extractBanTarget(SystemAlert alert) {
    const prefix = 'module:fail2ban:unbanned:';
    if (!alert.key.startsWith(prefix)) return null;
    final rest = alert.key.substring(prefix.length);
    final idx = rest.indexOf(':');
    if (idx <= 0 || idx >= rest.length - 1) return null;
    final jail = rest.substring(0, idx);
    final ip = rest.substring(idx + 1);
    return (jail, ip);
  }
}
