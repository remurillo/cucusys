import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/server_metrics.dart';
import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

/// Diálogo interactivo para aplicar las actualizaciones pendientes de un servidor
/// con un clic, mostrando el progreso en tiempo real y refrescando métricas al terminar.
class ApplyUpdatesDialog extends StatefulWidget {
  const ApplyUpdatesDialog({
    super.key,
    required this.controller,
    required this.server,
    this.metrics,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final ServerMetrics? metrics;

  @override
  State<ApplyUpdatesDialog> createState() => _ApplyUpdatesDialogState();
}

class _ApplyUpdatesDialogState extends State<ApplyUpdatesDialog> {
  final List<String> _lines = [];
  final ScrollController _scrollCtrl = ScrollController();
  StreamSubscription<String>? _sub;

  bool _started = false;
  bool _running = false;
  bool? _success;
  int? _exitCode;
  String? _errorMsg;

  @override
  void dispose() {
    _sub?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      }
    });
  }

  void _startUpgrade() {
    setState(() {
      _started = true;
      _running = true;
      _success = null;
      _exitCode = null;
      _errorMsg = null;
      _lines.clear();
      _lines.add(
        '[CucuSys] Conectando a ${widget.server.name} (${widget.server.host})…',
      );
    });

    int? parsedExit;
    final stream = widget.controller.streamSystemUpgrade(widget.server.id);
    _sub = stream.listen(
      (line) {
        if (!mounted) return;
        if (line.startsWith('CUCUSYS_UPGRADE_EXIT:')) {
          parsedExit = int.tryParse(line.substring(21).trim());
          return;
        }
        setState(() {
          _lines.add(line);
        });
        _scrollToBottom();
      },
      onError: (Object err) {
        if (!mounted) return;
        setState(() {
          _running = false;
          _success = false;
          _errorMsg = err.toString().replaceFirst('Exception: ', '').trim();
          _lines.add('[CucuSys ERROR] $_errorMsg');
        });
        widget.controller.onSystemUpgradeCompleted(
          widget.server.id,
          success: false,
          exitCode: parsedExit,
        );
        _scrollToBottom();
      },
      onDone: () {
        if (!mounted) return;
        final ok = parsedExit == null || parsedExit == 0;
        setState(() {
          _running = false;
          _exitCode = parsedExit ?? 0;
          _success = ok;
          _lines.add(
            ok
                ? '[CucuSys] Actualización completada correctamente. Refrescando métricas…'
                : '[CucuSys] La actualización terminó con código de salida $_exitCode.',
          );
        });
        widget.controller.onSystemUpgradeCompleted(
          widget.server.id,
          success: ok,
          exitCode: _exitCode,
        );
        _scrollToBottom();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.metrics ??
        widget.controller.runtimeFor(widget.server.id).metrics;
    final count = m?.updatesAvailable;
    final pkgList = m != null
        ? (m.notableUpdatePackages.isNotEmpty
            ? m.notableUpdatePackages
            : m.sampleUpdatePackages)
        : const <String>[];

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            Icons.system_update_alt,
            size: 20,
            color: _success == false ? NocPalette.red : NocPalette.cyan,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Actualizar sistema · ${widget.server.name}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_lines.isNotEmpty)
            IconButton(
              tooltip: 'Copiar salida',
              icon: const Icon(Icons.copy_outlined, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _lines.join('\n')));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Salida copiada al portapapeles'),
                  ),
                );
              },
            ),
        ],
      ),
      content: SizedBox(
        width: 760,
        height: _started ? 460 : null,
        child: !_started
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: NocPalette.cyan.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: NocPalette.cyan.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          count != null
                              ? 'Se aplicarán $count actualización(es) pendiente(s) en ${widget.server.name} (${widget.server.host}).'
                              : 'Se aplicarán las actualizaciones pendientes en ${widget.server.name} (${widget.server.host}).',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Se ejecutará una actualización no interactiva segura (apt-get update && apt-get -y upgrade conservando tus archivos de configuración actuales, o dnf/yum/zypper/pacman según la distribución). No reinicia el servidor automáticamente.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (pkgList.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Paquetes pendientes destacados:',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: pkgList
                          .map(
                            (pkg) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                              child: Text(
                                pkg,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  if (widget.server.username != 'root' &&
                      !widget.server.useSudo) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: NocPalette.amber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: NocPalette.amber.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 17,
                            color: NocPalette.amber,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Este perfil no usa root ni tiene activado "Usar sudo". Si falla por permisos, activa sudo en la configuración del servidor.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (_running) ...[
                        const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Aplicando actualizaciones en tiempo real…',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: NocPalette.cyan,
                          ),
                        ),
                      ] else if (_success == true) ...[
                        const Icon(
                          Icons.check_circle_outline,
                          size: 17,
                          color: NocPalette.green,
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'Actualizaciones aplicadas correctamente',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: NocPalette.green,
                          ),
                        ),
                      ] else ...[
                        const Icon(
                          Icons.error_outline,
                          size: 17,
                          color: NocPalette.red,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _errorMsg ??
                                'Error aplicando actualizaciones (código $_exitCode)',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: NocPalette.red,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D1117),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.1),
                        ),
                      ),
                      child: SingleChildScrollView(
                        controller: _scrollCtrl,
                        child: SelectableText(
                          _lines.join('\n'),
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: Color(0xFFE6EDF3),
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        if (!_started) ...[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: _startUpgrade,
            icon: const Icon(Icons.system_update_alt, size: 17),
            label: const Text('Aplicar actualizaciones'),
          ),
        ] else ...[
          if (_running)
            TextButton.icon(
              onPressed: () {
                _sub?.cancel();
                setState(() {
                  _running = false;
                  _success = false;
                  _lines.add('[CucuSys] Proceso cancelado desde el cliente.');
                });
              },
              icon: const Icon(Icons.stop, size: 16),
              label: const Text('Detener vista'),
            ),
          FilledButton(
            onPressed: _running ? null : () => Navigator.of(context).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ],
    );
  }
}
