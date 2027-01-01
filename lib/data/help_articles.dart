import 'package:flutter/material.dart';

import '../modules/cucusys_module.dart';
import '../modules/module_registry.dart';

class HelpArticle {
  const HelpArticle({
    required this.id,
    required this.title,
    required this.category,
    required this.icon,
    required this.accentColor,
    required this.summary,
    required this.keywords,
    required this.sections,
  });

  final String id;
  final String title;
  final String category;
  final IconData icon;
  final Color accentColor;
  final String summary;
  final List<String> keywords;
  final List<HelpSection> sections;

  bool matchesQuery(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (title.toLowerCase().contains(q) ||
        category.toLowerCase().contains(q) ||
        summary.toLowerCase().contains(q)) {
      return true;
    }
    if (keywords.any((k) => k.toLowerCase().contains(q))) return true;
    for (final s in sections) {
      if (s.heading.toLowerCase().contains(q) ||
          s.body.toLowerCase().contains(q)) {
        return true;
      }
    }
    return false;
  }
}

class HelpSection {
  const HelpSection({
    required this.heading,
    required this.body,
  });

  final String heading;
  final String body;
}

/// Catálogo central de ayuda de CucuSys.
///
/// Combina las guías principales de la aplicación con la documentación
/// autogenerada de todos los módulos registrados en [ModuleRegistry], de modo
/// que cualquier módulo nuevo añadido en el futuro aparece automáticamente.
class HelpCatalog {
  static List<HelpArticle> buildArticles(ModuleRegistry registry) {
    return [
      ..._coreArticles,
      ...registry.allModules.map(_articleForModule),
    ];
  }

  static HelpArticle _articleForModule(CucuSysModule mod) {
    final extraTips = _moduleSpecificTips[mod.id];
    return HelpArticle(
      id: 'mod_${mod.id}',
      title: 'Módulo: ${mod.name}',
      category: 'Módulos',
      icon: mod.icon,
      accentColor: mod.accentColor,
      summary: mod.description,
      keywords: [mod.id, mod.name, mod.category, 'modulo', 'aplicacion'],
      sections: [
        HelpSection(
          heading: 'Qué supervisa y cómo funciona',
          body: mod.helpGuide,
        ),
        if (extraTips != null)
          HelpSection(
            heading: 'Acciones y consejos prácticos',
            body: extraTips,
          ),
      ],
    );
  }

  static const Map<String, String> _moduleSpecificTips = {
    'nginx':
        '• Usa "Test -t" antes de recargar para validar que no haya errores de sintaxis.\n'
        '• Si el servidor usa /etc/nginx/sites-available y sites-enabled, puedes activar o desactivar cada sitio haciendo clic en su chip.\n'
        '• El icono de documento abre los últimos logs con journalctl -u nginx.',
    'apache':
        '• Compatible con apache2 (Debian/Ubuntu) y httpd (RHEL/Rocky/Alma).\n'
        '• Permite activar/desactivar VirtualHosts con a2ensite/a2dissite cuando están disponibles, además de Reload, Restart y logs.',
    'letsencrypt':
        '• Lee todos los certificados registrados en certbot y muestra los días restantes hasta su caducidad.\n'
        '• Genera aviso automático cuando quedan <= 20 días y alerta crítica con <= 7 días.\n'
        '• Usa "Dry-run" para simular una renovación sin tocar nada y "Renovar" para ejecutar certbot renew.',
    'mail':
        '• Supervisa postfix, dovecot, amavis, rspamd, opendkim, clamav-daemon y fail2ban, además de /var/vmail y la cola mailq.\n'
        '• Haz clic sobre el nombre de cualquier servicio para abrir su menú (Reiniciar, Recargar, Iniciar/Detener o Ver logs) o usa los iconos rápidos a la derecha.\n'
        '• "Cola (N)" muestra postqueue -p y "Flush cola" fuerza un reintento de envío con postqueue -f.',
    'fail2ban':
        '• Las IPs ya baneadas se muestran como estado PROTEGIDO (no generan alerta).\n'
        '• Solo alerta si Fail2Ban se detiene o si detecta IPs atacando sin bloquear (>= 5 intentos en 24h o >= 3 en la última hora, incluyendo ataques lentos low-and-slow).\n'
        '• Usa "Detalle" para ver qué puerto/protocolo y usuario atacó una IP, "Bloquear" para banearla, "/24" para bloquear un bloque atacante o "Bloquear todas" para banearlas de golpe.\n'
        '• En el Resumen del servidor puedes activar "Monitor 5s" para ver ataques en tiempo real.',
    'relays':
        '• Autodetecta servicios conocidos (coturn, ntfy, haproxy, caddy, mosquitto, cloudflared, tailscaled, derper, frps/frpc, tor, stunnel4, squid, tinyproxy) y cualquier unidad systemd cuyo nombre contenga relay, proxy o tunnel.',
    'wireguard':
        '• Consulta wg show para mostrar interfaces activas, peers, endpoints, último handshake y tráfico RX/TX.\n'
        '• Los peers con handshake < 3 minutos aparecen en verde. Incluye reinicio rápido de wg-quick@<interfaz>.',
    'docker':
        '• Lista todos los contenedores (docker ps -a) con imagen, estado y puertos.\n'
        '• Permite iniciar, detener, reiniciar y abrir los últimos logs de cada contenedor.',
    'logstalgia':
        '• Abre Tráfico Live a pantalla completa para ver en tiempo real (60 FPS) las peticiones HTTP de Nginx/Apache/Caddy (dominio principal y subdominios) o eventos de correo/Fail2Ban.\n'
        '• Detecta automáticamente los access_log de cada virtual host/subdominio, ofrece la vista combinada "Todos los logs web" y un selector con explorador remoto para abrir cualquier ruta personalizada.\n'
        '• Haz clic en cualquier IP de la columna izquierda para copiarla o bloquearla directamente en Fail2Ban.\n'
        '• Si tienes instalado el programa externo logstalgia en Ubuntu, el botón "Logstalgia GL" abre el stream en ventana OpenGL.',
    'linux_apps':
        '• Detecta automáticamente Emby, Jellyfin, Plex, aMule Daemon (amuled/amule-daemon), ZoneMinder, MariaDB, MySQL, PostgreSQL, Redis, Fail2Ban y UFW.\n'
        '• También incluye cualquier servicio que marques con estrella (fijado) en la pestaña "Servicios systemd".',
  };

