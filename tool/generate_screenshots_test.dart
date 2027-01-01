// ignore_for_file: invalid_use_of_visible_for_testing_member, avoid_print

import 'dart:io';

import 'package:cucusys/core/core_module_registry.dart';
import 'package:cucusys/core/modules/infra_inspectors.dart';
import 'package:cucusys/core/modules/security_network_inspectors.dart';
import 'package:cucusys/core/modules/web_mail_inspectors.dart';
import 'package:cucusys/models/app_mode_models.dart';
import 'package:cucusys/models/app_settings.dart';
import 'package:cucusys/models/monitoring_models.dart';
import 'package:cucusys/models/server_metrics.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/models/systemd_service.dart';
import 'package:cucusys/modules/cucusys_module.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/screens/home_shell.dart';
import 'package:cucusys/ui/screens/mode_selector_screen.dart';
import 'package:cucusys/ui/widgets/noc_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _loadRealFonts() async {
  final home = Platform.environment['HOME'] ?? '/root';
  final matDir = '$home/flutter/bin/cache/artifacts/material_fonts';

  Future<ByteData> loadFile(String path) async {
    final bytes = await File(path).readAsBytes();
    return ByteData.sublistView(bytes);
  }

  final roboto = FontLoader('Roboto')
    ..addFont(loadFile('$matDir/Roboto-Regular.ttf'))
    ..addFont(loadFile('$matDir/Roboto-Medium.ttf'))
    ..addFont(loadFile('$matDir/Roboto-Bold.ttf'))
    ..addFont(loadFile('$matDir/Roboto-Black.ttf'))
    ..addFont(loadFile('$matDir/Roboto-Light.ttf'));
  await roboto.load();

  final icons = FontLoader('MaterialIcons')
    ..addFont(loadFile('$matDir/MaterialIcons-Regular.otf'));
  await icons.load();

  const monoPath = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  const monoBoldPath =
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf';
  if (File(monoPath).existsSync()) {
    final mono = FontLoader('monospace')..addFont(loadFile(monoPath));
    if (File(monoBoldPath).existsSync()) {
      mono.addFont(loadFile(monoBoldPath));
    }
    await mono.load();
  }
}

ThemeData _buildDarkTheme() {
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Roboto',
    scaffoldBackgroundColor: NocPalette.canvas,
    colorScheme: ColorScheme.fromSeed(
      seedColor: NocPalette.blue,
      brightness: Brightness.dark,
      surface: NocPalette.panel,
    ),
    cardTheme: CardThemeData(
      color: NocPalette.panel.withValues(alpha: 0.85),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: NocPalette.border),
      ),
    ),
  );
}

Future<void> _capturePng(
  WidgetTester tester,
  GlobalKey key,
  String goldenRelPath,
) async {
  await tester.pump(const Duration(milliseconds: 200));
  await expectLater(find.byKey(key), matchesGoldenFile(goldenRelPath));
}

