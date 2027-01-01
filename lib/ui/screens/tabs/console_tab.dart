import 'package:flutter/material.dart';

import '../../../models/server_profile.dart';
import '../../../state/cucusys_controller.dart';

class ConsoleTab extends StatefulWidget {
  const ConsoleTab({
    super.key,
    required this.controller,
    required this.server,
  });

  final CucuSysController controller;
  final ServerProfile server;

  @override
  State<ConsoleTab> createState() => _ConsoleTabState();
}

class _ConsoleTabState extends State<ConsoleTab> {
  final _cmdCtrl = TextEditingController();
  final List<_ConsoleEntry> _history = [];
  bool _running = false;
  bool _withSudo = false;

  static const _builtInShortcuts = [
    ('Puertos escuchando', 'ss -tulnp 2>/dev/null || netstat -tulnp'),
    ('Procesos top CPU', 'ps aux --sort=-%cpu | head -n 15'),
    ('Procesos top RAM', 'ps aux --sort=-%mem | head -n 15'),
    ('Últimos accesos SSH', 'last -n 15'),
    ('Espacio en discos', 'df -h'),
    ('Errores dmesg', 'dmesg -T --level=err,crit,alert,emerg 2>/dev/null | tail -n 40'),
  ];

  @override
  void dispose() {
    _cmdCtrl.dispose();
    super.dispose();
  }

  Future<void> _execute(String command, {bool? forceSudo}) async {
    final trimmed = command.trim();
    if (trimmed.isEmpty || _running) return;
    setState(() => _running = true);

    try {
      final res = await widget.controller.runAdHocCommand(
        widget.server.id,
        trimmed,
        withSudo: forceSudo ?? _withSudo,
      );
      if (!mounted) return;
      setState(() {
        _history.insert(
          0,
          _ConsoleEntry(
            command: trimmed,
            stdout: res.stdout,
            stderr: res.stderr,
            exitCode: res.exitCode,
            latencyMs: res.latencyMs,
          ),
        );
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _history.insert(
          0,
          _ConsoleEntry(
            command: trimmed,
            stdout: '',
            stderr: e.toString().replaceFirst('Exception: ', ''),
            exitCode: -1,
            latencyMs: 0,
          ),
        );
        _running = false;
      });
    }
  }

  Future<void> _addQuickCommandDialog() async {
    final labelCtrl = TextEditingController();
    final cmdCtrl = TextEditingController();
    final created = await showDialog<QuickCommand>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nuevo comando rápido'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: labelCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nombre del botón',
                  hintText: 'Ej. Ver cola mail, Reiniciar bot...',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: cmdCtrl,
                decoration: const InputDecoration(
                  labelText: 'Comando Linux',
                  hintText: 'Ej. tail -n 50 /var/log/nginx/error.log',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (labelCtrl.text.trim().isEmpty ||
                  cmdCtrl.text.trim().isEmpty) {
                return;
              }
              Navigator.of(ctx).pop(
                QuickCommand(
                  id: generateId('cmd'),
                  label: labelCtrl.text.trim(),
                  command: cmdCtrl.text.trim(),
                ),
              );
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    labelCtrl.dispose();
    cmdCtrl.dispose();
    if (created != null) {
      await widget.controller.addQuickCommand(widget.server.id, created);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'Comandos rápidos',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const Spacer(),
              if (widget.controller.canAdminister)
                TextButton.icon(
                  onPressed: _addQuickCommandDialog,
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Añadir comando propio'),
                ),
              if (widget.controller.isLocalMode) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () =>
                      widget.controller.openSystemTerminal(widget.server.id),
                  icon: const Icon(Icons.terminal, size: 17),
                  label: const Text('Terminal interactiva SSH'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final item in _builtInShortcuts)
                ActionChip(
                  label: Text(item.$1),
                  onPressed: (_running || !widget.controller.canAdminister)
                      ? null
                      : () => _execute(item.$2),
                ),
              for (final custom in widget.server.quickCommands)
                InputChip(
                  avatar: const Icon(Icons.bolt, size: 15),
                  label: Text(custom.label),
                  onPressed: (_running || !widget.controller.canAdminister)
                      ? null
                      : () => _execute(custom.command),
                  onDeleted: widget.controller.canAdminister
                      ? () => widget.controller
                          .removeQuickCommand(widget.server.id, custom.id)
                      : null,
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cmdCtrl,
                  enabled: widget.controller.canAdminister,
                  style: const TextStyle(fontFamily: 'monospace'),
                  onSubmitted: (v) {
                    if (!widget.controller.canAdminister) return;
                    _execute(v);
                    _cmdCtrl.clear();
                  },
                  decoration: InputDecoration(
                    prefixText: '${widget.server.username}@${widget.server.host}\$ ',
                    hintText: widget.controller.canAdminister
                        ? 'Escribe un comando remoto y pulsa Enter…'
                        : 'Solo lectura (requiere token ADMIN para ejecutar comandos)',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('sudo'),
                selected: _withSudo,
                onSelected: widget.controller.canAdminister
                    ? (v) => setState(() => _withSudo = v)
                    : null,
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: (_running || !widget.controller.canAdminister)
                    ? null
                    : () {
                        final text = _cmdCtrl.text;
                        _cmdCtrl.clear();
                        _execute(text);
                      },
                icon: _running
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow, size: 18),
                label: const Text('Ejecutar'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1117),
                borderRadius: BorderRadius.circular(10),
              ),
              child: _history.isEmpty
                  ? const Center(
                      child: Text(
                        'Ejecuta un comando rápido o escribe cualquier comando Linux arriba.',
                        style: TextStyle(color: Color(0xFF8B949E)),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _history.length,
                      separatorBuilder: (_, _) =>
                          const Divider(color: Color(0xFF30363D)),
                      itemBuilder: (context, index) {
                        final item = _history[index];
                        final ok = item.exitCode == 0;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '\$ ${item.command}',
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      color: Color(0xFF58A6FF),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                                Text(
                                  'exit ${item.exitCode} · ${item.latencyMs}ms',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: ok
                                        ? const Color(0xFF3FB950)
                                        : const Color(0xFFF85149),
                                  ),
                                ),
                              ],
                            ),
                            if (item.stdout.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              SelectableText(
                                item.stdout.trimRight(),
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: Color(0xFFE6EDF3),
                                  height: 1.35,
                                ),
                              ),
                            ],
                            if (item.stderr.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              SelectableText(
                                item.stderr.trimRight(),
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: Color(0xFFF85149),
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConsoleEntry {
  const _ConsoleEntry({
    required this.command,
    required this.stdout,
    required this.stderr,
    required this.exitCode,
    required this.latencyMs,
  });

  final String command;
  final String stdout;
  final String stderr;
  final int exitCode;
  final int latencyMs;
}
