#!/usr/bin/env bash
# install/apps/qbittorrent.sh — headless qBittorrent-nox (static binary).
# Provides: install_qbittorrent()
#
# Modern qBittorrent (5.x) stores the WebUI password as PBKDF2-HMAC-SHA512 and
# only prints a random temp password to the journal on first run. To stay fully
# non-interactive we pre-seed qBittorrent.conf with a hash we compute with
# python3's hashlib (matches qBittorrent's format exactly, no OpenSSL quirks).
#
# Credentials are written to ${CREDS_FILE:-/root/arrstack-credentials.txt}.

install_qbittorrent() {
  header "qBittorrent-nox"

  local url=https://github.com/userdocs/qbittorrent-nox-static/releases/latest/download/${ARCH_QBT}-qbittorrent-nox
  msg_info "Downloading qbittorrent-nox (${ARCH_QBT})"
  fetch "$url" /usr/local/bin/qbittorrent-nox
  chmod 0755 /usr/local/bin/qbittorrent-nox

  local profile=/opt/qbittorrent
  local conf_dir="${profile}/qBittorrent/config"
  install -d "$conf_dir"

  # Generate a random password and the qBittorrent PBKDF2 representation.
  local pass pbkdf2
  pass="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16)"
  pbkdf2="$(python3 - "$pass" <<'PY'
import base64, hashlib, os, sys
pw = sys.argv[1].encode()
salt = os.urandom(16)
dk = hashlib.pbkdf2_hmac("sha512", pw, salt, 100000, dklen=64)
print("@ByteArray(%s:%s)" % (base64.b64encode(salt).decode(), base64.b64encode(dk).decode()))
PY
)"

  # Only seed config on a fresh install so we don't clobber user changes.
  if [ ! -f "${conf_dir}/qBittorrent.conf" ]; then
    write_file "${conf_dir}/qBittorrent.conf" <<EOF
[BitTorrent]
Session\\DefaultSavePath=${DATA_DIR}/torrents
Session\\TempPath=${DATA_DIR}/torrents/incomplete
Session\\TempPathEnabled=true

[Preferences]
WebUI\\Username=admin
WebUI\\Password_PBKDF2="${pbkdf2}"
WebUI\\Port=8080
EOF
    {
      echo "qBittorrent WebUI : http://<ct-ip>:8080"
      echo "  username : admin"
      echo "  password : ${pass}"
    } >> "${CREDS_FILE:-/root/arrstack-credentials.txt}"
    QBIT_PASSWORD="$pass"   # surfaced in the install summary
  else
    msg_warn "Existing qBittorrent.conf found — leaving credentials untouched"
  fi

  chown -R "$APP_USER":"$APP_GROUP" "$profile"

  write_file /etc/systemd/system/qbittorrent.service <<EOF
[Unit]
Description=qBittorrent-nox
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=exec
User=${APP_USER}
Group=${APP_GROUP}
UMask=0002
ExecStart=/usr/local/bin/qbittorrent-nox --webui-port=8080 --profile=${profile}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now qbittorrent >/dev/null 2>&1
  msg_ok "qBittorrent running on port 8080 (user: admin)"
}
