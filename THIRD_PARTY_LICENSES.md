# Licencias y Software de Terceros — CucuSys

CucuSys utiliza las siguientes bibliotecas de código abierto y herramientas externas opcionales del ecosistema Linux.

## 1. Framework y paquetes Dart / Flutter incluidos en el binario

| Paquete | Versión | Licencia | Uso en CucuSys |
|---|---|---|---|
| **Flutter SDK** | 3.50.x | BSD-3-Clause | Motor gráfico e interfaz de escritorio Linux (GTK) |
| **Dart SDK** | 3.14.x | BSD-3-Clause | Lenguaje de programación y runtime AOT |
| **dartssh2** | 4.3.0 | MIT | Cliente nativo SSH/SFTP (autenticación por clave privada/contraseña, ejecución remota y transferencia SFTP) |
| **cryptography** | 2.9.0 | Apache-2.0 | Cifrado local de la bóveda con AES-256-GCM y derivación de clave PBKDF2-HMAC-SHA256 |
| **path** | 1.9.1 | BSD-3-Clause | Manipulación segura de rutas locales y POSIX remotas |
| **cupertino_icons** | 1.0.9 | MIT | Conjunto complementario de iconos |
| **crypto** *(transitiva)* | 3.0.8 | BSD-3-Clause | Primitivas criptográficas auxiliares |
| **pointycastle** *(transitiva)* | 4.0.0 | MIT | Algoritmos criptográficos utilizados por `dartssh2` |
| **pinenacl** *(transitiva)* | 0.6.0 | MIT | Criptografía Ed25519 / Curve25519 utilizada por `dartssh2` |
| **asn1lib** *(transitiva)* | 1.6.9 | BSD-2-Clause | Decodificación ASN.1 para claves SSH utilizada por `dartssh2` |

> El texto íntegro de las licencias de todos los paquetes Dart/Flutter compilados se incluye automáticamente en el paquete distribuido (`NOTICES.Z`) y puede consultarse desde **Acerca de CucuSys → Ver licencias completas**.

## 2. Bibliotecas y herramientas del sistema Linux (externas, no embebidas)

CucuSys interactúa con componentes estándar del sistema operativo cuando están presentes en el equipo del usuario:

| Herramienta / Biblioteca | Licencia | Uso en CucuSys |
|---|---|---|
| **GTK 3 (`libgtk-3`)** | LGPL-2.1+ | Ventana nativa, `GtkHeaderBar` y gestión de iconos de escritorio |
| **OpenSSH (`ssh`, `scp`)** | OpenSSH (BSD/ISC) | Conexiones en modo `ssh-agent` / `~/.ssh/config`, multiplexación `ControlMaster` y sesiones de terminal interactiva |
| **xdg-utils (`xdg-open`)** | MIT | Apertura de URIs `sftp://` en el gestor de archivos del escritorio |
| **Emuladores de terminal Linux** *(GNOME Terminal, kgx, Konsole, XFCE Terminal, Alacritty, Kitty)* | Varias (GPL/MIT/Apache) | Lanzamiento opcional de sesiones SSH interactivas |

## 3. Herramientas opcionales de terceros e inspiraciones

- **Logstalgia** *(Andrew Caudwell — Licencia GPL-3.0)*:
  - El módulo **Tráfico Live** de CucuSys incluye un visualizador propio implementado íntegramente desde cero en Dart/Flutter (`lib/ui/screens/logstalgia_live_view.dart`), sin incluir ni enlazar código fuente de Logstalgia.
  - Opcionalmente, si el usuario tiene instalado el paquete `logstalgia` en su sistema (`sudo apt install logstalgia`), CucuSys ofrece un botón para lanzar el binario externo mediante una tubería estándar de shell (`ssh ... | logstalgia -`).

## 4. Software gestionado remotamente en los servidores

CucuSys ejecuta comandos administrativos estándar por SSH para consultar o controlar servicios instalados en los servidores del usuario (como `systemd`/`journalctl`, `nginx`, `apache2`/`httpd`, `certbot`, `postfix`, `dovecot`, `fail2ban`, `wireguard-tools`, `docker`, etc.). Ninguno de estos programas se distribuye ni se incluye dentro del paquete `.deb` de CucuSys.

## 5. Aviso sobre marcas comerciales

Todos los nombres de productos, logotipos y marcas mencionadas en la aplicación o en su documentación (como Linux, Ubuntu, Nginx, Apache, Let's Encrypt, Postfix, Dovecot, WireGuard, Docker, Fail2Ban, Emby, ZoneMinder, Logstalgia, entre otros) pertenecen a sus respectivos propietarios. CucuSys es un proyecto independiente sin afiliación, patrocinio ni respaldo oficial por parte de dichas organizaciones.
