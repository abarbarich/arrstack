#!/usr/bin/env bash
# install/apps/jellyfin.sh — Jellyfin media server (official APT repo).
# Provides: install_jellyfin()
#
# Optional. Hardware transcoding inside an LXC needs /dev/dri passed through
# from the Proxmox host (see arrstack.sh --gpu and the README); when
# ARRSTACK_GPU=1 we add the jellyfin user to render/video.

install_jellyfin() {
  header "Jellyfin"

  install -d /etc/apt/keyrings
  msg_info "Adding Jellyfin APT repository"
  curl -fsSL https://repo.jellyfin.org/jellyfin_team.gpg.key \
    | gpg --dearmor --yes -o /etc/apt/keyrings/jellyfin.gpg

  write_file /etc/apt/sources.list.d/jellyfin.sources <<EOF
Types: deb
URIs: https://repo.jellyfin.org/debian
Suites: bookworm
Components: main
Architectures: ${ARCH_DEB}
Signed-By: /etc/apt/keyrings/jellyfin.gpg
EOF

  apt-get update -qq
  msg_info "Installing jellyfin"
  apt-get install -y -qq jellyfin >/dev/null

  # Let Jellyfin read the shared media tree.
  usermod -aG "$APP_GROUP" jellyfin 2>/dev/null || true
  if [ "${ARRSTACK_GPU:-0}" = "1" ]; then
    getent group render >/dev/null 2>&1 && usermod -aG render jellyfin || true
    getent group video  >/dev/null 2>&1 && usermod -aG video  jellyfin || true
    msg_info "Added jellyfin to render/video for hardware transcoding"
  fi

  systemctl enable --now jellyfin >/dev/null 2>&1 || true
  msg_ok "Jellyfin running on port 8096"
}
