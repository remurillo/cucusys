#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# CucuSys — Instalador unificado Linux (Servidor 24/7 + Web / Escritorio)
#
# Uso recomendado:
#   curl -fsSL https://cucusoftware.com/sys/install.sh | sudo bash -s -- --server
#   curl -fsSL https://cucusoftware.com/sys/install.sh | sudo bash -s -- --desktop
#
# Modo servidor con dominio HTTPS y filtro por IP en un solo comando:
#   curl -fsSL https://cucusoftware.com/sys/install.sh | \
#     sudo bash -s -- --server --domain cucusys.ejemplo.es --allow-ips 127.0.0.1,192.168.1.0/24
# ==============================================================================

REPO="${CUCUSYS_REPO:-remurillo/cucusys}"
REPO_BASE="${CUCUSYS_REPO_URL:-https://repo.cucusoftware.com/sys/app}"
MODE=""
DEB_PATH=""
VERSION=""
DOMAIN=""
CERTBOT_EMAIL=""
BIND_ADDR=""
PORT="8790"
ALLOW_IPS=""
TRUSTED_PROXIES="127.0.0.1,::1"
CREATE_MONITOR_TOKEN="ask"
MONITOR_SELF="ask"
NON_INTERACTIVE=0
SKIP_SSL=0
RECONFIGURE=0

COLOR_CYAN='\033[0;36m'
COLOR_GREEN='\033[0;32m'
COLOR_AMBER='\033[0;33m'
COLOR_RED='\033[0;31m'
COLOR_BOLD='\033[1m'
COLOR_RESET='\033[0m'

log_info()  { printf "%b[CucuSys]%b %s\n" "$COLOR_CYAN" "$COLOR_RESET" "$*"; }
log_ok()    { printf "%b[  OK   ]%b %s\n" "$COLOR_GREEN" "$COLOR_RESET" "$*"; }
log_warn()  { printf "%b[ AVISO ]%b %s\n" "$COLOR_AMBER" "$COLOR_RESET" "$*"; }
log_err()   { printf "%b[ ERROR ]%b %s\n" "$COLOR_RED" "$COLOR_RESET" "$*" >&2; }

usage() {
  cat << 'EOF'
CucuSys — Instalador unificado para Linux (Debian / Ubuntu)

Uso:
  sudo bash install.sh --server [opciones]
  sudo bash install.sh --desktop [opciones]

Modos:
  --server                    Instala y configura cucusys-server (daemon 24/7 + API + Web + systemd)
  --desktop                   Instala CucuSys Desktop (aplicación de escritorio Linux)

Opciones comunes:
  --deb RUTA                  Instala un archivo .deb local en lugar de descargarlo del repositorio oficial
  --version TAG               Versión/tag concreto de GitHub Releases (ej. v1.1.4; por defecto: última en repo.cucusoftware.com)
  --non-interactive           No pregunta por teclado; usa flags o valores por defecto

Opciones para --server:
  --domain DOMINIO            Configura proxy inverso Nginx + WebSocket + HTTPS Let's Encrypt (ej. cucusys.ejemplo.es)
  --email CORREO              Correo para Let's Encrypt (opcional)
  --skip-ssl                  Configura Nginx en HTTP sin ejecutar certbot todavía
  --port PUERTO               Puerto interno de escucha (por defecto: 8790)
  --bind HOST:PUERTO          Dirección de escucha exacta (sobrescribe --port)
  --allow-ips LISTA           Lista blanca de IPs/CIDR (ej. 127.0.0.1,192.168.1.0/24,203.0.113.10)
  --trusted-proxies LISTA     Proxies inversos de confianza (por defecto: 127.0.0.1,::1 o "none")
  --with-monitor-token        Genera también un token adicional con rol monitor (solo lectura)
  --no-monitor-token          Genera únicamente el token admin inicial
  --monitor-self              Autoriza y añade automáticamente este propio servidor (127.0.0.1) al panel
  --no-monitor-self           No registra automáticamente este propio servidor
  --reconfigure               Repite el asistente de configuración aunque cucusys-server ya esté instalado
  -h, --help                  Muestra esta ayuda
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --server) MODE="server"; shift ;;
    --desktop) MODE="desktop"; shift ;;
    --deb) DEB_PATH="${2:-}"; shift 2 ;;
    --version) VERSION="${2:-}"; shift 2 ;;
    --domain) DOMAIN="${2:-}"; shift 2 ;;
    --email) CERTBOT_EMAIL="${2:-}"; shift 2 ;;
    --port) PORT="${2:-8790}"; shift 2 ;;
    --bind) BIND_ADDR="${2:-}"; shift 2 ;;
    --allow-ips) ALLOW_IPS="${2:-}"; shift 2 ;;
    --trusted-proxies) TRUSTED_PROXIES="${2:-}"; shift 2 ;;
    --with-monitor-token) CREATE_MONITOR_TOKEN="yes"; shift ;;
    --no-monitor-token) CREATE_MONITOR_TOKEN="no"; shift ;;
    --monitor-self) MONITOR_SELF="yes"; shift ;;
    --no-monitor-self) MONITOR_SELF="no"; shift ;;
    --non-interactive|-y) NON_INTERACTIVE=1; shift ;;
    --skip-ssl) SKIP_SSL=1; shift ;;
    --reconfigure) RECONFIGURE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) log_err "Opción desconocida: $1"; usage; exit 2 ;;
  esac
