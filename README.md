<p align="center">
  <img src="assets/icons/cucusys_256.png" alt="CucuSys" width="84" />
</p>

<h1 align="center">CucuSys</h1>

<p align="center">
  <strong>Consola Open Source modular NOC para administrar y monitorizar servidores Linux por SSH/SFTP</strong><br />
  <em>Ubuntu, Debian y Fedora — topología en vivo, módulos acoplables, alertas reconocibles, SFTP y bóveda local cifrada AES-256-GCM, sin agentes remotos.</em>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GNU%20GPLv3-10b981.svg" alt="Licencia: GNU GPLv3" /></a>
  <a href="https://cucusoftware.com/sys/"><img src="https://img.shields.io/badge/Web-cucusoftware.com%2Fsys-38bdf8.svg" alt="Web oficial" /></a>
  <img src="https://img.shields.io/badge/Linux-Ubuntu%20%7C%20Debian%20%7C%20Fedora%20(.deb%20%7C%20.rpm)-02569B.svg" alt="Linux: Ubuntu, Debian y Fedora (.deb | .rpm)" />
  <img src="https://img.shields.io/badge/Stack-Flutter%20%2B%20Dart%20%2B%20SSH%2FSFTP-0f172a.svg" alt="Flutter + Dart + SSH/SFTP" />
  <a href="https://github.com/remurillo/cucusys/actions/workflows/ci-compatibility.yml"><img src="https://github.com/remurillo/cucusys/actions/workflows/ci-compatibility.yml/badge.svg" alt="CI & Linux Compatibility" /></a>
</p>

<p align="center">
  <strong><a href="#capturas-de-pantalla--screenshots">Capturas / Screenshots</a></strong> · <strong><a href="#español">Español</a></strong> · <strong><a href="#english">English</a></strong>
</p>

---

## Capturas de pantalla / Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/topologia.webp" alt="Topología NOC y Anillo de Salud Global de CucuSys" /><br />
      <sub><strong>Topología NOC / Topology</strong> — Anillo de salud global en el centro, satélites de módulos y timeline en vivo</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/panel.webp" alt="Panel general de infraestructura en CucuSys" /><br />
      <sub><strong>Panel general / Dashboard</strong> — Tarjetas con CPU, RAM, disco, latencia, uptime y accesos SSH/SFTP</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/servidor.webp" alt="Detalle de servidor Linux, discos y healthchecks" /><br />
      <sub><strong>Detalle de servidor / Server Detail</strong> — Métricas, procesos, healthchecks HTTP/TLS, systemd, SFTP y consola</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/modulos.webp" alt="Catálogo de 14 módulos acoplables de CucuSys" /><br />
      <sub><strong>14 Módulos / Modules</strong> — Nginx, Apache, SSL, Correo, Fail2Ban, Seguridad SSH, Puertos, Auditoría, WireGuard, Docker y RAID/ZFS</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/modos.webp" alt="Selector de modo Local, Monitor y Servidor 24/7" /><br />
      <sub><strong>Modos / Modes</strong> — Escritorio Local, Modo Monitor remoto y daemon 24/7 <code>cucusys-server</code> + CucuSys Web</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/ajustes.webp" alt="Ajustes integrados por pestañas en CucuSys" /><br />
      <sub><strong>Ajustes / Settings</strong> — Perfiles remotos, tokens SHA-256 (monitor/admin), dominio HTTPS y filtro IP/CIDR</sub>
    </td>
  </tr>
</table>

---

## Español

**CucuSys** es software libre (**GNU GPLv3 · `GPL-3.0-only`**) escrito en **Flutter / Dart** (interfaz nativa Linux GTK) para administrar y monitorizar de forma universal múltiples servidores Linux mediante **SSH/SFTP**, sin necesidad de instalar agentes remotos.

### Características principales

