import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

class AboutCucuSysDialog extends StatelessWidget {
  const AboutCucuSysDialog({super.key, required this.controller});

  static const String appVersion = '1.1.8';
  static const String cucuUrl = 'https://cucusoftware.com/';
  static const String webUrl = 'https://cucusoftware.com/sys/';
  static const String helpUrl = 'https://cucusoftware.com/sys/ayuda';
  static const String githubUrl = 'https://github.com/remurillo/cucusys';
  static const String forumUrl = 'https://foro.cucusoftware.com/';

  static Future<void> openExternalUrl(BuildContext context, String url) async {
    try {
      await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: url));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Enlace copiado al portapapeles: $url')),
      );
    }
  }

  static void showFullLicenses(BuildContext context) {
    showLicensePage(
      context: context,
      applicationName: 'CucuSys',
      applicationVersion: appVersion,
      applicationIcon: Padding(
        padding: const EdgeInsets.all(8),
        child: Image.asset(
          'assets/icons/cucusys.png',
          width: 48,
          height: 48,
        ),
      ),
      applicationLegalese:
          'CucuSys · Software libre bajo licencia GNU GPLv3 (GPL-3.0-only)\n'
          'Copyright © 2026 Robert Eduardo Murillo Orellana (Cucu Software)\n'
          'https://cucusoftware.com/sys/\n'
          'Incluye licencias de paquetes Dart/Flutter de código abierto.',
    );
  }

  final CucuSysController controller;

  static const List<(String name, String version, String license, String purpose)>
      dartDependencies = [
    ('Flutter & Dart SDK', '3.50 / 3.14', 'BSD-3-Clause', 'Framework de interfaz de escritorio Linux y runtime AOT'),
    ('dartssh2', '4.3.0', 'MIT', 'Cliente nativo SSH/SFTP en Dart'),
    ('cryptography', '2.9.0', 'Apache-2.0', 'Cifrado local de la bóveda (AES-256-GCM + PBKDF2)'),
    ('path', '1.9.1', 'BSD-3-Clause', 'Manejo de rutas locales y POSIX remotas'),
    ('cupertino_icons', '1.0.9', 'MIT', 'Iconos complementarios'),
    ('pointycastle / pinenacl', '4.0.0 / 0.6.0', 'MIT', 'Primitivas criptográficas SSH (transitiva de dartssh2)'),
    ('asn1lib', '1.6.9', 'BSD-2-Clause', 'Decodificación ASN.1 de claves SSH'),
    ('crypto', '3.0.8', 'BSD-3-Clause', 'Funciones hash criptográficas'),
  ];

  static const List<(String name, String license, String purpose)>
      externalTools = [
    ('GTK 3 (libgtk-3)', 'LGPL-2.1+', 'Ventana nativa, barra de título oscura e iconos en Linux'),
    ('OpenSSH (ssh / scp)', 'OpenSSH (BSD/ISC)', 'Modo ssh-agent, ControlMaster y terminales SSH interactivas'),
    ('xdg-utils (xdg-open)', 'MIT', 'Apertura de rutas sftp:// en el gestor de archivos del sistema'),
    (
      'Logstalgia (opcional)',
      'GPL-3.0',
      'Lanzador externo opcional si está instalado en tu sistema. El módulo Tráfico Live integrado está escrito desde cero en Dart/Flutter sin código de Logstalgia.'
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final modules = controller.moduleRegistry.allModules;

    return AlertDialog(
      title: Row(
        children: [
          Image.asset(
            'assets/icons/cucusys.png',
            width: 36,
            height: 36,
            filterQuality: FilterQuality.medium,
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Acerca de CucuSys',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
                Text(
                  'Versión $appVersion · Consola modular Linux NOC · GNU GPLv3',
                  style: TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 680,
        height: 460,
        child: DefaultTabController(
          length: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const TabBar(
                tabs: [
                  Tab(text: 'Información y Módulos'),
                  Tab(text: 'Terceros y Licencias'),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: TabBarView(
                  children: [
                    // Pestaña 1: General + Módulos integrados
                    SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CucuSys es una aplicación de escritorio nativa para Linux que permite gestionar y monitorizar servidores Linux de forma universal por SSH/SFTP sin instalar agentes remotos.',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: const [
                              Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(Icons.lock_outline, size: 15),
                                label: Text('Bóveda AES-256-GCM'),
                              ),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(Icons.hub_outlined, size: 15),
                                label: Text('Topología NOC'),
                              ),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(Icons.bolt, size: 15),
                                label: Text('SSH ControlMaster'),
                              ),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(Icons.notifications_paused_outlined, size: 15),
                                label: Text('Alertas reconocibles'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: NocPalette.cyan.withValues(alpha: 0.28),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      'Un programa de ',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(6),
                                      onTap: () =>
                                          openExternalUrl(context, cucuUrl),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 2,
                                          vertical: 1,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'cucusoftware.com',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: NocPalette.cyan,
                                                decoration:
                                                    TextDecoration.underline,
                                                decorationColor:
                                                    NocPalette.cyan,
                                              ),
                                            ),
                                            SizedBox(width: 4),
                                            Icon(
                                              Icons.open_in_new,
                                              size: 13,
                                              color: NocPalette.cyan,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Copyright © 2026 Robert Eduardo Murillo Orellana (Cucu Software) · GNU GPLv3 · Sin anuncios ni telemetría.',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: Colors.white70,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          openExternalUrl(context, cucuUrl),
                                      icon: const Icon(Icons.apps_rounded,
                                          size: 15),
                                      label: const Text('cucusoftware.com'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          openExternalUrl(context, webUrl),
                                      icon: const Icon(Icons.language, size: 15),
                                      label: const Text('Web de CucuSys'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          openExternalUrl(context, helpUrl),
                                      icon: const Icon(Icons.help_outline,
                                          size: 15),
                                      label: const Text('Ayuda online'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          openExternalUrl(context, githubUrl),
                                      icon: const Icon(Icons.code, size: 15),
                                      label: const Text('GitHub (GPLv3)'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          openExternalUrl(context, forumUrl),
                                      icon: const Icon(Icons.forum_outlined,
                                          size: 15),
                                      label: const Text('Foro'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Módulos acoplables registrados (${modules.length})',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          for (final mod in modules)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(mod.icon, size: 16, color: mod.accentColor),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: RichText(
                                      text: TextSpan(
                                        style: Theme.of(context).textTheme.bodySmall,
                                        children: [
                                          TextSpan(
                                            text: '${mod.name} ',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          TextSpan(text: '— ${mod.description}'),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Pestaña 2: Terceros y Licencias
                    SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Paquetes Dart / Flutter integrados',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 6),
                          for (final dep in dartDependencies)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: NocPalette.blue.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      dep.$3,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: NocPalette.cyan,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${dep.$1} (${dep.$2}) — ${dep.$4}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const Divider(height: 20),
                          Text(
                            'Herramientas del sistema y aplicaciones externas (opcionales)',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 6),
                          for (final ext in externalTools)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: NocPalette.amber.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      ext.$2,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: NocPalette.amber,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${ext.$1} — ${ext.$3}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 8),
                          Text(
                            'Nota: Servicios remotos gestionados por SSH (systemd, Nginx, Apache, Certbot, Postfix/Dovecot, Fail2Ban, WireGuard, Docker…) se ejecutan en tus propios servidores y no están embebidos en CucuSys. Todos los nombres y marcas mencionadas pertenecen a sus respectivos propietarios; CucuSys es un proyecto independiente sin afiliación oficial con ellos.',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        OutlinedButton.icon(
          onPressed: () => showFullLicenses(context),
          icon: const Icon(Icons.gavel_outlined, size: 17),
          label: const Text('Ver licencias completas'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}
