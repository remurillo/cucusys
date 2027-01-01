import 'dart:convert';
import 'dart:io';

import 'package:cucusys/models/alert_models.dart';
import 'package:cucusys/models/app_settings.dart';
import 'package:cucusys/models/monitoring_models.dart';
import 'package:cucusys/models/notification_models.dart';
import 'package:cucusys/models/server_metrics.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/modules/builtins/storage_health_module.dart';
import 'package:cucusys/modules/cucusys_module.dart';
import 'package:cucusys/modules/module_registry.dart';
import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/health_check_service.dart';
import 'package:cucusys/services/linux_inspector_service.dart';
import 'package:cucusys/services/notification_dispatcher_service.dart';
import 'package:cucusys/services/ssh_executor.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/dialogs/apply_updates_dialog.dart';
import 'package:cucusys/ui/dialogs/help_center_dialog.dart';
import 'package:cucusys/ui/dialogs/host_key_mismatch_dialog.dart';
import 'package:cucusys/ui/dialogs/notification_channels_dialog.dart';
import 'package:cucusys/ui/screens/server_detail_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ServerMetrics _metrics({
  DateTime? collectedAt,
  double cpuUsagePercent = 12,
  List<DiskUsage> disks = const [],
}) {
  return ServerMetrics(
    collectedAt: collectedAt ?? DateTime(2026, 12, 16, 12, 0),
    latencyMs: 15,
    hostname: 'srv-f2',
    osPrettyName: 'Ubuntu 24.04 LTS',
    kernel: '6.8.0-45-generic',
    architecture: 'x86_64',
    uptimeHuman: 'up 5 days',
    load1: 0.1,
    load5: 0.1,
    load15: 0.1,
    cpuCores: 4,
    cpuUsagePercent: cpuUsagePercent,
    memTotalMb: 8192,
    memUsedMb: 2048,
    swapTotalMb: 2048,
    swapUsedMb: 0,
    disks: disks,
    networkInterfaces: const [],
  );
}

