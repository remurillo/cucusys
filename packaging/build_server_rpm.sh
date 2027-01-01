#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export PATH="$HOME/flutter/bin:$PATH"

command -v rpmbuild >/dev/null 2>&1 || {
  echo "ERROR: falta rpmbuild (instálalo con: sudo apt install rpm)" >&2
  exit 1
}

VERSION="$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d'+' -f1)"
ARCH="x86_64"
PKG_NAME="cucusys-server"
DIST_DIR="$ROOT_DIR/dist"
RPM_FILE="$DIST_DIR/${PKG_NAME}-${VERSION}-1.${ARCH}.rpm"
BIN_OUT="$ROOT_DIR/build/cucusys-server"
WEB_BUILD_DIR="$ROOT_DIR/build/web"
WITH_WEB="${1:-}"

if [ "$WITH_WEB" = "--with-web" ]; then
  echo "Compilando CucuSys Web (Flutter Web release, 100% local sin CDN externo)..."
  flutter build web --release --no-web-resources-cdn -t lib/main_web.dart
fi

if [ ! -x "$BIN_OUT" ] || [ "$WITH_WEB" = "--with-web" ]; then
  echo "Compilando cucusys-server (binario AOT Dart puro, sin dependencias GTK/X11)..."
  mkdir -p "$ROOT_DIR/build"
  dart compile exe \
    --packages="$ROOT_DIR/.dart_tool/package_config.json" \
    "$ROOT_DIR/bin/cucusys_server.dart" \
    -o "$BIN_OUT"
fi

TOPDIR="$(mktemp -d)"
trap 'rm -rf "$TOPDIR"' EXIT
mkdir -p "$TOPDIR"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS} "$DIST_DIR"

STAGE_DIR="$TOPDIR/stage"
mkdir -p \
  "$STAGE_DIR/usr/bin" \
  "$STAGE_DIR/usr/lib/cucusys-server" \
  "$STAGE_DIR/etc/sudoers.d" \
  "$STAGE_DIR/usr/lib/systemd/system" \
  "$STAGE_DIR/usr/share/doc/cucusys-server"

cp "$BIN_OUT" "$STAGE_DIR/usr/bin/cucusys-server"
chmod 755 "$STAGE_DIR/usr/bin/cucusys-server"

cp "$ROOT_DIR/packaging/cucusys-web-domain-helper.sh" "$STAGE_DIR/usr/lib/cucusys-server/cucusys-web-domain-helper"
chmod 755 "$STAGE_DIR/usr/lib/cucusys-server/cucusys-web-domain-helper"

cat > "$STAGE_DIR/etc/sudoers.d/cucusys-server" << 'EOF'
cucusys ALL=(root) NOPASSWD: /usr/lib/cucusys-server/cucusys-web-domain-helper *
EOF
chmod 440 "$STAGE_DIR/etc/sudoers.d/cucusys-server"

WEB_ENV_LINE="# CUCUSYS_WEB_DIR=/usr/share/cucusys-server/web"
WEB_FILES_ENTRY=""
if [ -f "$WEB_BUILD_DIR/index.html" ]; then
  mkdir -p "$STAGE_DIR/usr/share/cucusys-server/web"
  cp -a "$WEB_BUILD_DIR/." "$STAGE_DIR/usr/share/cucusys-server/web/"
  WEB_ENV_LINE="CUCUSYS_WEB_DIR=/usr/share/cucusys-server/web"
  WEB_FILES_ENTRY="/usr/share/cucusys-server/web"
fi

cat > "$STAGE_DIR/etc/cucusys-server.env" << EOF
# Configuración del daemon cucusys-server (Modo Servidor 24/7)
CUCUSYS_BIND=127.0.0.1:8790
CUCUSYS_DATA_DIR=/var/lib/cucusys-server
CUCUSYS_HISTORY_DAYS=14
${WEB_ENV_LINE}
# CUCUSYS_ALLOW_IPS=
CUCUSYS_TRUSTED_PROXIES=127.0.0.1,::1
CUCUSYS_AUTH_MAX_FAILURES=10
CUCUSYS_AUTH_BLOCK_MINUTES=15
EOF
chmod 640 "$STAGE_DIR/etc/cucusys-server.env"

cat > "$STAGE_DIR/usr/lib/systemd/system/cucusys-server.service" << 'EOF'
[Unit]
Description=CucuSys Server — Monitorización Linux 24/7 y API NOC
Documentation=https://cucusoftware.com/sys/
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
chmod 644 "$STAGE_DIR/usr/lib/systemd/system/cucusys-server.service"

