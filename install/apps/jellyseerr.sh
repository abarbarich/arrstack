#!/usr/bin/env bash
# install/apps/jellyseerr.sh — Jellyseerr / Seerr request manager (Node.js).
# Provides: install_jellyseerr()
#
# Jellyseerr was rebranded to "Seerr" (repo fallenbagel/jellyseerr ->
# seerr-team/seerr) in early 2026. We target the maintained project and fall
# back to the legacy slug (which GitHub redirects anyway). Override with:
#   JELLYSEERR_SLUG=owner/repo   JELLYSEERR_REF=vX.Y.Z
#
# The `pnpm build` (Next.js) step is memory-hungry and OOMs on small boxes;
# we size the V8 heap to the container's RAM and rely on swap as backstop.

_install_node22() {
  if have node; then
    local maj; maj="$(node -v 2>/dev/null | sed -E 's/^v([0-9]+).*/\1/')"
    [ -n "$maj" ] && [ "$maj" -ge 20 ] && { msg_ok "Node $(node -v) already present"; return 0; }
  fi
  msg_info "Installing Node.js 22 (NodeSource)"
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null
  apt-get install -y -qq nodejs >/dev/null
  msg_ok "Node $(node -v) installed"
}

install_jellyseerr() {
  header "Jellyseerr (Seerr)"

  apt-get install -y -qq git >/dev/null
  _install_node22

  local slug="${JELLYSEERR_SLUG:-seerr-team/seerr}"
  local ref="${JELLYSEERR_REF:-}"
  [ -z "$ref" ] && ref="$(github_latest_tag "$slug")"

  systemctl stop jellyseerr 2>/dev/null || true
  rm -rf /opt/jellyseerr

  msg_info "Cloning ${slug}${ref:+ @ ${ref}}"
  if ! git clone --depth=1 ${ref:+--branch "$ref"} "https://github.com/${slug}.git" /opt/jellyseerr 2>/dev/null; then
    msg_warn "Clone of ${slug} failed — falling back to fallenbagel/jellyseerr"
    rm -rf /opt/jellyseerr
    git clone --depth=1 "https://github.com/fallenbagel/jellyseerr.git" /opt/jellyseerr
  fi

  cd /opt/jellyseerr

  # Corepack provisions the pnpm version pinned in package.json's packageManager
  # field and installs a `pnpm` shim alongside the node binary (on PATH).
  have corepack || npm install -g corepack >/dev/null 2>&1 || true
  corepack enable >/dev/null 2>&1 || true
  export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
  export CYPRESS_INSTALL_BINARY=0
  have pnpm || die "pnpm unavailable after 'corepack enable' (Node $(node -v))"

  # Size the build heap to available RAM (cap 4096, floor 1536), MemTotal-1024.
  local mem_mb heap
  mem_mb="$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)"
  heap=$(( mem_mb - 1024 )); [ "$heap" -gt 4096 ] && heap=4096; [ "$heap" -lt 1536 ] && heap=1536
  export NODE_OPTIONS="--max-old-space-size=${heap}"

  msg_info "Installing dependencies (pnpm)"
  pnpm install --frozen-lockfile >/dev/null

  msg_info "Building (heap=${heap}MB — this is the slow step)"
  if ! pnpm build; then
    die "Jellyseerr build failed (commonly out-of-memory). Give the CT >=3GB RAM (or add swap) and re-run."
  fi

  install -d -o "$APP_USER" -g "$APP_GROUP" /opt/jellyseerr/config
  chown -R "$APP_USER":"$APP_GROUP" /opt/jellyseerr

  write_file /etc/systemd/system/jellyseerr.service <<EOF
[Unit]
Description=Jellyseerr (Seerr)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_GROUP}
UMask=0002
WorkingDirectory=/opt/jellyseerr
Environment=NODE_ENV=production
Environment=PORT=5055
Environment=CONFIG_DIRECTORY=/opt/jellyseerr/config
ExecStart=/usr/bin/node /opt/jellyseerr/dist/index.js
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now jellyseerr >/dev/null 2>&1
  msg_ok "Jellyseerr running on port 5055"
}
