# Shared helpers, sourced by the scripts in this directory.
# shellcheck shell=bash disable=SC2034

CONF_DIR=/etc/openhands
CONF_FILE=$CONF_DIR/openhands.conf
SECRETS_FILE=$CONF_DIR/container.env
IMAGE_REPO=ghcr.io/openhands/agent-canvas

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

# Polls until a URL answers successfully (used for services without an /alive route).
wait_until_up() {
  local url=$1
  for _ in $(seq 1 30); do
    if curl -fs -o /dev/null "$url"; then
      return 0
    fi
    sleep 1
  done
  return 1
}