cp "$ROOT_DIR/LICENSE" "$STAGE_DIR/usr/share/doc/cucusys-server/LICENSE"
cp "$ROOT_DIR/README.md" "$STAGE_DIR/usr/share/doc/cucusys-server/README.md"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$STAGE_DIR/usr/share/doc/cucusys-server/THIRD_PARTY_LICENSES.md"
chmod 644 "$STAGE_DIR/usr/share/doc/cucusys-server/"*

SPEC="$TOPDIR/SPECS/${PKG_NAME}.spec"
cat > "$SPEC" <<SPEC
%define debug_package %{nil}
%define __os_install_post %{nil}
%define _build_id_links none

Name:           ${PKG_NAME}
Version:        ${VERSION}
Release:        1
Summary:        Daemon headless 24/7 de CucuSys para monitorización Linux y API NOC
License:        GPL-3.0-only
URL:            https://cucusoftware.com/sys/
AutoReqProv:    no
Requires:       glibc, openssh-clients, sudo, shadow-utils

%description
cucusys-server ejecuta el motor completo de monitorización SSH, reglas
avanzadas, healthchecks, notificaciones externas (incluyendo recuperación) e
historial persistente sin entorno gráfico (sin GTK ni X11). Expone una API
REST + WebSocket autenticada por tokens con roles monitor y admin y sirve
CucuSys Web.

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}
cp -a "${STAGE_DIR}/." %{buildroot}/

%pre
if ! getent group cucusys >/dev/null 2>&1; then
  groupadd -r cucusys || true
fi
if ! getent passwd cucusys >/dev/null 2>&1; then
  useradd -r -g cucusys -d /var/lib/cucusys-server -s /sbin/nologin -M cucusys || true
fi

%post
mkdir -p /var/lib/cucusys-server
chown cucusys:cucusys /var/lib/cucusys-server
chmod 700 /var/lib/cucusys-server
if [ -f /etc/cucusys-server.env ]; then
  chown root:cucusys /etc/cucusys-server.env || true
  chmod 640 /etc/cucusys-server.env || true
fi
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
fi
if [ "\${CUCUSYS_SKIP_AUTO_INIT:-0}" != "1" ]; then
  if [ ! -f /var/lib/cucusys-server/vault.enc ]; then
    INIT_OUT="\$(su -s /bin/sh cucusys -c 'cucusys-server init --data-dir /var/lib/cucusys-server --no-env-file' 2>&1 || true)"
    ADMIN_TOK="\$(printf '%s\n' "\$INIT_OUT" | grep -oE 'cucusys_adm_[A-Za-z0-9_-]+' | head -n1 || true)"
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
      systemctl enable --now cucusys-server.service >/dev/null 2>&1 || true
    fi
    if [ -n "\$ADMIN_TOK" ]; then
      printf 'URL local: http://127.0.0.1:8790\nToken ADMIN inicial: %s\n' "\$ADMIN_TOK" > /var/lib/cucusys-server/initial-credentials.txt
      chown root:root /var/lib/cucusys-server/initial-credentials.txt
      chmod 600 /var/lib/cucusys-server/initial-credentials.txt
    fi
  else
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
      systemctl try-restart cucusys-server.service >/dev/null 2>&1 || true
    fi
  fi
fi

%preun
if [ "\$1" = "0" ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl stop cucusys-server.service >/dev/null 2>&1 || true
  systemctl disable cucusys-server.service >/dev/null 2>&1 || true
fi

%postun
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
fi

%files
/usr/bin/cucusys-server
/usr/lib/cucusys-server/cucusys-web-domain-helper
%config(noreplace) %attr(640, root, cucusys) /etc/cucusys-server.env
%attr(440, root, root) /etc/sudoers.d/cucusys-server
/usr/lib/systemd/system/cucusys-server.service
/usr/share/doc/cucusys-server
${WEB_FILES_ENTRY}
SPEC

rpmbuild -bb \
  --define "_rpmformat 4" \
  --define "_buildhost cucusoftware" \
  --target "$ARCH" \
  --define "_topdir $TOPDIR" \
  "$SPEC" >/dev/null

BUILT="$(find "$TOPDIR/RPMS" -name '*.rpm' | head -n 1)"
cp -f "$BUILT" "$RPM_FILE"
echo "✓ Paquete servidor RPM generado: $RPM_FILE"
ls -lh "$RPM_FILE"
