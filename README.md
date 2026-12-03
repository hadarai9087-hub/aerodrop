<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/logo-light.svg" />
  <img alt="AeroDrop" src="docs/assets/logo-light.svg" width="240" />
</picture>

### Instant, private, Apple-style cross-device file, photo, and link drop — self-hosted anywhere.

[![License: MIT](https://img.shields.io/badge/License-MIT-0A84FF?style=flat-square)](LICENSE)
[![Any Docker Host](https://img.shields.io/badge/Docker-Any_Linux_Server-2496ED?style=flat-square&logo=docker&logoColor=white)](docs/DEPLOYMENT.md)
[![Static SPA](https://img.shields.io/badge/Frontend-Static_SPA-000000?style=flat-square&logo=vite&logoColor=white)](docs/DEPLOYMENT.md)
[![Zero-Disk RAM](https://img.shields.io/badge/Relay_Cache-4GB_tmpfs_RAM-30D158?style=flat-square)](#architecture)
[![UTF-8 Safe](https://img.shields.io/badge/Filenames-UTF--8_%26_Unicode_Safe-5856D6?style=flat-square)](#key-features)

<br />

<img src="docs/assets/hero-banner.png" alt="AeroDrop Web App across Desktop and iPhone" width="100%" />

</div>

---

## Showcase

<p align="center">
  <img src="docs/assets/showcase-webapp.png" alt="AeroDrop Web App in Dark Mode, Light Mode, and iOS PWA" width="100%" />
</p>

<p align="center">
  <img src="docs/assets/showcase-windows.png" alt="AeroDrop Windows Quick Picker and macOS Sequoia-style Receiving Banner" width="100%" />
</p>

---

## Key Features

- **Self-Hosted Anywhere (Zero Vendor Lock-In)**: Runs via Docker Compose on **any Linux machine** — Home Server, Ubuntu/Debian VPS (Hetzner, DigitalOcean, Linode, Oracle Cloud Free Tier, etc.), Proxmox LXC, or Raspberry Pi. Includes an interactive 60-second setup wizard (`server/setup.sh`).
- **Zero-Disk RAM Relay (`4 GB tmpfs`)**: Uploaded files live strictly in RAM (`/var/cache/ntfy/attachments`) for up to 12 hours and auto-expire without disk wear, while `user.db`, `cache.db`, and device SQLite metadata persist cleanly on volumes.
- **Pure Static Web App (No File Proxying)**: Deploy `web/` on Vercel, Cloudflare Pages, Netlify, GitHub Pages, or Nginx — zero secrets in the frontend bundle and zero serverless bandwidth limits. Files stream directly from your browser via `XMLHttpRequest` binary `PUT` with live circular progress, speed telemetry, and cancel.
- **Apple-Inspired Design & iOS PWA**: Subtle Liquid Glass navigation and sheets, Light & Dark mode, English / Hebrew UI, Safe Area ergonomics, clipboard paste, and drag-and-drop onto device nodes.
- **0% Idle CPU Windows & macOS Clients**: Event-driven async WebSocket/HTTPS listeners, sleep/wake recovery, `last_message_id` replay, Win11 DWM Acrylic Tray popover, and path-traversal / illegal-character filename sanitization.
- **Multi-File Windows Quick Picker (`--send`)**: Right-click one or multiple files in Windows Explorer (`Show more options` / `Shift + Right Click` in Windows 11) -> Single-Instance Named Pipe IPC + 200ms debounce collects all files into one Quick Picker window.
- **Dynamic iOS Shortcuts & Background APNs Push**: Fetch target devices dynamically (`GET /api/devices?format=targets&exclude_type=iphone`), send files via `PUT /<topic>?filename=<UTF-8>` and text/links via `POST`, and receive push alerts via the official `ntfy` iOS app (`upstream-base-url: https://ntfy.sh`).

---

## Architecture

<p align="center">
  <img src="docs/assets/architecture.svg" alt="AeroDrop System Architecture" width="100%" />
</p>

---

## Security Matrix

| Layer | Security Control | Design |
| --- | --- | --- |
| **Reverse Proxy (Caddy)** | Strips upstream `Access-Control-*`, enforces strict single `CORS_ORIGIN`, supports automatic Let's Encrypt HTTPS or tunnel forwarding | Included in Docker Compose (`server/`) |
| **Relay (`ntfy`)** | `auth-default-access: deny-all`, `drop-*` randomized topics, `X-API-Key` -> `forward_auth` exchange | `4 GB` `tmpfs` RAM attachment cache |
| **Auth & Device API** | Salted `scrypt` passcode hash, constant-time `X-API-Key` validation, 5/15m IP rate limit, scoped `ntfy` `tk_...` tokens | Lightweight Fastify + SQLite container |
| **Web App (`web/`)** | Zero secrets or tokens in bundle; vault passcode unlock required | Pure static Vite + React SPA |
| **Desktop Clients (`client/`)** | Local `config.json` (gitignored), traversal & DOS-device sanitization, non-destructive `(1)` duplicate naming | Native PowerShell + `.NET` (Win) / Bash + JXA (Mac) |

---

## Quick Start

1. **One-Command Server Setup (`server/`)**: Run `bash server/setup.sh` on any Linux host with Docker, or follow [**Deployment Guide**](docs/DEPLOYMENT.md).
2. **Deploy Static Web App (`web/`)**: Host `web/` on Vercel, Cloudflare Pages, or any static host with `VITE_API_BASE_URL` pointing to your server.
3. **Connect Windows, Mac, or iPhone**: Unlock the Web App -> click **`+ Add Device`** -> copy the ready-to-run Windows PowerShell / Mac Terminal command or follow the [**iOS Shortcut Guide**](docs/IOS_SHORTCUT_GUIDE.md).

---

## Repository Structure

```text
.
├── server/                 # Universal Docker stack (Caddy + Fastify/SQLite API + ntfy tmpfs + setup.sh)
├── web/                    # Pure static Vite + React + Tailwind + Framer Motion PWA
├── client/                 # Windows/macOS one-line installers, background receivers, & Quick Picker
├── docs/                   # Deployment guide, iOS Shortcut guide, and visual assets
├── .env.example            # Server environment template (no secrets)
├── config.example.json     # Client config template (no secrets)
└── LICENSE                 # MIT License
```
