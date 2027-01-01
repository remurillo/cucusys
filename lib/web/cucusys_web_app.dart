import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/server_auth_models.dart';
import '../models/app_mode_models.dart';
import '../ui/dialogs/batch_updates_dialog.dart';
import 'web_api_client.dart';
import 'web_noc_widgets.dart';
import 'web_platform_stub.dart'
    if (dart.library.js_interop) 'web_platform_browser.dart' as platform;
import 'web_server_detail.dart';

class _WebPalette {
  static const Color canvas = Color(0xFF080A0F);
  static const Color panel = Color(0xFF11151E);
  static const Color border = Color(0x18FFFFFF);
  static const Color green = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color red = Color(0xFFEF4444);
  static const Color blue = Color(0xFF3B82F6);
  static const Color cyan = Color(0xFF38BDF8);
}

class _WebGlassCard extends StatelessWidget {
  const _WebGlassCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _WebPalette.panel.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor ?? _WebPalette.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

class CucuSysWebApp extends StatelessWidget {
  const CucuSysWebApp({super.key, this.initialUrl, this.initialToken});

  final String? initialUrl;
  final String? initialToken;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _WebPalette.blue,
      brightness: Brightness.dark,
      surface: _WebPalette.panel,
    );
    return MaterialApp(
      title: 'CucuSys Web · Consola NOC',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        scaffoldBackgroundColor: _WebPalette.canvas,
        cardTheme: CardThemeData(
          elevation: 0,
          color: _WebPalette.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: _WebPalette.border),
          ),
        ),
      ),
      home: _WebRootScreen(
        initialUrl: initialUrl,
        initialToken: initialToken,
      ),
    );
  }
}

enum _WebSection { topology, dashboard, modules, alerts, activity }

class _WebRootScreen extends StatefulWidget {
  const _WebRootScreen({this.initialUrl, this.initialToken});

  final String? initialUrl;
  final String? initialToken;

  @override
  State<_WebRootScreen> createState() => _WebRootScreenState();
}

class _WebRootScreenState extends State<_WebRootScreen> {
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  bool _rememberBrowser = false;
  bool _obscureToken = true;
  bool _connecting = false;
  String? _loginError;

  CucuSysWebApiClient? _client;
  RemoteServerRole _role = RemoteServerRole.unknown;
  String _serverVersion = '';
  String _tokenName = '';
  bool _wsConnected = false;
  Map<String, dynamic>? _snapshot;
  Timer? _pollTimer;
  Timer? _reconnectTimer;
  Timer? _wsPingTimer;
  Timer? _debounceTimer;
  void Function()? _disposeWakeListener;
  int _wsReconnectAttempt = 0;
  bool _syncInFlight = false;
  int _syncSeq = 0;
  DateTime? _rateLimitedUntil;

  _WebSection _section = _WebSection.topology;
  String? _selectedServerId;
  int _selectedServerInitialTab = 0;
  String? _focusedModuleId;
  String _searchQuery = '';

  bool get _isAdmin => _role == RemoteServerRole.admin;

