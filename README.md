# myopenhands

Scripts to install [OpenHands](https://github.com/OpenHands/OpenHands) (Agent Canvas) on a Debian or Ubuntu VPS.
The agent runs inside the official Docker image (`ghcr.io/openhands/agent-canvas`), so it can only touch the
projects directory mounted at `/projects`, not the rest of the VPS.

## What `install.sh` sets up

- Docker Engine from `download.docker.com` (skipped if Docker is already installed).
- An `openhands` systemd service running the container, published on `127.0.0.1:8000` only.
  - It restarts automatically.
  - Settings and conversations live in the `openhands-state` Docker volume.
  - Projects live in `/srv/openhands/projects` on the host.
- A default agent profile, a model router, and an LLM profile set seeded into
  the `openhands-state` volume on first install (see [Seeded agent and
  router](#seeded-agent-and-router) below). Re-running `install.sh` is safe:
  existing user data is never overwritten.
- A random API key in `/etc/openhands/container.env` (root-only). Every API call needs it, and the UI asks for it on first visit.
- With `--domain`: Caddy as an HTTPS reverse proxy, with an automatic Let's Encrypt certificate.
- A ufw firewall that only allows SSH, plus 80/443 when a domain is set (skip it with `--no-firewall`).

## Requirements

- Debian 12+ or Ubuntu 22.04+, root access. The OpenHands docs suggest at least 2 vCPU / 4 GB RAM.
- About 10 GB free disk space: the image is about 7 GB.
- For HTTPS: a DNS `A`/`AAAA` record pointing your domain to the VPS. Ports 80 and 443 must be reachable.
- An LLM provider API key (Anthropic, OpenAI, …). You enter it in the OpenHands UI after installing.

## Install

```sh
git clone https://github.com/meckesl/myopenhands.git
cd myopenhands
sudo ./install.sh --domain openhands.example.com
```

The script prints the URL and the API key at the end. Open the URL, paste the key, then set your LLM in **Settings**.

Without `--domain`, the UI stays on the VPS loopback. Reach it through an SSH tunnel:

```sh
ssh -N -L 8000:127.0.0.1:8000 user@your-vps
# then open http://localhost:8000/
```

Options (`./install.sh --help`):

| Option | Default | |
|---|---|---|
| `--domain DOMAIN` | none | Serve on `https://DOMAIN` through Caddy |
| `--version VERSION` | latest release (currently `1.54.0`) | Image tag, e.g. `1.54.0` |
| `--projects-dir DIR` | `/srv/openhands/projects` | Host directory mounted as `/projects` |
| `--port PORT` | `8000` | Loopback port of the container |
| `--no-firewall` | | Do not touch ufw |

Re-running `install.sh` is safe: it keeps the API key and your data, and applies the new options.

## Day-to-day

```sh
sudo systemctl status openhands                      # service state
sudo journalctl -u openhands -f                       # logs
sudo sed -n 's/^OH_SESSION_API_KEYS_0=//p' /etc/openhands/container.env   # show the API key
sudo ./update.sh                                      # update to the latest release
sudo ./update.sh 1.54.0                               # or switch to a given version
sudo ./uninstall.sh                                   # remove the service, keep data
sudo ./uninstall.sh --purge                           # also delete settings, conversations, key and image
```

To change the API key, edit both values in `/etc/openhands/container.env`, then run `sudo systemctl restart openhands`.

## Seeded agent and router

On a fresh install, `install.sh` seeds the `openhands-state` volume with:

- A `default` agent profile that:
  - Uses `minimax-m3` as its primary LLM, with `gpt-5.4` and `gpt-5.5` available
    as alternates selectable in the agent's per-conversation switcher.
  - References the `openhands-router-adaptive` model router as its
    `meta_profile_ref`, so a `route_task_to_model` tool is exposed and the
    first action of every conversation routes to a model picked by the
    router (cheap default, escalate on hard evidence).
  - Enables `route_task_to_model` and ships the standard public skills.
- The `openhands-router-adaptive` meta-profile: a `deepseek-flash-latest`
  classifier routes each task to one of `minimax-m3`, `gpt-5.4` or `gpt-5.5`
  using a per-family decision ladder (routine fixes, hard changes, greenfield
  buildouts, research, visual). The classifier model is also pre-seeded.
- 10 LLM profile placeholders (`minimax-m3`, `gpt-5.4`, `gpt-5.5`, `kimi-k2.5`,
  `kimi-k2.6`, `deepseek-flash-latest`, `deepseek-v4.1-flash`,
  `deepseek-v4-flash`, `deepseek-v4-pro`, `deepseek-v4-pro-vision`). All
  profile placeholders reference a non-existent provider connection; you wire
  one (or several) up in **Settings → Provider Connections** and re-bind the
  profiles you actually use to it.

The seed only writes files into the `openhands-state` volume on the first
install: if the volume already holds user data, `install.sh` and `update.sh`
leave it untouched. To re-seed an existing install (for example, after
`./uninstall.sh --purge`), wipe the volume first. To add the seed to an
existing install that was set up before this feature shipped, copy
`files/state-seed/` from this repo into the volume manually:

```sh
sudo systemctl stop openhands
sudo docker run --rm --user 0 \
  -v openhands-state:/state \
  -v "$(pwd)/files/state-seed":/seed:ro \
  --entrypoint sh \
  ghcr.io/openhands/agent-canvas:$(sudo sed -n 's/^OPENHANDS_IMAGE=//p' /etc/openhands/openhands.conf | cut -d: -f2) \
  -c 'cp -a /seed/. /state/ && chown -R 10001:10001 /state && chmod 700 /state && find /state -type f -name "*.json" -exec chmod 600 {} +'
sudo systemctl start openhands
```

## Security notes

- Anyone who has the API key can run commands in the sandbox and read everything under the projects directory. That includes any credentials you give the agent.
- If you can, restrict port 443 to your own IPs in your provider's firewall as well.
- Setting only `LOCAL_BACKEND_API_KEY` (as the upstream docs show) leaves the agent server API unauthenticated in the Docker image: the entrypoint only exports `OH_SESSION_API_KEYS_0` when neither variable is set, and agent-server authenticates on that variable alone. This holds for 1.46.0 through 1.54.0 — same `docker/entrypoint.sh` — so `install.sh` sets both and `update.sh` keeps them.
- Without `--version`, the scripts use the latest release; if the lookup fails (no outbound access to github.com) they fall back to `1.54.0`.
