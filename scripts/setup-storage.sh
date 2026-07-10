#!/usr/bin/env bash
# scripts/setup-storage.sh — run on the PROXMOX VE HOST.
#
# Prepares a data disk for ArrStack and bind-mounts it into the CT:
#   1. formats a chosen blank disk as ext4            (DESTRUCTIVE — guarded)
#   2. mounts it at ${MOUNT_BASE} (default /mnt/media) via /etc/fstab (by UUID)
#   3. creates ${MOUNT_BASE}/data owned by the CT's mapped media UID/GID
#   4. adds a bind mount:  pct set <CTID> -mpN ${MOUNT_BASE}/data,mp=<DATA_MP>
#
# The single ${MOUNT_BASE}/data tree (…/media + …/torrents live under it) keeps
# hardlinks working between qBittorrent and the *arr apps.
#
# Usage:
#   scripts/setup-storage.sh --ctid 111                 # interactive disk pick
#   scripts/setup-storage.sh --ctid 111 --disk /dev/sdb # non-interactive
#   scripts/setup-storage.sh --ctid 111 --existing /tank/media   # skip format,
#                                                                # bind an existing path
#
# Options:
#   --ctid <id>        target container (required)
#   --disk /dev/sdX    disk to format ext4 (whole device; will be ERASED)
#   --existing <path>  bind an existing host dir instead of formatting a disk
#   --mount-base <p>   where to mount the new disk (default /mnt/media)
#   --data-mp <p>      mountpoint inside the CT (default /data)
#   --puid <n>         in-CT media UID (default 1000)
#   --pgid <n>         in-CT media GID (default 1000)
#   --label <s>        ext4 label (default arrstack-data)
#   -y, --yes          don't prompt for the final confirmation (still refuses
#                      unsafe disks); required for non-interactive format
#   -h, --help

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "${SCRIPT_DIR}/../lib/helpers.sh" ]; then
  . "${SCRIPT_DIR}/../lib/helpers.sh"
else
  # Minimal fallbacks so the script is usable standalone.
  msg_info(){ printf '[i] %s\n' "$*"; }; msg_ok(){ printf '[OK] %s\n' "$*"; }
  msg_warn(){ printf '[!] %s\n' "$*" >&2; }; msg_err(){ printf '[x] %s\n' "$*" >&2; }
  die(){ msg_err "$*"; exit 1; }; header(){ printf '\n== %s ==\n' "$*"; }
  need_root(){ [ "$(id -u)" -eq 0 ] || die "Run as root."; }
  have(){ command -v "$1" >/dev/null 2>&1; }
fi

CTID=""; DISK=""; EXISTING=""; MOUNT_BASE="/mnt/media"; DATA_MP="/data"
PUID=1000; PGID=1000; LABEL="arrstack-data"; ASSUME_YES=0

while [ $# -gt 0 ]; do
  case "$1" in
    --ctid) CTID="$2"; shift ;;
    --disk) DISK="$2"; shift ;;
    --existing) EXISTING="$2"; shift ;;
    --mount-base) MOUNT_BASE="$2"; shift ;;
    --data-mp) DATA_MP="$2"; shift ;;
    --puid) PUID="$2"; shift ;;
    --pgid) PGID="$2"; shift ;;
    --label) LABEL="$2"; shift ;;
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help) sed -n '2,40p' "$0"; exit 0 ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
  shift
done

trap 'rc=$?; [ "$rc" -ne 0 ] && msg_err "setup-storage.sh aborted (exit ${rc}) at line ${LINENO}."' ERR

need_root
have pct  || die "pct not found — run this on a Proxmox VE host."
have lsblk || die "lsblk not found."

[ -n "$CTID" ] || die "--ctid is required."
pct config "$CTID" >/dev/null 2>&1 || die "CT ${CTID} does not exist."

# --- compute the host-side UID/GID the CT's PUID/PGID maps to ---------------
# Unprivileged CTs shift IDs by 100000 (container uid 1000 -> host 101000).
# Privileged CTs use IDs 1:1.
UID_OFFSET=100000
if pct config "$CTID" | grep -q '^unprivileged: 0'; then
  UID_OFFSET=0
  msg_warn "CT ${CTID} is privileged — using 1:1 UID mapping."
fi
HOST_UID=$(( UID_OFFSET + PUID ))
HOST_GID=$(( UID_OFFSET + PGID ))

# --- pick the next free mountpoint slot (mp0, mp1, …) ------------------------
next_mp_index() {
  local i=0
  while pct config "$CTID" | grep -q "^mp${i}:"; do i=$(( i + 1 )); done
  printf '%s' "$i"
}

# =====================================================================
# PATH A — bind an existing directory (no formatting)
# =====================================================================
if [ -n "$EXISTING" ]; then
  [ -d "$EXISTING" ] || die "--existing path '${EXISTING}' is not a directory."
  header "Binding existing directory ${EXISTING} -> CT ${CTID}:${DATA_MP}"
  install -d "${EXISTING}"
  chown "${HOST_UID}:${HOST_GID}" "$EXISTING"
  chmod 2775 "$EXISTING"
  local_idx="$(next_mp_index)"
  pct set "$CTID" -mp${local_idx} "${EXISTING},mp=${DATA_MP}"
  msg_ok "mp${local_idx}: ${EXISTING} -> ${DATA_MP} (owner ${HOST_UID}:${HOST_GID})"
  msg_info "Restart the CT (or it will pick the mount up on next start): pct reboot ${CTID}"
  exit 0
fi

# =====================================================================
# PATH B — format a blank disk (DESTRUCTIVE)
# =====================================================================

