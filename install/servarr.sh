#!/usr/bin/env bash
# install/servarr.sh — generic installer for the four self-contained .NET
# Servarr apps (Sonarr / Radarr / Lidarr / Prowlarr).
# Provides: install_servarr <app>
#
# Note: Sonarr is the odd one out — it serves downloads from services.sonarr.tv
# with version=4, while the others use <app>.servarr.com update endpoints.

install_servarr() {
  local app="$1" Name port branch url extra_pkgs

  case "$app" in
    sonarr)
      Name=Sonarr;   port=8989; branch=main
      url="https://services.sonarr.tv/v1/download/${branch}/latest?version=4&os=linux&arch=${ARCH_SERVARR}"
      extra_pkgs="mediainfo" ;;
    radarr)
      Name=Radarr;   port=7878; branch=master
      url="https://radarr.servarr.com/v1/update/${branch}/updatefile?os=linux&runtime=netcore&arch=${ARCH_SERVARR}"
      extra_pkgs="mediainfo" ;;
    lidarr)
      Name=Lidarr;   port=8686; branch=master
      url="https://lidarr.servarr.com/v1/update/${branch}/updatefile?os=linux&runtime=netcore&arch=${ARCH_SERVARR}"
      extra_pkgs="mediainfo libchromaprint-tools" ;;
    prowlarr)
      Name=Prowlarr; port=9696; branch=master
      url="https://prowlarr.servarr.com/v1/update/${branch}/updatefile?os=linux&runtime=netcore&arch=${ARCH_SERVARR}"
      extra_pkgs="" ;;
    *) die "install_servarr: unknown app '$app'" ;;
  esac

  header "${Name}"

  # shellcheck disable=SC2086
  apt-get install -y -qq sqlite3 libsqlite3-0 ${extra_pkgs} >/dev/null

  local tmp; tmp="$(mktemp -d)"
  msg_info "Downloading ${Name} (${ARCH_SERVARR})"
  fetch "$url" "${tmp}/${app}.tar.gz"
  tar -C "$tmp" -xzf "${tmp}/${app}.tar.gz"

  systemctl stop "$app" 2>/dev/null || true
  rm -rf "/opt/${Name}"
  mv "${tmp}/${Name}" "/opt/${Name}"
  rm -rf "$tmp"

  # Tell the app it was installed by a script and to use its built-in updater
  # (mirrors the official Servarr install script behaviour).
  cat > "/opt/${Name}/package_info" <<EOF
## DO NOT EDIT
UpdateMethod=BuiltIn
Branch=${branch}
PackageVersion=arrstack
PackageAuthor=arrstack
EOF

  install -d -o "$APP_USER" -g "$APP_GROUP" "/var/lib/${app}"
  chown -R "$APP_USER":"$APP_GROUP" "/opt/${Name}" "/var/lib/${app}"

  write_file "/etc/systemd/system/${app}.service" <<EOF
[Unit]
Description=${Name}
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_GROUP}
UMask=0002
ExecStart=/opt/${Name}/${Name} -nobrowser -data=/var/lib/${app}/
TimeoutStopSec=20
KillMode=process
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now "$app" >/dev/null 2>&1
  msg_ok "${Name} running on port ${port}"
}
