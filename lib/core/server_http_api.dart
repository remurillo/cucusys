import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../models/app_mode_models.dart';
import '../models/app_settings.dart';
import '../models/monitoring_models.dart';
import '../models/notification_models.dart';
import '../models/server_profile.dart';
import '../utils/formatters.dart';
import 'ip_access_control.dart';
import 'server_auth_models.dart';
import 'server_engine.dart';
import 'web_access_manager.dart';

/// Servidor HTTP REST + WebSocket 100 % Dart puro (`dart:io`) para `cucusys-server`.
///
/// Implementa:
/// - Autenticación por token Bearer (hashes SHA-256) con roles `monitor` (solo lectura)
///   y `admin` (gestión completa).
/// - Redacción automática de secretos en respuestas para tokens `monitor`.
/// - WebSocket en vivo (`/api/v1/ws`) para sincronización de estado en tiempo real.
/// - Servicio opcional de ficheros estáticos (`webDirectory`) para Flutter Web (Etapa 3.3).
class CucuSysServerHttpApi {
  CucuSysServerHttpApi({
    required this.engine,
    this.host = '127.0.0.1',
    this.port = 8790,
    this.webDirectory,
    this.corsAllowOrigin,
    IpAccessControl? ipAccessControl,
    AuthRateLimiter? rateLimiter,
    WebAccessManager? webAccessManager,
  })  : _ipAccessControl = ipAccessControl ?? IpAccessControl(),
        rateLimiter = rateLimiter ?? AuthRateLimiter(),
        webAccessManager = webAccessManager ?? WebAccessManager();

  final CucuSysServerEngine engine;
  final String host;
  final int port;
  final String? webDirectory;
  final String? corsAllowOrigin;
  IpAccessControl _ipAccessControl;
  final AuthRateLimiter rateLimiter;
  final WebAccessManager webAccessManager;

  IpAccessControl get ipAccessControl => _ipAccessControl;

  HttpServer? _httpServer;
  final Set<WebSocket> _wsClients = {};
  final Set<WebSocket> _logWsClients = {};
  final Map<WebSocket, String> _wsTokenByClient = {};
  StreamSubscription<Map<String, dynamic>>? _engineSub;

  static const int _maxJsonBodyBytes = 1024 * 1024; // 1 MiB
  static const int _maxConcurrentLogStreams = 12;

  int get boundPort => _httpServer?.port ?? port;
  String get boundAddress => _httpServer?.address.address ?? host;
  int get connectedWebSockets => _wsClients.length;

  Future<void> start() async {
    if (_httpServer != null) return;
    _httpServer = await HttpServer.bind(host, port);
    _engineSub = engine.eventStream.listen(_broadcastWsEvent);
    _httpServer!.listen(
      _handleRequest,
      onError: (_) {},
    );
  }

  Future<void> stop() async {
    await _engineSub?.cancel();
    _engineSub = null;
    for (final ws in [
      ...List<WebSocket>.from(_wsClients),
      ...List<WebSocket>.from(_logWsClients),
    ]) {
      try {
        await ws.close(WebSocketStatus.goingAway, 'server_stopping');
      } catch (_) {}
    }
    _wsClients.clear();
    _logWsClients.clear();
    _wsTokenByClient.clear();
    await _httpServer?.close(force: true);
    _httpServer = null;
  }

  Future<void> _closeWebSocketsForToken(String tokenId) async {
    final toClose = _wsTokenByClient.entries
        .where((e) => e.value == tokenId)
        .map((e) => e.key)
        .toList();
    for (final ws in toClose) {
      _wsClients.remove(ws);
      _logWsClients.remove(ws);
      _wsTokenByClient.remove(ws);
      try {
        await ws.close(4001, 'token_revoked');
      } catch (_) {}
    }
  }

  void _broadcastWsEvent(Map<String, dynamic> event) {
    if (_wsClients.isEmpty) return;
    final payload = jsonEncode(event);
    for (final ws in List<WebSocket>.from(_wsClients)) {
      if (ws.readyState != WebSocket.open) {
        _wsClients.remove(ws);
        continue;
      }
      try {
        ws.add(payload);
      } catch (_) {
        _wsClients.remove(ws);
      }
    }
  }