void main() {
  group('6. Inodos (df -i) y estado de montaje de FS (ro / desmontado)', () {
    test('LinuxInspectorService parsea DISK_INODES y MOUNTS (ro / rw)', () {
      const output = '''
===HOST===
mail01
===OS===
Ubuntu 24.04
===KERNEL===
6.8.0
===ARCH===
x86_64
===UPTIME===
up 2 days
===LOAD===
0.2 0.2 0.2
===CORES===
2
===CPU===
100 0 0 900 0 0 0
110 0 0 990 0 0 0
===MEM===
MEM 4096 1024
SWAP 0 0
===DISK===
/dev/sda1 100G 40G 60G 40% /
/dev/sdb1 200G 80G 120G 40% /var/vmail
/dev/sdc1 500G 200G 300G 40% /mnt/data
===DISK_INODES===
/dev/sda1 6553600 150000 6403600 3% /
/dev/sdb1 1000000 960000 40000 96% /var/vmail
/dev/sdc1 0 0 0 - /mnt/data
===MOUNTS===
/dev/sda1 / ext4 rw,relatime 0 0
/dev/sdb1 /var/vmail ext4 rw,noatime 0 0
/dev/sdc1 /mnt/data ext4 ro,errors=remount-ro 0 0
===NET===
eth0 10.0.0.10/24
===NETDEV===
eth0: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0
===FAILED===
0
===UPDATES===
0
''';
      final m = LinuxInspectorService.parseMetricsOutput(output, latencyMs: 12);
      final root = m.disks.firstWhere((d) => d.mountPoint == '/');
      final vmail = m.disks.firstWhere((d) => d.mountPoint == '/var/vmail');
      final data = m.disks.firstWhere((d) => d.mountPoint == '/mnt/data');

      expect(root.inodesUsedPercent, 3.0);
      expect(root.isReadOnly, isFalse);

      expect(vmail.inodesTotal, 1000000);
      expect(vmail.inodesUsed, 960000);
      expect(vmail.inodesUsedPercent, 96.0);
      expect(vmail.isReadOnly, isFalse);

      expect(data.inodesUsedPercent, isNull);
      expect(data.isReadOnly, isTrue);

      const srv = ServerProfile(
        id: 'srv_inodes',
        name: 'Mail01',
        host: '10.0.0.10',
        monitoringConfig: MonitoringConfig(
          filesystemRules: [
            FilesystemRule(
              mountPoint: '/var/vmail',
              inodeWarningPercent: 80,
              inodeCriticalPercent: 95,
            ),
            FilesystemRule(
              mountPoint: '/mnt/usb_backup',
              expectedMounted: true,
            ),
          ],
        ),
      );

      final policy = MonitoringPolicyResolver.resolve(
        settings: const AppSettings(),
        server: srv,
      );
      final eval = policy.evaluateFilesystems(m.disks);

      final vmailEval =
          eval.disks.firstWhere((d) => d.disk.mountPoint == '/var/vmail');
      expect(vmailEval.inodeStatus, MonitorSeverity.critical);
      expect(vmailEval.generatesInodeAlert, isTrue);

      final dataEval =
          eval.disks.firstWhere((d) => d.disk.mountPoint == '/mnt/data');
      expect(dataEval.readOnlyAlert, isTrue);

      expect(eval.missingMounts, hasLength(1));
      expect(eval.missingMounts.first.mountPoint, '/mnt/usb_backup');
    });
  });

  group('7. Anti-flapping (ciclos consecutivos) y Ventanas de mantenimiento', () {
    test('MaintenanceWindow evalúa franjas normales y cruces de medianoche', () {
      // Viernes (5) de 23:00 a 03:00 (cruza a sábado madrugada)
      const overnight = MaintenanceWindow(
        id: 'mw_1',
        name: 'Backup nocturno rsync',
        weekdays: [DateTime.friday],
        startHour: 23,
        startMinute: 0,
        endHour: 3,
        endMinute: 0,
      );

      // 2026-12-18 es viernes
      expect(overnight.isActiveAt(DateTime(2026, 12, 18, 22, 59)), isFalse);
      expect(overnight.isActiveAt(DateTime(2026, 12, 18, 23, 30)), isTrue);
      // 2026-12-19 es sábado madrugada -> sigue activa
      expect(overnight.isActiveAt(DateTime(2026, 12, 19, 1, 30)), isTrue);
      expect(overnight.isActiveAt(DateTime(2026, 12, 19, 3, 0)), isFalse);
      // Domingo madrugada -> inactiva
      expect(overnight.isActiveAt(DateTime(2026, 12, 20, 1, 30)), isFalse);
    });

    test('CucuSysController aplica anti-flapping (N ciclos) y silencia durante mantenimiento', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_flap_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      DateTime fakeNow = DateTime(2026, 12, 16, 14, 0); // Miércoles 14:00
      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(
        id: 'srv_flap',
        name: 'App01',
        host: '10.0.0.40',
        monitoringConfig: MonitoringConfig(
          antiFlappingCycles: 3,
          cpu: CpuThresholdConfig(
            warningPercent: 80,
            criticalPercent: 90,
            evaluationMode: CpuEvaluationMode.realtime,
          ),
          maintenanceWindows: [
            MaintenanceWindow(
              id: 'mw_night',
              name: 'Mantenimiento 02:00-04:00',
              startHour: 2,
              startMinute: 0,
              endHour: 4,
              endMinute: 0,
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
        clock: () => fakeNow,
      );
      addTearDown(controller.dispose);
      await controller.initialize(autoRefresh: false);

      // Ciclo 1: CPU al 95% -> retenido por anti-flapping (1/3)
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(isOnline: true, metrics: _metrics(cpuUsagePercent: 95)),
      );
      controller.recordFlappingCycleForTesting(srv.id);
      expect(controller.activeAlertsForServer(srv), isEmpty);
      expect(controller.pendingFlappingAlertsForServer(srv), hasLength(1));
      expect(controller.pendingFlappingAlertsForServer(srv).first.hits, 1);

      // Ciclo 2: baja la CPU a 20% -> se resetea el contador (no era fallo sostenido)
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(isOnline: true, metrics: _metrics(cpuUsagePercent: 20)),
      );
      controller.recordFlappingCycleForTesting(srv.id);
      expect(controller.pendingFlappingAlertsForServer(srv), isEmpty);

      // Ahora 3 ciclos consecutivos al 95% -> escala en el ciclo 3
      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(isOnline: true, metrics: _metrics(cpuUsagePercent: 95)),
      );
      controller.recordFlappingCycleForTesting(srv.id);
      expect(controller.activeAlertsForServer(srv), isEmpty);
      controller.recordFlappingCycleForTesting(srv.id);
      expect(controller.activeAlertsForServer(srv), isEmpty);
      controller.recordFlappingCycleForTesting(srv.id);
      expect(controller.activeAlertsForServer(srv), hasLength(1));
      expect(controller.activeAlertsForServer(srv).first.key, 'cpu:usage');

      // Al entrar en la ventana de mantenimiento (02:30), las alertas quedan silenciadas
      fakeNow = DateTime(2026, 12, 17, 2, 30);
      expect(controller.activeMaintenanceWindowFor(srv), isNotNull);
      expect(controller.activeAlertsForServer(srv), isEmpty);

      // Al finalizar la ventana (04:05), se reactivan automáticamente
      fakeNow = DateTime(2026, 12, 17, 4, 5);
      expect(controller.activeMaintenanceWindowFor(srv), isNull);
      expect(controller.activeAlertsForServer(srv), hasLength(1));
    });
  });

  group('8. Healthchecks HTTP/HTTPS y TCP', () {
    test('verifica códigos HTTP 200 vs 502, caducidad TLS y puertos TCP abiertos/cerrados', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) {
        if (req.uri.path == '/ok') {
          req.response
            ..statusCode = 200
            ..write('OK')
            ..close();
        } else {
          req.response
            ..statusCode = 502
            ..write('Bad Gateway')
            ..close();
        }
      });

      final service = HealthCheckService();
      const srv = ServerProfile(id: 'srv_hc', name: 'Web01', host: '127.0.0.1');

      final okRes = await service.runSingle(
        srv,
        HealthCheckRule(
          id: 'hc_ok',
          name: 'Health OK',
          type: HealthCheckType.http,
          target: 'http://127.0.0.1:${server.port}/ok',
        ),
      );
      expect(okRes.status, MonitorSeverity.ok);
      expect(okRes.statusCode, 200);

      final failRes = await service.runSingle(
        srv,
        HealthCheckRule(
          id: 'hc_502',
          name: 'Health 502',
          type: HealthCheckType.http,
          target: 'http://127.0.0.1:${server.port}/fail',
        ),
      );
      expect(failRes.status, MonitorSeverity.critical);
      expect(failRes.statusCode, 502);

      // TCP abierto
      final tcpOpen = await service.runSingle(
        srv,
        HealthCheckRule(
          id: 'hc_tcp_open',
          name: 'TCP local',
          type: HealthCheckType.tcp,
          target: '${server.port}',
        ),
      );
      expect(tcpOpen.status, MonitorSeverity.ok);

      // TCP cerrado (usar un puerto efímero que cerramos inmediatamente)
      final tmpSock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = tmpSock.port;
      await tmpSock.close();
      final tcpClosed = await service.runSingle(
        srv,
        HealthCheckRule(
          id: 'hc_tcp_closed',
          name: 'TCP cerrado',
          type: HealthCheckType.tcp,
          target: '$closedPort',
          timeoutSeconds: 2,
        ),
      );
      expect(tcpClosed.status, MonitorSeverity.critical);

      // Evaluación de caducidad TLS
      const tlsRule = HealthCheckRule(
        id: 'hc_tls',
        name: 'HTTPS',
        type: HealthCheckType.http,
        target: 'https://ejemplo.es',
        tlsWarningDays: 20,
        tlsCriticalDays: 7,
      );
      expect(
        HealthCheckService.evaluateHttpOutcome(
          rule: tlsRule,
          statusCode: 200,
          tlsDaysRemaining: 45,
        ),
        MonitorSeverity.ok,
      );
      expect(
        HealthCheckService.evaluateHttpOutcome(
          rule: tlsRule,
          statusCode: 200,
          tlsDaysRemaining: 14,
        ),
        MonitorSeverity.warning,
      );
      expect(
        HealthCheckService.evaluateHttpOutcome(
          rule: tlsRule,
          statusCode: 200,
          tlsDaysRemaining: 5,
        ),
        MonitorSeverity.critical,
      );
    });
  });

  group('9. Canales de notificación externos (Telegram, ntfy, Webhook, SMTP)', () {
    test('filtra por severidad, aplica cooldown y persiste cifrado en la bóveda', () async {
      final delivered = <(String channelId, String alertKey)>[];
      final dispatcher = NotificationDispatcherService(
        sendOverride: (ch, alert) async {
          delivered.add((ch.id, alert.key));
        },
      );

      const tgCritOnly = NotificationChannelConfig(
        id: 'ch_tg',
        name: 'Telegram',
        type: NotificationChannelType.telegram,
        minSeverity: NotificationMinSeverity.criticalOnly,
        cooldownMinutes: 15,
        telegramBotToken: 'secret-bot-token',
        telegramChatId: '12345',
      );
      const ntfyAll = NotificationChannelConfig(
        id: 'ch_ntfy',
        name: 'ntfy',
        type: NotificationChannelType.ntfy,
        minSeverity: NotificationMinSeverity.warningAndCritical,
        cooldownMinutes: 15,
        ntfyTopic: 'cucusys-ops',
      );

      const srv = ServerProfile(id: 'srv_n', name: 'Prod', host: '10.0.0.2');
      const warnAlert = SystemAlert(
        key: 'disk:/var',
        server: srv,
        title: 'Disco /var al 85%',
        category: 'Disco',
        isCritical: false,
      );
      const critAlert = SystemAlert(
        key: 'offline',
        server: srv,
        title: 'Sin conexión SSH',
        category: 'Conectividad',
        isCritical: true,
      );

      final t0 = DateTime(2026, 12, 16, 10, 0);
      final r1 = await dispatcher.dispatchAlerts(
        channels: const [tgCritOnly, ntfyAll],
        alerts: const [warnAlert, critAlert],
        nowOverride: t0,
      );
      expect(r1.sentCount, 3); // tg: crit; ntfy: warn + crit
      expect(r1.skippedBySeverity, 1); // tg skips warn
      expect(delivered, hasLength(3));

      // 5 minutos después (dentro de cooldown 15m) -> 0 envíos
      final r2 = await dispatcher.dispatchAlerts(
        channels: const [tgCritOnly, ntfyAll],
        alerts: const [warnAlert, critAlert],
        nowOverride: t0.add(const Duration(minutes: 5)),
      );
      expect(r2.sentCount, 0);
      expect(r2.skippedByCooldown, 3);

      // 20 minutos después (fuera de cooldown) -> vuelve a enviar
      final r3 = await dispatcher.dispatchAlerts(
        channels: const [tgCritOnly, ntfyAll],
        alerts: const [critAlert],
        nowOverride: t0.add(const Duration(minutes: 20)),
      );
      expect(r3.sentCount, 2);

      // Exportación sin secretos omite token
      expect(
        tgCritOnly.toJson(includeSecrets: false).containsKey('telegramBotToken'),
        isFalse,
      );

      // Bóveda persiste canales cifrados
      final tempDir = await Directory.systemTemp.createTemp('cucusys_notif_v_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final vault = VaultStorageService(customDirectory: tempDir.path);
      await vault.saveVault(
        const VaultData(
          servers: [],
          settings: AppSettings(),
          notificationChannels: [tgCritOnly, ntfyAll],
        ),
      );
      final rawVault = await vault.vaultFile.readAsString();
      expect(rawVault.contains('secret-bot-token'), isFalse);
      final reloaded = await vault.loadVault();
      expect(reloaded.notificationChannels, hasLength(2));
      expect(
        reloaded.notificationChannels.first.telegramBotToken,
        'secret-bot-token',
      );
    });

    test('envía avisos [OK / RECUPERADO] solo por canales que notificaron y limpia cooldown', () async {
      final alertsSent = <(String, String)>[];
      final recoveriesSent = <(String, String)>[];
      final dispatcher = NotificationDispatcherService(
        sendOverride: (ch, alert) async => alertsSent.add((ch.id, alert.key)),
        sendRecoveryOverride: (ch, alert) async =>
            recoveriesSent.add((ch.id, alert.key)),
      );

      const chWithRec = NotificationChannelConfig(
        id: 'ch_rec',
        name: 'Telegram',
        type: NotificationChannelType.telegram,
        minSeverity: NotificationMinSeverity.criticalOnly,
        cooldownMinutes: 30,
        notifyOnRecovery: true,
      );
      const chNoRec = NotificationChannelConfig(
        id: 'ch_norec',
        name: 'Webhook sin rec',
        type: NotificationChannelType.webhook,
        minSeverity: NotificationMinSeverity.warningAndCritical,
        cooldownMinutes: 30,
        notifyOnRecovery: false,
      );

      const srv = ServerProfile(id: 'srv_r', name: 'Web', host: '10.0.0.9');
      const crit = SystemAlert(
        key: 'offline',
        server: srv,
        title: 'Sin conexión SSH',
        category: 'Conectividad',
        isCritical: true,
      );
      const warn = SystemAlert(
        key: 'disk:/var',
        server: srv,
        title: 'Disco /var al 85%',
        category: 'Disco',
        isCritical: false,
      );

      final t0 = DateTime(2026, 12, 29, 10, 0);
      await dispatcher.dispatchAlerts(
        channels: const [chWithRec, chNoRec],
        alerts: const [crit, warn],
        nowOverride: t0,
      );
      // chWithRec solo notificó crit; chNoRec notificó crit + warn
      expect(alertsSent, hasLength(3));

      // Se resuelven ambas: solo chWithRec debe enviar recuperación y solo de crit
      final recReport = await dispatcher.dispatchRecoveries(
        channels: const [chWithRec, chNoRec],
        resolvedAlerts: const [crit, warn],
      );
      expect(recReport.recoveredCount, 1);
      expect(recoveriesSent, [('ch_rec', 'offline')]);

      // Si vuelve a caer 2 minutos después (antes del cooldown de 30m), notifica de inmediato
      final rAgain = await dispatcher.dispatchAlerts(
        channels: const [chWithRec, chNoRec],
        alerts: const [crit],
        nowOverride: t0.add(const Duration(minutes: 2)),
      );
      expect(rAgain.sentCount, 2);

      // Formato de mensaje y webhook de recuperación
      expect(
        NotificationDispatcherService.formatRecoveryMessage(crit),
        contains('[OK / RECUPERADO]'),
      );
      final payload = NotificationDispatcherService.buildWebhookPayload(
        crit,
        isRecovery: true,
      );
      expect(payload['event'], 'resolved');
      expect(payload['severity'], 'OK');
      expect(payload['previousSeverity'], 'CRITICAL');
    });
  });

  group('10. Salud de almacenamiento físico / RAID / ZFS / SMART', () {
    test('StorageHealthModule detecta mdadm degradado, ZFS DEGRADED y SMART FAILED', () {
      const sample = '''
===MDSTAT===
Personalities : [raid1]
md0 : active raid1 sda1[0] sdb1[1](F)
      104857600 blocks super 1.2 [2/1] [U_]
===ZFS===
tank 4T 2.1T 1.9T 52% DEGRADED
rpool 200G 40G 160G 20% ONLINE
===SMART===
SMART|/dev/sda|SMART overall-health self-assessment test result: PASSED
SMART|/dev/sdb|SMART overall-health self-assessment test result: FAILED!
''';
      final res = StorageHealthModule.parseOutput(sample);
      expect(res.detected, isTrue);
      expect(res.health, ModuleHealth.critical);
      expect(res.alerts.map((a) => a.key), containsAll([
        'raid:md0',
        'zfs:tank',
        'smart:/dev/sdb',
      ]));
      final data = res.data as StorageHealthData;
      expect(data.mdArrays.single.degraded, isTrue);
      expect(data.zfsPools, hasLength(2));
      expect(data.smartDisks, hasLength(2));

      // Sin RAID/ZFS/SMART -> notDetected
      final empty = StorageHealthModule.parseOutput('''
===MDSTAT===
Personalities :
unused devices: <none>
===ZFS===
===SMART===
''');
      expect(empty.detected, isFalse);

      // Registrado en ModuleRegistry
      expect(ModuleRegistry().byId('storage_health'), isNotNull);
    });
  });

  group('11. Verificación de huellas SSH (TOFU)', () {
    test('calcula huella SHA256, aplica TOFU y bloquea cambios inesperados', () async {
      final keyA = base64Encode(utf8.encode('fake-ed25519-host-key-A'));
      final keyB = base64Encode(utf8.encode('fake-ed25519-host-key-B'));
      final keyscanA = '10.0.0.5 ssh-ed25519 $keyA\n';
      final keyscanB = '10.0.0.5 ssh-ed25519 $keyB\n';

      final parsedA = await SshExecutor.parseKeyscanFingerprints(keyscanA);
      final parsedB = await SshExecutor.parseKeyscanFingerprints(keyscanB);
      expect(parsedA, hasLength(1));
      expect(parsedA.first.$2, startsWith('SHA256:'));
      expect(parsedA.first.$2, isNot(parsedB.first.$2));

      // 1. Primera conexión (TOFU): acepta y devuelve la huella a guardar
      const freshSrv = ServerProfile(id: 'srv_tofu', name: 'SSH01', host: '10.0.0.5');
      final first = SshExecutor.evaluateTofu(server: freshSrv, scannedKeys: parsedA);
      expect(first.matched, isTrue);
      expect(first.observedFingerprint, parsedA.first.$2);

      // 2. Conexión posterior con misma huella -> OK
      final pinnedSrv = freshSrv.copyWith(
        sshHostKeyFingerprint: parsedA.first.$2,
        sshHostKeyType: 'ssh-ed25519',
      );
      final same = SshExecutor.evaluateTofu(server: pinnedSrv, scannedKeys: parsedA);
      expect(same.matched, isTrue);
      expect(same.mismatch, isNull);

      // 3. Cambio inesperado de huella -> mismatch CRITICAL
      final changed = SshExecutor.evaluateTofu(server: pinnedSrv, scannedKeys: parsedB);
      expect(changed.matched, isFalse);
      expect(changed.mismatch, isNotNull);
      expect(changed.mismatch!.expectedFingerprint, parsedA.first.$2);
      expect(changed.mismatch!.actualFingerprint, parsedB.first.$2);

      // 4. Confirmación explícita en CucuSysController actualiza la bóveda y limpia alerta
      final tempDir = await Directory.systemTemp.createTemp('cucusys_tofu_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final vault = VaultStorageService(customDirectory: tempDir.path);
      await vault.saveVault(
        VaultData(
          servers: [pinnedSrv],
          settings: const AppSettings(autoRefreshSeconds: 0),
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
        pinnedSrv.id,
        ServerRuntimeState(
          isOnline: false,
          hostKeyMismatch: changed.mismatch,
        ),
      );
      expect(
        controller.activeAlertsForServer(pinnedSrv).map((a) => a.key),
        contains('ssh:host_key_changed'),
      );

      await controller.acceptNewHostKey(pinnedSrv.id);
      final updated = controller.servers.single;
      expect(updated.sshHostKeyFingerprint, parsedB.first.$2);
      expect(controller.runtimeFor(pinnedSrv.id).hostKeyMismatch, isNull);
    });
  });

  group('Widgets Fase 2 (Notificaciones, TOFU, Healthchecks, Inodos, Ayuda)', () {
    testWidgets('renderiza NotificationChannelsDialog, HostKeyMismatchDialog, ServerDetailView y Ayuda', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_f2_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(
        id: 'srv_f2_ui',
        name: 'WebMail01',
        host: '10.0.0.77',
        monitoringConfig: MonitoringConfig(
          filesystemRules: [
            FilesystemRule(mountPoint: '/mnt/usb', expectedMounted: true),
          ],
          healthChecks: [
            HealthCheckRule(
              id: 'hc_web',
              name: 'HTTPS Web',
              type: HealthCheckType.http,
              target: 'https://ejemplo.es',
            ),
          ],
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

      await tester.runAsync(() async {
        await vault.saveVault(
          const VaultData(
            servers: [srv],
            settings: AppSettings(autoRefreshSeconds: 0),
            notificationChannels: [
              NotificationChannelConfig(
                id: 'ch_1',
                name: 'Telegram NOC',
                type: NotificationChannelType.telegram,
                telegramChatId: '999',
                telegramBotToken: 'tok',
              ),
            ],
          ),
        );
        await controller.initialize(autoRefresh: false);
      });

      const mismatch = HostKeyMismatchException(
        serverId: 'srv_f2_ui',
        host: '10.0.0.77',
        port: 22,
        expectedFingerprint: 'SHA256:AAAA1111',
        actualFingerprint: 'SHA256:BBBB2222',
        keyType: 'ssh-ed25519',
      );

      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          hostKeyMismatch: mismatch,
          metrics: _metrics(
            disks: const [
              DiskUsage(
                filesystem: '/dev/sda1',
                size: '100G',
                used: '50G',
                available: '50G',
                usedPercent: 50,
                mountPoint: '/var/vmail',
                inodesTotal: 1000000,
                inodesUsed: 960000,
                inodesUsedPercent: 96,
                isReadOnly: true,
              ),
            ],
          ),
          healthCheckResults: [
            HealthCheckResult(
              rule: srv.monitoringConfig!.healthChecks.first,
              resolvedTarget: 'https://ejemplo.es',
              checkedAt: DateTime(2026, 12, 16, 12, 0),
              status: MonitorSeverity.ok,
              latencyMs: 42,
              statusCode: 200,
              tlsDaysRemaining: 60,
            ),
          ],
        ),
      );

      // 1. ServerDetailView muestra alerta TOFU, montaje ausente, RO, inodos y healthcheck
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
      expect(find.textContaining('ALERTA SEGURIDAD SSH'), findsOneWidget);
      expect(find.textContaining('Desmontado: /mnt/usb'), findsOneWidget);
      expect(find.text('SOLO LECTURA (ro)'), findsOneWidget);
      expect(find.textContaining('Inodos 96%'), findsOneWidget);
      expect(find.textContaining('Webs del VPS y Healthchecks'), findsOneWidget);
      expect(find.text('HTTPS Web'), findsOneWidget);

      // 2. HostKeyMismatchDialog requiere confirmación explícita
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: HostKeyMismatchDialog(
              controller: controller,
              server: srv,
              mismatch: mismatch,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('SHA256:AAAA1111'), findsOneWidget);
      expect(find.text('SHA256:BBBB2222'), findsOneWidget);
      final confirmBtnBefore = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Confiar en nueva huella y reconectar'),
      );
      expect(confirmBtnBefore.onPressed, isNull);

      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      final confirmBtnAfter = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Confiar en nueva huella y reconectar'),
      );
      expect(confirmBtnAfter.onPressed, isNotNull);

      // 3. NotificationChannelsDialog lista canales configurados
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: NotificationChannelsDialog(controller: controller),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Canales de Notificación Externos'), findsOneWidget);
      expect(find.text('Telegram NOC'), findsOneWidget);

      // 4. HelpCenterDialog incluye artículos de Fase 2 y módulo RAID/ZFS/SMART
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: HelpCenterDialog(controller: controller)),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'tofu');
      await tester.pump();
      expect(
        find.textContaining('Healthchecks HTTP/TCP, Notificaciones externas y SSH TOFU'),
        findsAtLeastNWidgets(1),
      );
      await tester.enterText(find.byType(TextField), 'mdadm');
      await tester.pump();
      expect(
        find.textContaining('Salud RAID / ZFS / SMART'),
        findsAtLeastNWidgets(1),
      );
    });

    testWidgets('Actualizaciones con un clic: comando seguro, botón Actualizar y ApplyUpdatesDialog', (tester) async {
      final cmd = LinuxInspectorService.buildSystemUpgradeCommand();
      expect(cmd, contains('DEBIAN_FRONTEND=noninteractive'));
      expect(cmd, contains('--force-confold'));
      expect(cmd, contains('dnf -y upgrade'));
      expect(cmd, contains('CUCUSYS_UPGRADE_EXIT:'));

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_upd1c_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(id: 'srv_upd', name: 'Debian01', host: '10.0.0.88');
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

      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: ServerMetrics(
            collectedAt: DateTime(2026, 12, 16, 12, 0),
            latencyMs: 12,
            hostname: 'debian01',
            osPrettyName: 'Debian GNU/Linux 13',
            kernel: '6.12.0',
            architecture: 'x86_64',
            uptimeHuman: 'up 3 days',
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
            updatesAvailable: 6,
            notableUpdatePackages: const ['openssl', 'nginx'],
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

      expect(find.text('Actualizar'), findsOneWidget);
      await tester.tap(find.text('Actualizar'));
      await tester.pumpAndSettle();

      expect(find.byType(ApplyUpdatesDialog), findsOneWidget);
      expect(find.textContaining('Se aplicarán 6 actualización(es)'), findsOneWidget);
      expect(find.text('openssl'), findsOneWidget);
      expect(find.text('Aplicar actualizaciones'), findsOneWidget);
    });
  });
}
