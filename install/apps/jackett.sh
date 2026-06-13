#!/usr/bin/env bash
# install/apps/jackett.sh — Jackett indexer proxy (self-contained .NET).
# Provides: install_jackett()

install_jackett() {
  header "Jackett"

  local url tmp
  url="https://github.com/Jackett/Jackett/releases/latest/download/Jackett.Binaries.${ARCH_JACKETT}.tar.gz"
  tmp="$(mktemp -d)"

  msg_info "Downloading Jackett (${ARCH_JACKETT})"
  fetch "$url" "${tmp}/jackett.tar.gz"
  tar -C "$tmp" -xzf "${tmp}/jackett.tar.gz"

  systemctl stop jackett 2>/dev/null || true
  rm -rf /opt/Jackett
  mv "${tmp}/Jackett" /opt/Jackett
  rm -rf "$tmp"

  install -d -o "$APP_USER" -g "$APP_GROUP" /var/lib/jackett
  chown -R "$APP_USER":"$APP_GROUP" /opt/Jackett

  # --NoRestart hands lifecycle control to systemd (Jackett won't self-restart).
  # --DataFolder keeps config out of the app dir so updates don't clobber it.
  write_file /etc/systemd/system/jackett.service <<EOF
[Unit]
Description=Jackett
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_GROUP}
UMask=0002
WorkingDirectory=/opt/Jackett
ExecStart=/opt/Jackett/jackett --NoRestart --DataFolder=/var/lib/jackett
TimeoutStopSec=20
KillMode=process
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now jackett >/dev/null 2>&1
  msg_ok "Jackett running on port 9117"
}
