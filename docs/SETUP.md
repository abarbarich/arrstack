# ArrStack — first-run wiring guide

The stack is running, but the apps don't know about each other yet. This is the
one part that can't be fully automated — every app needs a couple of API keys and
paths to find its neighbours. It's ~15 minutes, once.

Everything talks over the internal Docker network, so services address each other
by **container name** (`sonarr`, `qbittorrent`, …), and you reach the WebUIs from
your browser at **`http://<host-ip>:<port>`**.

| App | URL | You'll need its… |
|---|---|---|
| qBittorrent | `http://<host>:8080` | login + save paths |
| Prowlarr | `http://<host>:9696` | to push indexers to the *arr apps |
| Sonarr | `http://<host>:8989` | API key, root folder, download client |
| Radarr | `http://<host>:7878` | API key, root folder, download client |
| Lidarr | `http://<host>:8686` | API key, root folder, download client |
| Bazarr | `http://<host>:6767` | links to Sonarr/Radarr |
| Jellyseerr | `http://<host>:5055` | links to Sonarr/Radarr + your media server |

> **The golden rule for paths:** every container sees the same tree at `/data`.
> Downloads go to `/data/torrents`, libraries live at `/data/media/{tv,movies,music}`.
> Because it's one filesystem, imports are instant **hardlinks**, not copies — so
> always use `/data/...` paths inside the apps, never `/config` or host paths.

Do the steps in this order; each one builds on the last.

---

## 0. Set a login on each app

On first launch the *arr apps ask you to set an **authentication method**. Choose
**Forms (Login Page)**, set a username/password, and (optional but handy on a
trusted LAN) tick **"Enabled (Disabled for Local Addresses)"** so you're not
prompted from inside your network.

![Sonarr first-run authentication screen](img/00-sonarr-auth.png)

Find each app's **API key** under **Settings → General → Security**. You'll paste
these into Prowlarr, Bazarr and Jellyseerr shortly.

![Where to find the API key — Settings → General](img/01-sonarr-apikey.png)

---

## 1. qBittorrent — download client

1. Log in at `http://<host>:8080`. The default user is **`admin`**; the first-run
   password is printed in the log:
   ```bash
   docker logs qbittorrent | grep -i "temporary password"
   ```
   Then set a permanent password under **Tools → Options → Web UI**.

   ![qBittorrent login page](img/10-qbittorrent-login.png)

2. **Tools → Options → Downloads** — point the paths at the shared tree:
   - **Default Save Path:** `/data/torrents`
   - **Keep incomplete torrents in:** `/data/torrents/incomplete`

   ![qBittorrent Downloads options — save paths](img/11-qbittorrent-downloads.png)

3. **Categories** (right-click the *Categories* sidebar → *Add category*). These
   let each *arr sort its own downloads. Create:
   - `tv-sonarr`  → save path `/data/torrents/tv`
   - `radarr`     → save path `/data/torrents/movies`
   - `lidarr`     → save path `/data/torrents/music`

---

## 2. Prowlarr — indexers, once, for everything

