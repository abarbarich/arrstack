#!/usr/bin/env bash
# install/base.sh — base system prep shared by every app.
# Provides: install_base()
#
# Expects (exported by install.sh): APP_USER APP_GROUP DATA_DIR

install_base() {
  header "Base system"

  msg_info "Installing common packages"
  apt-get update -qq
  apt-get install -y -qq \
    ca-certificates curl wget tar unzip gnupg \
    sqlite3 procps jq xz-utils >/dev/null
  msg_ok "Common packages installed"

  # Shared, no-login service account that owns /opt/* apps and the media tree.
  ensure_sysuser "$APP_USER" "$APP_GROUP" "/var/lib/$APP_USER"
  install -d -o "$APP_USER" -g "$APP_GROUP" "/var/lib/$APP_USER"
  msg_ok "Service account ${APP_USER}:${APP_GROUP} ready"

  # TRaSH-style single-root layout so hardlinks + atomic moves work between the
  # download client and the *arr apps (everything under one filesystem).
  msg_info "Creating media layout at ${DATA_DIR}"
  local d
  for d in \
    "${DATA_DIR}/media/movies" "${DATA_DIR}/media/tv" "${DATA_DIR}/media/music" \
    "${DATA_DIR}/torrents/movies" "${DATA_DIR}/torrents/tv" \
    "${DATA_DIR}/torrents/music" "${DATA_DIR}/torrents/incomplete"; do
    install -d "$d"
  done
  chown -R "$APP_USER":"$APP_GROUP" "$DATA_DIR"
  # setgid on dirs so new files inherit the media group (shared access).
  find "$DATA_DIR" -type d -exec chmod 2775 {} +
  msg_ok "Media layout ready"
}
