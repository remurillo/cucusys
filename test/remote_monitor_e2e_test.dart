import 'dart:io';

import 'package:cucusys/core/server_engine.dart';
import 'package:cucusys/core/server_http_api.dart';
import 'package:cucusys/models/app_mode_models.dart';
import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/screens/home_shell.dart';
import 'package:cucusys/ui/screens/settings_view.dart';
import 'package:cucusys/web/cucusys_web_app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Etapa 3.3 — Modo Monitor en vivo (Desktop + Roles + Tokens + Web)', () {
    late Directory serverDir;
    late Directory clientDir;
    late CucuSysServerEngine engine;
    late CucuSysServerHttpApi api;
    late String serverUrl;
    late String adminToken;
    late String monitorToken;

    setUp(() async {
      // Permitir conexiones HTTP/WebSocket reales sobre 127.0.0.1 en tests con TestWidgetsFlutterBinding
      HttpOverrides.global = null;
      serverDir = await Directory.systemTemp.createTemp('cucusys_e2e_srv_');
      clientDir = await Directory.systemTemp.createTemp('cucusys_e2e_cli_');

      engine = CucuSysServerEngine(dataDirectory: serverDir.path);
      await engine.initialize();
      final (_, adm) = await engine.createToken(
        name: 'Admin E2E',
        role: RemoteServerRole.admin,
      );
      final (_, mon) = await engine.createToken(
        name: 'Monitor E2E',
        role: RemoteServerRole.monitor,
      );
      adminToken = adm;
      monitorToken = mon;

      await engine.addServer(
        const ServerProfile(
          id: 'remote_web_1',
          name: 'VPS Remoto 01',
          host: '198.51.100.50',
        ),
      );

      api = CucuSysServerHttpApi(
        engine: engine,
        host: '127.0.0.1',
        port: 0,
      );
      await api.start();
      serverUrl = 'http://127.0.0.1:${api.boundPort}';
    });

    tearDown(() async {
      await api.stop();
      await engine.dispose();
      if (await serverDir.exists()) {
        await serverDir.delete(recursive: true);
      }
      if (await clientDir.exists()) {
        await clientDir.delete(recursive: true);
      }
    });

    test('Modo Monitor (rol monitor) sincroniza por REST+WS sin sobrescribir bóveda local', () async {
      final controller = CucuSysController(
        vault: VaultStorageService(customDirectory: clientDir.path),
      );
      addTearDown(controller.dispose);
      await controller.initialize(autoRefresh: false);

      // Crear un servidor en bóveda local antes de cambiar a Monitor
      await controller.activateLocalMode(rememberChoice: true);
      await controller.addServer(
        const ServerProfile(
          id: 'local_srv_1',
          name: 'Mi Servidor Local',
          host: '203.0.113.10',
          monitoringPaused: true,
        ),
      );
      expect(controller.servers.map((s) => s.id), ['local_srv_1']);

      // Conectar en Modo Monitor con token solo lectura
      await controller.activateMonitorMode(
        profile: RemoteServerProfile(
          id: 'prof_mon',
          name: 'NOC Remoto',
          serverUrl: serverUrl,
          token: monitorToken,
          roleHint: RemoteServerRole.monitor,
        ),
      );

      // Esperar conexión y snapshot inicial
      for (int i = 0; i < 30; i++) {
        if (controller.remoteConnectionState ==
                RemoteConnectionState.connected &&
            controller.servers.isNotEmpty) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      expect(controller.remoteConnectionState, RemoteConnectionState.connected);
      expect(controller.remoteRole, RemoteServerRole.monitor);
      expect(controller.isReadOnlyMonitor, isTrue);
      expect(controller.canAdminister, isFalse);
      expect(controller.servers.map((s) => s.id), ['remote_web_1']);

      // Añadir un segundo servidor en cucusys-server -> el WS debe disparar sincronización en vivo
      await engine.addServer(
        const ServerProfile(
          id: 'remote_mail_2',
          name: 'VPS Correo 02',
          host: '198.51.100.51',
        ),
      );
      for (int i = 0; i < 30; i++) {
        if (controller.servers.length == 2) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(controller.servers.length, 2);

      // Volver a Modo Local -> debe restaurar intacto el servidor local
      await controller.activateLocalMode();
      expect(controller.isLocalMode, isTrue);
      expect(controller.servers.map((s) => s.id), ['local_srv_1']);
    });

    test('Modo Monitor (rol admin) gestiona servidores y tokens remotos en cucusys-server', () async {
      final controller = CucuSysController(
        vault: VaultStorageService(customDirectory: clientDir.path),
      );
      addTearDown(controller.dispose);
      await controller.initialize(autoRefresh: false);

      await controller.activateMonitorMode(
        profile: RemoteServerProfile(
          id: 'prof_adm',
          name: 'Admin Remoto',
          serverUrl: serverUrl,
          token: adminToken,
          roleHint: RemoteServerRole.admin,
        ),
      );

      for (int i = 0; i < 30; i++) {
        if (controller.remoteConnectionState ==
            RemoteConnectionState.connected) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      expect(controller.remoteRole, RemoteServerRole.admin);
      expect(controller.canAdminister, isTrue);
      expect(controller.isReadOnlyMonitor, isFalse);

      // Añadir servidor remotamente vía controller -> debe aparecer en engine
      await controller.addServer(
        const ServerProfile(
          id: 'remote_db_3',
          name: 'BD Remota 03',
          host: '198.51.100.52',
        ),
      );
      expect(engine.findServer('remote_db_3'), isNotNull);

      // Crear y revocar token remoto
      final (newTok, plain) = await controller.createRemoteToken(
        name: 'Tablet NOC',
        role: RemoteServerRole.monitor,
      );
      expect(plain, startsWith('cucusys_mon_'));
      expect(controller.remoteTokens.any((t) => t.id == newTok.id), isTrue);

      await controller.revokeRemoteToken(newTok.id);
      expect(
        controller.remoteTokens.firstWhere((t) => t.id == newTok.id).revoked,
        isTrue,
      );
    });

    testWidgets('UI adapta permisos (oculta + Servidor en monitor) y muestra tokens en Ajustes para admin', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = CucuSysController(
        vault: VaultStorageService(customDirectory: clientDir.path),
      );
      addTearDown(controller.dispose);

      await tester.runAsync(() async {
        await controller.initialize(autoRefresh: false);
        await controller.activateMonitorMode(
          profile: RemoteServerProfile(
            id: 'prof_ui_mon',
            name: 'NOC Solo Lectura',
            serverUrl: serverUrl,
            token: monitorToken,
            roleHint: RemoteServerRole.monitor,
          ),
        );
        for (int i = 0; i < 30; i++) {
          if (controller.remoteConnectionState ==
              RemoteConnectionState.connected) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: HomeShell(controller: controller),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // En rol monitor (solo lectura), el botón "+ Servidor" NO debe existir
      expect(find.text('Servidor'), findsNothing);
      expect(find.textContaining('VPS Remoto 01'), findsWidgets);

      // Ahora cambiar a rol admin y abrir Ajustes -> pestaña Modo y Conexión
      await tester.runAsync(() async {
        await controller.activateMonitorMode(
          profile: RemoteServerProfile(
            id: 'prof_ui_adm',
            name: 'NOC Admin',
            serverUrl: serverUrl,
            token: adminToken,
            roleHint: RemoteServerRole.admin,
          ),
        );
        for (int i = 0; i < 30; i++) {
          if (controller.remoteConnectionState ==
                  RemoteConnectionState.connected &&
              controller.remoteTokens.isNotEmpty) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: SettingsView(
              controller: controller,
              initialTabIndex: 1, // Modo y Conexión
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Tokens de acceso del servidor remoto'), findsOneWidget);
      expect(find.text('Admin E2E'), findsOneWidget);
      expect(find.text('Monitor E2E'), findsOneWidget);
    });

    testWidgets('CucuSysWebApp renderiza pantalla de login NOC sin errores', (tester) async {
      await tester.pumpWidget(const CucuSysWebApp());
      await tester.pump();
      expect(find.text('CUCUSYS WEB'), findsOneWidget);
      expect(find.text('Conectar a la consola'), findsOneWidget);
    });
  });
}
