import 'dart:io';

import 'package:cucusys/models/app_settings.dart';
import 'package:cucusys/models/monitoring_models.dart';
import 'package:cucusys/models/server_metrics.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/modules/builtins/letsencrypt_module.dart';
import 'package:cucusys/modules/cucusys_module.dart';
import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/health_check_service.dart';
import 'package:cucusys/services/linux_inspector_service.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/dialogs/discover_websites_dialog.dart';
import 'package:cucusys/ui/screens/server_detail_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Monitorización automática y manual de webs en VPS', () {
    test('descubre webs desde Nginx, Apache, Caddy y Let\'s Encrypt deduplicando www y actualizando a HTTPS', () {
      const sampleOutput = '''
===HOST===
web-vps
===OS===
Ubuntu 24.04
===KERNEL===
6.8.0
===ARCH===
x86_64
===UPTIME===
up 4 days
===LOAD===
0.1 0.1 0.1
===CORES===
2
===CPU===
100 0 0 900 0 0 0
110 0 0 990 0 0 0
===MEM===
MEM 4096 1024
SWAP 0 0
===DISK===
/dev/sda1 40G 10G 30G 25% /
===NET===
eth0 10.0.0.10/24
===NETDEV===
eth0: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0
===FAILED===
0
===UPDATES===
0
===WEB_SITES===
NGINX|0|ejemplo.es www.ejemplo.es _ localhost 127.0.0.1
NGINX|0|autoconfig.ejemplo.es autodiscover.ejemplo.es autoconfig.midominio.org autodiscover.correo.example.com
NGINX|1|api.ejemplo.es mta-sts.ejemplo.es imap.ejemplo.es smtp.ejemplo.es vpn.ejemplo.es
APACHE|0|legacy.midominio.org
LETSENCRYPT|1|ejemplo.es
LETSENCRYPT|1|solo-cert.midominio.org
''';
      final m = LinuxInspectorService.parseMetricsOutput(
        sampleOutput,
        latencyMs: 12,
      );
      final webs = m.discoveredWebsites;
      expect(webs.map((w) => w.domain).toList(), [
        'api.ejemplo.es',
        'ejemplo.es',
        'legacy.midominio.org',
        'solo-cert.midominio.org',
      ]);
      // Nunca debe incluir autoconfig, autodiscover, mta-sts, imap, smtp ni vpn
      expect(
        webs.any((w) =>
            w.domain.startsWith('autoconfig.') ||
            w.domain.startsWith('autodiscover.') ||
            w.domain.startsWith('mta-sts.') ||
            w.domain.startsWith('imap.') ||
            w.domain.startsWith('smtp.') ||
            w.domain.startsWith('vpn.')),
        isFalse,
      );

      // ejemplo.es tenía Nginx HTTP (0) + Let's Encrypt -> debe promoverse a https:// y deduplicar www.ejemplo.es
      final ejemplo = webs.firstWhere((w) => w.domain == 'ejemplo.es');
      expect(ejemplo.hasTls, isTrue);
      expect(ejemplo.url, 'https://ejemplo.es');
      expect(ejemplo.sources, containsAll(['Nginx', "Let's Encrypt"]));

      // legacy.midominio.org solo tenía Apache sin SSL -> http://
      final legacy = webs.firstWhere((w) => w.domain == 'legacy.midominio.org');
      expect(legacy.hasTls, isFalse);
      expect(legacy.url, 'http://legacy.midominio.org');
      expect(legacy.sources, ['Apache']);
    });

    test('HealthCheckService sigue redirecciones 301/302 y detecta si la página final devuelve 502 en vez de 200 OK', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) {
        switch (req.uri.path) {
          case '/redir-ok':
            req.response
              ..statusCode = 301
              ..headers.set(HttpHeaders.locationHeader, '/final-ok')
              ..close();
          case '/final-ok':
            req.response
              ..statusCode = 200
              ..write('<html>OK</html>')
              ..close();
          case '/redir-502':
            req.response
              ..statusCode = 301
              ..headers.set(HttpHeaders.locationHeader, '/final-502')
              ..close();
          case '/final-502':
            req.response
              ..statusCode = 502
              ..write('Bad Gateway')
              ..close();
          case '/loop':
            req.response
              ..statusCode = 302
              ..headers.set(HttpHeaders.locationHeader, '/loop')
              ..close();
          default:
            req.response
              ..statusCode = 404
              ..close();
        }
      });

      final hc = HealthCheckService();
      const srv = ServerProfile(id: 'srv_r', name: 'Web', host: '127.0.0.1');

      // 301 -> 200 OK => MonitorSeverity.ok
      final ok = await hc.runSingle(
        srv,
        HealthCheckRule(
          id: 'hc_1',
          name: 'Redir OK',
          type: HealthCheckType.http,
          target: 'http://127.0.0.1:${server.port}/redir-ok',
          expectedStatusCodes: const [200],
          followRedirects: true,
        ),
      );
      expect(ok.status, MonitorSeverity.ok);
      expect(ok.statusCode, 200);
      expect(ok.redirectCount, 1);

      // 301 -> 502 Bad Gateway => CRITICAL (no se deja engañar por el 301 inicial)
      final bad = await hc.runSingle(
        srv,
        HealthCheckRule(
          id: 'hc_2',
          name: 'Redir a 502',
          type: HealthCheckType.http,
          target: 'http://127.0.0.1:${server.port}/redir-502',
          expectedStatusCodes: const [200],
          followRedirects: true,
        ),
      );
      expect(bad.status, MonitorSeverity.critical);
      expect(bad.statusCode, 502);
      expect(bad.redirectCount, 1);

      // Bucle de redirecciones => CRITICAL
      final loop = await hc.runSingle(
        srv,
        HealthCheckRule(
          id: 'hc_3',
          name: 'Loop',
          type: HealthCheckType.http,
          target: 'http://127.0.0.1:${server.port}/loop',
          expectedStatusCodes: const [200],
          followRedirects: true,
        ),
      );
      expect(loop.status, MonitorSeverity.critical);
      expect(loop.errorMessage, contains('redirecciones'));
    });

    test('CucuSysController alterna modo automático/manual, ignora webs y evita duplicados', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_web_ctrl_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(
        id: 'srv_web',
        name: 'VPS Web',
        host: '10.0.0.50',
        monitoringConfig: MonitoringConfig(
          healthChecks: [
            HealthCheckRule(
              id: 'hc_manual_1',
              name: 'Mi tienda manual',
              type: HealthCheckType.http,
              target: 'https://tienda.es/health',
            ),
          ],
        ),
      );
      await vault.saveVault(
        const VaultData(
          servers: [srv],
          settings: AppSettings(autoRefreshSeconds: 0),
        ),
      );

      final controller = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize(autoRefresh: false);

      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: DateTime(2026, 12, 16, 12, 0),
            latencyMs: 10,
            hostname: 'vps-web',
            osPrettyName: 'Ubuntu 24.04',
            kernel: '6.8.0',
            architecture: 'x86_64',
            uptimeHuman: 'up 1 day',
            load1: 0.1,
            load5: 0.1,
            load15: 0.1,
            cpuCores: 2,
            cpuUsagePercent: 5,
            memTotalMb: 2048,
            memUsedMb: 512,
            swapTotalMb: 0,
            swapUsedMb: 0,
            disks: const [],
            networkInterfaces: const [],
            discoveredWebsites: const [
              DiscoveredWebsite(
                domain: 'tienda.es',
                url: 'https://tienda.es',
                hasTls: true,
                sources: ['Nginx'],
              ),
              DiscoveredWebsite(
                domain: 'blog.es',
                url: 'http://blog.es',
                hasTls: false,
                sources: ['Nginx'],
              ),
            ],
          ),
          moduleResults: {
            'letsencrypt': ModuleInspectionResult(
              moduleId: 'letsencrypt',
              detected: true,
              collectedAt: DateTime(2026, 12, 16, 12, 0),
              health: ModuleHealth.healthy,
              summary: '1 cert',
              data: const LetsEncryptData(
                certbotAvailable: true,
                timerActive: true,
                certificates: [
                  LetsEncryptCert(
                    name: 'blog.es',
                    domains: ['blog.es', 'www.blog.es'],
                    expiryRaw: '2027-02-01',
                    daysRemaining: 45,
                    isValid: true,
                  ),
                ],
              ),
            ),
          },
        ),
      );

      // Por defecto autoDetectWebsites es false para evitar falsos positivos automáticos:
      // solo devuelve el check manual hasta que se active Auto-web o se use "Detectar webs".
      expect(
        controller.effectiveHealthChecksFor(controller.servers.single),
        hasLength(1),
      );

      // Al activar Auto-web: ON en este servidor -> tienda.es no se duplica y blog.es se promueve a https://
      await controller.setAutoDetectWebsites(srv.id, true);
      final effective = controller.effectiveHealthChecksFor(controller.servers.single);
      expect(effective, hasLength(2));
      final autoBlog = effective.firstWhere((h) => h.autoDetected);
      expect(autoBlog.target, 'https://blog.es');
      expect(autoBlog.discoverySources, containsAll(['Nginx', "Let's Encrypt"]));

      // Ocultar blog.es -> solo queda el check manual
      await controller.ignoreAutoWebsite(srv.id, 'blog.es');
      expect(
        controller.effectiveHealthChecksFor(controller.servers.single),
        hasLength(1),
      );

      // Restaurar -> vuelve blog.es
      await controller.restoreIgnoredWebsites(srv.id);
      expect(
        controller.effectiveHealthChecksFor(controller.servers.single),
        hasLength(2),
      );

      // Desactivar autodetección -> solo queda el check manual
      await controller.setAutoDetectWebsites(srv.id, false);
      final manualOnly =
          controller.effectiveHealthChecksFor(controller.servers.single);
      expect(manualOnly, hasLength(1));
      expect(manualOnly.single.id, 'hc_manual_1');
    });

    testWidgets('ServerDetailView muestra Auto-web ON, badge de detección Nginx + Let\'s Encrypt y botón Añadir URL', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_web_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(
        id: 'srv_wui',
        name: 'VPS-Web',
        host: '10.0.0.55',
        monitoringConfig: MonitoringConfig(autoDetectWebsites: true),
      );
      final controller = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(controller.dispose);
      await tester.runAsync(() async {
        await vault.saveVault(
          const VaultData(
            servers: [srv],
            settings: AppSettings(autoRefreshSeconds: 0),
          ),
        );
        await controller.initialize(autoRefresh: false);
      });

      const autoRule = HealthCheckRule(
        id: 'auto_web_miweb.es',
        name: 'miweb.es',
        type: HealthCheckType.http,
        target: 'https://miweb.es',
        autoDetected: true,
        discoverySources: ["Let's Encrypt", 'Nginx'],
      );

      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: DateTime(2026, 12, 16, 12, 0),
            latencyMs: 12,
            hostname: 'vps-web',
            osPrettyName: 'Ubuntu 24.04',
            kernel: '6.8.0',
            architecture: 'x86_64',
            uptimeHuman: 'up 2 days',
            load1: 0.1,
            load5: 0.1,
            load15: 0.1,
            cpuCores: 2,
            cpuUsagePercent: 10,
            memTotalMb: 2048,
            memUsedMb: 512,
            swapTotalMb: 0,
            swapUsedMb: 0,
            disks: const [],
            networkInterfaces: const [],
            discoveredWebsites: const [
              DiscoveredWebsite(
                domain: 'miweb.es',
                url: 'https://miweb.es',
                hasTls: true,
                sources: ["Let's Encrypt", 'Nginx'],
              ),
            ],
          ),
          healthCheckResults: [
            HealthCheckResult(
              rule: autoRule,
              resolvedTarget: 'https://miweb.es',
              checkedAt: DateTime(2026, 12, 16, 12, 0),
              status: MonitorSeverity.ok,
              latencyMs: 65,
              statusCode: 200,
              tlsDaysRemaining: 55,
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ServerDetailView(
              controller: controller,
              server: srv,
              onEditServer: () {},
              onDeleteServer: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Webs del VPS y Healthchecks (1)'), findsOneWidget);
      expect(find.text('Auto-web: ON'), findsOneWidget);
      expect(find.text('Detectar webs (1)'), findsOneWidget);
      expect(find.text('Añadir URL'), findsOneWidget);
      expect(find.text('miweb.es'), findsOneWidget);
      expect(find.text("Auto · Let's Encrypt + Nginx"), findsOneWidget);
      expect(find.textContaining('HTTP 200 · 65 ms · TLS 55d'), findsOneWidget);

      // Pulsar "Detectar webs (1)" abre el asistente DiscoverWebsitesDialog
      await tester.tap(find.text('Detectar webs (1)'));
      await tester.pumpAndSettle();
      expect(find.byType(DiscoverWebsitesDialog), findsOneWidget);
      expect(find.text('Probar todas ahora'), findsOneWidget);
    });
  });
}
