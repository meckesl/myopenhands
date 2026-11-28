#!/usr/bin/env bash
# Removes the OpenHands service. With --purge, also deletes its settings,
# conversations, API key and images. The projects directory and Docker are kept.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=lib.sh
. ./lib.sh

PURGE=0
case "${1:-}" in
  --purge) PURGE=1 ;;
  "") ;;
  *) die "Usage: sudo ./uninstall.sh [--purge]" ;;
esac
require_root

IMAGE=""
if [ -f "$CONF_FILE" ]; then
  # shellcheck source=/dev/null
  . "$CONF_FILE"
  IMAGE=${OPENHANDS_IMAGE:-}
fi

log "Removing the openhands service"
systemctl disable --now openhands 2>/dev/null || true
rm -f /etc/systemd/system/openhands.service
docker rm -f openhands >/dev/null 2>&1 || true

if [ -f /etc/systemd/system/caddy.service.d/openhands.conf ]; then
  log "Stopping Caddy and removing its OpenHands configuration"
  systemctl disable --now caddy 2>/dev/null || true
  rm -f /etc/systemd/system/caddy.service.d/openhands.conf
fi
systemctl daemon-reload

if [ "$PURGE" -eq 1 ]; then
  log "Deleting state volume, configuration and image"
  docker volume rm openhands-state >/dev/null 2>&1 || true
  [ -n "$IMAGE" ] && { docker rmi "$IMAGE" >/dev/null 2>&1 || true; }
  rm -rf "$CONF_DIR"
fi
log "Done.${OPENHANDS_PROJECTS_DIR:+ Projects were kept in ${OPENHANDS_PROJECTS_DIR}.}"