  @override
  void initState() {
    super.initState();
    final saved = CucuSysWebApiClient.loadSavedSession();
    _urlCtrl.text =
        widget.initialUrl ?? saved.url ?? CucuSysWebApiClient.defaultOrigin;
    _tokenCtrl.text = widget.initialToken ?? saved.token ?? '';
    _rememberBrowser = saved.persistent;

    if (_tokenCtrl.text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _connect());
    }
    _disposeWakeListener = CucuSysWebApiClient.registerBrowserWakeListener(() {
      final client = _client;
      if (!mounted || client == null) return;
      if (!_wsConnected) {
        _wsReconnectAttempt = 0;
        _connectWs(client);
      }
      unawaited(_refreshSnapshot());
    });
  }

  @override
  void dispose() {
    _disposeWakeListener?.call();
    _disposeWakeListener = null;
    _pollTimer?.cancel();
    _reconnectTimer?.cancel();
    _wsPingTimer?.cancel();
    _debounceTimer?.cancel();
    _client?.dispose();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_connecting) return;
    final url = RemoteServerProfile.normalizeUrl(_urlCtrl.text);
    final token = _tokenCtrl.text.trim();
    if (url.isEmpty || token.isEmpty) {
      setState(() => _loginError = 'Introduce la URL del servidor y el token.');
      return;
    }

    setState(() {
      _connecting = true;
      _loginError = null;
    });

    final client = CucuSysWebApiClient(baseUrl: url, token: token);
    try {
      final auth = await client.fetchAuthMe();
      final state = await client.fetchState(historyHours: 24);
      if (!mounted) {
        client.dispose();
        return;
      }
      _client?.dispose();
      _client = client;
      _rateLimitedUntil = null;
      _wsReconnectAttempt = 0;
      CucuSysWebApiClient.saveSession(
        url: url,
        token: token,
        persistent: _rememberBrowser,
      );
      setState(() {
        _role = auth.role;
        _serverVersion = auth.version;
        _tokenName = auth.tokenName;
        _snapshot = state;
        _connecting = false;
      });
      _startLiveSync(client);
    } catch (e) {
      client.dispose();
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _loginError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _startLiveSync(CucuSysWebApiClient client) {
    _schedulePollTimer(client);
    _connectWs(client);
  }

  void _schedulePollTimer(CucuSysWebApiClient client) {
    _pollTimer?.cancel();
    // Con WebSocket activo basta un respaldo cada 60s; sin WS, cada 20s.
    final interval =
        _wsConnected ? const Duration(seconds: 60) : const Duration(seconds: 20);
    _pollTimer = Timer.periodic(interval, (_) {
      if (_client == client) {
        unawaited(_refreshSnapshot());
      }
    });
  }

  void _connectWs(CucuSysWebApiClient client) {
    if (_client != client) return;
    if (_rateLimitedUntil != null &&
        DateTime.now().isBefore(_rateLimitedUntil!)) {
      return;
    }
    _wsPingTimer?.cancel();
    client.connectWebSocket(
      onOpen: () {
        if (!mounted || _client != client) return;
        _wsReconnectAttempt = 0;
        setState(() => _wsConnected = true);
        _schedulePollTimer(client);
        _wsPingTimer?.cancel();
        _wsPingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
          if (_client == client && _wsConnected) {
            client.sendWebSocketPing();
          }
        });
      },
      onClose: () {
        if (!mounted || _client != client) return;
        _wsPingTimer?.cancel();
        setState(() => _wsConnected = false);
        _schedulePollTimer(client);
        _reconnectTimer?.cancel();
        const backoffSecs = [2, 4, 8, 15, 30];
        final idx = _wsReconnectAttempt.clamp(0, backoffSecs.length - 1);
        final delay = Duration(seconds: backoffSecs[idx]);
        _wsReconnectAttempt++;
        _reconnectTimer = Timer(delay, () {
          if (mounted && _client == client) {
            _connectWs(client);
          }
        });
      },
      onEvent: (event) {
        if (!mounted || _client != client) return;
        final type = event['type'];
        if (type == 'state_update' || type == 'activity') {
          _debounceTimer?.cancel();
          _debounceTimer = Timer(const Duration(milliseconds: 300), () {
            unawaited(_refreshSnapshot());
          });
        }
      },
    );
  }

  Future<void> _refreshSnapshot() async {
    final client = _client;
    if (client == null || _syncInFlight) return;
    if (_rateLimitedUntil != null &&
        DateTime.now().isBefore(_rateLimitedUntil!)) {
      return;
    }
    _syncInFlight = true;
    final seq = ++_syncSeq;
    try {
      final state = await client.fetchState(historyHours: 24);
      if (!mounted || _client != client || seq != _syncSeq) return;
      setState(() => _snapshot = state);
    } on WebApiException catch (e) {
      if (!mounted || _client != client) return;
      if (e.statusCode == 401) {
        _logout(
          reason:
              'Sesión cerrada: el token ha sido revocado o dejó de ser válido (HTTP 401).',
        );
      } else if (e.statusCode == 429) {
        _rateLimitedUntil = DateTime.now().add(const Duration(seconds: 60));
        _reconnectTimer?.cancel();
        _wsPingTimer?.cancel();
        client.disconnectWebSocket();
        setState(() => _wsConnected = false);
      }
    } catch (_) {
      // Error de red transitorio: mantener último snapshot y dejar que el próximo ciclo reintente.
    } finally {
      _syncInFlight = false;
    }
  }

  void _logout({String? reason}) {
    _pollTimer?.cancel();
    _reconnectTimer?.cancel();
    _wsPingTimer?.cancel();
    _debounceTimer?.cancel();
    _client?.dispose();
    _client = null;
    _syncInFlight = false;
    _syncSeq++;
    _wsReconnectAttempt = 0;
    _rateLimitedUntil = null;
    CucuSysWebApiClient.clearSession();
    setState(() {
      _snapshot = null;
      _wsConnected = false;
      _role = RemoteServerRole.unknown;
      _serverVersion = '';
      _tokenName = '';
      _section = _WebSection.topology;
      _selectedServerId = null;
      _selectedServerInitialTab = 0;
      _focusedModuleId = null;
      _searchQuery = '';
      _loginError = reason;
      _tokenCtrl.clear();
    });
  }

  Future<void> _openAboutDialog() async {
    const cucuUrl = 'https://cucusoftware.com/';
    const webUrl = 'https://cucusoftware.com/sys/';
    const helpUrl = 'https://cucusoftware.com/sys/ayuda';
    const githubUrl = 'https://github.com/remurillo/cucusys';
    const forumUrl = 'https://foro.cucusoftware.com/';

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.radar, color: _WebPalette.cyan, size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Acerca de CucuSys',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                  Text(
                    'Versión $_serverVersion · CucuSys Web · GNU GPLv3',
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 540,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'CucuSys es una consola NOC modular Open Source para monitorizar y administrar servidores Linux por SSH/SFTP sin agentes remotos (Escritorio, Servidor 24/7 y Web).',
                style: TextStyle(fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _WebPalette.cyan.withValues(alpha: 0.3),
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
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => platform.openExternalUrl(cucuUrl),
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
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: _WebPalette.cyan,
                                    decoration: TextDecoration.underline,
                                    decorationColor: _WebPalette.cyan,
                                  ),
                                ),
                                SizedBox(width: 4),
                                Icon(
                                  Icons.open_in_new,
                                  size: 13,
                                  color: _WebPalette.cyan,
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
                        fontSize: 12,
                        height: 1.45,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => platform.openExternalUrl(cucuUrl),
                    icon: const Icon(Icons.apps_rounded, size: 15),
                    label: const Text('cucusoftware.com'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => platform.openExternalUrl(webUrl),
                    icon: const Icon(Icons.language, size: 15),
                    label: const Text('Web de CucuSys'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => platform.openExternalUrl(helpUrl),
                    icon: const Icon(Icons.help_outline, size: 15),
                    label: const Text('Ayuda'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => platform.openExternalUrl(githubUrl),
                    icon: const Icon(Icons.code, size: 15),
                    label: const Text('GitHub (GPLv3)'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => platform.openExternalUrl(forumUrl),
                    icon: const Icon(Icons.forum_outlined, size: 15),
                    label: const Text('Foro'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          OutlinedButton.icon(
            onPressed: () {
              showLicensePage(
                context: ctx,
                applicationName: 'CucuSys',
                applicationVersion: _serverVersion,
                applicationLegalese:
                    'CucuSys · Software libre bajo licencia GNU GPLv3 (GPL-3.0-only)\n'
                    'Copyright © 2026 Robert Eduardo Murillo Orellana (Cucu Software)\n'
                    'https://cucusoftware.com/sys/',
              );
            },
            icon: const Icon(Icons.gavel_outlined, size: 16),
            label: const Text('Licencias'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Future<void> _openTokensDialog() async {
    final client = _client;
    if (client == null || !_isAdmin) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _WebTokensDialog(client: client),
    );
  }

  Future<void> _openDomainSecurityDialog() async {
    final client = _client;
    if (client == null || !_isAdmin) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _WebDomainSecurityDialog(client: client),
    );
  }

  Future<void> _openServerEditor([Map<String, dynamic>? existing]) async {
    final client = _client;
    if (client == null || !_isAdmin) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => WebServerEditorDialog(
        client: client,
        existing: existing,
      ),
    );
    if (saved == true) {
      await _refreshSnapshot();
    }
  }

  Future<void> _openBatchUpdates() async {
    final client = _client;
    final snap = _snapshot;
    if (client == null || snap == null || !_isAdmin) return;
    final servers = (snap['servers'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final runtime = (snap['runtime'] as Map<String, dynamic>?) ?? const {};
    final settings = (snap['settings'] as Map<String, dynamic>?) ?? const {};
    final alerts = (snap['alerts'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final threshold =
        (settings['updatesWarningThreshold'] as num?)?.toInt() ?? 10;

    final candidates = servers.map((s) {
      final sid = (s['id'] as String?) ?? '';
      final rt = (runtime[sid] as Map<String, dynamic>?) ?? const {};
      final metrics = rt['metrics'] as Map<String, dynamic>?;
      final pending = (metrics?['updatesAvailable'] as num?)?.toInt() ?? 0;
      final hasAlert = alerts.any(
        (a) =>
            a['serverId'] == sid &&
            (a['key'] == 'updates:pending' || a['key'] == 'updates:stale'),
      );
      final autoOn = s['autoUpdateOnThreshold'] == true;
      final sh = ((s['autoUpdateWindowStartHour'] as num?)?.toInt() ?? 3)
          .toString()
          .padLeft(2, '0');
      final eh = ((s['autoUpdateWindowEndHour'] as num?)?.toInt() ?? 5)
          .toString()
          .padLeft(2, '0');
      return BatchUpdateCandidate(
        id: sid,
        name: (s['name'] as String?) ?? sid,
        host: (s['host'] as String?) ?? '',
        pendingUpdates: pending,
        hasUpdatesAlert: hasAlert,
        isOnline: rt['isOnline'] == true,
        isPaused: (s['monitoringPaused'] as bool?) ?? false,
        autoUpdateWindow: autoOn ? '$sh:00–$eh:00' : null,
      );
    }).toList();

    await showBatchUpdatesDialog(
      context,
      candidates: candidates,
      warningThreshold: threshold,
      onApplyServer: (serverId) async {
        final res = await client.applyUpdates(serverId);
        final ok = res['ok'] == true || ((res['exitCode'] as num?)?.toInt() ?? 0) == 0;
        return (
          ok: ok,
          message: ok
              ? 'Actualizaciones aplicadas correctamente'
              : ((res['stderr'] as String?)?.trim().isNotEmpty == true
                  ? (res['stderr'] as String).trim()
                  : 'Error aplicando actualizaciones'),
        );
      },
      onAllDone: _refreshSnapshot,
    );
  }

  Future<void> _confirmDeleteServer(Map<String, dynamic> server) async {
    final client = _client;
    if (client == null || !_isAdmin) return;
    final sid = server['id'] as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar servidor'),
        content: Text(
          '¿Seguro que quieres eliminar "${server['name'] ?? sid}" (${server['host']}) de cucusys-server?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await client.deleteServer(sid);
      if (mounted) {
        setState(() {
          if (_selectedServerId == sid) _selectedServerId = null;
        });
      }
      await _refreshSnapshot();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_snapshot == null) {
      return _buildLoginView(context);
    }
    return _buildWorkspace(context);
  }

  Widget _buildLoginView(BuildContext context) {
    return Scaffold(
      backgroundColor: _WebPalette.canvas,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: _WebGlassCard(
              padding: const EdgeInsets.all(24),
              borderColor: _WebPalette.cyan.withValues(alpha: 0.35),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.hub_outlined,
                            color: _WebPalette.cyan,
                            size: 28,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'CUCUSYS WEB',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.4,
                                  ),
                                ),
                                Text(
                                  'Consola NOC remota para cucusys-server',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white60,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      TextField(
                        controller: _urlCtrl,
                        decoration: const InputDecoration(
                          labelText: 'URL de cucusys-server',
                          prefixIcon: Icon(Icons.link, size: 18),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _tokenCtrl,
                        obscureText: _obscureToken,
                        onSubmitted: (_) => _connect(),
                        decoration: InputDecoration(
                          labelText: 'Token de acceso (monitor o admin)',
                          prefixIcon: const Icon(Icons.vpn_key_outlined, size: 18),
                          border: const OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscureToken
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                            ),
                            onPressed: () =>
                                setState(() => _obscureToken = !_obscureToken),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _rememberBrowser,
                        onChanged: (v) =>
                            setState(() => _rememberBrowser = v ?? false),
                        title: const Text(
                          'Recordar sesión en este navegador',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                      if (_loginError != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: _WebPalette.red.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _WebPalette.red.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            _loginError!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFFFCA5A5),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _connecting ? null : _connect,
                        icon: _connecting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.login, size: 18),
                        label: Text(
                          _connecting ? 'Conectando…' : 'Conectar a la consola',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ),
    );
  }

  Widget _buildWorkspace(BuildContext context) {
    final snap = _snapshot!;
    final health = (snap['healthSummary'] as Map<String, dynamic>?) ?? const {};
    final servers = (snap['servers'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final runtime = (snap['runtime'] as Map<String, dynamic>?) ?? const {};
    final alerts = (snap['alerts'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final muted = (snap['mutedAlerts'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final activity = (snap['activityLog'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final history = (snap['history'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    final score = (health['score'] as num?)?.toInt() ?? 100;
    final onlineCount = (health['onlineCount'] as num?)?.toInt() ?? 0;
    final offlineCount = (health['offlineCount'] as num?)?.toInt() ?? 0;
    final avgCpu = (health['avgCpuPercent'] as num?)?.toDouble() ?? 0;

    final filteredServers = servers.where((s) {
      final q = _searchQuery.trim().toLowerCase();
      if (q.isEmpty) return true;
      final name = (s['name'] as String? ?? '').toLowerCase();
      final host = (s['host'] as String? ?? '').toLowerCase();
      final grp = (s['group'] as String? ?? '').toLowerCase();
      return name.contains(q) || host.contains(q) || grp.contains(q);
    }).toList();

    Map<String, dynamic>? selectedServer;
    if (_selectedServerId != null) {
      for (final s in servers) {
        if (s['id'] == _selectedServerId) {
          selectedServer = s;
          break;
        }
      }
    }

    final isWide = MediaQuery.of(context).size.width >= 900;

    return Scaffold(
      backgroundColor: _WebPalette.canvas,
      body: Column(
            children: [
              // Barra superior NOC
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: _WebGlassCard(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.hub_outlined,
                        color: _WebPalette.cyan,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'CUCUSYS WEB',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (_isAdmin ? _WebPalette.amber : _WebPalette.cyan)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color:
                                (_isAdmin ? _WebPalette.amber : _WebPalette.cyan)
                                    .withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          '${_role.label} · $_tokenName',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _isAdmin ? _WebPalette.amber : _WebPalette.cyan,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: _wsConnected ? _WebPalette.green : _WebPalette.amber,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _wsConnected
                            ? 'Live · v$_serverVersion'
                            : 'Polling · v$_serverVersion',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white70,
                        ),
                      ),
                      const Spacer(),
                      SegmentedButton<_WebSection>(
                        segments: [
                          const ButtonSegment(
                            value: _WebSection.topology,
                            icon: Icon(Icons.hub_outlined, size: 15),
                            label: Text('Topología'),
                          ),
                          const ButtonSegment(
                            value: _WebSection.dashboard,
                            icon: Icon(Icons.grid_view_outlined, size: 15),
                            label: Text('Panel'),
                          ),
                          const ButtonSegment(
                            value: _WebSection.modules,
                            icon: Icon(Icons.extension_outlined, size: 15),
                            label: Text('Módulos'),
                          ),
                          ButtonSegment(
                            value: _WebSection.alerts,
                            icon: const Icon(
                              Icons.notifications_none,
                              size: 15,
                            ),
                            label: Text('Alertas (${alerts.length})'),
                          ),
                          const ButtonSegment(
                            value: _WebSection.activity,
                            icon: Icon(Icons.timeline, size: 15),
                            label: Text('Historial'),
                          ),
                        ],
                        selected: {_section},
                        onSelectionChanged: (s) => setState(() {
                          _section = s.first;
                          _selectedServerId = null;
                        }),
                      ),
                      const SizedBox(width: 8),
                      if (_isAdmin) ...[
                        FilledButton.tonalIcon(
                          onPressed: () => _openServerEditor(),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Servidor'),
                        ),
                        const SizedBox(width: 4),
                        if (servers.any((s) {
                          if ((s['monitoringPaused'] as bool?) == true) {
                            return false;
                          }
                          final rt = runtime[s['id']] as Map<String, dynamic>?;
                          final m = rt?['metrics'] as Map<String, dynamic>?;
                          return rt?['isOnline'] == true &&
                              ((m?['updatesAvailable'] as num?)?.toInt() ?? 0) >
                                  0;
                        })) ...[
                          FilledButton.tonalIcon(
                            onPressed: _openBatchUpdates,
                            icon: const Icon(Icons.system_update_alt, size: 16),
                            label: const Text('Actualizar'),
                          ),
                          const SizedBox(width: 4),
                        ],
                      ],
                      IconButton(
                        tooltip: _isAdmin
                            ? 'Refrescar servidores en cucusys-server'
                            : 'Sincronizar estado',
                        icon: const Icon(Icons.refresh, size: 19),
                        onPressed: () async {
                          if (_isAdmin) {
                            await _client?.triggerRefreshAll();
                          }
                          await _refreshSnapshot();
                        },
                      ),
                      if (_isAdmin)
                        IconButton(
                          tooltip: 'Dominio HTTPS y filtro por IP',
                          icon: const Icon(Icons.language, size: 19),
                          onPressed: _openDomainSecurityDialog,
                        ),
                      if (_isAdmin)
                        IconButton(
                          tooltip: 'Gestionar tokens de acceso',
                          icon: const Icon(Icons.vpn_key_outlined, size: 19),
                          onPressed: _openTokensDialog,
                        ),
                      IconButton(
                        tooltip: 'Acerca de CucuSys',
                        icon: const Icon(Icons.info_outline, size: 19),
                        onPressed: _openAboutDialog,
                      ),
                      IconButton(
                        tooltip: 'Cerrar sesión',
                        icon: const Icon(Icons.logout, size: 19),
                        onPressed: _logout,
                      ),
                    ],
                  ),
                ),
              ),
              // Cuerpo principal
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Row(
                    children: [
                      if (isWide) ...[
                        SizedBox(
                          width: 270,
                          child: Column(
                            children: [
                              _WebGlassCard(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: [
                                    _WebKpi(
                                      label: 'Salud',
                                      value: '$score%',
                                      color: score >= 90
                                          ? _WebPalette.green
                                          : (score >= 70
                                              ? _WebPalette.amber
                                              : _WebPalette.red),
                                    ),
                                    _WebKpi(
                                      label: 'Online',
                                      value: '$onlineCount',
                                      color: _WebPalette.green,
                                    ),
                                    _WebKpi(
                                      label: 'Offline',
                                      value: '$offlineCount',
                                      color: offlineCount > 0
                                          ? _WebPalette.red
                                          : Colors.white54,
                                    ),
                                    _WebKpi(
                                      label: 'CPU',
                                      value: '${avgCpu.toStringAsFixed(0)}%',
                                      color: _WebPalette.cyan,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              Expanded(
                                child: _WebGlassCard(
                                  padding: const EdgeInsets.all(10),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        'SERVIDORES (${servers.length})',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          letterSpacing: 1.0,
                                          color: Colors.white60,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextField(
                                        onChanged: (v) =>
                                            setState(() => _searchQuery = v),
                                        style: const TextStyle(fontSize: 12),
                                        decoration: const InputDecoration(
                                          prefixIcon:
                                              Icon(Icons.search, size: 15),
                                          hintText: 'Filtrar…',
                                          isDense: true,
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Expanded(
                                        child: ListView.builder(
                                          itemCount: filteredServers.length,
                                          itemBuilder: (ctx, i) {
                                            final s = filteredServers[i];
                                            final sid = s['id'] as String;
                                            final rt = runtime[sid]
                                                    as Map<String, dynamic>? ??
                                                const {};
                                            final isOnline =
                                                rt['isOnline'] as bool?;
                                            final paused =
                                                (s['monitoringPaused']
                                                        as bool?) ??
                                                    false;
                                            final srvAlerts = alerts
                                                .where((a) =>
                                                    a['serverId'] == sid)
                                                .length;
                                            final selected =
                                                _selectedServerId == sid;
                                            return ListTile(
                                              dense: true,
                                              selected: selected,
                                              selectedTileColor: _WebPalette.blue
                                                  .withValues(alpha: 0.16),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              leading: Icon(
                                                Icons.circle,
                                                size: 9,
                                                color: paused
                                                    ? Colors.grey
                                                    : (isOnline == true
                                                        ? (srvAlerts > 0
                                                            ? _WebPalette.amber
                                                            : _WebPalette.green)
                                                        : (isOnline == false
                                                            ? _WebPalette.red
                                                            : Colors.white38)),
                                              ),
                                              title: Text(
                                                (s['name'] as String?) ?? sid,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              subtitle: Text(
                                                (s['host'] as String?) ?? '',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.white54,
                                                ),
                                              ),
                                              trailing: srvAlerts > 0
                                                  ? Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 6,
                                                        vertical: 1,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: _WebPalette.red,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(10),
                                                      ),
                                                      child: Text(
                                                        '$srvAlerts',
                                                        style: const TextStyle(
                                                          fontSize: 10,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: Colors.white,
                                                        ),
                                                      ),
                                                    )
                                                  : null,
                                              onTap: () => setState(() {
                                                _selectedServerId = sid;
                                                _selectedServerInitialTab = 0;
                                                _focusedModuleId = null;
                                              }),
                                            );
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: selectedServer != null && _client != null
                            ? WebServerDetailView(
                                key: ValueKey(selectedServer['id']),
                                client: _client!,
                                server: selectedServer,
                                runtime: runtime[selectedServer['id']]
                                        as Map<String, dynamic>? ??
                                    const {},
                                serverAlerts: alerts
                                    .where((a) =>
                                        a['serverId'] == selectedServer!['id'])
                                    .toList(),
                                isAdmin: _isAdmin,
                                initialTab: _selectedServerInitialTab,
                                focusedModuleId: _focusedModuleId,
                                onBack: () => setState(() {
                                  _selectedServerId = null;
                                  _focusedModuleId = null;
                                }),
                                onRefreshState: _refreshSnapshot,
                                onEditServer: () =>
                                    _openServerEditor(selectedServer),
                                onDeleteServer: () =>
                                    _confirmDeleteServer(selectedServer!),
                              )
                            : switch (_section) {
                                _WebSection.topology => WebTopologyView(
                                    servers: filteredServers,
                                    runtime: runtime,
                                    alerts: alerts,
                                    health: health,
                                    onSelectServer: (sid, {initialTab = 0}) =>
                                        setState(() {
                                      _selectedServerId = sid;
                                      _selectedServerInitialTab = initialTab;
                                    }),
                                    onAddServer:
                                        _isAdmin ? () => _openServerEditor() : null,
                                  ),
                                _WebSection.dashboard => _buildDashboardGrid(
                                    filteredServers,
                                    runtime,
                                    alerts,
                                  ),
                                _WebSection.modules => WebModulesCatalogView(
                                    servers: servers,
                                    runtime: runtime,
                                    alerts: alerts,
                                    onSelectServer: (sid, {initialTab = 1}) =>
                                        setState(() {
                                      _selectedServerId = sid;
                                      _selectedServerInitialTab = initialTab;
                                    }),
                                    onScanAll: _isAdmin
                                        ? () async {
                                            await _client?.triggerRefreshAll();
                                            await _refreshSnapshot();
                                          }
                                        : null,
                                  ),
                                _WebSection.alerts =>
                                  _buildAlertsView(alerts, muted),
                                _WebSection.activity =>
                                  _buildActivityView(activity, history),
                              },
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: WebTimelineFooter(
                  history: history,
                  activity: activity,
                  onOpenHistory: () => setState(() {
                    _selectedServerId = null;
                    _section = _WebSection.activity;
                  }),
                ),
              ),
            ],
      ),
    );
  }

  Widget _buildDashboardGrid(
    List<Map<String, dynamic>> servers,
    Map<String, dynamic> runtime,
    List<Map<String, dynamic>> alerts,
  ) {
    if (servers.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'No hay servidores configurados en cucusys-server todavía.',
              style: TextStyle(color: Colors.white60),
            ),
            if (_isAdmin) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _openServerEditor(),
                icon: const Icon(Icons.add, size: 17),
                label: const Text('Añadir servidor'),
              ),
            ],
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 1050
            ? 3
            : (constraints.maxWidth >= 640 ? 2 : 1);
        return GridView.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: 238,
          ),
          itemCount: servers.length,
          itemBuilder: (context, i) {
            final s = servers[i];
            final sid = s['id'] as String;
            final rt = runtime[sid] as Map<String, dynamic>? ?? const {};
            final metrics = rt['metrics'] as Map<String, dynamic>?;
            final isOnline = rt['isOnline'] as bool?;
            final paused = (s['monitoringPaused'] as bool?) ?? false;
            final cpu = (metrics?['cpuUsagePercent'] as num?)?.toDouble() ?? 0;
            final memTotal = (metrics?['memTotalMb'] as num?)?.toDouble() ?? 0;
            final memUsed = (metrics?['memUsedMb'] as num?)?.toDouble() ?? 0;
            final memPct = memTotal > 0 ? (memUsed / memTotal * 100) : 0.0;
            final disks = (metrics?['disks'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .toList();
            Map<String, dynamic>? rootDisk;
            for (final d in disks) {
              if (d['mountPoint'] == '/') {
                rootDisk = d;
                break;
              }
            }
            rootDisk ??= disks.isNotEmpty ? disks.first : null;
            final diskPct =
                (rootDisk?['usedPercent'] as num?)?.toDouble() ?? 0.0;
            final pendingUpdates =
                (metrics?['updatesAvailable'] as num?)?.toInt() ?? 0;
            final modResults =
                (rt['moduleResults'] as Map<String, dynamic>? ?? const {});
            final detectedMods = modResults.entries
                .where((e) => e.value is Map && (e.value as Map)['detected'] == true)
                .map((e) => e.key)
                .toList();
            final srvAlerts =
                alerts.where((a) => a['serverId'] == sid).toList();
            final hasCrit = srvAlerts.any((a) => a['isCritical'] == true);

            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() {
                _selectedServerId = sid;
                _selectedServerInitialTab = 0;
              }),
              child: _WebGlassCard(
                padding: const EdgeInsets.all(14),
                borderColor: hasCrit
                    ? _WebPalette.red.withValues(alpha: 0.55)
                    : (srvAlerts.isNotEmpty
                        ? _WebPalette.amber.withValues(alpha: 0.45)
                        : null),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 10,
                          color: paused
                              ? Colors.grey
                              : (isOnline == true
                                  ? (hasCrit
                                      ? _WebPalette.red
                                      : (srvAlerts.isNotEmpty
                                          ? _WebPalette.amber
                                          : _WebPalette.green))
                                  : (isOnline == false
                                      ? _WebPalette.red
                                      : Colors.white38)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            (s['name'] as String?) ?? sid,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        if (srvAlerts.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: (hasCrit
                                      ? _WebPalette.red
                                      : _WebPalette.amber)
                                  .withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${srvAlerts.length} alerta(s)',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: hasCrit
                                    ? const Color(0xFFF87171)
                                    : _WebPalette.amber,
                              ),
                            ),
                          ),
                        if (_isAdmin) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 26,
                              minHeight: 26,
                            ),
                            tooltip: paused ? 'Reanudar' : 'Pausar',
                            icon: Icon(
                              paused
                                  ? Icons.play_arrow_outlined
                                  : Icons.pause_outlined,
                              size: 16,
                              color: Colors.white60,
                            ),
                            onPressed: () async {
                              await _client?.setServerPaused(sid, !paused);
                              await _refreshSnapshot();
                            },
                          ),
                        ],
                      ],
                    ),
                    Text(
                      '${s['host']} · ${s['group'] ?? 'General'}'
                      '${metrics != null ? ' · up ${formatUptimeShort((metrics['uptimeSeconds'] as num?)?.toInt() ?? 0)}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white54,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (paused)
                      const Expanded(
                        child: Center(
                          child: Text(
                            'Monitorización pausada',
                            style:
                                TextStyle(fontSize: 12, color: Colors.white54),
                          ),
                        ),
                      )
                    else if (metrics != null) ...[
                      WebMetricBar(
                        label: 'CPU',
                        percent: cpu,
                        color: _WebPalette.cyan,
                      ),
                      const SizedBox(height: 6),
                      WebMetricBar(
                        label: 'RAM',
                        percent: memPct,
                        color: _WebPalette.blue,
                        trailing:
                            '${(memUsed / 1024).toStringAsFixed(1)}/${(memTotal / 1024).toStringAsFixed(1)}G',
                      ),
                      if (rootDisk != null) ...[
                        const SizedBox(height: 6),
                        WebMetricBar(
                          label: 'Disco ${rootDisk['mountPoint']}',
                          percent: diskPct,
                          color: _WebPalette.green,
                          trailing:
                              '${diskPct.toStringAsFixed(0)}% (${rootDisk['used']}/${rootDisk['size']})',
                        ),
                      ],
                      const Spacer(),
                      Row(
                        children: [
                          for (final mid in detectedMods.take(6))
                            Padding(
                              padding: const EdgeInsets.only(right: 5),
                              child: Tooltip(
                                message: webModuleMetaFor(mid).name,
                                child: Icon(
                                  webModuleMetaFor(mid).icon,
                                  size: 14,
                                  color: webModuleMetaFor(mid).color,
                                ),
                              ),
                            ),
                          if (detectedMods.length > 6)
                            Text(
                              '+${detectedMods.length - 6}',
                              style: const TextStyle(
                                fontSize: 10,
                                color: Colors.white54,
                              ),
                            ),
                          const Spacer(),
                          if (pendingUpdates > 0)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: _WebPalette.amber.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '$pendingUpdates upd',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: _WebPalette.amber,
                                ),
                              ),
                            ),
                          Text(
                            '${metrics['latencyMs'] ?? 0} ms',
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Colors.white54,
                            ),
                          ),
                        ],
                      ),
                    ] else
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            (rt['lastError'] as String?) ??
                                'Esperando métricas…',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isOnline == false
                                  ? const Color(0xFFF87171)
                                  : Colors.white54,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAlertsView(
    List<Map<String, dynamic>> alerts,
    List<Map<String, dynamic>> muted,
  ) {
    return _WebGlassCard(
      padding: const EdgeInsets.all(16),
      child: DefaultTabController(
        length: 2,
        child: Column(
          children: [
            TabBar(
              tabs: [
                Tab(text: 'Activas (${alerts.length})'),
                Tab(text: 'Reconocidas / Pospuestas (${muted.length})'),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: TabBarView(
                children: [
                  alerts.isEmpty
                      ? const Center(
                          child: Text(
                            'Sin alertas activas.',
                            style: TextStyle(color: _WebPalette.green),
                          ),
                        )
                      : ListView.separated(
                          itemCount: alerts.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final a = alerts[i];
                            final crit = a['isCritical'] == true;
                            final srvId = (a['serverId'] as String?) ?? '';
                            final modId = (a['moduleId'] as String?)?.trim();
                            final hasMod = modId != null && modId.isNotEmpty;
                            void openSource() {
                              if (srvId.isEmpty) return;
                              setState(() {
                                _selectedServerId = srvId;
                                _selectedServerInitialTab = hasMod ? 1 : 0;
                                _focusedModuleId = hasMod ? modId : null;
                              });
                            }

                            return ListTile(
                              dense: true,
                              onTap: openSource,
                              leading: Icon(
                                crit
                                    ? Icons.error_outline
                                    : Icons.warning_amber_rounded,
                                color: crit ? _WebPalette.red : _WebPalette.amber,
                              ),
                              title: Text((a['title'] as String?) ?? ''),
                              subtitle: Text(
                                '${a['serverName'] ?? ''} · ${a['category'] ?? ''}',
                              ),
                              trailing: Wrap(
                                spacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  TextButton.icon(
                                    onPressed: openSource,
                                    icon: const Icon(
                                      Icons.open_in_new,
                                      size: 14,
                                    ),
                                    label: Text(
                                      hasMod ? 'Ir al módulo' : 'Ver servidor',
                                    ),
                                  ),
                                  if (_isAdmin) ...[
                                    OutlinedButton(
                                      onPressed: () async {
                                        await _client?.acknowledgeAlert(
                                          serverId: srvId,
                                          alertKey:
                                              (a['key'] as String?) ?? '',
                                          alertTitle:
                                              (a['title'] as String?) ?? '',
                                        );
                                        await _refreshSnapshot();
                                      },
                                      child: const Text('Reconocer'),
                                    ),
                                    TextButton(
                                      onPressed: () async {
                                        await _client?.acknowledgeAlert(
                                          serverId: srvId,
                                          alertKey:
                                              (a['key'] as String?) ?? '',
                                          alertTitle:
                                              (a['title'] as String?) ?? '',
                                          snoozeMinutes: 60 * 24 * 7,
                                        );
                                        await _refreshSnapshot();
                                      },
                                      child: const Text('7d'),
                                    ),
                                  ] else
                                    const Text(
                                      'Solo lectura',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.white38,
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                  muted.isEmpty
                      ? const Center(
                          child: Text(
                            'No hay alertas silenciadas.',
                            style: TextStyle(color: Colors.white54),
                          ),
                        )
                      : ListView.separated(
                          itemCount: muted.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final m = muted[i];
                            return ListTile(
                              dense: true,
                              title: Text((m['alertTitle'] as String?) ?? ''),
                              subtitle: Text((m['serverName'] as String?) ?? ''),
                              trailing: _isAdmin
                                  ? TextButton(
                                      onPressed: () async {
                                        await _client?.unmuteAlert(
                                          (m['id'] as String?) ?? '',
                                        );
                                        await _refreshSnapshot();
                                      },
                                      child: const Text('Reactivar'),
                                    )
                                  : null,
                            );
                          },
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActivityView(
    List<Map<String, dynamic>> activity,
    List<Map<String, dynamic>> history,
  ) {
    return _WebGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Historial persistente (${history.length} muestras en las últimas 24 h) y registro de actividad',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.separated(
              itemCount: activity.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final e = activity[i];
                return ListTile(
                  dense: true,
                  title: Text((e['message'] as String?) ?? ''),
                  subtitle: Text(
                    '${e['source'] ?? ''} · ${e['timestamp'] ?? ''}',
                    style: const TextStyle(fontSize: 11),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _WebKpi extends StatelessWidget {
  const _WebKpi({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: Colors.white54),
        ),
      ],
    );
  }
}

class _WebTokensDialog extends StatefulWidget {
  const _WebTokensDialog({required this.client});
  final CucuSysWebApiClient client;

  @override
  State<_WebTokensDialog> createState() => _WebTokensDialogState();
}

class _WebTokensDialogState extends State<_WebTokensDialog> {
  List<ServerApiToken> _tokens = [];
  bool _loading = true;
  String? _newPlaintext;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await widget.client.listTokens();
      if (!mounted) return;
      setState(() {
        _tokens = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _create(RemoteServerRole role) async {
    final (_, plain) = await widget.client.createToken(
      name: 'Web ${role.label}',
      role: role,
    );
    if (!mounted) return;
    setState(() => _newPlaintext = plain);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tokens de acceso (cucusys-server)'),
      content: SizedBox(
        width: 540,
        height: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => _create(RemoteServerRole.monitor),
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('+ Token Monitor'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _create(RemoteServerRole.admin),
                  icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                  label: const Text('+ Token Admin'),
                ),
              ],
            ),
            if (_newPlaintext != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A101C),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _WebPalette.cyan.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        _newPlaintext!,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color: _WebPalette.cyan,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 16),
                      onPressed: () => Clipboard.setData(
                        ClipboardData(text: _newPlaintext!),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: _tokens.length,
                      itemBuilder: (_, i) {
                        final t = _tokens[i];
                        return ListTile(
                          dense: true,
                          title: Text('${t.name} (${t.role.wireValue})'),
                          subtitle: Text('${t.tokenPrefix} · ${t.id}'),
                          trailing: t.revoked
                              ? const Text(
                                  'Revocado',
                                  style: TextStyle(color: Colors.white38),
                                )
                              : TextButton(
                                  onPressed: () async {
                                    await widget.client.revokeToken(t.id);
                                    await _load();
                                  },
                                  child: const Text(
                                    'Revocar',
                                    style: TextStyle(color: _WebPalette.red),
                                  ),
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}

class _WebDomainSecurityDialog extends StatefulWidget {
  const _WebDomainSecurityDialog({required this.client});
  final CucuSysWebApiClient client;

  @override
  State<_WebDomainSecurityDialog> createState() =>
      _WebDomainSecurityDialogState();
}

class _WebDomainSecurityDialogState extends State<_WebDomainSecurityDialog> {
  final _domainCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _allowIpsCtrl = TextEditingController();
  final _proxiesCtrl = TextEditingController(text: '127.0.0.1,::1');

  bool _loading = true;
  bool _savingDomain = false;
  bool _savingIps = false;
  bool _enableSsl = true;
  String _clientIp = '';
  String _serverPubKey = '';
  String _serverAuthCmd = '';
  String? _statusMsg;
  String? _domainOutput;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _domainCtrl.dispose();
    _emailCtrl.dispose();
    _allowIpsCtrl.dispose();
    _proxiesCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _errorMsg = null;
    });
    try {
      final map = await widget.client.fetchWebAccess();
      Map<String, dynamic> sshInfo = const {};
      try {
        sshInfo = await widget.client.fetchServerSshInfo();
      } catch (_) {}
      if (!mounted) return;
      final ipCfg =
          (map['ipAccessControl'] as Map<String, dynamic>?) ?? const {};
      final allowed = (ipCfg['allowedCidrs'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .join(',');
      final proxies = (ipCfg['trustedProxies'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .join(',');
      setState(() {
        _domainCtrl.text = (map['domain'] as String?) ?? '';
        _allowIpsCtrl.text = allowed;
        _proxiesCtrl.text = proxies.isEmpty ? '127.0.0.1,::1' : proxies;
        _clientIp = (map['clientIp'] as String?) ?? '';
        _serverPubKey = ((sshInfo['publicKey'] as String?) ?? '').trim();
        _serverAuthCmd = ((sshInfo['authorizeCommand'] as String?) ?? '').trim();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMsg = e.toString();
      });
    }
  }

  Future<void> _saveDomain() async {
    final dom = _domainCtrl.text.trim();
    if (dom.isEmpty) {
      setState(() => _errorMsg = 'Introduce un dominio o subdominio.');
      return;
    }
    setState(() {
      _savingDomain = true;
      _errorMsg = null;
      _statusMsg = null;
      _domainOutput = null;
    });
    try {
      final res = await widget.client.configureWebDomain(
        domain: dom,
        email: _emailCtrl.text.trim(),
        enableSsl: _enableSsl,
      );
      if (!mounted) return;
      setState(() {
        _savingDomain = false;
        _domainOutput = res['output'] as String?;
        _statusMsg = res['httpsEnabled'] == true
            ? 'Dominio HTTPS configurado: ${res['url']}'
            : 'Nginx configurado: ${res['url']}';
        if (res['error'] != null) _errorMsg = res['error'] as String;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingDomain = false;
        _errorMsg = e.toString();
      });
    }
  }

  Future<void> _saveIps() async {
    setState(() {
      _savingIps = true;
      _errorMsg = null;
      _statusMsg = null;
    });
    try {
      final res = await widget.client.updateIpFilter(
        allowIps: _allowIpsCtrl.text.trim(),
        trustedProxies: _proxiesCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _savingIps = false;
        _statusMsg = (res['warning'] as String?) ??
            'Filtro de IP aplicado y guardado correctamente.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingIps = false;
        _errorMsg = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.language, size: 20, color: _WebPalette.cyan),
          SizedBox(width: 8),
          Text('Dominio HTTPS y Filtro por IP'),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: _loading
            ? const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '1. Dominio y certificado Let\'s Encrypt (Nginx)',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _domainCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Dominio o subdominio',
                        hintText: 'cucusys.ejemplo.es',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _emailCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Correo Let\'s Encrypt (opcional)',
                        hintText: 'admin@ejemplo.es',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Instalar certificado HTTPS automático'),
                      value: _enableSsl,
                      onChanged: (v) => setState(() => _enableSsl = v),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonalIcon(
                        onPressed: _savingDomain ? null : _saveDomain,
                        icon: const Icon(Icons.lock_outline, size: 16),
                        label: Text(
                          _savingDomain
                              ? 'Configurando…'
                              : 'Configurar dominio y SSL',
                        ),
                      ),
                    ),
                    const Divider(height: 24),
                    const Text(
                      '2. Filtro de acceso por IP / subred CIDR',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _allowIpsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'IPs / CIDR permitidas (vacío = sin filtro)',
                        hintText: '127.0.0.1,192.168.1.0/24,203.0.113.10',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (_clientIp.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ActionChip(
                          label: Text('Añadir mi IP actual ($_clientIp)'),
                          onPressed: () {
                            final cur = _allowIpsCtrl.text.trim();
                            if (!cur.contains(_clientIp)) {
                              _allowIpsCtrl.text = cur.isEmpty
                                  ? '127.0.0.1,$_clientIp'
                                  : '$cur,$_clientIp';
                            }
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: _proxiesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Proxies inversos de confianza',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _savingIps ? null : _saveIps,
                        icon: const Icon(Icons.shield_outlined, size: 16),
                        label: Text(
                          _savingIps ? 'Guardando…' : 'Guardar filtro IP',
                        ),
                      ),
                    ),
                    if (_serverPubKey.isNotEmpty) ...[
                      const Divider(height: 24),
                      const Text(
                        '3. Clave pública SSH de cucusys-server',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Autoriza esta clave en ~/.ssh/authorized_keys de cada servidor Linux para monitorizarlo sin contraseñas:',
                        style: TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A101C),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SelectableText(
                          _serverPubKey,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: _WebPalette.cyan,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: _serverPubKey),
                              );
                              if (!mounted) return;
                              setState(
                                () => _statusMsg = 'Clave pública SSH copiada.',
                              );
                            },
                            icon: const Icon(Icons.copy, size: 15),
                            label: const Text('Copiar clave pública'),
                          ),
                          if (_serverAuthCmd.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: _serverAuthCmd),
                                );
                                if (!mounted) return;
                                setState(
                                  () => _statusMsg =
                                      'Comando de autorización SSH copiado.',
                                );
                              },
                              icon: const Icon(Icons.terminal, size: 15),
                              label: const Text('Copiar comando'),
                            ),
                        ],
                      ),
                    ],
                    if (_statusMsg != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _statusMsg!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: _WebPalette.green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (_errorMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _errorMsg!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFFCA5A5),
                        ),
                      ),
                    ],
                    if (_domainOutput != null && _domainOutput!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A101C),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SelectableText(
                          _domainOutput!,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}
