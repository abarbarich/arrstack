#!/usr/bin/env bash
# install/install.sh — runs INSIDE the Debian 12 CT. Installs the selected
# apps as systemd services. Safe to re-run (idempotent-ish: re-installs apps).
#
# Configuration via environment (all optional):
#   ARRSTACK_APPS   space-separated app list (default: the core stack)
#   ARRSTACK_USER   service account name        (default: media)
#   ARRSTACK_GROUP  service group               (default: media)
#   ARRSTACK_DATA   media root                  (default: /data)
#   ARRSTACK_GPU    1 = add media servers to render/video groups
#   JELLYSEERR_SLUG / JELLYSEERR_REF  override the Seerr source
#
# Known apps: sonarr radarr lidarr prowlarr jackett bazarr jellyseerr
#             qbittorrent jellyfin plex

set -Eeuo pipefail
export DEBIAN_FRONTEND=noninteractive

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname -- "$SCRIPT_DIR")"

# shellcheck source=../lib/helpers.sh
. "${ROOT_DIR}/lib/helpers.sh"
. "${SCRIPT_DIR}/base.sh"
. "${SCRIPT_DIR}/servarr.sh"
for _m in "${SCRIPT_DIR}"/apps/*.sh; do . "$_m"; done

# ---- configuration ---------------------------------------------------------
export APP_USER="${ARRSTACK_USER:-media}"
export APP_GROUP="${ARRSTACK_GROUP:-media}"
export DATA_DIR="${ARRSTACK_DATA:-/data}"
export ARRSTACK_GPU="${ARRSTACK_GPU:-0}"
export CREDS_FILE="${CREDS_FILE:-/root/arrstack-credentials.txt}"
APPS="${ARRSTACK_APPS:-sonarr radarr lidarr prowlarr jackett bazarr jellyseerr qbittorrent}"

QBIT_PASSWORD=""   # populated by install_qbittorrent on a fresh install

trap 'msg_err "Install failed at line $LINENO. See output above."' ERR

# ---- app metadata for the final summary ------------------------------------
app_port() {
  case "$1" in
    sonarr) echo 8989;; radarr) echo 7878;; lidarr) echo 8686;;
    prowlarr) echo 9696;; jackett) echo 9117;; bazarr) echo 6767;;
    jellyseerr) echo 5055;; qbittorrent) echo 8080;;
    jellyfin) echo 8096;; plex) echo 32400;;
    *) echo "?";;
  esac
}

main() {
  need_root
  detect_arch
  : > "$CREDS_FILE"; chmod 600 "$CREDS_FILE"

  header "ArrStack installer"
  msg_info "Apps: ${APPS}"
  msg_info "User: ${APP_USER}:${APP_GROUP}   Data: ${DATA_DIR}   Arch: ${ARCH_DEB}"

  install_base

  local app installed=()
  for app in $APPS; do
    case "$app" in
      sonarr|radarr|lidarr|prowlarr) install_servarr "$app" ;;
      jackett)                       install_jackett ;;
      bazarr)                        install_bazarr ;;
      jellyseerr|seerr)              install_jellyseerr; app=jellyseerr ;;
      qbittorrent|qbit)              install_qbittorrent; app=qbittorrent ;;
      jellyfin)                      install_jellyfin ;;
      plex)                          install_plex ;;
      *) msg_warn "Unknown app '${app}' — skipping"; continue ;;
    esac
    installed+=("$app")
  done

  # ---- summary -------------------------------------------------------------
  local ip; ip="$(hostname -I 2>/dev/null | awk '{print $1}')"; ip="${ip:-<ct-ip>}"
  header "Done — ArrStack is up"
  printf '%-14s %s\n' "SERVICE" "URL"
  printf '%-14s %s\n' "-------" "---"
  for app in "${installed[@]}"; do
    printf '%-14s http://%s:%s\n' "$app" "$ip" "$(app_port "$app")"
  done

  if [ -n "$QBIT_PASSWORD" ]; then
    printf '\n%sqBittorrent login:%s admin / %s\n' "$C_BOLD" "$C_RESET" "$QBIT_PASSWORD"
  fi
  printf 'Credentials saved to %s\n' "$CREDS_FILE"
  printf 'Media layout: %s/media/{movies,tv,music}  downloads: %s/torrents\n' "$DATA_DIR" "$DATA_DIR"
}

main "$@"
