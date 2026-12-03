# Deployment & Verification Guide

Deploy AeroDrop across **Oracle Cloud Always Free** (backend relay + device registry) and **Vercel Hobby** (pure static SPA) at **$0/month**.

---

## 1. Oracle Cloud Setup (Backend + Zero-Disk RAM)

### Prerequisites
- Ubuntu 22.04/24.04 ARM64 or x86_64 VM with Docker & Docker Compose v2.24+
- Node.js (or Docker `node:22-alpine`) to generate the salted `scrypt` passcode hash
- An HTTPS domain or tunnel (Cloudflare Named Tunnel or direct Caddy TLS)

> **Oracle Cloud Billing Safety:** Immediately configure a **$1 Monthly Budget Alert** in OCI Console (**Billing & Cost Management -> Budgets**) so you receive an email if any resource ever exceeds Always Free quotas.

### Step 1: Clone & Configure Environment
```bash
git clone <your-repo-url> aerodrop
cd aerodrop
cp .env.example server/.env
```

Generate cryptographic secrets and hash your vault passcode:
```bash
# 1. Hash your chosen Web App vault passcode (safe scrypt:salt:hash format)
docker run --rm -v "$PWD/server/api:/app" -w /app node:22-alpine \
  node scripts/hash-passcode.js "YOUR_STRONG_PASSCODE"

# 2. Generate API_KEY, JWT_SECRET, and NTFY_INTERNAL_PASSWORD
openssl rand -hex 32   # -> API_KEY
openssl rand -hex 32   # -> JWT_SECRET
openssl rand -hex 24   # -> NTFY_INTERNAL_PASSWORD
```

Edit `server/.env`:
- `PUBLIC_BASE_URL`: Your public HTTPS root (no trailing slash), e.g. `https://drop.example.com`
- `CORS_ORIGIN`: Your exact Vercel Web App origin (no trailing slash), e.g. `https://aerodrop.vercel.app`
- `MAX_UPLOAD_SIZE` & `NTFY_MAX_UPLOAD_SIZE`:
  - Behind **Cloudflare Tunnel (free tier)**: keep `95MB` / `95M` (Cloudflare enforces a 100 MB body cap)
  - Direct **Oracle public IP / Caddy TLS** (ports `80`/`443` open in OCI VCN Security List): set `500MB` / `500M`

### Step 2: Launch Unified Docker Stack
```bash
cd server
docker compose up -d --build
```
*(If using a Cloudflare Named Tunnel inside Compose, pass `--profile tunnel`: `docker compose --profile tunnel up -d --build`.)*

### Step 3: Verify `4G` Zero-Disk RAM (`tmpfs`)
Confirm attachments live exclusively in RAM while `user.db` and `cache.db` persist on disk volumes:
```bash
docker exec aerodrop-ntfy df -h /var/lib/ntfy /var/cache/ntfy /var/cache/ntfy/attachments
```
Expected output for `/var/cache/ntfy/attachments`:
```text
tmpfs                     4.0G         0      4.0G   0% /var/cache/ntfy/attachments
```

---

## 2. Vercel Static SPA Setup (`web/`)

The Web App is a pure static Vite + React SPA. **Zero secrets or tokens are ever stored in Vercel.** All files stream directly from the browser to your Oracle server.

1. Import the Git repository in **Vercel -> Add New Project**.
2. Configure Build Settings:
   - **Root Directory**: `web`
   - **Framework Preset**: `Vite`
   - **Build Command**: `npm run build`
   - **Output Directory**: `dist`
3. Add **one** Environment Variable:
   - `VITE_API_BASE_URL` = `https://drop.example.com` *(your Oracle public HTTPS URL, no trailing slash)*
4. Deploy, copy your final Vercel URL (e.g. `https://aerodrop.vercel.app`), set `CORS_ORIGIN` in `server/.env` to match it exactly, and reload Caddy:
   ```bash
   cd server && docker compose up -d proxy
   ```

---

## 3. Windows Client Setup (`client/`)

1. Copy `client/` to the Windows machine (or run `client\Install-AeroDrop.bat`).
2. Edit `%LOCALAPPDATA%\AirDrop-Relay\config.json` (template in `client/config.example.json`):
   ```json
   {
     "ServerUrl": "https://drop.example.com",
     "WebAppUrl": "https://aerodrop.vercel.app",
     "ApiKey": "<API_KEY from server/.env>",
     "Topic": "<drop-xxxxxx topic for this PC>",
     "DeviceName": "Windows PC",
     "SaveDirectory": "",
     "AskEveryTime": false,
     "AutoCopyText": false
   }
   ```
3. **Context Menu (Right-Click Send)**:
   - Installed automatically by `Install-AeroDrop.bat` (or run `powershell -ExecutionPolicy Bypass -File client\Install-ContextMenu.ps1`).
   - **Windows 11 Note:** Select one or multiple files in Explorer -> right-click -> **Show more options** (or press **Shift + Right Click**) -> **Send with AeroDrop**.
   - To remove the context menu entry cleanly, run `client\Uninstall-ContextMenu.ps1`.

---

## 4. End-to-End Verification Checklist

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
   curl -sI -X OPTIONS -H "Origin: https://aerodrop.vercel.app" https://drop.example.com/drop-test
   ```
   Confirm exactly **one** `Access-Control-Allow-Origin` header matching your Vercel origin (never `*` or duplicated).
4. **Hebrew & UTF-8 Filename Transfer:** Upload a file named `בדיקה שלום.txt` from the Web App or Quick Picker and confirm it saves intact on Windows with zero mojibake.
5. **Windows Multi-File Context Menu:** Select 3 files -> **Shift + Right Click -> Send with AeroDrop** -> verify a single Quick Picker window collects all 3 files.
6. **Idle CPU & Sleep Recovery:** Verify `AirDrop-Listener.ps1` sits near `0%` CPU idle, put laptop to sleep, send a file while asleep, wake laptop -> file delivers automatically via `?since=<last_message_id>`.
