import 'dart:convert';
import 'dart:io';

import 'package:cucusys/models/app_settings.dart';
import 'package:cucusys/models/monitoring_models.dart';
import 'package:cucusys/models/server_metrics.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/modules/module_registry.dart';
import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/linux_inspector_service.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/dialogs/help_center_dialog.dart';
import 'package:cucusys/ui/dialogs/monitoring_templates_dialog.dart';
import 'package:cucusys/ui/dialogs/server_monitoring_dialog.dart';
import 'package:cucusys/ui/screens/server_detail_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ServerMetrics _makeMetrics({
  DateTime? collectedAt,
  double cpuUsagePercent = 15,
  double load5 = 0.2,
  int cpuCores = 4,
  int memTotalMb = 8192,
  int memUsedMb = 2048,
  int swapTotalMb = 4096,
  int swapUsedMb = 0,
  List<DiskUsage> disks = const [],
  Map<String, int> processCounts = const {},
}) {
  return ServerMetrics(
    collectedAt: collectedAt ?? DateTime(2026, 12, 16, 11, 0),
    latencyMs: 18,
    hostname: 'storage-prod-01',
    osPrettyName: 'Ubuntu 24.04 LTS',
    kernel: '6.8.0-45-generic',
    architecture: 'x86_64',
    uptimeHuman: 'up 10 days',
    load1: 0.2,
    load5: load5,
    load15: 0.2,
    cpuCores: cpuCores,
    cpuUsagePercent: cpuUsagePercent,
    memTotalMb: memTotalMb,
    memUsedMb: memUsedMb,
    swapTotalMb: swapTotalMb,
    swapUsedMb: swapUsedMb,
    disks: disks,
    networkInterfaces: const [],
    processCounts: processCounts,
  );
}

