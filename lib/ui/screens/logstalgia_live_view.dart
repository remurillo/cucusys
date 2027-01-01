import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../modules/builtins/fail2ban_module.dart';
import '../../modules/builtins/logstalgia_module.dart';
import '../../state/cucusys_controller.dart';
import '../../utils/formatters.dart';
import '../widgets/noc_chrome.dart';

class LogstalgiaLiveView extends StatefulWidget {
  const LogstalgiaLiveView({
    super.key,
    required this.controller,
    this.initialServerId,
    this.initialLogPath,
    required this.onBack,
  });

  final CucuSysController controller;
  final String? initialServerId;
  final String? initialLogPath;
  final VoidCallback onBack;

  @override
  State<LogstalgiaLiveView> createState() => _LogstalgiaLiveViewState();
}

class _LogstalgiaLiveViewState extends State<LogstalgiaLiveView>
    with SingleTickerProviderStateMixin {
  static const String _allWebLogsValue = '__all_web_logs__';
  static final RegExp _tailHeaderRe = RegExp(r'^==>\s+(.+?)\s+<==$');

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  String? _serverId;
  String _selectedLog = '/var/log/nginx/access.log';
  bool _userPickedLog = false;
  bool _refreshingLogs = false;
  bool _isMultiLogStream = false;
  String? _activeStreamFile;

  final Map<String, List<String>> _customLogsByServer = {};
  final _customLogCtrl = TextEditingController();
  final _filterCtrl = TextEditingController();

  StreamSubscription<String>? _streamSub;
  bool _running = false;
  bool _paused = false;
  bool _externalAvailable = false;
  double _speedMultiplier = 1.0;
  String? _streamError;

  final List<_TrafficBall> _balls = [];
  final List<_SparkBurst> _sparks = [];
  final Map<String, _LaneNode> _sourceLanes = {};
  final Map<String, _LaneNode> _targetLanes = {};
  final List<LogTrafficEvent> _recentEvents = [];

  double _paddleY = 0.5; // 0..1
  double _paddleTargetY = 0.5;
  double _paddleFlash = 0.0;

  int _totalEvents = 0;
  int _count2xx = 0;
  int _count3xx = 0;
  int _count4xx = 0;
  int _count5xx = 0;
  final List<DateTime> _recentTimestamps = [];

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    widget.controller.addListener(_onControllerChanged);
    _initServerSelection();
    _checkExternalBinary();
  }

  @override
  void didUpdateWidget(covariant LogstalgiaLiveView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (widget.initialLogPath != null &&
        widget.initialLogPath != oldWidget.initialLogPath &&
        widget.initialLogPath!.trim().isNotEmpty) {
      _selectCustomOrKnownLog(widget.initialLogPath!.trim());
    }
  }

  void _onControllerChanged() {
    if (!mounted || _serverId == null) return;
    final sources = _sourcesForCurrentServer();
    if (!_userPickedLog &&
        _selectedLog != _allWebLogsValue &&
        sources.isNotEmpty &&
        !sources.any((s) => s.path == _selectedLog)) {
      _selectedLog = sources.first.path;
      _customLogCtrl.text = _selectedLog;
      _startStream();
    } else {
      setState(() {});
    }
  }

  Future<void> _checkExternalBinary() async {
    final ok = await widget.controller.isLocalBinaryAvailable('logstalgia');
    if (mounted) setState(() => _externalAvailable = ok);
  }

  void _initServerSelection() {
    final servers = widget.controller.servers;
    if (servers.isEmpty) return;
    _serverId = widget.initialServerId ??
        servers
            .where((s) =>
                widget.controller
                    .runtimeFor(s.id)
                    .moduleResults['logstalgia']
                    ?.detected ==
                true)
            .map((s) => s.id)
            .firstOrNull ??
        servers.first.id;

    final initLog = widget.initialLogPath?.trim();
    if (initLog != null && initLog.isNotEmpty) {
      _rememberCustomLogIfNeeded(_serverId!, initLog);
      _selectedLog = initLog;
      _customLogCtrl.text = initLog;
      _userPickedLog = true;
    } else {
      _syncDefaultLogForServer();
    }
    _startStream();
  }

  LogstalgiaData? _currentModuleData() {
    if (_serverId == null) return null;
    return widget.controller
        .runtimeFor(_serverId!)
        .moduleResults['logstalgia']
        ?.data as LogstalgiaData?;
  }

  List<LogSourceEntry> _sourcesForCurrentServer() {
    if (_serverId == null) return const [];
    final data = _currentModuleData();
    final base = data != null && data.sources.isNotEmpty
        ? List<LogSourceEntry>.from(data.sources)
        : <LogSourceEntry>[
            const LogSourceEntry(
              path: '/var/log/nginx/access.log',
              source: 'nginx',
            ),
            const LogSourceEntry(
              path: '/var/log/apache2/access.log',
              source: 'apache',
            ),
            const LogSourceEntry(
              path: '/var/log/mail.log',
              source: 'mail',
            ),
            const LogSourceEntry(
              path: '/var/log/fail2ban.log',
              source: 'fail2ban',
            ),
          ];

    final seen = base.map((e) => e.path).toSet();
    final customs = _customLogsByServer[_serverId!] ?? const <String>[];
    for (final c in customs) {
      if (seen.add(c)) {
        base.add(LogSourceEntry(path: c, source: 'custom'));
      }
    }
    return base;
  }

  List<LogSourceEntry> _webSourcesForCurrentServer() {
    return _sourcesForCurrentServer().where((s) => s.isWebLog).toList();
  }

  void _rememberCustomLogIfNeeded(String serverId, String path) {
    final sources = _sourcesForCurrentServer();
    if (sources.any((s) => s.path == path)) return;
    final list = _customLogsByServer.putIfAbsent(serverId, () => <String>[]);
    if (!list.contains(path)) {
      list.add(path);
    }
  }

  void _syncDefaultLogForServer() {
    final sources = _sourcesForCurrentServer();
    if (sources.isNotEmpty) {
      _selectedLog = sources.first.path;
      _customLogCtrl.text = _selectedLog;
    }
  }

  void _selectCustomOrKnownLog(String path) {
    final srvId = _serverId;
    if (srvId == null || path.isEmpty) return;
    _rememberCustomLogIfNeeded(srvId, path);
    setState(() {
      _selectedLog = path;
      _customLogCtrl.text = path;
      _userPickedLog = true;
      _clearCanvas();
    });
    _startStream();
  }

  Future<void> _refreshLogs() async {
    final srvId = _serverId;
    if (srvId == null || _refreshingLogs) return;
    setState(() => _refreshingLogs = true);
    try {
      await widget.controller.refreshSingleModule(srvId, 'logstalgia');
    } finally {
      if (mounted) setState(() => _refreshingLogs = false);
    }
  }

  Future<void> _openCustomLogDialog() async {
    final srvId = _serverId;
    if (srvId == null) return;
    final initialPath =
        _selectedLog == _allWebLogsValue ? '/var/log/nginx/' : _selectedLog;

    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _CustomLogPickerDialog(
        controller: widget.controller,
        serverId: srvId,
        initialPath: initialPath,
      ),
    );

    if (chosen != null && chosen.isNotEmpty && mounted) {
      _selectCustomOrKnownLog(chosen);
    }
  }

  void _startStream() {
    _stopStream();
    final srvId = _serverId;
    if (srvId == null) return;

    late final String cmd;
    if (_selectedLog == _allWebLogsValue) {
      final webPaths = _webSourcesForCurrentServer()
          .map((e) => e.path)
          .take(25)
          .toList();
      if (webPaths.isEmpty) return;
      _isMultiLogStream = webPaths.length > 1;
      _activeStreamFile = webPaths.length == 1 ? webPaths.first : null;
      cmd = 'tail -n 15 -F ${webPaths.map(shellQuote).join(' ')} 2>&1';
    } else {
      final logPath = _selectedLog.trim();
      if (logPath.isEmpty) return;
      _isMultiLogStream = false;
      _activeStreamFile = logPath;
      cmd = 'tail -n 35 -F ${shellQuote(logPath)} 2>&1';
    }

    setState(() {
      _running = true;
      _paused = false;
      _streamError = null;
    });

    _streamSub = widget.controller
        .streamRemoteCommand(srvId, cmd, withSudo: true)
        .listen(
          _handleRawLine,
          onError: (Object e) {
            if (!mounted) return;
            setState(() {
              _streamError = e.toString().replaceFirst('Exception: ', '');
              _running = false;
            });
          },
          onDone: () {
            if (!mounted) return;
            setState(() => _running = false);
          },
        );
  }

  void _stopStream() {
    _streamSub?.cancel();
    _streamSub = null;
  }

  String _tagForFile(String path) {
    final entry = _currentModuleData()?.sourceForPath(path);
    if (entry != null) return entry.shortTag;
    return LogSourceEntry(path: path, source: LogSourceEntry.inferSource(path))
        .shortTag;
  }

  void _handleRawLine(String line) {
    // Cabecera que emite `tail -F` al alternar entre varios archivos de log
    final headerMatch = _tailHeaderRe.firstMatch(line.trim());
    if (headerMatch != null) {
      _activeStreamFile = headerMatch.group(1)!.trim();
      return;
    }

    if (_paused) return;
    final ev = LogTrafficEvent.tryParse(line);
    if (ev == null) return;

    final String effectiveTarget;
    if (ev.vhost != null && ev.vhost!.isNotEmpty) {
      effectiveTarget = '[${ev.vhost}] ${ev.targetPath}';
    } else if (_isMultiLogStream && _activeStreamFile != null) {
      final tag = _tagForFile(_activeStreamFile!);
      effectiveTarget = '[$tag] ${ev.targetPath}';
    } else {
      effectiveTarget = ev.targetPath;
    }

    final filter = _filterCtrl.text.trim().toLowerCase();
    if (filter.isNotEmpty) {
      final hit = ev.sourceIp.toLowerCase().contains(filter) ||
          effectiveTarget.toLowerCase().contains(filter) ||
          '${ev.statusCode}'.contains(filter);
      if (!hit) return;
    }

    final displayEv = effectiveTarget == ev.targetPath
        ? ev
        : LogTrafficEvent(
            timestamp: ev.timestamp,
            sourceIp: ev.sourceIp,
            method: ev.method,
            targetPath: effectiveTarget,
            statusCode: ev.statusCode,
            bytes: ev.bytes,
            rawLine: ev.rawLine,
            vhost: ev.vhost,
          );

    _totalEvents++;
    if (displayEv.statusCode >= 500) {
      _count5xx++;
    } else if (displayEv.statusCode >= 400) {
      _count4xx++;
    } else if (displayEv.statusCode >= 300) {
      _count3xx++;
    } else {
      _count2xx++;
    }

    final now = DateTime.now();
    _recentTimestamps.add(now);
    _recentEvents.insert(0, displayEv);
    if (_recentEvents.length > 40) _recentEvents.removeLast();

    final srcY =
        _touchLane(_sourceLanes, displayEv.sourceIp, displayEv.statusCode, maxLanes: 14);
    final dstY =
        _touchLane(_targetLanes, displayEv.targetPath, displayEv.statusCode, maxLanes: 14);

    final color = _statusColor(displayEv.statusCode);
    final radius =
        (4.5 + math.log(math.max(displayEv.bytes, 128)) * 0.45).clamp(4.5, 9.5);

    _balls.add(
      _TrafficBall(
        sourceIp: displayEv.sourceIp,
        targetPath: displayEv.targetPath,
        statusCode: displayEv.statusCode,
        startY: srcY,
        endY: dstY,
        progress: 0.0,
        speed: (0.42 + (displayEv.hashCode % 100) / 500.0),
        radius: radius,
        color: color,
        bounced: false,
      ),
    );
    if (_balls.length > 160) {
      _balls.removeRange(0, _balls.length - 160);
    }
  }

  double _touchLane(
    Map<String, _LaneNode> lanes,
    String key,
    int statusCode, {
    required int maxLanes,
  }) {
    final existing = lanes[key];
    if (existing != null) {
      existing.hits++;
      existing.lastSeen = DateTime.now();
      existing.lastStatus = statusCode;
      return existing.yNormalized;
    }

    if (lanes.length >= maxLanes) {
      String oldestKey = lanes.keys.first;
      DateTime oldestTime = lanes[oldestKey]!.lastSeen;
      for (final e in lanes.entries) {
        if (e.value.lastSeen.isBefore(oldestTime)) {
          oldestTime = e.value.lastSeen;
          oldestKey = e.key;
        }
      }
      final reusedY = lanes.remove(oldestKey)!.yNormalized;
      lanes[key] = _LaneNode(
        label: key,
        yNormalized: reusedY,
        hits: 1,
        lastSeen: DateTime.now(),
        lastStatus: statusCode,
      );
      return reusedY;
    }

    final slot = lanes.length;
    final y = (slot + 0.8) / (maxLanes + 0.6);
    lanes[key] = _LaneNode(
      label: key,
      yNormalized: y.clamp(0.06, 0.94),
      hits: 1,
      lastSeen: DateTime.now(),
      lastStatus: statusCode,
    );
    return lanes[key]!.yNormalized;
  }

  void _onTick(Duration elapsed) {
    final dtRaw = _lastTick == Duration.zero
        ? 0.016
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final dt = dtRaw.clamp(0.001, 0.05) * _speedMultiplier;

    if (!_paused) {
      double bestX = -1;
      for (final b in _balls) {
        if (!b.bounced &&
            b.statusCode < 400 &&
            b.progress > bestX &&
            b.progress < 0.98) {
          bestX = b.progress;
          _paddleTargetY = b.endY;
        }
      }
      _paddleY += (_paddleTargetY - _paddleY) * math.min(1.0, dt * 8.5);
      _paddleFlash = math.max(0.0, _paddleFlash - dt * 3.0);

      for (int i = _balls.length - 1; i >= 0; i--) {
        final b = _balls[i];
        b.progress += b.speed * dt;
        if (!b.bounced && b.progress >= 1.0) {
          b.bounced = true;
          final intercepted = b.statusCode < 400;
          if (intercepted) {
            _paddleFlash = 1.0;
          }
          _sparks.add(
            _SparkBurst(
              xNormalized: 1.0,
              yNormalized: b.endY,
              color: b.color,
              age: 0.0,
              intercepted: intercepted,
            ),
          );
          _balls.removeAt(i);
        }
      }

      for (int i = _sparks.length - 1; i >= 0; i--) {
        _sparks[i].age += dt * 2.4;
        if (_sparks[i].age >= 1.0) _sparks.removeAt(i);
      }

      final cutoff = DateTime.now().subtract(const Duration(seconds: 5));
      _recentTimestamps.removeWhere((t) => t.isBefore(cutoff));
    }

    if (mounted) setState(() {});
  }

  void _clearCanvas() {
    _balls.clear();
    _sparks.clear();
    _sourceLanes.clear();
    _targetLanes.clear();
    _recentEvents.clear();
    _recentTimestamps.clear();
    _totalEvents = 0;
    _count2xx = 0;
    _count3xx = 0;
    _count4xx = 0;
    _count5xx = 0;
  }

  Color _statusColor(int status) {
    if (status >= 500) return NocPalette.red;
    if (status >= 400) return NocPalette.amber;
    if (status >= 300) return NocPalette.cyan;
    return NocPalette.green;
  }

  Color _sourceColor(String source) {
    return switch (source) {
      'nginx' => const Color(0xFF10B981),
      'apache' => const Color(0xFF3B82F6),
      'caddy' => NocPalette.cyan,
      'mail' => const Color(0xFFA78BFA),
      'fail2ban' => NocPalette.red,
      'custom' => NocPalette.amber,
      _ => Colors.white70,
    };
  }

  IconData _sourceIcon(String source) {
    return switch (source) {
      'nginx' => Icons.language,
      'apache' => Icons.public,
      'caddy' => Icons.bolt,
      'mail' => Icons.mail_outline,
      'fail2ban' => Icons.shield_outlined,
      'custom' => Icons.description_outlined,
      _ => Icons.article_outlined,
    };
  }

  Future<void> _onIpTap(String ip) async {
    final srvId = _serverId;
    if (srvId == null) return;
    final f2b = widget.controller
        .runtimeFor(srvId)
        .moduleResults['fail2ban']
        ?.data as Fail2BanData?;
    final jails = f2b?.jails.map((j) => j.name).toList() ?? const <String>[];

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('IP detectada: $ip'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: ip));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('IP $ip copiada al portapapeles')),
                );
              },
              icon: const Icon(Icons.copy, size: 17),
              label: const Text('Copiar IP'),
            ),
            if (widget.controller.canAdminister && jails.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Bloquear esta IP en Fail2Ban:',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: jails.map((jail) {
                  return FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: NocPalette.red.withValues(alpha: 0.2),
                      foregroundColor: const Color(0xFFF87171),
                    ),
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      final r = await widget.controller
                          .banFail2BanIp(srvId, jail, ip);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            r.isSuccess
                                ? 'IP $ip bloqueada en jail $jail'
                                : 'Error: ${r.stderr.trim()}',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.block, size: 15),
                    label: Text(jail),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Future<void> _launchExternal() async {
    if (_serverId == null) return;
    try {
      if (_selectedLog == _allWebLogsValue) {
        final paths =
            _webSourcesForCurrentServer().map((e) => e.path).take(25).toList();
        if (paths.isEmpty) return;
        await widget.controller.launchExternalLogstalgia(
          _serverId!,
          paths.first,
          remoteLogPaths: paths,
        );
      } else {
        await widget.controller
            .launchExternalLogstalgia(_serverId!, _selectedLog);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _stopStream();
    _ticker.dispose();
    _customLogCtrl.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final servers = widget.controller.servers;
    final sources = _sourcesForCurrentServer();
    final webSources = sources.where((s) => s.isWebLog).toList();
    final hasAllWebOption = webSources.length >= 2;
    final reqPerSec = _recentTimestamps.length / 5.0;

    final dropdownValues = <String>[
      if (hasAllWebOption) _allWebLogsValue,
      ...sources.map((s) => s.path),
    ];
    final effectiveSelectedLog = dropdownValues.contains(_selectedLog)
        ? _selectedLog
        : (dropdownValues.isNotEmpty ? dropdownValues.first : null);
    final effectiveServerId = servers.any((s) => s.id == _serverId)
        ? _serverId
        : (servers.isNotEmpty ? servers.first.id : null);

    final listeningLabel = effectiveSelectedLog == _allWebLogsValue
        ? 'todos los logs web (${webSources.length} archivos)'
        : (effectiveSelectedLog ?? _selectedLog);

    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          // Barra superior de controles de Logstalgia Live
          NocGlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Volver',
                  icon: const Icon(Icons.arrow_back, size: 19),
                  onPressed: widget.onBack,
                ),
                const Icon(
                  Icons.graphic_eq_outlined,
                  color: Color(0xFF34D399),
                  size: 20,
                ),
                const Text(
                  'Tráfico Live',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                if (servers.isNotEmpty)
                  SizedBox(
                    width: 185,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Servidor',
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: effectiveServerId,
                          isDense: true,
                          isExpanded: true,
                          items: servers
                              .map(
                                (s) => DropdownMenuItem<String>(
                                  value: s.id,
                                  child: Text(
                                    s.name,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v == null || v == _serverId) return;
                            setState(() {
                              _serverId = v;
                              _userPickedLog = false;
                              _clearCanvas();
                              _syncDefaultLogForServer();
                            });
                            _startStream();
                          },
                        ),
                      ),
                    ),
                  ),
                SizedBox(
                  width: 310,
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: webSources.length > 1
                          ? 'Log remoto (${sources.length} detectados)'
                          : 'Log remoto',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: effectiveSelectedLog,
                        isDense: true,
                        isExpanded: true,
                        itemHeight: null,
                        menuMaxHeight: 420,
                        selectedItemBuilder: (context) {
                          return [
                            if (hasAllWebOption)
                              Row(
                                children: [
                                  const Icon(
                                    Icons.hub_outlined,
                                    size: 14,
                                    color: Color(0xFF34D399),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Todos los logs web (${webSources.length})',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            for (final entry in sources)
                              Row(
                                children: [
                                  Icon(
                                    _sourceIcon(entry.source),
                                    size: 14,
                                    color: _sourceColor(entry.source),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      entry.domains.isNotEmpty
                                          ? '${entry.displayTitle} · ${entry.shortPath}'
                                          : entry.path,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: entry.domains.isNotEmpty
                                            ? null
                                            : 'monospace',
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                          ];
                        },
                        items: [
                          if (hasAllWebOption)
                            DropdownMenuItem<String>(
                              value: _allWebLogsValue,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.hub_outlined,
                                      size: 16,
                                      color: Color(0xFF34D399),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Todos los logs web (${webSources.length})',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const Text(
                                            'Combina dominio principal y subdominios en vivo',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              color: Colors.white54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          for (final entry in sources)
                            DropdownMenuItem<String>(
                              value: entry.path,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Icon(
                                      _sourceIcon(entry.source),
                                      size: 15,
                                      color: _sourceColor(entry.source),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            entry.displayTitle,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            entry.path,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 10.5,
                                              color: Colors.white54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            _selectedLog = v;
                            _userPickedLog = true;
                            if (v != _allWebLogsValue) {
                              _customLogCtrl.text = v;
                            }
                            _clearCanvas();
                          });
                          _startStream();
                        },
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Reescanear logs de dominios y subdominios',
                  onPressed: _refreshingLogs ? null : _refreshLogs,
                  icon: _refreshingLogs
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 18),
                ),
                IconButton(
                  tooltip: 'Elegir otro log o ruta personalizada',
                  onPressed: _serverId == null ? null : _openCustomLogDialog,
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                ),
                SizedBox(
                  width: 150,
                  child: TextField(
                    controller: _filterCtrl,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.filter_alt_outlined, size: 15),
                      hintText: 'Filtrar IP/ruta…',
                      isDense: true,
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () {
                    if (!_running) {
                      _startStream();
                    } else {
                      setState(() => _paused = !_paused);
                    }
                  },
                  icon: Icon(
                    (!_running || _paused) ? Icons.play_arrow : Icons.pause,
                    size: 16,
                  ),
                  label: Text(!_running
                      ? 'Conectar'
                      : (_paused ? 'Reanudar' : 'Pausa')),
                ),
                SegmentedButton<double>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  segments: const [
                    ButtonSegment(value: 0.5, label: Text('0.5x')),
                    ButtonSegment(value: 1.0, label: Text('1x')),
                    ButtonSegment(value: 2.0, label: Text('2x')),
                  ],
                  selected: {_speedMultiplier},
                  onSelectionChanged: (s) =>
                      setState(() => _speedMultiplier = s.first),
                ),
                IconButton(
                  tooltip: 'Limpiar pantalla',
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  onPressed: () => setState(_clearCanvas),
                ),
                if (widget.controller.isLocalMode)
                  OutlinedButton.icon(
                    onPressed: _launchExternal,
                    icon: const Icon(Icons.open_in_new, size: 15),
                    label: Text(
                      _externalAvailable ? 'Logstalgia GL' : 'Externo',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Lienzo principal estilo Logstalgia (60 FPS)
          Expanded(
            child: NocGlassCard(
              padding: EdgeInsets.zero,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _LogstalgiaCanvasPainter(
                        balls: _balls,
                        sparks: _sparks,
                        sourceLanes: _sourceLanes.values.toList(),
                        targetLanes: _targetLanes.values.toList(),
                        paddleY: _paddleY,
                        paddleFlash: _paddleFlash,
                      ),
                    ),
                  ),
                  // Etiquetas clicables de IPs a la izquierda (para banear/copiar en 1 clic)
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 0,
                    width: 168,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final h = constraints.maxHeight;
                        return Stack(
                          children: _sourceLanes.values.map((lane) {
                            final top = (lane.yNormalized * h - 12)
                                .clamp(4.0, math.max(4.0, h - 24))
                                .toDouble();
                            final c = _statusColor(lane.lastStatus);
                            return Positioned(
                              left: 0,
                              top: top,
                              right: 0,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(5),
                                onTap: () => _onIpTap(lane.label),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xCC0D1119),
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(
                                      color: c.withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(Icons.circle, size: 7, color: c),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          lane.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontFamily: 'monospace',
                                            fontSize: 10.5,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '${lane.hits}',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: c,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        );
                      },
                    ),
                  ),
                  // Etiquetas de destinos/rutas a la derecha
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 0,
                    width: 195,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final h = constraints.maxHeight;
                        return Stack(
                          children: _targetLanes.values.map((lane) {
                            final top = (lane.yNormalized * h - 12)
                                .clamp(4.0, math.max(4.0, h - 24))
                                .toDouble();
                            final c = _statusColor(lane.lastStatus);
                            return Positioned(
                              left: 0,
                              top: top,
                              right: 0,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xCC0D1119),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.12),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        lane.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 10.5,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      '${lane.hits}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: c,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        );
                      },
                    ),
                  ),
                  if (_streamError != null)
                    Center(
                      child: NocGlassCard(
                        borderColor: NocPalette.red.withValues(alpha: 0.5),
                        child: Text(
                          'Error de streaming: $_streamError',
                          style: const TextStyle(color: NocPalette.red),
                        ),
                      ),
                    )
                  else if (_totalEvents == 0)
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.graphic_eq,
                            size: 38,
                            color: Color(0xFF34D399),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _running
                                ? 'Escuchando $listeningLabel en tiempo real…'
                                : 'Pulsa Conectar para iniciar el streaming.',
                            style: const TextStyle(color: Colors.white70),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Puedes elegir el log de cualquier subdominio en el desplegable o usar el botón de carpeta para explorar rutas.',
                            style: TextStyle(fontSize: 11.5, color: Colors.white38),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Barra inferior de estadísticas en vivo + última línea recibida
          NocGlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                _LiveBadge('${reqPerSec.toStringAsFixed(1)} req/s', NocPalette.cyan),
                const SizedBox(width: 6),
                _LiveBadge('2xx: $_count2xx', NocPalette.green),
                const SizedBox(width: 6),
                _LiveBadge('3xx: $_count3xx', NocPalette.blue),
                const SizedBox(width: 6),
                _LiveBadge('4xx: $_count4xx', NocPalette.amber),
                const SizedBox(width: 6),
                _LiveBadge('5xx: $_count5xx', NocPalette.red),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _recentEvents.isNotEmpty
                        ? '${_recentEvents.first.sourceIp} → ${_recentEvents.first.method} ${_recentEvents.first.targetPath} [${_recentEvents.first.statusCode}]'
                        : 'Total: $_totalEvents eventos',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Colors.white60,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomLogPickerDialog extends StatefulWidget {
  const _CustomLogPickerDialog({
    required this.controller,
    required this.serverId,
    required this.initialPath,
  });

  final CucuSysController controller;
  final String serverId;
  final String initialPath;

  @override
  State<_CustomLogPickerDialog> createState() => _CustomLogPickerDialogState();
}

class _CustomLogPickerDialogState extends State<_CustomLogPickerDialog> {
  late final TextEditingController _pathCtrl;
  List<String> _discoveredFiles = const [];
  String? _browseError;
  bool _browsing = false;
  String _activeDir = '/var/log/nginx';

  @override
  void initState() {
    super.initState();
    _pathCtrl = TextEditingController(text: widget.initialPath);
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanDir(String dir) async {
    setState(() {
      _browsing = true;
      _browseError = null;
      _activeDir = dir;
    });
    try {
      final cmd =
          'find -L ${shellQuote(dir)} -maxdepth 3 -type f 2>/dev/null | sort | '
          r'while IFS= read -r f; do '
          r'base=$(basename "$f"); low=$(printf "%s" "$base" | tr "A-Z" "a-z"); '
          r'case "$low" in .*|*.gz|*.xz|*.bz2|*.zst|*.zip|*.old|*.bak|*.pid|*.[0-9]|*.[0-9][0-9]) continue ;; esac; '
          r'[ -r "$f" ] && echo "$f"; '
          r'done | head -n 120';
      final res = await widget.controller.runAdHocCommand(
        widget.serverId,
        cmd,
        withSudo: true,
      );
      final files = const LineSplitter()
          .convert(res.stdout)
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (!mounted) return;
      setState(() {
        _discoveredFiles = files;
        if (files.isEmpty) {
          _browseError = 'No se encontraron archivos de log legibles en $dir';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _browseError = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _browsing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final listHeight = math.min(240.0, _discoveredFiles.length * 42.0 + 4.0);

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.folder_open_outlined, size: 20, color: NocPalette.cyan),
          SizedBox(width: 8),
          Text('Elegir o añadir log remoto'),
        ],
      ),
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _pathCtrl,
              autofocus: true,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
              ),
              decoration: const InputDecoration(
                labelText: 'Ruta del archivo de log en el servidor',
                hintText: '/var/log/nginx/sub.midominio.com.log',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (v) {
                if (v.trim().isNotEmpty) {
                  Navigator.of(context).pop(v.trim());
                }
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text(
                  'Explorar carpeta remota:',
                  style: TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final dir in const [
                        '/var/log/nginx',
                        '/var/log/apache2',
                        '/var/log/httpd',
                        '/var/log/caddy',
                        '/var/log',
                      ])
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            dir,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: _activeDir == dir &&
                                      _discoveredFiles.isNotEmpty
                                  ? NocPalette.cyan
                                  : null,
                            ),
                          ),
                          onPressed: _browsing ? null : () => _scanDir(dir),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_browsing)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 10),
                      Text('Buscando logs en el servidor…'),
                    ],
                  ),
                ),
              )
            else if (_browseError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _browseError!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: NocPalette.amber,
                  ),
                ),
              )
            else if (_discoveredFiles.isNotEmpty)
              SizedBox(
                height: listHeight,
                child: Material(
                  color: Colors.white.withValues(alpha: 0.03),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.1),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListView.separated(
                    itemCount: _discoveredFiles.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.06),
                    ),
                    itemBuilder: (_, i) {
                      final f = _discoveredFiles[i];
                      return ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        leading: const Icon(
                          Icons.description_outlined,
                          size: 16,
                          color: Color(0xFF34D399),
                        ),
                        title: Text(
                          f,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(
                          Icons.play_arrow,
                          size: 16,
                          color: Colors.white54,
                        ),
                        onTap: () => Navigator.of(context).pop(f),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: () {
            final v = _pathCtrl.text.trim();
            if (v.isNotEmpty) Navigator.of(context).pop(v);
          },
          icon: const Icon(Icons.play_arrow, size: 17),
          label: const Text('Abrir log'),
        ),
      ],
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }
}

