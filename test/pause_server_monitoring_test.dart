import 'dart:io';

import 'package:cucusys/models/app_settings.dart';
import 'package:cucusys/models/monitoring_models.dart';
import 'package:cucusys/models/server_metrics.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/linux_inspector_service.dart';
import 'package:cucusys/services/ssh_executor.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/dialogs/server_editor_dialog.dart';
import 'package:cucusys/ui/dialogs/server_monitoring_dialog.dart';
import 'package:cucusys/ui/screens/home_shell.dart';
import 'package:cucusys/ui/screens/overview_dashboard.dart';
import 'package:cucusys/ui/screens/server_detail_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _CountingInspector extends LinuxInspectorService {
  _CountingInspector(super.ssh);

  final List<String> collectedServerIds = [];

  @override
  Future<ServerMetrics> collectMetrics(
    ServerProfile server, {
    List<ProcessMonitorRule> watchedProcesses = const [],
  }) async {
    collectedServerIds.add(server.id);
    return ServerMetrics(
      collectedAt: DateTime(2026, 12, 26, 12, 0),
      latencyMs: 12,
      hostname: server.name,
      osPrettyName: 'Ubuntu 24.04 LTS',
      kernel: '6.8.0',
      architecture: 'x86_64',
      uptimeHuman: 'up 3 days',
      load1: 0.2,
      load5: 0.2,
      load15: 0.2,
      cpuCores: 4,
      cpuUsagePercent: 18,
      memTotalMb: 8192,
      memUsedMb: 2048,
      swapTotalMb: 1024,
      swapUsedMb: 0,
      disks: const [],
      networkInterfaces: const [],
    );
  }
}

ServerMetrics _sampleMetrics({double cpu = 25, int failedServices = 0}) {
  return ServerMetrics(
    collectedAt: DateTime(2026, 12, 26, 12, 0),
    latencyMs: 14,
    hostname: 'srv-node',
    osPrettyName: 'Ubuntu 24.04 LTS',
    kernel: '6.8.0',
    architecture: 'x86_64',
    uptimeHuman: 'up 4 days',
    load1: 0.3,
    load5: 0.3,
    load15: 0.3,
    cpuCores: 4,
    cpuUsagePercent: cpu,
    memTotalMb: 8192,
    memUsedMb: 2048,
    swapTotalMb: 1024,
    swapUsedMb: 0,
    failedServicesCount: failedServices,
    disks: const [],
    networkInterfaces: const [],
  );
}

