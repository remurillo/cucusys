import 'package:flutter/material.dart';

class BatchUpdateCandidate {
  const BatchUpdateCandidate({
    required this.id,
    required this.name,
    required this.host,
    required this.pendingUpdates,
    required this.hasUpdatesAlert,
    required this.isOnline,
    required this.isPaused,
    this.autoUpdateWindow,
  });

  final String id;
  final String name;
  final String host;
  final int pendingUpdates;
  final bool hasUpdatesAlert;
  final bool isOnline;
  final bool isPaused;
  final String? autoUpdateWindow;

  bool get isEligible => isOnline && !isPaused && pendingUpdates > 0;
}

enum _BatchUpdateScope { alertsOnly, allPending }

enum _BatchItemState { idle, queued, running, success, error }

/// Diálogo global para actualizar en lote servidores con aviso de actualizaciones
/// o TODOS los servidores que tengan cualquier actualización pendiente (aunque
/// estén por debajo del umbral de aviso).
Future<void> showBatchUpdatesDialog(
  BuildContext context, {
  required List<BatchUpdateCandidate> candidates,
  required int warningThreshold,
  required Future<({bool ok, String message})> Function(String serverId)
      onApplyServer,
  Future<void> Function()? onAllDone,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BatchUpdatesDialog(
      candidates: candidates,
      warningThreshold: warningThreshold,
      onApplyServer: onApplyServer,
      onAllDone: onAllDone,
    ),
  );
}

class _BatchUpdatesDialog extends StatefulWidget {
  const _BatchUpdatesDialog({
    required this.candidates,
    required this.warningThreshold,
    required this.onApplyServer,
    this.onAllDone,
  });

  final List<BatchUpdateCandidate> candidates;
  final int warningThreshold;
  final Future<({bool ok, String message})> Function(String serverId)
      onApplyServer;
  final Future<void> Function()? onAllDone;

  @override
  State<_BatchUpdatesDialog> createState() => _BatchUpdatesDialogState();
}

class _BatchUpdatesDialogState extends State<_BatchUpdatesDialog> {
  late _BatchUpdateScope _scope;
  final Set<String> _selectedIds = <String>{};
  final Map<String, _BatchItemState> _states = <String, _BatchItemState>{};
  final Map<String, String> _messages = <String, String>{};
  bool _running = false;
  bool _finished = false;

  List<BatchUpdateCandidate> get _eligibleWithAlerts => widget.candidates
      .where((c) => c.isEligible && c.hasUpdatesAlert)
      .toList();

  List<BatchUpdateCandidate> get _eligibleAllPending =>
      widget.candidates.where((c) => c.isEligible).toList();

  List<BatchUpdateCandidate> get _visibleCandidates =>
      _scope == _BatchUpdateScope.alertsOnly
          ? _eligibleWithAlerts
          : _eligibleAllPending;

  @override
  void initState() {
    super.initState();
    _scope = _eligibleWithAlerts.isNotEmpty
        ? _BatchUpdateScope.alertsOnly
        : _BatchUpdateScope.allPending;
    _selectAllForScope();
  }

  void _selectAllForScope() {
    _selectedIds
      ..clear()
      ..addAll(_visibleCandidates.map((c) => c.id));
  }

