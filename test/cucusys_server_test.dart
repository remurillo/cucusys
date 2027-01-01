import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cucusys/core/core_module_registry.dart';
import 'package:cucusys/core/history_store.dart';
import 'package:cucusys/core/ip_access_control.dart';
import 'package:cucusys/core/module_types.dart';
import 'package:cucusys/core/modules/infra_inspectors.dart';
import 'package:cucusys/core/modules/security_audit_inspectors.dart';
import 'package:cucusys/core/modules/security_network_inspectors.dart';
import 'package:cucusys/core/modules/web_mail_inspectors.dart';
import 'package:cucusys/core/server_auth_models.dart';
import 'package:cucusys/core/server_cli.dart';
import 'package:cucusys/core/server_engine.dart';
import 'package:cucusys/core/server_http_api.dart';
import 'package:cucusys/core/web_access_manager.dart';
import 'package:cucusys/models/alert_models.dart';
import 'package:cucusys/models/app_mode_models.dart';
import 'package:cucusys/models/monitoring_models.dart';
import 'package:cucusys/models/notification_models.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/services/health_check_service.dart';
import 'package:cucusys/services/notification_dispatcher_service.dart';
import 'package:cucusys/services/remote_server_probe_service.dart';
import 'package:flutter_test/flutter_test.dart';

