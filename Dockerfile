# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# Images for Seizu's E2B sandbox templates, linux/amd64 (what E2B runs). E2B
# builds each template from the published image and adds its own runtime and
# the `user` account on top, so neither target creates a user or sets one. Two
# targets:
#
#   agent    What Seizu's coding agent runs: git, gh, Node.js with npm, uv, and
#            the claude, codex and opencode CLIs. Release tarballs are pinned
#            by SHA-256, the CLIs by integrity hash from agent/package-lock.json,
#            and git by a dated Debian snapshot (see base). Also the image of the push
#            sandbox, which needs only git and gh.
#   proxy    The credential proxy: LiteLLM's proxy server, from the `proxy`
#            group in uv.lock, wheels only, hash-checked. It holds the real
#            provider key, so it carries nothing else.
#
# There is no default target: build one by name.

FROM ghcr.io/astral-sh/uv:0.13.13@sha256:b22461f453ec935bce4a4c3f81f6a0b108868936a28d19ba268187a561bb27af AS uv

# Release tarballs for the agent target. A changed file fails the build at its
# checksum.
FROM scratch AS node
ADD --checksum=sha256:518674de2b621728a5e4486f5fb3b7d2900bb3cc4aa97969edaa463db99f9778 \
    https://nodejs.org/dist/v26.13.1/node-v26.13.1-linux-x64.tar.gz /node.tar.gz

FROM scratch AS gh
ADD --checksum=sha256:79e7ab5db738c48777b696e374f8b428f0647debfb424f44d2f426370407fe2f \
    https://github.com/cli/cli/releases/download/v2.105.0/gh_2.105.0_linux_amd64.tar.gz /gh.tar.gz

# -- base ----------------------------------------------------------------------

FROM python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7 AS base

# This image's own apt installs resolve against the Debian archive as it was at
# this timestamp, so a rebuild installs the same packages; each target installs
# exact versions. The snapshot is a sources directory of its own, read only by
# apt runs given APT_CONFIG=/etc/apt/snapshot.conf, and the image ships the base
# image's Debian sources unchanged: E2B installs its runtime (systemd, openssh,
# sudo, ...) into the image with a plain `apt-get update`, which refuses a
# snapshot whose Release files have expired, and those packages should carry
# current security fixes anyway. The template's build id pins what it got.
ARG DEBIAN_SNAPSHOT=20261120T000000Z
RUN mkdir /etc/apt/snapshot.sources.d \
 && printf '%s\n' \
        'Types: deb' \
        "URIs: http://snapshot.debian.org/archive/debian/${DEBIAN_SNAPSHOT}" \
        'Suites: trixie trixie-updates' \
        'Components: main' \
        'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
        '' \
        'Types: deb' \
        "URIs: http://snapshot.debian.org/archive/debian-security/${DEBIAN_SNAPSHOT}" \
        'Suites: trixie-security' \
        'Components: main' \
        'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
        > /etc/apt/snapshot.sources.d/debian.sources \
 && printf '%s\n' \
        'Dir::Etc::SourceParts "/etc/apt/snapshot.sources.d";' \
        'Dir::Etc::SourceList "/dev/null";' \
        'Acquire::Check-Valid-Until "false";' \
        'Acquire::Retries "5";' \
        > /etc/apt/snapshot.conf

ENV LANG=C.UTF-8 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONDONTWRITEBYTECODE=1

# -- proxy ---------------------------------------------------------------------

FROM base AS proxy

# curl is what Seizu's start-up script polls the proxy's health with. The lists
# and archives live only for this step.
RUN --mount=type=tmpfs,target=/var/lib/apt/lists \
    --mount=type=tmpfs,target=/var/cache/apt \
    APT_CONFIG=/etc/apt/snapshot.conf apt-get update \
 && APT_CONFIG=/etc/apt/snapshot.conf apt-get install --yes --no-install-recommends \
        curl=8.14.1-2+deb13u7

