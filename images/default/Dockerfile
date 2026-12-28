# syntax=docker/dockerfile:1.7
# Bump the base with `docker buildx imagetools inspect ubuntu:26.04` (the multi-arch index digest).
ARG UBUNTU_DIGEST=sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
FROM ubuntu:26.04@${UBUNTU_DIGEST}

ARG TARGETARCH
# Node 26 tarball hashes: https://nodejs.org/dist/v<version>/SHASUMS256.txt
ARG NODE_VERSION=26.15.1
ARG NODE_SHA256_AMD64=382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae
ARG NODE_SHA256_ARM64=47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420
# uv hashes: the release's uv-<arch>-unknown-linux-gnu.tar.gz.sha256 assets
ARG UV_VERSION=0.14.0
ARG UV_SHA256_AMD64=5ef099434875a9c9178db4c6d058b829f9b0619aaf9258ee38dec848acc216b9
ARG UV_SHA256_ARM64=8c02faed8eca1fba99194a9ee56c4795ff78d894bb28559cc2898257d7a88fef
# sha256 of https://cli.github.com/packages/githubcli-archive-keyring.gpg
ARG GH_KEYRING_SHA256=6084d5d7bd8e288441e0e94fc6275570895da18e6751f70f057485dc2d1a811b

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    NPM_CONFIG_PREFIX=/opt/npm \
    PATH=/opt/npm/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Any new value reruns the layer below, and so its upgrade: image.yml passes one
# per run on main and on release tags, which never reuse an old cached layer.
ARG APT_REFRESH=
RUN set -eux; \
    apt-get update; \
    # Fixes Ubuntu released after the pinned base image was built.
    apt-get upgrade -y --no-install-recommends; \
    apt-get install -y --no-install-recommends \
      bash git curl ca-certificates openssh-client ripgrep fd-find jq less vim nano unzip zip xz-utils \
      procps iproute2 build-essential pkgconf python3 python3-venv locales tzdata \
      ffmpeg fonts-dejavu-core espeak-ng; \
    # fd-find's own `fd` is in /usr/lib/cargo/bin, off PATH; only fdfind is in /usr/bin.
    ln -s /usr/bin/fdfind /usr/local/bin/fd; \
    printf '%s\n' 'C.UTF-8 UTF-8' 'en_US.UTF-8 UTF-8' > /etc/locale.gen; \
    locale-gen; \
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /usr/share/keyrings/githubcli-archive-keyring.gpg; \
    echo "$GH_KEYRING_SHA256  /usr/share/keyrings/githubcli-archive-keyring.gpg" | sha256sum -c -; \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends gh; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/*; \
    case "$TARGETARCH" in \
      amd64) node_arch=x64; node_sha=$NODE_SHA256_AMD64; uv_arch=x86_64; uv_sha=$UV_SHA256_AMD64 ;; \
      arm64) node_arch=arm64; node_sha=$NODE_SHA256_ARM64; uv_arch=aarch64; uv_sha=$UV_SHA256_ARM64 ;; \
      *) echo "unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${node_arch}.tar.xz" -o /tmp/node.tar.xz; \
    echo "$node_sha  /tmp/node.tar.xz" | sha256sum -c -; \
    tar -xJf /tmp/node.tar.xz -C /usr/local --strip-components=1 --no-same-owner \
      --exclude='*/include' --exclude='*/share/doc'; \
    curl -fsSL "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${uv_arch}-unknown-linux-gnu.tar.gz" -o /tmp/uv.tar.gz; \
    echo "$uv_sha  /tmp/uv.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/uv.tar.gz -C /usr/local/bin --strip-components=1 --no-same-owner "uv-${uv_arch}-unknown-linux-gnu/uv"; \
    rm -f /tmp/node.tar.xz /tmp/uv.tar.gz

