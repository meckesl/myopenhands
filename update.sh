#!/usr/bin/env bash
# Switches OpenHands to another image version (default: latest release) and restarts it.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=lib.sh
. ./lib.sh

require_root
[ -f "$CONF_FILE" ] || die "OpenHands is not installed (${CONF_FILE} missing); run install.sh first."
# shellcheck source=/dev/null
. "$CONF_FILE"

VERSION=${1:-}
if [ -z "$VERSION" ]; then
  VERSION=$(latest_version || true)
  if [ -z "$VERSION" ]; then
    warn "Could not look up the latest OpenHands release; falling back to ${DEFAULT_VERSION}."
    VERSION=$DEFAULT_VERSION
  fi
fi
NEW_IMAGE="${IMAGE_REPO}:${VERSION}"

if [ "$NEW_IMAGE" = "$OPENHANDS_IMAGE" ]; then
  log "Already on ${NEW_IMAGE}"
  exit 0
fi

log "Pulling ${NEW_IMAGE}"
docker pull -q "$NEW_IMAGE"
set_conf OPENHANDS_IMAGE "$NEW_IMAGE"
log "Restarting OpenHands"
systemctl restart openhands
wait_until_ready "$OPENHANDS_PORT" || die "OpenHands did not become ready; check: journalctl -u openhands"
docker rmi "$OPENHANDS_IMAGE" >/dev/null 2>&1 || true
log "Updated ${OPENHANDS_IMAGE} -> ${NEW_IMAGE}"
