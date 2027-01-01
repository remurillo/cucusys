import 'package:flutter/material.dart';

import '../../../models/server_profile.dart';
import '../../../models/systemd_service.dart';
import '../../../state/cucusys_controller.dart';
import '../../widgets/metric_widgets.dart';

enum _ServiceFilter { all, pinned, active, failed }

class ServicesTab extends StatefulWidget {
  const ServicesTab({
    super.key,
    required this.controller,
    required this.server,
  });

  final CucuSysController controller;
  final ServerProfile server;

  @override
  State<ServicesTab> createState() => _ServicesTabState();
}

class _ServicesTabState extends State<ServicesTab> {
  final _searchCtrl = TextEditingController();
  _ServiceFilter _filter = _ServiceFilter.all;
  String? _busyUnit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final st = widget.controller.runtimeFor(widget.server.id);
      if (st.services.isEmpty && !st.servicesLoading) {
        widget.controller.loadServices(widget.server.id);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ServicesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id) {
      final st = widget.controller.runtimeFor(widget.server.id);
      if (st.services.isEmpty && !st.servicesLoading) {
        widget.controller.loadServices(widget.server.id);
      }
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAction(SystemdService svc, String action) async {
    setState(() => _busyUnit = svc.unit);
    try {
      final res = await widget.controller
          .controlService(widget.server.id, svc.unit, action);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.isSuccess
                ? 'Acción "$action" ejecutada en ${svc.shortName}.'
                : 'Error en ${svc.shortName}: ${res.stderr.trim()}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyUnit = null);
    }
  }

  void _openLogs(SystemdService svc) {
    showDialog<void>(
      context: context,
      builder: (_) => LogViewerDialog(
        title: 'Logs de ${svc.unit} (${widget.server.name})',
        loader: () => widget.controller
            .fetchServiceLogs(widget.server.id, svc.unit),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.controller.runtimeFor(widget.server.id);
    final pinnedSet = widget.server.pinnedServices.toSet();
    final q = _searchCtrl.text.trim().toLowerCase();

    final filtered = runtime.services.where((s) {
      final isPinned = pinnedSet.contains(s.shortName) || pinnedSet.contains(s.unit);
      switch (_filter) {
        case _ServiceFilter.pinned:
          if (!isPinned) return false;
          break;
        case _ServiceFilter.active:
          if (!s.isActive) return false;
          break;
        case _ServiceFilter.failed:
          if (!s.isFailed) return false;
          break;
        case _ServiceFilter.all:
          break;
      }
      if (q.isEmpty) return true;
      return s.unit.toLowerCase().contains(q) ||
          s.description.toLowerCase().contains(q);
    }).toList();

    filtered.sort((a, b) {
      final pa = pinnedSet.contains(a.shortName) || pinnedSet.contains(a.unit);
      final pb = pinnedSet.contains(b.shortName) || pinnedSet.contains(b.unit);
      if (pa != pb) return pa ? -1 : 1;
      if (a.isFailed != b.isFailed) return a.isFailed ? -1 : 1;
      return a.shortName.compareTo(b.shortName);
    });

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Filtrar servicios systemd (ej. nginx, apache2, postfix, emby…)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SegmentedButton<_ServiceFilter>(
                segments: const [
                  ButtonSegment(value: _ServiceFilter.all, label: Text('Todos')),
                  ButtonSegment(value: _ServiceFilter.pinned, label: Text('Fijados')),
                  ButtonSegment(value: _ServiceFilter.active, label: Text('Activos')),
                  ButtonSegment(value: _ServiceFilter.failed, label: Text('Fallidos')),
                ],
                selected: {_filter},
                onSelectionChanged: (s) => setState(() => _filter = s.first),
              ),
              const SizedBox(width: 10),
              IconButton.filledTonal(
                tooltip: 'Recargar servicios',
                onPressed: runtime.servicesLoading
                    ? null
                    : () => widget.controller.loadServices(widget.server.id),
                icon: runtime.servicesLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (runtime.servicesError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                runtime.servicesError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: runtime.servicesLoading && runtime.services.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(
                        child: Text('No hay servicios que coincidan con el filtro.'),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final svc = filtered[index];
                          final isPinned = pinnedSet.contains(svc.shortName) ||
                              pinnedSet.contains(svc.unit);
                          final isBusy = _busyUnit == svc.unit;
                          final badgeColor = svc.isFailed
                              ? const Color(0xFFEF4444)
                              : (svc.isActive
                                  ? const Color(0xFF10B981)
                                  : Colors.grey);

                          final canAdmin = widget.controller.canAdminister;
                          return ListTile(
                            dense: true,
                            leading: IconButton(
                              tooltip: !canAdmin
                                  ? 'Solo lectura (rol monitor)'
                                  : (isPinned
                                      ? 'Quitar de fijados'
                                      : 'Fijar servicio'),
                              icon: Icon(
                                isPinned ? Icons.star : Icons.star_border,
                                color: isPinned ? const Color(0xFFF59E0B) : null,
                                size: 20,
                              ),
                              onPressed: canAdmin
                                  ? () => widget.controller.togglePinService(
                                        widget.server.id,
                                        svc.unit,
                                      )
                                  : null,
                            ),
                            title: Row(
                              children: [
                                Text(
                                  svc.shortName,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeColor.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${svc.activeState}/${svc.subState}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: badgeColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              svc.description,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: !canAdmin
                                ? const Text(
                                    'Solo lectura',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white38,
                                    ),
                                  )
                                : (isBusy
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Wrap(
                                        spacing: 4,
                                        children: [
                                          if (!svc.isActive)
                                            IconButton(
                                              tooltip: 'Iniciar',
                                              icon: const Icon(
                                                Icons.play_arrow,
                                                color: Color(0xFF10B981),
                                                size: 20,
                                              ),
                                              onPressed: () =>
                                                  _runAction(svc, 'start'),
                                            ),
                                          if (svc.isActive)
                                            IconButton(
                                              tooltip: 'Detener',
                                              icon: const Icon(
                                                Icons.stop,
                                                color: Color(0xFFEF4444),
                                                size: 20,
                                              ),
                                              onPressed: () =>
                                                  _runAction(svc, 'stop'),
                                            ),
                                          IconButton(
                                            tooltip: 'Reiniciar',
                                            icon: const Icon(
                                              Icons.restart_alt,
                                              size: 20,
                                            ),
                                            onPressed: () =>
                                                _runAction(svc, 'restart'),
                                          ),
                                          IconButton(
                                            tooltip: 'Ver logs (journalctl)',
                                            icon: const Icon(
                                              Icons.article_outlined,
                                              size: 19,
                                            ),
                                            onPressed: () => _openLogs(svc),
                                          ),
                                        ],
                                      )),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
