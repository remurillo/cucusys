#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export PATH="$HOME/flutter/bin:$PATH"

VERSION="$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d'+' -f1)"
ARCH="$(dpkg --print-architecture 2>/dev/null || echo amd64)"
PKG_NAME="cucusys-server"
STAGE_DIR="$ROOT_DIR/build/deb_stage/${PKG_NAME}_${VERSION}_${ARCH}"
DIST_DIR="$ROOT_DIR/dist"
DEB_FILE="$DIST_DIR/${PKG_NAME}_${VERSION}_${ARCH}.deb"
BIN_OUT="$ROOT_DIR/build/cucusys-server"
WEB_BUILD_DIR="$ROOT_DIR/build/web"
WITH_WEB="${1:-}"

if [ "$WITH_WEB" = "--with-web" ]; then
  echo "Compilando CucuSys Web (Flutter Web release, 100% local sin CDN externo)..."
  flutter build web --release --no-web-resources-cdn -t lib/main_web.dart
fi

echo "Compilando cucusys-server (binario AOT Dart puro, sin dependencias GTK/X11)..."
mkdir -p "$ROOT_DIR/build"
dart compile exe \
  --packages="$ROOT_DIR/.dart_tool/package_config.json" \
  "$ROOT_DIR/bin/cucusys_server.dart" \
  -o "$BIN_OUT"

rm -rf "$STAGE_DIR"
mkdir -p \
  "$STAGE_DIR/DEBIAN" \
  "$STAGE_DIR/usr/bin" \
  "$STAGE_DIR/usr/lib/cucusys-server" \
  "$STAGE_DIR/etc" \
  "$STAGE_DIR/etc/sudoers.d" \
  "$STAGE_DIR/lib/systemd/system" \
  "$STAGE_DIR/usr/share/doc/cucusys-server" \
  "$DIST_DIR"

# Binario nativo sin entorno gráfico
cp "$BIN_OUT" "$STAGE_DIR/usr/bin/cucusys-server"
chmod 755 "$STAGE_DIR/usr/bin/cucusys-server"

# Helper restringido de root para configurar dominio/Nginx/Certbot y filtro IP desde el panel
cp "$ROOT_DIR/packaging/cucusys-web-domain-helper.sh" "$STAGE_DIR/usr/lib/cucusys-server/cucusys-web-domain-helper"
chmod 755 "$STAGE_DIR/usr/lib/cucusys-server/cucusys-web-domain-helper"

# Regla sudoers estricta: el usuario cucusys SOLO puede invocar el helper de dominio/IP
cat > "$STAGE_DIR/etc/sudoers.d/cucusys-server" << 'EOF'
cucusys ALL=(root) NOPASSWD: /usr/lib/cucusys-server/cucusys-web-domain-helper *
EOF
chmod 440 "$STAGE_DIR/etc/sudoers.d/cucusys-server"

# Archivo de configuración por defecto (conffile)
WEB_ENV_LINE="# CUCUSYS_WEB_DIR=/usr/share/cucusys-server/web"
if [ -f "$WEB_BUILD_DIR/index.html" ]; then
  mkdir -p "$STAGE_DIR/usr/share/cucusys-server/web"
  cp -a "$WEB_BUILD_DIR/." "$STAGE_DIR/usr/share/cucusys-server/web/"
  WEB_ENV_LINE="CUCUSYS_WEB_DIR=/usr/share/cucusys-server/web"
fi

