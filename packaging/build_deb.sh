#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export PATH="$HOME/flutter/bin:$PATH"

VERSION="$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d'+' -f1)"
ARCH="$(dpkg --print-architecture 2>/dev/null || echo amd64)"
PKG_NAME="cucusys"
STAGE_DIR="$ROOT_DIR/build/deb_stage/${PKG_NAME}_${VERSION}_${ARCH}"
DIST_DIR="$ROOT_DIR/dist"
DEB_FILE="$DIST_DIR/${PKG_NAME}_${VERSION}_${ARCH}.deb"
BUNDLE_DIR="$ROOT_DIR/build/linux/x64/release/bundle"

if [ ! -f "$BUNDLE_DIR/cucusys" ]; then
  echo "Compilando CucuSys en modo release..."
  flutter build linux --release
fi

rm -rf "$STAGE_DIR"
mkdir -p \
  "$STAGE_DIR/DEBIAN" \
  "$STAGE_DIR/opt/cucusys" \
  "$STAGE_DIR/usr/bin" \
  "$STAGE_DIR/usr/share/applications" \
  "$DIST_DIR"

# Copiar bundle release completo
cp -a "$BUNDLE_DIR/." "$STAGE_DIR/opt/cucusys/"
chmod 755 "$STAGE_DIR/opt/cucusys/cucusys"

# Symlink ejecutable en /usr/bin
ln -s /opt/cucusys/cucusys "$STAGE_DIR/usr/bin/cucusys"

# Instalar iconos en tema hicolor
for sz in 48 64 128 256 512; do
  ICON_DIR="$STAGE_DIR/usr/share/icons/hicolor/${sz}x${sz}/apps"
  mkdir -p "$ICON_DIR"
  cp "$ROOT_DIR/assets/icons/cucusys_${sz}.png" "$ICON_DIR/cucusys.png"
  chmod 644 "$ICON_DIR/cucusys.png"
done

# Documentación y licencias de terceros
DOC_DIR="$STAGE_DIR/usr/share/doc/cucusys"
mkdir -p "$DOC_DIR"
cp "$ROOT_DIR/LICENSE" "$DOC_DIR/LICENSE"
cp "$ROOT_DIR/README.md" "$DOC_DIR/README.md"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$DOC_DIR/THIRD_PARTY_LICENSES.md"
cp "$ROOT_DIR/docs/MODULOS.md" "$DOC_DIR/MODULOS.md"
chmod 644 "$DOC_DIR/LICENSE" "$DOC_DIR/"*.md

# Archivo .desktop para GNOME / Ubuntu / KDE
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
Categories=System;Network;Monitor;
Keywords=ssh;sftp;linux;server;vps;systemd;nginx;apache;postfix;dovecot;mail;wireguard;fail2ban;
StartupNotify=true
StartupWMClass=com.cucusys.cucusys
EOF
chmod 644 "$STAGE_DIR/usr/share/applications/cucusys.desktop"

INSTALLED_SIZE="$(du -sk "$STAGE_DIR/opt" "$STAGE_DIR/usr" | awk '{s+=$1} END {print s}')"

# Metadatos Debian
cat > "$STAGE_DIR/DEBIAN/control" << EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: admin
Priority: optional
Architecture: ${ARCH}
Installed-Size: ${INSTALLED_SIZE}
Depends: libgtk-3-0t64 | libgtk-3-0, liblzma5, libstdc++6, openssh-client
Recommends: xdg-utils, libayatana-appindicator3-1 | libappindicator3-1
Maintainer: CucuSoftware <packages@cucusoftware.com>
Homepage: https://cucusoftware.com/sys/
Description: Consola modular de administración de servidores Linux
 CucuSys es una aplicación de escritorio nativa para Linux que permite
 monitorizar y administrar múltiples servidores Linux mediante SSH/SFTP,
 controlar servicios systemd, gestionar módulos acoplables (Nginx, Apache,
 Let's Encrypt, Correo/Postfix, Fail2Ban, WireGuard, Docker) y almacenar perfiles
 en una bóveda local cifrada AES-256-GCM.
EOF

cat > "$STAGE_DIR/DEBIAN/postinst" << 'EOF'
#!/bin/sh
set -e
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
exit 0
EOF

cat > "$STAGE_DIR/DEBIAN/postrm" << 'EOF'
#!/bin/sh
set -e
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
exit 0
EOF

chmod 755 "$STAGE_DIR/DEBIAN/postinst" "$STAGE_DIR/DEBIAN/postrm"

dpkg-deb --build --root-owner-group "$STAGE_DIR" "$DEB_FILE"
echo "✓ Paquete generado: $DEB_FILE"
ls -lh "$DEB_FILE"
