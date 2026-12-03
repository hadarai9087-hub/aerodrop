# Deployment & Verification Guide

Run AeroDrop's backend on **any Linux host with Docker** (Home Server, Hetzner, DigitalOcean, Linode, Proxmox, Raspberry Pi, Oracle Cloud Free Tier, etc.) and host `web/` on any static platform (Vercel, Cloudflare Pages, Netlify, or your own web server).

---

## 1. Fastest Method: 60-Second Interactive Setup (`server/setup.sh`)

### Prerequisites
- Linux server (x86_64 or ARM64) with Docker & Docker Compose v2.24+ (`curl -fsSL https://get.docker.com | sh`)
- One of:
  - A domain pointing to your server IP (built-in Caddy Automatic HTTPS on ports `80`/`443`), **OR**
  - A Cloudflare Tunnel (zero open firewall ports — ideal for home networks behind NAT/CGNAT), **OR**
  - An existing reverse proxy (Nginx / Traefik / host Caddy)

### Run the Setup Wizard
```bash
git clone <your-repo-url> aerodrop
cd aerodrop
bash server/setup.sh
```

`server/setup.sh` automatically:
1. Hashes your chosen Vault Passcode (`scrypt:salt:hash`).
2. Generates fresh random `API_KEY`, `JWT_SECRET`, and `NTFY_INTERNAL_PASSWORD` secrets.
3. Configures `server/.env` (`chmod 600`) for your chosen exposure mode (Auto-HTTPS, Cloudflare Tunnel, or Local Proxy).
4. Builds & starts Docker Compose and verifies `/api/health` and the `4 GB tmpfs` RAM cache.

---

## 2. Manual Server Setup (`server/.env`)

If you prefer configuring `server/.env` manually:

```bash
cp .env.example server/.env
```

Generate secrets and hash your vault passcode:
```bash
# 1. Hash your chosen Web App vault passcode
docker run --rm -v "$PWD/server/api:/app" -w /app node:22-alpine \
  node scripts/hash-passcode.js "YOUR_STRONG_PASSCODE"

# 2. Generate API_KEY, JWT_SECRET, and NTFY_INTERNAL_PASSWORD
openssl rand -hex 32   # -> API_KEY
openssl rand -hex 32   # -> JWT_SECRET
openssl rand -hex 24   # -> NTFY_INTERNAL_PASSWORD
```

Key variables in `server/.env`:
- `PUBLIC_BASE_URL`: Public HTTPS root (no trailing slash), e.g. `https://drop.example.com`.
- `CORS_ORIGIN`: Exact Web App origin allowed by CORS (no trailing slash), e.g. `https://your-webapp.example.com`.
- **Direct Auto-HTTPS on port `80`/`443`:** set `SITE_ADDRESS=drop.example.com`, `MAX_UPLOAD_SIZE=500MB`, `NTFY_MAX_UPLOAD_SIZE=500M`, and run:
  ```bash
  cd server && docker compose -f docker-compose.yml -f docker-compose.https.yml up -d --build
  ```
- **Cloudflare Tunnel / Local Reverse Proxy:** leave `SITE_ADDRESS=:80`, set `PROXY_BIND_PREFIX=127.0.0.1:` and `PROXY_HTTP_PORT=25565` (keep `95MB` / `95M` behind Cloudflare Free Tier), and run:
  ```bash
  cd server && docker compose up -d --build
  ```
  *(Pass `--profile tunnel` if using the bundled `cloudflared` container with `CLOUDFLARE_TUNNEL_TOKEN`.)*

Verify RAM-only attachments:
```bash
docker exec aerodrop-ntfy df -h /var/lib/ntfy /var/cache/ntfy /var/cache/ntfy/attachments
```

> **Optional Oracle Cloud Always Free Note:** If using OCI, open TCP `80`/`443` in your VCN Security List (unless using Cloudflare Tunnel) and set a **$1 Monthly Budget Alert** under **Billing & Cost Management -> Budgets**.

---

## 3. Static Web App Setup (`web/`)

The Web App is a pure static Vite + React SPA. **Zero secrets or tokens are stored in the frontend bundle.** Files stream directly from your browser to your AeroDrop backend.

1. Deploy `web/` on **Vercel**, **Cloudflare Pages**, **Netlify**, or build statically (`cd web && npm install && npm run build` -> `web/dist`):
   - **Root Directory**: `web`
   - **Framework Preset**: `Vite`
   - **Build Command**: `npm run build`
   - **Output Directory**: `dist`
2. Set environment variable:
   - `VITE_API_BASE_URL` = `https://drop.example.com` *(your public AeroDrop backend URL, no trailing slash)*
   - *(Optional)* `VITE_CLIENT_REPO` = `your-username/your-aerodrop-fork` *(if using your own GitHub repo for desktop one-line installers)*
3. Set `CORS_ORIGIN` in `server/.env` to match your deployed Web App URL cleanly and restart the proxy:
   ```bash
   cd server && docker compose up -d proxy
   ```

---

## 4. Desktop & Mobile Clients

Open your deployed Web App, unlock the vault, and click **`+ Add Device`**:
- **Windows:** Copy the one-line PowerShell command shown in the device card (`Manage Devices -> Windows -> Copy PowerShell`). Includes Explorer right-click **`Send with AeroDrop`**, Win11 Acrylic Tray popover, Auto-Startup toggle, and English/Hebrew switcher.
- **macOS:** Copy the one-line Terminal command shown in the device card (`Manage Devices -> Mac -> Copy Terminal`). Installs `LaunchAgent` background receiver + `aerodrop <file>` CLI.
- **iPhone / iPad:** Follow [**iOS Shortcut Guide**](IOS_SHORTCUT_GUIDE.md).

---

## 5. End-to-End Verification Checklist

1. **API Health & Private Topics:**
   ```bash
   curl -s https://drop.example.com/api/health
   # -> {"status":"ok","service":"aerodrop-api"}

   curl -s -o /dev/null -w "%{http_code}\n" https://drop.example.com/drop-test/json?poll=1
   # -> 403 (deny-all enforced)
   ```
2. **Brute-Force Rate Limit:** 6 consecutive bad `POST /api/auth/login` calls from the same IP return `429 Too Many Requests`.
3. **Single Strict CORS Header:**
   ```bash
   curl -sI -X OPTIONS -H "Origin: https://your-webapp.example.com" https://drop.example.com/drop-test
   ```
   Confirm exactly **one** `Access-Control-Allow-Origin` header matching your Web App origin.
4. **Unicode Filename Transfer:** Upload a file with non-ASCII characters (e.g. Hebrew/Arabic/CJK/emoji) and confirm it saves intact on Windows/Mac.
5. **Idle CPU & Sleep Recovery:** Put the Windows laptop to sleep, send a file while asleep, wake it up -> file delivers automatically via `?since=<last_message_id>`.
