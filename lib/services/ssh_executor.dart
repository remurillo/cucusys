import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;

import '../models/server_profile.dart';
import '../models/sftp_entry.dart';
import '../utils/formatters.dart';

/// Excepción lanzada cuando la huella SSH del host remoto ha cambiado respecto
/// a la almacenada en la bóveda (protección TOFU frente a MITM o reinstalación).
class HostKeyMismatchException implements Exception {
  const HostKeyMismatchException({
    required this.serverId,
    required this.host,
    required this.port,
    required this.expectedFingerprint,
    required this.actualFingerprint,
    required this.keyType,
  });

  final String serverId;
  final String host;
  final int port;
  final String expectedFingerprint;
  final String actualFingerprint;
  final String keyType;

  @override
  String toString() =>
      'ALERTA SEGURIDAD SSH: La huella del host $host:$port cambió '
      '(esperada: $expectedFingerprint, recibida: $actualFingerprint [$keyType]). '
      'Confirma explícitamente antes de reconectar.';
}

typedef HostKeyObservedCallback = Future<void> Function(
  String serverId,
  String fingerprint,
  String keyType,
);

typedef HostKeyMismatchCallback = void Function(
  HostKeyMismatchException mismatch,
);

class CommandResult {
  const CommandResult({
    required this.stdout,
    required this.stderr,
    required this.exitCode,
    required this.latencyMs,
  });

  final String stdout;
  final String stderr;
  final int exitCode;
  final int latencyMs;

  bool get isSuccess => exitCode == 0;
}

class _PooledClient {
  _PooledClient({
    required this.client,
    required this.fingerprint,
  });

  final SSHClient client;
  final String fingerprint;
}

class SshExecutor {
  SshExecutor({
    this.onHostKeyObserved,
    this.onHostKeyMismatch,
  });

  HostKeyObservedCallback? onHostKeyObserved;
  HostKeyMismatchCallback? onHostKeyMismatch;

  final Map<String, _PooledClient> _pool = {};
  final Map<String, Future<SSHClient>> _connecting = {};
  final Map<String, Future<void>> _hostLocks = {};
  final Map<String, _AsyncSemaphore> _hostSemaphores = {};
  final Set<String> _verifiedSystemHosts = {};
  String? _controlDir;

  static const int maxConcurrentChannelsPerHost = 4;

  /// Calcula la huella estándar OpenSSH `SHA256:<base64>` a partir de una clave pública base64.
  static Future<String> computeSha256FingerprintFromBase64Key(
    String base64Key,
  ) async {
    final keyBytes = base64Decode(base64Key.trim());
    final digest = await Sha256().hash(keyBytes);
    final b64 = base64Encode(digest.bytes).replaceAll('=', '');
    return 'SHA256:$b64';
  }

