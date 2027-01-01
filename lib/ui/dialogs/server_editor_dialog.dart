import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/monitoring_models.dart';
import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import 'monitoring_templates_dialog.dart';
import 'server_monitoring_dialog.dart';

class ServerEditorDialog extends StatefulWidget {
  const ServerEditorDialog({
    super.key,
    required this.controller,
    this.existing,
  });

  final CucuSysController controller;
  final ServerProfile? existing;

  @override
  State<ServerEditorDialog> createState() => _ServerEditorDialogState();
}

class _ServerEditorDialogState extends State<ServerEditorDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _uriQuickCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _keyPathCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _passphraseCtrl;
  late final TextEditingController _remotePathCtrl;
  late final TextEditingController _tagsCtrl;
  late final TextEditingController _pinnedServicesCtrl;
  late final TextEditingController _notesCtrl;

  late AuthMethod _authMethod;
  late bool _useSudo;
  late bool _monitoringPaused;
  late bool _autoUpdateOnThreshold;
  late int _autoUpdateWindowStartHour;
  late int _autoUpdateWindowEndHour;
  String? _monitoringTemplateId;
  MonitoringConfig? _monitoringConfig;
  String? _sshHostKeyFingerprint;
  String? _sshHostKeyType;
  DateTime? _sshHostKeySeenAt;
  bool _obscurePassword = true;
  bool _testing = false;
  String? _testMessage;
  bool? _testOk;
  List<String> _discoveredKeys = const [];
  String _remoteServerPubKey = '';
  String _remoteServerAuthCmd = '';
  bool _authorizingKey = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _uriQuickCtrl = TextEditingController();
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _groupCtrl = TextEditingController(text: e?.group ?? 'General');
    _hostCtrl = TextEditingController(text: e?.host ?? '');
    _portCtrl = TextEditingController(text: '${e?.port ?? 22}');
    _userCtrl = TextEditingController(text: e?.username ?? 'root');
    _keyPathCtrl = TextEditingController(text: e?.privateKeyPath ?? '');
    _passwordCtrl = TextEditingController(text: e?.password ?? '');
    _passphraseCtrl = TextEditingController(text: e?.passphrase ?? '');
    _remotePathCtrl = TextEditingController(text: e?.defaultRemotePath ?? '/');
    _tagsCtrl = TextEditingController(text: e?.tags.join(', ') ?? '');
    _pinnedServicesCtrl =
        TextEditingController(text: e?.pinnedServices.join(', ') ?? '');
    _notesCtrl = TextEditingController(text: e?.notes ?? '');

    _authMethod = e?.authMethod ?? AuthMethod.sshAgent;
    _useSudo = e?.useSudo ?? false;
    _monitoringPaused = e?.monitoringPaused ?? false;
    _autoUpdateOnThreshold = e?.autoUpdateOnThreshold ?? false;
    _autoUpdateWindowStartHour = e?.autoUpdateWindowStartHour ?? 3;
    _autoUpdateWindowEndHour = e?.autoUpdateWindowEndHour ?? 5;
    _monitoringTemplateId = e?.monitoringTemplateId;
    _monitoringConfig = e?.monitoringConfig;
    _sshHostKeyFingerprint = e?.sshHostKeyFingerprint;
    _sshHostKeyType = e?.sshHostKeyType;
    _sshHostKeySeenAt = e?.sshHostKeySeenAt;
    _loadKeys();
  }

  Future<void> _loadKeys() async {
    final keys = await widget.controller.discoverLocalSshKeys();
    Map<String, dynamic>? sshInfo = widget.controller.remoteSshInfo;
    if (sshInfo == null &&
        widget.controller.isMonitorMode &&
        widget.controller.canAdminister) {
      try {
        sshInfo = await widget.controller.fetchRemoteServerSshInfo();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _discoveredKeys = keys;
      _remoteServerPubKey = ((sshInfo?['publicKey'] as String?) ?? '').trim();
      _remoteServerAuthCmd =
          ((sshInfo?['authorizeCommand'] as String?) ?? '').trim();
      if (_keyPathCtrl.text.isEmpty && keys.isNotEmpty) {
        _keyPathCtrl.text = keys.first;
      }
    });
  }

  Future<void> _authorizeServerKeyOnThisHost() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _authorizingKey = true;
      _testMessage = null;
      _testOk = null;
    });
    try {
      final draft = _buildDraft();
      final res = await widget.controller.authorizeRemoteServerKeyFromLocalPc(
        targets: [draft],
      );
      if (!mounted) return;
      setState(() {
        _authorizingKey = false;
        _testOk = res.ok > 0;
        _testMessage = res.ok > 0
            ? 'Clave de cucusys-server autorizada en ${draft.host}. Ahora puedes pulsar "Probar SSH".'
            : (res.errors.isNotEmpty
                ? res.errors.first
                : 'No se pudo autorizar la clave en ${draft.host}.');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _authorizingKey = false;
        _testOk = false;
        _testMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  void dispose() {
    _uriQuickCtrl.dispose();
    _nameCtrl.dispose();
    _groupCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _keyPathCtrl.dispose();
    _passwordCtrl.dispose();
    _passphraseCtrl.dispose();
    _remotePathCtrl.dispose();
    _tagsCtrl.dispose();
    _pinnedServicesCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _parseQuickUri() {
    final raw = _uriQuickCtrl.text.trim();
    if (raw.isEmpty) return;
    final normalized =
        raw.contains('://') ? raw : 'sftp://$raw';
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Formato no válido. Ejemplo: sftp://root@192.168.1.10/var/www'),
        ),
      );
      return;
    }
    setState(() {
      _hostCtrl.text = uri.host;
      if (uri.hasPort) _portCtrl.text = '${uri.port}';
      if (uri.userInfo.isNotEmpty) {
        _userCtrl.text = uri.userInfo.split(':').first;
      }
      if (uri.path.isNotEmpty) {
        _remotePathCtrl.text = uri.path;
      }
      if (_nameCtrl.text.trim().isEmpty) {
        _nameCtrl.text = uri.host;
      }
    });
  }

  ServerProfile _buildDraft() {
    final tags = _tagsCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final pinned = _pinnedServicesCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 22;

    return ServerProfile(
      id: widget.existing?.id ?? generateId('srv'),
      name: _nameCtrl.text.trim().isEmpty
          ? _hostCtrl.text.trim()
          : _nameCtrl.text.trim(),
      group: _groupCtrl.text.trim().isEmpty
          ? 'General'
          : _groupCtrl.text.trim(),
      host: _hostCtrl.text.trim(),
      port: port,
      username: _userCtrl.text.trim().isEmpty ? 'root' : _userCtrl.text.trim(),
      authMethod: _authMethod,
      privateKeyPath: _authMethod == AuthMethod.privateKey
          ? _keyPathCtrl.text.trim()
          : null,
      password: _authMethod == AuthMethod.password
          ? _passwordCtrl.text
          : null,
      passphrase: _authMethod == AuthMethod.privateKey &&
              _passphraseCtrl.text.isNotEmpty
          ? _passphraseCtrl.text
          : null,
      useSudo: _useSudo,
      defaultRemotePath: _remotePathCtrl.text.trim().isEmpty
          ? '/'
          : _remotePathCtrl.text.trim(),
      tags: tags,
      pinnedServices: pinned,
      enabledModules: widget.existing?.enabledModules ?? const [],
      quickCommands: widget.existing?.quickCommands ?? const [],
      notes: _notesCtrl.text.trim(),
      monitoringTemplateId: _monitoringTemplateId,
      monitoringConfig: (_monitoringConfig != null && !_monitoringConfig!.isEmpty)
          ? _monitoringConfig
          : null,
      monitoringPaused: _monitoringPaused,
      autoUpdateOnThreshold: _autoUpdateOnThreshold,
      autoUpdateWindowStartHour: _autoUpdateWindowStartHour,
      autoUpdateWindowEndHour: _autoUpdateWindowEndHour,
      // Si cambió host o puerto, limpiar huella TOFU para registrar el nuevo destino.
      sshHostKeyFingerprint: (widget.existing != null &&
              widget.existing!.host == _hostCtrl.text.trim() &&
              widget.existing!.port == port)
          ? _sshHostKeyFingerprint
          : null,
      sshHostKeyType: (widget.existing != null &&
              widget.existing!.host == _hostCtrl.text.trim() &&
              widget.existing!.port == port)
          ? _sshHostKeyType
          : null,
      sshHostKeySeenAt: (widget.existing != null &&
              widget.existing!.host == _hostCtrl.text.trim() &&
              widget.existing!.port == port)
          ? _sshHostKeySeenAt
          : null,
    );
  }

  Future<void> _testConnection() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _testing = true;
      _testMessage = null;
      _testOk = null;
    });
    try {
      final draft = _buildDraft();
      final res = await widget.controller.testConnection(draft);
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = res.isSuccess;
        _testMessage = res.isSuccess
            ? 'Conexión correcta (${res.latencyMs} ms): ${res.stdout.trim()}'
            : 'Error (${res.exitCode}): ${res.stderr.trim()}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _openMonitoringConfig() async {
    final draft = _buildDraft();
    final res = await showDialog<ServerMonitoringResult>(
      context: context,
      builder: (_) => ServerMonitoringDialog(
        controller: widget.controller,
        server: draft,
        initialTemplateId: _monitoringTemplateId,
        initialConfig: _monitoringConfig,
        initialPaused: _monitoringPaused,
      ),
    );
    if (res == null || !mounted) return;
    setState(() {
      _monitoringTemplateId = res.templateId;
      _monitoringConfig = res.monitoringConfig;
      if (res.monitoringPaused != null) {
        _monitoringPaused = res.monitoringPaused!;
      }
    });
  }

  Future<void> _openTemplatesManager() async {
    await showDialog<void>(
      context: context,
      builder: (_) => MonitoringTemplatesDialog(
        controller: widget.controller,
        initialTemplateId: _monitoringTemplateId,
      ),
    );
    if (!mounted) return;
    setState(() {
      if (_monitoringTemplateId != null &&
          widget.controller.templateById(_monitoringTemplateId) == null) {
        _monitoringTemplateId = null;
      }
    });
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(_buildDraft());
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Text(isEdit ? 'Editar servidor' : 'Añadir servidor Linux'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isEdit) ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _uriQuickCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Pegar URI rápida (opcional)',
                            hintText: 'sftp://root@192.168.1.50/var/www',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onSubmitted: (_) => _parseQuickUri(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _parseQuickUri,
                        icon: const Icon(Icons.auto_fix_high, size: 18),
                        label: const Text('Rellenar'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nombre del servidor *',
                          hintText: 'Ej. Web Producción, Correo, VPN...',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Introduce un nombre'
                            : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _groupCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Grupo',
                          hintText: 'Web, VPN, Correo...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _hostCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Host o IP *',
                          hintText: '203.0.113.10 o mi-servidor.example.com',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Introduce IP o dominio'
                            : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 100,
                      child: TextFormField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Puerto',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Usuario SSH *',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Requerido'
                            : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<AuthMethod>(
                  initialValue: _authMethod,
                  decoration: const InputDecoration(
                    labelText: 'Método de autenticación SSH',
                    border: OutlineInputBorder(),
                  ),
                  items: AuthMethod.values
                      .map(
                        (m) => DropdownMenuItem(
                          value: m,
                          child: Text(m.label),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _authMethod = v);
                  },
                ),
                const SizedBox(height: 12),
                if (_authMethod == AuthMethod.privateKey) ...[
                  TextFormField(
                    controller: _keyPathCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Ruta de la clave privada',
                      hintText: '/home/usuario/.ssh/id_ed25519',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Indica la ruta de la clave privada'
                        : null,
                  ),
                  if (_discoveredKeys.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: _discoveredKeys
                          .map(
                            (k) => ActionChip(
                              label: Text(k.split('/').last),
                              avatar: const Icon(Icons.key, size: 14),
                              onPressed: () =>
                                  setState(() => _keyPathCtrl.text = k),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _passphraseCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Passphrase de la clave (si tiene)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (_authMethod == AuthMethod.password) ...[
                  TextFormField(
                    controller: _passwordCtrl,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Contraseña SSH',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility
                              : Icons.visibility_off,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                      ),
                    ),
                    validator: (v) => (v == null || v.isEmpty)
                        ? 'Introduce la contraseña'
                        : null,
                  ),
                ],
                if (_authMethod == AuthMethod.sshAgent)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      widget.controller.isMonitorMode
                          ? 'Usará la clave SSH del servidor cucusys-server (/var/lib/cucusys-server/.ssh/).'
                          : 'Utilizará tu ssh-agent local y la configuración de ~/.ssh/config.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                if (widget.controller.isMonitorMode &&
                    widget.controller.canAdminister &&
                    _remoteServerPubKey.isNotEmpty &&
                    _authMethod != AuthMethod.password) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: scheme.primary.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Acceso SSH desde cucusys-server',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Si este host ya es accesible por SSH desde tu PC, autoriza aquí en 1 clic la clave pública del servidor 24/7:',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: _authorizingKey
                                  ? null
                                  : _authorizeServerKeyOnThisHost,
                              icon: _authorizingKey
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.auto_fix_high, size: 15),
                              label: Text(
                                _authorizingKey
                                    ? 'Autorizando…'
                                    : 'Autorizar clave desde mi PC',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(
                                    text: _remoteServerAuthCmd.isNotEmpty
                                        ? _remoteServerAuthCmd
                                        : _remoteServerPubKey,
                                  ),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Comando de autorización SSH copiado.',
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy, size: 15),
                              label: const Text('Copiar comando SSH'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Usar sudo para acciones administrativas'),
                  subtitle: const Text(
                    'Actívalo si el usuario SSH no es root (reiniciar servicios, ver logs, etc.)',
                  ),
                  value: _useSudo,
                  onChanged: (v) => setState(() => _useSudo = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Pausar monitorización de este servidor'),
                  subtitle: const Text(
                    'Detiene comprobaciones automáticas, healthchecks y alertas mientras esté activo',
                  ),
                  value: _monitoringPaused,
                  onChanged: (v) => setState(() => _monitoringPaused = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Auto-actualizar al alcanzar el umbral de aviso',
                  ),
                  subtitle: const Text(
                    'Actualiza paquetes automáticamente solo si supera el umbral de Ajustes y está dentro del tramo horario (no reinicia solo)',
                  ),
                  value: _autoUpdateOnThreshold,
                  onChanged: (v) => setState(() => _autoUpdateOnThreshold = v),
                ),
                if (_autoUpdateOnThreshold) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: _autoUpdateWindowStartHour,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Desde (hora)',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (int h = 0; h < 24; h++)
                              DropdownMenuItem(
                                value: h,
                                child: Text(
                                  '${h.toString().padLeft(2, '0')}:00',
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _autoUpdateWindowStartHour = v);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: _autoUpdateWindowEndHour,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Hasta (hora)',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (int h = 0; h < 24; h++)
                              DropdownMenuItem(
                                value: h,
                                child: Text(
                                  '${h.toString().padLeft(2, '0')}:00',
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _autoUpdateWindowEndHour = v);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Tramo activo: ${_autoUpdateWindowStartHour.toString().padLeft(2, '0')}:00–${_autoUpdateWindowEndHour.toString().padLeft(2, '0')}:00 '
                    '(admite ventanas nocturnas como 23:00–04:00 · máx. 1 vez cada 18h).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _remotePathCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Ruta SFTP inicial',
                          hintText: '/var/www, /var/vmail, /opt/...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _tagsCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Etiquetas (separadas por comas)',
                          hintText: 'nginx, php, produccion',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _pinnedServicesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Servicios fijados (separados por comas)',
                    hintText: 'nginx, apache2, emby-server, zoneminder, wg-quick@wg0',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: widget.controller
                                    .templateById(_monitoringTemplateId) !=
                                null
                            ? _monitoringTemplateId
                            : '',
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Plantilla de monitorización',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Sin plantilla (valores globales)'),
                          ),
                          for (final tpl in widget.controller.templates)
                            DropdownMenuItem(
                              value: tpl.id,
                              child: Text(tpl.name),
                            ),
                        ],
                        onChanged: (v) {
                          setState(() {
                            _monitoringTemplateId =
                                (v == null || v.isEmpty) ? null : v;
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _openTemplatesManager,
                      icon: const Icon(Icons.layers_outlined, size: 16),
                      label: const Text('Plantillas'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _openMonitoringConfig,
                  icon: const Icon(Icons.tune, size: 17),
                  label: Text(
                    (_monitoringConfig != null && !_monitoringConfig!.isEmpty)
                        ? 'Reglas de monitorización personalizadas (procesos / FS / CPU / SWAP)'
                        : 'Configurar procesos, FS/conjuntos y umbrales CPU/SWAP…',
                  ),
                ),
                if (_sshHostKeyFingerprint != null &&
                    _sshHostKeyFingerprint!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.08),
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
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Huella SSH verificada (TOFU · ${_sshHostKeyType ?? 'host key'})',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                _sshHostKeyFingerprint!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _sshHostKeyFingerprint = null;
                              _sshHostKeyType = null;
                              _sshHostKeySeenAt = null;
                            });
                          },
                          child: const Text(
                            'Restablecer',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Notas del administrador',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_testMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (_testOk == true
                              ? const Color(0xFF10B981)
                              : scheme.error)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _testMessage!,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _testOk == true
                            ? const Color(0xFF10B981)
                            : scheme.error,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton.icon(
          onPressed: _testing ? null : _testConnection,
          icon: _testing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.network_check, size: 18),
          label: const Text('Probar SSH'),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save_outlined, size: 18),
              label: Text(isEdit ? 'Guardar cambios' : 'Añadir servidor'),
            ),
          ],
        ),
      ],
    );
  }
}
