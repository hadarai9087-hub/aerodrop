<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/logo-light.svg" />
  <img alt="AeroDrop" src="docs/assets/logo-light.svg" width="240" />
</picture>

### Instant, private, Apple-style cross-device file, photo, and link drop — running at $0/month.

[![License: MIT](https://img.shields.io/badge/License-MIT-0A84FF?style=flat-square)](LICENSE)
[![Oracle Free Tier](https://img.shields.io/badge/Oracle_Cloud-Always_Free-F80000?style=flat-square&logo=oracle&logoColor=white)](docs/DEPLOYMENT.md)
[![Vercel Static SPA](https://img.shields.io/badge/Vercel-Static_SPA-000000?style=flat-square&logo=vercel&logoColor=white)](docs/DEPLOYMENT.md)
[![Zero-Disk RAM](https://img.shields.io/badge/Relay_Cache-4GB_tmpfs_RAM-30D158?style=flat-square)](#architecture)
[![UTF-8 Safe](https://img.shields.io/badge/Filenames-UTF--8_%26_Hebrew_Safe-5856D6?style=flat-square)](#key-features)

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

- **Zero-Disk RAM Relay (`4 GB tmpfs`)**: Uploaded files live strictly in RAM (`/var/cache/ntfy/attachments`) for up to 12 hours and auto-expire without disk wear, while `user.db`, `cache.db`, and device SQLite metadata persist cleanly on volumes.
- **Pure Static Vercel Web App (No File Proxying)**: Zero secrets in the frontend bundle and zero serverless bandwidth limits — files stream directly from your browser via `XMLHttpRequest` binary `PUT` to your Oracle proxy with live circular progress, speed telemetry, and instant cancel.
- **Apple-Inspired Design & iOS PWA**: Subtle Liquid Glass navigation and sheets, automatic Light & Dark mode matching OS preference, Safe Area ergonomics, clipboard paste, and drag-and-drop onto device nodes.
- **0% Idle CPU Windows Client**: Event-driven async `.NET` WebSocket + persistent Keep-Alive `HttpClient` downloads, `WM_POWERBROADCAST` sleep/Modern Standby recovery, 60s Keepalive Watchdog, `last_message_id` replay, and path-traversal / illegal-character filename sanitization.
- **Multi-File Windows Quick Picker (`--send`)**: Right-click one or multiple files in Windows Explorer (`Show more options` / `Shift + Right Click` in Windows 11) -> Single-Instance Named Pipe IPC + 200ms debounce collects all files into one Apple-style Quick Picker window.
- **Dynamic iOS Shortcuts & Background APNs Push**: Fetch target devices dynamically (`GET /api/devices?format=shortcuts&exclude_type=iphone`), send files via `PUT /<topic>?filename=<UTF-8>` and text/links via `POST`, and receive push alerts via official `ntfy` iOS app (`upstream-base-url: https://ntfy.sh`).
- **Zero Presence Overhead**: No background pings or heartbeats — laptops stay silent at 0% idle CPU and offline messages queue reliably for up to 24 hours.

---

## Architecture

<p align="center">
  <img src="docs/assets/architecture.svg" alt="AeroDrop System Architecture" width="100%" />
</p>

---

## Security & Free-Tier Matrix

| Layer | Security Control | Free-Tier Design |
| --- | --- | --- |
| **Reverse Proxy (Caddy)** | Strips upstream `Access-Control-*`, enforces strict single `CORS_ORIGIN`, rate limits `/api/auth/login` (5/15m per IP) | Runs in Docker on Oracle Always Free |
| **Relay (`ntfy`)** | `auth-default-access: deny-all`, `drop-*` randomized topics, `X-API-Key` -> `forward_auth` exchange | `4 GB` `tmpfs` RAM attachment cache (no disk fill) |
| **Auth & Device API** | Salted `scrypt` passcode hash, constant-time `X-API-Key` validation, short/7d JWT minting scoped `ntfy` `tk_...` tokens | Lightweight Fastify + SQLite container |
| **Web App (`web/`)** | Zero secrets or tokens in bundle; vault passcode unlock required | Pure static Vite + React SPA on Vercel Hobby (`$0`) |
| **Windows Client (`client/`)** | Local `config.json` (gitignored), traversal & DOS-device sanitization, non-destructive `(1)` duplicate naming | Native PowerShell + `.NET` (0% idle CPU) |

---

## Quick Start

1. **Deploy Oracle Server & Vercel Web App**: Follow the step-by-step instructions in [**Deployment Guide**](docs/DEPLOYMENT.md).
2. **Set up iPhone Sharing & Receiving**: Build the dynamic Share Sheet shortcut and `ntfy` push listener via the [**iOS Shortcut Guide**](docs/IOS_SHORTCUT_GUIDE.md).
3. **Install Windows Client**: Run [`client/Install-AeroDrop.bat`](client/Install-AeroDrop.bat) and configure `%LOCALAPPDATA%\AirDrop-Relay\config.json` from [`config.example.json`](config.example.json).

---

## Repository Structure

```text
.
├── server/                 # Oracle Cloud unified Docker stack (Caddy + Fastify/SQLite API + ntfy tmpfs)
├── web/                    # Pure static Vite + React + Tailwind + Framer Motion PWA for Vercel
├── client/                 # Windows background WebSocket receiver, AirDrop banner, & Quick Picker IPC
├── docs/                   # Deployment guide, iOS Shortcut guide, and visual assets
├── .env.example            # Server environment template (no secrets)
├── config.example.json     # Client config template (no secrets)
└── LICENSE                 # MIT License
```
