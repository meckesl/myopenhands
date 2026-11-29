#!/usr/bin/env bash
# Installs OpenHands (Agent Canvas, Docker sandbox) on a fresh Debian/Ubuntu VPS.
# Safe to re-run: the API key and existing settings are kept.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=lib.sh
. ./lib.sh

usage() {
  cat <<USAGE
Usage: sudo ./install.sh [options]

  --domain DOMAIN      Serve the UI on https://DOMAIN with Caddy (automatic Let's Encrypt).
                       Without it, the UI only listens on 127.0.0.1 (use an SSH tunnel).
  --version VERSION    Agent Canvas image version (default: latest release).
  --projects-dir DIR   Host directory mounted as /projects in the sandbox
                       (default: /srv/openhands/projects).
  --port PORT          Loopback port the container is published on (default: 8000).
  --no-firewall        Do not install or configure ufw.
  --ollama             Install Ollama and pull a local model so OpenHands can use it
                       as its LLM provider instead of a cloud API.
  --ollama-model MODEL Ollama model to pull with --ollama (default: qwen2.5-coder:7b).
  -h, --help           Show this help.
USAGE
}

DOMAIN=""
VERSION=""
PROJECTS_DIR=/srv/openhands/projects
PORT=8000
FIREWALL=1
OLLAMA=0
OLLAMA_MODEL=qwen2.5-coder:7b
while [ $# -gt 0 ]; do
  case "$1" in
    --domain) DOMAIN=${2:?--domain needs a value}; shift 2 ;;
    --version) VERSION=${2:?--version needs a value}; shift 2 ;;
    --projects-dir) PROJECTS_DIR=${2:?--projects-dir needs a value}; shift 2 ;;
    --port) PORT=${2:?--port needs a value}; shift 2 ;;
    --no-firewall) FIREWALL=0; shift ;;
    --ollama) OLLAMA=1; shift ;;
    --ollama-model) OLLAMA_MODEL=${2:?--ollama-model needs a value}; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "Unknown option: $1" ;;
  esac
done

require_root
# shellcheck source=/dev/null
OS_ID=$(. /etc/os-release && echo "${ID:-}")
# shellcheck source=/dev/null
OS_CODENAME=$(. /etc/os-release && echo "${VERSION_CODENAME:-}")
case "$OS_ID" in
  debian|ubuntu) ;;
  *) die "Unsupported OS '${OS_ID:-unknown}': this script supports Debian and Ubuntu." ;;
esac

export DEBIAN_FRONTEND=noninteractive
log "Installing base packages"
apt-get update -qq
apt-get install -y -qq ca-certificates curl gnupg openssl