class _LaneNode {
  _LaneNode({
    required this.label,
    required this.yNormalized,
    required this.hits,
    required this.lastSeen,
    required this.lastStatus,
  });

  final String label;
  final double yNormalized;
  int hits;
  DateTime lastSeen;
  int lastStatus;
}

class _TrafficBall {
  _TrafficBall({
    required this.sourceIp,
    required this.targetPath,
    required this.statusCode,
    required this.startY,
    required this.endY,
    required this.progress,
    required this.speed,
    required this.radius,
    required this.color,
    required this.bounced,
  });

  final String sourceIp;
  final String targetPath;
  final int statusCode;
  final double startY;
  final double endY;
  double progress;
  final double speed;
  final double radius;
  final Color color;
  bool bounced;
}

class _SparkBurst {
  _SparkBurst({
    required this.xNormalized,
    required this.yNormalized,
    required this.color,
    required this.age,
    required this.intercepted,
  });

  final double xNormalized;
  final double yNormalized;
  final Color color;
  double age;
  final bool intercepted;
}

class _LogstalgiaCanvasPainter extends CustomPainter {
  const _LogstalgiaCanvasPainter({
    required this.balls,
    required this.sparks,
    required this.sourceLanes,
    required this.targetLanes,
    required this.paddleY,
    required this.paddleFlash,
  });

