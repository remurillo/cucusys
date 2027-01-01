import 'dart:convert';
import 'dart:io';

import 'package:cucusys/main.dart';
import 'package:cucusys/models/app_mode_models.dart';
import 'package:cucusys/models/app_settings.dart';
import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/remote_server_probe_service.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/dialogs/help_center_dialog.dart';
import 'package:cucusys/ui/screens/mode_selector_screen.dart';
import 'package:cucusys/ui/screens/settings_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Etapa 3.1 — Selector de modo (Local / Monitor / Servidor)', () {
    test('RemoteServerProbeService verifica 200 OK (rol + versión) y rechaza 401', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) {
        final auth = req.headers.value(HttpHeaders.authorizationHeader);
        if (req.uri.path == '/api/v1/auth/me' && auth == 'Bearer valid-admin-tok') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'version': '1.2.0', 'role': 'admin'}))
            ..close();
        } else {
          req.response
            ..statusCode = 401
            ..write('Unauthorized')
            ..close();
        }
      });

      const probe = RemoteServerProbeService();
      final ok = await probe.probeServer(
        serverUrl: 'http://127.0.0.1:${server.port}/',
        token: 'valid-admin-tok',
      );
      expect(ok.isReady, isTrue);
      expect(ok.role, RemoteServerRole.admin);
      expect(ok.serverVersion, '1.2.0');

      final bad = await probe.probeServer(
        serverUrl: 'http://127.0.0.1:${server.port}',
        token: 'wrong-token',
      );
      expect(bad.reachable, isTrue);
      expect(bad.authenticated, isFalse);
      expect(bad.statusCode, 401);

      final invalidUrl = await probe.probeServer(
        serverUrl: 'not-a-url',
        token: 'tok',
      );
      expect(invalidUrl.reachable, isFalse);
      expect(invalidUrl.message, contains('URL no válida'));
    });

    test('persiste AppModeConfig y tokens remotos cifrados en vault.enc y respeta rememberChoice', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_mode_v_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      final ctrl1 = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(ctrl1.dispose);
      await ctrl1.initialize(autoRefresh: false);

      // Instalación nueva -> debe pedir seleccionar modo
      expect(ctrl1.needsModeSelection, isTrue);

      const profile = RemoteServerProfile(
        id: 'rem_1',
        name: 'NOC Principal',
        serverUrl: 'https://noc.ejemplo.es/',
        token: 'cucusys_tok_super_secreto_123',
        roleHint: RemoteServerRole.monitor,
      );
      await ctrl1.activateMonitorMode(profile: profile, rememberChoice: true);
      expect(ctrl1.needsModeSelection, isFalse);
      expect(ctrl1.isMonitorMode, isTrue);
      expect(ctrl1.activeRemoteProfile?.serverUrl, 'https://noc.ejemplo.es');

      // El token nunca queda en claro en vault.enc
      final rawVault = await vault.vaultFile.readAsString();
      expect(rawVault.contains('cucusys_tok_super_secreto_123'), isFalse);

      // Al reabrir con rememberChoice=true -> entra directo en Modo Monitor sin pedir selector
      final ctrl2 = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(ctrl2.dispose);
      await ctrl2.initialize(autoRefresh: false);
      expect(ctrl2.needsModeSelection, isFalse);
      expect(ctrl2.isMonitorMode, isTrue);
      expect(ctrl2.activeRemoteProfile?.token, 'cucusys_tok_super_secreto_123');

      // Si desactiva rememberChoice -> al reiniciar vuelve a mostrar el selector
      await ctrl2.setRememberModeChoice(false);
      final ctrl3 = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(ctrl3.dispose);
      await ctrl3.initialize(autoRefresh: false);
      expect(ctrl3.needsModeSelection, isTrue);
    });

    testWidgets('muestra ModeSelectorScreen al inicio, abre guía Servidor, conecta Monitor y permite alternar desde Ajustes', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_mode_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final controller = CucuSysController(
        vault: VaultStorageService(customDirectory: tempDir.path),
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
        remoteProbe: RemoteServerProbeService(
          probeOverride: ({
            required serverUrl,
            required token,
            allowInsecureTls = false,
          }) async {
            return const RemoteProbeResult(
              reachable: true,
              authenticated: true,
              serverVersion: '1.2.0',
              role: RemoteServerRole.admin,
              statusCode: 200,
              latencyMs: 12,
              message: 'Conectado a cucusys-server v1.2.0 (Administrador) en 12 ms.',
            );
          },
        ),
      );
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize(autoRefresh: false));

      await tester.pumpWidget(CucuSysApp(controller: controller));
      await tester.pump();

      // 1. Muestra las 3 opciones al arrancar por primera vez
      expect(find.byType(ModeSelectorScreen), findsOneWidget);
      expect(find.text('¿Cómo quieres usar CucuSys?'), findsOneWidget);
      expect(find.text('Modo Local'), findsOneWidget);
      expect(find.text('Modo Monitor'), findsOneWidget);
      expect(find.text('¿Buscas el Modo Servidor?'), findsOneWidget);

      // 2. Abrir guía rápida del Modo Servidor
      await tester.tap(find.text('Ver guía de instalación'));
      await tester.pumpAndSettle();
      expect(find.byType(ServerModeGuideDialog), findsOneWidget);
      expect(find.textContaining('cucusys-server init'), findsAtLeastNWidgets(1));
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();

      // 3. Configurar Modo Monitor, probar conexión y entrar
      await tester.tap(find.text('Configurar Modo Monitor'));
      await tester.pumpAndSettle();
      expect(find.text('Conectar a CucuSys Servidor (Modo Monitor)'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre del perfil'),
        'NOC Oficina',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'URL de CucuSys Servidor *'),
        'https://noc.ejemplo.es',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Token de acceso (monitor o admin) *'),
        'tok_demo_admin',
      );

      await tester.ensureVisible(find.text('Probar conexión'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Probar conexión'));
      await tester.pumpAndSettle();
      expect(find.textContaining('cucusys-server v1.2.0 (Administrador)'), findsOneWidget);

      await tester.ensureVisible(find.text('Conectar en Modo Monitor'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Conectar en Modo Monitor'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
      await tester.pumpAndSettle();

      // 4. Ya dentro de HomeShell en Modo Monitor con banner y chip Monitor
      expect(find.byType(ModeSelectorScreen), findsNothing);
      expect(controller.isMonitorMode, isTrue);
      expect(find.textContaining('Modo Monitor · NOC Oficina'), findsOneWidget);

      // 5. Desde SettingsView → pestaña Modo y Conexión se ven los perfiles y se puede pasar a Local
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: SettingsView(controller: controller, initialTabIndex: 1),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Modo de operación actual: Modo Monitor'), findsOneWidget);
      expect(find.text('NOC Oficina'), findsOneWidget);

      await tester.tap(find.text('Cambiar a Modo Local'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
      expect(controller.isLocalMode, isTrue);

      // 6. Centro de Ayuda incluye la documentación de los 3 modos
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: HelpCenterDialog(controller: controller)),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'cucusys-server');
      await tester.pump();
      expect(
        find.text('Modos de CucuSys: Local, Monitor y Servidor'),
        findsAtLeastNWidgets(1),
      );
    });

    test('bóveda existente sin modeConfig migra a Modo Local sin bloquear al usuario', () async {
      final tempDir = await Directory.systemTemp.createTemp('cucusys_legacy_mode_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final vault = VaultStorageService(customDirectory: tempDir.path);
      await vault.saveVault(
        const VaultData(
          servers: [],
          settings: AppSettings(),
          modeConfig: AppModeConfig(
            configured: true,
            mode: AppOperationMode.local,
            rememberChoice: true,
          ),
        ),
      );

      final ctrl = CucuSysController(
        vault: vault,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(ctrl.dispose);
      await ctrl.initialize(autoRefresh: false);

      expect(ctrl.needsModeSelection, isFalse);
      expect(ctrl.isLocalMode, isTrue);
    });
  });
}
