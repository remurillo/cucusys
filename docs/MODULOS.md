# Arquitectura y Guía de Módulos de CucuSys

## Arquitectura general

```text
lib/
├── main.dart                     # Entrada de la app, temas y sincronización de barra GTK
├── models/                       # Modelos inmutables (ServerProfile, ServerMetrics, SystemAlert, ...)
├── services/
│   ├── ssh_executor.dart         # Cliente SSH/SFTP (dartssh2 + OpenSSH ControlMaster + streaming)
│   ├── linux_inspector_service.dart # Métricas del sistema y control systemd
│   └── vault_storage_service.dart   # Bóveda cifrada AES-256-GCM + PBKDF2 + import/export JSON
├── modules/
│   ├── cucusys_module.dart       # Contrato abstracto CucuSysModule + ModuleInspectionResult
│   ├── module_registry.dart      # Registro central de módulos disponibles
│   └── builtins/                 # Los 11 módulos acoplables integrados
├── state/
│   └── cucusys_controller.dart   # Estado global, salud (0-100), alertas silenciadas y timeline
└── ui/
    ├── screens/                  # HomeShell, Topología, Panel, Módulos, Fullscreen, Logstalgia, Detalle, Ajustes
    ├── dialogs/                  # Editor servidor, Centro de Alertas, Plantillas, Canales, Acerca de
    └── widgets/                  # Componentes NOC (Anillo Salud, Sparkline, Timeline, GlassCard)
```

## Cómo funciona la detección de módulos

- Cada servidor tiene un campo `enabledModules`:
  - Si está vacío (**modo autodetección**, por defecto), CucuSys ejecuta `inspect(server, ssh)` en todos los módulos registrados en `ModuleRegistry`.
  - Si un módulo devuelve `ModuleInspectionResult.notDetected(id)`, permanece oculto en ese servidor.
  - El administrador puede elegir manualmente qué módulos activar o desactivar en cada servidor desde **Servidor → Módulos → Configurar módulos**.
- Cuando un servidor usa `AuthMethod.sshAgent`, `SshExecutor` habilita **multiplexación SSH (`ControlMaster=auto`, `ControlPersist=120`)** y una cola por servidor para que todos los módulos compartan una única conexión TCP autenticada sin disparar el límite `MaxStartups` de OpenSSH.

## Detalle de los 11 módulos integrados

1. **`nginx`** (`lib/modules/builtins/nginx_module.dart`)
   - Detecta `nginx`, ejecuta `nginx -t`, lista `/etc/nginx/sites-available` y `sites-enabled` (o `conf.d`), permite activar/desactivar sitios con recarga segura y ver logs `journalctl -u nginx`.
2. **`apache`** (`lib/modules/builtins/apache_module.dart`)
   - Detecta `apache2` o `httpd`, valida sintaxis (`apache2ctl -t` / `httpd -t`), gestiona VirtualHosts con `a2ensite` / `a2dissite` y ofrece `reload`, `restart` y logs.
3. **`letsencrypt`** (`lib/modules/builtins/letsencrypt_module.dart`)
   - Ejecuta `certbot certificates` y revisa `certbot.timer` / `snap.certbot.renew.timer`. Genera aviso si un certificado caduca en `<= 20` días y alerta crítica si caduca en `<= 7` días. Permite lanzar `certbot renew --dry-run` y `certbot renew`.
4. **`mail`** (`lib/modules/builtins/mail_module.dart`)
   - Detecta servidores de correo Postfix/Dovecot. Muestra cada servicio (`postfix`, `dovecot`, `amavis`, `rspamd`, `opendkim`, `clamav-daemon`, `fail2ban`) con controles de inicio/parada/reinicio/recarga/logs, tamaño de `/var/vmail`, cola `postqueue -p` y reintento `postqueue -f`.
