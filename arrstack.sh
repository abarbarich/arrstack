#!/usr/bin/env bash
# arrstack.sh — run on a Proxmox VE host. Creates ONE Debian 12 LXC and installs
# the whole *arr media stack into it (no per-app containers, no Docker).
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/abarbarich/arrstack/main/arrstack.sh)"
#
# Everything is configurable by environment variable; with a TTY you also get an
# interactive whiptail menu. See README.md for the full list.

set -Eeuo pipefail

# --------------------------------------------------------------------------- #
# Where to pull the in-CT installer from (override for forks / testing).
# --------------------------------------------------------------------------- #
REPO="${ARRSTACK_REPO:-abarbarich/arrstack}"
BRANCH="${ARRSTACK_BRANCH:-main}"
GIT_URL="https://github.com/${REPO}"
RAW_BASE="https://raw.githubusercontent.com/${REPO}/${BRANCH}"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo /tmp)"

# Source helpers from disk (local clone) or from the repo (curl|bash).
if [ -f "${SCRIPT_DIR}/lib/helpers.sh" ]; then
  . "${SCRIPT_DIR}/lib/helpers.sh"
else
  # shellcheck disable=SC1090
  source <(curl -fsSL "${RAW_BASE}/lib/helpers.sh") \
    || { echo "Failed to load helpers from ${RAW_BASE}/lib/helpers.sh" >&2; exit 1; }
fi

# Never fail silently — report where we died.
trap 'rc=$?; [ "$rc" -ne 0 ] && msg_err "arrstack.sh aborted (exit ${rc}) at line ${LINENO}."' ERR

# --------------------------------------------------------------------------- #
# Defaults (every one overridable via environment)
# --------------------------------------------------------------------------- #
CTID="${CTID:-}"                                   # auto-assigned if empty
CT_HOSTNAME="${CT_HOSTNAME:-arrstack}"
CT_DISK="${CT_DISK:-16}"                           # GB
CT_CORES="${CT_CORES:-4}"
CT_RAM="${CT_RAM:-4096}"                           # MB (Jellyseerr build wants >=3G)
CT_SWAP="${CT_SWAP:-2048}"                         # MB
CT_BRIDGE="${CT_BRIDGE:-vmbr0}"
CT_STORAGE="${CT_STORAGE:-local-lvm}"              # rootfs storage
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-local}"      # where templates live
CT_NET="${CT_NET:-dhcp}"                           # "dhcp" or CIDR e.g. 192.168.1.50/24
CT_GW="${CT_GW:-}"                                 # gateway for static IP
CT_UNPRIVILEGED="${CT_UNPRIVILEGED:-1}"
CT_FEATURES="${CT_FEATURES:-nesting=1,keyctl=1}"
CT_PASSWORD="${CT_PASSWORD:-}"                      # random if empty
ARRSTACK_GPU="${ARRSTACK_GPU:-0}"

# In-CT install options (passed through to install/install.sh)
APPS="${APPS:-sonarr radarr lidarr prowlarr jackett bazarr jellyseerr qbittorrent}"
ARRSTACK_USER="${ARRSTACK_USER:-media}"
ARRSTACK_GROUP="${ARRSTACK_GROUP:-media}"
ARRSTACK_DATA="${ARRSTACK_DATA:-/data}"

ASSUME_YES="${ASSUME_YES:-0}"

usage() {
  cat <<EOF
ArrStack — single-container *arr installer for Proxmox VE

Usage: arrstack.sh [options]
  -y, --yes        non-interactive; use defaults/env (no whiptail)
      --gpu        pass the host iGPU render node into the CT (for Jellyfin/Plex)
      --apps "..." space-separated app list (overrides APPS env)
  -h, --help       show this help

Key env vars: CTID CT_HOSTNAME CT_DISK CT_CORES CT_RAM CT_SWAP CT_BRIDGE
              CT_STORAGE TEMPLATE_STORAGE CT_NET CT_GW CT_PASSWORD APPS
Apps: sonarr radarr lidarr prowlarr jackett bazarr jellyseerr qbittorrent jellyfin plex
EOF
}

# --------------------------------------------------------------------------- #
# Arg parsing
# --------------------------------------------------------------------------- #
while [ $# -gt 0 ]; do
  case "$1" in
    -y|--yes)  ASSUME_YES=1 ;;
    --gpu)     ARRSTACK_GPU=1 ;;
    --apps)    APPS="$2"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
  shift
done

# --------------------------------------------------------------------------- #
# Preflight
# --------------------------------------------------------------------------- #
need_root
have pct && have pveam && have pvesh || die "This must run on a Proxmox VE host (pct/pveam not found)."

