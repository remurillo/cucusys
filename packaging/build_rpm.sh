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
PKG_NAME="cucusys"
DIST_DIR="$ROOT_DIR/dist"
RPM_FILE="$DIST_DIR/${PKG_NAME}-${VERSION}-1.${ARCH}.rpm"
BUNDLE_DIR="$ROOT_DIR/build/linux/x64/release/bundle"

if [ ! -f "$BUNDLE_DIR/cucusys" ]; then
  echo "Compilando CucuSys en modo release..."
  flutter build linux --release
fi

TOPDIR="$(mktemp -d)"
trap 'rm -rf "$TOPDIR"' EXIT
mkdir -p "$TOPDIR"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS} "$DIST_DIR"

STAGE_DIR="$TOPDIR/stage"
mkdir -p \
  "$STAGE_DIR/opt/cucusys" \
  "$STAGE_DIR/usr/bin" \
  "$STAGE_DIR/usr/share/applications" \
  "$STAGE_DIR/usr/share/doc/cucusys"

cp -a "$BUNDLE_DIR/." "$STAGE_DIR/opt/cucusys/"
chmod 755 "$STAGE_DIR/opt/cucusys/cucusys"
ln -s /opt/cucusys/cucusys "$STAGE_DIR/usr/bin/cucusys"

for sz in 48 64 128 256 512; do
  ICON_DIR="$STAGE_DIR/usr/share/icons/hicolor/${sz}x${sz}/apps"
  mkdir -p "$ICON_DIR"
  cp "$ROOT_DIR/assets/icons/cucusys_${sz}.png" "$ICON_DIR/cucusys.png"
  chmod 644 "$ICON_DIR/cucusys.png"
done

cp "$ROOT_DIR/LICENSE" "$STAGE_DIR/usr/share/doc/cucusys/LICENSE"
cp "$ROOT_DIR/README.md" "$STAGE_DIR/usr/share/doc/cucusys/README.md"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$STAGE_DIR/usr/share/doc/cucusys/THIRD_PARTY_LICENSES.md"
cp "$ROOT_DIR/docs/MODULOS.md" "$STAGE_DIR/usr/share/doc/cucusys/MODULOS.md"
chmod 644 "$STAGE_DIR/usr/share/doc/cucusys/"*

cat > "$STAGE_DIR/usr/share/applications/cucusys.desktop" << 'EOF'
[Desktop Entry]
Version=1.0
Type=Application
Name=CucuSys
GenericName=Administrador de Servidores Linux
Comment=Consola modular NOC para gestionar servidores Linux, servicios systemd, SSL, correo, VPN y SFTP
Exec=/usr/bin/cucusys
Icon=cucusys
Terminal=false
Categories=System;Monitor;
Keywords=ssh;sftp;linux;server;vps;systemd;nginx;apache;postfix;dovecot;mail;wireguard;fail2ban;
StartupNotify=true
StartupWMClass=com.cucusys.cucusys
EOF
chmod 644 "$STAGE_DIR/usr/share/applications/cucusys.desktop"

SPEC="$TOPDIR/SPECS/${PKG_NAME}.spec"
cat > "$SPEC" <<SPEC
%define debug_package %{nil}
%define __os_install_post %{nil}
%define _build_id_links none

Name:           ${PKG_NAME}
Version:        ${VERSION}
Release:        1
Summary:        Consola modular de administración de servidores Linux
License:        GPL-3.0-only
URL:            https://cucusoftware.com/sys/
AutoReqProv:    no
Requires:       gtk3, xz-libs, libstdc++, openssh-clients
Recommends:     xdg-utils, libayatana-appindicator-gtk3

%description
CucuSys es una aplicación de escritorio nativa para Linux que permite
monitorizar y administrar múltiples servidores Linux mediante SSH/SFTP,
controlar servicios systemd, gestionar 14 módulos acoplables (Nginx, Apache,
Let's Encrypt, Correo/Postfix, Fail2Ban, WireGuard, Docker) y almacenar perfiles
en una bóveda local cifrada AES-256-GCM.

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}
cp -a "${STAGE_DIR}/." %{buildroot}/

%post
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi

%postun
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi

%files
/opt/cucusys
/usr/bin/cucusys
/usr/share/applications/cucusys.desktop
/usr/share/doc/cucusys
/usr/share/icons/hicolor/48x48/apps/cucusys.png
/usr/share/icons/hicolor/64x64/apps/cucusys.png
/usr/share/icons/hicolor/128x128/apps/cucusys.png
/usr/share/icons/hicolor/256x256/apps/cucusys.png
/usr/share/icons/hicolor/512x512/apps/cucusys.png
SPEC

rpmbuild -bb \
  --define "_rpmformat 4" \
  --define "_buildhost cucusoftware" \
  --target "$ARCH" \
  --define "_topdir $TOPDIR" \
  "$SPEC" >/dev/null

BUILT="$(find "$TOPDIR/RPMS" -name '*.rpm' | head -n 1)"
cp -f "$BUILT" "$RPM_FILE"
echo "✓ Paquete RPM generado: $RPM_FILE"
ls -lh "$RPM_FILE"