  /// Parsea la salida de `ssh-keyscan` devolviendo lista de `(keyType, SHA256:...)`.
  static Future<List<(String keyType, String fingerprint)>>
      parseKeyscanFingerprints(String keyscanOutput) async {
    final results = <(String, String)>[];
    for (final raw in const LineSplitter().convert(keyscanOutput)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 3) continue;
      final keyType = parts[1].trim();
      final keyB64 = parts[2].trim();
      if (keyType.isEmpty || keyB64.isEmpty) continue;
      try {
        final fp = await computeSha256FingerprintFromBase64Key(keyB64);
        results.add((keyType, fp));
      } catch (_) {}
    }
    return results;
  }

  /// Evalúa una lista de huellas escaneadas frente a la huella esperada en la bóveda (TOFU).
  static ({
    bool matched,
    String? observedFingerprint,
    String? observedKeyType,
    HostKeyMismatchException? mismatch,
  }) evaluateTofu({
    required ServerProfile server,
    required List<(String keyType, String fingerprint)> scannedKeys,
  }) {
    if (scannedKeys.isEmpty) {
      return (
        matched: true,
        observedFingerprint: null,
        observedKeyType: null,
        mismatch: null,
      );
    }

    final expected = server.sshHostKeyFingerprint?.trim();
    if (expected == null || expected.isEmpty) {
      // TOFU: primera conexión, elegir ed25519 > ecdsa > rsa > primera disponible
      final preferred = scannedKeys.firstWhere(
        (k) => k.$1.contains('ed25519'),
        orElse: () => scannedKeys.firstWhere(
          (k) => k.$1.contains('ecdsa'),
          orElse: () => scannedKeys.first,
        ),
      );
      return (
        matched: true,
        observedFingerprint: preferred.$2,
        observedKeyType: preferred.$1,
        mismatch: null,
      );
    }

    // Buscar coincidencia exacta con la huella guardada
    for (final k in scannedKeys) {
      if (k.$2 == expected) {
        return (
          matched: true,
          observedFingerprint: k.$2,
          observedKeyType: k.$1,
          mismatch: null,
        );
      }
    }

    // Ninguna clave coincide -> alerta crítica de cambio de clave de host
    final preferred = scannedKeys.firstWhere(
      (k) =>
          server.sshHostKeyType != null && k.$1 == server.sshHostKeyType ||
          k.$1.contains('ed25519'),
      orElse: () => scannedKeys.first,
    );
    return (
      matched: false,
      observedFingerprint: preferred.$2,
      observedKeyType: preferred.$1,
      mismatch: HostKeyMismatchException(
        serverId: server.id,
        host: server.host,
        port: server.port,
        expectedFingerprint: expected,
        actualFingerprint: preferred.$2,
        keyType: preferred.$1,
      ),
    );
  }

  static const Duration defaultTimeout = Duration(seconds: 12);

  String _profileFingerprint(ServerProfile s) =>
      '${s.host}:${s.port}:${s.username}:${s.authMethod.wireValue}:${s.privateKeyPath ?? ''}:${s.password?.hashCode ?? 0}:${s.passphrase?.hashCode ?? 0}';

  String _controlPathTemplate() {
    if (_controlDir == null) {
      final runtime = Platform.environment['XDG_RUNTIME_DIR'];
      final base =
          (runtime != null && runtime.isNotEmpty) ? runtime : '/tmp';
      final suffix = (runtime != null && runtime.isNotEmpty)
          ? 'cucusys-ssh'
          : 'cucusys-ssh-${(Platform.environment['USER'] ?? 'u$pid').replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}';
      final dir = Directory(p.join(base, suffix));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
        if (Platform.isLinux || Platform.isMacOS) {
          try {
            Process.runSync('chmod', ['700', dir.path]);
          } catch (_) {}
        }
      }
      _controlDir = dir.path;
    }
    return p.join(_controlDir!, 'cm-%C');
  }

  /// Limita los canales SSH simultáneos por servidor para respetar `MaxSessions`
  /// de OpenSSH (defecto 10) y evitar desconexiones en cascada.
  Future<T> _withHostSemaphore<T>(
    String hostKey,
    Future<T> Function() action,
  ) {
    final sem = _hostSemaphores.putIfAbsent(
      hostKey,
      () => _AsyncSemaphore(maxConcurrentChannelsPerHost),
    );
    return sem.run(action);
  }

  /// Ejecuta un proceso del sistema con timeout real: mata el proceso OS
  /// (`SIGTERM` -> `SIGKILL`) si vence el tiempo para no dejar procesos `ssh` huérfanos.
  Future<ProcessResult> _runProcessWithTimeout(
    String executable,
    List<String> args,
    Duration timeout,
  ) async {
    final proc = await Process.start(executable, args);
    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();
    final outDone = proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stdoutBuf.write)
        .asFuture<void>();
    final errDone = proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stderrBuf.write)
        .asFuture<void>();

    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      try {
        proc.kill(ProcessSignal.sigterm);
      } catch (_) {}
      Timer(const Duration(seconds: 2), () {
        try {
          proc.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
    });

    try {
      final code = await proc.exitCode;
      await Future.wait([outDone, errDone]).timeout(
        const Duration(seconds: 2),
        onTimeout: () => const [null, null],
      );
      if (timedOut) {
        throw TimeoutException(
          'Timeout (${timeout.inSeconds}s) ejecutando $executable',
          timeout,
        );
      }
      return ProcessResult(proc.pid, code, stdoutBuf.toString(), stderrBuf.toString());
    } finally {
      timer.cancel();
    }
  }

  /// Serializa ligeramente el acceso por servidor para que la primera llamada
  /// establezca el ControlMaster sin golpear `MaxStartups` de OpenSSH.
  Future<T> _withHostQueue<T>(String hostKey, Future<T> Function() action) async {
    final previous = _hostLocks[hostKey] ?? Future<void>.value();
    final completer = Completer<void>();
    _hostLocks[hostKey] = previous.then((_) => completer.future);
    await previous;
    try {
      return await action();
    } finally {
      completer.complete();
    }
  }

  /// Cierra la conexión en caché para un servidor (p.ej. al editar credenciales).
  void disconnect(String serverId) {
    final pooled = _pool.remove(serverId);
    if (pooled != null) {
      try {
        pooled.client.close();
      } catch (_) {}
    }
    _verifiedSystemHosts.removeWhere((k) => k.startsWith('$serverId::'));
  }

  /// Cierra todas las conexiones activas.
  void disposeAll() {
    for (final entry in _pool.values) {
      try {
        entry.client.close();
      } catch (_) {}
    }
    _pool.clear();
  }

  /// Ejecuta un comando en el servidor remoto.
  Future<CommandResult> runCommand(
    ServerProfile server,
    String command, {
    bool withSudo = false,
    Duration timeout = defaultTimeout,
  }) async {
    final effectiveCommand = _wrapSudoIfNeeded(server, command, withSudo);
    final sw = Stopwatch()..start();

    if (server.authMethod == AuthMethod.sshAgent) {
      return _runViaSystemSsh(server, effectiveCommand, timeout: timeout, sw: sw);
    }

    final hostKey = '${server.id}::${server.username}@${server.host}:${server.port}';
    return _withHostSemaphore(hostKey, () async {
      SSHClient? client;
      try {
        client = await _getOrConnect(server, timeout: timeout);
        final res = await client
            .runWithResult(effectiveCommand)
            .timeout(timeout);
        sw.stop();
        return CommandResult(
          stdout: utf8.decode(res.stdout, allowMalformed: true),
          stderr: utf8.decode(res.stderr, allowMalformed: true),
          exitCode: res.exitCode ?? 0,
          latencyMs: sw.elapsedMilliseconds,
        );
      } catch (e) {
        final shouldDisconnect = client == null ||
            client.isClosed ||
            e is TimeoutException ||
            e is SocketException ||
            e is SSHAuthFailError ||
            e is HostKeyMismatchException;
        if (shouldDisconnect) {
          disconnect(server.id);
        }
        rethrow;
      }
    });
  }

  /// Prueba rápida de conectividad SSH.
  Future<CommandResult> testConnection(ServerProfile server) {
    return runCommand(
      server,
      'echo "CUCUSYS_OK:\$(hostname):\$(whoami)"',
      timeout: const Duration(seconds: 10),
    );
  }

  /// Ejecuta un comando en streaming continuo (p. ej. `tail -f`) emitiendo líneas en tiempo real.
  /// Cancelar la suscripción detiene automáticamente la sesión/proceso SSH remoto.
  Stream<String> streamCommand(
    ServerProfile server,
    String command, {
    bool withSudo = false,
  }) {
    final effectiveCommand = _wrapSudoIfNeeded(server, command, withSudo);
    final controller = StreamController<String>();

    Process? proc;
    SSHSession? session;
    StreamSubscription<String>? subOut;
    StreamSubscription<String>? subErr;
    bool cancelled = false;

    void cleanup() {
      cancelled = true;
      subOut?.cancel();
      subErr?.cancel();
      try {
        proc?.kill(ProcessSignal.sigterm);
      } catch (_) {}
      try {
        session?.close();
      } catch (_) {}
    }

    controller.onCancel = cleanup;

    Future<void>(() async {
      try {
        if (server.authMethod == AuthMethod.sshAgent) {
          final args = <String>[
            '-p',
            '${server.port}',
            '-o',
            'BatchMode=yes',
            '-o',
            'ConnectTimeout=10',
            '-o',
            'StrictHostKeyChecking=accept-new',
            '-o',
            'ControlMaster=auto',
            '-o',
            'ControlPersist=120',
            '-o',
            'ControlPath=${_controlPathTemplate()}',
            '${server.username}@${server.host}',
            effectiveCommand,
          ];
          proc = await Process.start('ssh', args);
          if (cancelled) {
            cleanup();
            return;
          }
          subOut = proc!.stdout
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .listen(
                (line) {
                  if (!controller.isClosed) controller.add(line);
                },
                onError: (Object e) {
                  if (!controller.isClosed) controller.addError(e);
                },
                onDone: () {
                  if (!controller.isClosed) controller.close();
                },
              );
          subErr = proc!.stderr
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .listen((_) {});
        } else {
          final client = await _getOrConnect(server);
          if (cancelled) return;
          session = await client.execute(effectiveCommand);
          if (cancelled) {
            cleanup();
            return;
          }
          subOut = session!.stdout
              .cast<List<int>>()
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .listen(
                (line) {
                  if (!controller.isClosed) controller.add(line);
                },
                onError: (Object e) {
                  if (!controller.isClosed) controller.addError(e);
                },
                onDone: () {
                  if (!controller.isClosed) controller.close();
                },
              );
          subErr = session!.stderr
              .cast<List<int>>()
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .listen((_) {});
        }
      } catch (e) {
        if (!controller.isClosed) {
          controller.addError(e);
          await controller.close();
        }
      }
    });

    return controller.stream;
  }

  /// Comprueba si un binario local (p. ej. `logstalgia`) está instalado en el sistema Linux.
  Future<bool> isLocalBinaryAvailable(String binary) async {
    try {
      final res = await Process.run('which', [binary]);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Lanza Logstalgia nativo de escritorio conectado por SSH al log remoto (requiere `logstalgia` instalado).
  Future<void> launchExternalLogstalgia(
    ServerProfile server,
    String remoteLogPath, {
    List<String>? remoteLogPaths,
  }) async {
    final available = await isLocalBinaryAvailable('logstalgia');
    if (!available) {
      throw Exception(
        'Logstalgia externo no está instalado en este PC. Instálalo con: sudo apt install logstalgia',
      );
    }

    final targets = (remoteLogPaths != null && remoteLogPaths.isNotEmpty)
        ? remoteLogPaths
        : <String>[remoteLogPath];
    final remoteCmd = targets.length > 1
        ? "tail -n 20 -F ${targets.map(shellQuote).join(' ')} 2>/dev/null | grep --line-buffered -v '^==> '"
        : 'tail -n 60 -F ${shellQuote(targets.first)}';

    final sshParts = <String>[
      'ssh',
      '-p',
      '${server.port}',
      '-o',
      'StrictHostKeyChecking=accept-new',
      if (server.authMethod == AuthMethod.privateKey &&
          server.privateKeyPath != null &&
          server.privateKeyPath!.isNotEmpty) ...[
        '-i',
        shellQuote(server.privateKeyPath!),
      ],
      shellQuote('${server.username}@${server.host}'),
      shellQuote(remoteCmd),
    ];
    final pipeline =
        '${sshParts.join(' ')} | logstalgia --title ${shellQuote("CucuSys · ${server.name}")} -';
    await Process.start('sh', ['-c', pipeline], mode: ProcessStartMode.detached);
  }

  /// Lista entradas de un directorio remoto por SFTP (o fallback vía SSH para ssh-agent).
  Future<List<SftpEntry>> listDirectory(
    ServerProfile server,
    String remotePath,
  ) async {
    final cleanPath = remotePath.trim().isEmpty ? '/' : remotePath.trim();

    if (server.authMethod == AuthMethod.sshAgent) {
      return _listDirectoryViaSsh(server, cleanPath);
    }

    final client = await _getOrConnect(server);
    final sftp = await client.sftp();
    try {
      final items = await sftp.listdir(cleanPath);
      final entries = <SftpEntry>[];
      for (final item in items) {
        if (item.filename == '.' || item.filename == '..') continue;
        final full = cleanPath == '/'
            ? '/${item.filename}'
            : '$cleanPath/${item.filename}';
        final isDir = item.attr.isDirectory;
        final isLink = item.attr.isSymbolicLink;
        final size = item.attr.size ?? 0;
        final mtime = item.attr.modifyTime;
        final perms = item.longname.split(RegExp(r'\s+')).firstOrNull ?? '';
        entries.add(
          SftpEntry(
            name: item.filename,
            fullPath: full,
            isDirectory: isDir,
            isSymlink: isLink,
            sizeBytes: size,
            permissions: perms,
            modifiedAt: mtime != null
                ? DateTime.fromMillisecondsSinceEpoch(mtime * 1000)
                : null,
          ),
        );
      }
      entries.sort((a, b) {
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      return entries;
    } finally {
      sftp.close();
    }
  }

  /// Lee el contenido de texto de un archivo remoto (limitado a maxBytes para evitar bloqueos).
  Future<String> readRemoteTextFile(
    ServerProfile server,
    String remotePath, {
    int maxBytes = 256 * 1024,
  }) async {
    if (server.authMethod == AuthMethod.sshAgent) {
      final res = await runCommand(
        server,
        'head -c $maxBytes ${shellQuote(remotePath)}',
      );
      if (!res.isSuccess && res.stdout.isEmpty) {
        throw Exception(res.stderr.trim().isEmpty ? 'No se pudo leer el archivo' : res.stderr.trim());
      }
      return res.stdout;
    }

    final client = await _getOrConnect(server);
    final sftp = await client.sftp();
    try {
      final file = await sftp.open(remotePath);
      try {
        final bytes = await file.readBytes(length: maxBytes);
        return utf8.decode(bytes, allowMalformed: true);
      } finally {
        await file.close();
      }
    } finally {
      sftp.close();
    }
  }

  /// Descarga un archivo remoto a una ruta local en Linux.
  Future<File> downloadRemoteFile(
    ServerProfile server,
    String remotePath,
    String localDestinationDir,
  ) async {
    final destDir = Directory(localDestinationDir);
    if (!await destDir.exists()) {
      await destDir.create(recursive: true);
    }
    final localFile = File(p.join(destDir.path, p.basename(remotePath)));

    if (server.authMethod == AuthMethod.sshAgent) {
      final scpHost = server.host.contains(':') && !server.host.startsWith('[')
          ? '[${server.host}]'
          : server.host;
      final args = <String>[
        '-P',
        '${server.port}',
        '-o',
        'BatchMode=yes',
        '-o',
        'StrictHostKeyChecking=accept-new',
        '${server.username}@$scpHost:$remotePath',
        localFile.path,
      ];
      final res = await Process.run('scp', args);
      if (res.exitCode != 0) {
        throw Exception('Error en scp: ${res.stderr}');
      }
      return localFile;
    }

    final client = await _getOrConnect(server);
    final sftp = await client.sftp();
    try {
      final remoteFile = await sftp.open(remotePath);
      try {
        final sink = localFile.openWrite();
        await for (final chunk in remoteFile.read()) {
          sink.add(chunk);
        }
        await sink.close();
        return localFile;
      } finally {
        await remoteFile.close();
      }
    } finally {
      sftp.close();
    }
  }

  /// Abre la carpeta SFTP del servidor en el gestor de archivos del sistema Linux.
  Future<void> openSystemSftp(ServerProfile server, {String? remotePath}) async {
    final path = remotePath ?? server.defaultRemotePath;
    final normalized = path.isEmpty ? '/' : (path.startsWith('/') ? path : '/$path');
    final portPart = server.port == 22 ? '' : ':${server.port}';
    final uri = 'sftp://${server.username}@${server.host}$portPart$normalized';
    await Process.start('xdg-open', [uri], mode: ProcessStartMode.detached);
  }

  /// Abre una sesión SSH interactiva en la terminal del sistema Linux.
  Future<void> openSystemTerminal(
    ServerProfile server, {
    String preferredTerminal = 'auto',
  }) async {
    final sshArgs = <String>[
      'ssh',
      '-p',
      '${server.port}',
      if (server.authMethod == AuthMethod.privateKey &&
          server.privateKeyPath != null &&
          server.privateKeyPath!.isNotEmpty) ...[
        '-i',
        server.privateKeyPath!,
      ],
      '${server.username}@${server.host}',
    ];

    final candidates = <String>[
      if (preferredTerminal != 'auto' && preferredTerminal.isNotEmpty)
        preferredTerminal,
      'gnome-terminal',
      'kgx',
      'konsole',
      'xfce4-terminal',
      'mate-terminal',
      'alacritty',
      'kitty',
      'x-terminal-emulator',
    ];

    for (final term in candidates) {
      final which = await Process.run('which', [term]);
      if (which.exitCode != 0) continue;

      final List<String> args;
      switch (term) {
        case 'gnome-terminal':
        case 'kgx':
          args = ['--', ...sshArgs];
          break;
        case 'konsole':
        case 'alacritty':
        case 'x-terminal-emulator':
          args = ['-e', ...sshArgs];
          break;
        case 'xfce4-terminal':
        case 'mate-terminal':
          args = ['-e', sshArgs.map(shellQuote).join(' ')];
          break;
        case 'kitty':
          args = sshArgs;
          break;
        default:
          args = ['-e', ...sshArgs];
      }

      await Process.start(term, args, mode: ProcessStartMode.detached);
      return;
    }

    throw Exception(
      'No se encontró ningún emulador de terminal compatible instalado en el sistema.',
    );
  }

  Future<SSHClient> _getOrConnect(
    ServerProfile server, {
    Duration timeout = defaultTimeout,
  }) async {
    final fp = _profileFingerprint(server);
    final existing = _pool[server.id];
    if (existing != null) {
      if (existing.fingerprint == fp && !existing.client.isClosed) {
        return existing.client;
      }
      disconnect(server.id);
    }

    final inflight = _connecting[server.id];
    if (inflight != null) return inflight;

    final future = _connectInternal(server, fp, timeout);
    _connecting[server.id] = future;
    try {
      return await future;
    } finally {
      _connecting.remove(server.id);
    }
  }

  Future<SSHClient> _connectInternal(
    ServerProfile server,
    String fp,
    Duration timeout,
  ) async {
    final socket = await SSHSocket.connect(
      server.host,
      server.port,
      timeout: timeout,
    );

    List<SSHKeyPair>? identities;
    if (server.authMethod == AuthMethod.privateKey) {
      final keyPath = server.privateKeyPath?.trim();
      if (keyPath == null || keyPath.isEmpty) {
        socket.destroy();
        throw Exception('No se ha configurado la ruta de la clave privada SSH.');
      }
      final keyFile = File(keyPath);
      if (!await keyFile.exists()) {
        socket.destroy();
        throw Exception('No existe la clave privada en: $keyPath');
      }
      final pemText = await keyFile.readAsString();
      identities = SSHKeyPair.fromPem(
        pemText,
        (server.passphrase != null && server.passphrase!.isNotEmpty)
            ? server.passphrase
            : null,
      );
    }

    final password = server.password;
    HostKeyMismatchException? detectedMismatch;
    final client = SSHClient(
      socket,
      username: server.username,
      identities: identities,
      onVerifyHostKey: (String type, List<int> rawFingerprint) async {
        final actualFp = utf8.decode(rawFingerprint, allowMalformed: true).trim();
        final expected = server.sshHostKeyFingerprint?.trim();
        if (expected == null || expected.isEmpty) {
          if (actualFp.isNotEmpty) {
            await onHostKeyObserved?.call(server.id, actualFp, type);
          }
          return true;
        }
        if (actualFp == expected) {
          return true;
        }
        detectedMismatch = HostKeyMismatchException(
          serverId: server.id,
          host: server.host,
          port: server.port,
          expectedFingerprint: expected,
          actualFingerprint: actualFp,
          keyType: type,
        );
        onHostKeyMismatch?.call(detectedMismatch!);
        return false;
      },
      onPasswordRequest: server.authMethod == AuthMethod.password
          ? () => password ?? ''
          : null,
      onUserInfoRequest: server.authMethod == AuthMethod.password
          ? (request) => List<String>.filled(request.prompts.length, password ?? '')
          : null,
      keepAliveInterval: const Duration(seconds: 25),
      handshakeTimeout: timeout,
      authTimeout: timeout,
    );

    try {
      await client.authenticated.timeout(timeout);
    } catch (_) {
      if (detectedMismatch != null) {
        throw detectedMismatch!;
      }
      rethrow;
    }
    _pool[server.id] = _PooledClient(client: client, fingerprint: fp);
    return client;
  }

  Future<void> _verifySystemSshHostKey(
    ServerProfile server,
    Duration timeout,
  ) async {
    final cacheKey =
        '${server.id}::${server.host}:${server.port}::${server.sshHostKeyFingerprint ?? ''}';
    if (_verifiedSystemHosts.contains(cacheKey)) return;

    try {
      final scan = await _runProcessWithTimeout(
        'ssh-keyscan',
        [
          '-p',
          '${server.port}',
          '-T',
          '${timeout.inSeconds.clamp(3, 8)}',
          server.host,
        ],
        timeout,
      );
      if (scan.exitCode != 0) return;
      final scanned = await parseKeyscanFingerprints(scan.stdout as String);
      if (scanned.isEmpty) return;

      final eval = evaluateTofu(server: server, scannedKeys: scanned);
      if (!eval.matched && eval.mismatch != null) {
        onHostKeyMismatch?.call(eval.mismatch!);
        throw eval.mismatch!;
      }

      if ((server.sshHostKeyFingerprint == null ||
              server.sshHostKeyFingerprint!.isEmpty) &&
          eval.observedFingerprint != null &&
          eval.observedKeyType != null) {
        await onHostKeyObserved?.call(
          server.id,
          eval.observedFingerprint!,
          eval.observedKeyType!,
        );
      }
      _verifiedSystemHosts.add(cacheKey);
    } on HostKeyMismatchException {
      rethrow;
    } catch (_) {
      // Si ssh-keyscan no está disponible en el entorno local, no bloquear la conexión.
    }
  }

  Future<CommandResult> _runViaSystemSsh(
    ServerProfile server,
    String command, {
    required Duration timeout,
    required Stopwatch sw,
  }) async {
    final hostKey = '${server.username}@${server.host}:${server.port}';
    final controlPath = _controlPathTemplate();

    Future<CommandResult> attempt() async {
      final args = <String>[
        '-p',
        '${server.port}',
        '-o',
        'BatchMode=yes',
        '-o',
        'ConnectTimeout=${timeout.inSeconds}',
        '-o',
        'ServerAliveInterval=5',
        '-o',
        'ServerAliveCountMax=2',
        '-o',
        'StrictHostKeyChecking=accept-new',
        '-o',
        'ControlMaster=auto',
        '-o',
        'ControlPersist=120',
        '-o',
        'ControlPath=$controlPath',
        '${server.username}@${server.host}',
        command,
      ];

      final res = await _runProcessWithTimeout(
        'ssh',
        args,
        timeout + const Duration(seconds: 2),
      );
      sw.stop();

      if (res.exitCode == 255) {
        final err = (res.stderr as String).trim();
        throw Exception(
          err.isEmpty ? 'Error de conexión SSH (código 255)' : err,
        );
      }

      return CommandResult(
        stdout: res.stdout as String,
        stderr: res.stderr as String,
        exitCode: res.exitCode,
        latencyMs: sw.elapsedMilliseconds,
      );
    }

    // Usamos cola por servidor para no disparar 11 handshakes simultáneos (MaxStartups)
    // y reutilizar la misma conexión SSH multiplexada (ControlMaster).
    return _withHostQueue(hostKey, () async {
      await _verifySystemSshHostKey(server, timeout);
      try {
        return await attempt();
      } catch (e) {
        final msg = e.toString();
        if (msg.contains('Connection reset') ||
            msg.contains('kex_exchange_identification') ||
            msg.contains('ControlSocket')) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          return attempt();
        }
        rethrow;
      }
    });
  }

  Future<List<SftpEntry>> _listDirectoryViaSsh(
    ServerProfile server,
    String cleanPath,
  ) async {
    final cmd =
        'LC_ALL=C ls -la --time-style=+%s ${shellQuote(cleanPath)} 2>/dev/null || LC_ALL=C ls -la ${shellQuote(cleanPath)}';
    final res = await runCommand(server, cmd);
    if (!res.isSuccess && res.stdout.trim().isEmpty) {
      throw Exception(res.stderr.trim().isEmpty
          ? 'No se pudo listar $cleanPath'
          : res.stderr.trim());
    }

    final entries = <SftpEntry>[];
    for (final line in const LineSplitter().convert(res.stdout)) {
      if (line.startsWith('total ') || line.trim().isEmpty) continue;
      final match = RegExp(
        r'^([dlcbps-][rwxstST-]{9}[+.]?)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+(\d+)\s+(.+)$',
      ).firstMatch(line);
      if (match == null) continue;
      final perms = match.group(1)!;
      final size = int.tryParse(match.group(2)!) ?? 0;
      final epoch = int.tryParse(match.group(3)!) ?? 0;
      var rawName = match.group(4)!.trim();
      final isLink = perms.startsWith('l');
      if (isLink && rawName.contains(' -> ')) {
        rawName = rawName.split(' -> ').first;
      }
      if (rawName == '.' || rawName == '..') continue;
      final full = cleanPath == '/' ? '/$rawName' : '$cleanPath/$rawName';
      entries.add(
        SftpEntry(
          name: rawName,
          fullPath: full,
          isDirectory: perms.startsWith('d'),
          isSymlink: isLink,
          sizeBytes: size,
          permissions: perms,
          modifiedAt: epoch > 0
              ? DateTime.fromMillisecondsSinceEpoch(epoch * 1000)
              : null,
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  String _wrapSudoIfNeeded(
    ServerProfile server,
    String command,
    bool withSudo,
  ) {
    if (!withSudo || !server.useSudo || server.username == 'root') {
      return command;
    }
    const wrapper =
        'CUCUSYS_SSH_CLIENT="\$1"; export CUCUSYS_SSH_CLIENT; exec sh -c "\$2"';
    if (server.authMethod == AuthMethod.password &&
        server.password != null &&
        server.password!.isNotEmpty) {
      return '__CS_IP=\$(printf "%s" "\${SSH_CLIENT:-}" | awk \'{print \$1}\'); '
          'printf "%s\\n" ${shellQuote(server.password!)} | '
          'sudo -S -p "" sh -c ${shellQuote(wrapper)} _ "\$__CS_IP" ${shellQuote(command)}';
    }
    return '__CS_IP=\$(printf "%s" "\${SSH_CLIENT:-}" | awk \'{print \$1}\'); '
        'sudo -n sh -c ${shellQuote(wrapper)} _ "\$__CS_IP" ${shellQuote(command)}';
  }
}

/// Semáforo asíncrono simple para limitar canales SSH concurrentes por host.
class _AsyncSemaphore {
  _AsyncSemaphore(this._max);

  final int _max;
  int _active = 0;
  final List<Completer<void>> _waiters = [];

  Future<T> run<T>(Future<T> Function() action) async {
    if (_active >= _max) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    _active++;
    try {
      return await action();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) {
        _waiters.removeAt(0).complete();
      }
    }
  }
}
