import 'package:flutter/material.dart';

import '../core/module_types.dart';
import '../models/server_profile.dart';
import '../services/ssh_executor.dart';

export '../core/module_types.dart';

class ModuleActionContext {
  const ModuleActionContext({
    required this.runCommand,
    required this.controlService,
    required this.showLogs,
    required this.refreshModule,
    required this.notify,
    this.openFullscreen,
    this.openFullscreenTarget,
    this.openModule,
    this.installFail2Ban,
    this.readFail2BanJailConfig,
    this.updateFail2BanJailConfig,
    this.installUnattendedUpgrades,
    this.acknowledgeAlert,
  });

  final Future<CommandResult> Function(String command, {bool withSudo})
      runCommand;
  final Future<CommandResult> Function(String unit, String action)
      controlService;
  final void Function(String title, Future<String> Function() loader) showLogs;
  final Future<void> Function() refreshModule;
  final void Function(String message, {bool isError}) notify;
  final VoidCallback? openFullscreen;
  final void Function(String target)? openFullscreenTarget;
  final void Function(String moduleId)? openModule;
  final Future<CommandResult> Function({String extraIgnoreIps})?
      installFail2Ban;
  final Future<Map<String, dynamic>> Function(String jail)?
      readFail2BanJailConfig;
  final Future<CommandResult> Function({
    required String jail,
    required int maxretry,
    required String findtime,
    required String bantime,
    String? ignoreip,
  })? updateFail2BanJailConfig;
  final Future<CommandResult> Function()? installUnattendedUpgrades;
  final Future<void> Function(String alertKey, String alertTitle)?
      acknowledgeAlert;
}

/// Contrato base para cualquier módulo extensible de CucuSys.
abstract class CucuSysModule {
  const CucuSysModule();

  String get id;
  String get name;
  String get description;
  String get category;
  IconData get icon;
  Color get accentColor;

  /// Guía breve mostrada automáticamente en el Centro de Ayuda de CucuSys.
  /// Cualquier módulo futuro aparece en la ayuda sin configuración adicional.
  String get helpGuide =>
      'Módulo de categoría $category. $description.\n\n'
      '• Se detecta automáticamente al escanear el servidor (o puede activarse/desactivarse manualmente en Servidor → Módulos → Configurar módulos).\n'
      '• Puedes expandirlo a pantalla completa con el botón de expandir para gestionar todos los servidores donde esté instalado.';

  Future<ModuleInspectionResult> inspect(ServerProfile server, SshExecutor ssh);

  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  );
}
