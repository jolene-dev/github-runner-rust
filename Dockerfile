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
      org.opencontainers.image.description="Self-hosted GitHub Actions runner for Rust and Debian (.deb) builds (amd64 & arm64) with sccache" \
      org.opencontainers.image.source="https://github.com/jolene-dev/github-runner-rust"

ENV DEBIAN_FRONTEND=noninteractive

# Enable arm64 multiarch (Ubuntu 24.04 uses archive.ubuntu.com for amd64 and ports.ubuntu.com for arm64)
RUN set -eux; \
    sed -i '/^Types:/a Architectures: amd64' /etc/apt/sources.list.d/ubuntu.sources; \
    printf '%s\n' \
      'Types: deb' \
      'URIs: http://ports.ubuntu.com/ubuntu-ports' \
      'Suites: noble noble-updates noble-security' \
      'Components: main universe' \
      'Architectures: arm64' \
      'Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg' \
      > /etc/apt/sources.list.d/ubuntu-arm64.sources; \
    dpkg --add-architecture arm64

# Native Rust build deps, arm64 cross-compiler, fast linkers (lld, mold),
# Debian packaging tools, and common Linux GUI/audio/device dev libraries (amd64 + arm64)
RUN apt-get update && apt-get install -y --no-install-recommends \
    apt-utils \
    build-essential \
    ca-certificates \
    clang \
    cmake \
    curl \
    debhelper \
    devscripts \
    dpkg-dev \
    fakeroot \
    g++-aarch64-linux-gnu \
    gcc-aarch64-linux-gnu \
    git \
    gnupg \
    jq \
    libasound2-dev \
    libasound2-dev:arm64 \
    liblzma-dev \
    liblzma-dev:arm64 \
    libpcsclite-dev \
    libpcsclite-dev:arm64 \
    libssl-dev \
    libssl-dev:arm64 \
    libudev-dev \
    libudev-dev:arm64 \
    libwayland-dev \
    libwayland-dev:arm64 \
    libx11-dev \
    libx11-dev:arm64 \
    libxkbcommon-dev \
    libxkbcommon-dev:arm64 \
    lintian \
    lld \
    mold \
    pkg-config \
    xz-utils \
    zlib1g-dev \
    zlib1g-dev:arm64 \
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
    && mkdir -p /_work /cache/cargo /cache/rustup /cache/sccache /cache/target /runner-config /tmp/runner-home \
    && chmod 1777 /_work /cache /cache/cargo /cache/rustup /cache/sccache /cache/target /runner-config /tmp/runner-home

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

ENV HOME=/tmp/runner-home \
    CARGO_HOME=/cache/cargo \
    RUSTUP_HOME=/cache/rustup \
    PATH="/cache/cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
    CC_aarch64_unknown_linux_gnu=aarch64-linux-gnu-gcc \
    CXX_aarch64_unknown_linux_gnu=aarch64-linux-gnu-g++ \
    AR_aarch64_unknown_linux_gnu=aarch64-linux-gnu-ar \
    PKG_CONFIG_ALLOW_CROSS=1 \
    PKG_CONFIG_LIBDIR_aarch64_unknown_linux_gnu=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig

USER ${RUNNER_UID}:${RUNNER_GID}

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