void main() {
  group('1. Monitorización de procesos personalizada (min / max)', () {
    test('evalúa número exacto (2..2), rango variable (2..4), sin máximo y 0=CRITICAL', () {
      const exactRule = ProcessMonitorRule(
        id: 'p_exact',
        name: 'Worker exacto',
        pattern: 'my-worker',
        minInstances: 2,
        maxInstances: 2,
      );
      expect(exactRule.expectedRangeLabel, '2 exactos');
      expect(exactRule.evaluate(2), MonitorSeverity.ok);
      expect(exactRule.evaluate(1), MonitorSeverity.warning);
      expect(exactRule.evaluate(0), MonitorSeverity.warning);
      expect(exactRule.evaluate(3), MonitorSeverity.critical);

      final exactCritZero = exactRule.copyWith(criticalWhenZero: true);
      expect(exactCritZero.evaluate(0), MonitorSeverity.critical);
      expect(exactCritZero.evaluate(1), MonitorSeverity.warning);

      const rangeRule = ProcessMonitorRule(
        id: 'p_range',
        name: 'Pool PHP-FPM',
        pattern: 'php-fpm',
        minInstances: 2,
        maxInstances: 4,
      );
      expect(rangeRule.expectedRangeLabel, '2..4');
      expect(rangeRule.evaluate(1), MonitorSeverity.warning);
      expect(rangeRule.evaluate(2), MonitorSeverity.ok);
      expect(rangeRule.evaluate(3), MonitorSeverity.ok);
      expect(rangeRule.evaluate(4), MonitorSeverity.ok);
      expect(rangeRule.evaluate(5), MonitorSeverity.critical);

      const openMaxRule = ProcessMonitorRule(
        id: 'p_open',
        name: 'Nginx workers',
        pattern: 'nginx',
        minInstances: 1,
        maxInstances: null,
      );
      expect(openMaxRule.expectedRangeLabel, '≥ 1');
      expect(openMaxRule.evaluate(0), MonitorSeverity.warning);
      expect(openMaxRule.evaluate(1), MonitorSeverity.ok);
      expect(openMaxRule.evaluate(32), MonitorSeverity.ok);
    });

    test('LinuxInspectorService parsea ===PROCESSES=== y ===DISK_BYTES===', () {
      const output = '''
===HOST===
storage01
===OS===
Ubuntu 24.04.1 LTS
===KERNEL===
6.8.0
===ARCH===
x86_64
===UPTIME===
up 4 days
===LOAD===
0.40 0.35 0.30
===CORES===
4
===CPU===
1000 0 100 8900 0 0 0
1020 0 110 8970 0 0 0
===MEM===
MEM 16384 4096
SWAP 4096 512
===DISK===
/dev/sda1 100G 90G 10G 90% /mnt/pool1
/dev/sdb1 900G 100G 800G 11% /mnt/pool2
===DISK_BYTES===
/dev/sda1 100000000000 90000000000 10000000000 90% /mnt/pool1
/dev/sdb1 900000000000 100000000000 800000000000 11% /mnt/pool2
===NET===
eth0 10.0.0.50/24
===NETDEV===
eth0: 100 1 0 0 0 0 0 0 200 1 0 0 0 0 0 0
===FAILED===
0
===UPDATES===
0
===PROCESSES===
PROC|proc_backupd|1
PROC|proc_workers|5
''';
      final m = LinuxInspectorService.parseMetricsOutput(output, latencyMs: 14);
      expect(m.processCounts, {'proc_backupd': 1, 'proc_workers': 5});
      expect(m.disks, hasLength(2));
      expect(m.disks[0].sizeBytes, 100000000000);
      expect(m.disks[0].usedBytes, 90000000000);
      expect(m.disks[1].sizeBytes, 900000000000);
      expect(m.disks[1].usedBytes, 100000000000);
    });
  });

  group('2. Sistemas de archivos (FS) y Conjuntos Lógicos en bytes exactos', () {
    test('calcula ocupación global ponderada por bytes (nunca media de porcentajes) y evita alertas duplicadas', () {
      const server = ServerProfile(
        id: 'srv_storage',
        name: 'Storage Server',
        host: '10.0.0.60',
        monitoringConfig: MonitoringConfig(
          filesystemGroups: [
            FilesystemGroup(
              id: 'fsg_pool',
              name: 'Pool de Almacenamiento',
              warningPercent: 80,
              criticalPercent: 90,
            ),
          ],
          filesystemRules: [
            FilesystemRule(mountPoint: '/mnt/pool1', groupId: 'fsg_pool'),
            FilesystemRule(mountPoint: '/mnt/pool2', groupId: 'fsg_pool'),
            FilesystemRule(
              mountPoint: '/var/log',
              warningPercent: 70,
              criticalPercent: 85,
            ),
            FilesystemRule(mountPoint: '/mnt/backup_ext', excluded: true),
          ],
        ),
      );

      final policy = MonitoringPolicyResolver.resolve(
        settings: const AppSettings(),
        server: server,
      );

      // pool1: 90/100 GB (90%), pool2: 100/900 GB (11.1%)
      // Media aritmética errónea: 50.55%. Real ponderada: 190 / 1000 = 19.0% (OK).
      final evalOk = policy.evaluateFilesystems(const [
        DiskUsage(
          filesystem: '/dev/sdb1',
          size: '100G',
          used: '90G',
          available: '10G',
          usedPercent: 90,
          mountPoint: '/mnt/pool1',
          sizeBytes: 100000000000,
          usedBytes: 90000000000,
          availableBytes: 10000000000,
        ),
        DiskUsage(
          filesystem: '/dev/sdc1',
          size: '900G',
          used: '100G',
          available: '800G',
          usedPercent: 11.1,
          mountPoint: '/mnt/pool2',
          sizeBytes: 900000000000,
          usedBytes: 100000000000,
          availableBytes: 800000000000,
        ),
        DiskUsage(
          filesystem: '/dev/sda2',
          size: '50G',
          used: '38G',
          available: '12G',
          usedPercent: 76,
          mountPoint: '/var/log',
          sizeBytes: 50000000000,
          usedBytes: 38000000000,
          availableBytes: 12000000000,
        ),
        DiskUsage(
          filesystem: '/dev/sdd1',
          size: '4T',
          used: '3.9T',
          available: '100G',
          usedPercent: 98,
          mountPoint: '/mnt/backup_ext',
          sizeBytes: 4000000000000,
          usedBytes: 3900000000000,
          availableBytes: 100000000000,
        ),
      ]);

      expect(evalOk.groups, hasLength(1));
      expect(evalOk.groups.first.usedPercent, closeTo(19.0, 0.01));
      expect(evalOk.groups.first.status, MonitorSeverity.ok);

      // /mnt/pool1 aunque esté al 90% NO genera alerta individual porque pertenece al conjunto
      final pool1Eval =
          evalOk.disks.firstWhere((d) => d.disk.mountPoint == '/mnt/pool1');
      expect(pool1Eval.generatesIndividualAlert, isFalse);

      // /var/log al 76% con umbral personalizado W:70/C:85 -> WARNING
      final varLogEval =
          evalOk.disks.firstWhere((d) => d.disk.mountPoint == '/var/log');
      expect(varLogEval.generatesIndividualAlert, isTrue);
      expect(varLogEval.status, MonitorSeverity.warning);

      // /mnt/backup_ext al 98% pero excluido -> OK y sin alerta
      final extEval = evalOk.disks
          .firstWhere((d) => d.disk.mountPoint == '/mnt/backup_ext');
      expect(extEval.excluded, isTrue);
      expect(extEval.generatesIndividualAlert, isFalse);
      expect(extEval.status, MonitorSeverity.ok);

      // Caso opuesto: pool1 10 GB (1 GB = 10%) + pool2 990 GB (900 GB = 90.9%) -> 90.1% CRITICAL
      final evalCrit = policy.evaluateFilesystems(const [
        DiskUsage(
          filesystem: '/dev/sdb1',
          size: '10G',
          used: '1G',
          available: '9G',
          usedPercent: 10,
          mountPoint: '/mnt/pool1',
          sizeBytes: 10000000000,
          usedBytes: 1000000000,
          availableBytes: 9000000000,
        ),
        DiskUsage(
          filesystem: '/dev/sdc1',
          size: '990G',
          used: '900G',
          available: '90G',
          usedPercent: 90.9,
          mountPoint: '/mnt/pool2',
          sizeBytes: 990000000000,
          usedBytes: 900000000000,
          availableBytes: 90000000000,
        ),
      ]);
      expect(evalCrit.groups.first.usedPercent, closeTo(90.1, 0.01));
      expect(evalCrit.groups.first.status, MonitorSeverity.critical);
    });
  });

  group('3. CPU con ventana temporal y 4. SWAP (% + mínimo absoluto)', () {
    test('CPU en media temporal ignora picos puntuales de 1 segundo usando load5 o muestras en ventana', () {
      final now = DateTime(2026, 12, 16, 11, 10);
      const srvWindow = ServerProfile(
        id: 'srv_cpu_win',
        name: 'CPU Window',
        host: '10.0.0.70',
        monitoringConfig: MonitoringConfig(
          cpu: CpuThresholdConfig(
            warningPercent: 80,
            criticalPercent: 90,
            evaluationMode: CpuEvaluationMode.windowAverage,
            windowMinutes: 5,
          ),
        ),
      );
      final policyWindow = MonitoringPolicyResolver.resolve(
        settings: const AppSettings(),
        server: srvWindow,
      );

      // 1 sola muestra con pico de 98% pero load5=0.4 en 4 núcleos (10%) -> OK (sin falsa alarma)
      final mSpike = _makeMetrics(
        collectedAt: now,
        cpuUsagePercent: 98,
        load5: 0.4,
        cpuCores: 4,
      );
      final singleEval = policyWindow.evaluateCpu(mSpike, const [], now: now);
      expect(singleEval.usedLoad5Fallback, isTrue);
      expect(singleEval.evaluatedPercent, closeTo(10.0, 0.1));
      expect(singleEval.status, MonitorSeverity.ok);

      // Con varias muestras en los últimos 5 min (y una vieja de hace 10 min que debe excluirse):
      // Muestras válidas: 80, 90, 85 -> media 85% -> WARNING (>=80, <90)
      final history = [
        CpuSample(timestamp: now.subtract(const Duration(minutes: 10)), cpuPercent: 5),
        CpuSample(timestamp: now.subtract(const Duration(minutes: 4)), cpuPercent: 80),
        CpuSample(timestamp: now.subtract(const Duration(minutes: 2)), cpuPercent: 90),
        CpuSample(timestamp: now, cpuPercent: 85),
      ];
      final multiEval = policyWindow.evaluateCpu(mSpike, history, now: now);
      expect(multiEval.usedLoad5Fallback, isFalse);
      expect(multiEval.sampleCount, 3);
      expect(multiEval.evaluatedPercent, closeTo(85.0, 0.01));
      expect(multiEval.status, MonitorSeverity.warning);

      // En modo tiempo real, el pico de 98% dispara CRITICAL inmediatamente
      final srvRt = srvWindow.copyWith(
        monitoringConfig: const MonitoringConfig(
          cpu: CpuThresholdConfig(
            warningPercent: 80,
            criticalPercent: 90,
            evaluationMode: CpuEvaluationMode.realtime,
          ),
        ),
      );
      final policyRt = MonitoringPolicyResolver.resolve(
        settings: const AppSettings(),
        server: srvRt,
      );
      final rtEval = policyRt.evaluateCpu(mSpike, history, now: now);
      expect(rtEval.evaluatedPercent, 98);
      expect(rtEval.status, MonitorSeverity.critical);
    });

    test('SWAP combina porcentaje y umbral mínimo absoluto en MB', () {
      const server = ServerProfile(
        id: 'srv_swap',
        name: 'BigRAM',
        host: '10.0.0.71',
        monitoringConfig: MonitoringConfig(
          swap: SwapThresholdConfig(
            warningPercent: 50,
            criticalPercent: 80,
            minAbsoluteMb: 2048,
          ),
        ),
      );
      final policy = MonitoringPolicyResolver.resolve(
        settings: const AppSettings(),
        server: server,
      );

      // 75% de una swap pequeña (768 MB / 1024 MB) < 2048 MB -> OK (suprimido por mínimo absoluto)
      final smallSwapEval = policy.evaluateSwap(
        _makeMetrics(swapTotalMb: 1024, swapUsedMb: 768),
      );
      expect(smallSwapEval.suppressedByMinAbsolute, isTrue);
      expect(smallSwapEval.status, MonitorSeverity.ok);

      // 60% de una swap de 5120 MB (3072 MB >= 2048 MB) -> WARNING
      final warnSwapEval = policy.evaluateSwap(
        _makeMetrics(swapTotalMb: 5120, swapUsedMb: 3072),
      );
      expect(warnSwapEval.suppressedByMinAbsolute, isFalse);
      expect(warnSwapEval.status, MonitorSeverity.warning);

      // 85% de 5120 MB (4352 MB >= 2048 MB) -> CRITICAL
      final critSwapEval = policy.evaluateSwap(
        _makeMetrics(swapTotalMb: 5120, swapUsedMb: 4352),
      );
      expect(critSwapEval.status, MonitorSeverity.critical);
    });
  });

  group('5. Plantillas de monitorización, herencia en 3 niveles y bóveda', () {
    test('resuelve herencia Global -> Plantilla -> Sobrescritura del servidor', () {
      const global = AppSettings(
        defaultCpuWarningPercent: 85,
        defaultCpuCriticalPercent: 95,
        defaultSwapWarningPercent: 50,
        defaultSwapCriticalPercent: 80,
        defaultSwapMinAbsoluteMb: 0,
        defaultDiskWarningPercent: 82,
        defaultDiskCriticalPercent: 92,
      );

      final baseStorageTemplate = MonitoringTemplate.builtInPresets()
          .firstWhere((t) => t.id == 'tpl_storage_backup');
      expect(baseStorageTemplate.monitoring.processes, isEmpty);
      expect(baseStorageTemplate.pinnedServices, isEmpty);

      final storageTemplate = baseStorageTemplate.copyWith(
        monitoring: baseStorageTemplate.monitoring.copyWith(
          processes: const [
            ProcessMonitorRule(
              id: 'proc_backup_daemon',
              name: 'Backup Daemon',
              pattern: 'backupd',
              minInstances: 1,
              maxInstances: 1,
              criticalWhenZero: true,
            ),
          ],
        ),
        pinnedServices: const ['nfs-server'],
      );

      const server = ServerProfile(
        id: 'srv_storage_1',
        name: 'Storage 01',
        host: '10.0.0.80',
        monitoringTemplateId: 'tpl_storage_backup',
        pinnedServices: ['sshd'],
        monitoringConfig: MonitoringConfig(
          // Sobrescribe solo cpuWarningPercent y añade un proceso extra
          cpu: CpuThresholdConfig(warningPercent: 75),
          processes: [
            ProcessMonitorRule(
              id: 'proc_backup_daemon',
              name: 'Backup Daemon (override 1..2)',
              pattern: 'backupd',
              minInstances: 1,
              maxInstances: 2,
            ),
            ProcessMonitorRule(
              id: 'proc_custom_agent',
              name: 'Backup Agent',
              pattern: 'rsync',
              minInstances: 1,
              maxInstances: 3,
            ),
          ],
        ),
      );

      final policy = MonitoringPolicyResolver.resolve(
        settings: global,
        server: server,
        template: storageTemplate,
      );

      expect(policy.templateName, 'Servidor de Almacenamiento / Backup');
      // Servidor sobrescribe CPU warning (75), hereda critical (95) de plantilla/global
      expect(policy.cpuWarningPercent, 75);
      expect(policy.cpuCriticalPercent, 95);
      // Hereda SWAP minAbsoluteMb=2048 de la plantilla de Almacenamiento / Backup
      expect(policy.swapMinAbsoluteMb, 2048);
      // Hereda disk defaults 85/94 de la plantilla de Almacenamiento / Backup
      expect(policy.diskDefaultWarningPercent, 85);
      expect(policy.diskDefaultCriticalPercent, 94);
      // Hereda conjunto lógico Pool de Almacenamiento de la plantilla
      expect(policy.filesystemGroups.map((g) => g.name), contains('Pool de Almacenamiento'));
      // Procesos: backupd sobrescrito por servidor + nuevo proc_custom_agent
      expect(policy.processes, hasLength(2));
      final backupProc = policy.processes.firstWhere((p) => p.id == 'proc_backup_daemon');
      expect(backupProc.maxInstances, 2);
      expect(policy.templateProcessIds.contains('proc_backup_daemon'), isFalse);
      // Servicios fijados: unión plantilla (nfs-server) + servidor (sshd)
      expect(policy.effectivePinnedServices, containsAll(['nfs-server', 'sshd']));
      // Módulos recomendados heredados de plantilla si server.enabledModules está vacío
      final registry = ModuleRegistry();
      final mods = registry.modulesForServer(server, template: storageTemplate);
      expect(mods.map((m) => m.id).toList(), ['storage_health', 'linux_apps']);
    });

    test('exporta/importa plantillas JSON y mantiene compatibilidad con bóvedas antiguas', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_tpl_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      final presets = MonitoringTemplate.builtInPresets();

      final exported = vault.exportTemplatesJson(presets);
      final decoded = jsonDecode(exported) as Map<String, dynamic>;
      expect(decoded['type'], 'monitoring_templates');
      final parsed = vault.parseImportedTemplatesJson(exported);
      expect(parsed, hasLength(presets.length));
      expect(parsed.any((t) => t.id == 'tpl_storage_backup'), isTrue);

      // Guardar y recargar bóveda con plantillas + servidor con monitoringConfig
      const srv = ServerProfile(
        id: 'srv_keep',
        name: 'DB01',
        host: '10.0.0.90',
        monitoringTemplateId: 'tpl_database',
        monitoringConfig: MonitoringConfig(
          swap: SwapThresholdConfig(minAbsoluteMb: 4096),
        ),
      );
      await vault.saveVault(
        VaultData(
          servers: const [srv],
          settings: const AppSettings(defaultCpuWarningPercent: 78),
          templates: presets,
        ),
      );

      final loaded = await vault.loadVault();
      expect(loaded.templates, hasLength(presets.length));
      expect(loaded.settings.defaultCpuWarningPercent, 78);
      expect(loaded.servers.first.monitoringTemplateId, 'tpl_database');
      expect(loaded.servers.first.monitoringConfig?.swap?.minAbsoluteMb, 4096);

      // Compatibilidad con perfil JSON legacy sin campos nuevos
      final legacyServer = ServerProfile.fromJson(const {
        'id': 'legacy_1',
        'name': 'Legacy',
        'host': '192.168.1.5',
      });
      expect(legacyServer.monitoringTemplateId, isNull);
      expect(legacyServer.monitoringConfig, isNull);
    });

    test('CucuSysController integra alertas de procesos, conjuntos FS, CPU y SWAP con Centro de Alertas', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_ctrl_mon_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(
        id: 'srv_mon_1',
        name: 'Storage-01',
        host: '10.0.0.95',
        monitoringTemplateId: 'tpl_storage_backup',
        monitoringConfig: MonitoringConfig(
          cpu: CpuThresholdConfig(
            warningPercent: 80,
            criticalPercent: 90,
            evaluationMode: CpuEvaluationMode.realtime,
          ),
          processes: [
            ProcessMonitorRule(
              id: 'proc_backup_daemon',
              name: 'Backup Daemon',
              pattern: 'backupd',
              minInstances: 1,
              maxInstances: 1,
              criticalWhenZero: true,
            ),
          ],
          filesystemRules: [
            FilesystemRule(mountPoint: '/mnt/pool1', groupId: 'fsg_storage_pool'),
            FilesystemRule(mountPoint: '/mnt/pool2', groupId: 'fsg_storage_pool'),
          ],
        ),
      );
      await vault.saveVault(
        VaultData(
          servers: const [srv],
          settings: const AppSettings(),
          templates: MonitoringTemplate.builtInPresets(),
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
          metrics: _makeMetrics(
            cpuUsagePercent: 93,
            swapTotalMb: 4096,
            swapUsedMb: 2560, // 62.5% >= 50% y >= 2048 MB -> WARNING
            processCounts: const {'proc_backup_daemon': 0}, // criticalWhenZero=true -> CRITICAL
            disks: const [
              DiskUsage(
                filesystem: '/dev/sdb1',
                size: '500G',
                used: '450G',
                available: '50G',
                usedPercent: 90,
                mountPoint: '/mnt/pool1',
                sizeBytes: 500000000000,
                usedBytes: 450000000000,
                availableBytes: 50000000000,
              ),
              DiskUsage(
                filesystem: '/dev/sdc1',
                size: '500G',
                used: '430G',
                available: '70G',
                usedPercent: 86,
                mountPoint: '/mnt/pool2',
                sizeBytes: 500000000000,
                usedBytes: 430000000000,
                availableBytes: 70000000000,
              ),
            ],
          ),
        ),
      );

      final alerts = controller.activeAlertsForServer(srv);
      final keys = alerts.map((a) => a.key).toList();
      expect(keys, containsAll([
        'proc:proc_backup_daemon',
        'fsgroup:fsg_storage_pool',
        'cpu:usage',
        'swap:usage',
      ]));
      // NO debe generar alertas duplicadas individuales para /mnt/pool1 ni /mnt/pool2
      expect(keys, isNot(contains('disk:/mnt/pool1')));
      expect(keys, isNot(contains('disk:/mnt/pool2')));
      expect(controller.serverHasCritical(srv.id), isTrue);
      expect(controller.healthSummary.score, lessThan(80));

      // Reconocer todas las alertas devuelve el servidor a verde (sin críticas ni avisos)
      for (final a in alerts) {
        await controller.acknowledgeAlert(a, note: 'Mantenimiento controlado');
      }
      expect(controller.activeAlertsForServer(srv), isEmpty);
      expect(controller.serverHasCritical(srv.id), isFalse);
      expect(controller.serverHasWarning(srv.id), isFalse);
      expect(controller.healthSummary.score, 100);
    });
  });

  group('Widgets de monitorización avanzada, plantillas y ayuda', () {
    testWidgets('MonitoringTemplatesDialog, ServerMonitoringDialog y ServerDetailView renderizan correctamente', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_mon_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      const srv = ServerProfile(
        id: 'srv_ui_storage',
        name: 'Storage-UI',
        host: '10.0.0.99',
        monitoringTemplateId: 'tpl_storage_backup',
        monitoringConfig: MonitoringConfig(
          processes: [
            ProcessMonitorRule(
              id: 'proc_backup_daemon',
              name: 'Backup Daemon',
              pattern: 'backupd',
              minInstances: 1,
              maxInstances: 1,
              criticalWhenZero: true,
            ),
          ],
          filesystemRules: [
            FilesystemRule(mountPoint: '/mnt/pool1', groupId: 'fsg_storage_pool'),
            FilesystemRule(mountPoint: '/mnt/pool2', groupId: 'fsg_storage_pool'),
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
          VaultData(
            servers: const [srv],
            settings: const AppSettings(autoRefreshSeconds: 0),
            templates: MonitoringTemplate.builtInPresets(),
          ),
        );
        await controller.initialize(autoRefresh: false);
      });

      controller.setRuntimeForTesting(
        srv.id,
        ServerRuntimeState(
          isOnline: true,
          metrics: _makeMetrics(
            processCounts: const {'proc_backup_daemon': 1},
            disks: const [
              DiskUsage(
                filesystem: '/dev/sdb1',
                size: '500G',
                used: '250G',
                available: '250G',
                usedPercent: 50,
                mountPoint: '/mnt/pool1',
                sizeBytes: 500000000000,
                usedBytes: 250000000000,
                availableBytes: 250000000000,
              ),
              DiskUsage(
                filesystem: '/dev/sdc1',
                size: '500G',
                used: '250G',
                available: '250G',
                usedPercent: 50,
                mountPoint: '/mnt/pool2',
                sizeBytes: 500000000000,
                usedBytes: 250000000000,
                availableBytes: 250000000000,
              ),
            ],
          ),
        ),
      );

      // 1. ServerDetailView muestra plantilla, conjunto lógico FS y proceso supervisado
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
      expect(find.text('Servidor de Almacenamiento / Backup'), findsOneWidget);
      expect(find.textContaining('Conjunto: Pool de Almacenamiento'), findsOneWidget);
      expect(find.textContaining('Procesos supervisados (1)'), findsOneWidget);
      expect(find.text('Backup Daemon'), findsOneWidget);

      // 2. MonitoringTemplatesDialog muestra plantillas predefinidas
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: MonitoringTemplatesDialog(controller: controller),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Plantillas de Monitorización'), findsOneWidget);
      expect(find.text('Linux General'), findsAtLeastNWidgets(1));
      expect(find.text('Servidor de Almacenamiento / Backup'), findsOneWidget);

      // 3. ServerMonitoringDialog muestra herencia en 3 niveles
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ServerMonitoringDialog(
              controller: controller,
              server: srv,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Monitorización de Storage-UI'), findsOneWidget);
      expect(find.textContaining('Herencia en 3 niveles'), findsOneWidget);

      // 4. HelpCenterDialog incluye las nuevas guías de monitorización avanzada y plantillas
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: HelpCenterDialog(controller: controller)),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'storage pool');
      await tester.pump();
      expect(
        find.textContaining('Monitorización avanzada: Procesos, FS/Conjuntos, CPU y SWAP'),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.textContaining('Plantillas de monitorización y herencia en 3 niveles'),
        findsAtLeastNWidgets(1),
      );
    });
  });
}
