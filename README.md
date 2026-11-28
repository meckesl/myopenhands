# myopenhands

Scripts to install [OpenHands](https://github.com/OpenHands/OpenHands) (Agent Canvas) on an Ubuntu 26.04 VPS (Debian 12+ and Ubuntu 22.04+ also work).
The agent runs inside the official Docker image (`ghcr.io/openhands/agent-canvas`), so it can only touch the
projects directory mounted at `/projects`, not the rest of the VPS.

## What `install.sh` sets up

- Docker Engine from `download.docker.com` (skipped if Docker is already installed).
- An `openhands` systemd service running the container, published on `127.0.0.1:8000` only.
  - It restarts automatically.
  - Settings and conversations live in the `openhands-state` Docker volume.
  - Projects live in `/srv/openhands/projects` on the host.
- A random API key in `/etc/openhands/container.env` (root-only). Every API call needs it, and the UI asks for it on first visit.
- With `--domain`: Caddy as an HTTPS reverse proxy, with an automatic Let's Encrypt certificate.
- A ufw firewall that only allows SSH, plus 80/443 when a domain is set (skip it with `--no-firewall`).

## Requirements

- Ubuntu 26.04 LTS (the target; Ubuntu 22.04+ and Debian 12+ also work), root access. The OpenHands docs suggest at least 2 vCPU / 4 GB RAM.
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
| `--version VERSION` | latest release | Image tag, e.g. `1.46.0` |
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
sudo ./update.sh 1.46.0                               # or switch to a given version
sudo ./uninstall.sh                                   # remove the service, keep data
sudo ./uninstall.sh --purge                           # also delete settings, conversations, key and image
```

To change the API key, edit both values in `/etc/openhands/container.env`, then run `sudo systemctl restart openhands`.

## Security notes

- Anyone who has the API key can run commands in the sandbox and read everything under the projects directory. That includes any credentials you give the agent.
- If you can, restrict port 443 to your own IPs in your provider's firewall as well.
- Since Agent Canvas 1.46.0, setting only `LOCAL_BACKEND_API_KEY` (as the upstream docs show) leaves the agent server API unauthenticated in the Docker image. `install.sh` therefore also sets `OH_SESSION_API_KEYS_0`, which turns authentication on.
