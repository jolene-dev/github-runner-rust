# github-runner-rust

Self-hosted GitHub Actions runner container image (`linux/amd64`) built on Ubuntu 24.04 for compiling Rust projects and packaging Debian (`.deb`) artifacts with persistent build caching.

## Included tools

- Official GitHub `actions/runner` (`2.338.2`)
- `rustup-init` (bootstraps the Rust toolchain into persistent `RUSTUP_HOME` / `CARGO_HOME` on first run)
- `sccache` (`0.21.0`) for content-addressed Rust compilation caching
- `cargo-deb` (`3.8.0`) plus Debian packaging tools (`dpkg-dev`, `debhelper`, `devscripts`, `fakeroot`, `lintian`)
- Native build toolchain, `aarch64-linux-gnu` cross-compiler, fast linkers (`build-essential`, `gcc-aarch64-linux-gnu`, `g++-aarch64-linux-gnu`, `clang`, `lld`, `mold`, `cmake`, `pkg-config`)
- Multiarch (`amd64` + `arm64`) dev libraries (`libssl-dev`, `libx11-dev`, `libwayland-dev`, `libxkbcommon-dev`, `libasound2-dev`, `libudev-dev`, `libpcsclite-dev`)

## Image

Published to GitHub Container Registry on push to `main` and version tags:

```sh
docker pull ghcr.io/jolene-dev/github-runner-rust:latest
```

Pinned tags matching the bundled `actions/runner` version (for example `ghcr.io/jolene-dev/github-runner-rust:2.338.2`) and commit SHAs (`sha-<short>`) are also published.

## Environment variables

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `GITHUB_REPO` | One of `GITHUB_REPO` / `GITHUB_ORG` | — | Repository slug (`owner/repo`) for a repo-scoped runner |
| `GITHUB_ORG` | One of `GITHUB_REPO` / `GITHUB_ORG` | — | Organization name for an org-scoped runner |
| `GITHUB_PAT_FILE` | One of `GITHUB_PAT_FILE` / `GITHUB_PAT` | `/run/secrets/github-runner/pat` | Path to a file containing a GitHub PAT with runner registration permissions |
| `GITHUB_PAT` | One of `GITHUB_PAT_FILE` / `GITHUB_PAT` | — | GitHub PAT passed directly via environment |
| `RUNNER_NAME` | No | container hostname | Runner name shown in GitHub |
| `RUNNER_LABELS` | No | `self-hosted,linux,x64,rust,deb` | Comma-separated runner labels |
| `RUNNER_GROUP` | No | `default` | Runner group name |
| `RUNNER_WORKDIR` | No | `/_work` | Runner workspace directory |
| `RUST_DEFAULT_TOOLCHAIN` | No | `stable` | Toolchain bootstrapped into `RUSTUP_HOME` on first start |
| `RUST_EXTRA_TARGETS` | No | `aarch64-unknown-linux-gnu` | Space-separated extra `rustup` targets to ensure are installed |
| `CARGO_HOME` | No | `/cache/cargo` | Persistent Cargo home |
| `RUSTUP_HOME` | No | `/cache/rustup` | Persistent Rustup home |
| `CARGO_TARGET_DIR` | No | — | Optional shared Cargo target directory (e.g. `/cache/target`) |
| `RUSTC_WRAPPER` | No | — | Set to `sccache` to enable compilation caching |
| `SCCACHE_DIR` | No | `/cache/sccache` | Persistent `sccache` cache directory |
| `SCCACHE_CACHE_SIZE` | No | — | Maximum `sccache` disk size (e.g. `20G`) |
| `CARGO_INCREMENTAL` | No | — | Set to `0` when using `sccache` |

## Example Docker Compose

The image runs non-root by default (`1001:1001`) and also supports running under any arbitrary `UID:GID` via `user:`.

```yaml
services:
  github-runner-rust:
    image: ghcr.io/jolene-dev/github-runner-rust:2.338.2
    environment:
      - GITHUB_REPO=owner/repo
      - RUNNER_NAME=rust-deb-runner
      - RUNNER_LABELS=self-hosted,linux,x64,rust,deb
      - GITHUB_PAT_FILE=/run/secrets/github-runner/pat
      - CARGO_HOME=/cache/cargo
      - RUSTUP_HOME=/cache/rustup
      - CARGO_TARGET_DIR=/cache/target
      - RUSTC_WRAPPER=sccache
      - SCCACHE_DIR=/cache/sccache
      - SCCACHE_CACHE_SIZE=20G
      - CARGO_INCREMENTAL=0
      - CARGO_BUILD_JOBS=8
      - RAYON_NUM_THREADS=8
      - MAKEFLAGS=-j8
      - DEB_BUILD_OPTIONS=parallel=8
    deploy:
      resources:
        limits:
          cpus: '8.0'
          memory: 16G
    security_opt:
      - no-new-privileges=true
    cap_drop:
      - ALL
    tmpfs:
      - /tmp:exec
    volumes:
      - ./secrets:/run/secrets/github-runner:ro
      - ./work:/_work
      - ./cache/cargo:/cache/cargo
      - ./cache/rustup:/cache/rustup
      - ./cache/sccache:/cache/sccache
      - ./cache/target:/cache/target
    stop_grace_period: 2m
    restart: unless-stopped
```

## Example workflow

```yaml
jobs:
  build-deb:
    runs-on: [self-hosted, linux, x64, rust, deb]
    steps:
      - uses: actions/checkout@v4
      - name: Build .deb package
        run: |
          rm -rf dist
          cargo deb --output ./dist
      - name: Show sccache stats
        run: sccache --show-stats
      - uses: actions/upload-artifact@v4
        with:
          name: deb-package
          path: dist/*.deb
```
