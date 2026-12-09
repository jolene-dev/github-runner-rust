#!/usr/bin/env bash
set -euo pipefail

PAT_FILE="${GITHUB_PAT_FILE:-/run/secrets/github-runner/pat}"
RUNNER_NAME="${RUNNER_NAME:-$(hostname)}"
RUNNER_LABELS="${RUNNER_LABELS:-self-hosted,linux,x64,rust,deb}"
RUNNER_GROUP="${RUNNER_GROUP:-default}"
RUNNER_WORKDIR="${RUNNER_WORKDIR:-/_work}"
RUST_DEFAULT_TOOLCHAIN="${RUST_DEFAULT_TOOLCHAIN:-stable}"
RUST_EXTRA_TARGETS="${RUST_EXTRA_TARGETS:-aarch64-unknown-linux-gnu}"

# Ensure HOME is set to a writable path even when running under an arbitrary UID:GID
if [[ -z "${HOME:-}" || "${HOME}" == "/" ]]; then
  export HOME=/tmp/runner-home
fi
mkdir -p "${HOME}"

if [[ -n "${GITHUB_PAT:-}" ]]; then
  PAT_VALUE="${GITHUB_PAT}"
elif [[ -r "${PAT_FILE}" ]]; then
  PAT_VALUE="$(tr -d '\r\n' < "${PAT_FILE}")"
else
  echo "error: set GITHUB_PAT or mount a readable token file at ${PAT_FILE}" >&2
  exit 1
fi

if [[ -z "${PAT_VALUE}" ]]; then
  echo "error: GitHub PAT is empty" >&2
  exit 1
fi

if [[ -n "${GITHUB_REPO:-}" ]]; then
  API_BASE="https://api.github.com/repos/${GITHUB_REPO}"
  RUNNER_URL="https://github.com/${GITHUB_REPO}"
elif [[ -n "${GITHUB_ORG:-}" ]]; then
  API_BASE="https://api.github.com/orgs/${GITHUB_ORG}"
  RUNNER_URL="https://github.com/${GITHUB_ORG}"
else
  echo "error: set either GITHUB_REPO (owner/repo) or GITHUB_ORG (org)" >&2
  exit 1
fi

# Ensure cache and work directories exist and are writable
for dir in "${CARGO_HOME}" "${RUSTUP_HOME}" "${SCCACHE_DIR:-/cache/sccache}" "${CARGO_TARGET_DIR:-/cache/target}" "${RUNNER_WORKDIR}"; do
  mkdir -p "${dir}"
done

# Bootstrap Rust toolchain into persistent cache on first start (and recover from partial downloads)
if [[ ! -x "${CARGO_HOME}/bin/rustup" ]]; then
  echo "Bootstrapping rustup (${RUST_DEFAULT_TOOLCHAIN}) into ${RUSTUP_HOME}..."
  rustup-init -y --no-modify-path --default-toolchain "${RUST_DEFAULT_TOOLCHAIN}" --profile default
elif ! rustup show active-toolchain >/dev/null 2>&1; then
  echo "Completing Rust toolchain (${RUST_DEFAULT_TOOLCHAIN}) setup in ${RUSTUP_HOME}..."
  rustup toolchain install "${RUST_DEFAULT_TOOLCHAIN}" --profile default
  rustup default "${RUST_DEFAULT_TOOLCHAIN}"
fi

# Ensure extra rustup targets (e.g. aarch64-unknown-linux-gnu) are installed in persistent RUSTUP_HOME
if [[ -n "${RUST_EXTRA_TARGETS}" ]]; then
  for target in ${RUST_EXTRA_TARGETS}; do
    if ! rustup target list --installed | grep -qx "${target}"; then
      echo "Installing Rust target ${target}..."
      rustup target add "${target}"
    fi
  done
fi

github_api_post() {
  local endpoint="$1"
  local url="${API_BASE}${endpoint}"
  local tmp_body http_code
  tmp_body="$(mktemp)"
  http_code="$(curl -sS -o "${tmp_body}" -w '%{http_code}' -X POST \
    -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer ${PAT_VALUE}" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "${url}")"
  if [[ "${http_code}" -lt 200 || "${http_code}" -ge 300 ]]; then
    echo "error: POST ${url} returned HTTP ${http_code}: $(cat "${tmp_body}")" >&2
    rm -f "${tmp_body}"
    return 1
  fi
  jq -r '.token // empty' "${tmp_body}"
  rm -f "${tmp_body}"
}

cd /opt/actions-runner

REG_TOKEN="$(github_api_post /actions/runners/registration-token)"
if [[ -z "${REG_TOKEN}" ]]; then
  echo "error: failed to mint registration token from ${API_BASE}" >&2
  exit 1
fi

# Clear stale local config after an unclean shutdown so --replace succeeds
rm -f .runner .credentials .credentials_rsaparams

./config.sh \
  --unattended \
  --replace \
  --disableupdate \
  --url "${RUNNER_URL}" \
  --token "${REG_TOKEN}" \
  --name "${RUNNER_NAME}" \
  --labels "${RUNNER_LABELS}" \
  --runnergroup "${RUNNER_GROUP}" \
  --work "${RUNNER_WORKDIR}"

cleanup() {
  echo "Deregistering runner ${RUNNER_NAME}..."
  local remove_token
  remove_token="$(github_api_post /actions/runners/remove-token || true)"
  if [[ -n "${remove_token}" ]]; then
    ./config.sh remove --token "${remove_token}" || true
  fi
}

trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

./run.sh &
RUNNER_PID=$!
wait "${RUNNER_PID}"