Prowlarr manages your indexers in one place and **pushes** them to Sonarr/Radarr/
Lidarr automatically. (This is why Jackett isn't needed.)

### 2a. Add FlareSolverr (for Cloudflare-protected indexers)

**Settings → Indexers**, scroll to **Indexer Proxies → + → FlareSolverr**:
- **Tags:** `flaresolverr`
- **Host:** `http://flaresolverr:8191`

![Prowlarr FlareSolverr proxy](img/20-prowlarr-flaresolverr.png)

Any indexer that needs it gets the `flaresolverr` tag.

### 2b. Add indexers

**Indexers → Add Indexer**, search for the trackers you use, and add them. Public
ones work immediately; private trackers need your credentials/passkey.

![Prowlarr add indexer](img/21-prowlarr-add-indexer.png)

### 2c. Connect Prowlarr to the *arr apps

**Settings → Apps → + → Sonarr** (repeat for Radarr, Lidarr):
- **Prowlarr Server:** `http://prowlarr:9696`
- **Sonarr Server:** `http://sonarr:8989`
- **API Key:** Sonarr's API key (from step 0)

![Prowlarr → Apps → add Sonarr](img/22-prowlarr-apps.png)

Save, then **Sync App Indexers**. Your indexers now appear inside every *arr — you
never touch indexers in Sonarr/Radarr again.

---

## 3. Sonarr / Radarr / Lidarr — root folders + download client

Do this in each of the three (Sonarr shown; Radarr/Lidarr are identical bar the
paths and category).

### 3a. Root folder

**Settings → Media Management → Root Folders → Add**:
- Sonarr: `/data/media/tv`
- Radarr: `/data/media/movies`
- Lidarr: `/data/media/music`

![Sonarr root folder](img/30-sonarr-rootfolder.png)

### 3b. Add qBittorrent as the download client

**Settings → Download Clients → + → qBittorrent**:
- **Host:** `qbittorrent`   **Port:** `8080`
- **Username / Password:** your qBittorrent WebUI login
- **Category:** `tv-sonarr` (Radarr → `radarr`, Lidarr → `lidarr`)

![Sonarr download client — qBittorrent](img/31-sonarr-downloadclient.png)

A green **Test** ✓ means Sonarr can talk to qBittorrent over the Docker network.
Indexers are already present (pushed by Prowlarr), so you're ready to search.

> **Hardlinks check:** Settings → Media Management → tick **"Use Hardlinks instead
> of Copy"**. With the single `/data` mount this makes imports instant and
> space-free. If imports ever *copy* instead, your paths aren't on one mount.

---

## 4. Bazarr — subtitles

**Settings → Sonarr** and **Settings → Radarr** — connect Bazarr to each:
- **Address:** `sonarr` / `radarr`   **Port:** `8989` / `7878`
- **API Key:** the app's API key

![Bazarr → Sonarr connection](img/40-bazarr-sonarr.png)

Then **Settings → Languages** (pick your subtitle languages + a profile) and
**Settings → Providers** (add subtitle sources like OpenSubtitles).

---

## 5. Jellyseerr — the request front-end

Open `http://<host>:5055`. The setup wizard:

1. **Sign in** with your **Jellyfin**, **Plex** or **Emby** account and select
   your libraries.

   ![Jellyseerr first-run sign-in](img/50-jellyseerr-signin.png)

2. **Settings → Services → Radarr / Sonarr → Add**:
   - **Hostname:** `radarr` / `sonarr`   **Port:** `7878` / `8989`
   - **API Key:** the app's API key
   - Pick the **Quality Profile** and **Root Folder** (`/data/media/...`) it should use.

Now requests in Jellyseerr flow to Radarr/Sonarr → search your Prowlarr indexers →
download via qBittorrent → hardlink-import into `/data/media` → appear in your
media server. Done.

---

## 6. (Optional) Friendly `.home` names via Caddy

Caddy serves `http://sonarr.home`, `http://radarr.home`, etc. To use them, point
your LAN DNS (Pi-hole, router, …) for `*.home` at this host's IP. Edit
`caddy/Caddyfile` to add your external Jellyfin/Plex, then:

```bash
docker compose restart caddy
```

If you'd rather not bother with DNS, ignore Caddy and keep using `host:port`.

---

## Verify it end-to-end

1. In Sonarr, add a show → **Search** an episode. It should grab a release, show
   up in qBittorrent under the `tv-sonarr` category, and on completion import into
   `/data/media/tv` as a hardlink.
2. Or request something in Jellyseerr and watch it flow through automatically.

```bash
# handy checks
docker compose ps                     # everything Up?
docker logs -f sonarr                 # follow an import
docker exec gluetun wget -qO- https://ipinfo.io/ip   # VPN exit IP (if enabled)
```

Stuck? 90% of wiring problems are a **path** (use `/data/...` everywhere) or an
**API key** typo. The green **Test** button in each app tells you which link is broken.
