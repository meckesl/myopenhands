# Shared helpers, sourced by the scripts in this directory.
# shellcheck shell=bash disable=SC2034

CONF_DIR=/etc/openhands
CONF_FILE=$CONF_DIR/openhands.conf
SECRETS_FILE=$CONF_DIR/container.env
IMAGE_REPO=ghcr.io/openhands/agent-canvas
# Used when the latest-release lookup fails (offline VPS, GitHub hiccup).
DEFAULT_VERSION=1.54.0

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

require_root() {
  [ "$(id -u)" -eq 0 ] || die "Run this script as root (e.g. with sudo)."
}

# Reads the tag from the github.com redirect, which the REST API rate limit does not apply to.
latest_version() {
  curl -fsSI https://github.com/OpenHands/OpenHands/releases/latest \
    | sed -n 's|^[Ll]ocation: .*/releases/tag/v\{0,1\}\([^[:space:]]*\).*|\1|p' | head -n1
}

# Rewrites KEY=value in $CONF_FILE, appending it when missing.
set_conf() {
  local key=$1 value=$2
  if grep -q "^${key}=" "$CONF_FILE" 2>/dev/null; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$CONF_FILE"
  else
    printf '%s=%s\n' "$key" "$value" >> "$CONF_FILE"
  fi
}

wait_until_ready() {
  local port=$1
  for _ in $(seq 1 60); do
    if curl -fs -o /dev/null "http://127.0.0.1:${port}/alive"; then
      return 0
    fi
    sleep 5
  done
  return 1
}

# Seeds files/state-seed/* into the openhands-state volume on a fresh install.
# Idempotent: does nothing once the volume already has data, so re-running
# install.sh never overwrites a user's settings, profiles or conversations.
# The container runs its agent server as uid 10001, which is hard-coded here
# and must match the value in install.sh.
seed_state_volume() {
  local seed_dir=$1 image=$2
  docker volume inspect openhands-state >/dev/null 2>&1 || \
    docker volume create openhands-state >/dev/null
  # Agent Canvas 1.46+ images run their entrypoint as uid 10001, and an empty
  # docker volume mounts as root:root 0755 inside the container — so user
  # 10001 can list /state but cannot write to it. Run as root for both the
  # probe and the copy; the chown below hands ownership back to 10001.
  if docker run --rm --user 0 \
       -v openhands-state:/state \
       --entrypoint sh \
       "$image" -c 'test -n "$(ls -A /state)"' >/dev/null 2>&1; then
    log "openhands-state volume already populated; not reseeding."
    return 0
  fi
  log "Seeding openhands-state volume with default agent, router and profiles"
  docker run --rm --user 0 \
    -v openhands-state:/state \
    -v "$seed_dir":/seed:ro \
    --entrypoint sh \
    "$image" -c '
      set -eu
      cp -a /seed/. /state/
      # Match the permissions Agent Canvas expects on its own files.
      chown -R 10001:10001 /state
      chmod 700 /state
      find /state -type f -name "*.json" -exec chmod 600 {} +
      find /state -type d ! -path /state -exec chmod 700 {} +
    '
}
