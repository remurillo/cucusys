#!/usr/bin/env bash
set -euo pipefail

# Helper restringido de root para cucusys-server.
# Permite exclusivamente:
#   1) configure-domain: configurar Nginx reverse proxy + WebSocket + Let's Encrypt
#   2) set-ip-filter:    actualizar CUCUSYS_ALLOW_IPS y CUCUSYS_TRUSTED_PROXIES en /etc/cucusys-server.env

ENV_FILE="/etc/cucusys-server.env"
VHOST_AVAIL="/etc/nginx/sites-available/cucusys-server.conf"
VHOST_ENABLED="/etc/nginx/sites-enabled/cucusys-server.conf"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: Este helper debe ejecutarse como root." >&2
  exit 1
fi

SUBCMD="${1:-}"
shift || true

validate_domain() {
  local d="$1"
  if [[ "$d" == *$'\n'* || "$d" == *$'\r'* ]] || [ "${#d}" -gt 253 ] || ! [[ "$d" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$ ]]; then
    echo "ERROR: Dominio inválido: $d" >&2
    exit 2
  fi
}

validate_email() {
  local e="$1"
  [ -z "$e" ] && return 0
  if [[ "$e" == *$'\n'* || "$e" == *$'\r'* ]] || [ "${#e}" -gt 254 ] || ! [[ "$e" =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; then
    echo "ERROR: Correo inválido: $e" >&2
    exit 2
  fi
}

validate_port() {
  local p="$1"
  if [[ "$p" == *$'\n'* || "$p" == *$'\r'* ]] || ! [[ "$p" =~ ^[0-9]{1,5}$ ]] || [ "$p" -lt 1 ] || [ "$p" -gt 65535 ]; then
    echo "ERROR: Puerto inválido: $p" >&2
    exit 2
  fi
}

validate_ip_list() {
  local list="$1"
  [ -z "$list" ] && return 0
  if [[ "$list" == *$'\n'* || "$list" == *$'\r'* ]]; then
    echo "ERROR: Lista de IPs/CIDR con saltos de línea no permitidos." >&2
    exit 2
  fi
  if [ "${list,,}" = "none" ]; then
    return 0
  fi
  if ! [[ "$list" =~ ^[0-9a-fA-F:.,/\ ]+$ ]]; then
    echo "ERROR: Lista de IPs/CIDR con caracteres no permitidos." >&2
    exit 2
  fi
}

cmd_configure_domain() {
  local domain=""
  local port="8790"
  local email=""
  local enable_ssl=1

  while [ $# -gt 0 ]; do
    case "$1" in
      --domain) domain="${2:-}"; shift 2 ;;
      --port) port="${2:-8790}"; shift 2 ;;
      --email) email="${2:-}"; shift 2 ;;
      --no-ssl) enable_ssl=0; shift ;;
      *) echo "ERROR: Argumento no permitido: $1" >&2; exit 2 ;;
    esac
  done

  validate_domain "$domain"
  validate_port "$port"
  validate_email "$email"

  echo "[1/4] Comprobando Nginx..."
  if ! command -v nginx >/dev/null 2>&1; then
    echo "Instalando Nginx..."
    DEBIAN_FRONTEND=noninteractive apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx
  fi

  echo "[2/4] Escribiendo configuración proxy inverso para ${domain} -> 127.0.0.1:${port}..."
  local listen_v6=""
  if [ -f /proc/net/if_inet6 ]; then
    listen_v6="    listen [::]:80;"
  fi
  local target_conf="$VHOST_AVAIL"
  local use_sites_enabled=1
  if [ ! -d /etc/nginx/sites-enabled ] && [ -d /etc/nginx/conf.d ]; then
    target_conf="/etc/nginx/conf.d/cucusys-server.conf"
    use_sites_enabled=0
  else
    mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
  fi
  cat > "$target_conf" << EOF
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
  chmod 644 "$target_conf"
  if [ "$use_sites_enabled" -eq 1 ]; then
    ln -sf "$target_conf" "$VHOST_ENABLED"
  fi

  echo "[3/4] Validando y recargando Nginx..."
  nginx -t
  systemctl enable --now nginx >/dev/null 2>&1 || true
  systemctl reload nginx
  echo "NGINX_STATUS:ok"

  if [ "$enable_ssl" -eq 0 ]; then
    echo "[4/4] SSL omitido por configuración."
    echo "SSL_STATUS:disabled"
    exit 0
  fi

  echo "[4/4] Configurando certificado TLS Let's Encrypt para ${domain}..."
  if ! command -v certbot >/dev/null 2>&1; then
    echo "Instalando certbot y python3-certbot-nginx..."
    DEBIAN_FRONTEND=noninteractive apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq certbot python3-certbot-nginx
  fi

  local email_args=("--register-unsafely-without-email")
  if [ -n "$email" ]; then
    email_args=("--email" "$email")
  fi

  if certbot --nginx -d "$domain" --non-interactive --agree-tos --redirect "${email_args[@]}"; then
    echo "SSL_STATUS:enabled"
    exit 0
  else
    echo "SSL_STATUS:http_only"
    echo "AVISO: Certbot no pudo validar el dominio ${domain}. Comprueba que el registro DNS A/AAAA apunta a este servidor y que los puertos 80/443 están abiertos." >&2
    exit 3
  fi
}

cmd_set_ip_filter() {
  local allow_ips=""
  local trusted_proxies=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --allow-ips) allow_ips="${2:-}"; shift 2 ;;
      --trusted-proxies) trusted_proxies="${2:-}"; shift 2 ;;
      *) echo "ERROR: Argumento no permitido: $1" >&2; exit 2 ;;
    esac
  done

  validate_ip_list "$allow_ips"
  validate_ip_list "$trusted_proxies"

  if [ ! -f "$ENV_FILE" ]; then
    cat > "$ENV_FILE" << 'EOF'
CUCUSYS_BIND=127.0.0.1:8790
CUCUSYS_DATA_DIR=/var/lib/cucusys-server
CUCUSYS_HISTORY_DAYS=14
EOF
  fi

  local tmp_file="${ENV_FILE}.tmp.$$"
  grep -vE '^(#\s*)?CUCUSYS_(ALLOW_IPS|TRUSTED_PROXIES)=' "$ENV_FILE" > "$tmp_file" || true

  if [ -n "$allow_ips" ]; then
    printf 'CUCUSYS_ALLOW_IPS=%s\n' "$allow_ips" >> "$tmp_file"
  else
    printf '# CUCUSYS_ALLOW_IPS=\n' >> "$tmp_file"
  fi

  if [ -n "$trusted_proxies" ]; then
    printf 'CUCUSYS_TRUSTED_PROXIES=%s\n' "$trusted_proxies" >> "$tmp_file"
  fi

  chown root:cucusys "$tmp_file" 2>/dev/null || true
  chmod 640 "$tmp_file"
  mv "$tmp_file" "$ENV_FILE"
  echo "IP_FILTER_SAVED:ok"
}

case "$SUBCMD" in
  configure-domain) cmd_configure_domain "$@" ;;
  set-ip-filter) cmd_set_ip_filter "$@" ;;
  *)
    echo "ERROR: Subcomando no permitido: $SUBCMD" >&2
    exit 2
    ;;
esac
