#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

echo "============================================================"
echo "  AeroDrop — Universal Self-Hosted Server Setup"
echo "  Works on any Docker Linux host (VPS, Home Server, Pi, OCI)"
echo "============================================================"
echo ""

if ! command -v docker >/dev/null 2>&1; then
  echo "Error: Docker is not installed."
  echo "Install Docker on Linux with: curl -fsSL https://get.docker.com | sh"
  exit 1
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "Error: Docker Compose v2 plugin is required ('docker compose')."
  exit 1
fi

if [ -f "$ENV_FILE" ]; then
  read -r -p "Existing server/.env found. Overwrite it? [y/N]: " OVERWRITE
  case "${OVERWRITE:-n}" in
    y|Y|yes|YES) ;;
    *)
      echo "Keeping existing server/.env and starting containers..."
      cd "$SCRIPT_DIR"
      docker compose up -d --build
      exit 0
      ;;
  esac
fi

rand_hex() {
  local bytes="$1"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  else
    od -An -tx1 -N "$bytes" /dev/urandom | tr -d ' \n'
  fi
}

echo "Select how your server will expose HTTPS:"
echo "  1) Built-in Caddy Auto-HTTPS (custom domain pointing to this server, ports 80 & 443 open)"
echo "  2) Cloudflare Tunnel (no open ports — great behind NAT, home router, or CGNAT)"
echo "  3) Behind an existing reverse proxy (Nginx / Traefik / Caddy already on port 80/443)"
read -r -p "Choose [1/2/3] (default 1): " MODE
MODE="${MODE:-1}"

SITE_ADDRESS=":80"
PROXY_BIND_PREFIX=""
PROXY_HTTP_PORT="80"
PROXY_HTTPS_PORT="443"
MAX_UPLOAD_SIZE="500MB"
NTFY_MAX_UPLOAD_SIZE="500M"
CLOUDFLARE_TUNNEL_TOKEN=""
COMPOSE_FILE="docker-compose.yml"
COMPOSE_PROFILES=""

case "$MODE" in
  1)
    read -r -p "Enter your domain (e.g. drop.example.com): " DOMAIN
    DOMAIN="${DOMAIN#https://}"
    DOMAIN="${DOMAIN#http://}"
    DOMAIN="${DOMAIN%/}"
    if [ -z "$DOMAIN" ]; then
      echo "Domain is required for Auto-HTTPS mode."
      exit 1
    fi
    SITE_ADDRESS="$DOMAIN"
    PUBLIC_BASE_URL="https://$DOMAIN"
    COMPOSE_FILE="docker-compose.yml:docker-compose.https.yml"
    ;;
  2)
    read -r -p "Enter your Cloudflare Tunnel HTTPS URL (e.g. https://drop.example.com): " PUBLIC_BASE_URL
    PUBLIC_BASE_URL="${PUBLIC_BASE_URL%/}"
    if [ -z "$PUBLIC_BASE_URL" ]; then
      echo "Public HTTPS URL is required."
      exit 1
    fi
    SITE_ADDRESS=":80"
    PROXY_BIND_PREFIX="127.0.0.1:"
    PROXY_HTTP_PORT="25565"
    MAX_UPLOAD_SIZE="95MB"
    NTFY_MAX_UPLOAD_SIZE="95M"
    read -r -p "Cloudflare Named Tunnel token (leave blank if cloudflared is already running on host): " CLOUDFLARE_TUNNEL_TOKEN
    if [ -n "$CLOUDFLARE_TUNNEL_TOKEN" ]; then
      COMPOSE_PROFILES="tunnel"
    fi
    ;;
  3)
    read -r -p "Enter your public HTTPS URL (e.g. https://drop.example.com): " PUBLIC_BASE_URL
    PUBLIC_BASE_URL="${PUBLIC_BASE_URL%/}"
    if [ -z "$PUBLIC_BASE_URL" ]; then
      echo "Public HTTPS URL is required."
      exit 1
    fi
    read -r -p "Localhost port for your proxy to forward to (default 25565): " LOCAL_PORT
    PROXY_HTTP_PORT="${LOCAL_PORT:-25565}"
    PROXY_BIND_PREFIX="127.0.0.1:"
    SITE_ADDRESS=":80"
    ;;
  *)
    echo "Invalid selection."
    exit 1
    ;;
esac

