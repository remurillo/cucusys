import 'dart:async';
import 'dart:io';

import 'package:cucusys/models/server_profile.dart';
import 'package:cucusys/modules/builtins/logstalgia_module.dart';
import 'package:cucusys/services/desktop_integration_service.dart';
import 'package:cucusys/services/ssh_executor.dart';
import 'package:cucusys/services/vault_storage_service.dart';
import 'package:cucusys/state/cucusys_controller.dart';
import 'package:cucusys/ui/screens/logstalgia_live_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeLogSshExecutor extends SshExecutor {
  final List<String> streamedCommands = [];
  final List<String> runCommands = [];
  final Map<String, StreamController<String>> _controllers = {};
  String inspectOutput = '';
  String browseOutput = '';

  @override
  Future<CommandResult> runCommand(
    ServerProfile server,
    String command, {
    bool withSudo = false,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    runCommands.add(command);
    if (command.contains('_parse_nginx')) {
      return CommandResult(
        stdout: inspectOutput,
        stderr: '',
        exitCode: 0,
        latencyMs: 5,
      );
    }
    return CommandResult(
      stdout: browseOutput,
      stderr: '',
      exitCode: 0,
      latencyMs: 5,
    );
  }

  @override
  Stream<String> streamCommand(
    ServerProfile server,
    String command, {
    bool withSudo = false,
  }) {
    streamedCommands.add(command);
    final ctrl = StreamController<String>();
    _controllers[command] = ctrl;
    return ctrl.stream;
  }

  void emitLine(String line) {
    if (streamedCommands.isEmpty) return;
    final ctrl = _controllers[streamedCommands.last];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(line);
    }
  }

  @override
  Future<bool> isLocalBinaryAvailable(String binary) async => false;

  void closeAll() {
    for (final c in _controllers.values) {
      if (!c.isClosed) c.close();
    }
  }
}

