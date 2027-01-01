import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/modules/security_audit_inspectors.dart';

/// Diálogo interactivo (Desktop y CucuSys Web) para leer y modificar los
/// parámetros de cualquier jail de Fail2Ban (`maxretry`, `findtime`, `bantime`
/// e `ignoreip`) en `/etc/fail2ban/jail.local` con validación y recarga segura.
Future<void> showFail2BanJailConfigDialog(
  BuildContext context, {
  required String serverName,
  required List<String> availableJails,
  String? initialJail,
  required Future<Map<String, dynamic>> Function(String jail) onReadConfig,
  required Future<({bool ok, String stdout, String stderr})> Function({
    required String jail,
    required int maxretry,
    required String findtime,
    required String bantime,
    String? ignoreip,
  }) onSaveConfig,
  void Function(String message, {bool isError})? onNotify,
}) async {
  final jails = availableJails.isNotEmpty ? availableJails : const ['sshd'];
  final startJail = (initialJail != null && jails.contains(initialJail))
      ? initialJail
      : (jails.contains('sshd') ? 'sshd' : jails.first);

  await showDialog<void>(
    context: context,
    builder: (_) => _Fail2BanJailConfigDialog(
      serverName: serverName,
      jails: jails,
      initialJail: startJail,
      onReadConfig: onReadConfig,
      onSaveConfig: onSaveConfig,
      onNotify: onNotify,
    ),
  );
}

class _Fail2BanJailConfigDialog extends StatefulWidget {
  const _Fail2BanJailConfigDialog({
    required this.serverName,
    required this.jails,
    required this.initialJail,
    required this.onReadConfig,
    required this.onSaveConfig,
    this.onNotify,
  });

  final String serverName;
  final List<String> jails;
  final String initialJail;
  final Future<Map<String, dynamic>> Function(String jail) onReadConfig;
  final Future<({bool ok, String stdout, String stderr})> Function({
    required String jail,
    required int maxretry,
    required String findtime,
    required String bantime,
    String? ignoreip,
  }) onSaveConfig;
  final void Function(String message, {bool isError})? onNotify;

  @override
  State<_Fail2BanJailConfigDialog> createState() =>
      _Fail2BanJailConfigDialogState();
}