  final List<_TrafficBall> balls;
  final List<_SparkBurst> sparks;
  final List<_LaneNode> sourceLanes;
  final List<_LaneNode> targetLanes;
  final double paddleY;
  final double paddleFlash;

  @override
  void paint(Canvas canvas, Size size) {
    final leftX = 182.0;
    final rightX = math.max(leftX + 120, size.width - 218.0);
    final playWidth = rightX - leftX;

    // Fondo sutil con líneas guía horizontales y divisoria central tipo arcade NOC
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.04)
      ..strokeWidth = 1;
    final midX = leftX + playWidth * 0.5;
    for (double y = 10; y < size.height - 10; y += 16) {
      canvas.drawLine(Offset(midX, y), Offset(midX, y + 8), gridPaint);
    }

    // Líneas guía sutiles para carriles
    canvas.drawLine(
      Offset(leftX, 0),
      Offset(leftX, size.height),
      Paint()..color = Colors.white.withValues(alpha: 0.06),
    );
    canvas.drawLine(
      Offset(rightX, 0),
      Offset(rightX, size.height),
      Paint()..color = Colors.white.withValues(alpha: 0.06),
    );

    // Paleta defensiva derecha estilo Logstalgia Pong
    final paddleCenterY = paddleY * size.height;
    const paddleHeight = 58.0;
    final paddleColor = Color.lerp(
      const Color(0xFF38BDF8),
      const Color(0xFFFFFFFF),
      paddleFlash,
    )!;
    final paddleRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(rightX - 5, paddleCenterY),
        width: 7,
        height: paddleHeight,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      paddleRect,
      Paint()
        ..color = paddleColor.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawRRect(paddleRect, Paint()..color = paddleColor);