done

prompt_read() {
  local prompt="$1"
  local default_val="${2:-}"
  local reply=""
  if [ "$NON_INTERACTIVE" -eq 1 ]; then
    printf '%s' "$default_val"
    return 0
  fi
  if [ -r /dev/tty ]; then
    printf "%s" "$prompt" > /dev/tty
    IFS= read -r reply < /dev/tty || true
  fi
  if [ -z "$reply" ]; then
    printf '%s' "$default_val"
  else
    printf '%s' "$reply"
  fi
}

require_root() {
  if [ "$(id -u)" -ne 0 ]; then
    log_err "Este instalador debe ejecutarse con permisos de administrador (usa sudo)."
    exit 1
  fi
}

detect_pkg_mgr() {
  if command -v apt-get >/dev/null 2>&1; then
    echo "apt"
  elif command -v dnf >/dev/null 2>&1; then
    echo "dnf"
  elif command -v yum >/dev/null 2>&1; then
    echo "yum"
  else
    echo "unsupported"
  fi
}

detect_arch() {
  local pkg_mgr="${1:-apt}"
  if [ "$pkg_mgr" = "apt" ] && command -v dpkg >/dev/null 2>&1; then
    dpkg --print-architecture
  else
    case "$(uname -m)" in
      x86_64) [ "$pkg_mgr" = "apt" ] && echo "amd64" || echo "x86_64" ;;
      aarch64|arm64) [ "$pkg_mgr" = "apt" ] && echo "arm64" || echo "aarch64" ;;
      *) uname -m ;;
    esac
  fi
}

pkg_install_file() {
  local pkg_mgr="$1"
  local pkg_file="$2"
  if [ "$pkg_mgr" = "apt" ]; then
    DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall "$pkg_file"
  else
    "$pkg_mgr" install -y "$pkg_file"
  fi
}

pkg_installed_version() {
  local pkg_mgr="$1"
  local pkg_name="$2"
  if [ "$pkg_mgr" = "apt" ]; then
    dpkg-query -W -f='${Version}' "$pkg_name" 2>/dev/null || echo 'actualizada'
  else
    rpm -q --qf '%{VERSION}' "$pkg_name" 2>/dev/null || echo 'actualizada'
  fi
}

detect_primary_ip() {
  local ip=""
  if command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  if [ -z "$ip" ] && command -v ip >/dev/null 2>&1; then
    ip="$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -n1 || true)"
  fi
  printf '%s' "${ip:-127.0.0.1}"
}

detect_ssh_client_ip() {
  if [ -n "${SSH_CLIENT:-}" ]; then
    printf '%s' "$(printf '%s' "$SSH_CLIENT" | awk '{print $1}')"
  elif [ -n "${SSH_CONNECTION:-}" ]; then
    printf '%s' "$(printf '%s' "$SSH_CONNECTION" | awk '{print $1}')"
  fi
}

