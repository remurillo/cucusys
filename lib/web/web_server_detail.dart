import 'package:flutter/material.dart';

import '../ui/dialogs/fail2ban_jail_config_dialog.dart';
import '../ui/dialogs/unattended_upgrades_dialog.dart';
import 'web_api_client.dart';
import 'web_noc_widgets.dart';

/// Vista de detalle completo por servidor en CucuSys Web (con pestañas estilo Desktop).
class WebServerDetailView extends StatefulWidget {
  const WebServerDetailView({
    super.key,
    required this.client,
    required this.server,
    required this.runtime,
    required this.serverAlerts,
    required this.isAdmin,
    required this.onBack,
    required this.onRefreshState,
    required this.onEditServer,
    required this.onDeleteServer,
    this.initialTab = 0,
    this.focusedModuleId,
  });

  final CucuSysWebApiClient client;
  final Map<String, dynamic> server;
  final Map<String, dynamic> runtime;
  final List<Map<String, dynamic>> serverAlerts;
  final bool isAdmin;
  final VoidCallback onBack;
  final Future<void> Function() onRefreshState;
  final VoidCallback onEditServer;
  final VoidCallback onDeleteServer;
  final int initialTab;
  final String? focusedModuleId;

  @override
  State<WebServerDetailView> createState() => _WebServerDetailViewState();
}

class _WebServerDetailViewState extends State<WebServerDetailView> {
  String _serviceSearch = '';
  final _cmdCtrl = TextEditingController();
  bool _cmdSudo = false;
  bool _cmdRunning = false;
  String _cmdOutput = '';
  bool _applyingUpdates = false;
  bool _banningIps = false;
  bool _installingFail2Ban = false;
  String? _highlightedModuleId;

  @override
  void initState() {
    super.initState();
    _highlightedModuleId = widget.focusedModuleId;
  }

