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
- A random API key in `/etc/openhands/container.env` (root-only). Every API call needs it, and the UI asks for it on first visit.
- With `--domain`: Caddy as an HTTPS reverse proxy, with an automatic Let's Encrypt certificate.
- A ufw firewall that only allows SSH, plus 80/443 when a domain is set (skip it with `--no-firewall`).
- With `--ollama`: Ollama installed via its official installer, the model pulled (`--ollama-model`, default
  `qwen2.5-coder:7b`), and OpenHands pointed at it through `http://host.docker.internal:11434`. Ollama is configured
  with a 32k context and keeps one model loaded at a time. You still pick the model in Settings once.

## Requirements

- Debian 12+ or Ubuntu 22.04+, root access. The OpenHands docs suggest at least 2 vCPU / 4 GB RAM.
- About 10 GB free disk space: the image is about 7 GB.
- For HTTPS: a DNS `A`/`AAAA` record pointing your domain to the VPS. Ports 80 and 443 must be reachable.
- An LLM provider API key (Anthropic, OpenAI, …). You enter it in the OpenHands UI after installing.
- For `--ollama`: about 5 GB extra disk and 8 GB extra RAM for `qwen2.5-coder:7b`, and ideally a GPU. On CPU only
  it works, but slowly: the first agent step can take a few minutes while the model reads the system prompt.

## Install

```sh
git clone https://github.com/meckesl/myopenhands.git
cd myopenhands
sudo ./install.sh --domain openhands.example.com
```

To use a local model instead of a cloud API, add `--ollama`:

```sh
sudo ./install.sh --domain openhands.example.com --ollama
# or, with a different model size:
sudo ./install.sh --domain openhands.example.com --ollama --ollama-model qwen2.5-coder:14b
```

The script prints the URL, the API key, and (with `--ollama`) the exact Settings > LLM values at the end.
Enter them in the UI: paste the API key, and under **Settings > LLM > Advanced** set the custom model
(`ollama/qwen2.5-coder:7b`), base URL (`http://host.docker.internal:11434`) and a placeholder API key (`ollama`),
and turn **native tool calling off**. That is the setup tested with OpenHands.

`qwen3-coder` is not the default on purpose: it is about 19 GB, too slow on CPU, and its tool calling did not work
with OpenHands in our tests.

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
| `--ollama` | off | Install Ollama and serve the model locally |
| `--ollama-model MODEL` | `qwen2.5-coder:7b` | Ollama model to pull with `--ollama` |

Re-running `install.sh` is safe: it keeps the API key and your data, and applies the new options.
It also re-applies the Ollama configuration and pulls the model if it is missing.

## Day-to-day

```sh
sudo systemctl status openhands                      # service state
sudo journalctl -u openhands -f                       # logs
sudo sed -n 's/^OH_SESSION_API_KEYS_0=//p' /etc/openhands/container.env   # show the API key
sudo ./update.sh                                      # update to the latest release
sudo ./update.sh 1.46.0                               # or switch to a given version
sudo ./uninstall.sh                                   # remove the service, keep data
sudo ./uninstall.sh --purge                           # also delete settings, conversations, key and image
sudo systemctl status ollama                          # local LLM service (with --ollama)
ollama list                                           # installed models
ollama pull qwen2.5-coder:14b                         # add another model size
ollama ps                                             # models loaded in memory
```

To change the API key, edit both values in `/etc/openhands/container.env`, then run `sudo systemctl restart openhands`.
Ollama stays installed after `uninstall.sh`; to remove it too, uninstall the `ollama` package and
`/etc/systemd/system/ollama.service.d/myopenhands.conf`.

## Security notes

- Anyone who has the API key can run commands in the sandbox and read everything under the projects directory. That includes any credentials you give the agent.
- If you can, restrict port 443 to your own IPs in your provider's firewall as well.
- Since Agent Canvas 1.46.0, setting only `LOCAL_BACKEND_API_KEY` (as the upstream docs show) leaves the agent server API unauthenticated in the Docker image. `install.sh` therefore also sets `OH_SESSION_API_KEYS_0`, which turns authentication on.
- With `--ollama`, Ollama listens on `0.0.0.0:11434` so the container can reach it via `host.docker.internal`; ufw blocks it from outside (it is configured by default). Never combine `--ollama` with `--no-firewall` unless port 11434 is blocked elsewhere.