echo ""
read -r -p "Enter your Web App origin URL (e.g. https://your-app.vercel.app or https://app.example.com): " CORS_ORIGIN
CORS_ORIGIN="${CORS_ORIGIN%/}"
if [ -z "$CORS_ORIGIN" ]; then
  echo "Web App origin is required for CORS security."
  exit 1
fi

echo ""
while true; do
  read -r -s -p "Create a Vault Passcode for the Web App: " PASS1
  echo ""
  read -r -s -p "Confirm Vault Passcode: " PASS2
  echo ""
  if [ -z "$PASS1" ]; then
    echo "Passcode cannot be empty."
  elif [ "$PASS1" != "$PASS2" ]; then
    echo "Passcodes do not match. Try again."
  else
    break
  fi
done

echo ""
echo "[1/4] Generating scrypt passcode hash and cryptographic secrets..."
if command -v node >/dev/null 2>&1; then
  ADMIN_PASSCODE_HASH="$(node "$SCRIPT_DIR/api/scripts/hash-passcode.js" "$PASS1" | tr -d '\r\n')"
else
  ADMIN_PASSCODE_HASH="$(docker run --rm -v "$SCRIPT_DIR/api:/app" -w /app node:22-alpine node scripts/hash-passcode.js "$PASS1" | tr -d '\r\n')"
fi

API_KEY="$(rand_hex 32)"
JWT_SECRET="$(rand_hex 32)"
NTFY_INTERNAL_PASSWORD="$(rand_hex 24)"

DEFAULT_TZ="UTC"
if [ -f /etc/timezone ]; then
  DEFAULT_TZ="$(head -n 1 /etc/timezone | tr -d ' \r\n')"
fi

echo "[2/4] Writing secured server/.env (chmod 600)..."
umask 077
cat > "$ENV_FILE" <<EOF
COMPOSE_FILE=$COMPOSE_FILE
COMPOSE_PROFILES=$COMPOSE_PROFILES
SITE_ADDRESS=$SITE_ADDRESS
PUBLIC_BASE_URL=$PUBLIC_BASE_URL
CORS_ORIGIN=$CORS_ORIGIN
PROXY_BIND_PREFIX=$PROXY_BIND_PREFIX
PROXY_HTTP_PORT=$PROXY_HTTP_PORT
PROXY_HTTPS_PORT=$PROXY_HTTPS_PORT
MAX_UPLOAD_SIZE=$MAX_UPLOAD_SIZE
NTFY_MAX_UPLOAD_SIZE=$NTFY_MAX_UPLOAD_SIZE
ADMIN_PASSCODE_HASH=$ADMIN_PASSCODE_HASH
API_KEY=$API_KEY
JWT_SECRET=$JWT_SECRET
NTFY_INTERNAL_USER=aerodrop
NTFY_INTERNAL_PASSWORD=$NTFY_INTERNAL_PASSWORD
LOGIN_RATE_LIMIT_MAX=5
LOGIN_RATE_LIMIT_WINDOW_MS=900000
CLOUDFLARE_TUNNEL_TOKEN=$CLOUDFLARE_TUNNEL_TOKEN
TZ=$DEFAULT_TZ
EOF
chmod 600 "$ENV_FILE"

echo "[3/4] Starting Docker stack (Caddy + Fastify API + ntfy 4GB RAM tmpfs)..."
cd "$SCRIPT_DIR"
docker compose up -d --build

echo "[4/4] Verifying health and RAM tmpfs..."
for _ in $(seq 1 20); do
  if docker exec aerodrop-api node -e "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

docker exec aerodrop-ntfy df -h /var/cache/ntfy/attachments || true

echo ""
echo "============================================================"
echo "  AeroDrop Server is running!"
echo "============================================================"
echo "  Backend URL : $PUBLIC_BASE_URL"
echo "  CORS Origin : $CORS_ORIGIN"
if [ "$MODE" = "2" ] && [ -z "$CLOUDFLARE_TUNNEL_TOKEN" ]; then
  echo "  Tunnel Target: http://127.0.0.1:$PROXY_HTTP_PORT"
elif [ "$MODE" = "3" ]; then
  echo "  Proxy Upstream: http://127.0.0.1:$PROXY_HTTP_PORT"
fi
echo ""
echo "  Next steps:"
echo "  1. Deploy web/ to Vercel, Cloudflare Pages, or any static host with:"
echo "     VITE_API_BASE_URL=$PUBLIC_BASE_URL"
echo "  2. Open your Web App, unlock with your Vault Passcode, and click '+ Add Device'"
echo "     to copy one-line setup commands for Windows, Mac, or iPhone."
echo "============================================================"