* **Gestión universal de servidores Linux:** añade, edita, agrupa y busca cualquier VPS o servidor físico Linux. Rellena campos pegando una URI `sftp://usuario@host/ruta`, importa hosts desde `~/.ssh/config` y exporta/importa perfiles y plantillas JSON **sin secretos**.
* **Conexión SSH/SFTP optimizada y verificación TOFU:** soporta **Agente SSH (`ssh-agent` / `~/.ssh/config`)**, **Clave privada SSH** (con autodetección en `~/.ssh/` y passphrase opcional) y **Usuario/Contraseña**, con soporte opcional de `sudo`, **multiplexación SSH (`ControlMaster`)** y verificación de huellas SSH (*Trust On First Use*).
* **Interfaz NOC en tiempo real:** **Anillo de Salud (0–100)**, **Topología** interactiva con satélites de módulos detectados, **Panel** con métricas en vivo (CPU, RAM, Swap, discos, latencia, uptime), catálogo global de módulos con **vista a pantalla completa**, timeline inferior y bandeja del sistema en Linux.
* **Monitorización avanzada y plantillas reutilizables:** supervisión de procesos personalizados (`min`/`max` instancias), umbrales de FS independientes y **conjuntos lógicos ponderados por bytes exactos**, inodos (`df -i`), detección de montaje solo lectura (`ro`) o desmontado, CPU con media temporal, SWAP combinada (`%` + MB absolutos), **anti-flapping**, ventanas de mantenimiento programadas y **healthchecks HTTP/HTTPS (TLS) y TCP** con asistente de detección web.
* **Centro de Alertas y notificaciones externas:** reconoce alertas controladas permanentemente o posponlas 1, 3, 7, 15 o 30 días, con canales externos opcionales (**Telegram**, **ntfy / UnifiedPush**, **Webhook JSON** y **SMTP**) con filtro de severidad y *cooldown*.
* **3 modos de trabajo (Local, Monitor y Servidor 24/7 + Web):** úsalo directamente desde tu PC Linux en **Modo Local**, o despliega `cucusys-server` (binario nativo Dart AOT sin dependencias GTK/X11) en un servidor 24/7 con **CucuSys Web**, **Modo Monitor**, tokens SHA-256 (`monitor` solo lectura vs. `admin`), dominio HTTPS (Nginx + Let's Encrypt) y filtro por IP/CIDR.
* **Actualizaciones en 1 clic, en lote y programadas:** aplica paquetes pendientes con salida en vivo (`apt`, `dnf`, `yum`, `zypper`, `pacman`), lanza actualizaciones globales en lote, activa `unattended-upgrades` en 1 clic y programa auto-actualización por servidor en una franja horaria.
* **Control profundo por servidor:** servicios `systemd` (búsqueda, fijado con estrella, `start`/`stop`/`restart`, `journalctl`), explorador de archivos **SFTP** (vista previa, descarga y apertura en gestor de archivos), consola de comandos rápidos y lanzador de terminal SSH interactiva.
* **Bóveda local cifrada (`AES-256-GCM`):** guarda servidores, credenciales, plantillas y reglas de alertas en `~/.config/cucusys/vault.enc` (`chmod 600`) cifrados con **AES-256-GCM + PBKDF2-HMAC-SHA256**, con contraseña maestra opcional.

### Módulos acoplables incluidos (14)

| ID | Módulo | Categoría | Qué gestiona |
| :--- | :--- | :--- | :--- |
| `nginx` | **Nginx** | Web | Estado, `nginx -t`, activar/desactivar vhosts, `reload`/`restart`, logs |
| `apache` | **Apache HTTP** | Web | Estado (`apache2`/`httpd`), test de sintaxis, `a2ensite`/`a2dissite`, logs |
| `letsencrypt` | **Let's Encrypt** | Seguridad / SSL | Certificados `certbot`, días restantes, alertas de caducidad, `dry-run` y `renew` |
| `mail` | **Servidor de Correo** | Correo | `postfix`, `dovecot`, `amavis`/`rspamd`, `opendkim`, `clamav`, cola `mailq`, `postqueue -f`, `/var/vmail` |
| `fail2ban` | **Fail2Ban** | Seguridad | Instalación en 1 clic, editor de jails (`maxretry`/`findtime`/`bantime`/`ignoreip`), detección de atacantes sin bloquear (24h), **Detalle**, **Bloquear**, **Bloquear /24**, **Bloquear todas** y desbaneo |
| `ssh_access` | **Seguridad y Acceso SSH** | Seguridad | `/etc/hosts.deny`, `/etc/hosts.allow`, detección de `libwrap`, firewall (`ufw`/`firewalld`/`nftables`/`iptables`) y endurecimiento `sshd_config` |
| `exposed_ports` | **Puertos Expuestos** | Seguridad | Inventario de puertos TCP/UDP públicos vs. locales con alertas en servicios críticos o sensibles expuestos |
| `auth_audit` | **Auditoría de Accesos y Sistema** | Seguridad | Sesiones activas, usuarios UID 0, contraseñas vacías, AppArmor/SELinux, `unattended-upgrades` y alertas por inicios de sesión SSH desde IPs nuevas |
| `relays` | **Relays, Proxies y Túneles** | Red / Relay | Autodetección de `coturn`, `ntfy`, `haproxy`, `caddy`, `mosquitto`, `cloudflared`, `tailscaled`, `derper`, `frps`/`frpc`, `tor`, `squid` y servicios `*relay*/*proxy*/*tunnel*` |
| `wireguard` | **WireGuard VPN** | VPN | Interfaces activas, tabla de peers, último handshake, tráfico RX/TX, reinicio de interfaz |
| `docker` | **Docker** | Contenedores | Contenedores `docker ps -a`, estado, puertos, `start`/`stop`/`restart` y logs |
| `storage_health` | **Salud RAID / ZFS / SMART** | Almacenamiento | Arrays `mdadm` (`/proc/mdstat`), pools ZFS (`zpool status`) y discos SMART (`smartctl -H`) |
| `logstalgia` | **Tráfico Live** | Tráfico en vivo | Visualizador en vivo a 60 FPS por SSH de logs HTTP/correo/Fail2Ban + bloqueo de IP al clic + lanzador opcional de `logstalgia` externo |
| `linux_apps` | **Apps y Servicios Fijados** | Servicios | `emby-server`, `jellyfin`, `plexmediaserver`, `amuled`/`amule-daemon`, `zoneminder`, `mariadb`, `mysql`, `postgresql`, `redis-server`, `fail2ban`, `ufw` y servicios fijados por el usuario |

### Arquitectura

```text
CucuSys (Flutter / Dart · Linux GTK)
  ├── lib/models/      ──▶ Perfiles, métricas, monitorización avanzada, alertas y notificaciones
  ├── lib/services/    ──▶ SSH/SFTP (dartssh2 + ControlMaster + TOFU), inspector Linux, healthchecks y bóveda AES-256-GCM
  ├── lib/modules/     ──▶ Contrato CucuSysModule, ModuleRegistry y los 14 módulos acoplables
  ├── lib/state/       ──▶ CucuSysController (salud 0–100, anti-flapping, alertas reconocidas y timeline)
  └── lib/ui/          ──▶ Topología NOC, Panel, Módulos, Detalle, Tráfico Live, SFTP y Consola
```

| Ruta | Contenido |
| :--- | :--- |
| [`lib/`](lib/) | Código fuente Dart/Flutter: modelos, servicios SSH/SFTP, bóveda, módulos y vistas NOC |
| [`linux/`](linux/) | Runner nativo Linux GTK 3 (barra de título oscura, bandeja del sistema y autostart) |
| [`assets/`](assets/) | Iconos de aplicación (48–512 px) e iconos de bandeja (`ok`, `warn`, `alert`) |
| [`packaging/`](packaging/) | Script [`build_deb.sh`](packaging/build_deb.sh) para empaquetar `.deb` |
| [`scripts/`](scripts/) | Validación de instalación y librerías multi-distro [`test-linux-pkg.sh`](scripts/test-linux-pkg.sh) |
| [`test/`](test/) | Suite de pruebas unitarias y de widgets Flutter |
| [`docs/`](docs/) | Guía técnica de arquitectura y módulos ([`docs/MODULOS.md`](docs/MODULOS.md)) |

### Instalación rápida

#### Opción 1 · Instalador unificado en un comando (Servidor 24/7 + Web o Escritorio)

```bash
# Modo Servidor 24/7 (cucusys-server + CucuSys Web + Nginx/HTTPS opcional + filtro IP + tokens)
curl -fsSL https://cucusoftware.com/sys/install.sh | sudo bash -s -- --server

# Modo Servidor desatendido con dominio HTTPS y filtro por IP
curl -fsSL https://cucusoftware.com/sys/install.sh | \
  sudo bash -s -- --server --domain cucusys.ejemplo.es --allow-ips 127.0.0.1,192.168.1.0/24

# Modo Escritorio Linux (Local + Monitor)
curl -fsSL https://cucusoftware.com/sys/install.sh | sudo bash -s -- --desktop
```

Al terminar `--server`, el instalador muestra el cuadro con la **URL de acceso Web / Modo Monitor**, el **token `admin`**, el **token `monitor` (solo lectura)** y el estado del filtro IP.

#### Opción 2 · Paquetes `.deb` locales

```bash
# Escritorio Linux
sudo apt install ./dist/cucusys_<versión>_amd64.deb

# Servidor Linux 24/7 sin entorno gráfico (auto-inicializa bóveda, token admin y servicio systemd)
sudo apt install ./dist/cucusys-server_<versión>_amd64.deb
```

Tras instalar el escritorio queda disponible en el menú de aplicaciones como **CucuSys** y desde terminal ejecutando `cucusys`.

### Compilación y pruebas

Requisitos: **Flutter SDK**, `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev` y `dpkg-deb`.

```bash
# Dependencias, análisis estático y pruebas
flutter pub get
flutter analyze --no-fatal-infos
flutter test

# Ejecutar en desarrollo
flutter run -d linux

# Compilar escritorio Linux y generar paquete .deb
flutter build linux --release
./packaging/build_deb.sh

# Compilar servidor 24/7 (binario AOT sin GTK/X11) + CucuSys Web y generar paquete .deb
./packaging/build_server_deb.sh --with-web
```

<details>
<summary><strong>Diagnóstico y rutas locales</strong></summary>

```bash
ls -la ~/.config/cucusys/               # bóveda cifrada vault.enc (permisos 600)
ls -la ~/.config/autostart/cucusys.desktop   # inicio automático opcional
ls -la ~/Downloads/CucuSys/             # descargas SFTP locales
```

</details>

### Documentación

* **[Arquitectura y Guía de Módulos](docs/MODULOS.md)** — cómo funciona la detección de módulos y cómo crear módulos nuevos.
* **[Licencias de terceros](THIRD_PARTY_LICENSES.md)** — listado completo de dependencias Dart/Flutter y herramientas externas opcionales (también accesible desde **Acerca de CucuSys**).

### Licencia

**CucuSys** es software libre distribuido bajo la licencia **GNU General Public License v3.0 (`GPL-3.0-only`)**.

* Copyright © 2026 **Robert Eduardo Murillo Orellana**
* Texto completo de la licencia: [LICENSE](LICENSE)
* Web oficial: [https://cucusoftware.com/sys/](https://cucusoftware.com/sys/)

---

## English

**CucuSys** is **Free & Open Source software (`GPL-3.0-only`)** built with **Flutter / Dart** (native Linux GTK desktop UI) to manage and monitor multiple Linux servers universally over **SSH/SFTP** with zero remote agents.

### Key Features

* **Universal Linux Server Management:** Add, edit, group, and search any VPS or bare-metal Linux host. Autofill from `sftp://user@host/path` URIs, import hosts from `~/.ssh/config`, and export/import profiles and monitoring templates as secret-free JSON.
* **Optimized SSH/SFTP & Host-Key TOFU:** Supports **SSH Agent (`ssh-agent` / `~/.ssh/config`)**, **SSH Private Key** (auto-discovered from `~/.ssh/` with optional passphrase), and **Password** auth, optional `sudo`, **SSH ControlMaster multiplexing**, and SSH host-key verification (*Trust On First Use*).
* **Real-Time NOC Console:** **Infrastructure Health Ring (0–100)**, interactive **Topology** graph with module satellites, **Dashboard** cards (CPU, RAM, Swap, disks, latency, uptime), global **Modules** catalog with fullscreen view, live timeline, and Linux system tray integration.
* **Advanced Monitoring & Reusable Templates:** Custom process count checks (`min`/`max`), per-mountpoint filesystem rules and **exact-byte logical filesystem groups**, inode monitoring (`df -i`), read-only (`ro`) and unmounted detection, time-windowed CPU averaging, combined SWAP thresholds (`%` + absolute MB), **anti-flapping**, scheduled maintenance windows, and **HTTP/HTTPS (TLS) & TCP health checks** with a website discovery wizard.
* **Alerts Center & External Notifications:** Permanently acknowledge expected alerts or snooze them for 1, 3, 7, 15, or 30 days, with optional external alert channels (**Telegram**, **ntfy / UnifiedPush**, **JSON Webhook**, and **SMTP**) supporting severity filters and cooldowns.
* **Deep Per-Server Control:** `systemd` service management (search, star-pinning, `start`/`stop`/`restart`, `journalctl`), one-click system updates, built-in **SFTP** browser (preview, download, open in system file manager), quick commands console, and interactive SSH terminal launcher.
* **Encrypted Local Vault (`AES-256-GCM`):** Stores server profiles, credentials, templates, and alert rules in `~/.config/cucusys/vault.enc` (`0600`) encrypted with **AES-256-GCM + PBKDF2-HMAC-SHA256**, with an optional master password.

### Built-in Modules (14)

`nginx` · `apache` · `letsencrypt` · `mail` (Postfix/Dovecot) · `fail2ban` (1-click install & jail editor) · `ssh_access` (`hosts.deny`/firewall/`sshd_config`) · `exposed_ports` · `auth_audit` (new SSH login IP alerts & system audit) · `relays` (Coturn, ntfy, HAProxy, Caddy, Cloudflared, Tailscale, etc.) · `wireguard` · `docker` · `storage_health` (`mdadm` RAID / ZFS / SMART) · `logstalgia` (60 FPS live log stream over SSH) · `linux_apps` (pinned and common Linux services).

See [`docs/MODULOS.md`](docs/MODULOS.md) for architecture details and how to register custom modules.

### Repository Structure

| Path | Contents |
| :--- | :--- |
| [`lib/`](lib/) | Dart/Flutter source code: models, SSH/SFTP services, encrypted vault, modules, and NOC UI |
| [`linux/`](linux/) | Native Linux GTK 3 runner (dark title bar, system tray, and autostart integration) |
| [`assets/`](assets/) | Application icons (48–512 px) and tray status icons (`ok`, `warn`, `alert`) |
| [`packaging/`](packaging/) | [`build_deb.sh`](packaging/build_deb.sh) Debian/Ubuntu `.deb` packaging script |
| [`scripts/`](scripts/) | [`test-linux-pkg.sh`](scripts/test-linux-pkg.sh) multi-distro package verification script |
| [`test/`](test/) | Unit and Flutter widget test suite |
| [`docs/`](docs/) | Module architecture guide ([`docs/MODULOS.md`](docs/MODULOS.md)) |

### Quick Install

```bash
sudo apt install ./dist/cucusys_<version>_amd64.deb
```

### Quick Build & Tests

Requirements: **Flutter SDK**, `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, and `dpkg-deb`.

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build linux --release
./packaging/build_deb.sh
```

### License

**CucuSys** is free software licensed under the **GNU General Public License v3.0 (`GPL-3.0-only`)**.

* Copyright © 2026 **Robert Eduardo Murillo Orellana**
* Full license text: [LICENSE](LICENSE)
* Third-party notices: [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)
* Official website: [https://cucusoftware.com/sys/](https://cucusoftware.com/sys/)
