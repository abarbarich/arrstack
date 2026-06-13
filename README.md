# ArrStack

**One Proxmox LXC. The whole *arr media stack. No Docker, no per-app container sprawl.**

The popular Proxmox helper scripts spin up a *separate* container for every app —
Sonarr in one CT, Radarr in another, and so on — burning an IP address and a slice
of overhead each. ArrStack puts the entire stack in **a single Debian 12 LXC**,
installed natively as systemd services.

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/abarbarich/arrstack/main/arrstack.sh)"
```

> Run this **on your Proxmox VE host** (as root). It creates the container, installs
> everything, and prints the URLs when it's done.

---

## What it installs

Every app is optional and individually selectable (interactive checklist, or the
`APPS` env var). Defaults are marked ✓.

| App | Default | Port | Role |
|-----------|:---:|------:|------|
| Sonarr | ✓ | 8989 | TV |
| Radarr | ✓ | 7878 | Movies |
| Lidarr | ✓ | 8686 | Music |
| Prowlarr | ✓ | 9696 | Indexer manager (syncs indexers to the *arr apps) |
| Jackett | ✓ | 9117 | Indexer proxy |
| Bazarr | ✓ | 6767 | Subtitles |
| Jellyseerr | ✓ | 5055 | Requests (Jellyfin/Plex/Emby) |
| qBittorrent | ✓ | 8080 | Torrent download client |
| Jellyfin | — | 8096 | Media server (optional) |
| Plex | — | 32400 | Media server (optional) |

All native — the four Servarr apps and Jackett are self-contained .NET, Bazarr runs
in a Python venv, Jellyseerr is built from source on Node 22, qBittorrent is the
static `qbittorrent-nox` binary. No Docker layer inside the container.

---

## Requirements

- **Proxmox VE 8.x** host (the script uses `pct` / `pveam` / `pvesh`).
- Internet access from the host and the container.
- A `debian-12-standard` template (downloaded automatically if missing).
- Enough RAM for the container — **4 GB recommended** (the Jellyseerr build step is
  memory-hungry and will OOM below ~3 GB; the default CT gets 4 GB + 2 GB swap).

---

## Configuration

Everything is overridable by environment variable. With a TTY you also get a
whiptail menu; pipe the script or pass `-y`/`--yes` for a fully non-interactive run.

### Container

| Variable | Default | Notes |
|---|---|---|
| `CTID` | next free | Container ID |
| `CT_HOSTNAME` | `arrstack` | |
| `CT_CORES` | `4` | |
| `CT_RAM` | `4096` | MB |
| `CT_SWAP` | `2048` | MB |
| `CT_DISK` | `16` | GB (rootfs — keep media on a bind mount, see below) |
| `CT_BRIDGE` | `vmbr0` | |
| `CT_STORAGE` | `local-lvm` | rootfs storage pool |
| `TEMPLATE_STORAGE` | `local` | where the template is stored |
| `CT_NET` | `dhcp` | or a CIDR, e.g. `192.168.1.50/24` |
| `CT_GW` | — | gateway for a static IP |
| `CT_UNPRIVILEGED` | `1` | unprivileged container |
| `CT_FEATURES` | `nesting=1,keyctl=1` | |
| `CT_PASSWORD` | random | root password (printed at the end) |

### Stack

| Variable | Default | Notes |
|---|---|---|
| `APPS` | core 8 (✓ above) | space-separated list |
| `ARRSTACK_USER` / `ARRSTACK_GROUP` | `media` | shared service account |
| `ARRSTACK_DATA` | `/data` | media root inside the CT |
| `ARRSTACK_GPU` | `0` | `1` = pass host iGPU into the CT (Jellyfin/Plex) |
| `JELLYSEERR_SLUG` | `seerr-team/seerr` | source repo (see note below) |
| `JELLYSEERR_REF` | latest release | pin a specific tag |
| `ARRSTACK_REPO` / `ARRSTACK_BRANCH` | `abarbarich/arrstack` / `main` | where the in-CT installer is fetched from |

### Examples

```bash
# Minimal: just the core *arr apps + Prowlarr, static IP, no download client
APPS="sonarr radarr lidarr prowlarr bazarr jellyseerr" \
CT_NET="192.168.1.50/24" CT_GW="192.168.1.1" \
bash -c "$(curl -fsSL https://raw.githubusercontent.com/abarbarich/arrstack/main/arrstack.sh)" -- --yes

