# towaflow-dev

Docker Compose development environment for [TowaFlow](https://github.com/naoyoshinori/towaflow) and its companion repositories (`towaflow-runtime`, `towaflow-runner`).

Built on [`naoyoshinori/agent-tools:latest`](https://github.com/naoyoshinori/agent-tool-images) with an isolated Docker-in-Docker (`dind`) daemon so AI coding agents, TowaFlow, tests, and `act` all run cleanly across Linux, macOS, and Windows (Docker Desktop / WSL2).

## What's included

- **Base (`naoyoshinori/agent-tools:latest`)**: Node.js 26, Python 3.13, `uv`, `git`, `gh`, `ripgrep`, `fd`, `jq`, `sqlite3`, Playwright system libraries, non-root `agent` user, and on-demand AI coding agent CLI installer (`AGENT_TOOLS`).
- **Docker & workflow tools**: `docker` CLI, `buildx`, `compose` plugin, `act` (connected to the isolated `dind` service via `DOCKER_HOST=tcp://dind:2375`).
- **Frontend & packaging tools**: `typescript@7.0.2` (pinned to match TowaFlow CI), `pyproject-build` (`build`), and `twine` (installed in `/opt/venv` so they stay isolated from TowaFlow's hash-pinned dev venv).
- **Repo-agnostic Python setup**: Writable `/opt/towaflow-venv` backed by a named volume and populated with `towaflow-dev-sync` (no image rebuild required when `requirements*.txt` changes).

## Directory layout

Clone the repositories side by side under a common parent directory:

```text
workspace/
├── towaflow/
├── towaflow-runtime/
├── towaflow-runner/
└── towaflow-dev/
```

By default, `compose.yaml` mounts `..` (`WORKSPACE_DIR`) into `/workspace` on both `dev` and `dind`, so every sibling repository appears under `/workspace/<repo>` with identical paths for `act` and Docker bind mounts.

## Quick start

```bash
# 1. Clone sibling repositories
mkdir -p towaflow-workspace && cd towaflow-workspace
git clone https://github.com/naoyoshinori/towaflow.git
git clone https://github.com/naoyoshinori/towaflow-runtime.git
git clone https://github.com/naoyoshinori/towaflow-runner.git
git clone https://github.com/naoyoshinori/towaflow-dev.git

# 2. Configure optional environment variables (AI agent CLIs, port, tokens)
cd towaflow-dev
cp .env.example .env
# Edit .env, e.g. set AGENT_TOOLS=antigravity,claude-code,codex,gemini-cli,opencode (or all)

# 3. Build and start the dev + dind containers
docker compose up -d --build

# 4. Sync TowaFlow's hash-pinned dependencies, editable sibling installs, and Chromium
docker compose exec dev towaflow-dev-sync

# 5. Open a shell inside the dev container
docker compose exec dev bash
```

Re-run `towaflow-dev-sync` whenever `requirements.txt` or `requirements-dev.txt` changes (pass `--skip-playwright` to skip the Chromium check).

## AI coding agents

Because `dev` stays running in the background (`sleep infinity`), you can launch AI coding agents directly in `/workspace/towaflow` alongside your own shell or TowaFlow daemon.

### Configuring `AGENT_TOOLS` in `.env`

Set `AGENT_TOOLS` in `.env` to a comma-separated list of tools (or `all`) to install them automatically on container startup via `agent-entrypoint.sh`:

| `AGENT_TOOLS` value | CLI command |
| --- | --- |
| `antigravity` | `agy` |
| `claude-code` | `claude` |
| `codex` | `codex` |
| `gemini-cli` | `gemini` |
| `opencode` | `opencode` |
| `all` | Installs all five CLIs above |

- **When unset or empty**: Startup skips installation without error.
- **Persistence**: Installed CLIs and login credentials live in `/home/agent` (persisted in the `agent-home` volume), so subsequent startups skip already-installed tools.
- **Adding tools later**: Update `AGENT_TOOLS` in `.env` and re-run `docker compose up -d` to recreate `dev` and install the newly added tools.

### Launching an agent

```bash
docker compose exec -w /workspace/towaflow dev agy
docker compose exec -w /workspace/towaflow dev claude
docker compose exec -w /workspace/towaflow dev codex
docker compose exec -w /workspace/towaflow dev gemini
docker compose exec -w /workspace/towaflow dev opencode
```

## Running TowaFlow

Bind to `0.0.0.0` inside the container so the host loopback mapping (`127.0.0.1:8765`) can reach the Web UI and API:

```bash
# Foreground
docker compose exec dev towaflow start --host 0.0.0.0 --port 8765

# Or detached inside the container
docker compose exec dev towaflow start -d --host 0.0.0.0 --port 8765
```

Open `http://127.0.0.1:8765` on the host. Container profiles and agent runners launched by TowaFlow automatically use the isolated `dind` daemon.

## Checks, tests, and `act`

Inside `docker compose exec -w /workspace/towaflow dev bash`:

```bash
# Static checks (ruff, mypy, tsc 7.0.2, schema/doc checks)
bash tools/check.sh --strict

# Test suites
bash tools/test.sh
bash tools/test.sh --profile deep

# Live Docker E2E test (uses shared dind + TMPDIR volume)
pytest tests/e2e/test_docker_compose_acp.py

# Local GitHub Actions via act (uses dind)
act -l
```

## Uploading a release to PyPI

Download the CI-built release artifacts (`*.whl`, `*.tar.gz`, and `SHA256SUMS.txt`) from GitHub Releases with `gh`, verify their checksums and metadata, and upload with `twine`:

```bash
# Download CI-built artifacts for a release tag
# (replace repo with naoyoshinori/towaflow-runtime or naoyoshinori/towaflow-runner as needed)
RELEASE_DIR="$(mktemp -d)"
gh release download vX.Y.Z --repo naoyoshinori/towaflow --dir "${RELEASE_DIR}"

cd "${RELEASE_DIR}"
sha256sum -c SHA256SUMS.txt
twine check *.whl *.tar.gz

# Upload to TestPyPI or PyPI (see "PyPI (~/.pypirc)" below for credentials)
twine upload -r testpypi *.whl *.tar.gz
twine upload *.whl *.tar.gz
```

`pyproject-build` (`build`) and `uv` are also pre-installed in `/opt/venv` and `/usr/local/bin` if you need a local test build before tagging.

## Managing containers and volumes

```bash
# Stop containers (keeps all volumes: agent-home, towaflow-venv, playwright-browsers, docker-data)
docker compose down

# Rebuild dev image after updating Dockerfile or pulling a newer naoyoshinori/agent-tools
docker compose build --pull
docker compose up -d

# Full reset (deletes all named volumes including credentials, venv, and dind cache)
docker compose down -v
```

### Sharing an external `agent-home` volume

By default, Compose creates a project-scoped `towaflow-dev_agent-home` volume so a fresh clone works immediately. To share a single existing `agent-home` volume with standalone `naoyoshinori/agent-tools` containers (and protect it from `docker compose down -v`), create the volume once:

```bash
docker volume create agent-home
```

Then override it in a local gitignored `compose.override.yaml`:

```yaml
volumes:
  agent-home:
    external: true
```

## Tool setup & credentials

`/home/agent` is backed by the persistent `agent-home` volume. Configuring credentials once inside the container avoids Windows/NTFS permission errors (`0777` breaking SSH strict mode) and host-specific `credential.helper` conflicts, while persisting across container rebuilds.

### SSH

Generate a dedicated SSH key inside `agent-home` and register the public key on GitHub (recommended across all OSes, especially Windows):

```bash
docker compose exec dev bash -lc '
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  ssh-keygen -t ed25519 -C "towaflow-dev" -f ~/.ssh/id_ed25519
  cat ~/.ssh/id_ed25519.pub
'
```

On Linux or WSL2, if you prefer forwarding your host `ssh-agent` instead of creating a container key, add a local gitignored `compose.override.yaml`:

```yaml
services:
  dev:
    environment:
      SSH_AUTH_SOCK: /ssh-agent
    volumes:
      - ${SSH_AUTH_SOCK}:/ssh-agent
```

### Git

```bash
docker compose exec dev git config --global user.name "Your Name"
docker compose exec dev git config --global user.email "you@example.com"
```

### GitHub CLI (`gh`)

Run interactive login once (persisted in `~/.config/gh`):

```bash
docker compose exec dev gh auth login
```

Or set `GH_TOKEN` in `.env`.

### PyPI (`~/.pypirc`)

Create `~/.pypirc` inside the container with `600` permissions:

```bash
docker compose exec dev bash -lc '
  cat <<'\''EOF'\'' > ~/.pypirc
[distutils]
index-servers =
    pypi
    testpypi

[pypi]
username = __token__
password = pypi-YOUR_TOKEN

[testpypi]
repository = https://test.pypi.org/legacy/
username = __token__
password = pypi-YOUR_TEST_TOKEN
EOF
  chmod 600 ~/.pypirc
'
```

Or set `TWINE_USERNAME=__token__` and `TWINE_PASSWORD=pypi-...` in `.env`.
