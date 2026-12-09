# syntax=docker/dockerfile:1

ARG RUNNER_VERSION=2.338.2
ARG SCCACHE_VERSION=0.21.0
ARG CARGO_DEB_VERSION=3.8.0
ARG RUNNER_UID=1001
ARG RUNNER_GID=1001

FROM rust:1-bookworm AS cargo-deb-builder
ARG CARGO_DEB_VERSION
RUN cargo install cargo-deb --version "${CARGO_DEB_VERSION}" --locked --root /out

FROM ubuntu:24.04

ARG RUNNER_VERSION
ARG SCCACHE_VERSION
ARG RUNNER_UID
ARG RUNNER_GID

LABEL org.opencontainers.image.title="github-runner-rust" \
      org.opencontainers.image.description="Self-hosted GitHub Actions runner for Rust and Debian (.deb) builds with sccache" \
      org.opencontainers.image.source="https://github.com/jolene-dev/github-runner-rust"

ENV DEBIAN_FRONTEND=noninteractive

# Native Rust build deps, fast linkers (lld, mold), and Debian packaging tools
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    clang \
    cmake \
    curl \
    debhelper \
    devscripts \
    dpkg-dev \
    fakeroot \
    git \
    jq \
    liblzma-dev \
    libssl-dev \
    lintian \
    lld \
    mold \
    pkg-config \
    xz-utils \
    zlib1g-dev \
    zstd \
    && rm -rf /var/lib/apt/lists/*

# Install rustup-init binary; toolchains live in persistent RUSTUP_HOME/CARGO_HOME mounts
RUN curl -fsSL https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init \
        -o /usr/local/bin/rustup-init \
    && chmod 0755 /usr/local/bin/rustup-init

# Install sccache (static musl binary) with SHA-256 verification
RUN set -eux; \
    url="https://github.com/mozilla/sccache/releases/download/v${SCCACHE_VERSION}/sccache-v${SCCACHE_VERSION}-x86_64-unknown-linux-musl.tar.gz"; \
    curl -fsSL "${url}" -o /tmp/sccache.tar.gz; \
    curl -fsSL "${url}.sha256" -o /tmp/sccache.tar.gz.sha256; \
    echo "$(awk '{print $1}' /tmp/sccache.tar.gz.sha256)  /tmp/sccache.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/sccache.tar.gz -C /tmp; \
    install -m 0755 "/tmp/sccache-v${SCCACHE_VERSION}-x86_64-unknown-linux-musl/sccache" /usr/local/bin/sccache; \
    rm -rf /tmp/sccache*

# Install cargo-deb from builder stage
COPY --from=cargo-deb-builder /out/bin/cargo-deb /usr/local/bin/cargo-deb

# Install official GitHub Actions runner
# Keep binaries root-owned (read-only to non-root users) while allowing any runtime UID
# to write runner config files (.runner/.credentials) and _diag logs.
WORKDIR /opt/actions-runner
RUN set -eux; \
    curl -fsSL "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" \
        -o /tmp/actions-runner.tar.gz; \
    tar -xzf /tmp/actions-runner.tar.gz -C /opt/actions-runner; \
    rm -f /tmp/actions-runner.tar.gz; \
    ./bin/installdependencies.sh; \
    rm -rf /var/lib/apt/lists/*; \
    mkdir -p /opt/actions-runner/_diag; \
    chmod 1777 /opt/actions-runner /opt/actions-runner/_diag

# Default non-root user; container also supports running under any arbitrary UID:GID via `user:`
RUN groupadd -g "${RUNNER_GID}" runner \
    && useradd -m -u "${RUNNER_UID}" -g "${RUNNER_GID}" -s /bin/bash runner \
    && mkdir -p /_work /cache/cargo /cache/rustup /cache/sccache /cache/target /tmp/runner-home \
    && chmod 1777 /_work /cache /cache/cargo /cache/rustup /cache/sccache /cache/target /tmp/runner-home

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

ENV HOME=/tmp/runner-home \
    CARGO_HOME=/cache/cargo \
    RUSTUP_HOME=/cache/rustup \
    PATH="/cache/cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

USER ${RUNNER_UID}:${RUNNER_GID}

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
