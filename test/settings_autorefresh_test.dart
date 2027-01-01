import 'dart:io';

import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/screens/home_shell.dart';
import 'package:cucusys/ui/screens/settings_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('SettingsView permite auto-refresco en minutos y valor personalizado', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('cucusys_settings_refresh_');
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
    await tester.runAsync(() => controller.initialize(autoRefresh: false));

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: SettingsView(controller: controller)),
      ),
    );
    await tester.pump();

    // Elegir preset "Cada 5 minutos"
    await tester.tap(find.byType(DropdownButton<int>).first);
    await tester.pumpAndSettle();
    expect(find.text('Cada 5 minutos'), findsWidgets);
    expect(find.text('Cada 15 minutos'), findsWidgets);
    expect(find.text('Cada 1 hora'), findsWidgets);
    expect(find.text('Personalizado…'), findsWidgets);

    await tester.tap(find.text('Cada 5 minutos').last);
    await tester.pumpAndSettle();
    expect(controller.settings.autoRefreshSeconds, 300);

    // Cambiar a "Personalizado…" y poner 7 minutos -> 420s
    await tester.tap(find.byType(DropdownButton<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personalizado…').last);
    await tester.pumpAndSettle();

    expect(find.text('Intervalo personalizado'), findsOneWidget);
    final customField = find.widgetWithText(TextField, 'Intervalo personalizado');
    await tester.enterText(customField, '7');
    await tester.pumpAndSettle();
    expect(controller.settings.autoRefreshSeconds, 420);

    // Cambiar unidad a Segundos y poner 45 -> 45s
    await tester.tap(find.text('Minutos').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Segundos').last);
    await tester.pumpAndSettle();
    await tester.enterText(customField, '45');
    await tester.pumpAndSettle();
    expect(controller.settings.autoRefreshSeconds, 45);
  });

  testWidgets('HomeShell abre Ajustes integrado con pestañas sin ventana flotante y permite volver', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('cucusys_settings_tabs_');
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
    await tester.runAsync(() => controller.initialize(autoRefresh: false));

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

    // Ir a Panel y luego abrir Ajustes desde la barra superior
    await tester.tap(find.text('Panel'));
    await tester.pump();
    expect(controller.activeView, WorkspaceView.dashboard);

    await tester.ensureVisible(find.byTooltip('Ajustes'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajustes'));
    await tester.pump();

    expect(controller.activeView, WorkspaceView.settings);
    expect(find.byType(SettingsView), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Ajustes de CucuSys'), findsOneWidget);

    // Recorrer las 5 pestañas integradas
    expect(find.text('Apariencia y terminal'), findsOneWidget);

    await tester.tap(find.text('Monitorización'));
    await tester.pumpAndSettle();
    expect(find.text('Umbrales globales de CPU y SWAP'), findsOneWidget);
    expect(find.text('Discos, Inodos y Anti-flapping'), findsOneWidget);

    await tester.tap(find.text('Alertas y Updates'));
    await tester.pumpAndSettle();
    expect(find.text('Alertas de actualizaciones del sistema'), findsOneWidget);
    expect(find.text('Notificaciones de escritorio y canales externos'), findsOneWidget);

    await tester.tap(find.text('Seguridad'));
    await tester.pumpAndSettle();
    expect(find.text('Seguridad y bóveda local (AES-256-GCM)'), findsOneWidget);

    await tester.tap(find.text('Importar / Exportar'));
    await tester.pumpAndSettle();
    expect(find.text('Importar desde SSH y exportar perfiles'), findsOneWidget);
    expect(find.text('Importar perfiles desde JSON'), findsOneWidget);

    // Volver restaura la vista previa (Panel)
    await tester.tap(find.byTooltip('Volver'));
    await tester.pump();
    expect(controller.activeView, WorkspaceView.dashboard);
    expect(find.byType(SettingsView), findsNothing);
  });
}