# What disk is the OS on? Never offer it. Resolve the root source to its parent.
root_src="$(findmnt -no SOURCE / 2>/dev/null || true)"
root_disk=""
if [ -n "$root_src" ]; then
  root_disk="$(lsblk -no PKNAME "$root_src" 2>/dev/null | head -n1)"
  [ -n "$root_disk" ] && root_disk="/dev/${root_disk}"
fi

# is_safe_disk <dev> — true if the whole device has NO mounted partitions,
# no LVM/ZFS members, and is not the OS disk.
is_safe_disk() {
  local dev="$1"
  [ "$dev" = "$root_disk" ] && return 1
  # Any child (or the disk itself) mounted? Part of LVM/raid/crypt? -> unsafe.
  local mnts fstypes
  mnts="$(lsblk -rno MOUNTPOINT "$dev" 2>/dev/null | grep -c . || true)"
  [ "${mnts:-0}" -gt 0 ] && return 1
  fstypes="$(lsblk -rno FSTYPE "$dev" 2>/dev/null | grep -iE 'LVM2_member|zfs_member|linux_raid|crypto_LUKS' || true)"
  [ -n "$fstypes" ] && return 1
  return 0
}

list_candidate_disks() {
  local name type
  while read -r name type; do
    [ "$type" = "disk" ] || continue
    is_safe_disk "$name" && printf '%s\n' "$name"
  done < <(lsblk -dpno NAME,TYPE)
}

if [ -z "$DISK" ]; then
  header "Available blank disks"
  mapfile -t CANDIDATES < <(list_candidate_disks)
  if [ "${#CANDIDATES[@]}" -eq 0 ]; then
    die "No safe, unmounted, empty disks found. Attach a disk, or use --existing <path>."
  fi
  echo "  (the OS disk ${root_disk:-?} and any mounted/LVM/ZFS disks are hidden)"
  echo
  printf '  %-12s %-8s %s\n' "DEVICE" "SIZE" "MODEL"
  for d in "${CANDIDATES[@]}"; do
    sz="$(lsblk -dno SIZE "$d")"; md="$(lsblk -dno MODEL "$d" | sed 's/  *$//')"
    printf '  %-12s %-8s %s\n' "$d" "$sz" "${md:-—}"
  done
  echo
  [ "$ASSUME_YES" = "1" ] && die "Refusing to auto-pick a disk to format. Pass --disk explicitly with -y."
  read -rp "Disk to format as ext4 (e.g. ${CANDIDATES[0]}), or blank to cancel: " DISK
  [ -n "$DISK" ] || die "Cancelled."
fi

# Re-validate whatever disk we ended up with (guards the --disk path too).
[ -b "$DISK" ] || die "'${DISK}' is not a block device."
is_safe_disk "$DISK" || die "Refusing to format ${DISK}: it is the OS disk, mounted, or an LVM/ZFS/RAID member."

SIZE="$(lsblk -dno SIZE "$DISK")"; MODEL="$(lsblk -dno MODEL "$DISK" | sed 's/  *$//')"
header "About to ERASE and format ${DISK}"
echo "  device : ${DISK}   size: ${SIZE}   model: ${MODEL:-—}"
echo "  ext4 label : ${LABEL}"
echo "  mount at    : ${MOUNT_BASE}   (data tree: ${MOUNT_BASE}/data)"
echo "  bind into   : CT ${CTID} at ${DATA_MP}, owner ${HOST_UID}:${HOST_GID}"
echo
msg_warn "ALL DATA ON ${DISK} WILL BE PERMANENTLY DESTROYED."
if [ "$ASSUME_YES" != "1" ]; then
  read -rp "Type the device path (${DISK}) to confirm: " CONFIRM
  [ "$CONFIRM" = "$DISK" ] || die "Confirmation did not match — aborting."
fi

msg_info "Creating ext4 filesystem on ${DISK}"
wipefs -a "$DISK" >/dev/null
mkfs.ext4 -F -L "$LABEL" "$DISK" >/dev/null
msg_ok "ext4 filesystem created"

UUID="$(blkid -s UUID -o value "$DISK")"
[ -n "$UUID" ] || die "Could not read UUID of ${DISK} after mkfs."

install -d "$MOUNT_BASE"
if ! grep -q "UUID=${UUID}" /etc/fstab; then
  printf 'UUID=%s  %s  ext4  defaults,noatime  0 2\n' "$UUID" "$MOUNT_BASE" >> /etc/fstab
  msg_ok "Added ${MOUNT_BASE} to /etc/fstab (UUID=${UUID})"
fi
mount "$MOUNT_BASE" 2>/dev/null || mount -a
mountpoint -q "$MOUNT_BASE" || die "Failed to mount ${MOUNT_BASE}."
msg_ok "Mounted ${DISK} at ${MOUNT_BASE}"

# Create + own the data subdir (keeps lost+found out of the container).
install -d "${MOUNT_BASE}/data"
chown "${HOST_UID}:${HOST_GID}" "${MOUNT_BASE}/data"
chmod 2775 "${MOUNT_BASE}/data"
msg_ok "Prepared ${MOUNT_BASE}/data (owner ${HOST_UID}:${HOST_GID}, mode 2775)"

MP_IDX="$(next_mp_index)"
pct set "$CTID" -mp${MP_IDX} "${MOUNT_BASE}/data,mp=${DATA_MP}"
msg_ok "Bind mount added: mp${MP_IDX} = ${MOUNT_BASE}/data -> ${DATA_MP}"

header "Storage ready"
echo "  Host : ${DISK} (${SIZE}) ext4 @ ${MOUNT_BASE}, data tree at ${MOUNT_BASE}/data"
echo "  CT   : ${CTID}:${DATA_MP}  (set DATA_ROOT=${DATA_MP} in the stack .env)"
msg_info "If the CT is running, reboot it to activate the mount:  pct reboot ${CTID}"
