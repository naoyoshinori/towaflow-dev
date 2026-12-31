# syntax=docker/dockerfile:1

FROM naoyoshinori/agent-tools:latest

USER root

ENV DEBIAN_FRONTEND=noninteractive

# Docker CLI + buildx + compose plugin (official apt repo, deb822 format, multi-arch).
# The daemon runs in the separate `dind` service referenced via DOCKER_HOST.
RUN install -m 0755 -d /etc/apt/keyrings \
    && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
    && chmod a+r /etc/apt/keyrings/docker.asc \
    && . /etc/os-release \
    && printf 'Types: deb\nURIs: https://download.docker.com/linux/debian\nSuites: %s\nComponents: stable\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/docker.asc\n' \
        "$VERSION_CODENAME" "$(dpkg --print-architecture)" \
        > /etc/apt/sources.list.d/docker.sources \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        docker-ce-cli \
        docker-buildx-plugin \
        docker-compose-plugin \
    && rm -rf /var/lib/apt/lists/*

# act (run GitHub Actions workflows locally against the dind Docker Engine API).
RUN curl --proto '=https' --tlsv1.2 -sSf https://raw.githubusercontent.com/nektos/act/master/install.sh \
    | bash -s -- -b /usr/local/bin \
    && test -x /usr/local/bin/act

# Pin TypeScript compiler to match TowaFlow's CI (`tools/check.sh --strict`).
RUN npm install -g typescript@7.0.2 && npm cache clean --force

# PyPI build and upload tools installed into the base utility venv (`/opt/venv`)
# so they stay isolated from TowaFlow's hash-pinned dev venv (`/opt/towaflow-venv`).
RUN /opt/venv/bin/pip install --no-cache-dir build twine \
    && /opt/venv/bin/pip check

# Dedicated, agent-writable Python virtual environment for TowaFlow dependencies.
# Populated at runtime via `towaflow-dev-sync` and persisted in a named volume.
RUN python3 -m venv /opt/towaflow-venv \
    && chown -R agent:agent /opt/towaflow-venv

ENV VIRTUAL_ENV=/opt/towaflow-venv
ENV PATH="/home/agent/.local/bin:/home/agent/.opencode/bin:/home/agent/.npm-global/bin:/opt/towaflow-venv/bin:${PATH}"

# Override base `/etc/profile.d/agent-venv.sh` (runs alphabetically after it) so login
# shells (`bash -lc`) keep `/opt/towaflow-venv` ahead of `/opt/venv`.
RUN cat <<'EOF' > /etc/profile.d/towaflow-venv.sh
export VIRTUAL_ENV=/opt/towaflow-venv
export PATH="${HOME:-/home/agent}/.local/bin:${HOME:-/home/agent}/.opencode/bin:${HOME:-/home/agent}/.npm-global/bin:/opt/towaflow-venv/bin:/opt/venv/bin:${PATH}"
EOF
RUN chmod 0644 /etc/profile.d/towaflow-venv.sh

# Allow the non-root `agent` user to update Playwright Chromium when TowaFlow's pinned
# Playwright version moves, and pre-create the shared TMPDIR mount point for dind E2E.
RUN chown -R agent:agent /opt/ms-playwright \
    && mkdir -p /tmp/towaflow-tmp \
    && chown -R agent:agent /tmp/towaflow-tmp

# Helper script to sync TowaFlow's hash-pinned dependencies, sibling editable installs,
# and matching Playwright Chromium build.
COPY --chown=root:root --chmod=0755 scripts/towaflow-dev-sync /usr/local/bin/towaflow-dev-sync

USER agent
WORKDIR /workspace