# LiteLLM's proxy (the `proxy` group in pyproject.toml), wheels only, each
# checked against its hash in uv.lock. uv is mounted for the build and is not in
# the image.
RUN --mount=from=uv,source=/uv,target=/usr/local/bin/uv \
    --mount=type=bind,source=pyproject.toml,target=/build/pyproject.toml \
    --mount=type=bind,source=uv.lock,target=/build/uv.lock \
    --mount=type=tmpfs,target=/tmp \
    uv export --project /build --frozen --only-group proxy --no-emit-project \
        --format requirements-txt --output-file /tmp/requirements.txt \
 && uv pip install --python /usr/local/bin/python3 --system --no-cache \
        --require-hashes --no-deps --only-binary :all: --compile-bytecode \
        --requirement /tmp/requirements.txt

# Fails the build if the proxy server cannot import: the failure an unpinned
# FastAPI once caused, moved to where it is cheap.
RUN python3 -c "import litellm.proxy.proxy_server" && litellm --version

LABEL com.mappedsky.seizu.e2b-template="proxy"

# -- agent ---------------------------------------------------------------------

FROM base AS agent

# git, curl, and the libatomic Node.js links against.
RUN --mount=type=tmpfs,target=/var/lib/apt/lists \
    --mount=type=tmpfs,target=/var/cache/apt \
    APT_CONFIG=/etc/apt/snapshot.conf apt-get update \
 && APT_CONFIG=/etc/apt/snapshot.conf apt-get install --yes --no-install-recommends \
        curl=8.14.1-2+deb13u7 \
        git=1:2.47.3-0+deb13u1 \
        libatomic1=14.2.0-19

RUN --mount=from=node,source=/node.tar.gz,target=/build/node.tar.gz \
    --mount=from=gh,source=/gh.tar.gz,target=/build/gh.tar.gz \
    --mount=from=uv,source=/uv,target=/build/uv \
    --mount=from=uv,source=/uvx,target=/build/uvx \
    tar -xzf /build/node.tar.gz -C /usr/local --strip-components=1 --no-same-owner \
        --exclude='*/include' --exclude='*/share' \
        --exclude='*/CHANGELOG.md' --exclude='*/README.md' --exclude='*/LICENSE' \
 && tar -xzf /build/gh.tar.gz -C /usr/local/bin --strip-components=2 --no-same-owner \
        --wildcards '*/bin/gh' \
 && install -m 0755 /build/uv /build/uvx /usr/local/bin/

# The image is the pin: the CLIs must not update themselves into something else.
ENV DISABLE_AUTOUPDATER=1 \
    OPENCODE_DISABLE_AUTOUPDATE=1 \
    NPM_CONFIG_UPDATE_NOTIFIER=false

# The CLIs, exactly as agent/package-lock.json records them. Each one's native
# binary for this platform comes from a platform package: codex's is an
# optional dependency, and the other two copy theirs into place from install
# scripts. They are root-owned and linked into /usr/local/bin, which every
# shell's PATH keeps, login shells included. $HOME is a tmpfs for the install,
# so nothing npm or the install scripts write there reaches the image.
COPY agent/package.json agent/package-lock.json /opt/seizu-agent/
RUN --mount=type=tmpfs,target=/root \
    npm ci --prefix /opt/seizu-agent --omit=dev --no-audit --no-fund --loglevel=warn \
 && ln -s /opt/seizu-agent/node_modules/.bin/claude /opt/seizu-agent/node_modules/.bin/codex \
        /opt/seizu-agent/node_modules/.bin/opencode /usr/local/bin/

# Fails the build if a tool does not run.
RUN --mount=type=tmpfs,target=/root \
    git --version && gh --version && node --version && npm --version \
    && uv --version && claude --version && codex --version && opencode --version

LABEL com.mappedsky.seizu.e2b-template="agent"
