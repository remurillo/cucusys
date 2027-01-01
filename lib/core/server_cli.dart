import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/app_mode_models.dart';
import 'ip_access_control.dart';
import 'server_engine.dart';
import 'server_http_api.dart';

/// Implementación testable del CLI de `cucusys-server`.
class CucuSysServerCli {
  CucuSysServerCli({
    StringSink? stdoutSink,
    StringSink? stderrSink,
    Map<String, String>? environment,
  })  : _out = stdoutSink ?? stdout,
        _err = stderrSink ?? stderr,
        _env = environment ?? Platform.environment;

  final StringSink _out;
  final StringSink _err;
  final Map<String, String> _env;

  static const String defaultBind = '127.0.0.1:8790';
  static const String defaultSystemDataDir = '/var/lib/cucusys-server';
  static const String defaultEnvFile = '/etc/cucusys-server.env';

  String _resolveDataDir(Map<String, String?> opts) {
    final cli = opts['data-dir'];
    if (cli != null && cli.trim().isNotEmpty) return cli.trim();
    final envDir = _env['CUCUSYS_DATA_DIR'];
    if (envDir != null && envDir.trim().isNotEmpty) return envDir.trim();
    final home = _env['HOME'];
    if (home != null && home.isNotEmpty && home != '/root') {
      return p.join(home, '.local', 'share', 'cucusys-server');
    }
    return defaultSystemDataDir;
  }

  String _resolveBind(Map<String, String?> opts) {
    final cli = opts['bind'];
    if (cli != null && cli.trim().isNotEmpty) return cli.trim();
    final envBind = _env['CUCUSYS_BIND'];
    if (envBind != null && envBind.trim().isNotEmpty) return envBind.trim();
    return defaultBind;
  }

  static (String host, int port) parseBind(String raw) {
    final trimmed = raw.trim();
    final lastColon = trimmed.lastIndexOf(':');
    if (lastColon <= 0 || lastColon == trimmed.length - 1) {
      throw FormatException(
        'Formato --bind inválido "$raw". Usa HOST:PUERTO (ej. 127.0.0.1:8790).',
      );
    }
    var host = trimmed.substring(0, lastColon).trim();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final port = int.tryParse(trimmed.substring(lastColon + 1).trim());
    if (host.isEmpty || port == null || port < 0 || port > 65535) {
      throw FormatException('Dirección o puerto inválido en --bind "$raw".');
    }
    return (host, port);
  }

  Future<int> run(List<String> args) async {
    if (args.isEmpty ||
        args.contains('--help') ||
        args.contains('-h') ||
        args.first == 'help') {
      _printUsage();
      return 0;
    }

    if (args.first == '--version' || args.first == '-v' || args.first == 'version') {
      _out.writeln('cucusys-server ${CucuSysServerEngine.appVersion}');
      return 0;
    }

    final command = args.first;
    final rest = args.sublist(1);

    try {
      switch (command) {
        case 'init':
          return await _cmdInit(rest);
        case 'serve':
          return await _cmdServe(rest);
        case 'status':
          return await _cmdStatus(rest);
        case 'token':
          return await _cmdToken(rest);
        case 'reset-admin':
          return await _cmdResetAdmin(rest);
        default:
          _err.writeln('Subcomando desconocido: "$command".');
          _printUsage();
          return 2;
      }
    } on FormatException catch (e) {
      _err.writeln('Error: ${e.message}');
      return 2;
    } catch (e) {
      _err.writeln('Error: $e');
      return 1;
    }
  }