# Everything including Jellyfin with GPU passthrough
APPS="sonarr radarr lidarr prowlarr jackett bazarr jellyseerr qbittorrent jellyfin" \
bash -c "$(curl -fsSL https://raw.githubusercontent.com/abarbarich/arrstack/main/arrstack.sh)" -- --gpu --yes
```

---

## Media storage & bind mounts

Inside the CT, ArrStack creates a single-root layout so **hardlinks and atomic
moves** work between the download client and the *arr libraries (the
[TRaSH Guides](https://trash-guides.info/) approach):

```
/data
├── media/{movies,tv,music}     # *arr libraries
└── torrents/{movies,tv,music,incomplete}   # qBittorrent
```

Point your real storage at `/data` with a Proxmox bind mount (run on the host):

```bash
pct set <CTID> -mp0 /tank/media,mp=/data/media
```

For an **unprivileged** CT you'll also need the host directory readable/writable by
the mapped `media` UID/GID (or set up an idmap). Keeping everything under one
mountpoint preserves hardlinking.

---

## Hardware transcoding (Jellyfin / Plex)

If you install a media server and want HW transcoding, the CT needs the host's GPU
render node. Pass `--gpu` (or `ARRSTACK_GPU=1`) and the script adds, to
`/etc/pve/lxc/<CTID>.conf`:

```
dev0: /dev/dri/renderD128,gid=104
dev1: /dev/dri/card0,gid=44
```

…and adds the `jellyfin`/`plex` user to the in-container `render`/`video` groups.
(GIDs are read from the host at runtime.) NVIDIA passthrough is more involved and is
out of scope here. **If your Proxmox host can't transcode, skip this** and run your
media server elsewhere — ArrStack is happy to feed an external Jellyfin/Plex.

---

## After install

- Credentials (incl. the generated qBittorrent password) are saved in the CT at
  `/root/arrstack-credentials.txt`:
  ```bash
  pct exec <CTID> -- cat /root/arrstack-credentials.txt
  ```
- Wire it up: **Prowlarr → Settings → Apps** to push indexers to Sonarr/Radarr/Lidarr;
  add qBittorrent as the download client in each *arr (host `localhost`, port `8080`);
  point Bazarr and Jellyseerr at the *arr apps. Everything is on `localhost` inside
  the one container.
- Manage services normally: `systemctl status sonarr`, `journalctl -u jellyseerr -f`, etc.

---

## Updating

- **Servarr apps + Jackett**: built-in updater (Settings → Updates) — they self-update.
- **qBittorrent / Bazarr / Jellyseerr**: re-run the relevant installer module inside
  the CT, e.g. `ARRSTACK_APPS=jellyseerr bash /opt/arrstack/install/install.sh`
  (re-runs base prep + just that app).

---

## A note on "Jellyseerr"

Jellyseerr was rebranded to **Seerr** in early 2026 (`fallenbagel/jellyseerr` →
`seerr-team/seerr`). ArrStack installs the maintained project and falls back to the
legacy slug if needed (GitHub redirects it anyway). Override with `JELLYSEERR_SLUG` /
`JELLYSEERR_REF` to pin a specific source or version.

---

## Security

These apps have **no authentication on by default** and the WebUIs are reachable on
your LAN. Don't expose the container to the internet directly — put it behind your
firewall and reach it over VPN/Tailscale, or front it with an authenticated reverse
proxy. Set strong WebUI passwords in each app after first login.

---

## How it works

```
arrstack.sh            # runs on the PVE host: creates the LXC, then…
└── install/install.sh # runs inside the CT: base prep + selected app modules
    ├── base.sh        #   packages, media user, /data layout
    ├── servarr.sh     #   generic installer for sonarr/radarr/lidarr/prowlarr
    └── apps/*.sh      #   jackett, bazarr, jellyseerr, qbittorrent, jellyfin, plex
lib/helpers.sh         # shared logging / arch detection / download helpers
```

## License

[MIT](LICENSE). Provided as-is — review the scripts before running them as root.