    // Bolas de tráfico con estela
    for (final b in balls) {
      final t = b.progress.clamp(0.0, 1.0);
      final x = leftX + t * (playWidth - 10);
      final easedY = b.startY + (b.endY - b.startY) * _smoothStep(t);
      final y = easedY * size.height;

      // Estela luminosa
      final tailT = math.max(0.0, t - 0.14);
      final tailX = leftX + tailT * (playWidth - 10);
      final tailY =
          (b.startY + (b.endY - b.startY) * _smoothStep(tailT)) * size.height;
      canvas.drawLine(
        Offset(tailX, tailY),
        Offset(x, y),
        Paint()
          ..shader = LinearGradient(
            colors: [
              b.color.withValues(alpha: 0.0),
              b.color.withValues(alpha: 0.75),
            ],
          ).createShader(Rect.fromPoints(Offset(tailX, tailY), Offset(x, y)))
          ..strokeWidth = b.radius * 0.9
          ..strokeCap = StrokeCap.round,
      );

      // Resplandor + núcleo
      canvas.drawCircle(
        Offset(x, y),
        b.radius * 1.7,
        Paint()
          ..color = b.color.withValues(alpha: 0.25)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      canvas.drawCircle(Offset(x, y), b.radius, Paint()..color = b.color);
      canvas.drawCircle(
        Offset(x - b.radius * 0.25, y - b.radius * 0.25),
        b.radius * 0.35,
        Paint()..color = Colors.white.withValues(alpha: 0.7),
      );
    }

    // Destellos de impacto en el borde derecho
    for (final s in sparks) {
      final alpha = (1.0 - s.age).clamp(0.0, 1.0);
      final cx = rightX - (s.intercepted ? 6 : -4);
      final cy = s.yNormalized * size.height;
      final r = 8 + s.age * 28;
      canvas.drawCircle(
        Offset(cx, cy),
        r,
        Paint()
          ..color = s.color.withValues(alpha: alpha * 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }
  }

  double _smoothStep(double t) => t * t * (3 - 2 * t);

  @override
  bool shouldRepaint(covariant _LogstalgiaCanvasPainter oldDelegate) => true;
}