  Future<int> _cmdInit(List<String> args) async {
    final parsed = _parseArgs(args, flags: const {'no-env-file'});
    final dataDir = _resolveDataDir(parsed.options);
    final bind = _resolveBind(parsed.options);
    parseBind(bind); // validar formato

    final webDir = parsed.options['web-dir'] ?? _env['CUCUSYS_WEB_DIR'] ?? '';
    final envFilePath = parsed.options['env-file'];
    final writeEnvFile = !parsed.flags.contains('no-env-file');

    final dir = Directory(dataDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (Platform.isLinux || Platform.isMacOS) {
      try {
        await Process.run('chmod', ['700', dir.path]);
      } catch (_) {}
    }

    final engine = CucuSysServerEngine(dataDirectory: dataDir);
    await engine.initialize();
    final created = await engine.ensureInitialAdminToken(
      name: parsed.options['name'] ?? 'Admin inicial',
    );
    await engine.dispose();

    String? envNote;
    if (writeEnvFile && envFilePath != null && envFilePath.trim().isNotEmpty) {
      final envFile = File(envFilePath.trim());
      if (!await envFile.parent.exists()) {
        await envFile.parent.create(recursive: true);
      }
      final buf = StringBuffer()
        ..writeln('# Configuración de cucusys-server')
        ..writeln('CUCUSYS_BIND=$bind')
        ..writeln('CUCUSYS_DATA_DIR=$dataDir')
        ..writeln('CUCUSYS_HISTORY_DAYS=14');
      if (webDir.trim().isNotEmpty) {
        buf.writeln('CUCUSYS_WEB_DIR=${webDir.trim()}');
      }
      await envFile.writeAsString(buf.toString());
      envNote = 'Archivo de entorno escrito en: ${envFile.path}';
    }

    _out.writeln('=== CucuSys Server inicializado ===');
    _out.writeln('Directorio de datos: $dataDir');
    _out.writeln('Dirección configurada: $bind');
    if (envNote != null) _out.writeln(envNote);
    _out.writeln('');

    if (created != null) {
      _out.writeln('Token inicial con rol ADMIN creado (GUÁRDALO AHORA, solo se muestra una vez):');
      _out.writeln('');
      _out.writeln('  ${created.$2}');
      _out.writeln('');
      _out.writeln('ID: ${created.$1.id} · Rol: admin · Prefijo: ${created.$1.tokenPrefix}');
    } else {
      _out.writeln('Ya existe al menos un token ADMIN activo en la bóveda.');
      _out.writeln('Si lo perdiste, ejecuta: cucusys-server reset-admin --data-dir "$dataDir"');
    }

    _out.writeln('');
    _out.writeln('Siguientes pasos:');
    _out.writeln('  1) Arranca el servicio:  sudo systemctl enable --now cucusys-server');
    _out.writeln('     (o en primer plano):  cucusys-server serve --bind $bind --data-dir "$dataDir"');
    _out.writeln('  2) En CucuSys Desktop, elige "Modo Monitor" y pega tu URL + token.');
    _out.writeln('  3) Para exponerlo por red, usa TLS con Nginx/Caddy o una VPN privada.');
    return 0;
  }

  Future<int> _cmdServe(List<String> args) async {
    final parsed = _parseArgs(args, flags: const {'no-auto-refresh'});
    final dataDir = _resolveDataDir(parsed.options);
    final bind = _resolveBind(parsed.options);
    final (host, port) = parseBind(bind);
    final webDir = parsed.options['web-dir'] ?? _env['CUCUSYS_WEB_DIR'];
    final corsOrigin =
        parsed.options['cors-origin'] ?? _env['CUCUSYS_CORS_ORIGIN'];
    final historyDays = int.tryParse(
          parsed.options['history-days'] ??
              _env['CUCUSYS_HISTORY_DAYS'] ??
              '14',
        ) ??
        14;
    final allowIpsRaw =
        (parsed.options['allow-ips'] ?? _env['CUCUSYS_ALLOW_IPS'] ?? '').trim();
    final trustedProxiesRaw = (parsed.options['trusted-proxies'] ??
            _env['CUCUSYS_TRUSTED_PROXIES'] ??
            (allowIpsRaw.isNotEmpty ? '127.0.0.1,::1' : ''))
        .trim();
    final authMaxFailures = int.tryParse(
          parsed.options['auth-max-failures'] ??
              _env['CUCUSYS_AUTH_MAX_FAILURES'] ??
              '10',
        ) ??
        10;
    final authBlockMinutes = int.tryParse(
          parsed.options['auth-block-minutes'] ??
              _env['CUCUSYS_AUTH_BLOCK_MINUTES'] ??
              '15',
        ) ??
        15;

    final ipControl = IpAccessControl.fromStrings(
      allowedCidrs: allowIpsRaw.isEmpty ? const [] : [allowIpsRaw],
      trustedProxies: trustedProxiesRaw.isEmpty ||
              trustedProxiesRaw.toLowerCase() == 'none'
          ? const []
          : [trustedProxiesRaw],
    );
    final rateLimiter = AuthRateLimiter(
      maxFailures: authMaxFailures.clamp(0, 1000),
      blockDuration: Duration(minutes: authBlockMinutes.clamp(1, 1440)),
    );

    final engine = CucuSysServerEngine(
      dataDirectory: dataDir,
      historyRetentionDays: historyDays.clamp(1, 365),
    );
    await engine.initialize();

    final activeTokens = engine.apiTokens.where((t) => !t.revoked).length;
    if (activeTokens == 0) {
      _err.writeln(
        'AVISO: No hay tokens activos en "$dataDir". '
        'Ejecuta "cucusys-server init --data-dir $dataDir" para generar el token admin inicial.',
      );
    }

    final api = CucuSysServerHttpApi(
      engine: engine,
      host: host,
      port: port,
      webDirectory: webDir,
      corsAllowOrigin: corsOrigin,
      ipAccessControl: ipControl,
      rateLimiter: rateLimiter,
    );
    await api.start();

    if (!parsed.flags.contains('no-auto-refresh')) {
      engine.startMonitoringLoop(immediateRefresh: true);
    }

    _out.writeln(
      'cucusys-server v${CucuSysServerEngine.appVersion} escuchando en http://${api.boundAddress}:${api.boundPort}',
    );
    _out.writeln(
      'Datos: $dataDir · Servidores: ${engine.servers.length} · Tokens activos: $activeTokens',
    );
    if (ipControl.isAllowListActive) {
      _out.writeln(
        'Filtro IP activo: ${ipControl.allowedRules.map((r) => r.raw).join(', ')}'
        '${ipControl.trustedProxyRules.isNotEmpty ? ' · Proxies de confianza: ${ipControl.trustedProxyRules.map((r) => r.raw).join(', ')}' : ''}',
      );
    }
    if (rateLimiter.isEnabled) {
      _out.writeln(
        'Protección anti fuerza bruta: máx. ${rateLimiter.maxFailures} fallos/5m -> bloqueo ${authBlockMinutes.clamp(1, 1440)}m',
      );
    }
    if (webDir != null && webDir.isNotEmpty) {
      _out.writeln('Interfaz Web estática: $webDir');
    }

    final stopCompleter = Completer<void>();
    StreamSubscription<ProcessSignal>? sigIntSub;
    StreamSubscription<ProcessSignal>? sigTermSub;

    void requestStop(ProcessSignal signal) {
      if (!stopCompleter.isCompleted) {
        _out.writeln('\nSeñal ${signal.name} recibida. Deteniendo cucusys-server...');
        stopCompleter.complete();
      }
    }

    sigIntSub = ProcessSignal.sigint.watch().listen(requestStop);
    if (!Platform.isWindows) {
      sigTermSub = ProcessSignal.sigterm.watch().listen(requestStop);
    }

    await stopCompleter.future;
    await sigIntSub.cancel();
    await sigTermSub?.cancel();
    await api.stop();
    await engine.dispose();
    _out.writeln('cucusys-server detenido correctamente.');
    return 0;
  }

  Future<int> _cmdStatus(List<String> args) async {
    final parsed = _parseArgs(args);
    final dataDir = _resolveDataDir(parsed.options);
    final bind = _resolveBind(parsed.options);
    final (rawHost, port) = parseBind(bind);
    final checkHost =
        (rawHost == '0.0.0.0' || rawHost == '::') ? '127.0.0.1' : rawHost;

    // 1. Comprobar bóveda local
    final engine = CucuSysServerEngine(dataDirectory: dataDir);
    await engine.initialize();
    final serverCount = engine.servers.length;
    final adminTokens = engine.apiTokens
        .where((t) => !t.revoked && t.role == RemoteServerRole.admin)
        .length;
    final monitorTokens = engine.apiTokens
        .where((t) => !t.revoked && t.role == RemoteServerRole.monitor)
        .length;
    final historyCount = engine.historyStore.allEntries.length;
    await engine.dispose();

    // 2. Comprobar endpoint HTTP /api/v1/health
    bool httpAlive = false;
    String httpDetail = 'no responde';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final uri = Uri.parse('http://$checkHost:$port/api/v1/health');
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 3));
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode == 200) {
        httpAlive = true;
        final map = jsonDecode(body) as Map<String, dynamic>;
        httpDetail =
            'activo (v${map['version']}, uptime ${map['uptimeSeconds']}s)';
      } else {
        httpDetail = 'HTTP ${res.statusCode}';
      }
    } catch (e) {
      httpDetail = 'inactivo ($e)';
    } finally {
      client.close(force: true);
    }

    _out.writeln('=== Estado de cucusys-server ===');
    _out.writeln('Servicio HTTP ($checkHost:$port): $httpDetail');
    _out.writeln('Directorio de datos: $dataDir');
    _out.writeln('Servidores en bóveda: $serverCount');
    _out.writeln('Tokens activos: $adminTokens admin, $monitorTokens monitor');
    _out.writeln('Muestras en historial: $historyCount');
    return httpAlive ? 0 : 1;
  }

  Future<int> _cmdToken(List<String> args) async {
    if (args.isEmpty) {
      _err.writeln('Uso: cucusys-server token <create|list|revoke> [opciones]');
      return 2;
    }
    final sub = args.first;
    final rest = args.sublist(1);

    switch (sub) {
      case 'create':
        final parsed = _parseArgs(rest);
        final dataDir = _resolveDataDir(parsed.options);
        final rawRole = parsed.options['role']?.trim().toLowerCase() ?? 'monitor';
        if (rawRole != 'monitor' && rawRole != 'admin') {
          throw FormatException(
            'Rol inválido "$rawRole". Usa --role monitor o --role admin.',
          );
        }
        final role = RemoteServerRole.fromWire(rawRole);
        final name = parsed.options['name']?.trim().isNotEmpty == true
            ? parsed.options['name']!.trim()
            : 'Token ${role.label}';

        final engine = CucuSysServerEngine(dataDirectory: dataDir);
        await engine.initialize();
        final created = await engine.createToken(name: name, role: role);
        await engine.dispose();

        _out.writeln('Token creado correctamente (solo se muestra una vez):');
        _out.writeln('');
        _out.writeln('  ${created.$2}');
        _out.writeln('');
        _out.writeln(
          'ID: ${created.$1.id} · Nombre: ${created.$1.name} · Rol: ${role.wireValue}',
        );
        return 0;

      case 'list':
        final parsed = _parseArgs(rest);
        final dataDir = _resolveDataDir(parsed.options);
        final engine = CucuSysServerEngine(dataDirectory: dataDir);
        await engine.initialize();
        final tokens = engine.apiTokens;
        await engine.dispose();

        if (tokens.isEmpty) {
          _out.writeln('No hay tokens registrados en $dataDir.');
          return 0;
        }
        _out.writeln('ID                       ROL       ESTADO    PREFIJO               NOMBRE');
        for (final t in tokens) {
          final status = t.revoked ? 'revocado' : 'activo';
          _out.writeln(
            '${t.id.padRight(24)} ${t.role.wireValue.padRight(9)} ${status.padRight(9)} ${t.tokenPrefix.padRight(21)} ${t.name}',
          );
        }
        return 0;

      case 'revoke':
        final parsed = _parseArgs(rest);
        final dataDir = _resolveDataDir(parsed.options);
        final tokenId = parsed.positional.isNotEmpty
            ? parsed.positional.first
            : (parsed.options['id'] ?? '');
        if (tokenId.trim().isEmpty) {
          throw const FormatException(
            'Indica el ID del token a revocar: cucusys-server token revoke <token-id>',
          );
        }
        final engine = CucuSysServerEngine(dataDirectory: dataDir);
        await engine.initialize();
        final ok = await engine.revokeToken(tokenId.trim());
        await engine.dispose();
        if (!ok) {
          _err.writeln('Token no encontrado: $tokenId');
          return 1;
        }
        _out.writeln('Token revocado: $tokenId');
        return 0;

      default:
        _err.writeln('Subcomando token desconocido: "$sub". Usa create, list o revoke.');
        return 2;
    }
  }

  Future<int> _cmdResetAdmin(List<String> args) async {
    final parsed = _parseArgs(args, flags: const {'keep-previous'});
    final dataDir = _resolveDataDir(parsed.options);
    final keepPrevious = parsed.flags.contains('keep-previous');
    final name = parsed.options['name']?.trim().isNotEmpty == true
        ? parsed.options['name']!.trim()
        : 'Admin rescate';

    final engine = CucuSysServerEngine(dataDirectory: dataDir);
    await engine.initialize();
    final created = await engine.resetAdminToken(
      name: name,
      revokePreviousAdmins: !keepPrevious,
    );
    await engine.dispose();

    _out.writeln('Nuevo token ADMIN generado (solo se muestra una vez):');
    _out.writeln('');
    _out.writeln('  ${created.$2}');
    _out.writeln('');
    _out.writeln(
      keepPrevious
          ? 'Los tokens admin anteriores se mantuvieron activos.'
          : 'Todos los tokens admin anteriores fueron revocados.',
    );
    return 0;
  }

  _ParsedArgs _parseArgs(
    List<String> args, {
    Set<String> flags = const {},
  }) {
    final options = <String, String?>{};
    final activeFlags = <String>{};
    final positional = <String>[];

    for (int i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg.startsWith('--')) {
        final raw = arg.substring(2);
        final eq = raw.indexOf('=');
        if (eq > 0) {
          options[raw.substring(0, eq)] = raw.substring(eq + 1);
        } else if (flags.contains(raw)) {
          activeFlags.add(raw);
        } else if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
          options[raw] = args[++i];
        } else {
          activeFlags.add(raw);
        }
      } else {
        positional.add(arg);
      }
    }
    return _ParsedArgs(
      options: options,
      flags: activeFlags,
      positional: positional,
    );
  }

  void _printUsage() {
    _out.writeln('''
cucusys-server ${CucuSysServerEngine.appVersion} — Daemon de monitorización Linux 24/7 sin entorno gráfico

Uso:
  cucusys-server <comando> [opciones]

Comandos:
  init            Inicializa la bóveda y crea el token admin inicial
  serve           Arranca el motor 24/7 y la API HTTP/WebSocket
  status          Muestra el estado del servicio y la bóveda local
  token create    Crea un nuevo token (--role monitor|admin --name "...")
  token list      Lista los tokens registrados (nunca muestra secretos)
  token revoke    Revoca un token existente por su ID
  reset-admin     Revoca admins previos y genera un nuevo token admin de rescate
  version         Muestra la versión del binario

Opciones comunes:
  --bind HOST:PORT            Dirección de escucha (por defecto: $defaultBind o \$CUCUSYS_BIND)
  --data-dir RUTA             Directorio de bóveda e historial (o \$CUCUSYS_DATA_DIR)
  --web-dir RUTA              Carpeta estática de CucuSys Web opcional (o \$CUCUSYS_WEB_DIR)
  --history-days N            Días de retención en history.jsonl (por defecto: 14)
  --allow-ips LISTA           Lista blanca de IPs/CIDR (ej. 192.168.1.0/24,203.0.113.10 o \$CUCUSYS_ALLOW_IPS)
  --trusted-proxies LISTA     Proxies inversos de confianza para X-Forwarded-For (ej. 127.0.0.1,::1 o "none")
  --auth-max-failures N       Fallos 401 en 5 min antes de bloqueo temporal (defecto: 10, 0=desactivado)
  --auth-block-minutes N      Minutos de bloqueo IP tras superar fallos (defecto: 15)
''');
  }
}

class _ParsedArgs {
  const _ParsedArgs({
    required this.options,
    required this.flags,
    required this.positional,
  });

  final Map<String, String?> options;
  final Set<String> flags;
  final List<String> positional;
}
