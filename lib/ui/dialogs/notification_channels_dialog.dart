import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/notification_models.dart';
import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

/// Diálogo para gestionar canales externos de notificación (Telegram, ntfy, Webhook JSON, SMTP).
class NotificationChannelsDialog extends StatelessWidget {
  const NotificationChannelsDialog({super.key, required this.controller});

  final CucuSysController controller;

  Future<void> _addOrEdit(
    BuildContext context, [
    NotificationChannelConfig? existing,
  ]) async {
    final result = await showDialog<NotificationChannelConfig>(
      context: context,
      builder: (_) => _NotificationChannelEditorDialog(existing: existing),
    );
    if (result != null) {
      await controller.saveNotificationChannel(result);
    }
  }

  Future<void> _testChannel(
    BuildContext context,
    NotificationChannelConfig channel,
  ) async {
    try {
      await controller.testNotificationChannel(channel);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Notificación de prueba enviada a "${channel.name}".'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error enviando prueba a "${channel.name}": $e'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  IconData _iconFor(NotificationChannelType type) => switch (type) {
        NotificationChannelType.telegram => Icons.send_outlined,
        NotificationChannelType.ntfy => Icons.notifications_active_outlined,
        NotificationChannelType.webhook => Icons.webhook_outlined,
        NotificationChannelType.smtp => Icons.email_outlined,
      };

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final channels = controller.notificationChannels;
        return AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.campaign_outlined, size: 20, color: NocPalette.cyan),
              const SizedBox(width: 8),
              const Expanded(child: Text('Canales de Notificación Externos')),
              FilledButton.tonalIcon(
                onPressed: () => _addOrEdit(context),
                icon: const Icon(Icons.add, size: 17),
                label: const Text('Añadir canal'),
              ),
            ],
          ),
          content: SizedBox(
            width: 700,
            height: 440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Envía alertas automáticamente a Telegram, ntfy / UnifiedPush, Webhook JSON o correo SMTP cuando no estés frente al escritorio. Todos los tokens y contraseñas se cifran dentro de vault.enc.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: channels.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.notifications_off_outlined,
                                size: 38,
                                color: Colors.white38,
                              ),
                              const SizedBox(height: 10),
                              const Text(
                                'No hay canales externos configurados todavía.',
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                onPressed: () => _addOrEdit(context),
                                icon: const Icon(Icons.add),
                                label: const Text('Crear primer canal'),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: channels.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final ch = channels[index];
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                _iconFor(ch.type),
                                color: ch.enabled
                                    ? NocPalette.cyan
                                    : Colors.grey,
                              ),
                              title: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      ch.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (ch.minSeverity ==
                                                  NotificationMinSeverity
                                                      .criticalOnly
                                              ? NocPalette.red
                                              : NocPalette.amber)
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      ch.minSeverity ==
                                              NotificationMinSeverity
                                                  .criticalOnly
                                          ? 'CRITICAL'
                                          : 'WARN+CRIT',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: ch.minSeverity ==
                                                NotificationMinSeverity
                                                    .criticalOnly
                                            ? NocPalette.red
                                            : NocPalette.amber,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'cooldown ${ch.cooldownMinutes}m${ch.notifyOnRecovery ? ' · OK' : ''}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(fontSize: 10.5),
                                  ),
                                ],
                              ),
                              subtitle: Text(
                                '${ch.type.label} · ${ch.targetSummary}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Wrap(
                                spacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Switch(
                                    value: ch.enabled,
                                    onChanged: (v) => controller
                                        .toggleNotificationChannel(ch.id, v),
                                  ),
                                  IconButton(
                                    tooltip: 'Enviar prueba',
                                    icon: const Icon(
                                      Icons.play_arrow_outlined,
                                      size: 19,
                                    ),
                                    onPressed: () => _testChannel(context, ch),
                                  ),
                                  IconButton(
                                    tooltip: 'Editar canal',
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                    onPressed: () => _addOrEdit(context, ch),
                                  ),
                                  IconButton(
                                    tooltip: 'Eliminar canal',
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                      color:
                                          Theme.of(context).colorScheme.error,
                                    ),
                                    onPressed: () => controller
                                        .deleteNotificationChannel(ch.id),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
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
}

class _NotificationChannelEditorDialog extends StatefulWidget {
  const _NotificationChannelEditorDialog({this.existing});

  final NotificationChannelConfig? existing;

  @override
  State<_NotificationChannelEditorDialog> createState() =>
      _NotificationChannelEditorDialogState();
}