# --------------------------------------------------------------------------- #
# Interactive configuration (whiptail) — only with a real TTY
# --------------------------------------------------------------------------- #
interactive_config() {
  [ "$ASSUME_YES" = "1" ] && return 0
  [ -t 0 ] || return 0
  have whiptail || return 0

  local sel
  sel="$(whiptail --title "ArrStack — apps" --checklist \
    "Select the apps to install (Space toggles, Enter confirms):" 20 74 11 \
    sonarr      "Sonarr — TV               (8989)"  ON \
    radarr      "Radarr — Movies           (7878)"  ON \
    lidarr      "Lidarr — Music            (8686)"  ON \
    prowlarr    "Prowlarr — indexer mgr    (9696)"  ON \
    jackett     "Jackett — indexer proxy   (9117)"  ON \
    bazarr      "Bazarr — subtitles        (6767)"  ON \
    jellyseerr  "Jellyseerr/Seerr requests (5055)"  ON \
    qbittorrent "qBittorrent — torrents    (8080)"  ON \
    jellyfin    "Jellyfin — media server   (8096)"  OFF \
    plex        "Plex — media server       (32400)" OFF \
    3>&1 1>&2 2>&3)" || die "Cancelled."
  APPS="$(printf '%s' "$sel" | tr -d '"')"
  [ -n "$APPS" ] || die "No apps selected."

  if whiptail --title "ArrStack — settings" --yesno \
      "Customise container resources / network?\n\nNo  = use defaults:\n  hostname ${CT_HOSTNAME}, ${CT_CORES} cores, ${CT_RAM}MB RAM, ${CT_DISK}GB disk\n  bridge ${CT_BRIDGE}, storage ${CT_STORAGE}, network ${CT_NET}" \
      16 70 --defaultno; then
    CT_HOSTNAME="$(whiptail --inputbox "Hostname"        10 60 "$CT_HOSTNAME" 3>&1 1>&2 2>&3)" || exit 1
    CT_CORES="$(whiptail --inputbox "CPU cores"          10 60 "$CT_CORES"   3>&1 1>&2 2>&3)" || exit 1
    CT_RAM="$(whiptail --inputbox "RAM (MB)"             10 60 "$CT_RAM"     3>&1 1>&2 2>&3)" || exit 1
    CT_DISK="$(whiptail --inputbox "Root disk (GB)"      10 60 "$CT_DISK"    3>&1 1>&2 2>&3)" || exit 1
    CT_BRIDGE="$(whiptail --inputbox "Network bridge"    10 60 "$CT_BRIDGE"  3>&1 1>&2 2>&3)" || exit 1
    CT_STORAGE="$(whiptail --inputbox "rootfs storage"   10 60 "$CT_STORAGE" 3>&1 1>&2 2>&3)" || exit 1
    if whiptail --title "Network" --yesno "Use DHCP?\n\nNo = static IP" 10 60; then
      CT_NET="dhcp"
    else
      CT_NET="$(whiptail --inputbox "Static IP in CIDR (e.g. 192.168.1.50/24)" 10 64 "192.168.1.50/24" 3>&1 1>&2 2>&3)" || exit 1
      CT_GW="$(whiptail --inputbox "Gateway (e.g. 192.168.1.1)" 10 64 "${CT_GW:-192.168.1.1}" 3>&1 1>&2 2>&3)" || exit 1
    fi
  fi

  case " $APPS " in *" jellyfin "*|*" plex "*)
    if [ -e /dev/dri/renderD128 ] && whiptail --title "GPU" --yesno \
        "A GPU render node (/dev/dri/renderD128) was found on this host.\nPass it into the CT for hardware transcoding?" 11 70; then
      ARRSTACK_GPU=1
    fi ;;
  esac
}
interactive_config

# --------------------------------------------------------------------------- #
# Resolve CTID, password, template
# --------------------------------------------------------------------------- #
[ -n "$CTID" ] || CTID="$(pvesh get /cluster/nextid)"
[ -n "$CT_PASSWORD" ] || CT_PASSWORD="$(rand_alnum 16)"

pct status "$CTID" >/dev/null 2>&1 && die "CTID ${CTID} already exists. Set CTID= to choose another."

header "ArrStack — creating CT ${CTID} (${CT_HOSTNAME})"
msg_info "Apps: ${APPS}"

msg_info "Refreshing template catalog"
pveam update >/dev/null 2>&1 || true
TEMPLATE="$(pveam available --section system 2>/dev/null | awk '/debian-12-standard/{print $2}' | sort -V | tail -n1)"
[ -n "$TEMPLATE" ] || die "No debian-12-standard template available via pveam."

if ! pveam list "$TEMPLATE_STORAGE" 2>/dev/null | grep -q "$TEMPLATE"; then
  msg_info "Downloading ${TEMPLATE} to ${TEMPLATE_STORAGE}"
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE" >/dev/null
fi
TEMPLATE_REF="${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE}"
msg_ok "Template ready: ${TEMPLATE}"

# Network config string
if [ "$CT_NET" = "dhcp" ]; then
  NETCONF="name=eth0,bridge=${CT_BRIDGE},ip=dhcp"