# The CLIs live under /opt/npm, outside the home, so a fresh or restored home keeps them.
# Agent versions are declared here, not at the top: an ARG in scope is part of a RUN's
# cache key, so bumping one rebuilds only this layer.
ARG CLAUDE_CODE_VERSION=2.1.358
ARG OPENCODE_VERSION=1.19.6
ARG CODEX_VERSION=0.180.0
RUN set -eux; \
    npm install --global --no-update-notifier --no-fund --no-audit \
      "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" \
      "opencode-ai@${OPENCODE_VERSION}" \
      "@openai/codex@${CODEX_VERSION}"; \
    npm cache clean --force; \
    rm -rf /root/.npm /tmp/node-compile-cache /tmp/opencode /tmp/.bun-* \
      /root/.cache/opencode /root/.config/opencode \
      /root/.local/share/opencode /root/.local/state/opencode; \
    # opencode-ai's postinstall links the variant it selected into bin/; the others are never run.
    oc=/opt/npm/lib/node_modules/opencode-ai; \
    for d in "$oc"/node_modules/opencode-linux-*; do \
      [ "$d/bin/opencode" -ef "$oc/bin/opencode.exe" ] || rm -rf "$d"; \
    done; \
    mkdir -p /etc/codex; \
    printf '%s\n' 'check_for_update_on_startup = false' '' '[analytics]' 'enabled = false' '' '[feedback]' 'enabled = false' \
      > /etc/codex/config.toml; \
    userdel --remove ubuntu; \
    useradd --create-home --uid 1000 --user-group --shell /bin/bash agent

# OpenCode 2, as opencode2: its package also has an `opencode` bin, which would
# replace OpenCode 1's, so it gets its own prefix and only opencode2 is linked.
ARG OPENCODE2_VERSION=2.6.7
RUN set -eux; \
    npm install --global --prefix /opt/opencode2 --no-update-notifier --no-fund --no-audit \
      "@opencode/cli@${OPENCODE2_VERSION}"; \
    npm cache clean --force; \
    ln -s /opt/opencode2/bin/opencode2 /opt/npm/bin/opencode2; \
    # As for OpenCode 1: keep only the variant its postinstall linked.
    oc=/opt/opencode2/lib/node_modules/@opencode/cli; \
    for d in "$oc"/node_modules/@opencode/cli-linux-*; do \
      [ "$d/bin/opencode" -ef "$oc/bin/opencode.exe" ] || rm -rf "$d"; \
    done; \
    # The postinstall runs opencode as root, which leaves OpenCode's scratch
    # directory unwritable to the workload user, and a copy of a Bun library.
    rm -rf /root/.npm /tmp/node-compile-cache /tmp/opencode /tmp/.bun-* \
      /root/.cache/opencode /root/.config/opencode \
      /root/.local/share/opencode /root/.local/state/opencode

# The Antigravity CLI (agy): one native binary. Its installer always takes the
# latest release; this is the archive it would download. Release and sha512:
# https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_<arch>.json
ARG AGY_RELEASE=1.6.4-4620199824064512
ARG AGY_SHA512_AMD64=ec5844c3130cd78b9ccdb10ec9bf6f6ec960933b4cc3efe7c23c6a80b4635591d2a4b3cc9d8e25c5afe0b60adddca3452cbea67112bade42f09240ad5e1d3272
ARG AGY_SHA512_ARM64=4ccca64dd7eb8aafcc0513350f4d7f3b46c71c2a71751eca329a0c492b4c59fe627d9e741786dcba0fb02c70143747392eb1380573ce0629690868afee409265
RUN set -eux; \
    case "$TARGETARCH" in \
      amd64) agy_path=linux-x64/cli_linux_x64.tar.gz; agy_sha=$AGY_SHA512_AMD64 ;; \
      arm64) agy_path=linux-arm/cli_linux_arm64.tar.gz; agy_sha=$AGY_SHA512_ARM64 ;; \
      *) echo "unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://storage.googleapis.com/antigravity-public/antigravity-cli/${AGY_RELEASE}/${agy_path}" -o /tmp/agy.tar.gz; \
    echo "$agy_sha  /tmp/agy.tar.gz" | sha512sum -c -; \
    tar -xzf /tmp/agy.tar.gz -C /tmp --no-same-owner antigravity; \
    install -o root -g root -m 0755 /tmp/antigravity /usr/local/bin/agy; \
    rm -f /tmp/agy.tar.gz /tmp/antigravity