5. **`fail2ban`** (`lib/modules/builtins/fail2ban_module.dart`)
   - Consulta `fail2ban-client status` por cada *jail* y analiza las últimas 24h de `/var/log/fail2ban.log` (reiniciando el conteo tras cada `Ban`/`Unban`).
   - Las IPs **ya bloqueadas** se muestran como estado protegido (sin penalizar la salud).
   - Las IPs **sin bloquear** con `>= 5` intentos en 24h (ataques *low-and-slow*) o `>= 3` en la última hora generan alerta con botones **Detalle** (inspección de logs Dovecot/Mail/Auth/Web + puertos), **Bloquear**, **Bloquear /24** y **Bloquear todas**.
6. **`relays`** (`lib/modules/builtins/relays_module.dart`)
   - Detecta servicios de relay, proxy y túneles (`coturn`, `ntfy`, `haproxy`, `caddy`, `mosquitto`, `matrix-synapse`, `cloudflared`, `tailscaled`, `derper`, `frps`/`frpc`, `tor`, `stunnel4`, `squid`, `tinyproxy`) y cualquier unidad systemd cuyo nombre contenga `relay`, `proxy` o `tunnel`.
7. **`wireguard`** (`lib/modules/builtins/wireguard_module.dart`)
   - Consulta `wg show interfaces` y `wg show all dump` para listar cada peer con su clave pública, endpoint, IPs permitidas, último handshake y tráfico RX/TX, más reinicio de `wg-quick@<iface>`.
8. **`docker`** (`lib/modules/builtins/docker_module.dart`)
   - Lista contenedores (`docker ps -a`) con imagen, estado y puertos, con controles `start`, `stop`, `restart` y `docker logs`.
9. **`storage_health`** (`lib/modules/builtins/storage_health_module.dart`)
   - Supervisa RAID software (`mdadm` / `/proc/mdstat`), pools ZFS (`zpool status` / `zpool list`) y salud SMART (`smartctl -H`).
10. **`logstalgia` (Tráfico Live)** (`lib/modules/builtins/logstalgia_module.dart` + `lib/ui/screens/logstalgia_live_view.dart`)
    - Autodetecta logs de acceso web, correo y Fail2Ban. En pantalla completa abre un streaming SSH `tail -F` renderizado a 60 FPS en Dart/Flutter con acción directa de bloqueo de IP en Fail2Ban y lanzador opcional del binario externo `logstalgia`.
11. **`linux_apps`** (`lib/modules/builtins/linux_apps_module.dart`)
    - Detecta aplicaciones frecuentes (`emby-server`, `jellyfin`, `plexmediaserver`, `amuled`/`amule-daemon`, `zoneminder`, `mariadb`, `mysql`, `postgresql`, `redis-server`, `fail2ban`, `ufw`) junto con todos los servicios fijados por el administrador en `server.pinnedServices`.

## Cómo crear y registrar un nuevo módulo

1. Crea un archivo en `lib/modules/builtins/mi_modulo.dart` que extienda `CucuSysModule`:
   ```dart
   class MiModulo extends CucuSysModule {
     const MiModulo();

     @override String get id => 'mi_modulo';
     @override String get name => 'Mi Módulo';
     @override String get description => 'Descripción breve';
     @override String get category => 'Categoría';
     @override IconData get icon => Icons.extension_outlined;
     @override Color get accentColor => const Color(0xFF38BDF8);

     @override
     Future<ModuleInspectionResult> inspect(ServerProfile server, SshExecutor ssh) async {
       // Comando SSH de detección e inspección
     }

     @override
     Widget buildCard(BuildContext context, ServerProfile server,
         ModuleInspectionResult result, ModuleActionContext actions) {
       return ModuleCardFrame(module: this, result: result, child: ...);
     }
   }
   ```
2. Añade `MiModulo()` a `ModuleRegistry.builtInModules` en `lib/modules/module_registry.dart`.
3. Automáticamente se integrará en:
   - Catálogo global de **Módulos** y **Vista a pantalla completa**.
   - **Centro de Ayuda (`F1`)** y su buscador (genera su artículo automáticamente desde `helpGuide`, `name` y `description`).
   - **Topología** (como satélite del servidor).
   - **Centro de Alertas** (con soporte de reconocimiento y posposición).
   - **Anillo de Salud Global**.