  @override
  void didUpdateWidget(covariant WebServerDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusedModuleId != oldWidget.focusedModuleId) {
      _highlightedModuleId = widget.focusedModuleId;
    }
  }

  Future<void> _banOneIp(String serverId, String jail, String ip) async {
    if (_banningIps) return;
    setState(() => _banningIps = true);
    try {
      await widget.client.banFail2BanIp(
        serverId: serverId,
        jail: jail,
        ip: ip,
      );
      await widget.client.triggerRefreshServer(serverId);
      await widget.onRefreshState();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('IP $ip bloqueada en Fail2Ban (jail $jail).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al bloquear $ip: $e')),
      );
    } finally {
      if (mounted) setState(() => _banningIps = false);
    }
  }

  Future<void> _banManyIps(
    String serverId,
    List<({String jail, String ip})> targets,
  ) async {
    if (_banningIps || targets.isEmpty) return;
    setState(() => _banningIps = true);
    var ok = 0;
    try {
      for (final t in targets) {
        try {
          await widget.client.banFail2BanIp(
            serverId: serverId,
            jail: t.jail,
            ip: t.ip,
          );
          ok++;
        } catch (_) {}
      }
      await widget.client.triggerRefreshServer(serverId);
      await widget.onRefreshState();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Bloqueadas $ok/${targets.length} amenaza(s) en Fail2Ban.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _banningIps = false);
    }
  }

  Future<void> _unbanOneIp(
    String serverId,
    String ip, {
    String? jail,
  }) async {
    if (_banningIps) return;
    setState(() => _banningIps = true);
    try {
      await widget.client.unbanFail2BanIp(
        serverId: serverId,
        ip: ip,
        jail: jail,
      );
      await widget.client.triggerRefreshServer(serverId);
      await widget.onRefreshState();
      if (!mounted) return;
      final scope =
          (jail == null || jail.isEmpty || jail == 'all') ? 'todas las jails' : jail;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('IP $ip desbloqueada ($scope).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al desbloquear $ip: $e')),
      );
    } finally {
      if (mounted) setState(() => _banningIps = false);
    }
  }

  Future<void> _confirmAndUnbanAll(
    String serverId,
    int totalBanned, {
    String? jail,
  }) async {
    if (_banningIps) return;
    final scope = (jail == null || jail.isEmpty || jail == 'all')
        ? 'todas las jails activas'
        : 'la jail [$jail]';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.lock_open, color: WebPalette.green),
            SizedBox(width: 10),
            Expanded(child: Text('Desbloquear todas las IPs')),
          ],
        ),
        content: Text(
          'Se desbloquearán $totalBanned IP(s) actualmente baneadas en $scope.\n\n'
          'Fail2Ban seguirá activo y volverá a bloquear automáticamente cualquier IP que supere el umbral.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.lock_open, size: 16),
            label: Text('Desbloquear todas ($totalBanned)'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _banningIps = true);
    try {
      await widget.client.unbanAllFail2BanIps(
        serverId: serverId,
        jail: jail,
      );
      await widget.client.triggerRefreshServer(serverId);
      await widget.onRefreshState();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Todas las IPs desbloqueadas en $scope.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al desbloquear: $e')),
      );
    } finally {
      if (mounted) setState(() => _banningIps = false);
    }
  }

  Future<void> _openManualUnbanDialog(
    String serverId,
    List<String> jails,
    List<String> bannedIps,
  ) async {
    final ipCtrl = TextEditingController();
    var selectedJail = 'all';
    final jailOptions = <String>['all', ...jails];
    final sortedIps = List<String>.from(bannedIps)..sort();

    final result = await showDialog<({String ip, String jail})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Desbloquear IP en Fail2Ban'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: ipCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Dirección IP a desbloquear',
                    hintText: 'Ej. 80.29.160.220',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedJail,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Ámbito (jail)',
                    border: OutlineInputBorder(),
                  ),
                  items: jailOptions
                      .map(
                        (j) => DropdownMenuItem(
                          value: j,
                          child: Text(j == 'all' ? 'Todas las jails' : j),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setModalState(() => selectedJail = v);
                  },
                ),
                if (sortedIps.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Bloqueadas actualmente (clic para rellenar):',
                    style: TextStyle(fontSize: 11, color: Colors.white60),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: sortedIps.take(12).map((ip) {
                      return ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          ip,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                        onPressed: () =>
                            setModalState(() => ipCtrl.text = ip),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () {
                final ip = ipCtrl.text.trim();
                if (ip.isEmpty) return;
                Navigator.of(ctx).pop((ip: ip, jail: selectedJail));
              },
              icon: const Icon(Icons.lock_open, size: 16),
              label: const Text('Desbloquear'),
            ),
          ],
        ),
      ),
    );
    ipCtrl.dispose();
    if (result == null || !mounted) return;
    await _unbanOneIp(
      serverId,
      result.ip,
      jail: result.jail == 'all' ? null : result.jail,
    );
  }

  Future<void> _openModuleConfiguratorDialog(
    String serverId,
    String serverName,
  ) async {
    final currentEnabled =
        (widget.server['enabledModules'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList();
    var isAuto = currentEnabled.isEmpty;
    final selected = isAuto
        ? kWebModulesCatalog.map((m) => m.id).toSet()
        : currentEnabled.toSet();
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: Text('Módulos de $serverName'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isAuto
                            ? 'Modo actual: Autodetección de todos los módulos'
                            : 'Modo actual: Selección personalizada (${selected.length})',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                    if (!isAuto)
                      TextButton(
                        onPressed: saving
                            ? null
                            : () => setModalState(() {
                                  isAuto = true;
                                  selected
                                    ..clear()
                                    ..addAll(
                                      kWebModulesCatalog.map((m) => m.id),
                                    );
                                }),
                        child: const Text('Volver a auto'),
                      ),
                  ],
                ),
                const Divider(),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: kWebModulesCatalog.map((mod) {
                      final enabled = isAuto || selected.contains(mod.id);
                      return SwitchListTile(
                        dense: true,
                        secondary: Icon(mod.icon, color: mod.color),
                        title: Text(mod.name),
                        subtitle: Text(
                          mod.description,
                          style: const TextStyle(fontSize: 11),
                        ),
                        value: enabled,
                        onChanged: saving
                            ? null
                            : (v) => setModalState(() {
                                  if (isAuto) {
                                    isAuto = false;
                                    selected
                                      ..clear()
                                      ..addAll(
                                        kWebModulesCatalog.map((m) => m.id),
                                      );
                                  }
                                  if (v) {
                                    selected.add(mod.id);
                                  } else {
                                    selected.remove(mod.id);
                                  }
                                }),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: saving
                  ? null
                  : () async {
                      setModalState(() => saving = true);
                      try {
                        final payload = isAuto
                            ? <String>[]
                            : selected.toList(growable: false);
                        await widget.client.updateServer(serverId, {
                          'enabledModules': payload,
                        });
                        await widget.client.triggerRefreshServer(serverId);
                        await widget.onRefreshState();
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              isAuto
                                  ? 'Módulos de $serverName restaurados a autodetección.'
                                  : 'Módulos de $serverName actualizados (${payload.length} activos).',
                            ),
                          ),
                        );
                      } catch (e) {
                        setModalState(() => saving = false);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Error guardando módulos: $e'),
                          ),
                        );
                      }
                    },
              icon: const Icon(Icons.save_outlined, size: 16),
              label: Text(saving ? 'Guardando…' : 'Guardar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmAndInstallFail2Ban(
    String serverId,
    String serverName,
  ) async {
    if (_installingFail2Ban) return;
    final extraCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.security, color: WebPalette.green),
            const SizedBox(width: 10),
            Expanded(child: Text('Instalar Fail2Ban en $serverName')),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'CucuSys instalará y configurará Fail2Ban automáticamente en este servidor:',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                const Text(
                  '• Instala fail2ban (y python3-systemd en Debian/Ubuntu) usando el gestor de paquetes del sistema.\n'
                  '• Detecta automáticamente nftables/iptables y el puerto SSH real.\n'
                  '• Crea /etc/fail2ban/jail.local (con copia de seguridad previa si ya existe) con jaulas para SSH, recidive y servicios detectados (Nginx, Apache, Postfix, Dovecot).\n'
                  '• Protege automáticamente 127.0.0.1/8, ::1 y la IP actual de conexión SSH en ignoreip para evitar autobloqueos.\n'
                  '• Valida con fail2ban-client -t y activa el servicio.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: Colors.white70,
                  ),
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
              backgroundColor: WebPalette.green,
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
    if (confirmed != true || !mounted) return;

    setState(() => _installingFail2Ban = true);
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
                      'Instalando Fail2Ban en $serverName…',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Instalando paquetes, detectando servicios y validando jaulas (20–60 s).',
                      style: TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );

    Map<String, dynamic>? res;
    String? errorMsg;
    try {
      res = await widget.client.installFail2Ban(
        serverId: serverId,
        extraIgnoreIps: extraIgnoreIps,
      );
      await widget.onRefreshState();
    } catch (e) {
      errorMsg = e.toString();
    } finally {
      if (progressCtx != null && progressCtx!.mounted) {
        Navigator.of(progressCtx!).pop();
      }
      if (mounted) setState(() => _installingFail2Ban = false);
    }

    if (!mounted) return;
    final ok = errorMsg == null && (res?['ok'] == true);
    final stdoutText = ((res?['stdout'] as String?) ?? '').trim();
    final stderrText = ((res?['stderr'] as String?) ?? '').trim();
    final output = [
      if (stdoutText.isNotEmpty) stdoutText,
      if (stderrText.isNotEmpty) '--- stderr ---\n$stderrText',
      if (errorMsg != null) errorMsg,
    ].join('\n\n');

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Fail2Ban instalado y activado en $serverName.'
              : 'Error instalando Fail2Ban en $serverName.',
        ),
      ),
    );

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              ok ? Icons.check_circle_outline : Icons.error_outline,
              color: ok ? WebPalette.green : WebPalette.red,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ok
                    ? 'Fail2Ban instalado en $serverName'
                    : 'Error instalando Fail2Ban en $serverName',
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
  void dispose() {
    _cmdCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmControlService(
    String serverId,
    String unit,
    String action,
  ) async {
    final isDestructive = action == 'stop' || action == 'restart';
    if (isDestructive) {
      final label = action == 'stop' ? 'Detener' : 'Reiniciar';
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$label servicio'),
          content: Text(
            '¿Seguro que quieres ${label.toLowerCase()} "$unit" en ${widget.server['name'] ?? serverId}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: action == 'stop'
                  ? FilledButton.styleFrom(backgroundColor: WebPalette.red)
                  : null,
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(label),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      await widget.client.controlService(serverId, unit, action);
      await widget.onRefreshState();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Servicio $unit: acción "$action" ejecutada.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WebPalette.red,
          content: Text('Error en $unit ($action): $e'),
        ),
      );
    }
  }

  Future<void> _openServiceLogs(String serverId, String unit) async {
    final logsFuture =
        widget.client.fetchServiceLogs(serverId, unit, lines: 100);
    await showDialog<void>(
      context: context,
      builder: (ctx) => FutureBuilder<String>(
        future: logsFuture,
        builder: (ctx, snap) => AlertDialog(
          title: Text('journalctl · $unit'),
          content: SizedBox(
            width: 720,
            height: 440,
            child: snap.connectionState == ConnectionState.waiting
                ? const Center(child: CircularProgressIndicator())
                : Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF060A13),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        snap.hasError
                            ? 'Error al obtener logs: ${snap.error}'
                            : (snap.data?.isNotEmpty == true
                                ? snap.data!
                                : '(Sin registros recientes)'),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runConsoleCommand(String serverId, [String? preset]) async {
    final cmd = (preset ?? _cmdCtrl.text).trim();
    if (cmd.isEmpty || _cmdRunning) return;
    if (preset != null) _cmdCtrl.text = preset;
    setState(() {
      _cmdRunning = true;
      _cmdOutput = '\$ $cmd\nEjecutando…';
    });
    try {
      final res = await widget.client.runCommand(
        serverId,
        cmd,
        withSudo: _cmdSudo,
      );
      if (!mounted || widget.server['id'] != serverId) return;
      final out = (res['stdout'] as String?) ?? '';
      final err = (res['stderr'] as String?) ?? '';
      final code = res['exitCode'] ?? 0;
      setState(() {
        _cmdRunning = false;
        _cmdOutput = '\$ $cmd  [exit $code · ${res['latencyMs'] ?? 0} ms]\n'
            '${out.isNotEmpty ? out : ''}'
            '${err.isNotEmpty ? '\n[stderr]\n$err' : ''}';
      });
    } catch (e) {
      if (!mounted || widget.server['id'] != serverId) return;
      setState(() {
        _cmdRunning = false;
        _cmdOutput = 'Error: $e';
      });
    }
  }

  Future<void> _applyUpdates(String serverId) async {
    if (_applyingUpdates) return;
    setState(() => _applyingUpdates = true);
    try {
      final res = await widget.client.applyUpdates(serverId);
      if (!mounted) return;
      setState(() => _applyingUpdates = false);
      await widget.onRefreshState();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Actualizaciones aplicadas'),
          content: SizedBox(
            width: 640,
            height: 360,
            child: SingleChildScrollView(
              child: SelectableText(
                ((res['stdout'] as String?) ?? '') +
                    (((res['stderr'] as String?) ?? '').isNotEmpty
                        ? '\n${res['stderr']}'
                        : ''),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _applyingUpdates = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al actualizar: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.server;
    final sid = s['id'] as String;
    final rt = widget.runtime;
    final metrics = rt['metrics'] as Map<String, dynamic>?;
    final paused = (s['monitoringPaused'] as bool?) ?? false;
    final isOnline = rt['isOnline'] as bool?;
    final disks = (metrics?['disks'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final services = (rt['services'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final modResults = (rt['moduleResults'] as Map<String, dynamic>? ?? const {});
    final detectedMods = modResults.entries
        .where((e) => e.value is Map && (e.value as Map)['detected'] == true)
        .map((e) => Map<String, dynamic>.from(e.value as Map))
        .toList();
    final healthChecks = (rt['healthCheckResults'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final pendingUpdates = (metrics?['updatesAvailable'] as num?)?.toInt() ?? 0;

    final tabCount = widget.isAdmin ? 4 : 3;
    final safeTab = widget.initialTab.clamp(0, tabCount - 1);

    final statusColor = paused
        ? Colors.grey
        : (isOnline == true
            ? (widget.serverAlerts.any((a) => a['isCritical'] == true)
                ? WebPalette.red
                : (widget.serverAlerts.isNotEmpty
                    ? WebPalette.amber
                    : WebPalette.green))
            : WebPalette.red);

    return WebGlassCard(
      padding: const EdgeInsets.all(14),
      child: DefaultTabController(
        key: ValueKey('web_srv_${sid}_$safeTab'),
        length: tabCount,
        initialIndex: safeTab,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Cabecera del servidor
            Row(
              children: [
                IconButton(
                  tooltip: 'Volver',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: widget.onBack,
                ),
                const SizedBox(width: 4),
                Icon(Icons.circle, size: 10, color: statusColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (s['name'] as String?) ?? sid,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${s['username'] ?? 'root'}@${s['host']}:${s['port'] ?? 22}'
                        '${metrics != null ? ' · ${metrics['osPrettyName'] ?? 'Linux'} · kernel ${metrics['kernel'] ?? ''} · uptime ${formatUptimeShort((metrics['uptimeSeconds'] as num?)?.toInt() ?? 0)} · ${metrics['latencyMs'] ?? 0} ms' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white60,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.isAdmin) ...[
                  IconButton(
                    tooltip: paused
                        ? 'Reanudar monitorización'
                        : 'Pausar monitorización',
                    icon: Icon(
                      paused
                          ? Icons.play_circle_outline
                          : Icons.pause_circle_outline,
                      size: 20,
                    ),
                    onPressed: () async {
                      await widget.client.setServerPaused(sid, !paused);
                      await widget.onRefreshState();
                    },
                  ),
                  IconButton(
                    tooltip: 'Editar servidor',
                    icon: const Icon(Icons.edit_outlined, size: 19),
                    onPressed: widget.onEditServer,
                  ),
                  IconButton(
                    tooltip: 'Eliminar servidor',
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 19,
                      color: Color(0xFFF87171),
                    ),
                    onPressed: widget.onDeleteServer,
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      await widget.client.triggerRefreshServer(sid);
                      await widget.onRefreshState();
                    },
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refrescar'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                const Tab(
                  icon: Icon(Icons.dashboard_outlined, size: 16),
                  text: 'Resumen',
                ),
                Tab(
                  icon: const Icon(Icons.extension_outlined, size: 16),
                  text: 'Módulos (${detectedMods.length})',
                ),
                Tab(
                  icon: const Icon(Icons.miscellaneous_services_outlined, size: 16),
                  text: 'Servicios (${services.length})',
                ),
                if (widget.isAdmin)
                  const Tab(
                    icon: Icon(Icons.terminal, size: 16),
                    text: 'Consola',
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: Builder(
                builder: (tabCtx) => TabBarView(
                  children: [
                    _buildSummaryTab(
                      tabContext: tabCtx,
                      sid: sid,
                      metrics: metrics,
                      rt: rt,
                      disks: disks,
                      healthChecks: healthChecks,
                      pendingUpdates: pendingUpdates,
                    ),
                    _buildModulesTab(sid, detectedMods),
                    _buildServicesTab(sid, services),
                    if (widget.isAdmin) _buildConsoleTab(sid),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryTab({
    required BuildContext tabContext,
    required String sid,
    required Map<String, dynamic>? metrics,
    required Map<String, dynamic> rt,
    required List<Map<String, dynamic>> disks,
    required List<Map<String, dynamic>> healthChecks,
    required int pendingUpdates,
  }) {
    final cpu = (metrics?['cpuUsagePercent'] as num?)?.toDouble() ?? 0;
    final memTotal = (metrics?['memTotalMb'] as num?)?.toDouble() ?? 0;
    final memUsed = (metrics?['memUsedMb'] as num?)?.toDouble() ?? 0;
    final memPct = memTotal > 0 ? (memUsed / memTotal * 100) : 0.0;
    final swapTotal = (metrics?['swapTotalMb'] as num?)?.toDouble() ?? 0;
    final swapUsed = (metrics?['swapUsedMb'] as num?)?.toDouble() ?? 0;
    final swapPct = swapTotal > 0 ? (swapUsed / swapTotal * 100) : 0.0;
    final load1 = (metrics?['load1'] as num?)?.toDouble() ?? 0;
    final load5 = (metrics?['load5'] as num?)?.toDouble() ?? 0;
    final load15 = (metrics?['load15'] as num?)?.toDouble() ?? 0;

    return ListView(
      children: [
        if (metrics == null && rt['lastError'] != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: WebPalette.red.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: WebPalette.red.withValues(alpha: 0.45)),
            ),
            child: Text(
              'Último error de conexión: ${rt['lastError']}',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFFFCA5A5)),
            ),
          ),
        if (metrics != null) ...[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _DetailKpiBox(
                label: 'CPU (${metrics['cpuCores'] ?? '?'} cores)',
                value: '${cpu.toStringAsFixed(1)}%',
                color: WebPalette.cyan,
              ),
              _DetailKpiBox(
                label: 'RAM',
                value:
                    '${(memUsed / 1024).toStringAsFixed(1)} / ${(memTotal / 1024).toStringAsFixed(1)} GB (${memPct.toStringAsFixed(0)}%)',
                color: WebPalette.blue,
              ),
              _DetailKpiBox(
                label: 'SWAP',
                value: swapTotal > 0
                    ? '${swapUsed.toStringAsFixed(0)} / ${swapTotal.toStringAsFixed(0)} MB (${swapPct.toStringAsFixed(0)}%)'
                    : 'Sin SWAP',
                color: WebPalette.violet,
              ),
              _DetailKpiBox(
                label: 'Load Avg',
                value:
                    '${load1.toStringAsFixed(2)} · ${load5.toStringAsFixed(2)} · ${load15.toStringAsFixed(2)}',
                color: WebPalette.green,
              ),
              _DetailKpiBox(
                label: 'Actualizaciones',
                value: pendingUpdates > 0
                    ? '$pendingUpdates pendiente(s)'
                    : 'Al día',
                color:
                    pendingUpdates > 0 ? WebPalette.amber : WebPalette.green,
              ),
              if (((metrics['unattendedUpgradesStatus'] as String?) ??
                      'unknown') !=
                  'unknown')
                Builder(
                  builder: (_) {
                    final ua =
                        (metrics['unattendedUpgradesStatus'] as String?) ??
                            'unknown';
                    final isActive = ua == 'active';
                    final label = switch (ua) {
                      'active' => 'Activo',
                      'inactive' => 'Desactivado',
                      'notInstalled' => 'No instalado',
                      _ => 'Desconocido',
                    };
                    final srvName = (widget.server['name'] as String?) ?? sid;
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => showUnattendedUpgradesDialog(
                        context,
                        serverName: srvName,
                        isActive: isActive,
                        statusLabel: label,
                        onInstall: widget.isAdmin
                            ? () async {
                                final res = await widget.client
                                    .installUnattendedUpgrades(serverId: sid);
                                await widget.onRefreshState();
                                return (
                                  ok: res['ok'] == true,
                                  stdout: (res['stdout'] as String?) ?? '',
                                  stderr: (res['stderr'] as String?) ?? '',
                                );
                              }
                            : null,
                        onNotify: (msg, {isError = false}) {
                          if (!mounted) return;
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(msg)));
                        },
                      ),
                      child: _DetailKpiBox(
                        label: isActive
                            ? 'Unattended-upgrades (i)'
                            : (widget.isAdmin
                                ? 'Unattended-upgrades · Activar'
                                : 'Unattended-upgrades (i)'),
                        value: label,
                        color: isActive ? WebPalette.green : WebPalette.amber,
                      ),
                    );
                  },
                ),
            ],
          ),
          if (pendingUpdates > 0 && widget.isAdmin) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: _applyingUpdates ? null : () => _applyUpdates(sid),
                icon: const Icon(Icons.system_update_alt, size: 16),
                label: Text(
                  _applyingUpdates
                      ? 'Aplicando actualizaciones…'
                      : 'Aplicar $pendingUpdates actualización(es)',
                ),
              ),
            ),
          ],
          const Divider(height: 22),
        ],
        if (widget.serverAlerts.isNotEmpty) ...[
          Text(
            'Alertas activas (${widget.serverAlerts.length})',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          for (final a in widget.serverAlerts)
            Builder(
              builder: (_) {
                final modId = (a['moduleId'] as String?)?.trim();
                final hasMod = modId != null && modId.isNotEmpty;
                void jumpToMod() {
                  if (!hasMod) return;
                  setState(() => _highlightedModuleId = modId);
                  DefaultTabController.maybeOf(tabContext)?.animateTo(1);
                }

                return ListTile(
                  dense: true,
                  onTap: hasMod ? jumpToMod : null,
                  leading: Icon(
                    a['isCritical'] == true
                        ? Icons.error_outline
                        : Icons.warning_amber_rounded,
                    color: a['isCritical'] == true
                        ? WebPalette.red
                        : WebPalette.amber,
                  ),
                  title: Text((a['title'] as String?) ?? ''),
                  subtitle: Text((a['category'] as String?) ?? ''),
                  trailing: Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (hasMod)
                        TextButton.icon(
                          onPressed: jumpToMod,
                          icon: const Icon(Icons.open_in_new, size: 14),
                          label: const Text('Ir al módulo'),
                        ),
                      if (widget.isAdmin) ...[
                        OutlinedButton(
                          onPressed: () async {
                            await widget.client.acknowledgeAlert(
                              serverId: sid,
                              alertKey: (a['key'] as String?) ?? '',
                              alertTitle: (a['title'] as String?) ?? '',
                            );
                            await widget.onRefreshState();
                          },
                          child: const Text('Reconocer'),
                        ),
                        TextButton(
                          onPressed: () async {
                            await widget.client.acknowledgeAlert(
                              serverId: sid,
                              alertKey: (a['key'] as String?) ?? '',
                              alertTitle: (a['title'] as String?) ?? '',
                              snoozeMinutes: 60 * 24 * 7,
                            );
                            await widget.onRefreshState();
                          },
                          child: const Text('7d'),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          const Divider(height: 22),
        ],
        if (disks.isNotEmpty) ...[
          const Text(
            'Discos y Sistemas de Archivos',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          for (final d in disks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: WebMetricBar(
                label:
                    '${d['mountPoint']} (${d['used']}/${d['size']})${d['isReadOnly'] == true ? ' · SOLO LECTURA' : ''}',
                percent: (d['usedPercent'] as num?)?.toDouble() ?? 0,
                color: WebPalette.green,
              ),
            ),
          const Divider(height: 22),
        ],
        if (healthChecks.isNotEmpty) ...[
          const Text(
            'Healthchecks HTTP/HTTPS y TCP',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          for (final hc in healthChecks)
            ListTile(
              dense: true,
              leading: Icon(
                hc['status'] == 'ok'
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                color:
                    hc['status'] == 'ok' ? WebPalette.green : WebPalette.red,
              ),
              title: Text(
                ((hc['rule'] as Map<String, dynamic>?)?['name'] as String?) ??
                    (hc['resolvedTarget'] as String? ?? ''),
              ),
              subtitle: Text(
                '${hc['resolvedTarget'] ?? ''} · ${hc['latencyMs'] ?? 0} ms${hc['statusCode'] != null ? ' · HTTP ${hc['statusCode']}' : ''}',
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildModulesTab(
    String sid,
    List<Map<String, dynamic>> detectedMods,
  ) {
    final srvName = (widget.server['name'] as String?) ?? sid;
    final configuredEnabled =
        (widget.server['enabledModules'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList();
    final header = Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              configuredEnabled.isEmpty
                  ? 'Autodetección activa (${detectedMods.length} detectados)'
                  : '${detectedMods.length} detectados de ${configuredEnabled.length} habilitados',
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ),
          if (widget.isAdmin)
            OutlinedButton.icon(
              onPressed: () => _openModuleConfiguratorDialog(sid, srvName),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.extension_outlined, size: 15),
              label: const Text(
                'Configurar módulos',
                style: TextStyle(fontSize: 11.5),
              ),
            ),
        ],
      ),
    );
    if (detectedMods.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const Expanded(
            child: Center(
              child: Text(
                'No se han detectado módulos en este servidor todavía.',
                style: TextStyle(color: Colors.white54),
              ),
            ),
          ),
        ],
      );
    }
    final orderedMods = List<Map<String, dynamic>>.from(detectedMods);
    if (_highlightedModuleId != null && _highlightedModuleId!.isNotEmpty) {
      orderedMods.sort((a, b) {
        final aMatch = (a['moduleId'] as String?) == _highlightedModuleId;
        final bMatch = (b['moduleId'] as String?) == _highlightedModuleId;
        if (aMatch != bMatch) return aMatch ? -1 : 1;
        return 0;
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: ListView.separated(
            itemCount: orderedMods.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
        final m = orderedMods[i];
        final modId = (m['moduleId'] as String?) ?? '';
        final isFocused =
            _highlightedModuleId != null && modId == _highlightedModuleId;
        final meta = webModuleMetaFor(modId);
        final health = (m['health'] as String?) ?? 'healthy';
        final healthColor = health == 'critical'
            ? WebPalette.red
            : (health == 'warning' ? WebPalette.amber : WebPalette.green);
        final metricsMap =
            (m['metrics'] as Map<String, dynamic>?) ?? const {};
        final activeServerAlertKeys = <String>{
          for (final sa in widget.serverAlerts)
            if ((sa['key'] as String?) != null) sa['key'] as String,
        };
        final modAlerts = <({String key, String message, bool isCritical})>[];
        for (final rawAlert in (m['alerts'] as List<dynamic>? ?? const [])) {
          if (rawAlert is Map) {
            final key = (rawAlert['key'] as String?) ?? '';
            final message = (rawAlert['message'] as String?) ?? '';
            final isCrit = rawAlert['isCritical'] == true;
            if (message.isEmpty) continue;
            final fullKey = key.isNotEmpty ? 'module:$modId:$key' : '';
            if (fullKey.isNotEmpty &&
                !activeServerAlertKeys.contains(fullKey)) {
              continue;
            }
            modAlerts.add((key: fullKey, message: message, isCritical: isCrit));
          } else {
            final s = rawAlert.toString();
            if (s.isNotEmpty) {
              modAlerts.add((key: '', message: s, isCritical: false));
            }
          }
        }
        final dataMap = m['data'] is Map
            ? Map<String, dynamic>.from(m['data'] as Map)
            : const <String, dynamic>{};
        final denyRules = (dataMap['hostsDenyRules'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        final allowRules = (dataMap['hostsAllowRules'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        final publicPorts = (dataMap['publicPorts'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();

        // Extraer IPs atacantes solo en `fail2ban` (para no duplicar bloqueos
        // en `auth_audit` cuando Fail2Ban está instalado).
        final fail2banMissing =
            modId == 'auth_audit' && dataMap['fail2banAvailable'] != true;
        final fail2banDelegated =
            modId == 'auth_audit' && dataMap['fail2banAvailable'] == true;
        final newSshLogins = modId == 'auth_audit'
            ? (dataMap['newSshLogins'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .toList()
            : const <Map<String, dynamic>>[];
        final serverName = (widget.server['name'] as String?) ?? sid;
        final unbannedTargets = <({
          String ip,
          String jail,
          String jailsLabel,
          int attempts,
          bool actionable,
        })>[];
        final fail2banJails = <({
          String name,
          int currentlyBanned,
          List<String> bannedIps,
        })>[];
        var totalCurrentlyBanned = 0;
        final allBannedIps = <String>{};
        final observedFailedNoF2b = <({String ip, int attempts})>[];
        if (modId == 'fail2ban') {
          final rawJails = (dataMap['jails'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>();
          for (final j in rawJails) {
            final name = (j['name'] as String?) ?? '';
            final curBanned = (j['currentlyBanned'] as num?)?.toInt() ?? 0;
            final ips = (j['bannedIps'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList();
            if (name.isNotEmpty) {
              fail2banJails.add((
                name: name,
                currentlyBanned: curBanned,
                bannedIps: ips,
              ));
              totalCurrentlyBanned += curBanned;
              allBannedIps.addAll(ips);
            }
          }
          final rawAtt = (dataMap['unbannedAttackers'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>();
          for (final a in rawAtt) {
            final ip = (a['ip'] as String?) ?? '';
            final jail = (a['jail'] as String?) ?? 'sshd';
            final jailsList = (a['jails'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList();
            final jailsLabel =
                jailsList.length > 1 ? jailsList.join(' + ') : jail;
            final count = (a['attempts'] as num?)?.toInt() ?? 0;
            final recentHour =
                (a['recentHourAttempts'] as num?)?.toInt() ?? 0;
            final actionable = recentHour >= 5 ||
                (count >= 8 && recentHour >= 3) ||
                count >= 20;
            if (ip.isNotEmpty) {
              unbannedTargets.add((
                ip: ip,
                jail: jail,
                jailsLabel: jailsLabel,
                attempts: count,
                actionable: actionable,
              ));
            }
          }
        } else if (fail2banMissing) {
          final rawFailed = (dataMap['failedIps'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>();
          for (final a in rawFailed) {
            final ip = (a['ip'] as String?) ?? '';
            final count = (a['attempts'] as num?)?.toInt() ?? 0;
            if (ip.isNotEmpty) {
              observedFailedNoF2b.add((ip: ip, attempts: count));
            }
          }
        }

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isFocused
                ? WebPalette.blue.withValues(alpha: 0.12)
                : const Color(0xFF0C111D),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isFocused
                  ? WebPalette.cyan
                  : healthColor.withValues(alpha: 0.35),
              width: isFocused ? 1.8 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(meta.icon, color: meta.color, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      children: [
                        Text(
                          meta.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14.5,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: healthColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            health.toUpperCase(),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: healthColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.isAdmin && modId == 'fail2ban') ...[
                    OutlinedButton.icon(
                      onPressed: () {
                        final jails = (dataMap['jails'] as List<dynamic>? ??
                                const [])
                            .whereType<Map<String, dynamic>>()
                            .map((j) => (j['name'] as String?) ?? '')
                            .where((s) => s.isNotEmpty)
                            .toList();
                        showFail2BanJailConfigDialog(
                          context,
                          serverName: serverName,
                          availableJails: jails,
                          onReadConfig: (jail) =>
                              widget.client.readFail2BanJailConfig(
                            serverId: sid,
                            jail: jail,
                          ),
                          onSaveConfig: ({
                            required String jail,
                            required int maxretry,
                            required String findtime,
                            required String bantime,
                            String? ignoreip,
                          }) async {
                            final res = await widget.client
                                .updateFail2BanJailConfig(
                              serverId: sid,
                              jail: jail,
                              maxretry: maxretry,
                              findtime: findtime,
                              bantime: bantime,
                              ignoreip: ignoreip,
                            );
                            await widget.onRefreshState();
                            return (
                              ok: res['ok'] == true,
                              stdout: (res['stdout'] as String?) ?? '',
                              stderr: (res['stderr'] as String?) ?? '',
                            );
                          },
                          onNotify: (msg, {isError = false}) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text(msg)));
                          },
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.tune, size: 14),
                      label: const Text(
                        'Configurar',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: _banningIps
                          ? null
                          : () => _openManualUnbanDialog(
                                sid,
                                fail2banJails.map((j) => j.name).toList(),
                                allBannedIps.toList(),
                              ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.lock_open, size: 14),
                      label: const Text(
                        'Desbloquear IP',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                    if (totalCurrentlyBanned > 0) ...[
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        onPressed: _banningIps
                            ? null
                            : () => _confirmAndUnbanAll(
                                  sid,
                                  totalCurrentlyBanned,
                                ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: const Color(0xFF34D399),
                        ),
                        icon: const Icon(Icons.lock_reset, size: 14),
                        label: Text(
                          'Desbloquear todas ($totalCurrentlyBanned)',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                  ],
                  if (widget.isAdmin && fail2banMissing)
                    FilledButton.icon(
                      onPressed: _installingFail2Ban
                          ? null
                          : () => _confirmAndInstallFail2Ban(sid, serverName),
                      style: FilledButton.styleFrom(
                        backgroundColor: WebPalette.green,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.security, size: 14),
                      label: Text(
                        _installingFail2Ban
                            ? 'Instalando…'
                            : 'Instalar Fail2Ban (1 clic)',
                      ),
                    ),
                  if (widget.isAdmin &&
                      unbannedTargets.where((t) => t.actionable).length >= 2)
                    Builder(
                      builder: (_) {
                        final dangerous =
                            unbannedTargets.where((t) => t.actionable).toList();
                        return FilledButton.icon(
                          onPressed: _banningIps
                              ? null
                              : () => _banManyIps(
                                    sid,
                                    dangerous
                                        .map((t) => (jail: t.jail, ip: t.ip))
                                        .toList(),
                                  ),
                          style: FilledButton.styleFrom(
                            backgroundColor: WebPalette.red,
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.gavel, size: 14),
                          label: Text(
                            _banningIps
                                ? 'Bloqueando…'
                                : 'Bloquear amenazas (${dangerous.length})',
                          ),
                        );
                      },
                    ),
                ],
              ),
              if (((m['summary'] as String?) ?? '').isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  m['summary'] as String,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white70),
                ),
              ],
              if (metricsMap.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final entry in metricsMap.entries)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${entry.key}: ${entry.value}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (publicPorts.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in publicPorts.take(16))
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: (p['risk'] == 'critical'
                                  ? WebPalette.red
                                  : (p['risk'] == 'warning'
                                      ? WebPalette.amber
                                      : WebPalette.cyan))
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${(p['protocol'] ?? 'tcp').toString().toUpperCase()}/${p['port']}'
                          '${((p['processName'] as String?) ?? '').isNotEmpty ? ' (${p['processName']})' : ''}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: p['risk'] == 'critical'
                                ? const Color(0xFFF87171)
                                : (p['risk'] == 'warning'
                                    ? WebPalette.amber
                                    : WebPalette.cyan),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (unbannedTargets.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final att in unbannedTargets.take(12))
                  Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: WebPalette.amber.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 14,
                          color: WebPalette.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SelectableText(
                            '${att.ip}  (${att.attempts} intentos · ${att.jailsLabel})',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                        if (widget.isAdmin)
                          OutlinedButton.icon(
                            onPressed: _banningIps
                                ? null
                                : () => _banOneIp(sid, att.jail, att.ip),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.block, size: 13),
                            label: const Text(
                              'Bloquear',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
              if (modId == 'fail2ban' &&
                  fail2banJails.any((j) => j.bannedIps.isNotEmpty)) ...[
                const SizedBox(height: 10),
                for (final j
                    in fail2banJails.where((j) => j.bannedIps.isNotEmpty))
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.shield,
                              size: 13,
                              color: WebPalette.green,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${j.name} (${j.currentlyBanned} bloqueadas)',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Spacer(),
                            if (widget.isAdmin)
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: const Color(0xFF34D399),
                                ),
                                onPressed: _banningIps
                                    ? null
                                    : () => _confirmAndUnbanAll(
                                          sid,
                                          j.currentlyBanned,
                                          jail: j.name,
                                        ),
                                icon: const Icon(Icons.lock_open, size: 12),
                                label: const Text(
                                  'Desbloquear jail',
                                  style: TextStyle(fontSize: 11),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: j.bannedIps.take(20).map((ip) {
                            return InputChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                ip,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                ),
                              ),
                              deleteIcon: widget.isAdmin
                                  ? const Icon(Icons.lock_open, size: 13)
                                  : null,
                              deleteButtonTooltipMessage:
                                  widget.isAdmin ? 'Desbloquear $ip' : null,
                              onDeleted: (!widget.isAdmin || _banningIps)
                                  ? null
                                  : () => _unbanOneIp(sid, ip, jail: j.name),
                            );
                          }).toList(),
                        ),
                        if (j.bannedIps.length > 20)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '+ ${j.bannedIps.length - 20} IP(s) bloqueadas adicionales',
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: Colors.white54,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
              if (newSshLogins.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: WebPalette.red.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: WebPalette.red.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.notification_important_outlined,
                            size: 16,
                            color: WebPalette.red,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Accesos SSH desde IP nueva (${newSshLogins.length}) — sin logins previos',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFFF87171),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      for (final login in newSshLogins)
                        Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SelectableText(
                                      '${login['ip'] ?? ''}  ·  ${login['user'] ?? 'root'} (${login['method'] ?? 'ssh'})'
                                      '${((login['timestamp'] as String?) ?? '').isNotEmpty ? ' · ${login['timestamp']}' : ''}',
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (login['inHostsAllow'] == true)
                                      Text(
                                        'En /etc/hosts.allow, pero modificado hace ${login['hostsAllowAgeDays'] ?? 0} día(s) (< 30 días)',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: WebPalette.amber,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (widget.isAdmin) ...[
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () async {
                                    final ip = (login['ip'] as String?) ?? '';
                                    if (ip.isEmpty) return;
                                    await widget.client.acknowledgeAlert(
                                      serverId: sid,
                                      alertKey:
                                          'module:auth_audit:new_ssh_login_ip:$ip',
                                      alertTitle:
                                          'Acceso SSH desde IP nueva $ip',
                                    );
                                    await widget.onRefreshState();
                                    if (!mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Acceso desde $ip reconocido.',
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.check, size: 13),
                                  label: const Text(
                                    'Es mía',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                                if (fail2banDelegated) ...[
                                  const SizedBox(width: 6),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: const Color(0xFFF87171),
                                    ),
                                    onPressed: _banningIps
                                        ? null
                                        : () => _banOneIp(
                                              sid,
                                              (dataMap['fail2banSshJail']
                                                      as String?) ??
                                                  'sshd',
                                              (login['ip'] as String?) ?? '',
                                            ),
                                    icon: const Icon(Icons.block, size: 13),
                                    label: const Text(
                                      'Bloquear',
                                      style: TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ],
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (fail2banDelegated) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: WebPalette.green.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: WebPalette.green.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.verified_user_outlined,
                        size: 15,
                        color: WebPalette.green,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Protección contra intrusiones SSH gestionada por Fail2Ban (${(dataMap['fail2banSshJail'] as String?) ?? 'sshd'}).',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _highlightedModuleId = 'fail2ban'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text(
                          'Ir a Fail2Ban →',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (fail2banMissing) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: WebPalette.green.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: WebPalette.green.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.security_outlined,
                        size: 16,
                        color: WebPalette.green,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Fail2Ban no está instalado en este servidor. Instálalo en 1 clic con jaulas automáticas (SSH, web, correo y recidive) y protección anti-autobloqueo.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                      if (widget.isAdmin) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _installingFail2Ban
                              ? null
                              : () =>
                                  _confirmAndInstallFail2Ban(sid, serverName),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: WebPalette.green,
                          ),
                          icon: const Icon(Icons.download_done, size: 14),
                          label: const Text(
                            'Instalar',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (observedFailedNoF2b.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final att in observedFailedNoF2b.take(10))
                  Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: WebPalette.amber.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 14,
                          color: WebPalette.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SelectableText(
                            '${att.ip}  (${att.attempts} intentos SSH)',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                        const Text(
                          'Sin Fail2Ban',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.white54,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (denyRules.isNotEmpty || allowRules.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (denyRules.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: WebPalette.green.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'hosts.deny: ${denyRules.take(3).join(' · ')}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: WebPalette.green,
                          ),
                        ),
                      ),
                    if (allowRules.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'hosts.allow: ${allowRules.take(3).join(' · ')}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (modAlerts.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final a in modAlerts)
                  Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: (a.isCritical ? WebPalette.red : WebPalette.amber)
                          .withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color:
                            (a.isCritical ? WebPalette.red : WebPalette.amber)
                                .withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          a.isCritical
                              ? Icons.error_outline
                              : Icons.warning_amber_rounded,
                          size: 14,
                          color: a.isCritical
                              ? WebPalette.red
                              : WebPalette.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            a.message,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: a.isCritical
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(0xFFFDE68A),
                            ),
                          ),
                        ),
                        if (widget.isAdmin && a.key.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () async {
                              await widget.client.acknowledgeAlert(
                                serverId: sid,
                                alertKey: a.key,
                                alertTitle: '${meta.name}: ${a.message}',
                              );
                              await widget.onRefreshState();
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Alerta reconocida: ${a.message}',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.check, size: 13),
                            label: const Text(
                              'Reconocer',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                          const SizedBox(width: 4),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () async {
                              await widget.client.acknowledgeAlert(
                                serverId: sid,
                                alertKey: a.key,
                                alertTitle: '${meta.name}: ${a.message}',
                                snoozeMinutes: 24 * 60,
                              );
                              await widget.onRefreshState();
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Alerta pospuesta 24h.'),
                                ),
                              );
                            },
                            child: const Text(
                              '24h',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ],
          ),
        );
      },
          ),
        ),
      ],
    );
  }

  Widget _buildServicesTab(
    String sid,
    List<Map<String, dynamic>> services,
  ) {
    final q = _serviceSearch.trim().toLowerCase();
    final filtered = services.where((svc) {
      if (q.isEmpty) return true;
      final u = (svc['unit'] as String? ?? '').toLowerCase();
      final d = (svc['description'] as String? ?? '').toLowerCase();
      return u.contains(q) || d.contains(q);
    }).toList();

    return Column(
      children: [
        TextField(
          onChanged: (v) => setState(() => _serviceSearch = v),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search, size: 17),
            hintText: 'Filtrar servicios systemd (nginx, postfix, docker…)',
            isDense: true,
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: filtered.isEmpty
              ? const Center(
                  child: Text(
                    'No hay servicios que coincidan.',
                    style: TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final svc = filtered[i];
                    final unit = (svc['unit'] as String?) ?? '';
                    final active = svc['activeState'] == 'active';
                    final failed = svc['activeState'] == 'failed';
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.circle,
                        size: 9,
                        color: failed
                            ? WebPalette.red
                            : (active ? WebPalette.green : Colors.white38),
                      ),
                      title: Text(
                        unit,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                        ),
                      ),
                      subtitle: Text(
                        '${svc['activeState']}/${svc['subState']} · ${svc['description'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Wrap(
                        spacing: 2,
                        children: [
                          if (widget.isAdmin) ...[
                            IconButton(
                              tooltip: 'Logs (journalctl)',
                              icon: const Icon(Icons.article_outlined, size: 17),
                              onPressed: () => _openServiceLogs(sid, unit),
                            ),
                            IconButton(
                              tooltip: 'Reiniciar',
                              icon: const Icon(Icons.restart_alt, size: 18),
                              onPressed: () =>
                                  _confirmControlService(sid, unit, 'restart'),
                            ),
                            IconButton(
                              tooltip: active ? 'Detener' : 'Iniciar',
                              icon: Icon(
                                active
                                    ? Icons.stop_circle_outlined
                                    : Icons.play_arrow,
                                size: 18,
                              ),
                              onPressed: () => _confirmControlService(
                                sid,
                                unit,
                                active ? 'stop' : 'start',
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildConsoleTab(String sid) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in const [
              'uptime',
              'df -h',
              'free -h',
              'ss -tulpn',
              'systemctl --failed',
            ])
              ActionChip(
                label: Text(
                  preset,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                ),
                onPressed: _cmdRunning
                    ? null
                    : () => _runConsoleCommand(sid, preset),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _cmdCtrl,
                onSubmitted: (_) => _runConsoleCommand(sid),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                decoration: const InputDecoration(
                  prefixText: '\$ ',
                  hintText: 'Escribe un comando para ejecutar por SSH…',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('sudo'),
              selected: _cmdSudo,
              onSelected: (v) => setState(() => _cmdSudo = v),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _cmdRunning ? null : () => _runConsoleCommand(sid),
              icon: const Icon(Icons.play_arrow, size: 16),
              label: Text(_cmdRunning ? 'Ejecutando…' : 'Ejecutar'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF060A13),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                _cmdOutput.isEmpty
                    ? 'Pulsa un comando rápido o escribe una orden para ver la salida aquí.'
                    : _cmdOutput,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: Color(0xFFCBD5E1),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DetailKpiBox extends StatelessWidget {
  const _DetailKpiBox({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 10.5, color: Colors.white60),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
