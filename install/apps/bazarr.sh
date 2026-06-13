#!/usr/bin/env bash
# install/apps/bazarr.sh — Bazarr subtitle manager (Python).
# Provides: install_bazarr()
#
# Debian 12 / PEP 668: system pip is "externally-managed", so deps MUST go in a
# venv. Bazarr is launched with --no-update so its self-updater can't wipe the
# venv (let the package/script own updates).

install_bazarr() {
  header "Bazarr"

  msg_info "Installing Python build dependencies"
  apt-get install -y -qq \
    python3 python3-venv python3-dev python3-pip \
    ffmpeg unrar-free \
    libxml2-dev libxslt1-dev zlib1g-dev libffi-dev libssl-dev >/dev/null

  systemctl stop bazarr 2>/dev/null || true
  install -d /opt/bazarr
  local tmp; tmp="$(mktemp -d)"
  msg_info "Downloading Bazarr"
  fetch "https://github.com/morpheus65535/bazarr/releases/latest/download/bazarr.zip" "${tmp}/bazarr.zip"
  unzip -oq "${tmp}/bazarr.zip" -d /opt/bazarr
  rm -rf "$tmp"

  msg_info "Creating Python venv and installing requirements (this can take a few minutes)"
  python3 -m venv /opt/bazarr/venv
  /opt/bazarr/venv/bin/python3 -m pip install --quiet --upgrade pip wheel
  /opt/bazarr/venv/bin/python3 -m pip install --quiet -r /opt/bazarr/requirements.txt

  install -d -o "$APP_USER" -g "$APP_GROUP" /var/lib/bazarr
  chown -R "$APP_USER":"$APP_GROUP" /opt/bazarr

  write_file /etc/systemd/system/bazarr.service <<EOF
[Unit]
Description=Bazarr
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_GROUP}
UMask=0002
WorkingDirectory=/opt/bazarr
ExecStart=/opt/bazarr/venv/bin/python3 /opt/bazarr/bazarr.py --no-update --config /var/lib/bazarr
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now bazarr >/dev/null 2>&1
  msg_ok "Bazarr running on port 6767"
}