else
  NETCONF="name=eth0,bridge=${CT_BRIDGE},ip=${CT_NET}"
  [ -n "$CT_GW" ] && NETCONF="${NETCONF},gw=${CT_GW}"
fi

# --------------------------------------------------------------------------- #
# Create + (optional) GPU passthrough + start
# --------------------------------------------------------------------------- #
msg_info "Creating container"
pct create "$CTID" "$TEMPLATE_REF" \
  --hostname "$CT_HOSTNAME" \
  --cores "$CT_CORES" --memory "$CT_RAM" --swap "$CT_SWAP" \
  --rootfs "${CT_STORAGE}:${CT_DISK}" \
  --net0 "$NETCONF" \
  --unprivileged "$CT_UNPRIVILEGED" \
  --features "$CT_FEATURES" \
  --ostype debian \
  --password "$CT_PASSWORD" \
  --onboot 1 \
  --tags "arrstack" \
  --description "ArrStack media stack — managed by github.com/${REPO}" >/dev/null
msg_ok "Container ${CTID} created"

if [ "$ARRSTACK_GPU" = "1" ]; then
  if [ -e /dev/dri/renderD128 ]; then
    rgid="$(getent group render | cut -d: -f3)"; rgid="${rgid:-104}"
    vgid="$(getent group video  | cut -d: -f3)"; vgid="${vgid:-44}"
    {
      echo "dev0: /dev/dri/renderD128,gid=${rgid}"
      [ -e /dev/dri/card0 ] && echo "dev1: /dev/dri/card0,gid=${vgid}"
    } >> "/etc/pve/lxc/${CTID}.conf"
    msg_ok "Passed GPU render node into CT ${CTID}"
  else
    msg_warn "ARRSTACK_GPU=1 but /dev/dri/renderD128 not found on host — skipping passthrough"
  fi
fi

msg_info "Starting container"
pct start "$CTID"

msg_info "Waiting for network in the container"
NET_OK=0
for _ in $(seq 1 45); do
  if pct exec "$CTID" -- getent hosts deb.debian.org >/dev/null 2>&1; then NET_OK=1; break; fi
  sleep 2
done
[ "$NET_OK" = "1" ] || die "Container ${CTID} has no working network/DNS yet."
msg_ok "Container is online"

# --------------------------------------------------------------------------- #
# Deliver the installer into the CT
# --------------------------------------------------------------------------- #
if [ -f "${SCRIPT_DIR}/install/install.sh" ]; then
  msg_info "Copying installer into CT (local mode)"
  TGZ="/tmp/arrstack-${CTID}.tgz"
  tar -C "$SCRIPT_DIR" -czf "$TGZ" lib install
  pct exec "$CTID" -- mkdir -p /opt/arrstack
  pct push "$CTID" "$TGZ" /opt/arrstack/arrstack.tgz
  pct exec "$CTID" -- tar -C /opt/arrstack -xzf /opt/arrstack/arrstack.tgz
  rm -f "$TGZ"
else
  msg_info "Cloning ${GIT_URL} into CT (remote mode)"
  pct exec "$CTID" -- bash -c \
    "apt-get update -qq && apt-get install -y -qq git >/dev/null && rm -rf /opt/arrstack && git clone --depth=1 -b '${BRANCH}' '${GIT_URL}.git' /opt/arrstack"
fi

# --------------------------------------------------------------------------- #
# Run the in-CT installer
# --------------------------------------------------------------------------- #
header "Installing apps inside CT ${CTID}"
pct exec "$CTID" -- env \
  ARRSTACK_APPS="$APPS" \
  ARRSTACK_USER="$ARRSTACK_USER" \
  ARRSTACK_GROUP="$ARRSTACK_GROUP" \
  ARRSTACK_DATA="$ARRSTACK_DATA" \
  ARRSTACK_GPU="$ARRSTACK_GPU" \
  JELLYSEERR_SLUG="${JELLYSEERR_SLUG:-}" \
  JELLYSEERR_REF="${JELLYSEERR_REF:-}" \
  bash /opt/arrstack/install/install.sh

# --------------------------------------------------------------------------- #
# Final host-side summary
# --------------------------------------------------------------------------- #
IP="$(pct exec "$CTID" -- hostname -I 2>/dev/null | awk '{print $1}')"
header "ArrStack ready"
msg_ok "CT ${CTID} (${CT_HOSTNAME}) at ${IP:-<dhcp>}"
printf '  root password : %s\n' "$CT_PASSWORD"
printf '  credentials   : %s  (inside the CT: pct exec %s -- cat /root/arrstack-credentials.txt)\n' "/root/arrstack-credentials.txt" "$CTID"
printf '  shell         : pct enter %s\n' "$CTID"
echo
msg_info "Tip: bind-mount your media into the CT, e.g.:"
printf '  pct set %s -mp0 /tank/media,mp=%s/media\n' "$CTID" "$ARRSTACK_DATA"