# Preinstall OpenCode's plugin dependencies into root-owned /opt/opencode-config
# so OpenCode never installs them at Run start (README.md, "OpenCode's plugin
# dependencies"). Seed /etc/skel and the image's /home/agent (which lux copies
# into a fresh home volume) with the manifest, lockfile and a node_modules
# symlink; the build fails if opencode-config/ does not match OPENCODE_VERSION.
COPY opencode-config/package.json opencode-config/package-lock.json /opt/opencode-config/
RUN set -eux; \
    want=$(jq -r '.packages["node_modules/@opencode-ai/plugin"].version' /opt/opencode-config/package-lock.json); \
    [ "$want" = "$OPENCODE_VERSION" ] || { echo "opencode-config/ pins @opencode-ai/plugin $want, OPENCODE_VERSION is $OPENCODE_VERSION: regenerate it (README.md)" >&2; exit 1; }; \
    cd /opt/opencode-config; \
    npm ci --ignore-scripts --no-update-notifier --no-fund --no-audit; \
    npm cache clean --force; \
    rm -rf /root/.npm /tmp/node-compile-cache node_modules/.package-lock.json; \
    chmod -R a+rX,go-w /opt/opencode-config; \
    s=/etc/skel/.config/opencode; \
    mkdir -p "$s"; \
    cp package.json package-lock.json "$s/"; \
    # OpenCode writes this .gitignore itself when it is missing; the same text.
    printf '%s\n' node_modules package.json package-lock.json bun.lock .gitignore > "$s/.gitignore"; \
    ln -s /opt/opencode-config/node_modules "$s/node_modules"; \
    cp -a /etc/skel/.config /home/agent/; \
    chown -R -h agent:agent /home/agent/.config

# edge-tts, like the agents, lives outside the home: a venv under /opt/uv-tools on the
# system Python, its entry point linked into /usr/local/bin. Wheels only (no compiler
# toolchain for Python headers here), no cache left behind, no managed-Python download.
ARG EDGE_TTS_VERSION=7.4.3
RUN set -eux; \
    UV_TOOL_DIR=/opt/uv-tools UV_TOOL_BIN_DIR=/usr/local/bin UV_PYTHON_DOWNLOADS=never \
      uv tool install --no-cache --no-build --python /usr/bin/python3 "edge-tts==${EDGE_TTS_VERSION}"; \
    rm -f /opt/uv-tools/.lock

# Update checks and telemetry off, by each vendor's documented switch (agy's is
# undocumented: read from its binary, README.md); a Run's env can override them.
ENV DISABLE_AUTOUPDATER=1 \
    DISABLE_TELEMETRY=1 \
    DISABLE_ERROR_REPORTING=1 \
    OPENCODE_DISABLE_AUTOUPDATE=true \
    AGY_CLI_DISABLE_AUTO_UPDATE=1

# The workload's package-manager caches go outside the home: luxmux snapshots
# /home/agent on every stop, and wheels or tarballs there would be exported and
# uploaded each time. Set after the build steps, so /tmp/agent-cache is created
# by the workload user at run time, not left root-owned by the build. Images
# built on this one must remove it after root RUN steps (see README.md).
ENV XDG_CACHE_HOME=/tmp/agent-cache \
    NPM_CONFIG_CACHE=/tmp/agent-cache/npm \
    UV_CACHE_DIR=/tmp/agent-cache/uv

# The release version only labels the image; declared last so it invalidates nothing.
ARG VERSION=devel
LABEL org.opencontainers.image.source="https://github.com/marcioapm/lux-mux" \
      org.opencontainers.image.description="luxmux default workload image: shell tools, Node 26, Python with uv, ffmpeg, espeak-ng and edge-tts, Claude Code, OpenCode 1 and 2, Codex and Antigravity" \
      org.opencontainers.image.licenses="ELv2" \
      org.opencontainers.image.version="${VERSION}"

USER agent
WORKDIR /home/agent
CMD ["/bin/bash", "-l"]