class _Fail2BanJailConfigDialogState extends State<_Fail2BanJailConfigDialog> {
  late String _selectedJail;
  final _maxRetryCtrl = TextEditingController(text: '3');
  final _findTimeCtrl = TextEditingController(text: '1h');
  final _banTimeCtrl = TextEditingController(text: '24h');
  final _ignoreIpCtrl = TextEditingController();
  bool _editIgnoreIp = false;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedJail = widget.initialJail;
    _loadJail(_selectedJail);
  }

  @override
  void dispose() {
    _maxRetryCtrl.dispose();
    _findTimeCtrl.dispose();
    _banTimeCtrl.dispose();
    _ignoreIpCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadJail(String jail) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final cfg = await widget.onReadConfig(jail);
      if (!mounted) return;
      setState(() {
        _maxRetryCtrl.text = '${(cfg['maxretry'] as num?)?.toInt() ?? 5}';
        _findTimeCtrl.text = (cfg['findtime'] as String?) ?? '10m';
        _banTimeCtrl.text = (cfg['bantime'] as String?) ?? '2h';
        _ignoreIpCtrl.text = (cfg['ignoreip'] as String?) ?? '';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'No se pudo leer la jail [$jail]: $e';
      });
    }
  }

  Future<void> _save() async {
    final maxRetry = int.tryParse(_maxRetryCtrl.text.trim()) ?? 0;
    final findTime = _findTimeCtrl.text.trim();
    final banTime = _banTimeCtrl.text.trim();
    final durRe = RegExp(r'^(-1|[1-9][0-9]{0,7}[smhdw]?)$');

    if (maxRetry < 1 || maxRetry > 100) {
      setState(() => _error = 'Reintentos (maxretry) debe estar entre 1 y 100.');
      return;
    }
    if (!durRe.hasMatch(findTime)) {
      setState(() => _error = 'Ventana (findtime) inválida. Usa p. ej. 10m, 1h, 24h.');
      return;
    }
    if (!durRe.hasMatch(banTime)) {
      setState(() => _error = 'Tiempo de bloqueo (bantime) inválido. Usa p. ej. 1h, 24h, 7d o -1.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await widget.onSaveConfig(
        jail: _selectedJail,
        maxretry: maxRetry,
        findtime: findTime,
        bantime: banTime,
        ignoreip: _editIgnoreIp ? _ignoreIpCtrl.text.trim() : null,
      );
      if (!mounted) return;
      if (res.ok) {
        widget.onNotify?.call(
          'Fail2Ban [$_selectedJail] guardado: $maxRetry reintentos · ventana $findTime · bloqueo $banTime',
        );
        Navigator.of(context).pop();
      } else {
        setState(() {
          _saving = false;
          _error = res.stderr.trim().isNotEmpty
              ? res.stderr.trim()
              : (res.stdout.trim().isNotEmpty
                  ? res.stdout.trim()
                  : 'Error guardando configuración');
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.tune, color: Color(0xFF38BDF8)),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Configurar Fail2Ban · ${widget.serverName}'),
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _selectedJail,
                isDense: true,
                decoration: const InputDecoration(
                  labelText: 'Jaula (jail) a configurar',
                  border: OutlineInputBorder(),
                ),
                items: widget.jails
                    .map((j) => DropdownMenuItem(value: j, child: Text(j)))
                    .toList(),
                onChanged: (_loading || _saving)
                    ? null
                    : (v) {
                        if (v != null && v != _selectedJail) {
                          setState(() => _selectedJail = v);
                          _loadJail(v);
                        }
                      },
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                if (Fail2BanInstallerScript.recommendedProfileForJail(
                        _selectedJail) !=
                    null) ...[
                  Builder(
                    builder: (_) {
                      final rec = Fail2BanInstallerScript
                          .recommendedProfileForJail(_selectedJail)!;
                      final accent = rec.warnLongWindow
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF38BDF8);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  rec.warnLongWindow
                                      ? Icons.info_outline
                                      : Icons.verified_user_outlined,
                                  size: 16,
                                  color: accent,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Recomendado para [$_selectedJail]: ${rec.maxretry} intentos · ventana ${rec.findtime} · bloqueo ${rec.bantime}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: accent,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  onPressed: _saving
                                      ? null
                                      : () => setState(() {
                                            _maxRetryCtrl.text =
                                                '${rec.maxretry}';
                                            _findTimeCtrl.text = rec.findtime;
                                            _banTimeCtrl.text = rec.bantime;
                                          }),
                                  child: const Text(
                                    'Aplicar',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              rec.summary,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
                // Reintentos (maxretry)
                TextField(
                  controller: _maxRetryCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Reintentos antes de bloquear (maxretry)',
                    hintText: 'Ej.: 3',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final v in ['2', '3', '5', '10'])
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('$v intentos', style: const TextStyle(fontSize: 11)),
                        onPressed: _saving
                            ? null
                            : () => setState(() => _maxRetryCtrl.text = v),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                // Ventana de detección (findtime)
                TextField(
                  controller: _findTimeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Ventana de detección (findtime)',
                    helperText:
                        'Tiempo en el que se acumulan los reintentos (subir a 1h–24h bloquea ataques lentos).',
                    hintText: 'Ej.: 10m, 1h, 24h',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final v in ['10m', '30m', '1h', '6h', '24h'])
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(v, style: const TextStyle(fontSize: 11)),
                        onPressed: _saving
                            ? null
                            : () => setState(() => _findTimeCtrl.text = v),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                // Tiempo de bloqueo (bantime)
                TextField(
                  controller: _banTimeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tiempo de bloqueo (bantime)',
                    helperText:
                        'Duración del baneo (1h, 24h, 7d, 30d o -1 para permanente).',
                    hintText: 'Ej.: 2h, 24h, 7d',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final v in ['1h', '6h', '24h', '7d', '30d'])
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(v, style: const TextStyle(fontSize: 11)),
                        onPressed: _saving
                            ? null
                            : () => setState(() => _banTimeCtrl.text = v),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Personalizar lista blanca (ignoreip) en esta jail'),
                  subtitle: const Text(
                    '127.0.0.1/8, ::1 y tu IP SSH actual se protegen siempre automáticamente.',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: _editIgnoreIp,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _editIgnoreIp = v),
                ),
                if (_editIgnoreIp) ...[
                  const SizedBox(height: 6),
                  TextField(
                    controller: _ignoreIpCtrl,
                    decoration: const InputDecoration(
                      labelText: 'IPs / CIDR excluidos (separados por espacio)',
                      hintText: '127.0.0.1/8 ::1 203.0.113.10',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  'Se guarda en /etc/fail2ban/jail.local con copia de seguridad previa, validación (fail2ban-client -t) y recarga inmediata.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: (_loading || _saving) ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined, size: 16),
          label: Text(_saving ? 'Guardando…' : 'Guardar y recargar'),
        ),
      ],
    );
  }
}