  Future<void> _startBatch() async {
    final targets =
        _visibleCandidates.where((c) => _selectedIds.contains(c.id)).toList();
    if (targets.isEmpty || _running) return;
    setState(() {
      _running = true;
      _finished = false;
      _states.clear();
      _messages.clear();
      for (final t in targets) {
        _states[t.id] = _BatchItemState.queued;
      }
    });

    for (final t in targets) {
      if (!mounted) return;
      setState(() => _states[t.id] = _BatchItemState.running);
      try {
        final res = await widget.onApplyServer(t.id);
        if (!mounted) return;
        setState(() {
          _states[t.id] =
              res.ok ? _BatchItemState.success : _BatchItemState.error;
          _messages[t.id] = res.message;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _states[t.id] = _BatchItemState.error;
          _messages[t.id] = e.toString();
        });
      }
    }

    if (widget.onAllDone != null) {
      try {
        await widget.onAllDone!();
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _running = false;
        _finished = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final alertsCount = _eligibleWithAlerts.length;
    final allCount = _eligibleAllPending.length;
    final visible = _visibleCandidates;
    final selectedCount =
        visible.where((c) => _selectedIds.contains(c.id)).length;
    final okCount =
        _states.values.where((s) => s == _BatchItemState.success).length;
    final errCount =
        _states.values.where((s) => s == _BatchItemState.error).length;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.system_update_alt, color: Color(0xFF10B981)),
          const SizedBox(width: 10),
          const Expanded(
            child: Text('Actualización global de servidores'),
          ),
          if (_finished)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (errCount == 0
                        ? const Color(0xFF10B981)
                        : const Color(0xFFF59E0B))
                    .withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$okCount OK${errCount > 0 ? ' · $errCount error(es)' : ''}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: errCount == 0
                      ? const Color(0xFF10B981)
                      : const Color(0xFFF59E0B),
                ),
              ),
            ),
        ],
      ),
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Elige qué servidores deseas actualizar en lote (no reinicia máquinas automáticamente):',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  selected: _scope == _BatchUpdateScope.alertsOnly,
                  onSelected: _running
                      ? null
                      : (_) => setState(() {
                            _scope = _BatchUpdateScope.alertsOnly;
                            _selectAllForScope();
                          }),
                  avatar: const Icon(Icons.warning_amber_rounded, size: 15),
                  label: Text(
                    'Solo con aviso${widget.warningThreshold > 0 ? ' (> ${widget.warningThreshold})' : ''} ($alertsCount)',
                  ),
                ),
                ChoiceChip(
                  selected: _scope == _BatchUpdateScope.allPending,
                  onSelected: _running
                      ? null
                      : (_) => setState(() {
                            _scope = _BatchUpdateScope.allPending;
                            _selectAllForScope();
                          }),
                  avatar: const Icon(Icons.done_all, size: 15),
                  label: Text(
                    'Todos con pendientes ≥ 1 ($allCount)',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (visible.isEmpty)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _scope == _BatchUpdateScope.alertsOnly
                      ? 'Ningún servidor online supera el aviso de actualizaciones ahora mismo. Puedes cambiar a "Todos con pendientes ≥ 1" si quieres actualizar también los que están por debajo del umbral.'
                      : 'Todos los servidores online están al día (0 actualizaciones pendientes).',
                  style: const TextStyle(fontSize: 12.5),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final srv = visible[i];
                    final checked = _selectedIds.contains(srv.id);
                    final st = _states[srv.id] ?? _BatchItemState.idle;
                    final msg = _messages[srv.id];
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: st == _BatchItemState.success
                              ? const Color(0xFF10B981).withValues(alpha: 0.45)
                              : (st == _BatchItemState.error
                                  ? const Color(0xFFEF4444)
                                      .withValues(alpha: 0.45)
                                  : Colors.white.withValues(alpha: 0.09)),
                        ),
                      ),
                      child: Row(
                        children: [
                          Checkbox(
                            value: checked,
                            onChanged: _running
                                ? null
                                : (v) => setState(() {
                                      if (v == true) {
                                        _selectedIds.add(srv.id);
                                      } else {
                                        _selectedIds.remove(srv.id);
                                      }
                                    }),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        srv.name,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      srv.host,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Colors.white54,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                    if (srv.autoUpdateWindow != null) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF38BDF8)
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          'Auto ${srv.autoUpdateWindow}',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            color: Color(0xFF38BDF8),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                if (msg != null && msg.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      msg,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: st == _BatchItemState.error
                                            ? const Color(0xFFFCA5A5)
                                            : const Color(0xFF6EE7B7),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: (srv.hasUpdatesAlert
                                      ? const Color(0xFFF59E0B)
                                      : const Color(0xFF38BDF8))
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              '${srv.pendingUpdates} disp.',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: srv.hasUpdatesAlert
                                    ? const Color(0xFFF59E0B)
                                    : const Color(0xFF38BDF8),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _buildStateBadge(st),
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
          onPressed: _running ? null : () => Navigator.of(context).pop(),
          child: Text(_finished ? 'Cerrar' : 'Cancelar'),
        ),
        if (!_finished)
          FilledButton.icon(
            onPressed: (_running || selectedCount == 0) ? null : _startBatch,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
            ),
            icon: _running
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.system_update_alt, size: 16),
            label: Text(
              _running
                  ? 'Actualizando…'
                  : 'Actualizar $selectedCount servidor(es)',
            ),
          ),
      ],
    );
  }

  Widget _buildStateBadge(_BatchItemState st) {
    return switch (st) {
      _BatchItemState.idle => const SizedBox(width: 18),
      _BatchItemState.queued => const Icon(
          Icons.schedule,
          size: 16,
          color: Colors.white54,
        ),
      _BatchItemState.running => const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      _BatchItemState.success => const Icon(
          Icons.check_circle,
          size: 18,
          color: Color(0xFF10B981),
        ),
      _BatchItemState.error => const Icon(
          Icons.error_outline,
          size: 18,
          color: Color(0xFFEF4444),
        ),
    };
  }
}