  static const List<HelpArticle> _coreArticles = [
    HelpArticle(
      id: 'operation_modes',
      title: 'Modos de CucuSys: Local, Monitor y Servidor',
      category: 'Inicio',
      icon: Icons.hub_outlined,
      accentColor: Color(0xFF22D3EE),
      summary:
          'Cómo elegir entre Modo Local y Modo Monitor al iniciar, alternar perfiles de servidor y desplegar cucusys-server.',
      keywords: [
        'modo',
        'local',
        'monitor',
        'servidor',
        'cucusys-server',
        'token',
        'perfiles',
        'selector',
        'remoto',
      ],
      sections: [
        HelpSection(
          heading: 'Los 3 modos de operación',
          body:
              '• Modo Local (app de escritorio): bóveda cifrada local, conexiones SSH/SFTP directas, alertas y consola desde este equipo sin servicios externos.\n'
              '• Modo Monitor (cliente remoto): se conecta mediante URL y token a una instancia de cucusys-server instalada previamente en un servidor Linux 24/7, adaptando permisos al rol del token (monitor solo lectura o admin).\n'
              '• Modo Servidor (cucusys-server): daemon Linux sin interfaz gráfica gestionado por systemd que centraliza la monitorización 24/7, el historial y las claves SSH.',
        ),
        HelpSection(
          heading: 'Cambiar de modo o gestionar perfiles de servidor',
          body:
              '• Al abrir CucuSys en una instalación nueva aparece el Selector de Modo, con la opción de recordar tu elección para futuros arranques.\n'
              '• Puedes volver a abrir el selector en cualquier momento pulsando la insignia Local / Monitor bajo el título CUCUSYS en la barra lateral o desde Ajustes → Modo y Conexión.\n'
              '• Todos los tokens de acceso de los perfiles de servidor remoto se almacenan cifrados dentro de vault.enc.',
        ),
        HelpSection(
          heading: 'Despliegue y CLI de cucusys-server (Modo Servidor 24/7)',
          body:
              '• cucusys-server es un binario nativo Linux sin dependencias gráficas (sin GTK ni X11) instalable en un paso con: curl -fsSL https://cucusoftware.com/sys/install.sh | sudo bash -s -- --server (o desde el paquete cucusys-server_<versión>_amd64.deb).\n'
              '• El instalador configura el servicio systemd 24/7, CucuSys Web, proxy inverso Nginx + HTTPS (opcional), filtro por IP/CIDR y muestra al terminar el cuadro con la URL y los tokens generados.\n'
              '• Inicialización manual: sudo -u cucusys cucusys-server init --data-dir /var/lib/cucusys-server && sudo systemctl enable --now cucusys-server.\n'
              '• Gestión de tokens por CLI: cucusys-server token create --role monitor --name "Pantalla NOC", cucusys-server token list, cucusys-server token revoke <id> y cucusys-server reset-admin.\n'
              '• Gestión remota desde escritorio y CucuSys Web: al conectar en Modo Monitor con un token admin puedes crear/revocar tokens desde Ajustes → Modo y Conexión. Además, cucusys-server puede servir CucuSys Web en el navegador configurando CUCUSYS_WEB_DIR (o empaquetando con build_server_deb.sh --with-web).\n'
              '• Seguridad y filtro por IP: los tokens se guardan únicamente como hash SHA-256; el rol monitor es de solo lectura y nunca recibe contraseñas SSH ni secretos de notificaciones. En /etc/cucusys-server.env puedes restringir el acceso Web y API por IP/subred con CUCUSYS_ALLOW_IPS (ej. 192.168.1.0/24,203.0.113.10), definir CUCUSYS_TRUSTED_PROXIES=127.0.0.1,::1 para proxy inverso Nginx/Caddy con HTTPS (https://cucusys.ejemplo.es) y ajustar el bloqueo anti fuerza bruta (CUCUSYS_AUTH_MAX_FAILURES / CUCUSYS_AUTH_BLOCK_MINUTES).',
        ),
      ],
    ),
    HelpArticle(
      id: 'getting_started',
      title: 'Primeros pasos: añadir servidores',
      category: 'Inicio',
      icon: Icons.rocket_launch_outlined,
      accentColor: Color(0xFF38BDF8),
      summary: 'Cómo dar de alta tu primer servidor Linux manualmente, por URI SFTP o desde ~/.ssh/config.',
      keywords: ['añadir', 'nuevo', 'servidor', 'vps', 'sftp', 'uri', 'importar', 'ssh config', 'empezar'],
      sections: [
        HelpSection(
          heading: '1. Añadir un servidor manualmente',
          body: '• Pulsa el botón "+ Servidor" en la barra superior o el icono "+" en la lista lateral.\n'
              '• Truco rápido: puedes pegar una URI completa como sftp://root@203.0.113.10/var/www en "Pegar URI rápida" y pulsar "Rellenar" para completar automáticamente usuario, host, puerto y ruta SFTP.\n'
              '• Agrupa tus servidores con el campo "Grupo" (Web, Correo, VPN, Multimedia...) y añade etiquetas para filtrarlos fácilmente.\n'
              '• Pulsa "Probar SSH" antes de guardar para confirmar que la conexión responde correctamente.',
        ),
        HelpSection(
          heading: '2. Importar y exportar servidores',
          body: '• Desde Ajustes puedes importar hosts ya definidos en tu archivo local ~/.ssh/config.\n'
              '• También puedes exportar toda tu flota a JSON ("Exportar" en la barra superior): los secretos (contraseñas y passphrases) se omiten siempre por seguridad.\n'
              '• Para migrar a otro PC, pega ese JSON en Ajustes → Importar JSON.',
        ),
      ],
    ),
    HelpArticle(
      id: 'ssh_vault',
      title: 'Autenticación SSH, sudo y bóveda cifrada',
      category: 'Seguridad',
      icon: Icons.lock_outline,
      accentColor: Color(0xFF10B981),
      summary: 'Cómo se conecta CucuSys a tus servidores y dónde se guardan cifradas tus credenciales.',
      keywords: ['ssh', 'clave', 'password', 'contraseña', 'sudo', 'boveda', 'vault', 'cifrado', 'maestra', 'controlmaster'],
      sections: [
        HelpSection(
          heading: 'Métodos de autenticación soportados',
          body: '• Agente SSH / ~/.ssh/config (recomendado): usa tu ssh-agent local y habilita multiplexación SSH (ControlMaster) para compartir una única conexión TCP rápida por servidor sin saturar sshd.\n'
              '• Clave privada SSH: selecciona cualquiera de las llaves detectadas automáticamente en ~/.ssh/ (soporta passphrase).\n'
              '• Contraseña: útil para servidores sin llave configurada; se guarda cifrada localmente.',
        ),
        HelpSection(
          heading: 'Uso de sudo para usuarios no-root',
          body: 'Si te conectas con un usuario distinto de root, activa "Usar sudo para acciones administrativas" en el perfil del servidor para poder reiniciar servicios, consultar journalctl o inspeccionar Fail2Ban y Certbot.',
        ),
        HelpSection(
          heading: 'Bóveda local cifrada (AES-256-GCM)',
          body: '• Todos tus servidores, credenciales, ajustes y alertas reconocidas se guardan en ~/.config/cucusys/vault.enc (permisos 600).\n'
              '• En Ajustes puedes activar, cambiar o quitar una contraseña maestra opcional. Si la activas, CucuSys pedirá desbloquear la bóveda al iniciar.',
        ),
        HelpSection(
          heading: 'Claves SSH en Modo Servidor 24/7 (cucusys-server)',
          body: '• cucusys-server genera automáticamente su propia clave SSH Ed25519 en /var/lib/cucusys-server/.ssh/id_ed25519 (propiedad del usuario cucusys).\n'
              '• Si importas servidores desde tu PC hacia cucusys-server en Modo Monitor (admin), abre Ajustes → Modo y Conexión y pulsa "Autorizar en mis servidores desde este PC" para enviar automáticamente la clave pública de cucusys-server a toda tu flota en un clic (usando el acceso SSH que ya tiene tu PC).\n'
              '• También puedes autorizarla servidor por servidor desde Añadir / Editar servidor o copiar la clave pública / comando desde CucuSys Web.',
        ),
      ],
    ),
    HelpArticle(
      id: 'topology_health',
      title: 'Topología, Panel, Salud Global y Timeline',
      category: 'Monitorización',
      icon: Icons.hub_outlined,
      accentColor: Color(0xFF3B82F6),
      summary: 'Cómo interpretar la vista de grafo, el anillo de salud (0–100) y la barra temporal.',
      keywords: ['topologia', 'grafo', 'panel', 'salud', 'anillo', 'timeline', 'live', 'colores', 'nodos'],
      sections: [
        HelpSection(
          heading: 'Vistas principales (barra superior)',
          body: '• Topología: mapa interactivo con tus servidores alrededor del nodo central CucuSys y satélites exteriores con sus módulos detectados. Haz clic en cualquier nodo para abrir el servidor.\n'
              '• Panel: tarjetas detalladas con barras de CPU, RAM, disco, latencia y accesos directos a SSH y SFTP.\n'
              '• Módulos: catálogo global para ver cada stack en toda tu flota y abrir cualquier módulo a pantalla completa.',
        ),
        HelpSection(
          heading: 'Anillo de Salud (0–100) y colores',
          body: '• Verde: servidor conectado y sin alertas activas.\n'
              '• Ámbar: aviso no crítico (disco > 82%, certificado SSL < 20 días, servicio fijado inactivo o ataque leve).\n'
              '• Rojo: error crítico (servidor offline, disco > 92%, fallo systemd, SSL < 7 días o ataque intenso sin bloquear).\n'
              '• El botón "● Live / Pausa" activa o pausa el refresco automático periódico y alimenta el Timeline inferior.',
        ),
      ],
    ),
    HelpArticle(
      id: 'alerts_center',
      title: 'Centro de Alertas: Reconocer y Posponer',
      category: 'Monitorización',
      icon: Icons.notifications_active_outlined,
      accentColor: Color(0xFFF59E0B),
      summary: 'Cómo silenciar alertas controladas (p. ej. UFW inactivo) o posponer avisos de discos X días.',
      keywords: ['alertas', 'avisos', 'reconocer', 'posponer', 'silenciar', 'ufw', 'disco', 'reactivar', 'campana'],
      sections: [
        HelpSection(
          heading: 'Dónde ver alertas activas y reconocidas',
          body: '• Pulsa el botón "Alertas" en la barra superior (muestra tanto el contador rojo de activas como el contador cian de reconocidas) o el enlace "N reconocida(s) · Ver" bajo el Anillo de Salud.\n'
              '• También puedes gestionar los avisos de un servidor directamente desde la tarjeta "Avisos activos" en su pestaña Resumen.',
        ),
        HelpSection(
          heading: 'Reconocer vs. Posponer',
          body: '• Reconocer: silencia esa alerta de forma permanente (por ejemplo, si UFW está desactivado a propósito porque usas firewall externo). Puedes añadir una nota recordatoria.\n'
              '• Posponer (1, 3, 7, 15 o 30 días): oculta temporalmente la alerta (ideal para discos externos multimedia casi llenos) y vuelve a avisarte automáticamente al vencer el plazo.\n'
              '• En cuanto reconoces o pospones una alerta, el servidor vuelve a verde en la Topología y deja de restar puntuación en la Salud Global.\n'
              '• Para volver a activar cualquier alerta, entra en la pestaña "Reconocidas / Pospuestas" y pulsa "Reactivar".',
        ),
      ],
    ),
    HelpArticle(
      id: 'advanced_monitoring',
      title: 'Monitorización avanzada: Procesos, FS/Conjuntos, CPU y SWAP',
      category: 'Monitorización',
      icon: Icons.tune,
      accentColor: Color(0xFF10B981),
      summary: 'Supervisa procesos con rango min/max, agrupa FS en conjuntos lógicos por bytes exactos y personaliza umbrales de CPU y SWAP.',
      keywords: [
        'procesos',
        'pgrep',
        'instancias',
        'min',
        'max',
        'fs',
        'sistemas de archivos',
        'conjuntos logicos',
        'backup',
        'storage pool',
        'bytes',
        'cpu',
        'ventana temporal',
        'media',
        'swap',
        'absoluto',
        'umbrales',
      ],
      sections: [
        HelpSection(
          heading: '1. Procesos personalizados (min / max instancias)',
          body: '• Desde el Resumen del servidor ("+ Añadir proceso") o desde una plantilla puedes supervisar cualquier proceso Linux por línea de comando (pgrep -f) o nombre exacto de binario (pgrep -x) sin instalar agentes.\n'
              '• Define un mínimo y, opcionalmente, un máximo de instancias (si min == max exige un número exacto, p. ej. 2..2; si min < max admite un rango, p. ej. 2..4).\n'
              '• Reglas homogéneas: OK (verde) si min ≤ actuales ≤ max; WARNING (ámbar) si actuales < min (opcionalmente CRITICAL si cae a 0); CRITICAL (rojo) si actuales > max.',
        ),
        HelpSection(
          heading: '2. Sistemas de archivos (FS) y Conjuntos lógicos',
          body: '• Pulsa el icono de ajuste junto a cualquier disco en Almacenamiento para definir umbrales WARNING/CRITICAL individuales, excluirlo de alertas o integrarlo en un Conjunto lógico (p. ej. Pool de Almacenamiento).\n'
              '• La ocupación global de cada conjunto se calcula en bytes exactos (∑ bytes usados / ∑ capacidad total × 100 usando df -P -B1), nunca como media aritmética de porcentajes.\n'
              '• Para evitar alertas duplicadas, los FS agrupados se evalúan a nivel del conjunto salvo que actives explícitamente "Evaluar también alertas individuales".',
        ),
        HelpSection(
          heading: '3. Umbrales de CPU con media temporal y SWAP (% + absoluto)',
          body: '• CPU: configura WARNING/CRITICAL globales o por servidor y elige entre Tiempo real o Media temporal (ventana deslizante configurable, p. ej. 5 min, con respaldo load5/núcleos en el primer barrido) para evitar falsas alarmas por picos de 1 segundo.\n'
              '• SWAP: configura WARNING/CRITICAL en porcentaje y, opcionalmente, un mínimo absoluto en MB (p. ej. 2048 MB) para no alertar en servidores con mucha RAM y una partición swap pequeña.',
        ),
      ],
    ),
    HelpArticle(
      id: 'monitoring_templates',
      title: 'Plantillas de monitorización y herencia en 3 niveles',
      category: 'Monitorización',
      icon: Icons.layers_outlined,
      accentColor: Color(0xFF38BDF8),
      summary: 'Reutiliza procesos, conjuntos de FS, umbrales de CPU/SWAP y módulos recomendados en toda tu flota.',
      keywords: [
        'plantillas',
        'templates',
        'herencia',
        'global',
        'sobrescritura',
        'storage pool',
        'backup',
        'bases de datos',
        'web',
        'correo',
        'exportar',
        'importar',
        'json',
      ],
      sections: [
        HelpSection(
          heading: 'Herencia limpia en 3 niveles',
          body: '1. Valores predeterminados globales (Ajustes → Umbrales globales).\n'
              '2. Plantilla asignada al servidor (opcional): aplica de golpe procesos, conjuntos FS, reglas FS, umbrales CPU/SWAP, módulos recomendados y servicios fijados.\n'
              '3. Sobrescrituras específicas del servidor (máxima prioridad): cualquier ajuste hecho en el servidor prevalece sobre la plantilla y los globales.',
        ),
        HelpSection(
          heading: 'Plantillas predefinidas y exportación JSON',
          body: '• Pulsa "Plantillas" en la barra superior para gestionar tus plantillas (incluye ejemplos listos como Linux General, Servidor de Almacenamiento / Backup, Servidor de Bases de Datos y Servidor Web / Correo).\n'
              '• Las plantillas se guardan cifradas dentro de vault.enc y pueden exportarse o importarse en JSON sin secretos para compartirlas entre equipos.',
        ),
      ],
    ),
    HelpArticle(
      id: 'inodes_flapping_maintenance',
      title: 'Inodos, estado de montaje, Anti-flapping y Mantenimiento',
      category: 'Monitorización',
      icon: Icons.event_busy_outlined,
      accentColor: Color(0xFF14B8A6),
      summary: 'Supervisa inodos (df -i), detecta FS desmontados o en solo lectura (ro), evita falsos avisos con anti-flapping y programa ventanas de mantenimiento.',
      keywords: [
        'inodos',
        'df -i',
        'solo lectura',
        'ro',
        'desmontado',
        'mounts',
        'anti-flapping',
        'flapping',
        'histeresis',
        'ciclos',
        'mantenimiento',
        'ventanas',
        'backup',
        'raid',
        'zfs',
        'smart',
      ],
      sections: [
        HelpSection(
          heading: '1. Inodos (df -i) y estado de montaje (ro / desmontado)',
          body: '• CucuSys recolecta automáticamente df -P -i y /proc/mounts en el mismo barrido SSH.\n'
              '• Configura umbrales de inodos WARNING/CRITICAL globalmente (por defecto 85% / 95%) o por punto de montaje (ideal para /var/vmail, ZoneMinder o cachés con millones de archivos pequeños).\n'
              '• Si un FS pasa a solo lectura (ro) por errores de I/O o si un montaje marcado como "Exigir montado" desaparece, CucuSys emite alerta CRITICAL inmediata.',
        ),
        HelpSection(
          heading: '2. Anti-flapping (ciclos consecutivos) y Ventanas de mantenimiento',
          body: '• Anti-flapping: define en Ajustes, Plantilla o Servidor cuántos ciclos consecutivos (p. ej. 2–3) debe mantenerse una incidencia antes de escalar alerta o notificar.\n'
              '• Ventanas de mantenimiento: programa franjas recurrentes por días y horario (incluso cruzando medianoche, ej. 23:00–04:00) para backups nocturnos de rsync/almacenamiento. Durante la ventana las alertas operativas quedan silenciadas y se reactivan automáticamente al finalizar.',
        ),
      ],
    ),
    HelpArticle(
      id: 'healthchecks_notifications_tofu',
      title: 'Healthchecks HTTP/TCP, Notificaciones externas y SSH TOFU',
      category: 'Seguridad',
      icon: Icons.verified_user_outlined,
      accentColor: Color(0xFF38BDF8),
      summary: 'Comprobaciones activas HTTP/HTTPS (con TLS) y TCP, avisos a Telegram/ntfy/Webhook/SMTP y protección ante cambios de huella SSH.',
      keywords: [
        'healthcheck',
        'http',
        'https',
        'tcp',
        'tls',
        'certificado',
        '502',
        '503',
        'notificaciones',
        'telegram',
        'ntfy',
        'unifiedpush',
        'webhook',
        'smtp',
        'correo',
        'cooldown',
        'tofu',
        'known_hosts',
        'huella',
        'ssh',
      ],
      sections: [
        HelpSection(
          heading: '1. Monitorización de webs del VPS (asistente, automática y manual) y TCP',
          body: '• Asistente "Detectar webs": CucuSys analiza cada bloque server {} de Nginx, cada VirtualHost de Apache, Caddy y Let\'s Encrypt (filtrando automáticamente subdominios técnicos como autoconfig, autodiscover, imap, smtp, vpn o return 444). Pulsa "Detectar webs" en el Resumen para probar en vivo qué URLs responden 200 OK, editar rutas (p. ej. /healthz) y elegir cuáles vigilar sin falsos positivos.\n'
              '• Modo automático (Auto-web: ON): si un VPS es de alojamiento web puro, puedes activar "Auto-web" por servidor o plantilla para vigilar automáticamente todos los sitios descubiertos.\n'
              '• Comprobación real de disponibilidad: realiza peticiones HTTP/HTTPS reales siguiendo redirecciones (301/302 → página final) para verificar 200 OK (detecta 502/503/500/404, timeouts y caducidad TLS) además de URLs manuales y puertos TCP.',
        ),
        HelpSection(
          heading: '2. Canales de notificación externos (Telegram, ntfy, Webhook, SMTP)',
          body: '• Desde Ajustes → "Canales de notificación externos" puedes configurar Telegram Bot, ntfy / UnifiedPush, Webhook JSON o correo SMTP.\n'
              '• Todos los tokens y contraseñas se almacenan cifrados dentro de vault.enc.\n'
              '• Cada canal permite filtrar severidad (solo CRITICAL o WARNING+CRITICAL), activar avisos de recuperación ([OK / RECUPERADO] cuando la incidencia se resuelve), configurar enfriamiento (cooldown) en minutos y enviar una prueba inmediata.',
        ),
        HelpSection(
          heading: '3. Verificación de huellas de host SSH (TOFU)',
          body: '• En la primera conexión aceptada (Trust On First Use), CucuSys guarda la huella SHA256 del host en la bóveda.\n'
              '• Si la clave del servidor cambia inesperadamente (posible MITM o reinstalación), CucuSys bloquea la conexión, muestra una alerta crítica de seguridad y exige confirmación explícita antes de confiar en la nueva huella.',
        ),
      ],
    ),
    HelpArticle(
      id: 'services_sftp_console',
      title: 'Servicios systemd, SFTP y Consola rápida',
      category: 'Operación',
      icon: Icons.terminal_outlined,
      accentColor: Color(0xFFA855F7),
      summary: 'Cómo controlar unidades systemd, explorar archivos remotos y guardar comandos frecuentes.',
      keywords: ['systemd', 'servicios', 'logs', 'journalctl', 'estrella', 'fijar', 'sftp', 'archivos', 'consola', 'comandos'],
      sections: [
        HelpSection(
          heading: 'Servicios systemd y favoritos',
          body: '• En la pestaña "Servicios systemd" puedes buscar cualquier servicio, filtrar por Todos / Fijados / Activos / Fallidos y ejecutar Start, Stop, Restart o ver logs con journalctl.\n'
              '• Pulsa la estrella (★) junto a cualquier servicio propio (bots, daemons, etc.) para fijarlo: aparecerá automáticamente en la tarjeta "Servicios importantes" del Resumen.',
        ),
        HelpSection(
          heading: 'Explorador SFTP y gestor de archivos Linux',
          body: '• Navega por cualquier ruta remota (empezando por la "Ruta SFTP inicial" configurada en el servidor), haz clic en archivos de texto/configuración para previsualizarlos o pulsa el botón de descarga para guardarlos en ~/Downloads/CucuSys/.\n'
              '• El botón "Abrir en gestor Linux" abre directamente sftp://... en Nautilus, Dolphin o tu gestor de archivos.',
        ),
        HelpSection(
          heading: 'Consola y comandos rápidos',
          body: '• Usa los atajos integrados (puertos escuchando, procesos top CPU/RAM, últimos accesos SSH, dmesg) o crea tus propios botones con "Añadir comando propio".\n'
              '• El botón "Terminal interactiva SSH" abre tu emulador de terminal Linux conectado directamente al servidor.',
        ),
        HelpSection(
          heading: 'Aplicar actualizaciones pendientes con un clic',
          body: '• Cuando un servidor tiene paquetes pendientes, aparece el botón "Actualizar" en el banner del Resumen, dentro de "Ver explicación" y en el Centro de Alertas.\n'
              '• CucuSys ejecuta una actualización no interactiva segura (apt-get update && apt-get -y upgrade conservando tus ficheros de configuración, o dnf/yum/zypper/pacman según la distribución), muestra la salida en tiempo real y refresca automáticamente el estado del servidor al finalizar.',
        ),
      ],
    ),
    HelpArticle(
      id: 'tray_autostart',
      title: 'Bandeja de Ubuntu, segundo plano e inicio automático',
      category: 'Escritorio Linux',
      icon: Icons.desktop_windows_outlined,
      accentColor: Color(0xFF22D3EE),
      summary: 'Configura el icono con avisos en la barra de Ubuntu, el cierre en segundo plano y el autostart.',
      keywords: ['bandeja', 'tray', 'aspa', 'cerrar', 'segundo plano', 'autostart', 'inicio', 'minimizado', 'maximizado', 'notificaciones'],
      sections: [
        HelpSection(
          heading: 'Icono en la barra superior de Ubuntu',
          body: '• El icono de la bandeja refleja el estado en vivo: normal (todo OK), punto ámbar (avisos activos) o punto rojo (alerta crítica), junto con el número de avisos.\n'
              '• Si activas "Notificaciones de escritorio" en Ajustes, Ubuntu te mostrará un aviso nativo cada vez que aparezca una nueva alerta.\n'
              '• Desde el menú del icono en la bandeja puedes abrir CucuSys, refrescar todos los servidores o salir completamente.',
        ),
        HelpSection(
          heading: 'Cerrar en el aspa (X) e inicio con el sistema',
          body: '• En Ajustes → "Bandeja del sistema, inicio y notificaciones" puedes elegir si cerrar con la X minimiza CucuSys a la bandeja (recomendado para vigilancia continua) o cierra la aplicación.\n'
              '• Activa "Iniciar automáticamente con el sistema" para gestionar ~/.config/autostart/cucusys.desktop.\n'
              '• En "Modo de ventana al iniciar" puedes elegir entre Recordar último tamaño/estado, Ventana normal, Maximizada o Minimizada en la bandeja.',
        ),
      ],
    ),
    HelpArticle(
      id: 'fullscreen_modules',
      title: 'Módulos acoplables y Vista a pantalla completa',
      category: 'Módulos',
      icon: Icons.open_in_full,
      accentColor: Color(0xFF818CF8),
      summary: 'Cómo abrir cualquier módulo a pantalla completa y configurar qué módulos inspeccionar por servidor.',
      keywords: ['modulos', 'pantalla completa', 'expandir', 'catalogo', 'autodetectar', 'configurar'],
      sections: [
        HelpSection(
          heading: 'Abrir un módulo a pantalla completa',
          body: '• Desde la pestaña superior "Módulos", haz clic sobre cualquier módulo del catálogo para verlo a pantalla completa con todos los servidores donde está instalado y un selector de servidor arriba.\n'
              '• Dentro de un servidor concreto, cada tarjeta de módulo incluye el botón de expandir en su esquina superior derecha.',
        ),
        HelpSection(
          heading: 'Configurar módulos por servidor',
          body: '• Por defecto CucuSys autodetecta todos los módulos disponibles y solo muestra los que realmente están instalados en cada servidor.\n'
              '• Si quieres limitar qué módulos se inspeccionan en un servidor concreto, pulsa "Configurar módulos" dentro de su pestaña Módulos.',
        ),
      ],
    ),
    HelpArticle(
      id: 'uninstall',
      title: 'Desinstalar CucuSys (PC y Servidor 24/7)',
      category: 'Mantenimiento',
      icon: Icons.delete_outline,
      accentColor: Color(0xFFF59E0B),
      summary: 'Cómo desinstalar CucuSys conservando datos o haciendo una limpieza completa en escritorio y servidor.',
      keywords: [
        'desinstalar',
        'borrar',
        'eliminar',
        'limpiar',
        'cero',
        'purge',
        'remove',
        'config',
        'vault',
        'cucusys-server',
        'nginx',
      ],
      sections: [
        HelpSection(
          heading: 'Desinstalar en PC (Escritorio Linux)',
          body: '• Por seguridad, desinstalar el paquete .deb nunca borra tu carpeta de usuario (~/.config/cucusys/), así que al reinstalar o actualizar conservas tus servidores, tokens y ajustes.\n'
              '• Desinstalar conservando tus datos:\n'
              '  sudo apt remove cucusys\n'
              '• Desinstalar con limpieza completa (empezar de cero):\n'
              '  sudo apt purge -y cucusys\n'
              '  rm -rf ~/.config/cucusys ~/.config/autostart/cucusys.desktop\n'
              '• Consejo: si solo quieres reiniciar la configuración guardando respaldo, usa: mv ~/.config/cucusys ~/.config/cucusys.bak',
        ),
        HelpSection(
          heading: 'Desinstalar en Servidor Linux (cucusys-server 24/7)',
          body: '• Desinstalar el paquete conservando la bóveda y la configuración:\n'
              '  sudo apt remove cucusys-server\n'
              '• Limpieza completa (servicio, bóveda, historial, tokens y variables):\n'
              '  sudo systemctl disable --now cucusys-server\n'
              '  sudo apt purge -y cucusys-server\n'
              '  sudo rm -rf /var/lib/cucusys-server /etc/cucusys-server.env /root/cucusys-server-credentials.txt\n'
              '• Si configuraste dominio HTTPS con Nginx + Let\'s Encrypt y también quieres retirarlo:\n'
              '  sudo rm -f /etc/nginx/sites-enabled/cucusys-server.conf /etc/nginx/sites-available/cucusys-server.conf\n'
              '  sudo nginx -t && sudo systemctl reload nginx\n'
              '  (Opcional para eliminar el certificado TLS: sudo certbot delete --cert-name tu.dominio.es)',
        ),
      ],
    ),
  ];
}