void main() {
  testWidgets('Generar capturas oficiales de CucuSys (datos 100% demo)',
      (tester) async {
    HttpOverrides.global = null;
    print('[STEP 1] Loading fonts...');
    await tester.runAsync(_loadRealFonts);
    print('[STEP 2] Fonts loaded!');

    const outDir = 'shots';

    tester.view.physicalSize = const Size(2400, 1500);
    tester.view.devicePixelRatio = 1.6666667; // 1440x900 lógico -> 2400x1500 físico exacto!
    addTearDown(tester.view.resetPhysicalSize);

    final clientDir = Directory.systemTemp.createTempSync('cucusys_shot_');
    addTearDown(() {
      if (clientDir.existsSync()) clientDir.deleteSync(recursive: true);
    });

    final now = DateTime.now();
    final controller = CucuSysController(
      vault: VaultStorageService(customDirectory: clientDir.path),
    );
    addTearDown(controller.dispose);

    const sWeb = ServerProfile(
      id: 'srv_web01',
      name: 'web-01.ejemplo.es',
      host: '198.51.100.10',
      group: 'Producción Web',
      tags: ['nginx', 'ssl', 'docker'],
      monitoringTemplateId: 'tpl_web_mail',
      pinnedServices: ['nginx.service', 'docker.service', 'fail2ban.service'],
    );
    const sMail = ServerProfile(
      id: 'srv_mail01',
      name: 'mail-01.ejemplo.es',
      host: '198.51.100.20',
      group: 'Correo',
      tags: ['postfix', 'dovecot', 'rspamd'],
      monitoringTemplateId: 'tpl_web_mail',
      pinnedServices: ['postfix.service', 'dovecot.service', 'fail2ban.service'],
    );
    const sDb = ServerProfile(
      id: 'srv_db01',
      name: 'db-01.ejemplo.es',
      host: '198.51.100.30',
      group: 'Bases de Datos',
      tags: ['postgresql', 'redis'],
      monitoringTemplateId: 'tpl_database',
      pinnedServices: ['postgresql.service', 'redis-server.service'],
    );
    const sBackup = ServerProfile(
      id: 'srv_bak01',
      name: 'backup-01.ejemplo.es',
      host: '203.0.113.40',
      group: 'Almacenamiento',
      tags: ['zfs', 'raid', 'backups'],
      monitoringTemplateId: 'tpl_storage_backup',
      pinnedServices: ['smbd.service', 'smartd.service'],
    );
    const sVpn = ServerProfile(
      id: 'srv_vpn01',
      name: 'edge-vpn-01.ejemplo.es',
      host: '203.0.113.50',
      group: 'Red / Edge',
      tags: ['wireguard', 'haproxy'],
      monitoringTemplateId: 'tpl_linux_general',
      pinnedServices: ['wg-quick@wg0.service', 'haproxy.service'],
    );

    await tester.runAsync(() async {
      final vault = VaultStorageService(customDirectory: clientDir.path);
      await vault.saveVault(
        VaultData(
          servers: const [sWeb, sMail, sDb, sBackup, sVpn],
          settings: const AppSettings(),
          templates: MonitoringTemplate.builtInPresets(),
          modeConfig: const AppModeConfig(
            configured: true,
            mode: AppOperationMode.local,
            rememberChoice: true,
          ),
        ),
      );
      await controller.initialize(autoRefresh: false);
      print('[STEP 3] Controller initialized!');
    });

    final registry = CoreModuleRegistry();

    final nginxMod = NginxInspector.parseOutput('''
FOUND:1
VERSION:nginx/1.26.2
ACTIVE:active
CFG_RC:0
CFG_MSG:syntax is ok
SITES_DIRS:1
ENABLED:ejemplo.es.conf
ENABLED:app.ejemplo.es.conf
ENABLED:docs.ejemplo.es.conf
AVAILABLE:ejemplo.es.conf
AVAILABLE:app.ejemplo.es.conf
AVAILABLE:docs.ejemplo.es.conf
''');

    final sslMod = ModuleInspectionResult(
      moduleId: 'letsencrypt',
      detected: true,
      collectedAt: now,
      health: ModuleHealth.healthy,
      summary: '2 certificados válidos (mín. 64 días)',
      data: const LetsEncryptData(
        certbotAvailable: true,
        timerActive: true,
        certificates: [
          LetsEncryptCert(
            name: 'ejemplo.es',
            domains: ['ejemplo.es', 'www.ejemplo.es'],
            expiryRaw: '2027-03-03',
            daysRemaining: 64,
            isValid: true,
          ),
          LetsEncryptCert(
            name: 'app.ejemplo.es',
            domains: ['app.ejemplo.es'],
            expiryRaw: '2027-03-17',
            daysRemaining: 78,
            isValid: true,
          ),
        ],
      ),
    );

    final f2bMod = ModuleInspectionResult(
      moduleId: 'fail2ban',
      detected: true,
      collectedAt: now,
      health: ModuleHealth.healthy,
      summary: 'Protegido · 2 jails · 18 IPs baneadas',
      data: const Fail2BanData(
        serviceActive: true,
        jails: [
          Fail2BanJailStatus(
            name: 'sshd',
            currentlyFailed: 0,
            totalFailed: 142,
            currentlyBanned: 12,
            totalBanned: 84,
            bannedIps: ['198.51.100.201', '203.0.113.199'],
          ),
          Fail2BanJailStatus(
            name: 'nginx-http-auth',
            currentlyFailed: 0,
            totalFailed: 34,
            currentlyBanned: 6,
            totalBanned: 19,
            bannedIps: ['198.51.100.212'],
          ),
        ],
        recentAttackLines: [],
        unbannedAttackers: [],
      ),
    );

    final dockerMod = DockerInspector.parseOutput('''
FOUND:1
ACTIVE:active
CTR|a1b2c3d4|cucusys-proxy|nginx:1.26-alpine|Up 18 days|running|0.0.0.0:443->443/tcp
CTR|e5f6g7h8|api-gateway|ghcr.io/ejemplo/api:2.4|Up 18 days|running|127.0.0.1:8080->8080/tcp
CTR|99aabbcc|worker-queue|ghcr.io/ejemplo/worker:2.4|Up 18 days|running|
''');

    final mailMod = MailInspector.parseOutput('''
FOUND:1
SVC:postfix:active
SVC:dovecot:active
SVC:rspamd:active
SVC:opendkim:active
QUEUE:0
VMAIL:14.2G
''');

    final wgMod = registry.decodeResult({
      'moduleId': 'wireguard',
      'detected': true,
      'collectedAt': now.toIso8601String(),
      'health': 'healthy',
      'summary': 'wg0 · 3 peers conectados',
      'data': {
        'interfaces': [
          {
            'name': 'wg0',
            'publicKey': 'xK9pA1b2...mQ4=',
            'listenPort': 51820,
            'peers': [
              {
                'publicKey': 'pQ7zC3d4...rT8=',
                'endpoint': '198.51.100.88:51820',
                'allowedIps': '10.8.0.2/32',
                'latestHandshake': '42 seconds ago',
                'transferRx': '4.2 GiB',
                'transferTx': '1.8 GiB',
                'active': true,
              },
            ],
          },
        ],
      },
    });

    final storageMod = ModuleInspectionResult(
      moduleId: 'storage_health',
      detected: true,
      collectedAt: now,
      health: ModuleHealth.healthy,
      summary: 'ZFS tank ONLINE · SMART OK (34 °C)',
      data: const StorageHealthData(
        mdArrays: [],
        zfsPools: [
          ZfsPoolInfo(
            name: 'tank',
            size: '7.27T',
            alloc: '4.12T',
            free: '3.15T',
            cap: '56%',
            health: 'ONLINE',
          ),
        ],
        smartDisks: [
          SmartDiskHealthInfo(
            device: '/dev/nvme0n1',
            status: 'PASSED · 34 °C',
            passed: true,
          ),
          SmartDiskHealthInfo(
            device: '/dev/nvme1n1',
            status: 'PASSED · 35 °C',
            passed: true,
          ),
        ],
      ),
    );

    final logMod = ModuleInspectionResult(
      moduleId: 'logstalgia',
      detected: true,
      collectedAt: now,
      health: ModuleHealth.healthy,
      summary: '3 logs web listos para streaming',
      data: LogstalgiaData(
        availableLogs: const [
          '/var/log/nginx/access.log',
          '/var/log/nginx/ejemplo.es.access.log',
        ],
      ),
    );

    final webMetrics = ServerMetrics(
      collectedAt: now,
      latencyMs: 14,
      hostname: 'web-01',
      osPrettyName: 'Ubuntu 24.04.2 LTS',
      kernel: '6.8.0-51-generic',
      architecture: 'x86_64',
      uptimeHuman: 'up 42d 6h 18m',
      uptimeSeconds: 42 * 86400 + 6 * 3600,
      load1: 0.42,
      load5: 0.38,
      load15: 0.35,
      cpuCores: 8,
      cpuUsagePercent: 21.4,
      memTotalMb: 16384,
      memUsedMb: 6820,
      swapTotalMb: 4096,
      swapUsedMb: 120,
      failedServicesCount: 0,
      updatesAvailable: 0,
      unattendedUpgradesStatus: UnattendedUpgradesStatus.active,
      lastSystemUpdateAt: now.subtract(const Duration(days: 1)),
      disks: const [
        DiskUsage(
          filesystem: '/dev/vda1',
          mountPoint: '/',
          size: '160G',
          used: '62G',
          available: '98G',
          usedPercent: 39,
          sizeBytes: 171798691840,
          usedBytes: 66571993088,
          inodesUsedPercent: 12,
        ),
        DiskUsage(
          filesystem: '/dev/vdb1',
          mountPoint: '/var/www',
          size: '250G',
          used: '118G',
          available: '132G',
          usedPercent: 47,
          sizeBytes: 268435456000,
          usedBytes: 126701535232,
          inodesUsedPercent: 18,
        ),
      ],
      networkInterfaces: const [
        NetworkInterfaceInfo(
          name: 'eth0',
          ipAddress: '198.51.100.10/24',
          rxBytes: 124500000000,
          txBytes: 389100000000,
        ),
      ],
    );

    final webRuntime = ServerRuntimeState(
      isOnline: true,
      metrics: webMetrics,
      services: const [
        SystemdService(
          unit: 'nginx.service',
          loadState: 'loaded',
          activeState: 'active',
          subState: 'running',
          description: 'A high performance web server and reverse proxy',
        ),
        SystemdService(
          unit: 'docker.service',
          loadState: 'loaded',
          activeState: 'active',
          subState: 'running',
          description: 'Docker Application Container Engine',
        ),
        SystemdService(
          unit: 'fail2ban.service',
          loadState: 'loaded',
          activeState: 'active',
          subState: 'running',
          description: 'Fail2Ban Service',
        ),
      ],
      moduleResults: {
        'nginx': nginxMod,
        'letsencrypt': sslMod,
        'fail2ban': f2bMod,
        'docker': dockerMod,
        'logstalgia': logMod,
      },
      healthCheckResults: [
        HealthCheckResult(
          rule: const HealthCheckRule(
            id: 'hc_1',
            name: 'Web principal',
            type: HealthCheckType.http,
            target: 'https://ejemplo.es',
          ),
          resolvedTarget: 'https://ejemplo.es',
          checkedAt: now,
          status: MonitorSeverity.ok,
          latencyMs: 38,
          statusCode: 200,
          tlsDaysRemaining: 64,
        ),
        HealthCheckResult(
          rule: const HealthCheckRule(
            id: 'hc_2',
            name: 'API Producción',
            type: HealthCheckType.http,
            target: 'https://app.ejemplo.es/health',
          ),
          resolvedTarget: 'https://app.ejemplo.es/health',
          checkedAt: now,
          status: MonitorSeverity.ok,
          latencyMs: 24,
          statusCode: 200,
          tlsDaysRemaining: 78,
        ),
      ],
    );

    controller.setRuntimeForTesting(sWeb.id, webRuntime);

    controller.setRuntimeForTesting(
      sMail.id,
      ServerRuntimeState(
        isOnline: true,
        metrics: ServerMetrics(
          collectedAt: now,
          latencyMs: 18,
          hostname: 'mail-01',
          osPrettyName: 'Debian GNU/Linux 13',
          kernel: '6.12.9-amd64',
          architecture: 'x86_64',
          uptimeHuman: 'up 68d 14h 05m',
          uptimeSeconds: 68 * 86400,
          load1: 0.31,
          load5: 0.28,
          load15: 0.25,
          cpuCores: 4,
          cpuUsagePercent: 16.2,
          memTotalMb: 8192,
          memUsedMb: 3890,
          swapTotalMb: 2048,
          swapUsedMb: 64,
          failedServicesCount: 0,
          updatesAvailable: 0,
          unattendedUpgradesStatus: UnattendedUpgradesStatus.active,
          disks: const [
            DiskUsage(
              filesystem: '/dev/vda1',
              mountPoint: '/',
              size: '120G',
              used: '48G',
              available: '72G',
              usedPercent: 40,
            ),
          ],
          networkInterfaces: const [
            NetworkInterfaceInfo(name: 'eth0', ipAddress: '198.51.100.20/24'),
          ],
        ),
        moduleResults: {'mail': mailMod, 'fail2ban': f2bMod, 'letsencrypt': sslMod},
      ),
    );

    controller.setRuntimeForTesting(
      sDb.id,
      ServerRuntimeState(
        isOnline: true,
        metrics: ServerMetrics(
          collectedAt: now,
          latencyMs: 11,
          hostname: 'db-01',
          osPrettyName: 'Ubuntu 24.04.2 LTS',
          kernel: '6.8.0-51-generic',
          architecture: 'x86_64',
          uptimeHuman: 'up 91d 2h 40m',
          uptimeSeconds: 91 * 86400,
          load1: 0.74,
          load5: 0.68,
          load15: 0.61,
          cpuCores: 8,
          cpuUsagePercent: 34.5,
          memTotalMb: 32768,
          memUsedMb: 19200,
          swapTotalMb: 4096,
          swapUsedMb: 0,
          failedServicesCount: 0,
          updatesAvailable: 0,
          disks: const [
            DiskUsage(
              filesystem: '/dev/nvme0n1p1',
              mountPoint: '/var/lib/postgresql',
              size: '500G',
              used: '245G',
              available: '255G',
              usedPercent: 49,
            ),
          ],
          networkInterfaces: const [
            NetworkInterfaceInfo(name: 'eth0', ipAddress: '198.51.100.30/24'),
          ],
        ),
        moduleResults: {'docker': dockerMod},
      ),
    );

    controller.setRuntimeForTesting(
      sBackup.id,
      ServerRuntimeState(
        isOnline: true,
        metrics: ServerMetrics(
          collectedAt: now,
          latencyMs: 22,
          hostname: 'backup-01',
          osPrettyName: 'Debian GNU/Linux 13',
          kernel: '6.12.9-amd64',
          architecture: 'x86_64',
          uptimeHuman: 'up 112d 8h 11m',
          uptimeSeconds: 112 * 86400,
          load1: 0.22,
          load5: 0.19,
          load15: 0.21,
          cpuCores: 4,
          cpuUsagePercent: 12.8,
          memTotalMb: 16384,
          memUsedMb: 8120,
          swapTotalMb: 4096,
          swapUsedMb: 0,
          failedServicesCount: 0,
          updatesAvailable: 0,
          disks: const [
            DiskUsage(
              filesystem: 'tank/backups',
              mountPoint: '/mnt/backups',
              size: '7.2T',
              used: '6.2T',
              available: '1.0T',
              usedPercent: 86,
            ),
          ],
          networkInterfaces: const [
            NetworkInterfaceInfo(name: 'eth0', ipAddress: '203.0.113.40/24'),
          ],
        ),
        moduleResults: {'storage_health': storageMod},
      ),
    );

    controller.setRuntimeForTesting(
      sVpn.id,
      ServerRuntimeState(
        isOnline: true,
        metrics: ServerMetrics(
          collectedAt: now,
          latencyMs: 9,
          hostname: 'edge-vpn-01',
          osPrettyName: 'Ubuntu 24.04.2 LTS',
          kernel: '6.8.0-51-generic',
          architecture: 'x86_64',
          uptimeHuman: 'up 54d 19h 02m',
          uptimeSeconds: 54 * 86400,
          load1: 0.15,
          load5: 0.14,
          load15: 0.12,
          cpuCores: 2,
          cpuUsagePercent: 8.5,
          memTotalMb: 4096,
          memUsedMb: 980,
          swapTotalMb: 1024,
          swapUsedMb: 0,
          failedServicesCount: 0,
          updatesAvailable: 0,
          disks: const [
            DiskUsage(
              filesystem: '/dev/vda1',
              mountPoint: '/',
              size: '40G',
              used: '11G',
              available: '29G',
              usedPercent: 28,
            ),
          ],
          networkInterfaces: const [
            NetworkInterfaceInfo(name: 'eth0', ipAddress: '203.0.113.50/24'),
          ],
        ),
        moduleResults: {'wireguard': wgMod, 'fail2ban': f2bMod},
      ),
    );

    final boundaryKey = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        darkTheme: _buildDarkTheme(),
        home: RepaintBoundary(
          key: boundaryKey,
          child: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => HomeShell(controller: controller),
          ),
        ),
      ),
    );
    // Permitir que se decodifique assets/icons/cucusys.png antes de la 1ª captura
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    // 1. Topología
    controller.setWorkspaceView(WorkspaceView.topology);
    await _capturePng(tester, boundaryKey, '$outDir/topologia.png');

    // 2. Panel de servidores
    controller.setWorkspaceView(WorkspaceView.dashboard);
    await _capturePng(tester, boundaryKey, '$outDir/panel.png');

    // 3. Módulos globales
    controller.setWorkspaceView(WorkspaceView.modules);
    await _capturePng(tester, boundaryKey, '$outDir/modulos.png');

    // 4. Detalle de servidor (web-01.ejemplo.es)
    controller.selectServer(sWeb.id);
    await _capturePng(tester, boundaryKey, '$outDir/servidor.png');

    // 5. Selector de Modo (Local / Monitor / Servidor)
    final modeKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        darkTheme: _buildDarkTheme(),
        home: RepaintBoundary(
          key: modeKey,
          child: ModeSelectorScreen(controller: controller),
        ),
      ),
    );
    await _capturePng(tester, modeKey, '$outDir/modos.png');
    debugPrint('Captured modos.png');

    // 6. Ajustes integrados (pestaña Modo y Conexión con perfil de cucusys-server)
    await tester.runAsync(() async {
      await controller.saveRemoteServerProfile(
        const RemoteServerProfile(
          id: 'prof_demo',
          name: 'NOC Producción 24/7',
          serverUrl: 'https://cucusys.ejemplo.es',
          token: 'cucusys_adm_demo_token',
          roleHint: RemoteServerRole.admin,
        ),
      );
    });

    final settingsKey = GlobalKey();
    controller.setWorkspaceView(WorkspaceView.settings);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        darkTheme: _buildDarkTheme(),
        home: RepaintBoundary(
          key: settingsKey,
          child: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => HomeShell(controller: controller),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Modo y Conexión'));
    await tester.pump(const Duration(milliseconds: 250));
    await _capturePng(tester, settingsKey, '$outDir/ajustes.png');
  });
}
