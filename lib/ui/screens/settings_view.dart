import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../models/app_mode_models.dart';
import '../../models/monitoring_models.dart';
import '../../state/cucusys_controller.dart';
import '../dialogs/about_cucusys_dialog.dart';
import '../dialogs/help_center_dialog.dart';
import '../dialogs/monitoring_templates_dialog.dart';
import '../dialogs/notification_channels_dialog.dart';
import '../widgets/noc_chrome.dart';
import 'mode_selector_screen.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.controller,
    this.onBack,
    this.initialTabIndex = 0,
  });

  final CucuSysController controller;
  final VoidCallback? onBack;
  final int initialTabIndex;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  static const List<int> _autoRefreshPresets = [
    0,
    15,
    30,
    60,
    120,
    300,
    600,
    900,
    1800,
    3600,
  ];
  static const int _customRefreshSentinel = -1;

  final _masterPassCtrl = TextEditingController();
  final _importJsonCtrl = TextEditingController();
  late final TextEditingController _customRefreshCtrl;
  late bool _customRefreshMode;
  late String _customRefreshUnit; // 'minutes' | 'seconds'
  late final TextEditingController _updatesThresholdCtrl;
  late final TextEditingController _updatesMaxDaysCtrl;
  late final TextEditingController _rebootUptimeDaysCtrl;
  late final TextEditingController _cpuWarnCtrl;
  late final TextEditingController _cpuCritCtrl;
  late final TextEditingController _cpuWindowCtrl;
  late final TextEditingController _swapWarnCtrl;
  late final TextEditingController _swapCritCtrl;
  late final TextEditingController _swapMinMbCtrl;
  late final TextEditingController _diskWarnCtrl;
  late final TextEditingController _diskCritCtrl;
  late final TextEditingController _inodeWarnCtrl;
  late final TextEditingController _inodeCritCtrl;
  late final TextEditingController _antiFlappingCtrl;
  bool _savingMaster = false;
  bool _authorizingRemoteKey = false;
  String? _remoteSshAuthorizeReport;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings;
    _customRefreshMode = !_autoRefreshPresets.contains(s.autoRefreshSeconds);
    if (s.autoRefreshSeconds >= 60 && s.autoRefreshSeconds % 60 == 0) {
      _customRefreshUnit = 'minutes';
      _customRefreshCtrl =
          TextEditingController(text: '${s.autoRefreshSeconds ~/ 60}');
    } else if (s.autoRefreshSeconds > 0) {
      _customRefreshUnit = 'seconds';
      _customRefreshCtrl =
          TextEditingController(text: '${s.autoRefreshSeconds}');
    } else {
      _customRefreshUnit = 'minutes';
      _customRefreshCtrl = TextEditingController(text: '5');
    }
    _updatesThresholdCtrl =
        TextEditingController(text: '${s.updatesWarningThreshold}');
    _updatesMaxDaysCtrl =
        TextEditingController(text: '${s.updatesMaxDaysWithoutUpdate}');
    _rebootUptimeDaysCtrl =
        TextEditingController(text: '${s.rebootWarningUptimeDays}');
    _cpuWarnCtrl = TextEditingController(
      text: s.defaultCpuWarningPercent.toStringAsFixed(0),
    );
    _cpuCritCtrl = TextEditingController(
      text: s.defaultCpuCriticalPercent.toStringAsFixed(0),
    );
    _cpuWindowCtrl =
        TextEditingController(text: '${s.defaultCpuWindowMinutes}');
    _swapWarnCtrl = TextEditingController(
      text: s.defaultSwapWarningPercent.toStringAsFixed(0),
    );
    _swapCritCtrl = TextEditingController(
      text: s.defaultSwapCriticalPercent.toStringAsFixed(0),
    );
    _swapMinMbCtrl =
        TextEditingController(text: '${s.defaultSwapMinAbsoluteMb}');
    _diskWarnCtrl = TextEditingController(
      text: s.defaultDiskWarningPercent.toStringAsFixed(0),
    );
    _diskCritCtrl = TextEditingController(
      text: s.defaultDiskCriticalPercent.toStringAsFixed(0),
    );
    _inodeWarnCtrl = TextEditingController(
      text: s.defaultInodeWarningPercent.toStringAsFixed(0),
    );
    _inodeCritCtrl = TextEditingController(
      text: s.defaultInodeCriticalPercent.toStringAsFixed(0),
    );
    _antiFlappingCtrl =
        TextEditingController(text: '${s.defaultAntiFlappingCycles}');
  }

  Future<void> _authorizeServerKeyOnAllServers() async {
    if (_authorizingRemoteKey) return;
    setState(() {
      _authorizingRemoteKey = true;
      _remoteSshAuthorizeReport = null;
    });
    try {
      final res =
          await widget.controller.authorizeRemoteServerKeyFromLocalPc();
      if (!mounted) return;
      final buf = StringBuffer(
        'Clave de cucusys-server autorizada en ${res.ok} servidor(es).',
      );
      if (res.skipped > 0) {
        buf.write(' (${res.skipped} pausado(s) omitidos).');
      }
      if (res.errors.isNotEmpty) {
        buf.write('\nCon aviso (${res.errors.length}): ${res.errors.join(' · ')}');
      }
      setState(() {
        _authorizingRemoteKey = false;
        _remoteSshAuthorizeReport = buf.toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.errors.isEmpty
                ? 'Clave pública de cucusys-server autorizada en ${res.ok} servidor(es). Refrescando…'
                : 'Autorizada en ${res.ok} servidor(es); ${res.errors.length} requieren revisión.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _authorizingRemoteKey = false;
        _remoteSshAuthorizeReport =
            'Error: ${e.toString().replaceFirst('Exception: ', '')}';
      });
    }
  }

  Widget _buildRemoteSshKeyCard(BuildContext context) {
    final sshInfo = widget.controller.remoteSshInfo;
    final loadingSsh = widget.controller.remoteSshInfoLoading;
    final pubKey = ((sshInfo?['publicKey'] as String?) ?? '').trim();
    final keyPath = ((sshInfo?['keyPath'] as String?) ?? '').trim();
    final authCmd =
        ((sshInfo?['authorizeCommand'] as String?) ?? '').trim();
    final hasServers = widget.controller.servers.isNotEmpty;

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _SettingsSectionHeader(
                  icon: Icons.key_outlined,
                  color: NocPalette.green,
                  title: 'Clave pública SSH de cucusys-server',
                  subtitle: keyPath.isNotEmpty
                      ? 'Llave propia del daemon ($keyPath). Autorízala en tus servidores para monitorizar sin contraseñas.'
                      : 'cucusys-server genera su propia llave Ed25519 para conectarse por SSH a tu flota 24/7.',
                ),
              ),
              IconButton(
                tooltip: 'Actualizar clave SSH del servidor',
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: loadingSsh
                    ? null
                    : widget.controller.fetchRemoteServerSshInfo,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (loadingSsh && pubKey.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(minHeight: 2),
            )
          else if (pubKey.isEmpty)
            Text(
              'No se pudo obtener la clave pública (actualiza cucusys-server si es una versión anterior).',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: NocPalette.green.withValues(alpha: 0.35),
                ),
              ),
              child: SelectableText(
                pubKey,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (hasServers)
                  FilledButton.icon(
                    onPressed: _authorizingRemoteKey
                        ? null
                        : _authorizeServerKeyOnAllServers,
                    icon: _authorizingRemoteKey
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_fix_high, size: 16),
                    label: Text(
                      _authorizingRemoteKey
                          ? 'Autorizando desde este PC…'
                          : 'Autorizar en mis servidores desde este PC',
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: pubKey));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Clave pública SSH copiada al portapapeles.'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copiar clave pública'),
                ),
                if (authCmd.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: authCmd));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Comando de autorización copiado (pégalo en el servidor destino).',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.terminal, size: 16),
                    label: const Text('Copiar comando'),
                  ),
              ],
            ),
            if (_remoteSshAuthorizeReport != null) ...[
              const SizedBox(height: 8),
              Text(
                _remoteSshAuthorizeReport!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ],
      ),
    );
  }

  @override
  void dispose() {
    _masterPassCtrl.dispose();
    _importJsonCtrl.dispose();
    _customRefreshCtrl.dispose();
    _updatesThresholdCtrl.dispose();
    _updatesMaxDaysCtrl.dispose();
    _rebootUptimeDaysCtrl.dispose();
    _cpuWarnCtrl.dispose();
    _cpuCritCtrl.dispose();
    _cpuWindowCtrl.dispose();
    _swapWarnCtrl.dispose();
    _swapCritCtrl.dispose();
    _swapMinMbCtrl.dispose();
    _diskWarnCtrl.dispose();
    _diskCritCtrl.dispose();
    _inodeWarnCtrl.dispose();
    _inodeCritCtrl.dispose();
    _antiFlappingCtrl.dispose();
    super.dispose();
  }

  Future<void> _applyCustomRefresh() async {
    final parsed = int.tryParse(_customRefreshCtrl.text.trim());
    if (parsed == null || parsed <= 0) return;
    final seconds = _customRefreshUnit == 'minutes'
        ? (parsed * 60).clamp(60, 86400)
        : parsed.clamp(5, 86400);
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(autoRefreshSeconds: seconds),
    );
  }

  Future<void> _applyMasterPassword({required bool remove}) async {
    setState(() => _savingMaster = true);
    try {
      await widget.controller
          .setMasterPassword(remove ? null : _masterPassCtrl.text.trim());
      _masterPassCtrl.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            remove
                ? 'Contraseña maestra eliminada (la bóveda sigue cifrada localmente).'
                : 'Contraseña maestra actualizada y bóveda re-cifrada.',
          ),
        ),
      );
      setState(() {});
    } finally {
      if (mounted) setState(() => _savingMaster = false);
    }
  }

  bool _importingJsonFile = false;

  Future<void> _exportJsonToFile() async {
    final jsonText = widget.controller.exportProfilesJson();
    final chosenPath = await widget.controller.saveJsonFile(
      suggestedName: 'cucusys_servers_export.json',
    );
    if (chosenPath == null) return;
    final finalPath = chosenPath.toLowerCase().endsWith('.json')
        ? chosenPath
        : '$chosenPath.json';
    final outFile = File(finalPath);
    await outFile.writeAsString(jsonText);
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Exportado sin secretos a ${outFile.path} (y copiado al portapapeles).',
        ),
      ),
    );
  }

  Future<void> _importFromJsonFile() async {
    if (_importingJsonFile) return;
    final chosenPath = await widget.controller.pickJsonFile();
    if (chosenPath == null) return;
    setState(() => _importingJsonFile = true);
    try {
      final raw = await File(chosenPath).readAsString();
      if (raw.trim().isEmpty) {
        throw const FormatException('El archivo seleccionado está vacío.');
      }
      final count = await widget.controller.importProfilesJson(raw);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Se importaron $count servidor(es) desde ${p.basename(chosenPath)}.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al importar archivo JSON: $e')),
      );
    } finally {
      if (mounted) setState(() => _importingJsonFile = false);
    }
  }

  Future<void> _importFromJsonText() async {
    final raw = _importJsonCtrl.text.trim();
    if (raw.isEmpty) return;
    try {
      final count = await widget.controller.importProfilesJson(raw);
      _importJsonCtrl.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Se importaron $count servidor(es).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al importar JSON: $e')),
      );
    }
  }

  Future<void> _importSshConfig() async {
    try {
      final count = await widget.controller.importFromLocalSshConfig();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Se importaron $count servidor(es) desde ~/.ssh/config.'
                : 'No se encontraron hosts nuevos en ~/.ssh/config.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al importar ~/.ssh/config: $e')),
      );
    }
  }

  Widget _tabPage(List<Widget> children) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }

  Widget _buildGeneralTab(BuildContext context) {
    final settings = widget.controller.settings;

    return _tabPage([
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SettingsSectionHeader(
              icon: Icons.palette_outlined,
              color: NocPalette.cyan,
              title: 'Apariencia y terminal',
              subtitle:
                  'Tema visual de la consola y emulador de terminal SSH del sistema.',
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tema oscuro'),
              value: settings.darkMode,
              onChanged: (v) async {
                await widget.controller
                    .updateSettings(settings.copyWith(darkMode: v));
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: settings.preferredTerminal,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Terminal SSH del sistema',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: 'auto',
                  child: Text('Detectar automáticamente'),
                ),
                DropdownMenuItem(
                  value: 'gnome-terminal',
                  child: Text('GNOME Terminal'),
                ),
                DropdownMenuItem(
                  value: 'kgx',
                  child: Text('GNOME Console (kgx)'),
                ),
                DropdownMenuItem(
                  value: 'konsole',
                  child: Text('Konsole'),
                ),
                DropdownMenuItem(
                  value: 'xfce4-terminal',
                  child: Text('XFCE Terminal'),
                ),
                DropdownMenuItem(
                  value: 'alacritty',
                  child: Text('Alacritty'),
                ),
                DropdownMenuItem(
                  value: 'kitty',
                  child: Text('Kitty'),
                ),
              ],
              onChanged: (v) async {
                if (v == null) return;
                await widget.controller.updateSettings(
                  settings.copyWith(preferredTerminal: v),
                );
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SettingsSectionHeader(
              icon: Icons.autorenew,
              color: NocPalette.green,
              title: 'Auto-refresco de métricas',
              subtitle:
                  'Frecuencia con la que CucuSys actualiza el estado de tus servidores en modo Live.',
            ),
            const SizedBox(height: 12),
            InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Auto-refresco de métricas',
                border: OutlineInputBorder(),
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<int>(
                  value: _customRefreshMode
                      ? _customRefreshSentinel
                      : (_autoRefreshPresets
                              .contains(settings.autoRefreshSeconds)
                          ? settings.autoRefreshSeconds
                          : _customRefreshSentinel),
                  isDense: true,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(
                      value: 0,
                      child: Text('Manual (desactivado)'),
                    ),
                    DropdownMenuItem(
                      value: 15,
                      child: Text('Cada 15 segundos'),
                    ),
                    DropdownMenuItem(
                      value: 30,
                      child: Text('Cada 30 segundos'),
                    ),
                    DropdownMenuItem(
                      value: 60,
                      child: Text('Cada 1 minuto'),
                    ),
                    DropdownMenuItem(
                      value: 120,
                      child: Text('Cada 2 minutos'),
                    ),
                    DropdownMenuItem(
                      value: 300,
                      child: Text('Cada 5 minutos'),
                    ),
                    DropdownMenuItem(
                      value: 600,
                      child: Text('Cada 10 minutos'),
                    ),
                    DropdownMenuItem(
                      value: 900,
                      child: Text('Cada 15 minutos'),
                    ),
                    DropdownMenuItem(
                      value: 1800,
                      child: Text('Cada 30 minutos'),
                    ),
                    DropdownMenuItem(
                      value: 3600,
                      child: Text('Cada 1 hora'),
                    ),
                    DropdownMenuItem(
                      value: _customRefreshSentinel,
                      child: Text('Personalizado…'),
                    ),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    if (v == _customRefreshSentinel) {
                      final curSec =
                          widget.controller.settings.autoRefreshSeconds;
                      setState(() {
                        _customRefreshMode = true;
                        if (curSec >= 60 && curSec % 60 == 0) {
                          _customRefreshUnit = 'minutes';
                          _customRefreshCtrl.text = '${curSec ~/ 60}';
                        } else if (curSec > 0) {
                          _customRefreshUnit = 'seconds';
                          _customRefreshCtrl.text = '$curSec';
                        } else {
                          _customRefreshUnit = 'minutes';
                          _customRefreshCtrl.text = '5';
                        }
                      });
                      await _applyCustomRefresh();
                      return;
                    }
                    setState(() => _customRefreshMode = false);
                    await widget.controller.updateSettings(
                      settings.copyWith(autoRefreshSeconds: v),
                    );
                    if (mounted) setState(() {});
                  },
                ),
              ),
            ),
            if (_customRefreshMode) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _customRefreshCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: 'Intervalo personalizado',
                        helperText: _customRefreshUnit == 'minutes'
                            ? 'Entre 1 y 1440 minutos'
                            : 'Entre 5 y 86400 segundos',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => _applyCustomRefresh(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Unidad',
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _customRefreshUnit,
                          isDense: true,
                          isExpanded: true,
                          items: const [
                            DropdownMenuItem(
                              value: 'minutes',
                              child: Text('Minutos'),
                            ),
                            DropdownMenuItem(
                              value: 'seconds',
                              child: Text('Segundos'),
                            ),
                          ],
                          onChanged: (u) async {
                            if (u == null) return;
                            setState(() => _customRefreshUnit = u);
                            await _applyCustomRefresh();
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 14),
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SettingsSectionHeader(
              icon: Icons.desktop_windows_outlined,
              color: NocPalette.blue,
              title: 'Bandeja del sistema e inicio',
              subtitle:
                  'Comportamiento al cerrar la ventana, autostart y estado inicial de ventana.',
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Al cerrar (X), pasar a segundo plano en la bandeja',
              ),
              subtitle: const Text(
                'Mantiene CucuSys vigilando con icono y contador de avisos en la barra del sistema',
              ),
              value: settings.closeToTray,
              onChanged: (v) async {
                await widget.controller
                    .updateSettings(settings.copyWith(closeToTray: v));
                if (mounted) setState(() {});
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Iniciar automáticamente con el sistema'),
              subtitle: const Text(
                'Gestiona ~/.config/autostart/cucusys.desktop',
              ),
              value: settings.startWithSystem,
              onChanged: (v) async {
                await widget.controller
                    .updateSettings(settings.copyWith(startWithSystem: v));
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: settings.startupWindowMode,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Modo de ventana al iniciar',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: 'remember',
                  child: Text('Recordar último tamaño y estado'),
                ),
                DropdownMenuItem(
                  value: 'normal',
                  child: Text('Ventana normal'),
                ),
                DropdownMenuItem(
                  value: 'maximized',
                  child: Text('Maximizada'),
                ),
                DropdownMenuItem(
                  value: 'minimized',
                  child: Text('Minimizada en la bandeja del sistema'),
                ),
              ],
              onChanged: (v) async {
                if (v == null) return;
                await widget.controller.updateSettings(
                  settings.copyWith(startupWindowMode: v),
                );
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
    ]);
  }

  Future<void> _addOrEditRemoteProfile([RemoteServerProfile? existing]) async {
    final saved = await showDialog<RemoteServerProfile>(
      context: context,
      builder: (_) => RemoteProfileEditorDialog(
        controller: widget.controller,
        existing: existing,
      ),
    );
    if (saved == null) return;
    await widget.controller.saveRemoteServerProfile(saved);
    if (mounted) setState(() {});
  }

  Future<void> _createRemoteTokenDialog() async {
    final nameCtrl = TextEditingController();
    var selectedRole = RemoteServerRole.monitor;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.vpn_key_outlined, size: 20, color: NocPalette.cyan),
              SizedBox(width: 8),
              Text('Crear token en cucusys-server'),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nombre descriptivo',
                    hintText: 'Ej. Pantalla NOC sala, Portátil guardia…',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<RemoteServerRole>(
                  segments: const [
                    ButtonSegment(
                      value: RemoteServerRole.monitor,
                      icon: Icon(Icons.visibility_outlined, size: 16),
                      label: Text('Monitor (solo lectura)'),
                    ),
                    ButtonSegment(
                      value: RemoteServerRole.admin,
                      icon: Icon(Icons.admin_panel_settings_outlined, size: 16),
                      label: Text('Admin (control total)'),
                    ),
                  ],
                  selected: {selectedRole},
                  onSelectionChanged: (s) =>
                      setLocal(() => selectedRole = s.first),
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
              child: const Text('Generar token'),
            ),
          ],
        ),
      ),
    );
    final name = nameCtrl.text.trim();
    nameCtrl.dispose();
    if (confirmed != true || !mounted) return;

    try {
      final (tok, plaintext) = await widget.controller.createRemoteToken(
        name: name.isEmpty ? selectedRole.label : name,
        role: selectedRole,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.check_circle_outline, color: NocPalette.green),
              SizedBox(width: 8),
              Text('Token generado (guárdalo ahora)'),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Por seguridad este token solo se muestra una vez. '
                  'Rol: ${tok.role.label} · Nombre: ${tok.name}',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A101C),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: NocPalette.cyan.withValues(alpha: 0.45),
                    ),
                  ),
                  child: SelectableText(
                    plaintext,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      color: NocPalette.cyan,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: plaintext));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Token copiado al portapapeles')),
                );
              },
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('Copiar token'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error creando token: $e')),
      );
    }
  }

  Future<void> _openConfigureDomainDialog(
    Map<String, dynamic>? current,
  ) async {
    final domainCtrl = TextEditingController(
      text: (current?['domain'] as String?) ?? '',
    );
    final emailCtrl = TextEditingController();
    var enableSsl = true;
    var busy = false;
    Map<String, dynamic>? lastResult;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.language, size: 20, color: NocPalette.cyan),
              SizedBox(width: 8),
              Text('Configurar dominio y certificado HTTPS'),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Indica el dominio o subdominio que apunta a este servidor (registro DNS A/AAAA). '
                    'CucuSys configurará Nginx como proxy inverso (Web + WebSocket) e instalará el certificado Let\'s Encrypt.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: domainCtrl,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Dominio o subdominio',
                      hintText: 'cucusys.ejemplo.es',
                      prefixIcon: Icon(Icons.dns_outlined, size: 18),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: emailCtrl,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Correo para Let\'s Encrypt (opcional)',
                      hintText: 'admin@ejemplo.es',
                      prefixIcon: Icon(Icons.mail_outline, size: 18),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Instalar certificado HTTPS automático (Let\'s Encrypt)',
                    ),
                    value: enableSsl,
                    onChanged: busy
                        ? null
                        : (v) => setLocal(() => enableSsl = v),
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: NocPalette.red.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: NocPalette.red.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        errorMsg!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFFCA5A5),
                        ),
                      ),
                    ),
                  ],
                  if (lastResult != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (lastResult!['httpsEnabled'] == true
                                ? NocPalette.green
                                : NocPalette.amber)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: (lastResult!['httpsEnabled'] == true
                                  ? NocPalette.green
                                  : NocPalette.amber)
                              .withValues(alpha: 0.45),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  lastResult!['httpsEnabled'] == true
                                      ? 'HTTPS activo: ${lastResult!['url']}'
                                      : 'Nginx listo: ${lastResult!['url']}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                              if (lastResult!['url'] != null)
                                IconButton(
                                  tooltip: 'Copiar URL',
                                  icon: const Icon(Icons.copy, size: 16),
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(
                                        text: lastResult!['url'] as String,
                                      ),
                                    );
                                  },
                                ),
                            ],
                          ),
                          if ((lastResult!['output'] as String? ?? '')
                              .isNotEmpty) ...[
                            const SizedBox(height: 6),
                            SelectableText(
                              lastResult!['output'] as String,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cerrar'),
            ),
            FilledButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      final dom = domainCtrl.text.trim();
                      if (dom.isEmpty) {
                        setLocal(
                          () => errorMsg = 'Introduce un dominio o subdominio.',
                        );
                        return;
                      }
                      setLocal(() {
                        busy = true;
                        errorMsg = null;
                        lastResult = null;
                      });
                      try {
                        final res = await widget.controller
                            .configureRemoteWebDomain(
                          domain: dom,
                          email: emailCtrl.text.trim(),
                          enableSsl: enableSsl,
                        );
                        setLocal(() {
                          busy = false;
                          lastResult = res;
                          if (res['error'] != null) {
                            errorMsg = res['error'] as String;
                          }
                        });
                      } catch (e) {
                        setLocal(() {
                          busy = false;
                          errorMsg = e.toString();
                        });
                      }
                    },
              icon: busy
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.lock_outline, size: 17),
              label: Text(
                busy ? 'Configurando…' : 'Configurar dominio y SSL',
              ),
            ),
          ],
        ),
      ),
    );
    domainCtrl.dispose();
    emailCtrl.dispose();
    if (mounted) setState(() {});
  }

  Future<void> _openIpFilterDialog(Map<String, dynamic>? current) async {
    final ipCfg =
        (current?['ipAccessControl'] as Map<String, dynamic>?) ?? const {};
    final allowedList = (ipCfg['allowedCidrs'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final proxiesList = (ipCfg['trustedProxies'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final clientIp = (current?['clientIp'] as String?) ?? '';

    final allowCtrl = TextEditingController(text: allowedList.join(','));
    final proxiesCtrl = TextEditingController(
      text: proxiesList.isEmpty ? '127.0.0.1,::1' : proxiesList.join(','),
    );
    var busy = false;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.shield_outlined, size: 20, color: NocPalette.green),
              SizedBox(width: 8),
              Text('Filtro de acceso por IP / subred CIDR'),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Limita el acceso a CucuSys Web (/) y la API (/api/v1/*) únicamente a las IPs o subredes indicadas. Déjalo vacío para permitir cualquier IP (con token obligatorio).',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: allowCtrl,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'IPs / CIDR permitidas (CUCUSYS_ALLOW_IPS)',
                    hintText: '127.0.0.1,192.168.1.0/24,203.0.113.10',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (clientIp.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.add_location_alt_outlined, size: 15),
                        label: Text('Añadir mi IP actual ($clientIp)'),
                        onPressed: busy
                            ? null
                            : () {
                                final cur = allowCtrl.text.trim();
                                if (!cur.contains(clientIp)) {
                                  allowCtrl.text = cur.isEmpty
                                      ? '127.0.0.1,$clientIp'
                                      : '$cur,$clientIp';
                                }
                              },
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: proxiesCtrl,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'Proxies inversos de confianza (CUCUSYS_TRUSTED_PROXIES)',
                    hintText: '127.0.0.1,::1',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFFCA5A5),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      setLocal(() {
                        busy = true;
                        errorMsg = null;
                      });
                      try {
                        final res =
                            await widget.controller.updateRemoteIpFilter(
                          allowIps: allowCtrl.text.trim(),
                          trustedProxies: proxiesCtrl.text.trim(),
                        );
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        if (mounted) {
                          final warn = res['warning'] as String?;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                warn ?? 'Filtro de IP actualizado y guardado.',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        setLocal(() {
                          busy = false;
                          errorMsg = e.toString();
                        });
                      }
                    },
              child: Text(busy ? 'Guardando…' : 'Guardar filtro IP'),
            ),
          ],
        ),
      ),
    );
    allowCtrl.dispose();
    proxiesCtrl.dispose();
    if (mounted) setState(() {});
  }

  Widget _buildRemoteWebAccessCard(
    BuildContext context,
    Map<String, dynamic>? webAccess,
  ) {
    final domain = webAccess?['domain'] as String?;
    final httpsEnabled = webAccess?['httpsEnabled'] == true;
    final url = webAccess?['url'] as String?;
    final clientIp = webAccess?['clientIp'] as String?;
    final ipCfg =
        (webAccess?['ipAccessControl'] as Map<String, dynamic>?) ?? const {};
    final allowListEnabled = ipCfg['allowListEnabled'] == true;
    final allowedCidrs = (ipCfg['allowedCidrs'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();

    return NocGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _SettingsSectionHeader(
                  icon: Icons.language,
                  color: NocPalette.cyan,
                  title: 'Acceso Web, Dominio HTTPS y Filtro por IP',
                  subtitle: url != null
                      ? 'Dominio configurado: $url (${httpsEnabled ? 'HTTPS activo' : 'Solo HTTP'})'
                      : 'Configura un dominio o subdominio con Nginx + Let\'s Encrypt y restringe el acceso por IP.',
                ),
              ),
              IconButton(
                tooltip: 'Actualizar estado',
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: widget.controller.remoteWebAccessLoading
                    ? null
                    : widget.controller.fetchRemoteWebAccess,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  httpsEnabled ? Icons.lock : Icons.public,
                  size: 14,
                  color: httpsEnabled ? NocPalette.green : NocPalette.amber,
                ),
                label: Text(
                  domain != null
                      ? (httpsEnabled ? 'HTTPS: $domain' : 'HTTP: $domain')
                      : 'Sin dominio asignado',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
              Chip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  Icons.shield_outlined,
                  size: 14,
                  color: allowListEnabled ? NocPalette.green : Colors.white54,
                ),
                label: Text(
                  allowListEnabled
                      ? 'Filtro IP: ${allowedCidrs.join(', ')}'
                      : 'Filtro IP: abierto (solo token)',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
              if (clientIp != null && clientIp.isNotEmpty)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    'Tu IP: $clientIp',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _openConfigureDomainDialog(webAccess),
                icon: const Icon(Icons.lock_outline, size: 17),
                label: Text(
                  domain != null
                      ? 'Cambiar dominio / renovar SSL'
                      : 'Configurar dominio y SSL',
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _openIpFilterDialog(webAccess),
                icon: const Icon(Icons.shield_outlined, size: 17),
                label: const Text('Configurar filtro por IP'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildModeTab(BuildContext context) {
    final modeCfg = widget.controller.modeConfig;
    final activeRemote = widget.controller.activeRemoteProfile;
    final profiles = widget.controller.remoteServerProfiles;
    final isMonitor = widget.controller.isMonitorMode;
    final connState = widget.controller.remoteConnectionState;
    final canManageTokens = isMonitor && widget.controller.canAdminister;
    final remoteTokens = widget.controller.remoteTokens;
    final webAccess = widget.controller.remoteWebAccess;

    return _tabPage([
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _SettingsSectionHeader(
                    icon: isMonitor
                        ? Icons.monitor_heart_outlined
                        : Icons.computer_outlined,
                    color: isMonitor ? NocPalette.cyan : NocPalette.green,
                    title: 'Modo de operación actual: ${modeCfg.mode.label}',
                    subtitle: isMonitor
                        ? (activeRemote != null
                            ? 'Perfil "${activeRemote.name}" (${activeRemote.serverUrl}) · ${connState.label} · ${widget.controller.remoteRole.label}'
                            : 'Modo Monitor activo sin perfil seleccionado.')
                        : 'CucuSys opera directamente desde este equipo con su bóveda y conexiones SSH locales.',
                  ),
                ),
                const SizedBox(width: 12),
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    Icons.circle,
                    size: 9,
                    color: !isMonitor
                        ? NocPalette.green
                        : (connState == RemoteConnectionState.connected
                            ? NocPalette.green
                            : (connState == RemoteConnectionState.error
                                ? NocPalette.red
                                : NocPalette.amber)),
                  ),
                  label: Text(
                    isMonitor ? connState.label : modeCfg.mode.shortLabel,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: widget.controller.openModeSelector,
                  icon: const Icon(Icons.swap_horiz, size: 17),
                  label: const Text('Abrir selector de modo'),
                ),
                if (isMonitor)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await widget.controller.connectToActiveRemoteServer();
                      if (mounted) setState(() {});
                    },
                    icon: const Icon(Icons.sync, size: 17),
                    label: const Text('Reconectar / Sincronizar'),
                  ),
                if (isMonitor)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await widget.controller.activateLocalMode();
                      if (mounted) setState(() {});
                    },
                    icon: const Icon(Icons.computer_outlined, size: 17),
                    label: const Text('Cambiar a Modo Local'),
                  ),
                OutlinedButton.icon(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => const ServerModeGuideDialog(),
                    );
                  },
                  icon: const Icon(Icons.dns_outlined, size: 17),
                  label: const Text('Guía de Modo Servidor'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Recordar elección de modo al iniciar'),
              subtitle: const Text(
                'Si la desactivas, CucuSys mostrará el selector de modo al abrir la aplicación.',
              ),
              value: modeCfg.rememberChoice,
              onChanged: (v) async {
                await widget.controller.setRememberModeChoice(v);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: _SettingsSectionHeader(
                    icon: Icons.hub_outlined,
                    color: NocPalette.cyan,
                    title: 'Perfiles de CucuSys Servidor (Modo Monitor)',
                    subtitle:
                        'Alterna rápidamente entre distintas instancias de cucusys-server. Los tokens se guardan cifrados en la bóveda.',
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.tonalIcon(
                  onPressed: () => _addOrEditRemoteProfile(),
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Nuevo perfil'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (profiles.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'Todavía no has guardado ningún perfil de CucuSys Servidor. Añade uno para conectarte en Modo Monitor.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else
              for (final profile in profiles)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.03),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (isMonitor && activeRemote?.id == profile.id)
                          ? NocPalette.cyan.withValues(alpha: 0.55)
                          : NocPalette.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.dns_outlined,
                        size: 18,
                        color: (isMonitor && activeRemote?.id == profile.id)
                            ? NocPalette.cyan
                            : Colors.white54,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  profile.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13.5,
                                  ),
                                ),
                                if (isMonitor &&
                                    activeRemote?.id == profile.id) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: NocPalette.cyan
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Activo',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: NocPalette.cyan,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${profile.serverUrl} · ${profile.roleHint.label}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (!(isMonitor && activeRemote?.id == profile.id))
                        OutlinedButton(
                          onPressed: () async {
                            await widget.controller.activateMonitorMode(
                              profile: profile,
                            );
                            if (mounted) setState(() {});
                          },
                          child: const Text('Conectar'),
                        ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Editar perfil',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => _addOrEditRemoteProfile(profile),
                      ),
                      IconButton(
                        tooltip: 'Eliminar perfil',
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          await widget.controller
                              .deleteRemoteServerProfile(profile.id);
                          if (mounted) setState(() {});
                        },
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
      if (canManageTokens) ...[
        const SizedBox(height: 14),
        _buildRemoteSshKeyCard(context),
        const SizedBox(height: 14),
        _buildRemoteWebAccessCard(context, webAccess),
        const SizedBox(height: 14),
        NocGlassCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: _SettingsSectionHeader(
                      icon: Icons.vpn_key_outlined,
                      color: NocPalette.amber,
                      title: 'Tokens de acceso del servidor remoto',
                      subtitle:
                          'Gestiona los tokens de cucusys-server (rol monitor de solo lectura o admin). Los hashes SHA-256 nunca exponen el secreto.',
                    ),
                  ),
                  IconButton(
                    tooltip: 'Recargar lista de tokens',
                    icon: const Icon(Icons.refresh, size: 18),
                    onPressed: widget.controller.remoteTokensLoading
                        ? null
                        : widget.controller.fetchRemoteTokens,
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonalIcon(
                    onPressed: _createRemoteTokenDialog,
                    icon: const Icon(Icons.add, size: 17),
                    label: const Text('Crear token'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (widget.controller.remoteTokensLoading && remoteTokens.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else if (remoteTokens.isEmpty)
                Text(
                  'Pulsa "Recargar" para consultar los tokens activos del servidor.',
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else
                for (final tok in remoteTokens)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: tok.revoked
                            ? Colors.white12
                            : (tok.isAdmin
                                ? NocPalette.amber.withValues(alpha: 0.45)
                                : NocPalette.cyan.withValues(alpha: 0.35)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          tok.isAdmin
                              ? Icons.admin_panel_settings_outlined
                              : Icons.visibility_outlined,
                          size: 18,
                          color: tok.revoked
                              ? Colors.white30
                              : (tok.isAdmin
                                  ? NocPalette.amber
                                  : NocPalette.cyan),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    tok.name,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      decoration: tok.revoked
                                          ? TextDecoration.lineThrough
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (tok.revoked
                                              ? Colors.grey
                                              : (tok.isAdmin
                                                  ? NocPalette.amber
                                                  : NocPalette.cyan))
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      tok.revoked
                                          ? 'Revocado'
                                          : tok.role.wireValue,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: tok.revoked
                                            ? Colors.white54
                                            : (tok.isAdmin
                                                ? NocPalette.amber
                                                : NocPalette.cyan),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                '${tok.tokenPrefix} · ID: ${tok.id}',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(fontFamily: 'monospace'),
                              ),
                            ],
                          ),
                        ),
                        if (!tok.revoked)
                          TextButton.icon(
                            onPressed: () async {
                              await widget.controller.revokeRemoteToken(tok.id);
                              if (mounted) setState(() {});
                            },
                            icon: const Icon(
                              Icons.block,
                              size: 16,
                              color: NocPalette.red,
                            ),
                            label: const Text(
                              'Revocar',
                              style: TextStyle(color: NocPalette.red),
                            ),
                          ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    ]);
  }

  Widget _buildMonitoringTab(BuildContext context) {
    final settings = widget.controller.settings;

    return _tabPage([
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: _SettingsSectionHeader(
                    icon: Icons.memory_outlined,
                    color: NocPalette.cyan,
                    title: 'Umbrales globales de CPU y SWAP',
                    subtitle:
                        'Valores predeterminados para todos los servidores (nivel 1 de herencia). Cada plantilla o servidor puede sobrescribirlos.',
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => MonitoringTemplatesDialog(
                        controller: widget.controller,
                      ),
                    );
                  },
                  icon: const Icon(Icons.layers_outlined, size: 16),
                  label: const Text('Plantillas'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _cpuWarnCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'CPU WARNING (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final w = v.clamp(1.0, 100.0);
                      final cur = widget.controller.settings;
                      await widget.controller.updateSettings(
                        cur.copyWith(
                          defaultCpuWarningPercent: w,
                          defaultCpuCriticalPercent:
                              cur.defaultCpuCriticalPercent < w
                                  ? w
                                  : cur.defaultCpuCriticalPercent,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _cpuCritCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'CPU CRITICAL (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final cur = widget.controller.settings;
                      final c = v.clamp(cur.defaultCpuWarningPercent, 100.0);
                      await widget.controller.updateSettings(
                        cur.copyWith(defaultCpuCriticalPercent: c),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _cpuWindowCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Ventana CPU (min)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = int.tryParse(raw.trim());
                      if (v == null) return;
                      await widget.controller.updateSettings(
                        widget.controller.settings.copyWith(
                          defaultCpuWindowMinutes: v.clamp(1, 60),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<CpuEvaluationMode>(
              initialValue: settings.defaultCpuEvaluationMode,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Modo de evaluación global de CPU',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: CpuEvaluationMode.values
                  .map(
                    (m) => DropdownMenuItem(
                      value: m,
                      child: Text(m.label),
                    ),
                  )
                  .toList(),
              onChanged: (v) async {
                if (v == null) return;
                await widget.controller.updateSettings(
                  settings.copyWith(defaultCpuEvaluationMode: v),
                );
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _swapWarnCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'SWAP WARNING (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final w = v.clamp(1.0, 100.0);
                      final cur = widget.controller.settings;
                      await widget.controller.updateSettings(
                        cur.copyWith(
                          defaultSwapWarningPercent: w,
                          defaultSwapCriticalPercent:
                              cur.defaultSwapCriticalPercent < w
                                  ? w
                                  : cur.defaultSwapCriticalPercent,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _swapCritCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'SWAP CRITICAL (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final cur = widget.controller.settings;
                      final c = v.clamp(cur.defaultSwapWarningPercent, 100.0);
                      await widget.controller.updateSettings(
                        cur.copyWith(defaultSwapCriticalPercent: c),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _swapMinMbCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'SWAP mín. (MB)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = int.tryParse(raw.trim());
                      if (v == null) return;
                      await widget.controller.updateSettings(
                        widget.controller.settings.copyWith(
                          defaultSwapMinAbsoluteMb: v.clamp(0, 1048576),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SettingsSectionHeader(
              icon: Icons.storage_outlined,
              color: NocPalette.blue,
              title: 'Discos, Inodos y Anti-flapping',
              subtitle:
                  'Umbrales globales de ocupación de espacio, inodos y ciclos consecutivos antes de escalar alertas.',
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _diskWarnCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Disco por defecto WARNING (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final w = v.clamp(1.0, 100.0);
                      final cur = widget.controller.settings;
                      await widget.controller.updateSettings(
                        cur.copyWith(
                          defaultDiskWarningPercent: w,
                          defaultDiskCriticalPercent:
                              cur.defaultDiskCriticalPercent < w
                                  ? w
                                  : cur.defaultDiskCriticalPercent,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _diskCritCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Disco por defecto CRITICAL (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final cur = widget.controller.settings;
                      final c = v.clamp(cur.defaultDiskWarningPercent, 100.0);
                      await widget.controller.updateSettings(
                        cur.copyWith(defaultDiskCriticalPercent: c),
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inodeWarnCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Inodos WARNING (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final w = v.clamp(1.0, 100.0);
                      final cur = widget.controller.settings;
                      await widget.controller.updateSettings(
                        cur.copyWith(
                          defaultInodeWarningPercent: w,
                          defaultInodeCriticalPercent:
                              cur.defaultInodeCriticalPercent < w
                                  ? w
                                  : cur.defaultInodeCriticalPercent,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _inodeCritCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Inodos CRITICAL (%)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = double.tryParse(raw.trim());
                      if (v == null) return;
                      final cur = widget.controller.settings;
                      final c = v.clamp(cur.defaultInodeWarningPercent, 100.0);
                      await widget.controller.updateSettings(
                        cur.copyWith(defaultInodeCriticalPercent: c),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _antiFlappingCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Anti-flapping (ciclos)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final v = int.tryParse(raw.trim());
                      if (v == null) return;
                      await widget.controller.updateSettings(
                        widget.controller.settings.copyWith(
                          defaultAntiFlappingCycles: v.clamp(1, 20),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SettingsSectionHeader(
              icon: Icons.language_outlined,
              color: NocPalette.green,
              title: 'Webs y certificados TLS',
              subtitle:
                  'Comprobación automática de sitios descubiertos en los servidores web.',
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Autodetectar y monitorizar webs en cada VPS (Nginx / Apache / Let\'s Encrypt)',
              ),
              subtitle: const Text(
                'Comprueba que cada página alojada responda 200 OK (siguiendo redirecciones) y vigila su certificado TLS.',
              ),
              value: settings.defaultAutoDetectWebsites,
              onChanged: (v) async {
                await widget.controller.updateSettings(
                  settings.copyWith(defaultAutoDetectWebsites: v),
                );
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _buildAlertsAndUpdatesTab(BuildContext context) {
    final settings = widget.controller.settings;
    final activeChannels =
        widget.controller.notificationChannels.where((c) => c.enabled).length;

    return _tabPage([
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SettingsSectionHeader(
              icon: Icons.system_update_alt,
              color: NocPalette.amber,
              title: 'Alertas de actualizaciones del sistema',
              subtitle:
                  'Avisa en amarillo (y en el icono de Topología) cuando un servidor acumula demasiadas actualizaciones pendientes, lleva muchos días sin actualizar o tiene un kernel nuevo/reinicio pendiente tras muchos días sin reiniciar. Usa 0 para desactivar un aviso.',
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _updatesThresholdCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Aviso si pendientes >',
                      helperText: 'Por defecto: 10 paquetes',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final parsed = int.tryParse(raw.trim());
                      if (parsed == null) return;
                      final clamped = parsed.clamp(0, 9999);
                      await widget.controller.updateSettings(
                        widget.controller.settings
                            .copyWith(updatesWarningThreshold: clamped),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _updatesMaxDaysCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Aviso si días sin actualizar ≥',
                      helperText: 'Por defecto: 30 días',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (raw) async {
                      final parsed = int.tryParse(raw.trim());
                      if (parsed == null) return;
                      final clamped = parsed.clamp(0, 3650);
                      await widget.controller.updateSettings(
                        widget.controller.settings
                            .copyWith(updatesMaxDaysWithoutUpdate: clamped),
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _rebootUptimeDaysCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Aviso reinicio / kernel nuevo si uptime ≥ (días)',
                helperText:
                    'Por defecto: 30 días sin reiniciar con kernel nuevo o reinicio pendiente',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (raw) async {
                final parsed = int.tryParse(raw.trim());
                if (parsed == null) return;
                final clamped = parsed.clamp(0, 3650);
                await widget.controller.updateSettings(
                  widget.controller.settings
                      .copyWith(rebootWarningUptimeDays: clamped),
                );
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SettingsSectionHeader(
              icon: Icons.campaign_outlined,
              color: NocPalette.cyan,
              title: 'Notificaciones de escritorio y canales externos',
              subtitle:
                  'Recibe avisos locales en el escritorio Linux o reenvíalos a Telegram, ntfy, Webhook JSON o correo SMTP.',
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Notificaciones de escritorio ante nuevos avisos',
              ),
              subtitle: const Text(
                'Muestra notificación del sistema y badge en la bandeja cuando salta una nueva alerta',
              ),
              value: settings.desktopNotifications,
              onChanged: (v) async {
                await widget.controller.updateSettings(
                  settings.copyWith(desktopNotifications: v),
                );
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => NotificationChannelsDialog(
                      controller: widget.controller,
                    ),
                  ).then((_) {
                    if (mounted) setState(() {});
                  });
                },
                icon: const Icon(Icons.campaign_outlined, size: 17),
                label: Text(
                  'Canales de notificación externos ($activeChannels activos: Telegram / ntfy / Webhook / SMTP)',
                ),
              ),
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _buildSecurityTab(BuildContext context) {
    final hasMaster = widget.controller.hasMasterPassword;

    return _tabPage([
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: _SettingsSectionHeader(
                    icon: Icons.lock_outline,
                    color: NocPalette.green,
                    title: 'Seguridad y bóveda local (AES-256-GCM)',
                    subtitle:
                        'Servidores, credenciales, plantillas, canales y alertas reconocidas se cifran en disco con AES-256-GCM + PBKDF2-HMAC-SHA256.',
                  ),
                ),
                const SizedBox(width: 12),
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    hasMaster ? Icons.verified_user : Icons.shield_outlined,
                    size: 16,
                    color: hasMaster ? NocPalette.green : NocPalette.cyan,
                  ),
                  label: Text(
                    hasMaster
                        ? 'Contraseña maestra activa'
                        : 'Cifrado automático local',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SelectableText(
              'Ubicación: ${widget.controller.vaultPath}',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _masterPassCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: hasMaster
                          ? 'Nueva contraseña maestra'
                          : 'Establecer contraseña maestra (opcional)',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _savingMaster
                      ? null
                      : () {
                          if (_masterPassCtrl.text.trim().isEmpty) return;
                          _applyMasterPassword(remove: false);
                        },
                  child: Text(hasMaster ? 'Cambiar' : 'Activar'),
                ),
                if (hasMaster) ...[
                  const SizedBox(width: 6),
                  OutlinedButton(
                    onPressed: _savingMaster
                        ? null
                        : () => _applyMasterPassword(remove: true),
                    child: const Text('Quitar'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _buildImportExportTab(BuildContext context) {
    return _tabPage([
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SettingsSectionHeader(
              icon: Icons.terminal,
              color: NocPalette.cyan,
              title: 'Importar desde SSH y exportar perfiles',
              subtitle:
                  'Importa hosts definidos en ~/.ssh/config o exporta tu flota y plantillas a JSON sin contraseñas ni passphrases.',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _importSshConfig,
                  icon: const Icon(Icons.terminal, size: 18),
                  label: const Text('Importar desde ~/.ssh/config'),
                ),
                OutlinedButton.icon(
                  onPressed: _exportJsonToFile,
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('Exportar JSON (sin secretos)'),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      NocGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SettingsSectionHeader(
              icon: Icons.file_download_outlined,
              color: NocPalette.blue,
              title: 'Importar perfiles desde JSON',
              subtitle:
                  'Selecciona un archivo .json exportado previamente desde CucuSys para importar servidores y plantillas en lote (en Modo Local o en tu cucusys-server remoto).',
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _importingJsonFile ? null : _importFromJsonFile,
                  icon: _importingJsonFile
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.folder_open_outlined, size: 18),
                  label: Text(
                    _importingJsonFile
                        ? 'Importando archivo…'
                        : 'Seleccionar archivo .json…',
                  ),
                ),
                Text(
                  'Recomendado para archivos grandes (sin pegar texto)',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 6),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 8),
              leading: const Icon(Icons.paste_outlined, size: 18),
              title: Text(
                'O pegar contenido JSON manualmente',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              children: [
                TextField(
                  controller: _importJsonCtrl,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Pegar JSON de servidores para importar',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: _importFromJsonText,
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: const Text('Importar texto JSON'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _buildAboutTab(BuildContext context) {
    final modules = widget.controller.moduleRegistry.allModules;

    return _tabPage([
      NocGlassCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Image.asset(
                  'assets/icons/cucusys.png',
                  width: 48,
                  height: 48,
                  filterQuality: FilterQuality.medium,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CucuSys v${AboutCucuSysDialog.appVersion}',
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Consola modular NOC Open Source para servidores Linux · GNU GPLv3',
                        style: TextStyle(fontSize: 12.5, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => AboutCucuSysDialog.showFullLicenses(context),
                  icon: const Icon(Icons.gavel_outlined, size: 16),
                  label: const Text('Ver licencias completas'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'CucuSys es una aplicación de escritorio nativa para Linux (con daemon 24/7 cucusys-server y CucuSys Web) que monitoriza y administra servidores Linux por SSH/SFTP sin instalar agentes remotos.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: NocPalette.cyan.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Un programa de ',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => AboutCucuSysDialog.openExternalUrl(
                          context,
                          AboutCucuSysDialog.cucuUrl,
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 2,
                            vertical: 1,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'cucusoftware.com',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: NocPalette.cyan,
                                  decoration: TextDecoration.underline,
                                  decorationColor: NocPalette.cyan,
                                ),
                              ),
                              SizedBox(width: 4),
                              Icon(
                                Icons.open_in_new,
                                size: 14,
                                color: NocPalette.cyan,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Copyright © 2026 Robert Eduardo Murillo Orellana (Cucu Software).\n'
                    'Software libre 100 % Open Source bajo licencia GNU General Public License v3.0 (GPL-3.0-only). Sin anuncios, sin telemetría y sin servidores intermedios.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => AboutCucuSysDialog.openExternalUrl(
                          context,
                          AboutCucuSysDialog.cucuUrl,
                        ),
                        icon: const Icon(Icons.apps_rounded, size: 16),
                        label: const Text('cucusoftware.com'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => AboutCucuSysDialog.openExternalUrl(
                          context,
                          AboutCucuSysDialog.webUrl,
                        ),
                        icon: const Icon(Icons.language, size: 16),
                        label: const Text('Web de CucuSys'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => AboutCucuSysDialog.openExternalUrl(
                          context,
                          AboutCucuSysDialog.helpUrl,
                        ),
                        icon: const Icon(Icons.help_outline, size: 16),
                        label: const Text('Centro de Ayuda'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => AboutCucuSysDialog.openExternalUrl(
                          context,
                          AboutCucuSysDialog.githubUrl,
                        ),
                        icon: const Icon(Icons.code, size: 16),
                        label: const Text('GitHub (GPLv3)'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => AboutCucuSysDialog.openExternalUrl(
                          context,
                          AboutCucuSysDialog.forumUrl,
                        ),
                        icon: const Icon(Icons.forum_outlined, size: 16),
                        label: const Text('Foro Cucu Software'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      NocGlassCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SettingsSectionHeader(
              icon: Icons.extension_outlined,
              color: NocPalette.cyan,
              title: 'Módulos acoplables integrados (${modules.length})',
              subtitle: 'Autodetectados sobre SSH sin agentes remotos',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final mod in modules)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(mod.icon, size: 15, color: mod.accentColor),
                    label: Text(mod.name),
                  ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      NocGlassCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _SettingsSectionHeader(
              icon: Icons.gavel_outlined,
              color: NocPalette.amber,
              title: 'Terceros y licencias',
              subtitle: 'Paquetes Dart/Flutter y herramientas del sistema',
            ),
            const SizedBox(height: 12),
            for (final dep in AboutCucuSysDialog.dartDependencies)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: NocPalette.blue.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        dep.$3,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: NocPalette.cyan,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${dep.$1} (${dep.$2}) — ${dep.$4}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: 18),
            for (final ext in AboutCucuSysDialog.externalTools)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: NocPalette.amber.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        ext.$2,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: NocPalette.amber,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${ext.$1} — ${ext.$3}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final safeInitialTab = widget.initialTabIndex.clamp(0, 6);

    return DefaultTabController(
      length: 7,
      initialIndex: safeInitialTab,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NocGlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                if (widget.onBack != null) ...[
                  IconButton(
                    tooltip: 'Volver',
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back, size: 20),
                  ),
                  const SizedBox(width: 4),
                ],
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: NocPalette.blue.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: NocPalette.blue.withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Icon(
                    Icons.settings_outlined,
                    size: 20,
                    color: NocPalette.cyan,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ajustes de CucuSys',
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'Configuración global, umbrales de monitorización, alertas, bóveda e importación',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) =>
                          HelpCenterDialog(controller: widget.controller),
                    );
                  },
                  icon: const Icon(Icons.help_outline, size: 17),
                  label: const Text('Ayuda'),
                ),
                const SizedBox(width: 4),
                OutlinedButton.icon(
                  onPressed: () => widget.controller.quitApp(),
                  icon: const Icon(Icons.power_settings_new, size: 16),
                  label: const Text('Salir'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(
                icon: Icon(Icons.tune_outlined, size: 17),
                text: 'General',
              ),
              Tab(
                icon: Icon(Icons.hub_outlined, size: 17),
                text: 'Modo y Conexión',
              ),
              Tab(
                icon: Icon(Icons.monitor_heart_outlined, size: 17),
                text: 'Monitorización',
              ),
              Tab(
                icon: Icon(Icons.notifications_active_outlined, size: 17),
                text: 'Alertas y Updates',
              ),
              Tab(
                icon: Icon(Icons.lock_outline, size: 17),
                text: 'Seguridad',
              ),
              Tab(
                icon: Icon(Icons.swap_horiz_outlined, size: 17),
                text: 'Importar / Exportar',
              ),
              Tab(
                icon: Icon(Icons.info_outline, size: 17),
                text: 'Acerca de',
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _buildGeneralTab(context),
                _buildModeTab(context),
                _buildMonitoringTab(context),
                _buildAlertsAndUpdatesTab(context),
                _buildSecurityTab(context),
                _buildImportExportTab(context),
                _buildAboutTab(context),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionHeader extends StatelessWidget {
  const _SettingsSectionHeader({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 17, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
