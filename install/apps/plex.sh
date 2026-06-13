#!/usr/bin/env bash
# install/apps/plex.sh — Plex Media Server (official APT repo).
# Provides: install_plex()
#
# Uses the current repo.plex.tv/deb repository + signed-by keyring (the old
# downloads.plex.tv/repo/deb + apt-key method is deprecated). Claiming the
# server is interactive (plex.tv/claim) and left to the user.

install_plex() {
  header "Plex Media Server"

  install -d /etc/apt/keyrings
  msg_info "Adding Plex APT repository"
  curl -fsSL https://downloads.plex.tv/plex-keys/PlexSign.v2.key \
    | gpg --dearmor --yes -o /etc/apt/keyrings/plexmediaserver.v2.gpg

  write_file /etc/apt/sources.list.d/plexmediaserver.list <<'EOF'
deb [signed-by=/etc/apt/keyrings/plexmediaserver.v2.gpg] https://repo.plex.tv/deb/ public main
EOF

  apt-get update -qq
  msg_info "Installing plexmediaserver"
  apt-get install -y -qq plexmediaserver >/dev/null

  # Let Plex read the shared media tree.
  usermod -aG "$APP_GROUP" plex 2>/dev/null || true
  if [ "${ARRSTACK_GPU:-0}" = "1" ]; then
    getent group render >/dev/null 2>&1 && usermod -aG render plex || true
    getent group video  >/dev/null 2>&1 && usermod -aG video  plex || true
    msg_info "Added plex to render/video for hardware transcoding (Plex Pass)"
  fi

  systemctl enable --now plexmediaserver >/dev/null 2>&1 || true
  msg_ok "Plex running on port 32400 — claim it at http://<ct-ip>:32400/web"
}