void main() {
  group('LogstalgiaModule descubrimiento de subdominios y parseo', () {
    test('parseOutput combina VHOST de Nginx/Apache, escaneo de directorios y formato legacy', () {
      final result = LogstalgiaModule.parseOutput('''
VHOST|nginx|/var/log/nginx/access.log|_
VHOST|nginx|/var/log/nginx/api.midominio.com.log|api.midominio.com www.api.midominio.com
VHOST|nginx|/var/log/nginx/api.midominio.com.log|api.midominio.com
VHOST|nginx|/var/www/blog/logs/access.log|blog.midominio.com
VHOST|apache|/var/log/apache2/panel.midominio.com.log|panel.midominio.com
LOG|nginx|/var/log/nginx/access.log
LOG|nginx|/var/log/nginx/api.midominio.com.log
LOG|nginx|/var/log/nginx/sin-vhost.midominio.com.log
LOG|mail|/var/log/mail.log
LOG:/var/log/fail2ban.log
''');

      expect(result.detected, isTrue);
      final data = result.data as LogstalgiaData;

      // 7 rutas únicas sin duplicados (5 web + correo + fail2ban)
      expect(data.availableLogs.length, 7);
      expect(data.sources.length, 7);
      expect(data.webSources.length, 5);

      // El log por defecto de Nginx va primero
      expect(data.sources.first.path, '/var/log/nginx/access.log');
      expect(data.sources.first.isDefaultWebLog, isTrue);

      // Subdominio api fusionó sus server_name sin duplicar
      final api = data.sourceForPath('/var/log/nginx/api.midominio.com.log')!;
      expect(api.source, 'nginx');
      expect(api.domains, ['api.midominio.com', 'www.api.midominio.com']);
      expect(api.displayTitle, 'api.midominio.com, www.api.midominio.com');
      expect(api.shortTag, 'api.midominio.com');

      // Log fuera de /var/log/nginx descubierto vía access_log en vhost
      final blog = data.sourceForPath('/var/www/blog/logs/access.log')!;
      expect(blog.domains, ['blog.midominio.com']);
      expect(blog.isWebLog, isTrue);

      // Log detectado por escaneo de directorio aunque no contenga "access"
      final extra = data.sourceForPath('/var/log/nginx/sin-vhost.midominio.com.log')!;
      expect(extra.source, 'nginx');
      expect(extra.shortTag, 'sin-vhost.midominio.com');

      // Correo y Fail2Ban al final
      expect(data.sourceForPath('/var/log/mail.log')!.source, 'mail');
      expect(data.sourceForPath('/var/log/fail2ban.log')!.source, 'fail2ban');
    });

    test('LogTrafficEvent.tryParse soporta vhost con/sin puerto, IPv6 y JSON de Caddy', () {
      final vhostWithPort = LogTrafficEvent.tryParse(
        'api.midominio.com:443 198.51.100.12 - - [21/Dec/2026:10:00:00 +0100] "POST /v1/users/list?p=1 HTTP/2.0" 201 842 "-" "curl/8"',
      );
      expect(vhostWithPort, isNotNull);
      expect(vhostWithPort!.vhost, 'api.midominio.com');
      expect(vhostWithPort.sourceIp, '198.51.100.12');
      expect(vhostWithPort.method, 'POST');
      expect(vhostWithPort.targetPath, '/v1/users');
      expect(vhostWithPort.statusCode, 201);

      final vhostNoPort = LogTrafficEvent.tryParse(
        'blog.midominio.com 2001:db8::42 - - [21/Dec/2026:10:00:01 +0100] "GET /posts/hola HTTP/2.0" 200 1200',
      );
      expect(vhostNoPort, isNotNull);
      expect(vhostNoPort!.vhost, 'blog.midominio.com');
      expect(vhostNoPort.sourceIp, '2001:db8::42');
      expect(vhostNoPort.targetPath, '/posts/hola');

      final caddyJson = LogTrafficEvent.tryParse(
        '{"request":{"remote_ip":"203.0.113.9","host":"app.midominio.com","method":"GET","uri":"/dashboard/stats?x=1"},"status":200,"size":4096}',
      );
      expect(caddyJson, isNotNull);
      expect(caddyJson!.vhost, 'app.midominio.com');
      expect(caddyJson.sourceIp, '203.0.113.9');
      expect(caddyJson.targetPath, '/dashboard/stats');
      expect(caddyJson.statusCode, 200);
    });
  });

  group('LogstalgiaLiveView selector de subdominios y rutas personalizadas', () {
    testWidgets('muestra logs de subdominios, opción combinada y diálogo de log personalizado', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('cucusys_logstalgia_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final fakeSsh = _FakeLogSshExecutor()
        ..inspectOutput = '''
VHOST|nginx|/var/log/nginx/access.log|_
VHOST|nginx|/var/log/nginx/api.midominio.com.log|api.midominio.com
VHOST|nginx|/var/log/nginx/panel.midominio.com.log|panel.midominio.com
LOG|fail2ban|/var/log/fail2ban.log
'''
        ..browseOutput = '''
/var/log/nginx/access.log
/var/log/nginx/custom-sub.midominio.com.log
''';
      addTearDown(fakeSsh.closeAll);

      final controller = CucuSysController(
        vault: VaultStorageService(customDirectory: tempDir.path),
        ssh: fakeSsh,
        desktop: DesktopIntegrationService(
          customAutostartDir: tempDir.path,
          enablePlatformChannel: false,
        ),
      );
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      const srv = ServerProfile(
        id: 'srv-web',
        name: 'VPS Web',
        host: '198.51.100.10',
        username: 'root',
        authMethod: AuthMethod.sshAgent,
      );
      await tester.runAsync(() => controller.addServer(srv));
      await tester.runAsync(() => controller.refreshSingleModule(srv.id, 'logstalgia'));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LogstalgiaLiveView(
              controller: controller,
              initialServerId: srv.id,
              onBack: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Inicialmente hace streaming del log por defecto
      expect(
        fakeSsh.streamedCommands.last,
        contains('/var/log/nginx/access.log'),
      );

      // Abrir el desplegable de logs remotos y verificar los subdominios + opción combinada
      await tester.tap(find.byType(DropdownButton<String>).last);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Todos los logs web (3)'), findsWidgets);
      expect(find.text('api.midominio.com'), findsWidgets);
      expect(find.text('panel.midominio.com'), findsWidgets);

      // Seleccionar el subdominio api.midominio.com
      await tester.tap(find.text('api.midominio.com').last);
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        fakeSsh.streamedCommands.last,
        contains('/var/log/nginx/api.midominio.com.log'),
      );

      // Seleccionar "Todos los logs web (3)" y comprobar tail multi-archivo + prefijo [subdominio]
      await tester.tap(find.byType(DropdownButton<String>).last);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Todos los logs web (3)').last);
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        fakeSsh.streamedCommands.last,
        allOf(
          contains('/var/log/nginx/access.log'),
          contains('/var/log/nginx/api.midominio.com.log'),
          contains('/var/log/nginx/panel.midominio.com.log'),
        ),
      );

      fakeSsh.emitLine('==> /var/log/nginx/panel.midominio.com.log <==');
      fakeSsh.emitLine(
        '198.51.100.77 - - [21/Dec/2026:10:05:00 +0100] "GET /login HTTP/2.0" 200 512',
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.textContaining('[panel.midominio.com] /login'), findsWidgets);

      // Abrir el diálogo de log personalizado y explorar /var/log/nginx
      await tester.tap(find.byTooltip('Elegir otro log o ruta personalizada'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Elegir o añadir log remoto'), findsOneWidget);

      await tester.tap(find.text('/var/log/nginx'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('/var/log/nginx/custom-sub.midominio.com.log'), findsOneWidget);

      await tester.tap(find.text('/var/log/nginx/custom-sub.midominio.com.log'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        fakeSsh.streamedCommands.last,
        contains('/var/log/nginx/custom-sub.midominio.com.log'),
      );
    });
  });
}