cat > "$STAGE_DIR/etc/cucusys-server.env" << EOF
# Configuración del daemon cucusys-server (Modo Servidor 24/7)
# Por seguridad escucha en loopback (127.0.0.1) por defecto.
# Para acceso remoto usa un proxy inverso TLS (Nginx/Caddy) o tu red privada.
CUCUSYS_BIND=127.0.0.1:8790
CUCUSYS_DATA_DIR=/var/lib/cucusys-server
CUCUSYS_HISTORY_DAYS=14
# Interfaz estática de CucuSys Web (servida automáticamente en /)
${WEB_ENV_LINE}
# Filtro nativo por IP / subred CIDR (vacío = sin restricción interna; aplica a Web y API)
# Ejemplo: CUCUSYS_ALLOW_IPS=127.0.0.1,192.168.1.0/24,203.0.113.10
# CUCUSYS_ALLOW_IPS=
# Proxies inversos de confianza para leer X-Forwarded-For / X-Real-IP (Nginx/Caddy local)
CUCUSYS_TRUSTED_PROXIES=127.0.0.1,::1
# Protección anti fuerza bruta (fallos 401 en 5 min -> bloqueo temporal 429)
CUCUSYS_AUTH_MAX_FAILURES=10
CUCUSYS_AUTH_BLOCK_MINUTES=15
EOF
chmod 640 "$STAGE_DIR/etc/cucusys-server.env"

# Unidad systemd endurecida
cat > "$STAGE_DIR/lib/systemd/system/cucusys-server.service" << 'EOF'
[Unit]
Description=CucuSys Server — Monitorización Linux 24/7 y API NOC
Documentation=https://github.com/remurillo/cucusys
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=cucusys
Group=cucusys
EnvironmentFile=-/etc/cucusys-server.env
StateDirectory=cucusys-server
StateDirectoryMode=0700
WorkingDirectory=/var/lib/cucusys-server
ExecStart=/usr/bin/cucusys-server serve
Restart=on-failure
RestartSec=5
PrivateTmp=true
ProtectKernelTunables=true
ProtectControlGroups=true
LockPersonality=true

[Install]
WantedBy=multi-user.target
EOF
chmod 644 "$STAGE_DIR/lib/systemd/system/cucusys-server.service"

# Documentación y licencias
DOC_DIR="$STAGE_DIR/usr/share/doc/cucusys-server"
cp "$ROOT_DIR/LICENSE" "$DOC_DIR/LICENSE"
cp "$ROOT_DIR/README.md" "$DOC_DIR/README.md"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$DOC_DIR/THIRD_PARTY_LICENSES.md"
chmod 644 "$DOC_DIR/LICENSE" "$DOC_DIR/"*.md

# Registrar archivo de configuración como conffile
cat > "$STAGE_DIR/DEBIAN/conffiles" << 'EOF'
/etc/cucusys-server.env
EOF

INSTALLED_SIZE="$(du -sk "$STAGE_DIR/usr" "$STAGE_DIR/etc" "$STAGE_DIR/lib" | awk '{s+=$1} END {print s}')"

# Metadatos Debian (sin GTK, sin X11, sin Wayland)
cat > "$STAGE_DIR/DEBIAN/control" << EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: admin
Priority: optional
Architecture: ${ARCH}
Installed-Size: ${INSTALLED_SIZE}
Depends: libc6, openssh-client, sudo
Maintainer: CucuSoftware <packages@cucusoftware.com>
Homepage: https://cucusoftware.com/sys/
Description: Daemon headless 24/7 de CucuSys para monitorización Linux y API NOC
 cucusys-server ejecuta el motor completo de monitorización SSH, reglas
 avanzadas, healthchecks, notificaciones externas (incluyendo recuperación) e
 historial persistente sin entorno gráfico (sin GTK ni X11). Expone una API
 REST + WebSocket autenticada por tokens con roles monitor y admin.
EOF

cat > "$STAGE_DIR/DEBIAN/postinst" << 'EOF'
#!/bin/sh
set -e

if ! getent group cucusys >/dev/null 2>&1; then
  addgroup --system cucusys >/dev/null 2>&1 || groupadd -r cucusys || true
fi

if ! getent passwd cucusys >/dev/null 2>&1; then
  adduser --system --ingroup cucusys --home /var/lib/cucusys-server --shell /usr/sbin/nologin --no-create-home cucusys >/dev/null 2>&1 \
    || useradd -r -g cucusys -d /var/lib/cucusys-server -s /usr/sbin/nologin cucusys || true
fi