void main() {
  group('Pausar monitorización de un servidor (modelo y controlador)', () {
    test('ServerProfile serializa y restaura monitoringPaused correctamente', () {
      const active = ServerProfile(
        id: 'srv_1',
        name: 'Web01',
        host: '10.0.0.10',
      );
      expect(active.monitoringPaused, isFalse);

      final paused = active.copyWith(monitoringPaused: true);
      expect(paused.monitoringPaused, isTrue);

      final roundTrip = ServerProfile.fromJson(paused.toJson());
      expect(roundTrip.monitoringPaused, isTrue);

      // Compatibilidad hacia atrás cuando la clave no existe en JSON previo
      final legacyJson = active.toJson()..remove('monitoringPaused');
      expect(ServerProfile.fromJson(legacyJson).monitoringPaused, isFalse);
    });

    test(
      'CucuSysController pausa/reanuda un servidor, omite refrescos, silencia alertas y persiste en bóveda',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('cucusys_pause_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final vault = VaultStorageService(customDirectory: tempDir.path);
        const srvA = ServerProfile(
          id: 'srv_a',
          name: 'Prod Web',
          host: '10.0.0.10',
        );
        const srvB = ServerProfile(
          id: 'srv_b',
          name: 'Staging',
          host: '10.0.0.20',
        );
        await vault.saveVault(
          const VaultData(
            servers: [srvA, srvB],
            settings: AppSettings(autoRefreshSeconds: 0),
          ),
        );

        final ssh = SshExecutor();
        final inspector = _CountingInspector(ssh);
        final controller = CucuSysController(
          vault: vault,
          ssh: ssh,
          inspector: inspector,
          desktop: DesktopIntegrationService(
            customAutostartDir: tempDir.path,
            enablePlatformChannel: false,
          ),
        );
        addTearDown(controller.dispose);
        await controller.initialize(autoRefresh: false);

        // Simular srvA sano y srvB offline (con alerta crítica)
        controller.setRuntimeForTesting(
          srvA.id,
          ServerRuntimeState(isOnline: true, metrics: _sampleMetrics(cpu: 20)),
        );
        controller.setRuntimeForTesting(
          srvB.id,
          const ServerRuntimeState(
            isOnline: false,
            lastError: 'Connection refused',
          ),
        );

        expect(controller.activeAlerts, hasLength(1));
        expect(controller.activeAlerts.single.server.id, srvB.id);
        expect(controller.healthSummary.offlineCount, 1);
        expect(controller.healthSummary.pausedCount, 0);
        expect(controller.healthSummary.score, lessThan(100));

        // Pausar srvB
        await controller.setServerMonitoringPaused(srvB.id, true);

        final updatedB =
            controller.servers.firstWhere((s) => s.id == srvB.id);
        expect(updatedB.monitoringPaused, isTrue);
        expect(controller.activeAlerts, isEmpty);
        expect(controller.activeAlertsForServer(updatedB), isEmpty);
        expect(controller.serverHasCritical(srvB.id), isFalse);
        expect(controller.healthSummary.pausedCount, 1);
        expect(controller.healthSummary.offlineCount, 0);
        expect(controller.healthSummary.onlineCount, 1);
        expect(controller.healthSummary.score, 100);

        // refreshAllServers y refreshServer deben omitir srvB y solo consultar srvA
        inspector.collectedServerIds.clear();
        await controller.refreshAllServers();
        expect(inspector.collectedServerIds, [srvA.id]);

        inspector.collectedServerIds.clear();
        await controller.refreshServer(srvB.id);
        expect(inspector.collectedServerIds, isEmpty);

        // selectServer sobre servidor pausado tampoco dispara comprobación
        controller.selectServer(srvB.id);
        await Future<void>.delayed(Duration.zero);
        expect(inspector.collectedServerIds, isEmpty);

        // Verificar persistencia en la bóveda
        final reloaded = await vault.loadVault();
        final persistedB =
            reloaded.servers.firstWhere((s) => s.id == srvB.id);
        expect(persistedB.monitoringPaused, isTrue);

        // Reanudar srvB -> vuelve a ser monitorizado y se dispara refresco
        await controller.setServerMonitoringPaused(srvB.id, false);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final resumedB =
            controller.servers.firstWhere((s) => s.id == srvB.id);
        expect(resumedB.monitoringPaused, isFalse);
        expect(controller.healthSummary.pausedCount, 0);
        expect(inspector.collectedServerIds, contains(srvB.id));
      },
    );
  });

  group('UI pausar/reanudar monitorización', () {
    testWidgets(
      'ServerDetailView, HomeShell, OverviewDashboard y diálogos reflejan y alternan el estado pausado',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tempDir =
            Directory.systemTemp.createTempSync('cucusys_pause_ui_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final vault = VaultStorageService(customDirectory: tempDir.path);
        const srv = ServerProfile(
          id: 'srv_ui',
          name: 'Lab Server',
          host: '10.0.0.55',
        );
        final ssh = SshExecutor();
        final inspector = _CountingInspector(ssh);
        final controller = CucuSysController(
          vault: vault,
          ssh: ssh,
          inspector: inspector,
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
            metrics: _sampleMetrics(cpu: 30, failedServices: 1),
          ),
        );

        // 1. ServerDetailView: menú contextual muestra "Pausar monitorización" y al pulsar pausa el servidor
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: AnimatedBuilder(
              animation: controller,
              builder: (context, _) => Scaffold(
                body: ServerDetailView(
                  controller: controller,
                  server: controller.servers.single,
                  onEditServer: () {},
                  onDeleteServer: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Abrir menú del servidor (PopupMenuButton)
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        expect(find.text('Pausar monitorización'), findsOneWidget);
        expect(find.text('Monitorización y umbrales'), findsOneWidget);
        expect(find.text('Editar servidor'), findsOneWidget);
        expect(find.text('Eliminar servidor'), findsOneWidget);

        await tester.tap(find.text('Pausar monitorización'));
        await tester.pumpAndSettle();

        expect(controller.servers.single.monitoringPaused, isTrue);
        expect(find.text('Pausada'), findsOneWidget);
        expect(find.textContaining('Monitorización pausada para Lab Server'), findsOneWidget);
        expect(find.text('Reanudar'), findsAtLeastNWidgets(1));

        // Esperar a que termine la persistencia asíncrona en el directorio temporal antes de desmontar
        await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));

        // 2. HomeShell muestra el servidor como "pausado" en la barra lateral
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: AnimatedBuilder(
              animation: controller,
              builder: (context, _) => HomeShell(controller: controller),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('pausado'), findsOneWidget);
        expect(find.text('1 pausado(s)'), findsOneWidget);

        // 3. OverviewDashboard muestra KPI "Pausados" y botón para reanudar
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: OverviewDashboard(
                controller: controller,
                onAddServer: () {},
                onOpenSettings: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Pausados'), findsOneWidget);
        expect(find.byTooltip('Reanudar monitorización'), findsOneWidget);

        // 4. ServerMonitoringDialog y ServerEditorDialog muestran el control de pausa
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: ServerMonitoringDialog(
                controller: controller,
                server: controller.servers.single,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Monitorización pausada'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: ServerEditorDialog(
                controller: controller,
                existing: controller.servers.single,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.text('Pausar monitorización de este servidor'),
          findsOneWidget,
        );
      },
    );
  });
}
