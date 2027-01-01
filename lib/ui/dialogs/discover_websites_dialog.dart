import 'package:flutter/material.dart';

import '../../models/monitoring_models.dart';
import '../../models/server_metrics.dart';
import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';
import 'monitoring_editor_widgets.dart';

/// Asistente interactivo para revisar las webs descubiertas en un VPS
/// (Nginx, Apache, Caddy y Let's Encrypt), probar en vivo cuáles responden 200 OK,
/// ajustar rutas (p. ej. `/healthz`) y añadir únicamente las deseadas.
class DiscoverWebsitesDialog extends StatefulWidget {
  const DiscoverWebsitesDialog({
    super.key,
    required this.controller,
    required this.server,
    required this.candidates,
    required this.alreadyMonitoredHosts,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final List<DiscoveredWebsite> candidates;
  final Set<String> alreadyMonitoredHosts;

  @override
  State<DiscoverWebsitesDialog> createState() => _DiscoverWebsitesDialogState();
}

class _DiscoverWebsitesDialogState extends State<DiscoverWebsitesDialog> {
  late final List<TextEditingController> _urlCtrls;
  late final List<bool> _selected;
  final Map<int, HealthCheckResult> _probeResults = {};
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _urlCtrls = widget.candidates
        .map((s) => TextEditingController(text: s.url))
        .toList();
    _selected = widget.candidates
        .map((s) => !widget.alreadyMonitoredHosts.contains(s.domain.toLowerCase()))
        .toList();
  }

  @override
  void dispose() {
    for (final c in _urlCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _probeAll() async {
    setState(() {
      _probing = true;
      _probeResults.clear();
    });
    try {
      final futures = <Future<void>>[];
      for (int i = 0; i < widget.candidates.length; i++) {
        final idx = i;
        final site = widget.candidates[idx];
        final url = _urlCtrls[idx].text.trim();
        if (url.isEmpty) continue;
        futures.add(() async {
          final rule = HealthCheckRule(
            id: 'probe_${site.domain}',
            name: site.domain,
            type: HealthCheckType.http,
            target: url,
            expectedStatusCodes: const [200],
            followRedirects: true,
            timeoutSeconds: 6,
          );
          final res = await widget.controller.probeHealthCheck(
            widget.server.id,
            rule,
          );
          if (!mounted) return;
          setState(() {
            _probeResults[idx] = res;
            // Si la prueba falla (ej. 404 en un relay o cert de otro host), desmarcar por defecto
            // para evitar falsos positivos (el usuario siempre puede marcarla manualmente o editar la URL).
            if (!res.status.isOk &&
                !widget.alreadyMonitoredHosts
                    .contains(site.domain.toLowerCase())) {
              _selected[idx] = false;
            }
          });
        }());
      }
      await Future.wait(futures);
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  void _confirm() {
    final chosen = <HealthCheckRule>[];
    for (int i = 0; i < widget.candidates.length; i++) {
      if (!_selected[i]) continue;
      final url = _urlCtrls[i].text.trim();
      if (url.isEmpty) continue;
      final site = widget.candidates[i];
      chosen.add(
        HealthCheckRule(
          id: generateId('hc'),
          name: site.domain,
          type: HealthCheckType.http,
          target: url,
          expectedStatusCodes: const [200],
          followRedirects: true,
          timeoutSeconds: 8,
          tlsWarningDays: 20,
          tlsCriticalDays: 7,
          enabled: true,
        ),
      );
    }
    Navigator.of(context).pop(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final selectedCount = _selected.where((v) => v).length;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.travel_explore, size: 20, color: NocPalette.cyan),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Webs detectadas en ${widget.server.name}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: _probing || widget.candidates.isEmpty ? null : _probeAll,
            icon: _probing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow, size: 17),
            label: Text(_probing ? 'Probando…' : 'Probar todas ahora'),
          ),
        ],
      ),
      content: SizedBox(
        width: 740,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: NocPalette.cyan.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: NocPalette.cyan.withValues(alpha: 0.3),
                ),
              ),
              child: const Text(
                'Se muestran los dominios encontrados en Nginx, Apache, Caddy y Let\'s Encrypt (excluyendo subdominios técnicos como autoconfig/autodiscover). Pulsa "Probar todas ahora" para comprobar cuáles responden 200 OK o edita la ruta (p. ej. añadir /healthz) antes de monitorizarlas.',
                style: TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: widget.candidates.isEmpty
                  ? const Center(
                      child: Text(
                        'No se han detectado dominios web en este servidor.\nPuedes añadir cualquier URL manualmente desde "+ Añadir URL".',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      itemCount: widget.candidates.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final site = widget.candidates[index];
                        final already = widget.alreadyMonitoredHosts
                            .contains(site.domain.toLowerCase());
                        final probe = _probeResults[index];

                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: probe != null
                                  ? severityColor(probe.status)
                                      .withValues(alpha: 0.45)
                                  : Colors.white.withValues(alpha: 0.1),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Checkbox(
                                value: _selected[index],
                                onChanged: already
                                    ? null
                                    : (v) => setState(
                                          () => _selected[index] = v ?? false,
                                        ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          site.domain,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: NocPalette.cyan
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            site.sources.join(' + '),
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color: NocPalette.cyan,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (already) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: NocPalette.green
                                                  .withValues(alpha: 0.16),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: const Text(
                                              'Ya monitorizada',
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: NocPalette.green,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    TextField(
                                      controller: _urlCtrls[index],
                                      enabled: !already,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 12,
                                      ),
                                      decoration: const InputDecoration(
                                        labelText: 'URL a comprobar',
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                    if (probe != null) ...[
                                      const SizedBox(height: 5),
                                      Row(
                                        children: [
                                          Icon(
                                            probe.status.isOk
                                                ? Icons.check_circle_outline
                                                : Icons.error_outline,
                                            size: 14,
                                            color: severityColor(probe.status),
                                          ),
                                          const SizedBox(width: 5),
                                          Expanded(
                                            child: Text(
                                              probe.detailSummary,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color:
                                                    severityColor(probe.status),
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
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
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton(
          onPressed: widget.candidates.isEmpty
              ? null
              : () {
                  final allSelected = _selected.every((v) => v);
                  setState(() {
                    for (int i = 0; i < _selected.length; i++) {
                      final already = widget.alreadyMonitoredHosts
                          .contains(widget.candidates[i].domain.toLowerCase());
                      if (!already) _selected[i] = !allSelected;
                    }
                  });
                },
          child: const Text('Marcar / Desmarcar todas'),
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
              onPressed: selectedCount == 0 ? null : _confirm,
              icon: const Icon(Icons.add_task, size: 17),
              label: Text('Monitorizar ($selectedCount)'),
            ),
          ],
        ),
      ],
    );
  }
}