if ! command -v docker >/dev/null 2>&1; then
  log "Installing Docker Engine from download.docker.com"
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "https://download.docker.com/linux/${OS_ID}/gpg" -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${OS_ID} ${OS_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -qq
  apt-get install -y -qq docker-ce docker-ce-cli containerd.io
fi
systemctl enable --now docker

if [ -z "$VERSION" ]; then
  VERSION=$(latest_version || true)
  [ -n "$VERSION" ] || die "Could not look up the latest OpenHands release; pass --version (e.g. --version 1.46.0)."
fi
IMAGE="${IMAGE_REPO}:${VERSION}"

log "Writing configuration to ${CONF_DIR}"
install -d -m 700 "$CONF_DIR"
touch "$CONF_FILE"
chmod 644 "$CONF_FILE"
set_conf OPENHANDS_IMAGE "$IMAGE"
set_conf OPENHANDS_PORT "$PORT"
set_conf OPENHANDS_PROJECTS_DIR "$PROJECTS_DIR"
set_conf OPENHANDS_DOMAIN "$DOMAIN"

if [ ! -s "$SECRETS_FILE" ]; then
  KEY=$(openssl rand -hex 32)
  # The image only enables API authentication through OH_SESSION_API_KEYS_0:
  # setting LOCAL_BACKEND_API_KEY alone leaves the agent server open (Agent Canvas 1.46.0).
  install -m 600 /dev/null "$SECRETS_FILE"
  cat > "$SECRETS_FILE" <<SECRETS
OH_SESSION_API_KEYS_0=${KEY}
LOCAL_BACKEND_API_KEY=${KEY}
SECRETS
fi
chmod 600 "$SECRETS_FILE"

log "Preparing projects directory ${PROJECTS_DIR}"
install -d "$PROJECTS_DIR"
# The container runs as uid 10001.
chown 10001:10001 "$PROJECTS_DIR"

if [ "$OLLAMA" -eq 1 ]; then
  if ! command -v ollama >/dev/null 2>&1; then
    log "Installing Ollama (official installer, curl | sh)"
    curl -fsSL https://ollama.com/install.sh | sh
    systemctl enable --now ollama >/dev/null 2>&1 || true
  fi

  # The OpenHands container reaches the host through host.docker.internal, so Ollama
  # must listen beyond loopback. ufw (enabled below by default) blocks port 11434
  # from the outside; --no-firewall is checked at the end.
  log "Configuring Ollama (0.0.0.0:11434, 32k context, one model kept loaded)"
  install -d /etc/systemd/system/ollama.service.d
  cat > /etc/systemd/system/ollama.service.d/myopenhands.conf <<OLLAMA_CONF
[Service]
Environment="OLLAMA_HOST=0.0.0.0:11434"
Environment="OLLAMA_CONTEXT_LENGTH=32768"
Environment="OLLAMA_KEEP_ALIVE=-1"
# KEEP_ALIVE=-1 never unloads idle models; cap at one so a second model evicts the
# first instead of both staying resident and pushing the host into swap.
Environment="OLLAMA_MAX_LOADED_MODELS=1"
OLLAMA_CONF
  systemctl daemon-reload
  systemctl restart ollama

  log "Waiting for Ollama"
  wait_until_up "http://127.0.0.1:11434/api/version" || die "Ollama did not become ready; check: journalctl -u ollama"

  log "Pulling Ollama model ${OLLAMA_MODEL} (several GB; this can take a while)"
  ollama pull "$OLLAMA_MODEL"
fi

log "Pulling ${IMAGE} (several GB, this can take a while)"
docker pull -q "$IMAGE"

log "Installing the openhands systemd service"
install -m 644 files/openhands.service /etc/systemd/system/openhands.service
systemctl daemon-reload
systemctl enable openhands
systemctl restart openhands

if [ -n "$DOMAIN" ]; then
  if ! command -v caddy >/dev/null 2>&1; then
    log "Installing Caddy from its official repository"
    apt-get install -y -qq debian-keyring debian-archive-keyring apt-transport-https
    curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key \
      | gpg --batch --yes --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt \
      > /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -qq
    apt-get install -y -qq caddy
  fi
  log "Configuring Caddy for https://${DOMAIN}"
  install -m 644 files/Caddyfile /etc/caddy/Caddyfile
  install -d /etc/systemd/system/caddy.service.d
  printf '[Service]\nEnvironmentFile=%s\n' "$CONF_FILE" > /etc/systemd/system/caddy.service.d/openhands.conf
  systemctl daemon-reload
  systemctl enable caddy
  systemctl restart caddy
fi

if [ "$FIREWALL" -eq 1 ]; then
  log "Configuring ufw"
  apt-get install -y -qq ufw
  SSH_PORTS=$(sshd -T 2>/dev/null | awk '$1 == "port" { print $2 }' || true)
  for p in ${SSH_PORTS:-22}; do
    ufw allow "${p}/tcp" comment ssh >/dev/null
  done
  if [ -n "$DOMAIN" ]; then
    ufw allow 80/tcp comment http >/dev/null
    ufw allow 443/tcp comment https >/dev/null
  fi
  ufw --force enable >/dev/null
fi

log "Waiting for OpenHands to start"
wait_until_ready "$PORT" || die "OpenHands did not become ready; check: journalctl -u openhands"

KEY=$(sed -n 's/^OH_SESSION_API_KEYS_0=//p' "$SECRETS_FILE")
echo
log "OpenHands ${VERSION} is running."
if [ -n "$DOMAIN" ]; then
  echo "  URL:      https://${DOMAIN}/"
else
  echo "  Tunnel:   ssh -N -L ${PORT}:127.0.0.1:${PORT} <user>@<this-vps>"
  echo "  URL:      http://localhost:${PORT}/ (while the tunnel is open)"
fi
echo "  API key:  ${KEY}"
if [ "$OLLAMA" -eq 1 ]; then
  cat <<INFO
  Local LLM:  Ollama serving ${OLLAMA_MODEL}
    In Settings > LLM, add a profile (Advanced tab):
      Custom model:        ollama/${OLLAMA_MODEL}
      Base URL:            http://host.docker.internal:11434
      API key:             ollama
      Native tool calling: off
INFO
  if [ "$FIREWALL" -eq 0 ]; then
    warn "Ollama listens on 0.0.0.0:11434 and the firewall is disabled - block port 11434 externally!"
  fi
else
  echo "  Enter the API key in the UI, then set your LLM provider and key in Settings."
fi
