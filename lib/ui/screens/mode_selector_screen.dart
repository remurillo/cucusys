import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/app_mode_models.dart';
import '../../models/server_profile.dart';
import '../../services/remote_server_probe_service.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

/// Asistente inicial y selector de modo de operación de CucuSys:
/// - **Modo Local**: gestión directa desde este equipo (bóveda y SSH locales).
/// - **Modo Monitor**: conexión a una instancia remota de `cucusys-server`.
/// - **Guía Modo Servidor**: información rápida de despliegue de `cucusys-server` en Linux.
class ModeSelectorScreen extends StatefulWidget {
  const ModeSelectorScreen({
    super.key,
    required this.controller,
  });

  final CucuSysController controller;

  @override
  State<ModeSelectorScreen> createState() => _ModeSelectorScreenState();
}

class _ModeSelectorScreenState extends State<ModeSelectorScreen> {
  final _nameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();

  bool _rememberChoice = true;
  bool _showMonitorForm = false;
  bool _obscureToken = true;
  bool _allowInsecureTls = false;
  bool _testingConnection = false;
  bool _submitting = false;
  String? _editingProfileId;
  RemoteProbeResult? _lastProbe;
  String? _formError;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.modeConfig;
    _rememberChoice = cfg.rememberChoice;
    final active = cfg.activeRemoteProfile;
    if (active != null) {
      _loadProfileIntoForm(active);
    }
    if (cfg.configured && cfg.mode == AppOperationMode.monitor) {
      _showMonitorForm = true;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  void _loadProfileIntoForm(RemoteServerProfile profile) {
    _editingProfileId = profile.id;
    _nameCtrl.text = profile.name;
    _urlCtrl.text = profile.serverUrl;
    _tokenCtrl.text = profile.token;
    _allowInsecureTls = profile.allowInsecureTls;
    _lastProbe = null;
    _formError = null;
  }

  void _clearMonitorForm() {
    setState(() {
      _editingProfileId = null;
      _nameCtrl.clear();
      _urlCtrl.clear();
      _tokenCtrl.clear();
      _allowInsecureTls = false;
      _lastProbe = null;
      _formError = null;
    });
  }

  Future<void> _enterLocalMode() async {
    setState(() => _submitting = true);
    try {
      await widget.controller.activateLocalMode(
        rememberChoice: _rememberChoice,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _probeConnection() async {
    setState(() {
      _testingConnection = true;
      _formError = null;
      _lastProbe = null;
    });
    try {
      final result = await widget.controller.probeRemoteServer(
        serverUrl: _urlCtrl.text,
        token: _tokenCtrl.text,
        allowInsecureTls: _allowInsecureTls,
      );
      if (mounted) {
        setState(() => _lastProbe = result);
      }
    } finally {
      if (mounted) setState(() => _testingConnection = false);
    }
  }

  Future<void> _connectMonitorMode() async {
    final normalizedUrl = RemoteServerProfile.normalizeUrl(_urlCtrl.text);
    final uri = Uri.tryParse(normalizedUrl);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      setState(() {
        _formError =
            'Introduce una URL válida (ej. https://noc.tudominio.es o http://127.0.0.1:8790).';
      });
      return;
    }
    final token = _tokenCtrl.text.trim();
    if (token.isEmpty) {
      setState(() {
        _formError = 'Introduce el token de acceso generado en cucusys-server.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _formError = null;
    });
    try {
      final profile = RemoteServerProfile(
        id: _editingProfileId ?? generateId('remote'),
        name: _nameCtrl.text.trim().isEmpty
            ? uri.host
            : _nameCtrl.text.trim(),
        serverUrl: normalizedUrl,
        token: token,
        roleHint: _lastProbe?.role ?? RemoteServerRole.unknown,
        allowInsecureTls: _allowInsecureTls,
        lastConnectedAt: _lastProbe?.isReady == true ? DateTime.now() : null,
      );
      await widget.controller.activateMonitorMode(
        profile: profile,
        rememberChoice: _rememberChoice,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _openServerGuide() {
    showDialog<void>(
      context: context,
      builder: (_) => const ServerModeGuideDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canDismiss = widget.controller.modeConfig.configured;
    final savedProfiles = widget.controller.remoteServerProfiles;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: NocBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Cabecera superior
                    Row(
                      children: [
                        Image.asset(
                          'assets/icons/cucusys.png',
                          width: 44,
                          height: 44,
                          filterQuality: FilterQuality.medium,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '¿Cómo quieres usar CucuSys?',
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Elige el modo de inicio. Podrás cambiar entre Modo Local y Modo Monitor o alternar perfiles de servidor en cualquier momento desde Ajustes.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (canDismiss) ...[
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            onPressed: _submitting
                                ? null
                                : widget.controller.dismissModeSelector,
                            icon: const Icon(Icons.close, size: 17),
                            label: const Text('Volver'),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 22),

                    // Tarjetas de los 3 modos
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 860;
                        final cards = [
                          _ModeOptionCard(
                            icon: Icons.computer_outlined,
                            accent: NocPalette.green,
                            badge: 'Escritorio · Sin servidor',
                            title: 'Modo Local',
                            description:
                                'Todo funciona directamente en este equipo: bóveda local cifrada AES-256-GCM, conexiones SSH/SFTP directas, alertas y consola.',
                            highlights: const [
                              'Sin dependencias ni servicios externos',
                              'Claves SSH y bóveda locales en este PC',
                              'Control total directo sobre tus servidores',
                            ],
                            selected: !_showMonitorForm &&
                                widget.controller.modeConfig.configured &&
                                widget.controller.isLocalMode,
                            action: FilledButton.icon(
                              onPressed: _submitting ? null : _enterLocalMode,
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: const Text('Entrar en Modo Local'),
                            ),
                          ),
                          _ModeOptionCard(
                            icon: Icons.monitor_heart_outlined,
                            accent: NocPalette.cyan,
                            badge: 'Cliente remoto · Requiere cucusys-server',
                            title: 'Modo Monitor',
                            description:
                                'Conéctate a una instancia de CucuSys Servidor (24/7) mediante URL y token de acceso, con permisos según rol (monitor o admin).',
                            highlights: const [
                              'Sin claves SSH locales en este equipo',
                              'Historial 24/7 y bóveda centralizados',
                              'Roles monitor (solo lectura) o admin',
                            ],
                            selected: _showMonitorForm,
                            action: FilledButton.tonalIcon(
                              onPressed: _submitting
                                  ? null
                                  : () => setState(
                                        () => _showMonitorForm = true,
                                      ),
                              icon: const Icon(Icons.link),
                              label: Text(
                                _showMonitorForm
                                    ? 'Configurando conexión…'
                                    : 'Configurar Modo Monitor',
                              ),
                            ),
                          ),
                          _ModeOptionCard(
                            icon: Icons.dns_outlined,
                            accent: NocPalette.blue,
                            badge: 'Daemon Linux 24/7 · Sin GUI',
                            title: '¿Buscas el Modo Servidor?',
                            description:
                                'El Modo Servidor (cucusys-server) se instala en un servidor Linux sin interfaz gráfica para centralizar la monitorización y las claves SSH.',
                            highlights: const [
                              'Binario Linux ligero gestionado por systemd',
                              'API REST + WebSocket segura con tokens',
                              'Panel gráfico desde Modo Monitor o Web',
                            ],
                            selected: false,
                            action: OutlinedButton.icon(
                              onPressed: _openServerGuide,
                              icon: const Icon(Icons.menu_book_outlined),
                              label: const Text('Ver guía de instalación'),
                            ),
                          ),
                        ];

                        if (wide) {
                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: cards[0]),
                                const SizedBox(width: 14),
                                Expanded(child: cards[1]),
                                const SizedBox(width: 14),
                                Expanded(child: cards[2]),
                              ],
                            ),
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            cards[0],
                            const SizedBox(height: 12),
                            cards[1],
                            const SizedBox(height: 12),
                            cards[2],
                          ],
                        );
                      },
                    ),

                    // Panel expandible de conexión para Modo Monitor
                    if (_showMonitorForm) ...[
                      const SizedBox(height: 18),
                      NocGlassCard(
                        padding: const EdgeInsets.all(18),
                        borderColor: NocPalette.cyan.withValues(alpha: 0.45),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.hub_outlined,
                                  color: NocPalette.cyan,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Conectar a CucuSys Servidor (Modo Monitor)',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: _openServerGuide,
                                  icon: const Icon(Icons.help_outline, size: 16),
                                  label: const Text(
                                    '¿Aún no instalaste el servidor?',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: NocPalette.blue.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: NocPalette.blue.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.info_outline,
                                    size: 17,
                                    color: NocPalette.cyan,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'El Modo Monitor requiere tener instalado y activo cucusys-server en un servidor Linux. El token se guarda cifrado en tu bóveda local.',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (savedProfiles.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Text(
                                    'Perfiles guardados:',
                                    style:
                                        Theme.of(context).textTheme.labelMedium,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        for (final p in savedProfiles)
                                          ChoiceChip(
                                            label: Text(
                                              '${p.name} (${p.serverUrl})',
                                              style:
                                                  const TextStyle(fontSize: 12),
                                            ),
                                            selected: _editingProfileId == p.id,
                                            onSelected: (_) => setState(
                                              () => _loadProfileIntoForm(p),
                                            ),
                                          ),
                                        ActionChip(
                                          avatar: const Icon(Icons.add, size: 15),
                                          label: const Text(
                                            'Nuevo perfil',
                                            style: TextStyle(fontSize: 12),
                                          ),
                                          onPressed: _clearMonitorForm,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: TextField(
                                    controller: _nameCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Nombre del perfil',
                                      hintText: 'Ej. NOC Principal',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 4,
                                  child: TextField(
                                    controller: _urlCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'URL de CucuSys Servidor *',
                                      hintText:
                                          'https://noc.tudominio.es o http://127.0.0.1:8790',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _tokenCtrl,
                              obscureText: _obscureToken,
                              decoration: InputDecoration(
                                labelText: 'Token de acceso (monitor o admin) *',
                                hintText: 'cucusys_tok_...',
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixIcon: IconButton(
                                  tooltip: _obscureToken
                                      ? 'Mostrar token'
                                      : 'Ocultar token',
                                  icon: Icon(
                                    _obscureToken
                                        ? Icons.visibility
                                        : Icons.visibility_off,
                                    size: 18,
                                  ),
                                  onPressed: () => setState(
                                    () => _obscureToken = !_obscureToken,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Permitir certificado TLS autofirmado (solo red interna / pruebas)',
                              ),
                              value: _allowInsecureTls,
                              onChanged: (v) =>
                                  setState(() => _allowInsecureTls = v),
                            ),
                            if (_formError != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                _formError!,
                                style: const TextStyle(
                                  color: NocPalette.red,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                            if (_lastProbe != null) ...[
                              const SizedBox(height: 8),
                              _ProbeBanner(result: _lastProbe!),
                            ],
                            const SizedBox(height: 14),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: (_testingConnection || _submitting)
                                      ? null
                                      : _probeConnection,
                                  icon: _testingConnection
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.wifi_tethering, size: 17),
                                  label: const Text('Probar conexión'),
                                ),
                                const SizedBox(width: 10),
                                FilledButton.icon(
                                  onPressed: _submitting
                                      ? null
                                      : _connectMonitorMode,
                                  icon: const Icon(Icons.login, size: 17),
                                  label: const Text('Conectar en Modo Monitor'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 16),
                    // Pie con opción de recordar elección
                    NocGlassCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _rememberChoice,
                        onChanged: (v) =>
                            setState(() => _rememberChoice = v ?? true),
                        title: const Text(
                          'Recordar mi elección en futuros arranques',
                        ),
                        subtitle: const Text(
                          'Si la desactivas, CucuSys te mostrará esta pantalla al abrir para elegir Local o un perfil de Servidor.',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeOptionCard extends StatelessWidget {
  const _ModeOptionCard({
    required this.icon,
    required this.accent,
    required this.badge,
    required this.title,
    required this.description,
    required this.highlights,
    required this.selected,
    required this.action,
  });

  final IconData icon;
  final Color accent;
  final String badge;
  final String title;
  final String description;
  final List<String> highlights;
  final bool selected;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    return NocGlassCard(
      padding: const EdgeInsets.all(18),
      borderColor: selected
          ? accent.withValues(alpha: 0.75)
          : accent.withValues(alpha: 0.25),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: accent.withValues(alpha: 0.4)),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          for (final item in highlights)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle_outline, size: 14, color: accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      item,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          const Spacer(),
          const SizedBox(height: 14),
          action,
        ],
      ),
    );
  }
}

class _ProbeBanner extends StatelessWidget {
  const _ProbeBanner({required this.result});

  final RemoteProbeResult result;

  @override
  Widget build(BuildContext context) {
    final color = result.isReady
        ? NocPalette.green
        : (result.reachable ? NocPalette.amber : NocPalette.red);
    final icon = result.isReady
        ? Icons.check_circle_outline
        : (result.reachable ? Icons.warning_amber_rounded : Icons.error_outline);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              result.message,
              style: TextStyle(fontSize: 12.5, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Guía rápida informativa sobre cómo desplegar el Modo Servidor (`cucusys-server`) en Linux.
class ServerModeGuideDialog extends StatelessWidget {
  const ServerModeGuideDialog({super.key});

  static const String _quickCommands = '''# Opción A (recomendada): instalador automático todo-en-uno
# Instala cucusys-server + CucuSys Web, configura dominio HTTPS + filtro IP y entrega los tokens
curl -fsSL https://cucusoftware.com/sys/install.sh | sudo bash -s -- --server

# Opción B: instalación manual desde paquete .deb local
sudo apt install ./cucusys-server_<version>_amd64.deb
sudo -u cucusys cucusys-server init --data-dir /var/lib/cucusys-server
sudo systemctl enable --now cucusys-server

# Comandos útiles de administración / rescate
sudo -u cucusys cucusys-server status --data-dir /var/lib/cucusys-server
sudo -u cucusys cucusys-server token create --role monitor --name "Equipo Oficina" --data-dir /var/lib/cucusys-server
sudo -u cucusys cucusys-server reset-admin --data-dir /var/lib/cucusys-server''';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.dns_outlined, color: NocPalette.cyan),
          SizedBox(width: 10),
          Expanded(child: Text('Guía rápida · Modo Servidor (cucusys-server)')),
        ],
      ),
      content: SizedBox(
        width: 660,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'El Modo Servidor se instala en un servidor Linux 24/7 sin interfaz gráfica (daemon cucusys-server) para centralizar la monitorización, el historial/timeline, las alertas y la bóveda cifrada de claves SSH.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              Text(
                'Flujo recomendado de despliegue',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const _GuideStep(
                number: '1',
                title: 'Instalar el daemon en tu servidor Linux',
                body:
                    'Instala el paquete cucusys-server (.deb) en el servidor que estará encendido 24/7.',
              ),
              const _GuideStep(
                number: '2',
                title: 'Ejecutar cucusys-server init',
                body:
                    'Define la dirección de escucha local (p. ej. 127.0.0.1:8790 detrás de un reverse proxy Nginx/Caddy con HTTPS) y genera el token inicial con rol admin.',
              ),
              const _GuideStep(
                number: '3',
                title: 'Conectar desde CucuSys en Modo Monitor (o navegador Web)',
                body:
                    'Introduce la URL HTTPS y el token admin en el Modo Monitor para configurar gráficamente servidores, plantillas, notificaciones y crear tokens monitor (solo lectura) para otros puestos.',
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    'Comandos de referencia',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(
                        const ClipboardData(text: _quickCommands),
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Comandos copiados al portapapeles.'),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy, size: 15),
                    label: const Text('Copiar'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D1117),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: NocPalette.border),
                ),
                child: const SelectableText(
                  _quickCommands,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: Color(0xFFE6EDF3),
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Entendido'),
        ),
      ],
    );
  }
}

class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.number,
    required this.title,
    required this.body,
  });

  final String number;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: NocPalette.blue.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: NocPalette.blue.withValues(alpha: 0.5)),
            ),
            child: Text(
              number,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: NocPalette.cyan,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(body, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Diálogo para crear o editar un perfil de `cucusys-server` desde Ajustes.
class RemoteProfileEditorDialog extends StatefulWidget {
  const RemoteProfileEditorDialog({
    super.key,
    required this.controller,
    this.existing,
  });

  final CucuSysController controller;
  final RemoteServerProfile? existing;

  @override
  State<RemoteProfileEditorDialog> createState() =>
      _RemoteProfileEditorDialogState();
}

class _RemoteProfileEditorDialogState extends State<RemoteProfileEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  late bool _allowInsecureTls;
  bool _obscureToken = true;
  bool _probing = false;
  RemoteProbeResult? _probe;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _urlCtrl = TextEditingController(text: e?.serverUrl ?? '');
    _tokenCtrl = TextEditingController(text: e?.token ?? '');
    _allowInsecureTls = e?.allowInsecureTls ?? false;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _probeNow() async {
    setState(() {
      _probing = true;
      _probe = null;
    });
    try {
      final res = await widget.controller.probeRemoteServer(
        serverUrl: _urlCtrl.text,
        token: _tokenCtrl.text,
        allowInsecureTls: _allowInsecureTls,
      );
      if (mounted) setState(() => _probe = res);
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final normalizedUrl = RemoteServerProfile.normalizeUrl(_urlCtrl.text);
    final uri = Uri.parse(normalizedUrl);
    final profile = RemoteServerProfile(
      id: widget.existing?.id ?? generateId('remote'),
      name: _nameCtrl.text.trim().isEmpty ? uri.host : _nameCtrl.text.trim(),
      serverUrl: normalizedUrl,
      token: _tokenCtrl.text.trim(),
      roleHint:
          _probe?.role ?? widget.existing?.roleHint ?? RemoteServerRole.unknown,
      allowInsecureTls: _allowInsecureTls,
      lastConnectedAt: _probe?.isReady == true
          ? DateTime.now()
          : widget.existing?.lastConnectedAt,
    );
    Navigator.of(context).pop(profile);
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return AlertDialog(
      title: Text(
        isEdit ? 'Editar perfil de servidor' : 'Nuevo perfil de CucuSys Servidor',
      ),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nombre del perfil',
                    hintText: 'Ej. NOC Producción, Oficina…',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'URL de CucuSys Servidor *',
                    hintText: 'https://noc.tudominio.es o http://127.0.0.1:8790',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (raw) {
                    final u = Uri.tryParse(
                      RemoteServerProfile.normalizeUrl(raw ?? ''),
                    );
                    if (u == null ||
                        !u.hasScheme ||
                        (u.scheme != 'http' && u.scheme != 'https') ||
                        u.host.isEmpty) {
                      return 'Introduce una URL http:// o https:// válida';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _tokenCtrl,
                  obscureText: _obscureToken,
                  decoration: InputDecoration(
                    labelText: 'Token de acceso (guardado cifrado) *',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureToken ? Icons.visibility : Icons.visibility_off,
                        size: 18,
                      ),
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                  validator: (raw) => (raw == null || raw.trim().isEmpty)
                      ? 'Introduce un token de acceso'
                      : null,
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Permitir certificado TLS autofirmado'),
                  value: _allowInsecureTls,
                  onChanged: (v) => setState(() => _allowInsecureTls = v),
                ),
                if (_probe != null) ...[
                  const SizedBox(height: 8),
                  _ProbeBanner(result: _probe!),
                ],
              ],
            ),
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        OutlinedButton.icon(
          onPressed: _probing ? null : _probeNow,
          icon: _probing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.wifi_tethering, size: 16),
          label: const Text('Probar conexión'),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
            const SizedBox(width: 6),
            FilledButton(
              onPressed: _save,
              child: Text(isEdit ? 'Guardar' : 'Añadir'),
            ),
          ],
        ),
      ],
    );
  }
}