Future<({int status, Map<String, dynamic> json})> _httpJson(
  String method,
  String url, {
  String? token,
  Map<String, dynamic>? body,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    if (token != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    final map = text.trim().isNotEmpty
        ? (jsonDecode(text) as Map<String, dynamic>)
        : <String, dynamic>{};
    return (status: res.statusCode, json: map);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('Etapa 3.2 — Core Dart puro (tokens, historial, módulos)', () {
    test('ServerApiToken nunca guarda texto claro y verifica hash SHA-256', () {
      final (tok, plaintext) = ServerApiToken.generate(
        name: 'NOC Sala',
        role: RemoteServerRole.monitor,
      );

      expect(plaintext, startsWith('cucusys_mon_'));
      expect(tok.tokenHash, isNot(contains(plaintext)));
      expect(tok.tokenHash.length, 64);
      expect(tok.matchesPlaintext(plaintext), isTrue);
      expect(tok.matchesPlaintext('${plaintext}x'), isFalse);

      final revoked = tok.copyWith(revoked: true);
      expect(revoked.matchesPlaintext(plaintext), isFalse);

      final jsonWithoutHash = tok.toJson(includeHash: false);
      expect(jsonWithoutHash.containsKey('tokenHash'), isFalse);
      expect(jsonWithoutHash['role'], 'monitor');
    });

    test('HistoryStore persiste, filtra por ventana temporal y compacta', () async {
      final dir = await Directory.systemTemp.createTemp('cucusys_hist_');
      addTearDown(() => dir.delete(recursive: true));

      final store = HistoryStore(
        dataDirectory: dir.path,
        retention: const Duration(days: 7),
      );
      final now = DateTime.now().toUtc();
      await store.append(
        TimelineHistoryEntry(
          timestamp: now.subtract(const Duration(days: 10)),
          avgCpuPercent: 10,
          onlineCount: 1,
          totalCount: 1,
          alertsCount: 0,
          healthScore: 100,
        ),
      );
      await store.append(
        TimelineHistoryEntry(
          timestamp: now.subtract(const Duration(hours: 2)),
          avgCpuPercent: 42.5,
          onlineCount: 3,
          totalCount: 3,
          alertsCount: 1,
          healthScore: 88,
        ),
      );

      // Al recargar desde disco, la entrada de hace 10 días se descarta por retención
      final reloaded = HistoryStore(
        dataDirectory: dir.path,
        retention: const Duration(days: 7),
      );
      await reloaded.load();
      expect(reloaded.allEntries.length, 1);
      expect(reloaded.allEntries.first.avgCpuPercent, closeTo(42.5, 0.01));
      expect(reloaded.query(window: const Duration(hours: 1)), isEmpty);
      expect(reloaded.query(window: const Duration(hours: 6)).length, 1);

      await reloaded.compact();
      final lines = await reloaded.historyFile.readAsLines();
      expect(lines.where((l) => l.trim().isNotEmpty).length, 1);
    });

    test('CoreModuleRegistry serializa y deserializa resultados de módulos', () {
      final registry = CoreModuleRegistry();
      expect(registry.allInspectors.length, 14);

      final parsed = NginxInspector.parseOutput('''
FOUND:1
VERSION:nginx/1.24.0
ACTIVE:active
CFG_RC:0
CFG_MSG:syntax is ok
SITES_DIRS:1
ENABLED:ejemplo.es.conf
AVAILABLE:ejemplo.es.conf
''');
      expect(parsed.detected, isTrue);
      final encoded = registry.encodeResult(parsed);
      final decoded = registry.decodeResult(encoded);
      expect(decoded.moduleId, 'nginx');
      expect(decoded.detected, isTrue);
      expect(decoded.data, isA<NginxData>());
      final nginx = decoded.data as NginxData;
      expect(nginx.version, 'nginx/1.24.0');
      expect(nginx.enabledSites, contains('ejemplo.es.conf'));
    });

    test('SshAccessInspector valida /etc/hosts.deny, firewall y sshd_config', () {
      final registry = CoreModuleRegistry();

      // 1. Servidor bien protegido (sshd: ALL + UFW activo + sin password root)
      final okRes = SshAccessInspector.parseOutput('''
DENY_EXISTS=1
===DENY===
sshd: ALL
===ALLOW===
sshd: 192.168.1.0/24
===LIBWRAP===
yes
===FIREWALL===
ufw|active|5
===SSHD===
port 22
passwordauthentication no
permitrootlogin prohibit-password
===END===
''');
      expect(okRes.detected, isTrue);
      expect(okRes.health, ModuleHealth.healthy);
      expect(okRes.alerts, isEmpty);
      final okData = okRes.data as SshAccessData;
      expect(okData.hasSshdDenyRule, isTrue);
      expect(okData.hostsDenyRules, ['sshd: ALL']);
      expect(okData.hostsAllowRules, ['sshd: 192.168.1.0/24']);
      expect(okData.firewallActive, isTrue);
      expect(okData.firewallType, 'ufw');
      expect(okData.sshdUsesLibwrap, isTrue);

      // Round-trip serialización CoreModuleRegistry
      final roundTrip = registry.decodeResult(registry.encodeResult(okRes));
      expect(roundTrip.data, isA<SshAccessData>());
      expect((roundTrip.data as SshAccessData).hasSshdDenyRule, isTrue);

      // 2. Servidor sin reglas en /etc/hosts.deny ni firewall -> WARNING
      final warnRes = SshAccessInspector.parseOutput('''
DENY_EXISTS=1
===DENY===
===ALLOW===
===LIBWRAP===
yes
===FIREWALL===
none|inactive|0
===SSHD===
port 22
passwordauthentication yes
permitrootlogin yes
===END===
''');
      expect(warnRes.detected, isTrue);
      expect(warnRes.health, ModuleHealth.warning);
      expect(
        warnRes.alerts.any((a) => a.message.contains('/etc/hosts.deny')),
        isTrue,
      );
      expect(
        warnRes.alerts.any((a) => a.message.contains('firewall')),
        isTrue,
      );
      expect(
        warnRes.alerts.any((a) => a.message.contains('PermitRootLogin')),
        isTrue,
      );
    });

    test('ExposedPortsInspector distingue puertos públicos críticos/sensibles vs locales', () {
      final registry = CoreModuleRegistry();
      final res = ExposedPortsInspector.parseOutput('''
===PORTS===
tcp LISTEN 0 511 0.0.0.0:80 0.0.0.0:* users:(("nginx",pid=10,fd=6))
tcp LISTEN 0 511 0.0.0.0:6379 0.0.0.0:* users:(("redis-server",pid=11,fd=7))
tcp LISTEN 0 128 0.0.0.0:3306 0.0.0.0:* users:(("mariadbd",pid=12,fd=8))
tcp LISTEN 0 128 127.0.0.1:5432 0.0.0.0:* users:(("postgres",pid=13,fd=9))
===END===
''');
      expect(res.detected, isTrue);
      expect(res.health, ModuleHealth.critical);
      final data = res.data as ExposedPortsData;
      expect(data.publicPorts.length, 3);
      expect(data.localPorts.length, 1);
      expect(data.criticalCount, 1); // Redis 6379
      expect(data.warningCount, 1); // MariaDB 3306
      expect(res.alerts.any((a) => a.isCritical && a.message.contains('6379')), isTrue);
      expect(res.alerts.any((a) => !a.isCritical && a.message.contains('3306')), isTrue);
      // PostgreSQL en 127.0.0.1 NO genera alerta
      expect(res.alerts.any((a) => a.message.contains('5432')), isFalse);

      final rt = registry.decodeResult(registry.encodeResult(res));
      expect(rt.data, isA<ExposedPortsData>());
      expect((rt.data as ExposedPortsData).criticalCount, 1);
    });

    test('AuthAuditInspector detecta UID 0 extra y atacantes SSH sin bloquear en Fail2Ban', () {
      final registry = CoreModuleRegistry();
      final res = AuthAuditInspector.parseOutput('''
===WHO===
root pts/0 2026-12-30 00:05 (198.51.100.2)
===LAST===
root pts/0 198.51.100.2 Tue Dec 30 00:05 still logged in
===UID0===
backdoor
===EMPTYPASS===
===SUDOERS===
admin
===MAC===
apparmor|enforcing
===AUTOUPD===
active
===F2B===
F2B_OK=1
F2B_JAIL=sshd
203.0.113.50
===FAILED===
18 203.0.113.77
9 203.0.113.50
4 198.51.100.99
===END===
''');
      expect(res.detected, isTrue);
      expect(res.health, ModuleHealth.critical);
      final data = res.data as AuthAuditData;
      expect(data.extraUid0Users, ['backdoor']);
      expect(data.fail2banAvailable, isTrue);
      expect(data.fail2banSshJail, 'sshd');
      expect(data.failedIps.length, 3);
      expect(data.unbannedAttackers.map((e) => e.ip).toList(), [
        '203.0.113.77',
        '198.51.100.99',
      ]);
      expect(res.alerts.any((a) => a.isCritical && a.message.contains('backdoor')), isTrue);
      // Con Fail2Ban activo NO duplica la alerta de intrusiones SSH (la gestiona `fail2ban`)
      expect(res.alerts.any((a) => a.key == 'unbanned_ssh_attackers'), isFalse);
      expect(res.summary, contains('Fail2Ban activo'));

      // Sin Fail2Ban instalado SÍ alerta sobre atacantes SSH sin protección
      final noF2b = AuthAuditInspector.parseOutput('''
===WHO===
root pts/0 2026-12-30 00:05 (198.51.100.2)
===LAST===
===UID0===
===EMPTYPASS===
===SUDOERS===
===MAC===
apparmor|enforcing
===AUTOUPD===
active
===F2B===
F2B_OK=0
F2B_JAIL=sshd
===FAILED===
18 203.0.113.77
4 198.51.100.99
===END===
''');
      expect(noF2b.health, ModuleHealth.warning);
      expect(noF2b.alerts.any((a) => a.key == 'unbanned_ssh_attackers'), isTrue);

      final rt = registry.decodeResult(registry.encodeResult(res));
      expect(rt.data, isA<AuthAuditData>());
      expect((rt.data as AuthAuditData).unbannedAttackers.length, 2);
    });
  });

  group('Etapa 3.2 — API REST + WebSocket con roles estrictos', () {
    late Directory tempDir;
    late CucuSysServerEngine engine;
    late CucuSysServerHttpApi api;
    late String baseUrl;
    late String adminToken;
    late String monitorToken;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cucusys_srv_api_');
      engine = CucuSysServerEngine(dataDirectory: tempDir.path);
      await engine.initialize();

      final (_, adm) = await engine.createToken(
        name: 'Admin principal',
        role: RemoteServerRole.admin,
      );
      final (_, mon) = await engine.createToken(
        name: 'Pantalla NOC',
        role: RemoteServerRole.monitor,
      );
      adminToken = adm;
      monitorToken = mon;

      // Añadir un servidor con contraseña y un canal Telegram con secreto
      await engine.addServer(
        const ServerProfile(
          id: 'srv_web1',
          name: 'Web 01',
          host: '198.51.100.10',
          authMethod: AuthMethod.password,
          password: 'super-secret-ssh-pass',
        ),
      );
      await engine.upsertNotificationChannel(
        const NotificationChannelConfig(
          id: 'ch_tg',
          name: 'Telegram Guardia',
          type: NotificationChannelType.telegram,
          telegramBotToken: '123456:SECRETO_BOT',
          telegramChatId: '-100999',
        ),
      );

      api = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0, // puerto efímero libre
      );
      await api.start();
      baseUrl = 'http://127.0.0.1:${api.boundPort}';
    });

    tearDown(() async {
      await api.stop();
      await engine.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('GET /api/v1/health es público y /api/v1/auth/me compatible con RemoteServerProbeService', () async {
      final health = await _httpJson('GET', '$baseUrl/api/v1/health');
      expect(health.status, 200);
      expect(health.json['ok'], isTrue);
      expect(health.json['app'], 'cucusys-server');

      // Verificar compatibilidad real con RemoteServerProbeService de Etapa 3.1
      final probe = RemoteServerProbeService();
      final resAdmin = await probe.probeServer(
        serverUrl: baseUrl,
        token: adminToken,
      );
      expect(resAdmin.reachable, isTrue);
      expect(resAdmin.authenticated, isTrue);
      expect(resAdmin.role, RemoteServerRole.admin);
      expect(resAdmin.serverVersion, CucuSysServerEngine.appVersion);

      final resMon = await probe.probeServer(
        serverUrl: baseUrl,
        token: monitorToken,
      );
      expect(resMon.reachable, isTrue);
      expect(resMon.authenticated, isTrue);
      expect(resMon.role, RemoteServerRole.monitor);

      final resBad = await probe.probeServer(
        serverUrl: baseUrl,
        token: 'cucusys_invalid_token',
      );
      expect(resBad.reachable, isTrue);
      expect(resBad.authenticated, isFalse);
    });

    test('Rol monitor recibe estado redactado sin secretos y recibe 403 en acciones admin', () async {
      // 1. Lectura de estado permitida pero SIN contraseñas ni tokens de Telegram
      final stateRes = await _httpJson(
        'GET',
        '$baseUrl/api/v1/state',
        token: monitorToken,
      );
      expect(stateRes.status, 200);
      final servers = stateRes.json['servers'] as List<dynamic>;
      expect(servers.length, 1);
      final srvMap = servers.first as Map<String, dynamic>;
      expect(srvMap['name'], 'Web 01');
      expect(srvMap.containsKey('password'), isFalse);

      final channels = stateRes.json['notificationChannels'] as List<dynamic>;
      expect(channels.length, 1);
      final chMap = channels.first as Map<String, dynamic>;
      expect(chMap.containsKey('telegramBotToken'), isFalse);

      // 2. Acciones admin bloqueadas con 403 Forbidden
      final addSrv = await _httpJson(
        'POST',
        '$baseUrl/api/v1/servers',
        token: monitorToken,
        body: {'name': 'Intruso', 'host': '203.0.113.5'},
      );
      expect(addSrv.status, 403);

      final createTok = await _httpJson(
        'POST',
        '$baseUrl/api/v1/tokens',
        token: monitorToken,
        body: {'name': 'Escalado', 'role': 'admin'},
      );
      expect(createTok.status, 403);

      final execCmd = await _httpJson(
        'POST',
        '$baseUrl/api/v1/servers/srv_web1/exec',
        token: monitorToken,
        body: {'command': 'whoami'},
      );
      expect(execCmd.status, 403);

      final installF2b = await _httpJson(
        'POST',
        '$baseUrl/api/v1/servers/srv_web1/fail2ban/install',
        token: monitorToken,
        body: {'extraIgnoreIps': '203.0.113.10'},
      );
      expect(installF2b.status, 403);

      final installUa = await _httpJson(
        'POST',
        '$baseUrl/api/v1/servers/srv_web1/unattended-upgrades/install',
        token: monitorToken,
        body: const {},
      );
      expect(installUa.status, 403);

      final updateJail = await _httpJson(
        'POST',
        '$baseUrl/api/v1/servers/srv_web1/fail2ban/jail',
        token: monitorToken,
        body: {
          'jail': 'sshd',
          'maxretry': 3,
          'findtime': '1h',
          'bantime': '24h',
        },
      );
      expect(updateJail.status, 403);

      final putSettings = await _httpJson(
        'PUT',
        '$baseUrl/api/v1/settings',
        token: monitorToken,
        body: {'autoRefreshSeconds': 60},
      );
      expect(putSettings.status, 403);

      // 3. Sin token -> 401 Unauthorized
      final unauth = await _httpJson('GET', '$baseUrl/api/v1/state');
      expect(unauth.status, 401);
    });

    test('Rol admin gestiona servidores, tokens, alertas y emite eventos WebSocket en vivo', () async {
      // Conectar cliente WebSocket con token monitor
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${api.boundPort}/api/v1/ws?token=$monitorToken',
      );
      addTearDown(() => ws.close());

      final receivedEvents = <Map<String, dynamic>>[];
      final welcomeCompleter = Completer<void>();
      final updateCompleter = Completer<void>();

      ws.listen((data) {
        final map = jsonDecode(data as String) as Map<String, dynamic>;
        receivedEvents.add(map);
        if (map['type'] == 'welcome' && !welcomeCompleter.isCompleted) {
          welcomeCompleter.complete();
        }
        if (map['type'] == 'state_update' &&
            map['reason'] == 'server_added' &&
            !updateCompleter.isCompleted) {
          updateCompleter.complete();
        }
      });

      await welcomeCompleter.future.timeout(const Duration(seconds: 3));

      // Admin crea nuevo servidor -> debe disparar evento WS `server_added`
      final createSrv = await _httpJson(
        'POST',
        '$baseUrl/api/v1/servers',
        token: adminToken,
        body: {
          'id': 'srv_mail1',
          'name': 'Correo 01',
          'host': '203.0.113.20',
        },
      );
      expect(createSrv.status, 201);
      await updateCompleter.future.timeout(const Duration(seconds: 3));

      // Admin crea y revoca un token remoto
      final createTok = await _httpJson(
        'POST',
        '$baseUrl/api/v1/tokens',
        token: adminToken,
        body: {'name': 'Temporal', 'role': 'monitor'},
      );
      expect(createTok.status, 201);
      final tempPlaintext = createTok.json['plaintext'] as String;
      final tempId = (createTok.json['token'] as Map<String, dynamic>)['id']
          as String;

      final okMe =
          await _httpJson('GET', '$baseUrl/api/v1/auth/me', token: tempPlaintext);
      expect(okMe.status, 200);

      final revoke = await _httpJson(
        'DELETE',
        '$baseUrl/api/v1/tokens/$tempId',
        token: adminToken,
      );
      expect(revoke.status, 200);

      // Tras revocarlo, debe devolver 401
      final revokedMe =
          await _httpJson('GET', '$baseUrl/api/v1/auth/me', token: tempPlaintext);
      expect(revokedMe.status, 401);

      // Admin reconoce una alerta y la desmutea
      final ack = await _httpJson(
        'POST',
        '$baseUrl/api/v1/alerts/ack',
        token: adminToken,
        body: {
          'serverId': 'srv_web1',
          'alertKey': 'disk:/mnt/data',
          'alertTitle': 'Disco lleno',
          'snoozeMinutes': 60,
        },
      );
      expect(ack.status, 200);
      final ruleId =
          (ack.json['rule'] as Map<String, dynamic>)['id'] as String;

      final unmute = await _httpJson(
        'DELETE',
        '$baseUrl/api/v1/alerts/muted/$ruleId',
        token: adminToken,
      );
      expect(unmute.status, 200);
    });

    test('Sirve interfaz Web estática opcional con fallback SPA a index.html', () async {
      final webDir = await Directory.systemTemp.createTemp('cucusys_web_');
      addTearDown(() => webDir.delete(recursive: true));
      await File('${webDir.path}/index.html')
          .writeAsString('<html><body>CucuSys Web</body></html>');

      final webApi = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
        webDirectory: webDir.path,
      );
      await webApi.start();
      addTearDown(() => webApi.stop());

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:${webApi.boundPort}/servers/srv_web1'),
      );
      final res = await req.close();
      final html = await utf8.decoder.bind(res).join();
      expect(res.statusCode, 200);
      expect(html, contains('CucuSys Web'));
    });

    test('Filtro por IP/CIDR bloquea Web y API con 403 y respeta proxies de confianza sin spoofing', () async {
      // 1. Pruebas unitarias de IpCidrRule (IPv4, CIDR, IPv6, ::ffff:)
      final v4Range = IpCidrRule.tryParse('192.168.1.0/24')!;
      expect(v4Range.matchesIp('192.168.1.42'), isTrue);
      expect(v4Range.matchesIp('::ffff:192.168.1.99'), isTrue);
      expect(v4Range.matchesIp('192.168.2.1'), isFalse);

      final v6Range = IpCidrRule.tryParse('2001:db8::/32')!;
      expect(v6Range.matchesIp('2001:db8::1234'), isTrue);
      expect(v6Range.matchesIp('2001:db9::1'), isFalse);

      // 2. Servidor detrás de Nginx local (trustedProxies: 127.0.0.1) permitiendo solo 203.0.113.0/24
      final webDir = await Directory.systemTemp.createTemp('cucusys_sec_web_');
      addTearDown(() => webDir.delete(recursive: true));
      await File('${webDir.path}/index.html').writeAsString('<html>OK</html>');

      final filteredApi = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
        webDirectory: webDir.path,
        ipAccessControl: IpAccessControl.fromStrings(
          allowedCidrs: const ['203.0.113.0/24'],
          trustedProxies: const ['127.0.0.1'],
        ),
      );
      await filteredApi.start();
      addTearDown(() => filteredApi.stop());

      Future<int> getStatus(String path, {Map<String, String>? headers}) async {
        final client = HttpClient();
        try {
          final req = await client.getUrl(
            Uri.parse('http://127.0.0.1:${filteredApi.boundPort}$path'),
          );
          headers?.forEach(req.headers.set);
          final res = await req.close();
          await res.drain<void>();
          return res.statusCode;
        } finally {
          client.close(force: true);
        }
      }

      // Health directo desde loopback sin cabeceras proxy sigue funcionando (para `cucusys-server status`)
      expect(await getStatus('/api/v1/health'), 200);

      // Acceso Web `/` desde IP NO permitida vía proxy -> 403 Forbidden
      expect(
        await getStatus('/', headers: {'X-Forwarded-For': '198.51.100.77'}),
        403,
      );
      // Acceso API desde IP NO permitida vía proxy -> 403 Forbidden
      expect(
        await getStatus(
          '/api/v1/state',
          headers: {
            'Authorization': 'Bearer $adminToken',
            'X-Forwarded-For': '198.51.100.77',
          },
        ),
        403,
      );

      // Acceso Web `/` y API desde IP permitida (203.0.113.15) -> 200 OK
      expect(
        await getStatus('/', headers: {'X-Forwarded-For': '203.0.113.15'}),
        200,
      );
      expect(
        await getStatus(
          '/api/v1/security/status',
          headers: {
            'Authorization': 'Bearer $adminToken',
            'X-Forwarded-For': '203.0.113.15',
          },
        ),
        200,
      );

      // Anti-spoofing: si NO hay trustedProxies, ignorar X-Forwarded-For falsificado
      final noProxyApi = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
        ipAccessControl: IpAccessControl.fromStrings(
          allowedCidrs: const ['203.0.113.15'],
          trustedProxies: const [], // ningún proxy de confianza
        ),
      );
      await noProxyApi.start();
      addTearDown(() => noProxyApi.stop());

      final spoofClient = HttpClient();
      addTearDown(() => spoofClient.close(force: true));
      final spoofReq = await spoofClient.getUrl(
        Uri.parse('http://127.0.0.1:${noProxyApi.boundPort}/api/v1/state'),
      );
      spoofReq.headers.set('Authorization', 'Bearer $adminToken');
      spoofReq.headers.set('X-Forwarded-For', '203.0.113.15');
      final spoofRes = await spoofReq.close();
      await spoofRes.drain<void>();
      // Peer real es 127.0.0.1 (no está en allowlist) -> debe ignorar cabecera y devolver 403
      expect(spoofRes.statusCode, 403);
    });

    test('Rate-limiting anti fuerza bruta devuelve 429 tras superar fallos 401', () async {
      var now = DateTime.utc(2026, 12, 29, 17, 0, 0);
      final limitedApi = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
        rateLimiter: AuthRateLimiter(
          maxFailures: 3,
          window: const Duration(minutes: 5),
          blockDuration: const Duration(minutes: 10),
          clock: () => now,
        ),
      );
      await limitedApi.start();
      addTearDown(() => limitedApi.stop());

      final url = 'http://127.0.0.1:${limitedApi.boundPort}/api/v1/auth/me';

      // 3 intentos fallidos -> 401
      for (int i = 0; i < 3; i++) {
        final r = await _httpJson('GET', url, token: 'token_malo_$i');
        expect(r.status, 401);
      }

      // 4.º intento (incluso con token válido) -> bloqueado con 429 Too Many Requests
      final blocked = await _httpJson('GET', url, token: adminToken);
      expect(blocked.status, 429);
      expect((blocked.json['retryAfterSeconds'] as num).toInt(), greaterThan(0));

      // Tras pasar la ventana de bloqueo (10 min + 1s) -> vuelve a permitir acceso
      now = now.add(const Duration(minutes: 10, seconds: 1));
      final recovered = await _httpJson('GET', url, token: adminToken);
      expect(recovered.status, 200);
    });

    test('Configuración de dominio HTTPS y filtro IP desde panel (solo admin + anti auto-bloqueo)', () async {
      expect(WebAccessManager.isValidDomain('cucusys.ejemplo.es'), isTrue);
      expect(WebAccessManager.isValidDomain('sub.noc.ejemplo.es'), isTrue);
      expect(WebAccessManager.isValidDomain('malo;rm -rf /'), isFalse);
      expect(WebAccessManager.isValidDomain('localhost'), isFalse);

      final invokedArgs = <List<String>>[];
      final mockManager = WebAccessManager(
        helperAvailableOverride: true,
        commandRunner: (exe, args) async {
          invokedArgs.add([exe, ...args]);
          if (args.contains('configure-domain')) {
            return ProcessResult(
              0,
              0,
              'NGINX_STATUS:ok\nSSL_STATUS:enabled\n',
              '',
            );
          }
          return ProcessResult(0, 0, 'IP_FILTER_SAVED:ok\n', '');
        },
      );

      final panelApi = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
        webAccessManager: mockManager,
      );
      await panelApi.start();
      addTearDown(() => panelApi.stop());
      final pUrl = 'http://127.0.0.1:${panelApi.boundPort}';

      // 1. Monitor recibe 403 en endpoints de acceso web
      final monDeny = await _httpJson(
        'GET',
        '$pUrl/api/v1/server/web-access',
        token: monitorToken,
      );
      expect(monDeny.status, 403);

      // 2. Admin consulta estado actual
      final getStatus = await _httpJson(
        'GET',
        '$pUrl/api/v1/server/web-access',
        token: adminToken,
      );
      expect(getStatus.status, 200);
      expect(getStatus.json['helperAvailable'], isTrue);
      expect(getStatus.json['clientIp'], '127.0.0.1');

      // 3. Admin configura dominio con inyección -> 400 Bad Request
      final badDom = await _httpJson(
        'POST',
        '$pUrl/api/v1/server/web-access/domain',
        token: adminToken,
        body: {'domain': 'evil.com;cat /etc/passwd'},
      );
      expect(badDom.status, 400);

      // 4. Admin configura dominio válido con SSL -> 200 OK + https://
      final okDom = await _httpJson(
        'POST',
        '$pUrl/api/v1/server/web-access/domain',
        token: adminToken,
        body: {
          'domain': 'https://cucusys.ejemplo.es/',
          'email': 'admin@ejemplo.es',
          'enableSsl': true,
        },
      );
      expect(okDom.status, 200);
      expect(okDom.json['ok'], isTrue);
      expect(okDom.json['httpsEnabled'], isTrue);
      expect(okDom.json['url'], 'https://cucusys.ejemplo.es');
      expect(
        invokedArgs.last,
        containsAll(['configure-domain', '--domain', 'cucusys.ejemplo.es']),
      );

      // 5. Salvaguarda anti auto-bloqueo: intentar filtrar sin incluir 127.0.0.1 -> 400
      final selfLock = await _httpJson(
        'PUT',
        '$pUrl/api/v1/server/web-access/ip-filter',
        token: adminToken,
        body: {'allowIps': '203.0.113.50'},
      );
      expect(selfLock.status, 400);

      // 6. Guardar filtro incluyendo 127.0.0.1 -> 200 OK, aplicado en vivo y persistido
      final saveIps = await _httpJson(
        'PUT',
        '$pUrl/api/v1/server/web-access/ip-filter',
        token: adminToken,
        body: {
          'allowIps': '127.0.0.1,192.168.1.0/24',
          'trustedProxies': '127.0.0.1,::1',
        },
      );
      expect(saveIps.status, 200);
      expect(saveIps.json['persisted'], isTrue);
      expect(panelApi.ipAccessControl.isAllowListActive, isTrue);
      expect(panelApi.ipAccessControl.isIpAllowed('192.168.1.55'), isTrue);
      expect(panelApi.ipAccessControl.isIpAllowed('198.51.100.99'), isFalse);
    });
  });

  group('Etapa 3.2 — CLI cucusys-server (init, token, reset-admin)', () {
    test('Flujo completo init -> token create/list/revoke -> reset-admin', () async {
      final dir = await Directory.systemTemp.createTemp('cucusys_cli_');
      addTearDown(() => dir.delete(recursive: true));
      final envFile = '${dir.path}/cucusys-server.env';

      Future<({int code, String out, String err})> runCli(
        List<String> args,
      ) async {
        final out = StringBuffer();
        final err = StringBuffer();
        final cli = CucuSysServerCli(
          stdoutSink: out,
          stderrSink: err,
          environment: {'HOME': dir.path},
        );
        final code = await cli.run(args);
        return (code: code, out: out.toString(), err: err.toString());
      }

      // 1. init
      final initRes = await runCli([
        'init',
        '--data-dir',
        dir.path,
        '--bind',
        '127.0.0.1:8790',
        '--env-file',
        envFile,
      ]);
      expect(initRes.code, 0, reason: initRes.err);
      expect(initRes.out, contains('cucusys_adm_'));
      expect(await File(envFile).exists(), isTrue);

      // 2. token create --role monitor
      final createRes = await runCli([
        'token',
        'create',
        '--role',
        'monitor',
        '--name',
        'TV NOC',
        '--data-dir',
        dir.path,
      ]);
      expect(createRes.code, 0, reason: createRes.err);
      expect(createRes.out, contains('cucusys_mon_'));

      // Extraer ID del token monitor creado
      final idMatch = RegExp(r'ID:\s+(tok_\S+)').firstMatch(createRes.out);
      expect(idMatch, isNotNull);
      final monId = idMatch!.group(1)!;

      // 3. token list
      final listRes = await runCli(['token', 'list', '--data-dir', dir.path]);
      expect(listRes.code, 0);
      expect(listRes.out, contains('TV NOC'));
      expect(listRes.out, contains('monitor'));
      expect(listRes.out, contains('admin'));

      // 4. token revoke
      final revRes = await runCli([
        'token',
        'revoke',
        monId,
        '--data-dir',
        dir.path,
      ]);
      expect(revRes.code, 0);

      // 5. reset-admin
      final resetRes = await runCli([
        'reset-admin',
        '--data-dir',
        dir.path,
      ]);
      expect(resetRes.code, 0);
      expect(resetRes.out, contains('cucusys_adm_'));
      expect(resetRes.out, contains('revocados'));
    });
  });

  group('Fail2Ban 1-clic auto-installer', () {
    test('sanitizeExtraIgnoreIps filtra inyecciones y conserva IPv4/IPv6/CIDR', () {
      final clean = Fail2BanInstallerScript.sanitizeExtraIgnoreIps(
        '203.0.113.10, 198.51.100.0/24; 2001:db8::1 \$(rm -rf /) ;bad|token',
      );
      expect(clean, '203.0.113.10 198.51.100.0/24 2001:db8::1');
    });

    test('buildInstallScript incluye proteccion anti-autobloqueo y validacion', () {
      final script = Fail2BanInstallerScript.buildInstallScript(
        extraIgnoreIps: '203.0.113.55; \$(id)',
      );
      expect(script, contains('SSH_CLIENT'));
      expect(script, contains('127.0.0.1/8 ::1'));
      expect(script, contains('EXTRA_IPS="203.0.113.55"'));
      expect(script, isNot(contains(r'$(id)')));
      expect(script, contains('fail2ban-client -t'));
      expect(script, contains('[sshd]'));
      expect(script, contains('[recidive]'));
    });

    test('buildSafeBanCommand y buildSafeBanManyScript protegen SSH_CLIENT e ignoreip', () {
      final single =
          Fail2BanInstallerScript.buildSafeBanCommand('sshd', '198.51.100.7');
      expect(single, contains('SSH_CLIENT'));
      expect(single, contains('ignoreip'));
      expect(single, contains('127.0.0.1'));
      expect(single, contains('fail2ban-client set'));

      final many = Fail2BanInstallerScript.buildSafeBanManyScript([
        ('sshd', '198.51.100.7'),
        ('sshd', '203.0.113.9'),
      ]);
      expect(many, contains('SKIP:'));
      expect(many, contains('ignoreip'));
    });
  });

  group('Detección de acceso SSH desde IP nueva + regla hosts.allow >= 30 días', () {
    const nowEpoch = 1798620000; // 2026-12-30 ~08:40 UTC
    const mtimeOld45d = nowEpoch - (45 * 86400);
    const mtimeRecent5d = nowEpoch - (5 * 86400);

    test('Alerta CRITICAL para IP nueva, ignora IP con login previo, SELF_SSH_IP y hosts.allow >= 30 días', () {
      final registry = CoreModuleRegistry();
      final res = AuthAuditInspector.parseOutput('''
===WHO===
root pts/0 2026-12-30 08:30 (203.0.113.99)
===LAST===
===UID0===
===EMPTYPASS===
===SUDOERS===
===MAC===
apparmor|enforcing
===AUTOUPD===
active
===F2B===
F2B_OK=1
F2B_JAIL=sshd
SELF_SSH_IP=198.51.100.10
IGNORE_IP=198.51.100.10
===FAILED===
===HOSTS_ALLOW_META===
NOW_EPOCH=$nowEpoch
MTIME=$mtimeOld45d
RULE=sshd: 203.0.113.50, 192.0.2.0/24
RULE=sshd: ALL
===SSH_RECENT_LOGINS===
J|2026-12-30T08:30:00+00:00 srv sshd-session[101]: Accepted publickey for root from 203.0.113.99 port 51234 ssh2
J|2026-12-30T08:25:00+00:00 srv sshd-session[102]: Accepted publickey for root from 198.51.100.10 port 51235 ssh2
J|2026-12-30T08:20:00+00:00 srv sshd-session[103]: Accepted publickey for root from 203.0.113.50 port 51236 ssh2
J|2026-12-30T08:15:00+00:00 srv sshd-session[104]: Accepted publickey for ops from 192.0.2.42 port 51237 ssh2
J|2026-12-30T08:10:00+00:00 srv sshd-session[105]: Accepted password for admin from 198.51.100.77 port 51238 ssh2
===SSH_WTMP_HISTORY===
W|admin    pts/0        198.51.100.77    Mon Dec 21 13:24:51 2026 - Mon Dec 21 13:26:35 2026  (00:01)
===END===
''');
      expect(res.health, ModuleHealth.critical);
      final data = res.data as AuthAuditData;
      expect(data.hostsAllowAgeDays, 45);
      expect(data.hostsAllowTrusted, isTrue);
      // Solo 203.0.113.99 debe disparar alerta:
      // - 198.51.100.10 es SELF_SSH_IP
      // - 203.0.113.50 y 192.0.2.42 están en hosts.allow (>= 30 días sin cambios)
      // - 198.51.100.77 ya tenía login previo el 21 de diciembre
      // - `sshd: ALL` NO exime a 203.0.113.99
      expect(data.newSshLogins.map((e) => e.ip).toList(), ['203.0.113.99']);
      expect(data.newSshLogins.first.user, 'root');
      expect(data.newSshLogins.first.method, 'publickey');
      expect(data.newSshLogins.first.inHostsAllow, isFalse);
      expect(
        res.alerts.any(
          (a) => a.isCritical && a.key == 'new_ssh_login_ip:203.0.113.99',
        ),
        isTrue,
      );

      final rt = registry.decodeResult(registry.encodeResult(res));
      final rtData = rt.data as AuthAuditData;
      expect(rtData.newSshLogins.length, 1);
      expect(rtData.newSshLogins.first.ip, '203.0.113.99');
      expect(rtData.hostsAllowTrusted, isTrue);
    });

    test('NO exime IP en /etc/hosts.allow si el fichero se modificó hace menos de 30 días', () {
      final res = AuthAuditInspector.parseOutput('''
===WHO===
===LAST===
===UID0===
===EMPTYPASS===
===SUDOERS===
===MAC===
apparmor|enforcing
===AUTOUPD===
active
===F2B===
F2B_OK=1
F2B_JAIL=sshd
===FAILED===
===HOSTS_ALLOW_META===
NOW_EPOCH=$nowEpoch
MTIME=$mtimeRecent5d
RULE=sshd: 203.0.113.50
===SSH_RECENT_LOGINS===
J|2026-12-30T08:30:00+00:00 srv sshd-session[101]: Accepted password for root from 203.0.113.50 port 51234 ssh2
===SSH_WTMP_HISTORY===
===END===
''');
      expect(res.health, ModuleHealth.critical);
      final data = res.data as AuthAuditData;
      expect(data.hostsAllowAgeDays, 5);
      expect(data.hostsAllowTrusted, isFalse);
      expect(data.newSshLogins.length, 1);
      expect(data.newSshLogins.first.ip, '203.0.113.50');
      expect(data.newSshLogins.first.inHostsAllow, isTrue);
      expect(
        res.alerts.any(
          (a) =>
              a.isCritical &&
              a.key == 'new_ssh_login_ip:203.0.113.50' &&
              a.message.contains('modificado hace 5 día(s)'),
        ),
        isTrue,
      );
    });

    test('RelaysInspector ignora unidades plantilla systemd (*@)', () {
      final res = RelaysInspector.parseOutput('''
RELAY|stunnel@|Relay/Proxy personalizado|stunnel@|inactive
''');
      expect(res.detected, isFalse);

      final res2 = RelaysInspector.parseOutput('''
RELAY|stunnel@|Relay/Proxy personalizado|stunnel@|inactive
RELAY|HAProxy|Load Balancer / Proxy|haproxy|active
''');
      expect(res2.detected, isTrue);
      expect(res2.health, ModuleHealth.healthy);
      final items = res2.data as List<DetectedRelayEntry>;
      expect(items.map((e) => e.unit).toList(), ['haproxy']);
    });

    test('UnattendedUpgradesInstallerScript genera script seguro sin reinicio automático', () {
      final script = UnattendedUpgradesInstallerScript.buildInstallScript();
      expect(script, contains('unattended-upgrades'));
      expect(script, contains('Automatic-Reboot "false"'));
      expect(script, contains('--force-confold'));
      expect(script, contains('--dry-run'));
      expect(script, contains('dnf-automatic'));
    });

    test('Auto-actualización por servidor respeta umbral, tramo horario (incl. medianoche) y cooldown', () {
      final srv = const ServerProfile(
        id: 'srv_auto',
        name: 'Auto01',
        host: '198.51.100.20',
        autoUpdateOnThreshold: true,
        autoUpdateWindowStartHour: 23,
        autoUpdateWindowEndHour: 4,
      );

      // Serialización JSON conserva configuración
      final rt = ServerProfile.fromJson(srv.toJson());
      expect(rt.autoUpdateOnThreshold, isTrue);
      expect(rt.autoUpdateWindowStartHour, 23);
      expect(rt.autoUpdateWindowEndHour, 4);
      expect(rt.autoUpdateWindowLabel, '23:00–04:00');

      // Ventana nocturna 23:00–04:00: 23:30 y 02:15 dentro, 12:00 y 04:00 fuera
      expect(rt.isWithinAutoUpdateWindow(DateTime(2026, 12, 30, 23, 30)), isTrue);
      expect(rt.isWithinAutoUpdateWindow(DateTime(2026, 12, 30, 2, 15)), isTrue);
      expect(rt.isWithinAutoUpdateWindow(DateTime(2026, 12, 30, 4, 0)), isFalse);
      expect(rt.isWithinAutoUpdateWindow(DateTime(2026, 12, 30, 12, 0)), isFalse);

      // Por debajo del umbral (2 <= 10) NO dispara aunque esté en horario
      expect(
        ServerProfile.shouldTriggerAutoUpdate(
          server: rt,
          updatesAvailable: 2,
          daysSinceLastUpdate: 1,
          updatesWarningThreshold: 10,
          updatesMaxDaysWithoutUpdate: 30,
          nowLocal: DateTime(2026, 12, 30, 2, 0),
        ),
        isFalse,
      );

      // Superando umbral (12 > 10) y dentro del horario SÍ dispara
      expect(
        ServerProfile.shouldTriggerAutoUpdate(
          server: rt,
          updatesAvailable: 12,
          daysSinceLastUpdate: 1,
          updatesWarningThreshold: 10,
          updatesMaxDaysWithoutUpdate: 30,
          nowLocal: DateTime(2026, 12, 30, 2, 0),
        ),
        isTrue,
      );

      // Cooldown de 18h impide bucle inmediato
      expect(
        ServerProfile.shouldTriggerAutoUpdate(
          server: rt,
          updatesAvailable: 12,
          daysSinceLastUpdate: 1,
          updatesWarningThreshold: 10,
          updatesMaxDaysWithoutUpdate: 30,
          nowLocal: DateTime(2026, 12, 30, 2, 30),
          lastAutoUpdateAt: DateTime(2026, 12, 30, 2, 0),
        ),
        isFalse,
      );

      // Servidor pausado nunca se auto-actualiza
      expect(
        ServerProfile.shouldTriggerAutoUpdate(
          server: rt.copyWith(monitoringPaused: true),
          updatesAvailable: 20,
          daysSinceLastUpdate: 40,
          updatesWarningThreshold: 10,
          updatesMaxDaysWithoutUpdate: 30,
          nowLocal: DateTime(2026, 12, 30, 2, 0),
        ),
        isFalse,
      );
    });

    test('Fail2Ban jail config parser/validator y filtro anti-duplicados de fail2ban.observer', () {
      expect(Fail2BanInstallerScript.formatDurationCompact('600'), '10m');
      expect(Fail2BanInstallerScript.formatDurationCompact('7200'), '2h');
      expect(Fail2BanInstallerScript.formatDurationCompact('86400'), '1d');
      expect(Fail2BanInstallerScript.isValidDuration('24h'), isTrue);
      expect(Fail2BanInstallerScript.isValidDuration('-1'), isTrue);
      expect(Fail2BanInstallerScript.isValidDuration('10m;rm -rf /'), isFalse);

      final parsed = Fail2BanInstallerScript.parseReadJailConfig(
        'JAIL=sshd\nMAXRETRY=3\nFINDTIME=3600\nBANTIME=86400\nIGNOREIP=127.0.0.1/8 ::1\n',
        fallbackJail: 'sshd',
      );
      expect(parsed['maxretry'], 3);
      expect(parsed['findtime'], '1h');
      expect(parsed['bantime'], '1d');

      final script = Fail2BanInstallerScript.buildUpdateJailConfigScript(
        jail: 'sshd',
        maxretry: 3,
        findtime: '1h',
        bantime: '24h',
      );
      expect(script, contains('fail2ban-client -t'));
      expect(script, contains('fail2ban-client reload'));
      expect(
        () => Fail2BanInstallerScript.buildUpdateJailConfigScript(
          jail: 'sshd;id',
          maxretry: 3,
          findtime: '1h',
          bantime: '24h',
        ),
        throwsArgumentError,
      );

      // fail2ban.observer no debe duplicar el contador de intentos de fail2ban.filter
      final f2bRes = Fail2BanInspector.parseOutput(
        '''
FOUND:1
ACTIVE:active
NOW_EPOCH:1798634400
===JAIL:sshd===
Status for the jail: sshd
|- Filter
|  |- Currently failed: 2
|  |- Total failed: 2
`- Actions
   |- Currently banned: 0
   |- Total banned: 0
   `- Banned IP list:
===FOUND_HISTORY===
2026-12-30 12:23:42,646 fail2ban.filter   [100]: INFO    [sshd] Found 198.51.100.55 - 2026-12-30 12:23:42
2026-12-30 12:23:42,646 fail2ban.observer [100]: INFO    [sshd] Found 198.51.100.55, bad - 2026-12-30 12:23:42, 1 # -> 2.0
2026-12-30 12:41:41,909 fail2ban.filter   [100]: INFO    [sshd] Found 198.51.100.55 - 2026-12-30 12:41:41
2026-12-30 12:41:41,921 fail2ban.observer [100]: INFO    [sshd] Found 198.51.100.55, bad - 2026-12-30 12:41:41, 1 # -> 2.0
===EVENTS===
''',
        nowOverride: DateTime(2026, 12, 30, 12, 50),
      );
      final f2bData = f2bRes.data as Fail2BanData;
      expect(f2bData.unbannedAttackers.length, 1);
      expect(f2bData.unbannedAttackers.first.attempts, 2);

      // Multi-jail: muestra todas las jails en jailsLabel y en la alerta
      final multiJailRes = Fail2BanInspector.parseOutput(
        '''
FOUND:1
ACTIVE:active
NOW_LOCAL:2026-12-31 13:55:00
===JAIL:nginx-bad-request===
Status for the jail: nginx-bad-request
|- Filter
|  |- Currently failed: 2
|  |- Total failed: 4
`- Actions
   |- Currently banned: 0
   |- Total banned: 0
   `- Banned IP list:
===JAIL:nginx-botsearch===
Status for the jail: nginx-botsearch
|- Filter
|  |- Currently failed: 2
|  |- Total failed: 4
`- Actions
   |- Currently banned: 0
   |- Total banned: 0
   `- Banned IP list:
===FOUND_HISTORY===
2026-12-31 09:03:01,937 fail2ban.filter [100]: INFO [nginx-botsearch] Found 185.218.86.26 - 2026-12-31 09:03:01
2026-12-31 09:03:04,760 fail2ban.filter [100]: INFO [nginx-bad-request] Found 185.218.86.26 - 2026-12-31 09:03:04
2026-12-31 09:03:07,612 fail2ban.filter [100]: INFO [nginx-bad-request] Found 185.218.86.26 - 2026-12-31 09:03:07
2026-12-31 09:03:13,147 fail2ban.filter [100]: INFO [nginx-botsearch] Found 185.218.86.26 - 2026-12-31 09:03:13
2026-12-31 13:48:43,952 fail2ban.filter [100]: INFO [nginx-botsearch] Found 185.218.86.26 - 2026-12-31 13:48:43
2026-12-31 13:48:43,953 fail2ban.filter [100]: INFO [nginx-botsearch] Found 185.218.86.26 - 2026-12-31 13:48:43
2026-12-31 13:48:44,300 fail2ban.filter [100]: INFO [nginx-bad-request] Found 185.218.86.26 - 2026-12-31 13:48:44
2026-12-31 13:48:44,777 fail2ban.filter [100]: INFO [nginx-bad-request] Found 185.218.86.26 - 2026-12-31 13:48:44
===EVENTS===
''',
      );
      final multiData = multiJailRes.data as Fail2BanData;
      expect(multiData.unbannedAttackers.length, 1);
      final multiAtt = multiData.unbannedAttackers.first;
      expect(multiAtt.attempts, 8);
      expect(multiAtt.jail, 'nginx-bad-request');
      expect(multiAtt.jails, ['nginx-botsearch', 'nginx-bad-request']);
      expect(multiAtt.jailsLabel, 'nginx-botsearch + nginx-bad-request');
      expect(
        multiJailRes.alerts.first.message,
        contains('[nginx-botsearch + nginx-bad-request]'),
      );
      final roundTrip = UnbannedAttacker.fromJson(multiAtt.toJson());
      expect(roundTrip.jails, ['nginx-botsearch', 'nginx-bad-request']);
      expect(roundTrip.jailsLabel, 'nginx-botsearch + nginx-bad-request');

      // Plantilla por defecto y recomendaciones por jail
      final installScript = Fail2BanInstallerScript.buildInstallScript();
      expect(
        installScript,
        contains('[nginx-botsearch]\nenabled = true\nport = http,https\nlogpath = /var/log/nginx/access.log\nmaxretry = 3\nfindtime = 24h'),
      );
      expect(
        installScript,
        contains('[nginx-bad-request]\nenabled = true\nport = http,https\nlogpath = /var/log/nginx/access.log\nmaxretry = 4\nfindtime = 24h'),
      );
      expect(installScript, contains('maxretry = 5\nfindtime = 24h\nbantime = 2h'));
      final sshRec = Fail2BanInstallerScript.recommendedProfileForJail('sshd')!;
      expect(sshRec.maxretry, 5);
      expect(sshRec.findtime, '24h');
      expect(sshRec.warnLongWindow, isFalse);
      final botRec = Fail2BanInstallerScript.recommendedProfileForJail('nginx-botsearch')!;
      expect(botRec.maxretry, 3);
      expect(botRec.findtime, '24h');
      expect(botRec.warnLongWindow, isFalse);
      final authRec = Fail2BanInstallerScript.recommendedProfileForJail('dovecot')!;
      expect(authRec.findtime, '10m');
      expect(authRec.warnLongWindow, isTrue);

      // Umbrales sin falsos positivos por goteos lentos + rate-limit nunca CRITICAL
      const mildAttacker = UnbannedAttacker(
        ip: '198.51.100.11',
        jail: 'sshd',
        attempts: 3,
        lastSeen: '2026-12-31 13:50:00',
        recentHourAttempts: 3,
      );
      expect(mildAttacker.isActionableThreat, isFalse);
      expect(mildAttacker.isSevereThreat, isFalse);

      // Goteo lento (~1 intento/hora durante 10h) no debe disparar alerta ruidosa
      const slowDripAttacker = UnbannedAttacker(
        ip: '37.19.211.100',
        jail: 'sshd',
        attempts: 10,
        lastSeen: '2027-01-01 21:11:43',
        recentHourAttempts: 1,
      );
      expect(slowDripAttacker.isActionableThreat, isFalse);
      expect(slowDripAttacker.isSevereThreat, isFalse);

      // Goteo lento muy persistente (>=20 en 24h) sí avisa como WARNING, nunca CRITICAL
      const persistentSlowDrip = UnbannedAttacker(
        ip: '37.19.211.100',
        jail: 'sshd',
        attempts: 20,
        lastSeen: '2027-01-01 21:11:43',
        recentHourAttempts: 1,
      );
      expect(persistentSlowDrip.isActionableThreat, isTrue);
      expect(persistentSlowDrip.isSevereThreat, isFalse);

      // Ráfaga sostenida activa sí marca CRITICAL
      const activeBurst = UnbannedAttacker(
        ip: '198.51.100.77',
        jail: 'sshd',
        attempts: 15,
        lastSeen: '2027-01-01 21:11:43',
        recentHourAttempts: 5,
      );
      expect(activeBurst.isActionableThreat, isTrue);
      expect(activeBurst.isSevereThreat, isTrue);

      const rateLimitHeavy = UnbannedAttacker(
        ip: '80.29.160.220',
        jail: 'nginx-limit-req',
        jails: ['nginx-limit-req'],
        attempts: 20,
        lastSeen: '2026-12-31 13:50:00',
        recentHourAttempts: 12,
      );
      expect(rateLimitHeavy.isRateLimitOnly, isTrue);
      expect(rateLimitHeavy.isActionableThreat, isTrue);
      expect(rateLimitHeavy.isSevereThreat, isFalse);

      // Comandos de desbloqueo individual y masivo + validación anti-inyección
      expect(
        Fail2BanInstallerScript.buildUnbanIpCommand('80.29.160.220'),
        "fail2ban-client unban '80.29.160.220'",
      );
      expect(
        Fail2BanInstallerScript.buildUnbanIpCommand(
          '80.29.160.220',
          jail: 'nginx-limit-req',
        ),
        "fail2ban-client set 'nginx-limit-req' unbanip '80.29.160.220'",
      );
      expect(
        Fail2BanInstallerScript.buildUnbanAllCommand(),
        'fail2ban-client unban --all',
      );
      expect(
        Fail2BanInstallerScript.buildUnbanAllCommand(jail: 'sshd'),
        "fail2ban-client set 'sshd' unbanip --all",
      );
      expect(
        () => Fail2BanInstallerScript.buildUnbanIpCommand('80.29.160.220;id'),
        throwsArgumentError,
      );
      expect(
        () => Fail2BanInstallerScript.buildUnbanAllCommand(jail: 'sshd;id'),
        throwsArgumentError,
      );
    });
  });

  group('Auditoría integral — regresiones API, seguridad y parsers Linux', () {
    test('REST API rechaza rol de token inválido, jail inválida y acción systemd inválida con 400 + PUT preserva campos y limpia huella SSH', () async {
      final dir = await Directory.systemTemp.createTemp('cucusys_audit_api_');
      addTearDown(() => dir.delete(recursive: true));

      final engine = CucuSysServerEngine(dataDirectory: dir.path);
      await engine.initialize();
      addTearDown(engine.dispose);

      final (_, adminPlaintext) = await engine.createToken(
        name: 'AuditAdmin',
        role: RemoteServerRole.admin,
      );
      final api = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
      );
      await api.start();
      addTearDown(api.stop);
      final base = 'http://127.0.0.1:${api.boundPort}';

      // 1. POST /api/v1/tokens con rol inválido -> 400
      final badTok = await _httpJson(
        'POST',
        '$base/api/v1/tokens',
        token: adminPlaintext,
        body: {'name': 'Bad', 'role': 'superadmin'},
      );
      expect(badTok.status, HttpStatus.badRequest);

      // Crear servidor con campos extra y huella SSH
      final created = await engine.addServer(
        const ServerProfile(
          id: 'srv_audit_1',
          name: 'Web01',
          host: '198.51.100.10',
          port: 22,
          username: 'root',
          pinnedServices: ['nginx', 'php8.3-fpm'],
          enabledModules: ['nginx', 'fail2ban'],
          sshHostKeyFingerprint: 'SHA256:oldfingerprint',
          sshHostKeyType: 'ssh-ed25519',
        ),
      );
      expect(created.sshHostKeyFingerprint, 'SHA256:oldfingerprint');

      // 2. GET /fail2ban/jail con nombre inválido -> 400 (no 500)
      final badJail = await _httpJson(
        'GET',
        '$base/api/v1/servers/srv_audit_1/fail2ban/jail?jail=sshd;id',
        token: adminPlaintext,
      );
      expect(badJail.status, HttpStatus.badRequest);

      // 2b. POST /fail2ban/ban rechaza autobloqueo de la propia IP cliente (127.0.0.1) -> 400
      final selfBan = await _httpJson(
        'POST',
        '$base/api/v1/servers/srv_audit_1/fail2ban/ban',
        token: adminPlaintext,
        body: {'jail': 'sshd', 'ip': '127.0.0.1'},
      );
      expect(selfBan.status, HttpStatus.badRequest);
      expect(selfBan.json['error'].toString(), contains('propia IP actual'));

      // 2c. POST /fail2ban/unban y /unban-all rechazan entrada inválida -> 400
      final badUnban = await _httpJson(
        'POST',
        '$base/api/v1/servers/srv_audit_1/fail2ban/unban',
        token: adminPlaintext,
        body: {'ip': '1.2.3.4;id'},
      );
      expect(badUnban.status, HttpStatus.badRequest);

      final badUnbanAll = await _httpJson(
        'POST',
        '$base/api/v1/servers/srv_audit_1/fail2ban/unban-all',
        token: adminPlaintext,
        body: {'jail': 'sshd;id'},
      );
      expect(badUnbanAll.status, HttpStatus.badRequest);

      // 3. POST /services/:unit/:action con acción inválida -> 400 (no 500)
      final badSvc = await _httpJson(
        'POST',
        '$base/api/v1/servers/srv_audit_1/services/nginx/destroy',
        token: adminPlaintext,
      );
      expect(badSvc.status, HttpStatus.badRequest);

      // 4. PUT /api/v1/servers/:id parcial conserva pinnedServices y limpia huella con clearSshHostKey
      final putPartial = await _httpJson(
        'PUT',
        '$base/api/v1/servers/srv_audit_1',
        token: adminPlaintext,
        body: {
          'name': 'Web01-Renamed',
          'clearSshHostKey': true,
        },
      );
      expect(putPartial.status, HttpStatus.ok);
      final updatedSrv = ServerProfile.fromJson(
        putPartial.json['server'] as Map<String, dynamic>,
      );
      expect(updatedSrv.name, 'Web01-Renamed');
      expect(updatedSrv.host, '198.51.100.10');
      expect(updatedSrv.pinnedServices, ['nginx', 'php8.3-fpm']);
      expect(updatedSrv.enabledModules, ['nginx', 'fail2ban']);
      expect(updatedSrv.sshHostKeyFingerprint, isNull);
    });

    test('StorageHealthInspector parsea mdstat con (auto-read-only)', () {
      final res = StorageHealthInspector.parseOutput('''
===MDSTAT===
Personalities : [raid1]
md0 : active (auto-read-only) raid1 sda1[0] sdb1[1]
      1047552 blocks super 1.2 [2/2] [UU]

===ZFS===
===SMART===
''');
      expect(res.detected, isTrue);
      expect(res.health, ModuleHealth.healthy);
      final data = res.data as StorageHealthData;
      expect(data.mdArrays.length, 1);
      expect(data.mdArrays.first.device, 'md0');
      expect(data.mdArrays.first.level, 'raid1');
      expect(data.mdArrays.first.degraded, isFalse);
      expect(data.mdArrays.first.memberMask, 'UU');
    });

    test('Fail2BanInspector usa NOW_LOCAL para zona horaria remota y buildIpDetailCommand cita el IP', () {
      final cmd = Fail2BanInspector.buildIpDetailCommand('198.51.100.5\$(id)');
      expect(cmd, contains("printf '=== RESUMEN DE LOGS PARA %s ===\\n'"));
      expect(cmd, isNot(contains('echo "=== RESUMEN DE LOGS PARA')));

      // NOW_LOCAL está 10 minutos después del evento (aunque NOW_EPOCH en UTC difiera en horas)
      final res = Fail2BanInspector.parseOutput('''
FOUND:1
NOW_EPOCH:1700000000
NOW_LOCAL:2026-12-30 14:15:00
ACTIVE:active
===JAIL:sshd===
Status for the jail: sshd
|- Filter
|  |- Currently failed: 3
|  |- Total failed: 3
`- Actions
   |- Currently banned: 0
   |- Total banned: 0
   `- Banned IP list:
===FOUND_HISTORY===
2026-12-30 14:05:00,100 fail2ban.filter [1]: INFO [sshd] Found 198.51.100.88 - 2026-12-30 14:05:00
2026-12-30 14:06:00,100 fail2ban.filter [1]: INFO [sshd] Found 198.51.100.88 - 2026-12-30 14:06:00
2026-12-30 14:07:00,100 fail2ban.filter [1]: INFO [sshd] Found 198.51.100.88 - 2026-12-30 14:07:00
===EVENTS===
''');
      final data = res.data as Fail2BanData;
      expect(data.unbannedAttackers.length, 1);
      expect(data.unbannedAttackers.first.attempts, 3);
      expect(data.unbannedAttackers.first.recentHourAttempts, 3);
    });

    test('SshAccessInspector no genera falso aviso de hosts.deny cuando libwrap=no (RHEL/Ubuntu 24.10+)', () {
      final noLibwrap = SshAccessInspector.parseOutput('''
DENY_EXISTS=1
===DENY===
===ALLOW===
===LIBWRAP===
no
===FIREWALL===
ufw|active|5
===SSHD===
port 22
passwordauthentication no
permitrootlogin prohibit-password
===END===
''');
      expect(noLibwrap.health, ModuleHealth.healthy);
      expect(noLibwrap.alerts, isEmpty);
      expect(noLibwrap.summary, contains('sin libwrap'));

      final withLibwrap = SshAccessInspector.parseOutput('''
DENY_EXISTS=1
===DENY===
===ALLOW===
===LIBWRAP===
yes
===FIREWALL===
ufw|active|5
===SSHD===
port 22
passwordauthentication no
permitrootlogin prohibit-password
===END===
''');
      expect(withLibwrap.health, ModuleHealth.warning);
      expect(withLibwrap.alerts.any((a) => a.key == 'hosts_deny_empty'), isTrue);
    });

    test('API Web: redactSecrets=1 oculta secretos, revocar token cierra WS, 413 >1MiB y 404 en assets faltantes', () async {
      final dir = await Directory.systemTemp.createTemp('cucusys_web_hardening_');
      final webDir = Directory('${dir.path}/web')..createSync();
      File('${webDir.path}/index.html').writeAsStringSync('<html>ok</html>');
      File('${webDir.path}/main.dart.js').writeAsStringSync('console.log(1);');
      addTearDown(() => dir.delete(recursive: true));

      final engine = CucuSysServerEngine(dataDirectory: dir.path);
      await engine.initialize();
      final adminCreated = await engine.createToken(
        name: 'admin-main',
        role: RemoteServerRole.admin,
      );
      final tempCreated = await engine.createToken(
        name: 'admin-temp',
        role: RemoteServerRole.admin,
      );
      await engine.addServer(
        const ServerProfile(
          id: 'srv-sec',
          name: 'SecretSrv',
          host: '198.51.100.10',
          username: 'root',
          authMethod: AuthMethod.password,
          password: 'ultra-secret-password',
        ),
      );

      final api = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
        webDirectory: webDir.path,
      );
      await api.start();
      addTearDown(() async {
        await api.stop();
        await engine.dispose();
      });

      final baseUrl = 'http://127.0.0.1:${api.boundPort}';

      // 1. redactSecrets=1 en /api/v1/state no expone contraseñas aunque sea admin
      final redacted = await _httpJson(
        'GET',
        '$baseUrl/api/v1/state?redactSecrets=1',
        token: adminCreated.$2,
      );
      expect(redacted.status, HttpStatus.ok);
      final srvList = redacted.json['servers'] as List<dynamic>;
      final srv0 = srvList.first as Map<String, dynamic>;
      expect(srv0.containsKey('password'), isFalse);

      // 2. Revocar un token cierra inmediatamente su WebSocket activo
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${api.boundPort}/api/v1/ws?token=${tempCreated.$2}',
      );
      final wsClosed = Completer<int?>();
      ws.listen(
        (_) {},
        onDone: () {
          if (!wsClosed.isCompleted) wsClosed.complete(ws.closeCode);
        },
      );
      expect(api.connectedWebSockets, 1);

      final revRes = await _httpJson(
        'DELETE',
        '$baseUrl/api/v1/tokens/${tempCreated.$1.id}',
        token: adminCreated.$2,
      );
      expect(revRes.status, HttpStatus.ok);
      final closeCode = await wsClosed.future.timeout(const Duration(seconds: 3));
      expect(closeCode, 4001);

      // 3. Cuerpo JSON > 1 MiB devuelve 413 Payload Too Large
      final bigClient = HttpClient();
      try {
        final req = await bigClient.postUrl(Uri.parse('$baseUrl/api/v1/refresh'));
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${adminCreated.$2}');
        req.headers.contentType = ContentType.json;
        req.write('{"pad":"${'A' * (1024 * 1024 + 64)}"}');
        final res = await req.close();
        await res.drain<void>();
        expect(res.statusCode, HttpStatus.requestEntityTooLarge);
      } finally {
        bigClient.close(force: true);
      }

      // 4. Asset .js inexistente devuelve 404 (no index.html 200) y main.dart.js lleva no-cache
      final staticClient = HttpClient();
      try {
        final missingReq = await staticClient.getUrl(Uri.parse('$baseUrl/missing.js'));
        final missingRes = await missingReq.close();
        await missingRes.drain<void>();
        expect(missingRes.statusCode, HttpStatus.notFound);

        final jsReq = await staticClient.getUrl(Uri.parse('$baseUrl/main.dart.js'));
        final jsRes = await jsReq.close();
        await jsRes.drain<void>();
        expect(jsRes.statusCode, HttpStatus.ok);
        expect(jsRes.headers.value('cache-control'), contains('no-cache'));
      } finally {
        staticClient.close(force: true);
      }
    });

    test('ExposedPortsInspector ignora interfaces privadas LAN/VPN/Docker, LetsEncrypt parsea OSSL y HealthCheckService calcula TLS sin truncar', () {
      // ExposedPortsInspector: 10.x, 192.168.x, 172.17.x, 100.64.x no son públicos; 0.0.0.0 sí
      final portsRes = ExposedPortsInspector.parseOutput('''
===PORTS===
tcp LISTEN 0 511 10.8.0.1:6379 0.0.0.0:* users:(("redis-server",pid=1,fd=6))
tcp LISTEN 0 511 192.168.1.20:3306 0.0.0.0:* users:(("mariadbd",pid=2,fd=6))
tcp LISTEN 0 511 172.17.0.1:5432 0.0.0.0:* users:(("postgres",pid=3,fd=6))
tcp LISTEN 0 511 100.64.0.5:2375 0.0.0.0:* users:(("dockerd",pid=4,fd=6))
tcp LISTEN 0 511 0.0.0.0:443 0.0.0.0:* users:(("nginx",pid=5,fd=6))
===END===
''');
      final portsData = portsRes.data as ExposedPortsData;
      expect(portsRes.health, ModuleHealth.healthy);
      expect(portsRes.alerts, isEmpty);
      expect(portsData.publicPorts.map((e) => e.port).toList(), [443]);
      expect(portsData.localPorts.length, 4);

      // LetsEncryptInspector: fallback OpenSSL + etiqueta CADUCADO
      final leRes = LetsEncryptInspector.parseOutput('''
FOUND:1
CERTBOT:0
TIMER:active
===OPENSSL_CERTS===
OSSL|example.com|Jan  1 00:00:00 2026 GMT|-3|0|example.com www.example.com
OSSL|ok.example.com|Mar  1 00:00:00 2027 GMT|60|1|ok.example.com
''');
      expect(leRes.health, ModuleHealth.critical);
      expect(leRes.alerts.length, 1);
      expect(leRes.alerts.first.message, contains('CADUCADO'));

      // HealthCheckService.computeTlsDaysRemaining
      final now = DateTime.utc(2027, 1, 1, 12, 0);
      expect(
        HealthCheckService.computeTlsDaysRemaining(
          now.add(const Duration(hours: 18)),
          now,
        ),
        1,
      );
      expect(
        HealthCheckService.computeTlsDaysRemaining(
          now.subtract(const Duration(hours: 5)),
          now,
        ),
        -1,
      );
    });

    test('NotificationDispatcherService permite bypass del cooldown cuando alerta escala de WARNING a CRITICAL', () async {
      final delivered = <String>[];
      final dispatcher = NotificationDispatcherService(
        sendOverride: (channel, alert) async {
          delivered.add(alert.title);
        },
      );
      const server = ServerProfile(
        id: 'srv-esc',
        name: 'EscSrv',
        host: '198.51.100.20',
        username: 'root',
      );
      const channel = NotificationChannelConfig(
        id: 'ch1',
        name: 'Test',
        type: NotificationChannelType.webhook,
        enabled: true,
        minSeverity: NotificationMinSeverity.warningAndCritical,
        cooldownMinutes: 60,
        webhookUrl: 'https://example.invalid/hook',
      );

      final t0 = DateTime.utc(2027, 1, 1, 10, 0);
      final r1 = await dispatcher.dispatchAlerts(
        channels: const [channel],
        alerts: const [
          SystemAlert(
            key: 'mem:usage',
            server: server,
            title: 'RAM al 90%',
            category: 'Memoria',
            isCritical: false,
          ),
        ],
        nowOverride: t0,
      );
      expect(r1.sentCount, 1);

      // Mismo WARNING 5 min después -> respetado cooldown
      final r2 = await dispatcher.dispatchAlerts(
        channels: const [channel],
        alerts: const [
          SystemAlert(
            key: 'mem:usage',
            server: server,
            title: 'RAM al 91%',
            category: 'Memoria',
            isCritical: false,
          ),
        ],
        nowOverride: t0.add(const Duration(minutes: 5)),
      );
      expect(r2.sentCount, 0);
      expect(r2.skippedByCooldown, 1);

      // Escalado a CRITICAL 6 min después -> bypass de cooldown
      final r3 = await dispatcher.dispatchAlerts(
        channels: const [channel],
        alerts: const [
          SystemAlert(
            key: 'mem:usage',
            server: server,
            title: 'RAM al 96%',
            category: 'Memoria',
            isCritical: true,
          ),
        ],
        nowOverride: t0.add(const Duration(minutes: 6)),
      );
      expect(r3.sentCount, 1);
      expect(delivered.length, 2);
    });
  });
}
