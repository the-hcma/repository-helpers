# clu: repository-helpers timer fleet as a container image (#958).
#
# Targets:
#   light (default)  audit-log-digest, github-repo-lint, secret-audit. Small, so a cold start is quick and cheap.
#   full             adds node/pnpm/uv/rust for dep-updater.
#
# Build (podman or docker):  podman build --target light -t clu:dev -f container/Dockerfile .
# One run = one job = exit. Nothing here stays running; the scheduler lives outside the image.
# uv must stay at 0.10.12 or newer: uv 0.9.x re-resolves the whole lockfile when a per-package cutoff is added, which
# bypasses the release-age gate of dep-updater (#1160). `clu-entrypoint version` prints the versions that ended up in the
# image, so a run can be reproduced with the same tools.
# uv is pinned to a release at least as new as the one that writes the lockfiles dep-updater updates (lock revision 5,
# uv 0.14.0): an older uv rewrites uv.lock to an older revision and adds noise to every Python PR (#1154). The pin is
# raised by hand after the release-age cooldown until dep-updater bumps pinned tools (#1134).
FROM ghcr.io/astral-sh/uv:0.14.0 AS uv

FROM ubuntu:26.04 AS light

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install --yes --no-install-recommends \
      bash ca-certificates coreutils curl file findutils gawk git jq openssh-client openssl python3 \
      ripgrep sed tzdata util-linux grep \
 && rm -rf /var/lib/apt/lists/*

# gh is a pinned release, not Ubuntu's package: the repo-practices labels check uses `gh api --paginate --slurp`, which the
# distribution's 2.46 does not have, so every repository failed that check (#1096). Checksums are per architecture.
ARG GH_VERSION=2.108.0
ARG GH_SHA256_AMD64=09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e
ARG GH_SHA256_ARM64=46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02
RUN set -eu; \
    case "$(dpkg --print-architecture)" in \
      amd64) arch=amd64; sum="$GH_SHA256_AMD64" ;; \
      arm64) arch=arm64; sum="$GH_SHA256_ARM64" ;; \
      *) echo "unsupported architecture for gh" >&2; exit 1 ;; \
    esac; \
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location --max-time 120 --retry 3 \
      --output /tmp/gh.tar.gz "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${arch}.tar.gz"; \
    echo "${sum}  /tmp/gh.tar.gz" | sha256sum --check --status; \
    tar --extract --gzip --file /tmp/gh.tar.gz --directory /tmp --strip-components=1 "gh_${GH_VERSION}_linux_${arch}/bin/gh"; \
    install --mode=0755 /tmp/bin/gh /usr/local/bin/gh; \
    rm -rf /tmp/gh.tar.gz /tmp/bin; \
    gh --version

# 10001 is a fixed non-root uid, so a mounted state directory can be chowned to it.
RUN useradd --uid 10001 --create-home --home-dir /home/clu --shell /bin/bash clu \
 && install -d -o clu -g clu /home/clu/scratch/repository-helpers /opt/clu/bin

COPY scripts /opt/clu/app/scripts
COPY etc /opt/clu/app/etc

# TruffleHog is installed by the same pinned, SHA-256-verified code secret-audit uses, so the version lives in one place.
RUN SECRET_AUDIT_BIN_DIR=/opt/clu/bin bash -c \
      'source /opt/clu/app/scripts/lib/secret-audit && secret_audit_install_trufflehog' \
 && /opt/clu/bin/trufflehog --version

ARG CLU_VERSION=dev
ARG CLU_VCS_REF=unknown
# The jobs read `git rev-parse HEAD` of their own directory for the report footer; the image has no .git, so give it a
# one-commit repository that records the source revision in its message.
RUN git -C /opt/clu/app init --quiet \
 && git -C /opt/clu/app -c user.name=clu -c user.email=clu@localhost -c commit.gpgsign=false \
      commit --quiet --allow-empty --message "clu image ${CLU_VCS_REF}" \
 && git config --system --add safe.directory /opt/clu/app
ENV CLU_VERSION=${CLU_VERSION} \
    CLU_VCS_REF=${CLU_VCS_REF} \
    CLU_TARGET=light \
    DEPLOYED_COMMIT=${CLU_VCS_REF} \
    HOME=/home/clu \
    PATH=/opt/clu/bin:/home/clu/.local/bin:/usr/local/bin:/usr/bin:/bin \
    DEP_UPDATER_BATCH_SCAN_ROOT=/home/clu/work

LABEL org.opencontainers.image.title="clu" \
      org.opencontainers.image.description="repository-helpers timer fleet (dep-updater, github-repo-lint, secret-audit, audit-log-digest)" \
      org.opencontainers.image.source="https://github.com/the-hcma/repository-helpers" \
      org.opencontainers.image.revision=${CLU_VCS_REF} \
      org.opencontainers.image.version=${CLU_VERSION}

USER clu
WORKDIR /opt/clu/app
VOLUME ["/home/clu/scratch/repository-helpers"]
ENTRYPOINT ["/opt/clu/app/scripts/clu-entrypoint"]
CMD ["help"]

FROM light AS full
USER root
# `clu-entrypoint version` names the image it is in, so a report pasted into an issue says which one ran.
ENV CLU_TARGET=full
RUN apt-get update \
 && apt-get install --yes --no-install-recommends \
      build-essential bsdextrautils nodejs npm pkg-config libssl-dev python3-dev python3-pip \
 && npm install --global --cache /tmp/npm-root-cache corepack \
 && rm -rf /tmp/npm-root-cache /root/.npm \
 && corepack enable --install-directory /usr/local/bin \
 && rm -rf /var/lib/apt/lists/*
COPY --from=uv /uv /uvx /usr/local/bin/
# dep-updater picks poetry or pipenv for a repository with poetry.lock or Pipfile.lock and no uv.lock, and exits at its
# prerequisite check when the executable is missing. Pinned, installed system-wide as isolated uv tools.
ARG POETRY_VERSION=2.5.3
ARG PIPENV_VERSION=2026.17.3
# The cache goes to /tmp (HOME is the runtime user's, and a root-owned ~/.cache would break corepack and uv at run time).
RUN export UV_CACHE_DIR=/tmp/uv-cache UV_TOOL_DIR=/opt/uv-tools UV_TOOL_BIN_DIR=/usr/local/bin \
 && uv tool install "poetry==${POETRY_VERSION}" \
 && uv tool install "pipenv==${PIPENV_VERSION}" \
 && rm -rf /tmp/uv-cache \
 && install --directory --owner=clu --group=clu /home/clu/.cache
# dep-updater probes `gh stack --help`. A gh extension is a directory named gh-<name> holding an executable of the same
# name, so the pinned release binary is installed by hand (no token is needed, unlike `gh extension install`), and
# its checksum is verified per architecture.
ARG GH_STACK_VERSION=v0.3.0
ARG GH_STACK_SHA256_AMD64=957e822cfa7e435cd84a297cd96c419b58e51e3ac58be249762c24bd9e45099b
ARG GH_STACK_SHA256_ARM64=803ec91eeba9b2ac38827e299a79830fe75ca7284f0c28d60e6a2704bb34ed13
RUN set -eu; \
    case "$(dpkg --print-architecture)" in \
      amd64) asset=linux-amd64; sum="$GH_STACK_SHA256_AMD64" ;; \
      arm64) asset=linux-arm64; sum="$GH_STACK_SHA256_ARM64" ;; \
      *) echo "unsupported architecture for gh-stack" >&2; exit 1 ;; \
    esac; \
    dir=/home/clu/.local/share/gh/extensions/gh-stack; \
    mkdir -p "$dir"; \
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location --max-time 120 --retry 3 \
      --output "$dir/gh-stack" "https://github.com/github/gh-stack/releases/download/${GH_STACK_VERSION}/${asset}"; \
    echo "${sum}  $dir/gh-stack" | sha256sum --check --status; \
    chmod 0755 "$dir/gh-stack"; \
    printf 'owner: github\nname: gh-stack\nhost: github.com\ntag: %s\nispinned: true\npath: %s\n' \
      "$GH_STACK_VERSION" "$dir/gh-stack" >"$dir/manifest.yml"; \
    chown -R clu:clu /home/clu/.local
USER clu
ENV RUSTUP_HOME=/home/clu/.rustup CARGO_HOME=/home/clu/.cargo \
    PATH=/home/clu/.cargo/bin:/opt/clu/bin:/home/clu/.local/bin:/usr/local/bin:/usr/bin:/bin
RUN curl --proto '=https' --tlsv1.2 --fail --silent --show-error --connect-timeout 20 --max-time 120 --retry 3 \
      https://sh.rustup.rs \
      | sh -s -- -y --profile minimal --component clippy \
 && cargo install cargo-outdated --locked

# Last stage, so a build with no --target gives the light image.
FROM light AS default
