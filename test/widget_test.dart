import 'dart:convert';
import 'dart:io';

import 'package:cucusys/main.dart';
import 'package:cucusys/models/alert_models.dart';
import 'package:cucusys/models/app_settings.dart';
import 'package:cucusys/models/server_metrics.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/modules/builtins/apache_module.dart';
import 'package:cucusys/modules/builtins/fail2ban_module.dart';
import 'package:cucusys/modules/builtins/mail_module.dart';
import 'package:cucusys/modules/builtins/letsencrypt_module.dart';
import 'package:cucusys/modules/builtins/linux_apps_module.dart';
import 'package:cucusys/modules/builtins/logstalgia_module.dart';
import 'package:cucusys/modules/builtins/nginx_module.dart';
import 'package:cucusys/modules/builtins/relays_module.dart';
import 'package:cucusys/modules/builtins/wireguard_module.dart';
import 'package:cucusys/modules/cucusys_module.dart';
import 'package:cucusys/modules/module_registry.dart';
import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/linux_inspector_service.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/dialogs/about_cucusys_dialog.dart';
import 'package:cucusys/ui/dialogs/help_center_dialog.dart';
import 'package:cucusys/ui/dialogs/server_editor_dialog.dart';
import 'package:cucusys/ui/screens/server_detail_view.dart';
import 'package:cucusys/ui/screens/settings_view.dart';
import 'package:cucusys/ui/screens/topology_view.dart';
import 'package:cucusys/ui/widgets/noc_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VaultStorageService', () {
    late Directory tempDir;
    late VaultStorageService vault;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cucusys_vault_test_');
      vault = VaultStorageService(customDirectory: tempDir.path);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('cifra y descifra bóveda con contraseña maestra y rechaza contraseña errónea', () async {
      const server = ServerProfile(
        id: 'srv_1',
        name: 'Servidor Web',
        host: '10.0.0.10',
        username: 'admin',
        authMethod: AuthMethod.password,
        password: 'super-secret-password',
        defaultRemotePath: '/var/www',
        pinnedServices: ['nginx'],
        enabledModules: ['nginx', 'letsencrypt'],
      );

      await vault.saveVault(
        const VaultData(
          servers: [server],
          settings: AppSettings(darkMode: true, autoRefreshSeconds: 15),
        ),
        masterPassword: 'MiPasswordMaestra123',
      );

      expect(await vault.requiresMasterPassword(), isTrue);

      final rawFile = await vault.vaultFile.readAsString();
      expect(rawFile.contains('super-secret-password'), isFalse);
      expect(rawFile.contains('10.0.0.10'), isFalse);

      expect(
        () => vault.loadVault(masterPassword: 'incorrecta'),
        throwsA(isA<VaultUnlockException>()),
      );

      final loaded = await vault.loadVault(masterPassword: 'MiPasswordMaestra123');
      expect(loaded.servers, hasLength(1));
      expect(loaded.servers.first.password, 'super-secret-password');
      expect(loaded.servers.first.enabledModules, ['nginx', 'letsencrypt']);
      expect(loaded.settings.autoRefreshSeconds, 15);
    });

    test('exporta perfiles JSON omitiendo secretos y los reimporta', () {
      const server = ServerProfile(
        id: 'srv_2',
        name: 'Correo',
        host: '10.0.0.20',
        authMethod: AuthMethod.password,
        password: 'no-debe-exportarse',
        passphrase: 'tampoco-passphrase',
        defaultRemotePath: '/var/vmail',
      );

      final exported = vault.exportProfilesJson([server]);
      expect(exported.contains('no-debe-exportarse'), isFalse);
      expect(exported.contains('tampoco-passphrase'), isFalse);

      final decoded = jsonDecode(exported) as Map<String, dynamic>;
      expect(decoded['app'], 'CucuSys');

      final imported = vault.parseImportedProfilesJson(exported);
      expect(imported, hasLength(1));
      expect(imported.first.host, '10.0.0.20');
      expect(imported.first.password, isNull);
    });
  });

  group('Módulos acoplables CucuSys', () {
    test('ModuleRegistry resuelve autodetección y módulos filtrados por servidor', () {
      final registry = ModuleRegistry();
      expect(registry.allModules.length, greaterThanOrEqualTo(7));
      expect(registry.byId('letsencrypt'), isNotNull);
      expect(registry.byId('mail'), isNotNull);
      // Compatibilidad hacia atrás con bóvedas guardadas con el ID anterior
      expect(registry.byId('iredmail')?.id, 'mail');

      const autoServer = ServerProfile(id: '1', name: 'Auto', host: '1.1.1.1');
      expect(registry.modulesForServer(autoServer).length, registry.allModules.length);

      const customServer = ServerProfile(
        id: '2',
        name: 'Web',
        host: '1.1.1.2',
        enabledModules: ['nginx', 'letsencrypt'],
      );
      expect(
        registry.modulesForServer(customServer).map((m) => m.id).toList(),
        ['nginx', 'letsencrypt'],
      );
    });

    test("LetsEncryptModule parsea certificados y genera alerta cuando quedan pocos días", () {
      const sample = '''
FOUND:1
CERTBOT:1
TIMER:active
===CERTS===
Found the following certs:
  Certificate Name: ejemplo.es
    Domains: ejemplo.es www.ejemplo.es
    Expiry Date: 2026-12-20 10:00:00+00:00 (VALID: 12 days)
  Certificate Name: critico.com
    Domains: critico.com
    Expiry Date: 2026-12-12 08:00:00+00:00 (VALID: 4 days)
''';
      final res = LetsEncryptModule.parseOutput(sample);
      expect(res.detected, isTrue);
      expect(res.health, ModuleHealth.critical);
      expect(res.alerts, hasLength(2));
      final data = res.data as LetsEncryptData;
      expect(data.timerActive, isTrue);
      expect(data.certificates, hasLength(2));
      expect(data.certificates.first.daysRemaining, 12);
    });

    test('NginxModule, ApacheModule, MailModule y WireGuardModule parsean correctamente', () {
      final nginx = NginxModule.parseOutput('''
FOUND:1
VERSION:nginx version: nginx/1.26.0
ACTIVE:active
CFG_RC:0
CFG_MSG:syntax is ok
SITES_DIRS:1
ENABLED:site1.conf
AVAILABLE:site1.conf
AVAILABLE:site2.conf
''');
      expect(nginx.detected, isTrue);
      expect(nginx.health, ModuleHealth.healthy);

      final apache = ApacheModule.parseOutput('''
FOUND:apache2
VERSION:Server version: Apache/2.4.58
ACTIVE:active
CFG_RC:0
CFG_MSG:Syntax OK
A2TOOLS:1
ENABLED:site1.conf
AVAILABLE:site1.conf
''');
      expect(apache.detected, isTrue);
      expect(apache.health, ModuleHealth.healthy);

      final mail = MailModule.parseOutput('''
FOUND:Postfix / Mail
SVC:postfix:active
SVC:dovecot:active
QUEUE:4
VMAIL:12G
''');
      expect(mail.detected, isTrue);
      expect(mail.health, ModuleHealth.healthy);

      final wg = WireGuardModule.parseOutput('''
FOUND:1
IFACES:wg0
DUMP:wg0\tPRIV\tPUB\t51820\toff
DUMP:wg0\tPEERPUB1234567890\t(none)\t1.2.3.4:51820\t10.8.0.2/32\t1700000000\t1024\t2048\t25
''');
      expect(wg.detected, isTrue);
      expect(wg.health, ModuleHealth.healthy);

      final f2b = Fail2BanModule.parseOutput('''
FOUND:1
ACTIVE:active
===JAIL:sshd===
Status for the jail: sshd
|- Filter
|  |- Currently failed: 3
|  |- Total failed: 42
|- Actions
   |- Currently banned: 2
   |- Total banned: 40
   `- Banned IP list: 198.51.100.10 203.0.113.5
===FOUND_HISTORY===
2026-12-08 18:40:01,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.10
2026-12-08 04:00:01,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.55
2026-12-08 04:01:01,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.55
2026-12-08 04:02:01,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.55
2026-12-08 18:40:02,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.99
2026-12-08 18:40:03,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.99
2026-12-08 18:40:04,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.99
2026-12-08 18:40:05,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.99
2026-12-08 18:40:06,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.99
===EVENTS===
2026-12-08 18:40:01,123 fail2ban.actions [1234]: NOTICE [sshd] Ban 198.51.100.10
''', nowOverride: DateTime(2026, 12, 8, 18, 50));
      expect(f2b.detected, isTrue);
      final f2bData = f2b.data as Fail2BanData;
      expect(f2bData.serviceActive, isTrue);
      expect(f2bData.totalCurrentlyBanned, 2);
      // 198.51.100.55 hizo 3 intentos hace >14h -> NO debe generar alerta
      // 198.51.100.99 hizo 5 intentos en los últimos 10 min -> SÍ debe alertar (warning, no critical)
      expect(f2b.health, ModuleHealth.warning);
      expect(f2b.alerts, hasLength(1));
      expect(f2b.alerts.first.key, 'unbanned:sshd:198.51.100.99');

      final apps = LinuxAppsModule.parseOutput('''
APP|Emby Server|Multimedia|emby-server|active
APP|aMule Daemon|Descargas|amuled|active
''');
      expect(apps.detected, isTrue);
      expect(apps.health, ModuleHealth.healthy);
      expect(apps.summary, '2/2 activas');

      final genericRelays = RelaysModule.parseOutput('''
RELAY|Coturn (TURN/STUN)|TURN/STUN Relay|coturn|active
RELAY|ntfy Push Server|Push Relay|ntfy|active
RELAY|mi-relay-custom|Relay/Proxy personalizado|mi-relay-custom|inactive
''');
      expect(genericRelays.detected, isTrue);
      expect(genericRelays.health, ModuleHealth.warning);
      expect(genericRelays.summary, '2/3 activos');
      expect(genericRelays.alerts.first.key, 'unit:mi-relay-custom');

      final logEv = LogTrafficEvent.tryParse(
        '203.0.113.42 - - [08/Dec/2026:20:10:01 +0100] "GET /api/v1/status?ok=1 HTTP/2.0" 200 4096 "-" "curl/8.5"',
      );
      expect(logEv, isNotNull);
      expect(logEv!.sourceIp, '203.0.113.42');
      expect(logEv.statusCode, 200);
      expect(logEv.targetPath, '/api/v1');

      final mailEv = LogTrafficEvent.tryParse(
        '2026-12-08T18:55:41+01:00 mail dovecot: imap-login: Disconnected (auth failed): rip=198.51.100.42, TLS',
      );
      expect(mailEv, isNotNull);
      expect(mailEv!.sourceIp, '198.51.100.42');
      expect(mailEv.statusCode, 401);
    });

    test('Fail2Ban con muchas IPs ya bloqueadas y sin atacantes libres está sano', () {
      final f2b = Fail2BanModule.parseOutput('''
FOUND:1
ACTIVE:active
===JAIL:sshd===
Status for the jail: sshd
|- Filter
|  |- Currently failed: 0
|  |- Total failed: 200
|- Actions
   |- Currently banned: 40
   |- Total banned: 40
   `- Banned IP list: 198.51.100.10
===FOUND_HISTORY===
2026-12-08 18:40:01,123 fail2ban.filter [1234]: INFO [sshd] Found 198.51.100.10
2026-12-08 10:00:01,123 fail2ban.filter [1234]: INFO [sshd] Found 203.0.113.88
2026-12-08 10:01:01,123 fail2ban.filter [1234]: INFO [sshd] Found 203.0.113.88
2026-12-08 10:02:01,123 fail2ban.filter [1234]: INFO [sshd] Found 203.0.113.88
2026-12-08 10:02:05,123 fail2ban.actions [1234]: NOTICE [sshd] Ban 203.0.113.88
2026-12-08 11:02:05,123 fail2ban.actions [1234]: NOTICE [sshd] Unban 203.0.113.88
===EVENTS===
2026-12-08 18:40:01,123 fail2ban.actions [1234]: NOTICE [sshd] Ban 198.51.100.10
''', nowOverride: DateTime(2026, 12, 8, 19, 0));
      expect(f2b.health, ModuleHealth.healthy);
      expect(f2b.alerts, isEmpty);
    });

    test('reconoce y pospone alertas persistiendo reglas en la bóveda', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_mute_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      final controller = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      const srv = ServerProfile(id: 'srv_emby', name: 'Emby', host: '10.0.0.51');
      final ufwAlert = SystemAlert(
        key: 'module:linux_apps:service:ufw',
        server: srv,
        title: 'UFW Firewall (inactive)',
        category: 'Apps',
        isCritical: false,
      );
      final diskAlert = SystemAlert(
        key: 'disk:/mnt/media',
        server: srv,
        title: 'Disco /mnt/media al 88%',
        category: 'Disco',
        isCritical: false,
      );

      await controller.acknowledgeAlert(ufwAlert, note: 'Desactivado a propósito');
      await controller.acknowledgeAlert(
        diskAlert,
        snoozeDuration: const Duration(days: 15),
        note: 'Disco externo',
      );

      expect(controller.isAlertMuted('srv_emby', ufwAlert.key), isTrue);
      expect(controller.isAlertMuted('srv_emby', diskAlert.key), isTrue);
      expect(controller.mutedAlerts, hasLength(2));

      // Al recargar desde la bóveda deben mantenerse
      final reloaded = await vault.loadVault();
      expect(reloaded.mutedAlerts, hasLength(2));

      await controller.unmuteAlertRule(controller.mutedAlerts.first.id);
      expect(controller.mutedAlerts, hasLength(1));
    });

    test('LinuxInspectorService parsea métricas correctamente', () {
      const sample = '''
===HOST===
web-prod-01
===OS===
Ubuntu 24.04.1 LTS
===KERNEL===
6.8.0-45-generic
===ARCH===
x86_64
===UPTIME===
up 12 days, 4 hours, 10 minutes
===LOAD===
0.42 0.31 0.25 1/240 12345
===CORES===
4
===CPU===
1000 0 200 8800 0 0 0
1040 0 210 8950 0 0 0
===MEM===
MEM 8192 2048
SWAP 2048 256
===DISK===
/dev/sda1 80G 32G 44G 42% /
/dev/sdb1 500G 460G 40G 92% /var/vmail
===NET===
eth0 10.0.0.10/24
===NETDEV===
eth0: 1048576 100 0 0 0 0 0 0 524288 80 0 0 0 0 0 0
===FAILED===
1
===UPDATES===
7
''';
      final metrics = LinuxInspectorService.parseMetricsOutput(
        sample,
        latencyMs: 38,
      );
      expect(metrics.hostname, 'web-prod-01');
      expect(metrics.cpuUsagePercent, closeTo(25.0, 0.1));
      expect(metrics.hasCriticalAlert, isTrue);
    });
  });

  testWidgets('renderiza la consola NOC de CucuSys con Topología, Salud y Timeline', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('cucusys_ui_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final controller = CucuSysController(
      vault: VaultStorageService(customDirectory: tempDir.path),
      desktop: DesktopIntegrationService(
        customAutostartDir: tempDir.path,
        enablePlatformChannel: false,
      ),
    );
    addTearDown(controller.dispose);

    await tester.runAsync(() => controller.initialize());
    await tester.runAsync(() => controller.activateLocalMode(rememberChoice: true));
    await tester.pumpWidget(CucuSysApp(controller: controller));
    await tester.pump();

    expect(find.text('CUCUSYS'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('Topología'), findsOneWidget);
    expect(find.text('Panel'), findsOneWidget);
    expect(find.text('Módulos'), findsAtLeastNWidgets(1));
    expect(find.text('TIMELINE'), findsOneWidget);
    expect(find.text('Bienvenido a CucuSys'), findsOneWidget);
  });

  testWidgets('ServerEditorDialog renderiza sin errores en modo editar', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('cucusys_edit_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final controller = CucuSysController(
      vault: VaultStorageService(customDirectory: tempDir.path),
      desktop: DesktopIntegrationService(
        customAutostartDir: tempDir.path,
        enablePlatformChannel: false,
      ),
    );
    addTearDown(controller.dispose);
    await tester.runAsync(() => controller.initialize());

    const existing = ServerProfile(
      id: 'srv_edit',
      name: 'MailServer',
      host: '198.51.100.25',
      username: 'root',
      defaultRemotePath: '/var/vmail',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: ServerEditorDialog(
            controller: controller,
            existing: existing,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Editar servidor'), findsOneWidget);
    expect(find.text('Guardar cambios'), findsOneWidget);
    expect(find.text('Probar SSH'), findsOneWidget);
    expect(find.text('MailServer'), findsOneWidget);
  });

  testWidgets('AboutCucuSysDialog muestra módulos y licencias de terceros', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('cucusys_about_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final controller = CucuSysController(
      vault: VaultStorageService(customDirectory: tempDir.path),
      desktop: DesktopIntegrationService(
        customAutostartDir: tempDir.path,
        enablePlatformChannel: false,
      ),
    );
    addTearDown(controller.dispose);
    await tester.runAsync(() => controller.initialize());

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: AboutCucuSysDialog(controller: controller)),
      ),
    );
    await tester.pump();

    expect(find.text('Acerca de CucuSys'), findsOneWidget);
    expect(find.text('Terceros y Licencias'), findsOneWidget);
    expect(find.text('Ver licencias completas'), findsOneWidget);

    await tester.tap(find.text('Terceros y Licencias'));
    await tester.pumpAndSettle();
    expect(find.textContaining('dartssh2'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Logstalgia'), findsAtLeastNWidgets(1));
  });

  test('DesktopIntegrationService crea y elimina el archivo autostart con el modo elegido', () async {
    final tempDir = await Directory.systemTemp.createTemp('cucusys_autostart_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final desktop = DesktopIntegrationService(
      customAutostartDir: tempDir.path,
      enablePlatformChannel: false,
    );

    await desktop.syncAutostart(enabled: true, startupWindowMode: 'minimized');
    expect(await desktop.autostartFile.exists(), isTrue);
    final contentMin = await desktop.autostartFile.readAsString();
    expect(contentMin.contains('--minimized'), isTrue);

    await desktop.syncAutostart(enabled: true, startupWindowMode: 'maximized');
    final contentMax = await desktop.autostartFile.readAsString();
    expect(contentMax.contains('--maximized'), isTrue);

    await desktop.syncAutostart(enabled: false, startupWindowMode: 'normal');
    expect(await desktop.autostartFile.exists(), isFalse);
  });

  testWidgets('HelpCenterDialog permite buscar temas y lista módulos registrados', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('cucusys_help_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final controller = CucuSysController(
      vault: VaultStorageService(customDirectory: tempDir.path),
      desktop: DesktopIntegrationService(
        customAutostartDir: tempDir.path,
        enablePlatformChannel: false,
      ),
    );
    addTearDown(controller.dispose);
    await tester.runAsync(() => controller.initialize());

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: HelpCenterDialog(controller: controller)),
      ),
    );
    await tester.pump();

    expect(find.text('Centro de Ayuda de CucuSys'), findsOneWidget);
    expect(find.text('Primeros pasos: añadir servidores'), findsAtLeastNWidgets(1));

    // Buscar un módulo específico
    await tester.enterText(find.byType(TextField), 'fail2ban');
    await tester.pump();
    expect(find.textContaining('Fail2Ban'), findsAtLeastNWidgets(1));
  });

  group('Actualizaciones, unattended-upgrades y colores de topología', () {
    test('LinuxInspectorService parsea unattended-upgrades y última actualización', () {
      final collected = DateTime(2026, 12, 8, 22, 0);
      final fortyFiveDaysAgo =
          collected.subtract(const Duration(days: 45)).millisecondsSinceEpoch ~/
              1000;
      final sample = '''
===HOST===
srv-updates
===OS===
Debian GNU/Linux 13 (trixie)
===KERNEL===
6.12.121
===ARCH===
x86_64
===UPTIME===
up 10 days
===UPTIME_SEC===
33004800
===LOAD===
0.10 0.10 0.10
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
eth0 10.0.0.5/24
===NETDEV===
eth0: 100 1 0 0 0 0 0 0 200 1 0 0 0 0 0 0
===FAILED===
0
===UPDATES===
14
===UNATTENDED===
ACTIVE
===LAST_UPDATE===
$fortyFiveDaysAgo
===REBOOT===
REQUIRED:1
PENDING_KERNEL:6.12.125
''';
      final m = LinuxInspectorService.parseMetricsOutput(
        sample,
        latencyMs: 25,
        collectedAt: collected,
      );
      expect(m.updatesAvailable, 14);
      expect(m.unattendedUpgradesStatus, UnattendedUpgradesStatus.active);
      expect(m.daysSinceLastUpdate, 45);
      expect(m.uptimeDays, 382);
      expect(m.rebootRequired, isTrue);
      expect(m.hasNewerKernel, isTrue);
      expect(m.pendingKernel, '6.12.125');
      expect(m.needsReboot, isTrue);
    });

    test('AppSettings serializa umbrales de actualizaciones y usa valores por defecto', () {
      final defaults = AppSettings.fromJson(const {});
      expect(defaults.updatesWarningThreshold, 10);
      expect(defaults.updatesMaxDaysWithoutUpdate, 30);
      expect(defaults.rebootWarningUptimeDays, 30);

      final custom = defaults.copyWith(
        updatesWarningThreshold: 25,
        updatesMaxDaysWithoutUpdate: 60,
        rebootWarningUptimeDays: 45,
      );
      final reloaded = AppSettings.fromJson(custom.toJson());
      expect(reloaded.updatesWarningThreshold, 25);
      expect(reloaded.updatesMaxDaysWithoutUpdate, 60);
      expect(reloaded.rebootWarningUptimeDays, 45);
    });

    test('CucuSysController alerta por actualizaciones pendientes o antigüedad configurable', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_upd_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(id: 'srv_u1', name: 'Web01', host: '10.0.0.30');
      await vault.saveVault(
        const VaultData(servers: [srv], settings: AppSettings()),
      );

      final controller = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      final now = DateTime(2026, 12, 8, 22, 0);
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: now,
            latencyMs: 20,
            hostname: 'web01',
            osPrettyName: 'Ubuntu 24.04',
            kernel: '6.8.0',
            architecture: 'x86_64',
            uptimeHuman: 'up 5 days',
            load1: 0.1,
            load5: 0.1,
            load15: 0.1,
            cpuCores: 2,
            cpuUsagePercent: 10,
            memTotalMb: 4096,
            memUsedMb: 1024,
            swapTotalMb: 0,
            swapUsedMb: 0,
            disks: const [],
            networkInterfaces: const [],
            updatesAvailable: 15,
            unattendedUpgradesStatus: UnattendedUpgradesStatus.notInstalled,
            lastSystemUpdateAt: now.subtract(const Duration(days: 40)),
          ),
        ),
      );

      final alerts = controller.activeAlertsForServer(srv);
      expect(alerts.map((a) => a.key), containsAll(['updates:pending', 'updates:stale']));
      expect(alerts.every((a) => !a.isCritical), isTrue);
      expect(controller.serverUpdatesHealth(srv.id), ModuleHealth.warning);

      // Subir umbrales elimina los avisos inmediatamente
      await controller.updateSettings(
        controller.settings.copyWith(
          updatesWarningThreshold: 20,
          updatesMaxDaysWithoutUpdate: 60,
        ),
      );
      expect(controller.activeAlertsForServer(srv), isEmpty);
      expect(controller.serverUpdatesHealth(srv.id), ModuleHealth.healthy);

      // Kernel nuevo pendiente + 382 días sin reiniciar genera alerta updates:reboot
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: now,
            latencyMs: 20,
            hostname: 'vpn01',
            osPrettyName: 'Ubuntu 24.04',
            kernel: '6.8.0-87-generic',
            architecture: 'x86_64',
            uptimeHuman: 'up 382 days',
            uptimeSeconds: 382 * 86400,
            load1: 0.1,
            load5: 0.1,
            load15: 0.1,
            cpuCores: 2,
            cpuUsagePercent: 10,
            memTotalMb: 4096,
            memUsedMb: 1024,
            swapTotalMb: 0,
            swapUsedMb: 0,
            disks: const [],
            networkInterfaces: const [],
            updatesAvailable: 0,
            unattendedUpgradesStatus: UnattendedUpgradesStatus.active,
            lastSystemUpdateAt: now,
            rebootRequired: true,
            pendingKernel: '6.8.0-155-generic',
          ),
        ),
      );
      final rebootAlerts = controller.activeAlertsForServer(srv);
      expect(rebootAlerts.map((a) => a.key), ['updates:reboot']);
      expect(rebootAlerts.first.isCritical, isFalse);
      expect(rebootAlerts.first.title, contains('6.8.0-155-generic'));
      expect(rebootAlerts.first.title, contains('382d'));
      expect(controller.serverUpdatesHealth(srv.id), ModuleHealth.warning);

      // Si lleva pocos días encendido (< umbral), no genera alerta todavía
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: now,
            latencyMs: 20,
            hostname: 'vpn01',
            osPrettyName: 'Ubuntu 24.04',
            kernel: '6.8.0-87-generic',
            architecture: 'x86_64',
            uptimeHuman: 'up 5 days',
            uptimeSeconds: 5 * 86400,
            load1: 0.1,
            load5: 0.1,
            load15: 0.1,
            cpuCores: 2,
            cpuUsagePercent: 10,
            memTotalMb: 4096,
            memUsedMb: 1024,
            swapTotalMb: 0,
            swapUsedMb: 0,
            disks: const [],
            networkInterfaces: const [],
            updatesAvailable: 0,
            unattendedUpgradesStatus: UnattendedUpgradesStatus.active,
            lastSystemUpdateAt: now,
            rebootRequired: true,
            pendingKernel: '6.8.0-155-generic',
          ),
        ),
      );
      expect(controller.activeAlertsForServer(srv), isEmpty);
      expect(controller.serverUpdatesHealth(srv.id), ModuleHealth.healthy);
    });

    test('ningún módulo usa amarillo, naranja ni rojo como color por defecto', () {
      final registry = ModuleRegistry();
      for (final mod in registry.allModules) {
        final hsv = HSVColor.fromColor(mod.accentColor);
        final isWarmAlertHue =
            (hsv.hue >= 0 && hsv.hue <= 68) || hsv.hue >= 335;
        expect(
          isWarmAlertHue,
          isFalse,
          reason:
              'El módulo ${mod.id} usa un color por defecto cálido/alerta (${mod.accentColor}, hue=${hsv.hue.toStringAsFixed(1)})',
        );
      }
    });

    testWidgets('TopologyView muestra icono de actualizaciones en verde o amarillo según umbral', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_topo_upd_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(id: 'srv_t1', name: 'Node01', host: '10.0.0.40');
      await tester.runAsync(
        () => vault.saveVault(
          const VaultData(servers: [srv], settings: AppSettings()),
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
      await tester.runAsync(() => controller.initialize());

      final now = DateTime(2026, 12, 8, 22, 0);
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: now,
            latencyMs: 18,
            hostname: 'node01',
            osPrettyName: 'Debian 13',
            kernel: '6.12.121',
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
            updatesAvailable: 16,
            unattendedUpgradesStatus: UnattendedUpgradesStatus.active,
            lastSystemUpdateAt: now,
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: TopologyView(
              controller: controller,
              onAddServer: () {},
              onOpenSettings: () {},
              onOpenAlerts: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('16 upd'), findsOneWidget);
      final icons = tester
          .widgetList<Icon>(find.byIcon(Icons.system_update_alt))
          .toList();
      // Uno en la leyenda (verde) y otro en el satélite del servidor (ámbar por > 10)
      expect(icons.any((i) => i.color == NocPalette.amber), isTrue);
      expect(icons.any((i) => i.color == NocPalette.green), isTrue);

      // Comprobar también que SettingsView muestra los umbrales configurables en la pestaña Alertas y Updates
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: SettingsView(controller: controller)),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Alertas y Updates'));
      await tester.pumpAndSettle();
      expect(find.text('Alertas de actualizaciones del sistema'), findsOneWidget);
      expect(find.text('Aviso si pendientes >'), findsOneWidget);
      expect(find.text('Aviso si días sin actualizar ≥'), findsOneWidget);
      expect(
        find.text('Aviso reinicio / kernel nuevo si uptime ≥ (días)'),
        findsOneWidget,
      );
    });

    test('parsea UPDATES_DETAIL y genera explicación coherente cuando unattended-upgrades solo aplica seguridad', () {
      const sample = '''
===HOST===
app
===OS===
Ubuntu 24.04.4 LTS
===KERNEL===
6.8.0-149-generic
===ARCH===
x86_64
===UPTIME===
up 20 days
===UPTIME_SEC===
1728000
===LOAD===
0.20 0.20 0.20
===CORES===
4
===CPU===
100 0 0 900 0 0 0
110 0 0 990 0 0 0
===MEM===
MEM 8192 2048
SWAP 0 0
===DISK===
/dev/vda1 464G 266G 199G 58% /
===NET===
eth0 203.0.113.51/24
===NETDEV===
eth0: 100 1 0 0 0 0 0 0 200 1 0 0 0 0 0 0
===FAILED===
0
===UPDATES===
88
===UNATTENDED===
ACTIVE
===LAST_UPDATE===
1796760000
===REBOOT===
REQUIRED:1
PENDING_KERNEL:6.8.0-155-generic
===UPDATES_DETAIL===
UA_ORIGINS:Ubuntu:noble|Ubuntu:noble-security
SUITE:noble-updates=67
SUITE:noble-security=13
SUITE:noble-updates,noble-security=8
NOTABLE:containerd,dbus,libc6,runc,systemd
SAMPLE:apparmor,cloud-init,containerd,dbus
''';
      final m = LinuxInspectorService.parseMetricsOutput(sample, latencyMs: 19);
      expect(m.updatesBySuite['noble-updates'], 67);
      expect(m.notableUpdatePackages, containsAll(['containerd', 'libc6', 'runc']));
      expect(m.unattendedIncludesUpdates, isFalse);
      expect(m.hasUpdateExplanation, isTrue);

      final summary = m.buildUpdateSummarySentence('app (203.0.113.51)');
      expect(summary, contains('88 paquete(s)'));
      expect(summary, contains('noble-updates'));
      expect(summary, contains('solo aplica parches de seguridad'));
      expect(summary, contains('containerd'));
      expect(summary, contains('6.8.0-155-generic'));

      final reasons = m.buildUpdateReasons();
      expect(reasons.any((r) => r.contains('*-security')), isTrue);
      expect(reasons.any((r) => r.contains('6.8.0-155-generic')), isTrue);
    });

    testWidgets('ServerDetailView muestra botón discreto Ver explicación y abre el diálogo', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_exp_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(id: 'srv_exp', name: 'App', host: '203.0.113.51');
      await tester.runAsync(
        () => vault.saveVault(
          const VaultData(servers: [srv], settings: AppSettings()),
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
      await tester.runAsync(() => controller.initialize());

      final now = DateTime(2026, 12, 8, 23, 0);
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: now,
            latencyMs: 18,
            hostname: 'app',
            osPrettyName: 'Ubuntu 24.04.4 LTS',
            kernel: '6.8.0-149-generic',
            architecture: 'x86_64',
            uptimeHuman: 'up 20 days',
            uptimeSeconds: 20 * 86400,
            load1: 0.2,
            load5: 0.2,
            load15: 0.2,
            cpuCores: 4,
            cpuUsagePercent: 12,
            memTotalMb: 8192,
            memUsedMb: 2048,
            swapTotalMb: 0,
            swapUsedMb: 0,
            disks: const [],
            networkInterfaces: const [],
            updatesAvailable: 88,
            unattendedUpgradesStatus: UnattendedUpgradesStatus.active,
            lastSystemUpdateAt: now,
            rebootRequired: true,
            pendingKernel: '6.8.0-155-generic',
            updatesBySuite: const {'noble-updates': 67, 'noble-security': 21},
            notableUpdatePackages: const ['libc6', 'dbus', 'containerd', 'runc'],
            unattendedOrigins: const ['Ubuntu:noble', 'Ubuntu:noble-security'],
          ),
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

      expect(find.text('Ver explicación'), findsOneWidget);
      await tester.tap(find.text('Ver explicación'));
      await tester.pumpAndSettle();

      expect(find.text('Estado de actualizaciones · App'), findsOneWidget);
      expect(find.text('Por qué ocurre esto'), findsOneWidget);
      expect(find.text('Desglose por repositorio'), findsOneWidget);
      expect(find.text('noble-updates: 67'), findsOneWidget);
      expect(find.text('containerd'), findsOneWidget);
    });
  });
}
