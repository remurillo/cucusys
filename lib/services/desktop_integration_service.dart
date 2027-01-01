import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';

class DesktopIntegrationService {
  DesktopIntegrationService({
    this.customAutostartDir,
    this.enablePlatformChannel = true,
  });

  final String? customAutostartDir;
  final bool enablePlatformChannel;

  static const _channel = MethodChannel('cucusys/window');

  File get autostartFile {
    if (customAutostartDir != null) {
      return File(p.join(customAutostartDir!, 'cucusys.desktop'));
    }
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    final home = Platform.environment['HOME'] ?? '/tmp';
    final base = (xdg != null && xdg.isNotEmpty) ? xdg : p.join(home, '.config');
    return File(p.join(base, 'autostart', 'cucusys.desktop'));
  }

  void registerCallbacks({required VoidCallback onTrayRefreshRequested}) {
    if (!enablePlatformChannel || !Platform.isLinux) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTrayRefreshRequested') {
        onTrayRefreshRequested();
      }
    });
  }

  Future<void> syncTitleBar(bool dark) async {
    if (!enablePlatformChannel || !Platform.isLinux) return;
    try {
      await _channel.invokeMethod<void>('setTitleBar', {
        'bg': dark ? '#080A0F' : '#F8FAFC',
        'fg': dark ? '#E2E8F0' : '#0F172A',
        'dark': dark,
      });
    } catch (_) {}
  }

  Future<void> applySettings(AppSettings settings) async {
    await syncAutostart(
      enabled: settings.startWithSystem,
      startupWindowMode: settings.startupWindowMode,
    );
    if (!enablePlatformChannel || !Platform.isLinux) return;
    try {
      await _channel.invokeMethod<void>(
        'setCloseToBackground',
        settings.closeToTray,
      );
      await _channel.invokeMethod<void>(
        'setStartupWindowMode',
        settings.startupWindowMode,
      );
    } catch (_) {}
  }

  Future<void> updateTrayStatus({
    required String status, // 'ok' | 'warn' | 'alert'
    required String tooltip,
    String label = '',
    int count = 0,
  }) async {
    if (!enablePlatformChannel || !Platform.isLinux) return;
    try {
      await _channel.invokeMethod<void>('setTrayStatus', {
        'status': status,
        'tooltip': tooltip,
        'label': label,
        'count': count,
      });
    } catch (_) {}
  }

  Future<void> sendDesktopNotification({
    required String title,
    required String body,
    bool urgent = false,
  }) async {
    if (!enablePlatformChannel || !Platform.isLinux) return;
    try {
      await _channel.invokeMethod<void>('sendNotification', {
        'title': title,
        'body': body,
        'urgent': urgent,
      });
    } catch (_) {}
  }

  Future<void> quitApp() async {
    if (!enablePlatformChannel || !Platform.isLinux) return;
    try {
      await _channel.invokeMethod<void>('quitApp');
    } catch (_) {}
  }

  /// Abre el selector nativo GTK/XDG para elegir un archivo `.json` a importar.
  Future<String?> pickJsonFile({
    String title = 'Seleccionar archivo JSON de CucuSys',
  }) async {
    if (!Platform.isLinux) return null;
    if (enablePlatformChannel) {
      try {
        final path = await _channel.invokeMethod<String>('pickFile', {
          'title': title,
          'filterName': 'Archivos JSON (*.json)',
          'pattern': '*.json',
        });
        return (path != null && path.trim().isNotEmpty) ? path.trim() : null;
      } on MissingPluginException {
        // Fallback a zenity/kdialog si el canal nativo no está registrado.
      } catch (_) {
        return null;
      }
    }
    return _fallbackPickFileViaCli(title: title, save: false);
  }

  /// Abre el selector nativo GTK/XDG para guardar un archivo `.json` exportado.
  Future<String?> saveJsonFile({
    String title = 'Guardar exportación JSON de CucuSys',
    String suggestedName = 'cucusys_servers_export.json',
  }) async {
    if (!Platform.isLinux) return null;
    if (enablePlatformChannel) {
      try {
        final path = await _channel.invokeMethod<String>('saveFile', {
          'title': title,
          'suggestedName': suggestedName,
          'filterName': 'Archivos JSON (*.json)',
          'pattern': '*.json',
        });
        return (path != null && path.trim().isNotEmpty) ? path.trim() : null;
      } on MissingPluginException {
        // Fallback a zenity/kdialog.
      } catch (_) {
        return null;
      }
    }
    return _fallbackPickFileViaCli(
      title: title,
      save: true,
      suggestedName: suggestedName,
    );
  }

  Future<String?> _fallbackPickFileViaCli({
    required String title,
    required bool save,
    String suggestedName = 'cucusys_servers_export.json',
  }) async {
    final home = Platform.environment['HOME'] ?? '/tmp';
    try {
      final args = save
          ? [
              '--file-selection',
              '--save',
              '--confirm-overwrite',
              '--title=$title',
              '--filename=${p.join(home, suggestedName)}',
              '--file-filter=Archivos JSON | *.json',
            ]
          : [
              '--file-selection',
              '--title=$title',
              '--filename=$home/',
              '--file-filter=Archivos JSON | *.json',
              '--file-filter=Todos los archivos | *',
            ];
      final res = await Process.run('zenity', args);
      if (res.exitCode == 0) {
        final out = (res.stdout as String).trim();
        if (out.isNotEmpty) return out;
      }
    } catch (_) {}
    return null;
  }

  /// Crea o elimina ~/.config/autostart/cucusys.desktop según la preferencia del usuario.
  Future<void> syncAutostart({
    required bool enabled,
    required String startupWindowMode,
  }) async {
    if (!Platform.isLinux) return;
    final file = autostartFile;
    if (!enabled) {
      if (await file.exists()) {
        await file.delete();
      }
      return;
    }

    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }

    final installedBin = File('/usr/bin/cucusys');
    final execBin = await installedBin.exists()
        ? '/usr/bin/cucusys'
        : Platform.resolvedExecutable;

    final flag = switch (startupWindowMode) {
      'minimized' => ' --minimized',
      'maximized' => ' --maximized',
      'normal' => ' --normal',
      _ => '',
    };

    final desktopContent = '''[Desktop Entry]
Type=Application
Version=1.0
Name=CucuSys
Comment=Consola modular para administración de servidores Linux
Exec=$execBin$flag
Icon=cucusys
Terminal=false
Categories=System;Network;Monitor;
StartupNotify=false
X-GNOME-Autostart-enabled=true
''';
    await file.writeAsString(desktopContent);
  }
}
