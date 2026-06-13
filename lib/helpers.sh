#!/usr/bin/env bash
# lib/helpers.sh — shared helpers for arrstack host + in-CT scripts.
# Safe to source more than once. Defines vars/functions only (no side effects).

# ---------------------------------------------------------------------------
# Colours (tty-aware; honour NO_COLOR)
# ---------------------------------------------------------------------------
if { [ -t 1 ] || [ -t 2 ]; } && [ "${NO_COLOR:-}" != "1" ]; then
  C_RESET=$'\033[0m'; C_RED=$'\033[31m'; C_GRN=$'\033[32m'
  C_YLW=$'\033[33m'; C_BLU=$'\033[34m'; C_CYN=$'\033[36m'; C_BOLD=$'\033[1m'
else
  C_RESET=""; C_RED=""; C_GRN=""; C_YLW=""; C_BLU=""; C_CYN=""; C_BOLD=""
fi

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
msg_info() { printf '%s[i]%s %s\n' "$C_BLU" "$C_RESET" "$*"; }
msg_ok()   { printf '%s[OK]%s %s\n' "$C_GRN" "$C_RESET" "$*"; }
msg_warn() { printf '%s[!]%s %s\n'  "$C_YLW" "$C_RESET" "$*" >&2; }
msg_err()  { printf '%s[x]%s %s\n'  "$C_RED" "$C_RESET" "$*" >&2; }
die()      { msg_err "$*"; exit 1; }

header() { printf '\n%s%s== %s ==%s\n' "$C_BOLD" "$C_CYN" "$*" "$C_RESET"; }

# ---------------------------------------------------------------------------
# Guards / small utilities
# ---------------------------------------------------------------------------
need_root() { [ "$(id -u)" -eq 0 ] || die "This script must be run as root."; }
have()      { command -v "$1" >/dev/null 2>&1; }

# Detect CPU architecture and export the various per-project naming schemes.
#   ARCH_DEB     amd64 / arm64 / armhf      (Debian / apt)
#   ARCH_SERVARR x64 / arm64 / arm          (Servarr download endpoints)
#   ARCH_QBT     x86_64 / aarch64 / armv7   (qbittorrent-nox-static assets)
#   ARCH_JACKETT LinuxAMDx64 / LinuxARM64 / LinuxARM32
detect_arch() {
  local m; m="$(uname -m)"
  case "$m" in
    x86_64|amd64)
      ARCH_DEB=amd64;  ARCH_SERVARR=x64;   ARCH_QBT=x86_64;  ARCH_JACKETT=LinuxAMDx64 ;;
    aarch64|arm64)
      ARCH_DEB=arm64;  ARCH_SERVARR=arm64; ARCH_QBT=aarch64; ARCH_JACKETT=LinuxARM64 ;;
    armv7l|armhf|arm)
      ARCH_DEB=armhf;  ARCH_SERVARR=arm;   ARCH_QBT=armv7;   ARCH_JACKETT=LinuxARM32 ;;
    *) die "Unsupported architecture: $m" ;;
  esac
  export ARCH_DEB ARCH_SERVARR ARCH_QBT ARCH_JACKETT
}

# fetch <url> <dest> — download with retries (curl preferred, wget fallback).
fetch() {
  local url="$1" dest="$2"
  if have curl; then
    curl -fSL --retry 3 --retry-delay 2 --connect-timeout 30 -o "$dest" "$url"
  elif have wget; then
    wget -q -O "$dest" "$url"
  else
    die "Neither curl nor wget is available to download: $url"
  fi
}

# rand_alnum [len] — random alphanumeric string. SIGPIPE/pipefail-safe and
# locale-safe (LC_ALL=C; raw urandom bytes trip "Illegal byte sequence" under
# UTF-8). Never fails the pipeline (would otherwise nuke the script via set -e).
rand_alnum() {
  local len="${1:-16}" raw=""
  if have openssl; then
    raw="$(openssl rand -base64 $(( (len + 2) * 2 )) 2>/dev/null | LC_ALL=C tr -dc 'A-Za-z0-9')"
  fi
  if [ "${#raw}" -lt "$len" ]; then
    raw="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c "$((len * 4))" || true)"
  fi
  printf '%s' "${raw:0:$len}"
}

# github_latest_tag <owner/repo> — print the latest non-prerelease release tag.
# Always returns 0 (empty output on failure) so it is safe under `set -e`.
github_latest_tag() {
  local repo="$1" json="" tag=""
  have curl || return 0
  json="$(curl -fsSL "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null || true)"
  tag="$(printf '%s\n' "$json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  tag="${tag%%$'\n'*}"
  [ -n "$tag" ] && printf '%s\n' "$tag"
  return 0
}

# ensure_sysuser <user> [group] [home] — create a no-login system user+group.
ensure_sysuser() {
  local user="$1" group="${2:-$1}" home="${3:-/var/lib/$1}"
  getent group "$group" >/dev/null 2>&1 || groupadd --system "$group"
  if ! getent passwd "$user" >/dev/null 2>&1; then
    useradd --system --home-dir "$home" --no-create-home \
            --shell /usr/sbin/nologin --gid "$group" "$user"
  fi
}

# write_file <path> — write stdin to <path> atomically (used for unit files/configs).
write_file() {
  local path="$1" dir; dir="$(dirname "$path")"
  mkdir -p "$dir"
  cat > "$path"
}