class _NotificationChannelEditorDialogState
    extends State<_NotificationChannelEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late NotificationChannelType _type;
  late NotificationMinSeverity _minSeverity;
  late bool _enabled;
  late bool _notifyOnRecovery;
  late bool _smtpUseTls;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _cooldownCtrl;
  late final TextEditingController _tgTokenCtrl;
  late final TextEditingController _tgChatCtrl;
  late final TextEditingController _ntfyUrlCtrl;
  late final TextEditingController _ntfyTopicCtrl;
  late final TextEditingController _ntfyTokenCtrl;
  late final TextEditingController _webhookUrlCtrl;
  late final TextEditingController _webhookAuthCtrl;
  late final TextEditingController _smtpHostCtrl;
  late final TextEditingController _smtpPortCtrl;
  late final TextEditingController _smtpUserCtrl;
  late final TextEditingController _smtpPassCtrl;
  late final TextEditingController _smtpFromCtrl;
  late final TextEditingController _smtpToCtrl;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? NotificationChannelType.telegram;
    _minSeverity = e?.minSeverity ?? NotificationMinSeverity.criticalOnly;
    _enabled = e?.enabled ?? true;
    _notifyOnRecovery = e?.notifyOnRecovery ?? true;
    _smtpUseTls = e?.smtpUseTls ?? true;

    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _cooldownCtrl = TextEditingController(text: '${e?.cooldownMinutes ?? 15}');
    _tgTokenCtrl = TextEditingController(text: e?.telegramBotToken ?? '');
    _tgChatCtrl = TextEditingController(text: e?.telegramChatId ?? '');
    _ntfyUrlCtrl =
        TextEditingController(text: e?.ntfyServerUrl ?? 'https://ntfy.sh');
    _ntfyTopicCtrl = TextEditingController(text: e?.ntfyTopic ?? '');
    _ntfyTokenCtrl = TextEditingController(text: e?.ntfyAuthToken ?? '');
    _webhookUrlCtrl = TextEditingController(text: e?.webhookUrl ?? '');
    _webhookAuthCtrl = TextEditingController(text: e?.webhookAuthHeader ?? '');
    _smtpHostCtrl = TextEditingController(text: e?.smtpHost ?? '');
    _smtpPortCtrl = TextEditingController(text: '${e?.smtpPort ?? 587}');
    _smtpUserCtrl = TextEditingController(text: e?.smtpUsername ?? '');
    _smtpPassCtrl = TextEditingController(text: e?.smtpPassword ?? '');
    _smtpFromCtrl = TextEditingController(text: e?.smtpFrom ?? '');
    _smtpToCtrl = TextEditingController(text: e?.smtpTo ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cooldownCtrl.dispose();
    _tgTokenCtrl.dispose();
    _tgChatCtrl.dispose();
    _ntfyUrlCtrl.dispose();
    _ntfyTopicCtrl.dispose();
    _ntfyTokenCtrl.dispose();
    _webhookUrlCtrl.dispose();
    _webhookAuthCtrl.dispose();
    _smtpHostCtrl.dispose();
    _smtpPortCtrl.dispose();
    _smtpUserCtrl.dispose();
    _smtpPassCtrl.dispose();
    _smtpFromCtrl.dispose();
    _smtpToCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _nameCtrl.text.trim().isEmpty
        ? _type.label
        : _nameCtrl.text.trim();
    final cooldown =
        (int.tryParse(_cooldownCtrl.text.trim()) ?? 15).clamp(0, 1440);
    final smtpPort =
        (int.tryParse(_smtpPortCtrl.text.trim()) ?? 587).clamp(1, 65535);

    Navigator.of(context).pop(
      NotificationChannelConfig(
        id: widget.existing?.id ?? generateId('notif'),
        name: name,
        type: _type,
        enabled: _enabled,
        minSeverity: _minSeverity,
        cooldownMinutes: cooldown,
        notifyOnRecovery: _notifyOnRecovery,
        telegramBotToken: _tgTokenCtrl.text.trim().isEmpty
            ? null
            : _tgTokenCtrl.text.trim(),
        telegramChatId: _tgChatCtrl.text.trim().isEmpty
            ? null
            : _tgChatCtrl.text.trim(),
        ntfyServerUrl: _ntfyUrlCtrl.text.trim().isEmpty
            ? 'https://ntfy.sh'
            : _ntfyUrlCtrl.text.trim(),
        ntfyTopic: _ntfyTopicCtrl.text.trim().isEmpty
            ? null
            : _ntfyTopicCtrl.text.trim(),
        ntfyAuthToken: _ntfyTokenCtrl.text.trim().isEmpty
            ? null
            : _ntfyTokenCtrl.text.trim(),
        webhookUrl: _webhookUrlCtrl.text.trim().isEmpty
            ? null
            : _webhookUrlCtrl.text.trim(),
        webhookAuthHeader: _webhookAuthCtrl.text.trim().isEmpty
            ? null
            : _webhookAuthCtrl.text.trim(),
        smtpHost: _smtpHostCtrl.text.trim().isEmpty
            ? null
            : _smtpHostCtrl.text.trim(),
        smtpPort: smtpPort,
        smtpUseTls: _smtpUseTls,
        smtpUsername: _smtpUserCtrl.text.trim().isEmpty
            ? null
            : _smtpUserCtrl.text.trim(),
        smtpPassword:
            _smtpPassCtrl.text.isEmpty ? null : _smtpPassCtrl.text,
        smtpFrom: _smtpFromCtrl.text.trim().isEmpty
            ? null
            : _smtpFromCtrl.text.trim(),
        smtpTo: _smtpToCtrl.text.trim().isEmpty
            ? null
            : _smtpToCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return AlertDialog(
      title: Text(isEdit ? 'Editar canal externo' : 'Nuevo canal de notificación'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nombre del canal',
                          hintText: 'Ej. Telegram Admin, ntfy Móvil, Correo NOC',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<NotificationChannelType>(
                        initialValue: _type,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Tipo',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: NotificationChannelType.values
                            .map(
                              (t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _type = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<NotificationMinSeverity>(
                        initialValue: _minSeverity,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Severidad mínima',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: NotificationMinSeverity.values
                            .map(
                              (s) => DropdownMenuItem(
                                value: s,
                                child: Text(s.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _minSeverity = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _cooldownCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(
                          labelText: 'Cooldown (min)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Notificar al recuperarse ([OK / RECUPERADO])'),
                  subtitle: const Text(
                    'Envía un aviso de recuperación cuando una alerta previamente notificada vuelve a OK.',
                  ),
                  value: _notifyOnRecovery,
                  onChanged: (v) => setState(() => _notifyOnRecovery = v),
                ),
                const Divider(height: 18),
                if (_type == NotificationChannelType.telegram) ...[
                  TextFormField(
                    controller: _tgTokenCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Bot Token (guardado cifrado) *',
                      hintText: '123456789:AAH...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) =>
                        (_type == NotificationChannelType.telegram &&
                                (v == null || v.trim().isEmpty))
                            ? 'Introduce el token de BotFather'
                            : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _tgChatCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Chat ID *',
                      hintText: 'Ej. 123456789 o -100...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) =>
                        (_type == NotificationChannelType.telegram &&
                                (v == null || v.trim().isEmpty))
                            ? 'Introduce el chat_id'
                            : null,
                  ),
                ],
                if (_type == NotificationChannelType.ntfy) ...[
                  TextFormField(
                    controller: _ntfyUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'URL servidor ntfy / UnifiedPush *',
                      hintText: 'https://ntfy.sh o https://ntfy.tudominio.es',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _ntfyTopicCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Topic *',
                      hintText: 'cucusys-alertas-privado',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) =>
                        (_type == NotificationChannelType.ntfy &&
                                (v == null || v.trim().isEmpty))
                            ? 'Introduce el topic de ntfy'
                            : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _ntfyTokenCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Token Bearer / Authorization (opcional)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                if (_type == NotificationChannelType.webhook) ...[
                  TextFormField(
                    controller: _webhookUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'URL del Webhook JSON *',
                      hintText: 'https://hooks.tudominio.es/cucusys',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) =>
                        (_type == NotificationChannelType.webhook &&
                                (v == null || v.trim().isEmpty))
                            ? 'Introduce la URL del webhook'
                            : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _webhookAuthCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Cabecera Authorization (opcional)',
                      hintText: 'Bearer mi-secreto',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                if (_type == NotificationChannelType.smtp) ...[
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _smtpHostCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Servidor SMTP *',
                            hintText: 'mail.tudominio.es',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (v) =>
                              (_type == NotificationChannelType.smtp &&
                                      (v == null || v.trim().isEmpty))
                                  ? 'Requerido'
                                  : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _smtpPortCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Puerto',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Usar TLS / STARTTLS'),
                    value: _smtpUseTls,
                    onChanged: (v) => setState(() => _smtpUseTls = v),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _smtpUserCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Usuario SMTP',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _smtpPassCtrl,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Contraseña SMTP',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _smtpFromCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Remitente (From) *',
                            hintText: 'alertas@tudominio.es',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (v) =>
                              (_type == NotificationChannelType.smtp &&
                                      (v == null || v.trim().isEmpty))
                                  ? 'Requerido'
                                  : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _smtpToCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Destinatario (To) *',
                            hintText: 'admin@tudominio.es',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (v) =>
                              (_type == NotificationChannelType.smtp &&
                                      (v == null || v.trim().isEmpty))
                                  ? 'Requerido'
                                  : null,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Canal activo'),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.save_outlined, size: 17),
          label: const Text('Guardar canal'),
        ),
      ],
    );
  }
}