mkdir -p /var/lib/cucusys-server
chown cucusys:cucusys /var/lib/cucusys-server
chmod 700 /var/lib/cucusys-server

if [ -f /etc/cucusys-server.env ]; then
  chown root:cucusys /etc/cucusys-server.env || true
  chmod 640 /etc/cucusys-server.env || true
fi

# Migrar configuración Nginx antigua si tenía Connection "upgrade" incondicional
if [ -f /etc/nginx/sites-available/cucusys-server.conf ] && \
   grep -q 'proxy_set_header Connection "upgrade";' /etc/nginx/sites-available/cucusys-server.conf; then
  grep -q 'cucusys_connection_upgrade' /etc/nginx/sites-available/cucusys-server.conf || \
    sed -i '1i map $http_upgrade $cucusys_connection_upgrade { default upgrade; "" close; }\n' /etc/nginx/sites-available/cucusys-server.conf
  sed -i 's/proxy_set_header Connection "upgrade";/proxy_set_header Connection $cucusys_connection_upgrade;/g' /etc/nginx/sites-available/cucusys-server.conf
  if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
    systemctl reload nginx >/dev/null 2>&1 || true
  fi
fi

if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
fi

# En instalación directa del .deb (si no lo invoca install.sh), inicializar bóveda,
# generar token admin inicial si aún no existe, arrancar servicio y mostrar datos de acceso.
if [ "${CUCUSYS_SKIP_AUTO_INIT:-0}" != "1" ]; then
  if [ ! -f /var/lib/cucusys-server/vault.enc ]; then
    INIT_OUT="$(su -s /bin/sh cucusys -c 'cucusys-server init --data-dir /var/lib/cucusys-server --no-env-file' 2>&1 || true)"
    ADMIN_TOK="$(printf '%s\n' "$INIT_OUT" | grep -oE 'cucusys_adm_[A-Za-z0-9_-]+' | head -n1 || true)"
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
      systemctl enable --now cucusys-server.service >/dev/null 2>&1 || true
    fi
    echo ""
    echo "========================================================================"
    echo "  cucusys-server instalado y en marcha"
    echo "========================================================================"
    echo "  URL local      : http://127.0.0.1:8790"
    echo "  Configuración  : /etc/cucusys-server.env"
    if [ -n "$ADMIN_TOK" ]; then
      echo "  Token ADMIN    : $ADMIN_TOK"
      printf 'URL local: http://127.0.0.1:8790\nToken ADMIN inicial: %s\n' "$ADMIN_TOK" > /var/lib/cucusys-server/initial-credentials.txt
      chown root:root /var/lib/cucusys-server/initial-credentials.txt
      chmod 600 /var/lib/cucusys-server/initial-credentials.txt
      echo "  (Copia root-only guardada en /var/lib/cucusys-server/initial-credentials.txt)"
    fi
    echo "  Tip: para configurar dominio HTTPS + filtro IP usa install.sh --server"
    echo "========================================================================"
    echo ""
  else
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
      systemctl try-restart cucusys-server.service >/dev/null 2>&1 || true
    fi
    echo "cucusys-server actualizado (se conservó /var/lib/cucusys-server/vault.enc y /etc/cucusys-server.env)."
  fi
fi
exit 0
EOF

cat > "$STAGE_DIR/DEBIAN/prerm" << 'EOF'
#!/bin/sh
set -e
if [ "$1" = "remove" ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl stop cucusys-server.service >/dev/null 2>&1 || true
  systemctl disable cucusys-server.service >/dev/null 2>&1 || true
fi
exit 0
EOF

cat > "$STAGE_DIR/DEBIAN/postrm" << 'EOF'
#!/bin/sh
set -e
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
fi
exit 0
EOF

chmod 755 "$STAGE_DIR/DEBIAN/postinst" "$STAGE_DIR/DEBIAN/prerm" "$STAGE_DIR/DEBIAN/postrm"

dpkg-deb --build --root-owner-group "$STAGE_DIR" "$DEB_FILE"
echo "✓ Paquete servidor generado: $DEB_FILE"