resolve_or_download_deb() {
  local pkg_prefix="$1" # cucusys-server | cucusys
  local arch="$2"
  local tmp_dir="$3"
  local pkg_mgr="${4:-apt}"
  local ext="deb"
  [ "$pkg_mgr" != "apt" ] && ext="rpm"

  if [ -n "$DEB_PATH" ]; then
    if [ ! -f "$DEB_PATH" ]; then
      log_err "No existe el paquete indicado en --deb: $DEB_PATH"
      exit 1
    fi
    if command -v realpath >/dev/null 2>&1; then
      printf '%s' "$(realpath "$DEB_PATH")"
    elif [[ "$DEB_PATH" != /* && "$DEB_PATH" != ./* && "$DEB_PATH" != ../* ]]; then
      printf './%s' "$DEB_PATH"
    else
      printf '%s' "$DEB_PATH"
    fi
    return 0
  fi

  # Buscar paquete local junto al script (útil en repos locales o compilaciones propias)
  local script_dir=""
  if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local local_pkg=""
    if [ "$ext" = "rpm" ]; then
      local_pkg="$(ls -1t "$script_dir/dist/${pkg_prefix}-"[0-9]*"-${arch}.rpm" "$script_dir/dist/${pkg_prefix}-"[0-9]*".${arch}.rpm" 2>/dev/null | head -n1 || true)"
    else
      local_pkg="$(ls -1t "$script_dir/dist/${pkg_prefix}_"*"_${arch}.deb" 2>/dev/null | head -n1 || true)"
    fi
    if [ -n "$local_pkg" ] && [ -f "$local_pkg" ]; then
      log_info "Usando paquete local detectado: $local_pkg" >&2
      printf '%s' "$local_pkg"
      return 0
    fi
  fi

  if ! command -v curl >/dev/null 2>&1; then
    log_info "Instalando curl..." >&2
    if [ "$pkg_mgr" = "apt" ]; then
      apt-get update -qq >&2
      apt-get install -y -qq curl ca-certificates >&2
    else
      "$pkg_mgr" install -y -q curl ca-certificates >&2
    fi
  fi

  # 1. Repositorio oficial CucuSoftware (https://repo.cucusoftware.com/sys/app/latest.json)
  if [ -z "$VERSION" ]; then
    log_info "Consultando repositorio oficial (${REPO_BASE}/latest.json)..." >&2
    local manifest_json=""
    if manifest_json="$(curl -fsSL "${REPO_BASE}/latest.json" 2>/dev/null)"; then
      local key_name="server"
      if [ "$pkg_prefix" = "cucusys" ]; then
        key_name="desktop"
      fi
      local manifest_key="${key_name}_${arch}"
      [ "$ext" = "rpm" ] && manifest_key="${key_name}_rpm_${arch}"

      local pkg_file=""
      local pkg_sha=""
      if command -v python3 >/dev/null 2>&1; then
        read -r pkg_file pkg_sha < <(
          printf '%s' "$manifest_json" | python3 -c '
import json, sys
d = json.load(sys.stdin)
mkey = sys.argv[1]
fallback = sys.argv[2]
p = d.get("packages", {}).get(mkey) or d.get("packages", {}).get(fallback) or {}
print(p.get("file", ""), p.get("sha256", ""))
' "$manifest_key" "$key_name" 2>/dev/null || true
        ) || true
      else
        if [ "$ext" = "rpm" ]; then
          pkg_file="$(printf '%s' "$manifest_json" | grep -oE "\"${pkg_prefix}-[0-9][^\"]+\\.${arch}\\.rpm\"" | tr -d '"' | head -n1 || true)"
        else
          pkg_file="$(printf '%s' "$manifest_json" | grep -oE "\"${pkg_prefix}_[^\"]+_${arch}\\.deb\"" | tr -d '"' | head -n1 || true)"
        fi
        if [ -n "$pkg_file" ]; then
          pkg_sha="$(printf '%s' "$manifest_json" | grep -A4 -F "\"$pkg_file\"" | grep -oE '"sha256":[[:space:]]*"[a-f0-9]{64}"' | head -n1 | cut -d'"' -f4 || true)"
        fi
      fi

      if [ -n "$pkg_file" ]; then
        local out_file="$tmp_dir/$pkg_file"
        log_info "Descargando ${pkg_file} desde repo.cucusoftware.com..." >&2
        curl -fsSL "${REPO_BASE}/${pkg_file}" -o "$out_file"
        if [ -n "$pkg_sha" ] && command -v sha256sum >/dev/null 2>&1; then
          local got_sha
          got_sha="$(sha256sum "$out_file" | awk '{print $1}')"
          if [ "$got_sha" != "$pkg_sha" ]; then
            log_err "Error de integridad SHA-256 en ${pkg_file}!"
            log_err "  Esperado: ${pkg_sha}"
            log_err "  Obtenido: ${got_sha}"
            exit 1
          fi
          log_ok "Integridad SHA-256 verificada (${pkg_file})." >&2
        fi
        printf '%s' "$out_file"
        return 0
      fi
    else
      log_warn "No se pudo consultar ${REPO_BASE}/latest.json; probando GitHub Releases..." >&2
    fi
  fi

  # 2. Alternativa: GitHub Releases
  local api_url
  if [ -n "$VERSION" ]; then
    api_url="https://api.github.com/repos/${REPO}/releases/tags/${VERSION}"
  else
    api_url="https://api.github.com/repos/${REPO}/releases/latest"
  fi

  log_info "Consultando GitHub Releases (${REPO})..." >&2
  local release_json
  if ! release_json="$(curl -fsSL -H 'Accept: application/vnd.github+json' "$api_url" 2>/dev/null)"; then
    log_err "No se pudo descargar el paquete desde repo.cucusoftware.com ni desde ${api_url}."
    exit 1
  fi

  local pattern="/${pkg_prefix}_[^/]+_${arch}\.deb$"
  if [ "$ext" = "rpm" ]; then
    pattern="/${pkg_prefix}-[0-9][^/]+\.${arch}\.rpm$"
  fi

  local download_url
  download_url="$(
    printf '%s' "$release_json" \
      | grep -oE '"browser_download_url":[[:space:]]*"[^"]+"' \
      | cut -d'"' -f4 \
      | grep -E "$pattern" \
      | head -n1 || true
  )"

  if [ -z "$download_url" ]; then
    log_err "No se encontró ningún activo .${ext} (${arch}) de ${pkg_prefix} en la release."
    exit 1
  fi

  local out_file="$tmp_dir/$(basename "$download_url")"
  log_info "Descargando $(basename "$download_url")..." >&2
  curl -fsSL "$download_url" -o "$out_file"
  printf '%s' "$out_file"
}

configure_nginx_proxy() {
  local domain="$1"
  local port="$2"
  local email="$3"

  if ! command -v nginx >/dev/null 2>&1; then
    log_info "Instalando Nginx..."
    if command -v apt-get >/dev/null 2>&1; then
      apt-get update -qq || return 1
      apt-get install -y -qq nginx || return 1
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y -q nginx || return 1
    else
      return 1
    fi
  fi

  local listen_v6=""
  if [ -f /proc/net/if_inet6 ]; then
    listen_v6="    listen [::]:80;"
  fi
  local vhost="/etc/nginx/sites-available/cucusys-server.conf"
  local use_sites_enabled=1
  if [ ! -d /etc/nginx/sites-enabled ] && [ -d /etc/nginx/conf.d ]; then
    vhost="/etc/nginx/conf.d/cucusys-server.conf"
    use_sites_enabled=0
  else
    mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
  fi
  cat > "$vhost" << EOF
map \$http_upgrade \$cucusys_connection_upgrade {
    default upgrade;
    ''      close;
}

server {
    listen 80;
${listen_v6}
    server_name ${domain};

    client_max_body_size 32m;

    location / {
        proxy_pass http://127.0.0.1:${port};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$cucusys_connection_upgrade;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
EOF

  if [ "$use_sites_enabled" -eq 1 ]; then
    ln -sf "$vhost" /etc/nginx/sites-enabled/cucusys-server.conf
  fi
  nginx -t || return 1
  systemctl enable --now nginx >/dev/null 2>&1 || true
  systemctl reload nginx || return 1
  log_ok "Proxy inverso Nginx configurado para ${domain} -> 127.0.0.1:${port}"

  if [ "$SKIP_SSL" -eq 1 ]; then
    log_warn "HTTPS omitido (--skip-ssl). Puedes activarlo después con: sudo certbot --nginx -d ${domain}"
    return 1
  fi

  if ! command -v certbot >/dev/null 2>&1; then
    log_info "Instalando Certbot (Let's Encrypt)..."
    if command -v apt-get >/dev/null 2>&1; then
      apt-get install -y -qq certbot python3-certbot-nginx || true
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y -q certbot python3-certbot-nginx || true
    fi
  fi

  if command -v certbot >/dev/null 2>&1; then
    local email_args=("--register-unsafely-without-email")
    if [ -n "$email" ]; then
      email_args=("--email" "$email")
    fi
    log_info "Solicitando certificado TLS Let's Encrypt para ${domain}..."
    if certbot --nginx -d "$domain" --non-interactive --agree-tos --redirect "${email_args[@]}"; then
      log_ok "Certificado HTTPS activo para https://${domain}"
      return 0
    else
      log_warn "Certbot no pudo emitir el certificado ahora (comprueba que el DNS de ${domain} apunta a este servidor y los puertos 80/443 están abiertos)."
      log_warn "Cuando el DNS esté listo, ejecuta: sudo certbot --nginx -d ${domain}"
      return 1
    fi
  else
    log_warn "Certbot no disponible. Configura HTTPS manualmente para ${domain}."
    return 1
  fi
}

install_server() {
  local arch="$1"
  local tmp_dir="$2"
  local pkg_mgr="$3"

  echo ""
  printf "%b=== Instalador de CucuSys Server (Daemon 24/7 + API + Web) ===%b\n\n" "$COLOR_BOLD" "$COLOR_RESET"

  local is_existing=0
  if [ -f /var/lib/cucusys-server/vault.enc ] && [ -f /etc/cucusys-server.env ]; then
    is_existing=1
  fi

  local deb_file
  deb_file="$(resolve_or_download_deb "cucusys-server" "$arch" "$tmp_dir" "$pkg_mgr")"
  chmod 644 "$deb_file" 2>/dev/null || true

  if [ "$is_existing" -eq 1 ] && [ "$RECONFIGURE" -eq 0 ] && [ -z "$DOMAIN" ] && [ -z "$BIND_ADDR" ] && [ -z "$ALLOW_IPS" ]; then
    log_info "Instalación previa detectada: actualizando paquete sin sobrescribir tu configuración..."
    CUCUSYS_SKIP_AUTO_INIT=1 pkg_install_file "$pkg_mgr" "$deb_file"
    local installed_ver
    installed_ver="$(pkg_installed_version "$pkg_mgr" cucusys-server)"
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
      systemctl daemon-reload
      systemctl restart cucusys-server.service
      sleep 1
    fi
    local active_port="$PORT"
    local env_bind
    env_bind="$(grep -E '^CUCUSYS_BIND=' /etc/cucusys-server.env 2>/dev/null | tail -n1 | cut -d= -f2- | tr -d '[:space:]' || true)"
    if [ -n "$env_bind" ] && printf '%s' "$env_bind" | grep -q ':'; then
      active_port="${env_bind##*:}"
    fi
    echo ""
    log_ok "CucuSys Server actualizado correctamente a v${installed_ver}."
    log_ok "Se conservaron /etc/cucusys-server.env, bóveda, tokens, servidores y Nginx/HTTPS."
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet cucusys-server.service; then
      if command -v curl >/dev/null 2>&1 && curl -fsS "http://127.0.0.1:${active_port}/api/v1/health" >/dev/null 2>&1; then
        log_ok "Servicio cucusys-server activo y respondiendo en 127.0.0.1:${active_port}."
      else
        log_ok "Servicio cucusys-server activo (systemd running)."
      fi
    else
      log_warn "Comprueba el estado del servicio con: sudo systemctl status cucusys-server"
    fi
    echo ""
    echo "  Si deseas reconfigurar dominio, filtro IP o tokens, ejecuta con: --reconfigure"
    echo ""
    return 0
  fi

  log_info "Instalando paquete cucusys-server..."
  CUCUSYS_SKIP_AUTO_INIT=1 pkg_install_file "$pkg_mgr" "$deb_file"
  log_ok "Paquete cucusys-server instalado."

  # 1. Preguntar modo de acceso si no se pasó --domain ni --bind
  local access_mode="local"
  if [ -n "$DOMAIN" ]; then
    access_mode="domain"
  elif [ -n "$BIND_ADDR" ]; then
    access_mode="custom_bind"
  elif [ "$NON_INTERACTIVE" -eq 0 ] && [ -r /dev/tty ]; then
    echo ""
    printf "%b¿Cómo quieres acceder a CucuSys Web y Modo Monitor?%b\n" "$COLOR_BOLD" "$COLOR_RESET"
    echo "  1) Dominio con HTTPS automático (Nginx + Let's Encrypt) [ej. cucusys.ejemplo.es]"
    echo "  2) IP directa del servidor / LAN (puerto ${PORT})"
    echo "  3) Solo local 127.0.0.1:${PORT} (configuraré mi proxy inverso aparte)"
    local choice
    choice="$(prompt_read "Elige una opción [1/2/3] (por defecto 2): " "2")"
    case "$choice" in
      1)
        access_mode="domain"
        DOMAIN="$(prompt_read "Dominio público o interno (ej. cucusys.ejemplo.es): " "")"
        if [ -z "$DOMAIN" ]; then
          log_warn "Sin dominio indicado, usando acceso por IP directa."
          access_mode="lan"
        else
          CERTBOT_EMAIL="$(prompt_read "Correo para avisos de Let's Encrypt (Enter para omitir): " "")"
        fi
        ;;
      3) access_mode="local" ;;
      *) access_mode="lan" ;;
    esac
  else
    access_mode="local"
  fi

  if [ -z "$BIND_ADDR" ]; then
    if [ "$access_mode" = "lan" ]; then
      BIND_ADDR="0.0.0.0:${PORT}"
    else
      BIND_ADDR="127.0.0.1:${PORT}"
    fi
  else
    PORT="${BIND_ADDR##*:}"
  fi

  # 2. Filtro por IP / CIDR
  if [ -z "$ALLOW_IPS" ] && [ "$NON_INTERACTIVE" -eq 0 ] && [ -r /dev/tty ]; then
    local ssh_ip
    ssh_ip="$(detect_ssh_client_ip || true)"
    echo ""
    printf "%bFiltro de seguridad por IP / subred CIDR (CUCUSYS_ALLOW_IPS)%b\n" "$COLOR_BOLD" "$COLOR_RESET"
    echo "  Restringe tanto CucuSys Web (/) como la API (/api/v1/*) y WebSockets."
    if [ -n "$ssh_ip" ]; then
      echo "  IP actual detectada de tu sesión SSH: ${ssh_ip}"
      echo "  Ejemplo recomendado: 127.0.0.1,${ssh_ip}"
    else
      echo "  Ejemplo: 127.0.0.1,192.168.1.0/24,203.0.113.10"
    fi
    ALLOW_IPS="$(prompt_read "IPs/CIDR permitidas separadas por coma (Enter = sin filtro IP): " "")"
  fi

  # 3. Token adicional monitor (solo lectura)
  if [ "$CREATE_MONITOR_TOKEN" = "ask" ]; then
    if [ "$NON_INTERACTIVE" -eq 0 ] && [ -r /dev/tty ]; then
      echo ""
      printf "%bTokens de acceso (ADMIN vs MONITOR)%b\n" "$COLOR_BOLD" "$COLOR_RESET"
      echo "  - ADMIN (se crea siempre): control total sobre servidores, ajustes y tokens."
      echo "  - MONITOR (opcional): solo lectura para pantallas NOC o terceros, sin ver contraseñas."
      local ans
      ans="$(prompt_read "¿Crear también un token adicional con rol MONITOR (solo lectura)? [S/n]: " "S")"
      case "${ans,,}" in
        n|no) CREATE_MONITOR_TOKEN="no" ;;
        *) CREATE_MONITOR_TOKEN="yes" ;;
      esac
    else
      CREATE_MONITOR_TOKEN="yes"
    fi
  fi

  # 3b. Monitorizar también este propio servidor (127.0.0.1)
  if [ "$MONITOR_SELF" = "ask" ]; then
    if [ "$NON_INTERACTIVE" -eq 0 ] && [ -r /dev/tty ]; then
      echo ""
      printf "%bAuto-monitorización de este servidor (127.0.0.1)%b\n" "$COLOR_BOLD" "$COLOR_RESET"
      echo "  Autoriza la llave SSH de cucusys-server en /root/.ssh/authorized_keys y lo registra"
      echo "  automáticamente en el panel para ver CPU, RAM, discos, Nginx, Certbot y systemd al instante."
      local self_ans
      self_ans="$(prompt_read "¿Monitorizar también este propio servidor automáticamente? [S/n]: " "S")"
      case "${self_ans,,}" in
        n|no) MONITOR_SELF="no" ;;
        *) MONITOR_SELF="yes" ;;
      esac
    else
      MONITOR_SELF="no"
    fi
  fi

  # 4. Escribir /etc/cucusys-server.env
  local web_line="# CUCUSYS_WEB_DIR=/usr/share/cucusys-server/web"
  if [ -f /usr/share/cucusys-server/web/index.html ]; then
    web_line="CUCUSYS_WEB_DIR=/usr/share/cucusys-server/web"
  fi

  local allow_line="# CUCUSYS_ALLOW_IPS="
  if [ -n "$ALLOW_IPS" ]; then
    allow_line="CUCUSYS_ALLOW_IPS=${ALLOW_IPS}"
  fi

  cat > /etc/cucusys-server.env << EOF
# Configuración generada por el instalador de CucuSys Server
CUCUSYS_BIND=${BIND_ADDR}
CUCUSYS_DATA_DIR=/var/lib/cucusys-server
CUCUSYS_HISTORY_DAYS=14
${web_line}
${allow_line}
CUCUSYS_TRUSTED_PROXIES=${TRUSTED_PROXIES}
CUCUSYS_AUTH_MAX_FAILURES=10
CUCUSYS_AUTH_BLOCK_MINUTES=15
EOF
  chown root:cucusys /etc/cucusys-server.env
  chmod 640 /etc/cucusys-server.env
  log_ok "Configuración guardada en /etc/cucusys-server.env"

  # 5. Inicializar bóveda y tokens como usuario cucusys
  local init_out
  init_out="$(su -s /bin/sh cucusys -c 'cucusys-server init --data-dir /var/lib/cucusys-server --no-env-file' 2>&1)"
  local admin_token
  admin_token="$(printf '%s\n' "$init_out" | grep -oE 'cucusys_adm_[A-Za-z0-9_-]+' | head -n1 || true)"

  local monitor_token=""
  if [ "$CREATE_MONITOR_TOKEN" = "yes" ]; then
    local mon_out
    mon_out="$(su -s /bin/sh cucusys -c 'cucusys-server token create --role monitor --name "Monitor NOC" --data-dir /var/lib/cucusys-server' 2>&1 || true)"
    monitor_token="$(printf '%s\n' "$mon_out" | grep -oE 'cucusys_mon_[A-Za-z0-9_-]+' | head -n1 || true)"
  fi

  # 5b. Garantizar clave SSH Ed25519 propia para el usuario cucusys
  local server_pub_key=""
  local ssh_dir="/var/lib/cucusys-server/.ssh"
  local ssh_key="${ssh_dir}/id_ed25519"
  mkdir -p "$ssh_dir"
  chown cucusys:cucusys "$ssh_dir"
  chmod 700 "$ssh_dir"
  if [ ! -f "$ssh_key" ] && ! ls "${ssh_dir}"/id_* >/dev/null 2>&1; then
    if command -v ssh-keygen >/dev/null 2>&1; then
      su -s /bin/sh cucusys -c "ssh-keygen -t ed25519 -N '' -C 'cucusys-server@$(hostname -s 2>/dev/null || hostname)' -f '$ssh_key' >/dev/null 2>&1" || true
      chmod 600 "$ssh_key" 2>/dev/null || true
      chmod 644 "${ssh_key}.pub" 2>/dev/null || true
      log_ok "Clave SSH Ed25519 generada para cucusys-server (${ssh_key}.pub)"
    fi
  fi
  if [ -f "${ssh_key}.pub" ]; then
    server_pub_key="$(cat "${ssh_key}.pub")"
  fi

  # 6. Proxy inverso Nginx + TLS si se configuró dominio
  local access_url=""
  local server_ip
  server_ip="$(detect_primary_ip)"
  if [ -n "$DOMAIN" ]; then
    if configure_nginx_proxy "$DOMAIN" "$PORT" "$CERTBOT_EMAIL"; then
      access_url="https://${DOMAIN}"
    else
      access_url="http://${DOMAIN}"
    fi
  elif [ "$access_mode" = "lan" ]; then
    access_url="http://${server_ip}:${PORT}"
  else
    access_url="http://127.0.0.1:${PORT}"
  fi

  # 7. Arrancar servicio systemd y verificar salud
  if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    systemctl daemon-reload
    systemctl enable cucusys-server.service >/dev/null 2>&1 || true
    systemctl restart cucusys-server.service
    sleep 1
    if command -v curl >/dev/null 2>&1 && curl -fsS "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then
      log_ok "Servicio cucusys-server activo y respondiendo en 127.0.0.1:${PORT}"
    else
      log_warn "cucusys-server reiniciado; comprueba el estado con: systemctl status cucusys-server"
    fi
  fi

  # 7b. Auto-autorizar y registrar este propio servidor (127.0.0.1) si se solicitó
  local self_monitored_note=""
  if [ "$MONITOR_SELF" = "yes" ] && [ -n "$server_pub_key" ]; then
    mkdir -p /root/.ssh
    chmod 700 /root/.ssh
    touch /root/.ssh/authorized_keys
    if ! grep -qxF "$server_pub_key" /root/.ssh/authorized_keys 2>/dev/null; then
      printf '%s\n' "$server_pub_key" >> /root/.ssh/authorized_keys
    fi
    chmod 600 /root/.ssh/authorized_keys

    local local_ssh_port="22"
    if command -v sshd >/dev/null 2>&1; then
      local detected_port
      detected_port="$(sshd -T 2>/dev/null | awk '/^port / {print $2; exit}' || true)"
      if [ -n "$detected_port" ] && printf '%s' "$detected_port" | grep -qE '^[0-9]+$'; then
        local_ssh_port="$detected_port"
      fi
    fi

    if command -v ssh-keyscan >/dev/null 2>&1; then
      su -s /bin/sh cucusys -c "ssh-keyscan -p ${local_ssh_port} 127.0.0.1 >> /var/lib/cucusys-server/.ssh/known_hosts 2>/dev/null" || true
    fi

    if [ -n "$admin_token" ] && command -v curl >/dev/null 2>&1; then
      local host_short
      host_short="$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo 'Servidor local')"
      local safe_name
      safe_name="$(printf '%s' "$host_short" | tr -d '"\\')"
      local payload
      payload="$(printf '{"name":"%s (este servidor)","host":"127.0.0.1","port":%s,"username":"root","group":"Local / CucuSys","tags":["cucusys-server","local"],"authMethod":"ssh_agent","useSudo":false}' "$safe_name" "$local_ssh_port")"
      if curl -fsS -X POST "http://127.0.0.1:${PORT}/api/v1/servers" \
          -H "Authorization: Bearer ${admin_token}" \
          -H "Content-Type: application/json" \
          -d "$payload" >/dev/null 2>&1; then
        curl -fsS -X POST "http://127.0.0.1:${PORT}/api/v1/refresh" \
          -H "Authorization: Bearer ${admin_token}" \
          -H "Content-Type: application/json" \
          -d '{"includeModules":true,"wait":false}' >/dev/null 2>&1 || true
        log_ok "Este servidor (${safe_name} · 127.0.0.1:${local_ssh_port}) registrado y en monitorización."
        self_monitored_note="Sí (${safe_name} -> 127.0.0.1:${local_ssh_port})"
      else
        log_warn "Llave SSH autorizada en /root/.ssh/authorized_keys, pero no se pudo registrar vía API local (comprueba si 127.0.0.1 está en CUCUSYS_ALLOW_IPS). Puedes añadir 127.0.0.1 manualmente en el panel."
        self_monitored_note="Llave autorizada (añade 127.0.0.1:${local_ssh_port} en el panel)"
      fi
    else
      log_ok "Llave SSH de cucusys-server autorizada en /root/.ssh/authorized_keys (127.0.0.1:${local_ssh_port})."
      self_monitored_note="Llave autorizada (puerto SSH ${local_ssh_port})"
    fi
  fi

  # 8. Guardar resumen seguro (chmod 600 solo root) y mostrar cuadro de acceso
  local cred_file="/root/cucusys-server-credentials.txt"
  local admin_display="${admin_token:-(Ya existía un token admin previo; usa 'sudo -u cucusys cucusys-server reset-admin --data-dir /var/lib/cucusys-server' si lo perdiste)}"
  local allow_display="${ALLOW_IPS:-Sin restricción IP (protegido por token SHA-256 + bloqueo anti fuerza bruta)}"

  cat > "$cred_file" << EOF
========================================================================
  CUCUSYS SERVER — DATOS DE ACCESO
========================================================================
  URL Web y Modo Monitor : ${access_url}
  API Health local       : http://127.0.0.1:${PORT}/api/v1/health
  Interfaz Web incluida  : $( [ -f /usr/share/cucusys-server/web/index.html ] && echo "Sí (${access_url})" || echo "No instalada" )
  Filtro IP activo       : ${allow_display}
$( if [ -n "$self_monitored_note" ]; then printf "  Auto-monitorización    : %s\n" "$self_monitored_note"; fi )

  Token ADMIN (control total):
    ${admin_display}
$( if [ -n "$monitor_token" ]; then printf "\n  Token MONITOR (solo lectura NOC):\n    %s\n" "$monitor_token"; fi )
$( if [ -n "$server_pub_key" ]; then printf "\n  Clave pública SSH de este cucusys-server (para autorizar en servidores monitorizados):\n    %s\n  (También puedes autorizarla en 1 clic desde CucuSys Desktop -> Ajustes -> Modo y Conexión)\n" "$server_pub_key"; fi )
  Cómo conectar desde CucuSys Desktop:
    1. Abre CucuSys -> elige "Modo Monitor"
    2. URL del servidor: ${access_url}
    3. Pega tu token (ADMIN para gestionar o MONITOR para solo lectura)

  Comandos útiles en este servidor:
    sudo systemctl status cucusys-server
    sudo -u cucusys cucusys-server status --data-dir /var/lib/cucusys-server
    sudo -u cucusys cucusys-server token list --data-dir /var/lib/cucusys-server
    sudo -u cucusys cucusys-server token create --role monitor --name "Pantalla" --data-dir /var/lib/cucusys-server
    sudo nano /etc/cucusys-server.env && sudo systemctl restart cucusys-server
========================================================================
EOF
  chmod 600 "$cred_file"

  echo ""
  cat "$cred_file"
  echo ""
  log_warn "Se ha guardado una copia solo legible por root en: ${cred_file}"
  log_warn "Guarda los tokens en tu gestor de contraseñas y borra ese archivo con: sudo rm -f ${cred_file}"
}

install_desktop() {
  local arch="$1"
  local tmp_dir="$2"
  local pkg_mgr="$3"

  echo ""
  printf "%b=== Instalador de CucuSys Desktop (Linux) ===%b\n\n" "$COLOR_BOLD" "$COLOR_RESET"

  local deb_file
  deb_file="$(resolve_or_download_deb "cucusys" "$arch" "$tmp_dir" "$pkg_mgr")"
  chmod 644 "$deb_file" 2>/dev/null || true

  log_info "Instalando paquete cucusys (escritorio)..."
  pkg_install_file "$pkg_mgr" "$deb_file"
  log_ok "CucuSys Desktop instalado correctamente."
  echo ""
  echo "  Puedes abrirlo desde el menú de aplicaciones o ejecutando: cucusys"
}

main() {
  require_root

  local pretty="Linux"
  if [ -r /etc/os-release ]; then
    pretty="$(. /etc/os-release && echo "${PRETTY_NAME:-$NAME}")"
  fi
  log_info "Sistema detectado: ${pretty} ($(uname -m))"

  local pkg_mgr
  pkg_mgr="$(detect_pkg_mgr)"
  if [ "$pkg_mgr" = "unsupported" ]; then
    log_err "Esta distribución no usa apt ni dnf/yum."
    log_err "CucuSys ofrece paquetes oficiales .deb (Ubuntu/Debian) y .rpm (Fedora/RHEL) de 64 bits."
    log_err "Código fuente y compilación: https://github.com/remurillo/cucusys"
    exit 1
  fi

  if [ -z "$MODE" ]; then
    if [ "$NON_INTERACTIVE" -eq 0 ] && [ -r /dev/tty ]; then
      echo ""
      printf "%b=== Instalador de CucuSys ===%b\n" "$COLOR_BOLD" "$COLOR_RESET"
      echo "  1) CucuSys Server  — Daemon 24/7 sin entorno gráfico + API + CucuSys Web"
      echo "  2) CucuSys Desktop — Aplicación de escritorio Linux (Local y Modo Monitor)"
      local sel
      sel="$(prompt_read "Elige qué instalar [1/2] (por defecto 1): " "1")"
      case "$sel" in
        2) MODE="desktop" ;;
        *) MODE="server" ;;
      esac
    else
      log_err "Especifica --server o --desktop en modo no interactivo."
      usage
      exit 2
    fi
  fi

  local arch
  arch="$(detect_arch "$pkg_mgr")"
  if [ "$arch" != "amd64" ] && [ "$arch" != "x86_64" ]; then
    log_err "Arquitectura detectada: ${arch}. Los paquetes oficiales actuales están compilados para 64 bits (amd64 / x86_64)."
    exit 1
  fi

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  chmod 755 "$tmp_dir"
  trap 'rm -rf "${tmp_dir:-}"' EXIT

  if [ "$MODE" = "server" ]; then
    install_server "$arch" "$tmp_dir" "$pkg_mgr"
  else
    install_desktop "$arch" "$tmp_dir" "$pkg_mgr"
  fi
}

main "$@"