  String _resolveClientIp(HttpRequest req) {
    final peerIp = req.connectionInfo?.remoteAddress.address ?? '';
    return ipAccessControl.resolveClientIp(
      remoteAddress: peerIp,
      xForwardedFor: req.headers.value('x-forwarded-for'),
      xRealIp: req.headers.value('x-real-ip'),
    );
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      await _handleRequestInner(req);
    } catch (e) {
      try {
        await _sendJson(req.response, HttpStatus.internalServerError, {
          'error': e.toString(),
        });
      } catch (_) {
        try {
          await req.response.close();
        } catch (_) {}
      }
    }
  }

  Future<void> _handleRequestInner(HttpRequest req) async {
    _applySecurityHeaders(req.response);

    final path = req.uri.path;
    final peerIp = req.connectionInfo?.remoteAddress.address ?? '';
    final hasProxyHeaders =
        (req.headers.value('x-forwarded-for')?.trim().isNotEmpty ?? false) ||
            (req.headers.value('x-real-ip')?.trim().isNotEmpty ?? false);
    final clientIp = _resolveClientIp(req);

    // Permitir `GET /api/v1/health` directo desde loopback local (p. ej. `cucusys-server status`),
    // pero aplicar el filtro IP/CIDR a cualquier tráfico externo o vía proxy inverso.
    final isLocalHealthCheck = req.method == 'GET' &&
        path == '/api/v1/health' &&
        IpAccessControl.isLoopbackIp(peerIp) &&
        !hasProxyHeaders;

    if (!isLocalHealthCheck && !ipAccessControl.isIpAllowed(clientIp)) {
      await _sendJson(req.response, HttpStatus.forbidden, {
        'error': 'Acceso denegado por política de filtro de IP',
      });
      return;
    }

    // Preflight CORS
    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    // 1. Endpoint público de salud (sin secretos)
    if (req.method == 'GET' && path == '/api/v1/health') {
      await _sendJson(req.response, HttpStatus.ok, {
        'ok': true,
        'app': 'cucusys-server',
        'version': CucuSysServerEngine.appVersion,
        'uptimeSeconds':
            DateTime.now().toUtc().difference(engine.startedAt).inSeconds,
      });
      return;
    }

    // 2. Rutas de API (/api/v1/...)
    if (path.startsWith('/api/')) {
      await _handleApiRequest(req, clientIp);
      return;
    }

    // 3. Interfaz Web estática opcional (Flutter Web en Etapa 3.3)
    if (req.method == 'GET' || req.method == 'HEAD') {
      await _serveStaticWeb(req);
      return;
    }

    await _sendJson(req.response, HttpStatus.notFound, {
      'error': 'Ruta no encontrada',
    });
  }

  Future<void> _handleApiRequest(HttpRequest req, String clientIp) async {
    final retryAfter = rateLimiter.retryAfterSeconds(clientIp);
    if (retryAfter != null) {
      req.response.headers.set('Retry-After', '$retryAfter');
      await _sendJson(req.response, HttpStatus.tooManyRequests, {
        'error':
            'Demasiados intentos de autenticación fallidos. Espera antes de reintentar.',
        'retryAfterSeconds': retryAfter,
      });
      return;
    }

    final token = _authenticate(req);
    if (token == null) {
      rateLimiter.recordFailure(clientIp);
      await _sendJson(req.response, HttpStatus.unauthorized, {
        'error': 'Token de acceso inválido, revocado o ausente',
      });
      return;
    }
    rateLimiter.recordSuccess(clientIp);

    final path = req.uri.path;
    final method = req.method;
    final segments = req.uri.pathSegments; // ej. ['api', 'v1', 'servers', 'id']

    try {
      // --- Endpoints accesibles para `monitor` y `admin` ---

      if (method == 'GET' && path == '/api/v1/auth/me') {
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'app': 'cucusys-server',
          'version': CucuSysServerEngine.appVersion,
          'role': token.role.wireValue,
          'tokenId': token.id,
          'tokenName': token.name,
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/state') {
        final hours =
            int.tryParse(req.uri.queryParameters['historyHours'] ?? '24') ?? 24;
        final redactRaw =
            (req.uri.queryParameters['redactSecrets'] ?? '').trim().toLowerCase();
        final redactSecrets = redactRaw == '1' || redactRaw == 'true';
        final snapshot = engine.buildStateSnapshot(
          role: token.role,
          historyHours: hours.clamp(1, 24 * 30),
          redactSecrets: redactSecrets,
        );
        await _sendJson(req.response, HttpStatus.ok, snapshot);
        return;
      }

      if (method == 'GET' && path == '/api/v1/history') {
        final hours =
            int.tryParse(req.uri.queryParameters['hours'] ?? '24') ?? 24;
        final limit = int.tryParse(req.uri.queryParameters['limit'] ?? '');
        final entries = engine.historyStore.query(
          window: Duration(hours: hours.clamp(1, 24 * 30)),
          limit: limit,
        );
        await _sendJson(req.response, HttpStatus.ok, {
          'hours': hours.clamp(1, 24 * 30),
          'count': entries.length,
          'entries': entries.map((e) => e.toJson()).toList(),
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/ws') {
        await _upgradeStateWebSocket(req, token);
        return;
      }

      // Streaming de logs de acceso en vivo (Tráfico Live, solo lectura bajo /var/log/)
      if (method == 'GET' &&
          segments.length == 6 &&
          segments[0] == 'api' &&
          segments[1] == 'v1' &&
          segments[2] == 'servers' &&
          segments[4] == 'logs' &&
          segments[5] == 'stream') {
        final serverId = segments[3];
        await _upgradeLogStreamWebSocket(req, serverId, token);
        return;
      }

      // --- A partir de aquí TODO requiere rol `admin` ---
      if (!token.isAdmin) {
        await _sendJson(req.response, HttpStatus.forbidden, {
          'error': 'Acción denegada: se requiere un token con rol admin',
          'requiredRole': RemoteServerRole.admin.wireValue,
          'currentRole': token.role.wireValue,
        });
        return;
      }

      // Refresco global
      if (method == 'POST' && path == '/api/v1/refresh') {
        final body = await _readJsonBodyOptional(req);
        final includeModules = (body?['includeModules'] as bool?) ?? true;
        final wait = (body?['wait'] as bool?) ?? false;
        if (wait) {
          await engine.refreshAllServers(includeModules: includeModules);
        } else {
          unawaited(engine.refreshAllServers(includeModules: includeModules));
        }
        await _sendJson(req.response, HttpStatus.accepted, {
          'ok': true,
          'status': wait ? 'completed' : 'started',
        });
        return;
      }

      // Probar conexión SSH desde el propio cucusys-server (borrador o servidor existente)
      if (method == 'POST' && path == '/api/v1/servers/test') {
        final body = await _readJsonBody(req);
        final draft = ServerProfile.fromJson(body);
        try {
          final res = await engine.testServerConnection(draft);
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': res.isSuccess,
            'exitCode': res.exitCode,
            'stdout': res.stdout,
            'stderr': res.stderr,
            'latencyMs': res.latencyMs,
          });
        } catch (e) {
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': false,
            'exitCode': 255,
            'stdout': '',
            'stderr': e.toString().replaceFirst('Exception: ', ''),
            'latencyMs': 0,
          });
        }
        return;
      }

      if (method == 'GET' && path == '/api/v1/server/ssh-keys') {
        final info = await engine.ensureAndGetServerSshInfo();
        await _sendJson(req.response, HttpStatus.ok, info);
        return;
      }

      // Servidores CRUD
      if (method == 'POST' && path == '/api/v1/servers') {
        final body = await _readJsonBody(req);
        final profile = ServerProfile.fromJson(body);
        final created = await engine.addServer(profile);
        await _sendJson(req.response, HttpStatus.created, {
          'server': created.toJson(includeSecrets: true),
        });
        return;
      }

      if (segments.length >= 4 &&
          segments[0] == 'api' &&
          segments[1] == 'v1' &&
          segments[2] == 'servers') {
        final serverId = segments[3];

        if (segments.length == 4 && method == 'PUT') {
          final body = await _readJsonBody(req);
          final clearHostKey = (body['clearSshHostKey'] as bool?) ?? false;
          final existing = engine.findServer(serverId);
          final mergedBody = existing != null
              ? <String, dynamic>{
                  ...existing.toJson(includeSecrets: true),
                  ...body,
                  'id': serverId,
                }
              : <String, dynamic>{...body, 'id': serverId};
          final profile = ServerProfile.fromJson(mergedBody);
          final updated = await engine.updateServer(
            profile,
            clearSshHostKey: clearHostKey,
          );
          if (updated == null) {
            await _sendJson(req.response, HttpStatus.notFound, {
              'error': 'Servidor no encontrado',
            });
            return;
          }
          await _sendJson(req.response, HttpStatus.ok, {
            'server': updated.toJson(includeSecrets: true),
          });
          return;
        }

        if (segments.length == 4 && method == 'DELETE') {
          final deleted = await engine.deleteServer(serverId);
          if (!deleted) {
            await _sendJson(req.response, HttpStatus.notFound, {
              'error': 'Servidor no encontrado',
            });
            return;
          }
          await _sendJson(req.response, HttpStatus.ok, {'ok': true});
          return;
        }

        if (segments.length == 5 &&
            segments[4] == 'refresh' &&
            method == 'POST') {
          final body = await _readJsonBodyOptional(req);
          final includeModules = (body?['includeModules'] as bool?) ?? true;
          final wait = (body?['wait'] as bool?) ?? false;
          if (engine.findServer(serverId) == null) {
            await _sendJson(req.response, HttpStatus.notFound, {
              'error': 'Servidor no encontrado',
            });
            return;
          }
          if (wait) {
            await engine.refreshServer(serverId, includeModules: includeModules);
          } else {
            unawaited(
              engine.refreshServer(serverId, includeModules: includeModules),
            );
          }
          await _sendJson(req.response, HttpStatus.accepted, {'ok': true});
          return;
        }

        if (segments.length == 5 &&
            segments[4] == 'pause' &&
            method == 'POST') {
          final body = await _readJsonBody(req);
          final paused = (body['paused'] as bool?) ?? true;
          final updated =
              await engine.setServerMonitoringPaused(serverId, paused);
          if (updated == null) {
            await _sendJson(req.response, HttpStatus.notFound, {
              'error': 'Servidor no encontrado',
            });
            return;
          }
          await _sendJson(req.response, HttpStatus.ok, {
            'server': updated.toJson(includeSecrets: true),
          });
          return;
        }

        if (segments.length == 6 &&
            segments[4] == 'host-key' &&
            segments[5] == 'accept' &&
            method == 'POST') {
          final ok = await engine.acceptNewHostKey(serverId);
          await _sendJson(
            req.response,
            ok ? HttpStatus.ok : HttpStatus.notFound,
            {'ok': ok},
          );
          return;
        }

        if (segments.length == 5 &&
            segments[4] == 'exec' &&
            method == 'POST') {
          final body = await _readJsonBody(req);
          final command = (body['command'] as String?)?.trim() ?? '';
          if (command.isEmpty) {
            await _sendJson(req.response, HttpStatus.badRequest, {
              'error': 'Campo command obligatorio',
            });
            return;
          }
          final withSudo = (body['withSudo'] as bool?) ?? false;
          final res =
              await engine.runCommand(serverId, command, withSudo: withSudo);
          await _sendJson(req.response, HttpStatus.ok, {
            'stdout': res.stdout,
            'stderr': res.stderr,
            'exitCode': res.exitCode,
            'latencyMs': res.latencyMs,
          });
          return;
        }

        if (segments.length == 6 &&
            segments[4] == 'updates' &&
            segments[5] == 'apply' &&
            method == 'POST') {
          final res = await engine.applySystemUpdates(serverId);
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': res.isSuccess,
            'stdout': res.stdout,
            'stderr': res.stderr,
            'exitCode': res.exitCode,
          });
          return;
        }

        if (segments.length == 6 &&
            segments[4] == 'fail2ban' &&
            segments[5] == 'ban' &&
            method == 'POST') {
          final body = await _readJsonBody(req);
          final jail = (body['jail'] as String?)?.trim() ?? '';
          final ip = (body['ip'] as String?)?.trim() ?? '';
          if (jail.isEmpty || ip.isEmpty) {
            await _sendJson(req.response, HttpStatus.badRequest, {
              'error': 'Campos jail e ip obligatorios',
            });
            return;
          }
          final normalizedClient =
              clientIp.startsWith('::ffff:') ? clientIp.substring(7) : clientIp;
          final normalizedTarget =
              ip.startsWith('::ffff:') ? ip.substring(7) : ip;
          if (normalizedClient.isNotEmpty &&
              normalizedTarget == normalizedClient) {
            await _sendJson(req.response, HttpStatus.badRequest, {
              'error':
                  'Bloqueo denegado por seguridad: $ip coincide con tu propia IP actual ($normalizedClient).',
            });
            return;
          }
          try {
            final res = await engine.banFail2BanIp(serverId, jail, ip);
            await _sendJson(req.response, HttpStatus.ok, {
              'ok': res.isSuccess,
              'stdout': res.stdout,
              'stderr': res.stderr,
              'exitCode': res.exitCode,
            });
          } on ArgumentError catch (e) {
            await _sendJson(req.response, HttpStatus.badRequest, {
              'error': e.message?.toString() ?? e.toString(),
            });
          }
          return;
        }

        if (segments.length == 6 &&
            segments[4] == 'fail2ban' &&
            segments[5] == 'unban' &&
            method == 'POST') {
          final body = await _readJsonBody(req);
          final ip = (body['ip'] as String?)?.trim() ?? '';
          final jail = (body['jail'] as String?)?.trim();
          if (ip.isEmpty) {
            await _sendJson(req.response, HttpStatus.badRequest, {
              'error': 'Campo ip obligatorio',
            });
            return;
          }
          try {
            final res = await engine.unbanFail2BanIp(
              serverId,
              ip,
              jail: (jail != null && jail.isNotEmpty) ? jail : null,
            );
            await _sendJson(req.response, HttpStatus.ok, {
              'ok': res.isSuccess,
              'stdout': res.stdout,
              'stderr': res.stderr,
              'exitCode': res.exitCode,
            });
          } on ArgumentError catch (e) {
            await _sendJson(req.response, HttpStatus.badRequest, {
              'error': e.message?.toString() ?? e.toString(),
            });
          }
          return;
        }

        if (segments.length == 6 &&
            segments[4] == 'fail2ban' &&
            segments[5] == 'unban-all' &&
            method == 'POST') {
          final body = await _readJsonBodyOptional(req);
          final jail = (body?['jail'] as String?)?.trim();
          try {
            final res = await engine.unbanAllFail2BanIps(
              serverId,
              jail: (jail != null && jail.isNotEmpty) ? jail : null,
            );
            await _sendJson(req.response, HttpStatus.ok, {
              'ok': res.isSuccess,
              'stdout': res.stdout,
              'stderr': res.stderr,
              'exitCode': res.exitCode,
            });
          } on ArgumentError catch (e) {
            await _sendJson(req.response, HttpStatus.badRequest, {
              'error': e.message?.toString() ?? e.toString(),
            });
          }
          return;
        }

        if (segments.length == 6 &&
            segments[4] == 'fail2ban' &&
            segments[5] == 'install' &&
            method == 'POST') {
          final body = await _readJsonBodyOptional(req);
          final extraIgnoreIps =
              (body?['extraIgnoreIps'] as String?)?.trim() ?? '';
          final res = await engine.installFail2Ban(
            serverId,
            extraIgnoreIps: extraIgnoreIps,
          );
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': res.isSuccess,
            'stdout': res.stdout,
            'stderr': res.stderr,
            'exitCode': res.exitCode,
          });
          return;
        }

        if (segments.length == 6 &&
            segments[4] == 'fail2ban' &&
            segments[5] == 'jail') {
          if (method == 'GET') {
            final jail = (req.uri.queryParameters['jail'] ?? 'sshd').trim();
            try {
              final cfg = await engine.readFail2BanJailConfig(serverId, jail);
              await _sendJson(req.response, HttpStatus.ok, cfg);
            } on ArgumentError catch (e) {
              await _sendJson(req.response, HttpStatus.badRequest, {
                'error': e.message?.toString() ?? e.toString(),
              });
            }
            return;
          }
          if (method == 'POST') {
            final body = await _readJsonBody(req);
            final jail = (body['jail'] as String?)?.trim() ?? 'sshd';
            final maxretry = (body['maxretry'] as num?)?.toInt() ?? 0;
            final findtime = (body['findtime'] as String?)?.trim() ?? '';
            final bantime = (body['bantime'] as String?)?.trim() ?? '';
            final ignoreip = body['ignoreip'] as String?;
            try {
              final res = await engine.updateFail2BanJailConfig(
                serverId,
                jail: jail,
                maxretry: maxretry,
                findtime: findtime,
                bantime: bantime,
                ignoreip: ignoreip,
              );
              await _sendJson(req.response, HttpStatus.ok, {
                'ok': res.isSuccess,
                'stdout': res.stdout,
                'stderr': res.stderr,
                'exitCode': res.exitCode,
              });
            } on ArgumentError catch (e) {
              await _sendJson(req.response, HttpStatus.badRequest, {
                'error': e.message?.toString() ?? e.toString(),
              });
            }
            return;
          }
        }

        if (segments.length == 6 &&
            segments[4] == 'unattended-upgrades' &&
            segments[5] == 'install' &&
            method == 'POST') {
          final res = await engine.installUnattendedUpgrades(serverId);
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': res.isSuccess,
            'stdout': res.stdout,
            'stderr': res.stderr,
            'exitCode': res.exitCode,
          });
          return;
        }

        // Servicios systemd: /api/v1/servers/<id>/services/<unit>/<action|logs>
        if (segments.length == 7 && segments[4] == 'services') {
          final unit = segments[5];
          final verb = segments[6];
          if (method == 'GET' && verb == 'logs') {
            final lines =
                int.tryParse(req.uri.queryParameters['lines'] ?? '120') ?? 120;
            final output = await engine.fetchServiceLogs(
              serverId,
              unit,
              lines: lines.clamp(10, 1000),
            );
            await _sendJson(req.response, HttpStatus.ok, {'logs': output});
            return;
          }
          if (method == 'POST') {
            try {
              final res = await engine.controlService(serverId, unit, verb);
              await _sendJson(req.response, HttpStatus.ok, {
                'ok': res.isSuccess,
                'stdout': res.stdout,
                'stderr': res.stderr,
                'exitCode': res.exitCode,
              });
            } on ArgumentError catch (e) {
              await _sendJson(req.response, HttpStatus.badRequest, {
                'error': e.message?.toString() ?? e.toString(),
              });
            }
            return;
          }
        }

        // SFTP: /api/v1/servers/<id>/sftp/list | read
        if (segments.length == 6 &&
            segments[4] == 'sftp' &&
            method == 'GET') {
          final remotePath = req.uri.queryParameters['path'] ?? '/';
          if (segments[5] == 'list') {
            final entries = await engine.listDirectory(serverId, remotePath);
            await _sendJson(req.response, HttpStatus.ok, {
              'path': remotePath,
              'entries': entries.map((e) => e.toJson()).toList(),
            });
            return;
          }
          if (segments[5] == 'read') {
            final content =
                await engine.readRemoteTextFile(serverId, remotePath);
            await _sendJson(req.response, HttpStatus.ok, {
              'path': remotePath,
              'content': content,
            });
            return;
          }
        }
      }

      // Alertas (reconocer / desmutear)
      if (method == 'POST' && path == '/api/v1/alerts/ack') {
        final body = await _readJsonBody(req);
        final serverId = (body['serverId'] as String?)?.trim() ?? '';
        final alertKey = (body['alertKey'] as String?)?.trim() ?? '';
        if (serverId.isEmpty || alertKey.isEmpty) {
          await _sendJson(req.response, HttpStatus.badRequest, {
            'error': 'Campos serverId y alertKey obligatorios',
          });
          return;
        }
        final snoozeMinutes = (body['snoozeMinutes'] as num?)?.toInt();
        final rule = await engine.acknowledgeAlert(
          serverId: serverId,
          alertKey: alertKey,
          alertTitle: (body['alertTitle'] as String?) ?? '',
          snoozeDuration: snoozeMinutes != null && snoozeMinutes > 0
              ? Duration(minutes: snoozeMinutes)
              : null,
          note: (body['note'] as String?) ?? '',
        );
        await _sendJson(req.response, HttpStatus.ok, {'rule': rule.toJson()});
        return;
      }

      if (method == 'DELETE' &&
          segments.length == 5 &&
          segments[0] == 'api' &&
          segments[1] == 'v1' &&
          segments[2] == 'alerts' &&
          segments[3] == 'muted') {
        final ok = await engine.unmuteAlertRule(segments[4]);
        await _sendJson(
          req.response,
          ok ? HttpStatus.ok : HttpStatus.notFound,
          {'ok': ok},
        );
        return;
      }

      // Ajustes globales
      if (method == 'PUT' && path == '/api/v1/settings') {
        final body = await _readJsonBody(req);
        final updated = await engine.updateSettings(AppSettings.fromJson(body));
        await _sendJson(req.response, HttpStatus.ok, {
          'settings': updated.toJson(),
        });
        return;
      }

      // Plantillas de monitorización
      if (method == 'POST' && path == '/api/v1/templates') {
        final body = await _readJsonBody(req);
        final tpl =
            await engine.upsertTemplate(MonitoringTemplate.fromJson(body));
        await _sendJson(req.response, HttpStatus.ok, {'template': tpl.toJson()});
        return;
      }

      if (method == 'DELETE' &&
          segments.length == 4 &&
          segments[0] == 'api' &&
          segments[1] == 'v1' &&
          segments[2] == 'templates') {
        final ok = await engine.deleteTemplate(segments[3]);
        await _sendJson(
          req.response,
          ok ? HttpStatus.ok : HttpStatus.notFound,
          {'ok': ok},
        );
        return;
      }

      // Canales de notificación
      if (method == 'POST' && path == '/api/v1/notifications/channels') {
        final body = await _readJsonBody(req);
        final ch = await engine.upsertNotificationChannel(
          NotificationChannelConfig.fromJson(body),
        );
        await _sendJson(req.response, HttpStatus.ok, {
          'channel': ch.toJson(includeSecrets: true),
        });
        return;
      }

      if (method == 'DELETE' &&
          segments.length == 5 &&
          segments[0] == 'api' &&
          segments[1] == 'v1' &&
          segments[2] == 'notifications' &&
          segments[3] == 'channels') {
        final ok = await engine.deleteNotificationChannel(segments[4]);
        await _sendJson(
          req.response,
          ok ? HttpStatus.ok : HttpStatus.notFound,
          {'ok': ok},
        );
        return;
      }

      if (method == 'POST' && path == '/api/v1/notifications/test') {
        final body = await _readJsonBody(req);
        final channel = NotificationChannelConfig.fromJson(body);
        await engine.testNotificationChannel(channel);
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        return;
      }

      // Estado de seguridad de red y rate-limiting (solo `admin`)
      if (method == 'GET' && path == '/api/v1/security/status') {
        await _sendJson(req.response, HttpStatus.ok, {
          'ipAccessControl': ipAccessControl.toStatusJson(),
          'rateLimiter': rateLimiter.toStatusJson(),
        });
        return;
      }

      // Gestión desde panel del acceso Web, dominio HTTPS (Nginx + Certbot) y filtro IP (solo `admin`)
      if (method == 'GET' && path == '/api/v1/server/web-access') {
        final domStatus = await webAccessManager.readStatus();
        final webAvailable = webDirectory != null &&
            webDirectory!.isNotEmpty &&
            File(p.join(webDirectory!, 'index.html')).existsSync();
        await _sendJson(req.response, HttpStatus.ok, {
          if (domStatus.domain != null) 'domain': domStatus.domain,
          'httpsEnabled': domStatus.httpsEnabled,
          if (domStatus.url != null) 'url': domStatus.url,
          'helperAvailable': domStatus.helperAvailable,
          'webUiAvailable': webAvailable,
          'listenPort': boundPort,
          'clientIp': clientIp,
          'ipAccessControl': ipAccessControl.toStatusJson(),
          'rateLimiter': rateLimiter.toStatusJson(),
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/server/web-access/domain') {
        final body = await _readJsonBody(req);
        final rawDomain = (body['domain'] as String?)?.trim() ?? '';
        final email = (body['email'] as String?)?.trim() ?? '';
        final enableSsl = (body['enableSsl'] as bool?) ?? true;
        final result = await webAccessManager.configureDomain(
          rawDomain: rawDomain,
          backendPort: boundPort,
          email: email,
          enableSsl: enableSsl,
        );
        await _sendJson(
          req.response,
          result.ok ? HttpStatus.ok : HttpStatus.unprocessableEntity,
          result.toJson(),
        );
        return;
      }

      if (method == 'PUT' && path == '/api/v1/server/web-access/ip-filter') {
        final body = await _readJsonBody(req);
        final allowIps = (body['allowIps'] as String?)?.trim() ?? '';
        final trustedProxies = (body['trustedProxies'] as String?)?.trim() ??
            ipAccessControl.trustedProxyRules.map((r) => r.raw).join(',');
        final force = (body['force'] as bool?) ?? false;

        final nextControl = IpAccessControl.fromStrings(
          allowedCidrs: allowIps.isEmpty ? const [] : [allowIps],
          trustedProxies: trustedProxies.isEmpty ||
                  trustedProxies.toLowerCase() == 'none'
              ? const []
              : [trustedProxies],
        );

        // Salvaguarda anti auto-bloqueo: evaluar la IP del cliente con el NUEVO
        // conjunto de trustedProxies para evitar falsos bloqueos o dejarse fuera.
        final peerIp = req.connectionInfo?.remoteAddress.address ?? '';
        final nextClientIp = nextControl.resolveClientIp(
          remoteAddress: peerIp,
          xForwardedFor: req.headers.value('x-forwarded-for'),
          xRealIp: req.headers.value('x-real-ip'),
        );
        if (!force &&
            nextControl.isAllowListActive &&
            nextClientIp.isNotEmpty &&
            !nextControl.isIpAllowed(nextClientIp)) {
          await _sendJson(req.response, HttpStatus.badRequest, {
            'error':
                'Tu IP actual ($nextClientIp) quedaría bloqueada por esta lista. '
                    'Añade $nextClientIp a la lista antes de guardar.',
            'clientIp': nextClientIp,
          });
          return;
        }

        _ipAccessControl = nextControl;
        final saved = await webAccessManager.persistIpFilter(
          allowIps: allowIps,
          trustedProxies: trustedProxies,
        );
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'persisted': saved.persisted,
          if (saved.warning != null) 'warning': saved.warning,
          'ipAccessControl': _ipAccessControl.toStatusJson(),
        });
        return;
      }

      // Gestión remota de tokens (solo `admin`)
      if (method == 'GET' && path == '/api/v1/tokens') {
        await _sendJson(req.response, HttpStatus.ok, {
          'tokens': engine.apiTokens
              .map((t) => t.toJson(includeHash: false))
              .toList(),
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/tokens') {
        final body = await _readJsonBody(req);
        final name = (body['name'] as String?)?.trim() ?? 'Token API';
        final role = RemoteServerRole.fromWire(body['role'] as String?);
        if (role != RemoteServerRole.admin &&
            role != RemoteServerRole.monitor) {
          await _sendJson(req.response, HttpStatus.badRequest, {
            'error': 'Rol inválido. Valores permitidos: admin, monitor.',
          });
          return;
        }
        final created = await engine.createToken(name: name, role: role);
        await _sendJson(req.response, HttpStatus.created, {
          'token': created.$1.toJson(includeHash: false),
          'plaintext': created.$2,
        });
        return;
      }

      if (method == 'DELETE' &&
          segments.length == 4 &&
          segments[0] == 'api' &&
          segments[1] == 'v1' &&
          segments[2] == 'tokens') {
        final revokedId = segments[3];
        final ok = await engine.revokeToken(revokedId);
        if (ok) {
          await _closeWebSocketsForToken(revokedId);
        }
        await _sendJson(
          req.response,
          ok ? HttpStatus.ok : HttpStatus.notFound,
          {'ok': ok},
        );
        return;
      }

      await _sendJson(req.response, HttpStatus.notFound, {
        'error': 'Endpoint no encontrado: $method $path',
      });
    } on _PayloadTooLargeException catch (e) {
      await _sendJson(req.response, HttpStatus.requestEntityTooLarge, {
        'error': e.message,
      });
    } on FormatException catch (e) {
      await _sendJson(req.response, HttpStatus.badRequest, {
        'error': 'JSON inválido: ${e.message}',
      });
    } on StateError catch (e) {
      await _sendJson(req.response, HttpStatus.notFound, {
        'error': e.message,
      });
    } catch (e) {
      await _sendJson(req.response, HttpStatus.internalServerError, {
        'error': e.toString(),
      });
    }
  }

  Future<void> _upgradeStateWebSocket(
    HttpRequest req,
    ServerApiToken token,
  ) async {
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      await _sendJson(req.response, HttpStatus.badRequest, {
        'error': 'Se requiere conexión WebSocket',
      });
      return;
    }
    final ws = await WebSocketTransformer.upgrade(req);
    ws.pingInterval = const Duration(seconds: 25);
    _wsClients.add(ws);
    _wsTokenByClient[ws] = token.id;
    ws.add(
      jsonEncode({
        'type': 'welcome',
        'version': CucuSysServerEngine.appVersion,
        'role': token.role.wireValue,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      }),
    );

    void removeWs() {
      _wsClients.remove(ws);
      _wsTokenByClient.remove(ws);
    }

    ws.listen(
      (message) {
        if (message is String) {
          try {
            final decoded = jsonDecode(message);
            if (decoded is Map && decoded['type'] == 'ping') {
              ws.add(
                jsonEncode({
                  'type': 'pong',
                  'timestamp': DateTime.now().toUtc().toIso8601String(),
                }),
              );
            }
          } catch (_) {}
        }
      },
      onDone: removeWs,
      onError: (_) => removeWs(),
      cancelOnError: true,
    );
  }

  Future<void> _upgradeLogStreamWebSocket(
    HttpRequest req,
    String serverId,
    ServerApiToken token,
  ) async {
    if (engine.findServer(serverId) == null) {
      await _sendJson(req.response, HttpStatus.notFound, {
        'error': 'Servidor no encontrado',
      });
      return;
    }
    if (_logWsClients.length >= _maxConcurrentLogStreams) {
      await _sendJson(req.response, HttpStatus.tooManyRequests, {
        'error': 'Demasiados streams de logs activos simultáneamente',
      });
      return;
    }
    final logPath = (req.uri.queryParameters['path'] ?? '').trim();
    if (logPath.isEmpty ||
        !logPath.startsWith('/var/log/') ||
        logPath.contains('..')) {
      await _sendJson(req.response, HttpStatus.badRequest, {
        'error': 'Ruta de log inválida (debe estar bajo /var/log/)',
      });
      return;
    }
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      await _sendJson(req.response, HttpStatus.badRequest, {
        'error': 'Se requiere conexión WebSocket',
      });
      return;
    }

    final ws = await WebSocketTransformer.upgrade(req);
    ws.pingInterval = const Duration(seconds: 25);
    _logWsClients.add(ws);
    _wsTokenByClient[ws] = token.id;

    final qPath = shellQuote(logPath);
    final safeTailCmd =
        'REAL=\$(readlink -f $qPath 2>/dev/null || true); '
        'case "\$REAL" in /var/log/*) exec tail -n 60 -F "\$REAL" ;; '
        '*) echo "Ruta fuera de /var/log/" >&2; exit 2 ;; esac';
    final sub = engine
        .streamRemoteCommand(
          serverId,
          safeTailCmd,
          withSudo: true,
        )
        .listen(
      (chunk) {
        if (ws.readyState == WebSocket.open) {
          ws.add(jsonEncode({'type': 'log_chunk', 'data': chunk}));
        }
      },
      onError: (Object err) {
        if (ws.readyState == WebSocket.open) {
          ws.add(jsonEncode({'type': 'error', 'error': err.toString()}));
          ws.close();
        }
      },
      onDone: () {
        if (ws.readyState == WebSocket.open) {
          ws.close();
        }
      },
    );

    void cleanupLogWs() {
      _logWsClients.remove(ws);
      _wsTokenByClient.remove(ws);
      unawaited(sub.cancel());
    }

    ws.listen(
      (_) {},
      onDone: cleanupLogWs,
      onError: (_) => cleanupLogWs(),
      cancelOnError: true,
    );
  }

  ServerApiToken? _authenticate(HttpRequest req) {
    final authHeader = req.headers.value(HttpHeaders.authorizationHeader);
    String? candidate;
    if (authHeader != null && authHeader.toLowerCase().startsWith('bearer ')) {
      candidate = authHeader.substring(7).trim();
    } else if (req.uri.queryParameters.containsKey('token')) {
      candidate = req.uri.queryParameters['token']?.trim();
    }
    if (candidate == null || candidate.isEmpty) return null;
    return engine.authenticateToken(candidate);
  }

  Future<String> _readBodyLimited(HttpRequest req) async {
    final contentLength = req.contentLength;
    if (contentLength > _maxJsonBodyBytes) {
      throw const _PayloadTooLargeException(
        'Cuerpo de la petición demasiado grande (máx. 1 MiB)',
      );
    }
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in req) {
      total += chunk.length;
      if (total > _maxJsonBodyBytes) {
        throw const _PayloadTooLargeException(
          'Cuerpo de la petición demasiado grande (máx. 1 MiB)',
        );
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes());
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest req) async {
    final raw = await _readBodyLimited(req);
    if (raw.trim().isEmpty) {
      throw const FormatException('Cuerpo JSON vacío');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Se esperaba un objeto JSON');
    }
    return decoded;
  }

  Future<Map<String, dynamic>?> _readJsonBodyOptional(HttpRequest req) async {
    final raw = await _readBodyLimited(req);
    if (raw.trim().isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    return null;
  }

  Future<void> _serveStaticWeb(HttpRequest req) async {
    final dirPath = webDirectory;
    if (dirPath == null || dirPath.isEmpty || !Directory(dirPath).existsSync()) {
      await _sendJson(req.response, HttpStatus.ok, {
        'app': 'cucusys-server',
        'version': CucuSysServerEngine.appVersion,
        'api': '/api/v1/health',
        'webUi': 'not_configured',
      });
      return;
    }

    final root = p.canonicalize(dirPath);
    var relPath = req.uri.path;
    if (relPath.startsWith('/')) relPath = relPath.substring(1);
    if (relPath.isEmpty) relPath = 'index.html';

    var target = p.canonicalize(p.join(root, relPath));
    if (!p.isWithin(root, target) && target != root) {
      await _sendJson(req.response, HttpStatus.forbidden, {
        'error': 'Ruta no permitida',
      });
      return;
    }

    var file = File(target);
    if (!await file.exists()) {
      final ext = p.extension(relPath).toLowerCase();
      const nonSpaAssetExts = {
        '.js',
        '.mjs',
        '.css',
        '.wasm',
        '.png',
        '.jpg',
        '.jpeg',
        '.svg',
        '.ico',
        '.json',
        '.map',
        '.woff',
        '.woff2',
        '.ttf',
      };
      if (nonSpaAssetExts.contains(ext)) {
        await _sendJson(req.response, HttpStatus.notFound, {
          'error': 'Recurso estático no encontrado: /$relPath',
        });
        return;
      }
      // Fallback SPA para Flutter Web
      file = File(p.join(root, 'index.html'));
      if (!await file.exists()) {
        await _sendJson(req.response, HttpStatus.notFound, {
          'error': 'Archivo no encontrado',
        });
        return;
      }
    }

    req.response.headers.contentType = _contentTypeForPath(file.path);
    final baseName = p.basename(file.path).toLowerCase();
    if (baseName == 'index.html' ||
        baseName == 'flutter_bootstrap.js' ||
        baseName == 'flutter_service_worker.js' ||
        baseName == 'main.dart.js' ||
        baseName == 'flutter.js' ||
        baseName == 'manifest.json') {
      req.response.headers.set('Cache-Control', 'no-cache');
    }
    if (req.method == 'HEAD') {
      req.response.contentLength = await file.length();
      await req.response.close();
      return;
    }
    try {
      await req.response.addStream(file.openRead());
      await req.response.close();
    } catch (_) {
      // El cliente cerró la conexión durante la descarga estática.
    }
  }

  ContentType _contentTypeForPath(String filePath) {
    switch (p.extension(filePath).toLowerCase()) {
      case '.html':
        return ContentType.html;
      case '.js':
      case '.mjs':
        return ContentType('application', 'javascript', charset: 'utf-8');
      case '.css':
        return ContentType('text', 'css', charset: 'utf-8');
      case '.json':
        return ContentType.json;
      case '.wasm':
        return ContentType('application', 'wasm');
      case '.svg':
        return ContentType('image', 'svg+xml');
      case '.png':
        return ContentType('image', 'png');
      case '.ico':
        return ContentType('image', 'x-icon');
      case '.woff2':
        return ContentType('font', 'woff2');
      case '.ttf':
        return ContentType('font', 'ttf');
      default:
        return ContentType.binary;
    }
  }

  void _applySecurityHeaders(HttpResponse res) {
    res.headers.set('X-Content-Type-Options', 'nosniff');
    res.headers.set('X-Frame-Options', 'SAMEORIGIN');
    res.headers.set('Referrer-Policy', 'no-referrer');
    res.headers.set(
      'Content-Security-Policy',
      "default-src 'self'; "
          "script-src 'self' 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' blob:; "
          "worker-src 'self' blob:; "
          "style-src 'self' 'unsafe-inline'; "
          "img-src 'self' data: blob:; "
          "connect-src 'self' ws: wss: http: https:; "
          "font-src 'self' data: https://fonts.gstatic.com; "
          "frame-ancestors 'self'",
    );
    if (corsAllowOrigin != null && corsAllowOrigin!.isNotEmpty) {
      res.headers.set('Access-Control-Allow-Origin', corsAllowOrigin!);
      res.headers.set(
        'Access-Control-Allow-Headers',
        'Authorization, Content-Type',
      );
      res.headers.set(
        'Access-Control-Allow-Methods',
        'GET, POST, PUT, DELETE, OPTIONS',
      );
    }
  }

  Future<void> _sendJson(
    HttpResponse res,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }
}

class _PayloadTooLargeException implements Exception {
  const _PayloadTooLargeException(this.message);
  final String message;
}
