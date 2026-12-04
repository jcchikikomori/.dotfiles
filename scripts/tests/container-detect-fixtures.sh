#!/bin/sh

# run_case dispatches case functions by name.
# shellcheck disable=SC2329

set -eu

FIXTURE_FAILED=0

BIN="${DOTFILES_BIN:-}"
FIXTURE_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$FIXTURE_DIR/../.." && pwd)
if [ -z "$BIN" ]; then
  BIN="$REPO_ROOT/linux/systems/.local/bin/org.jcchikikomori.dotfiles/bin"
fi

LIB="$BIN/dotfiles-lib-container"
if [ ! -r "$LIB" ]; then
  printf '[fixture] FATAL: library not found at %s\n' "$LIB" >&2
  exit 1
fi

# shellcheck source=/dev/null
. "$LIB"

FIXTURE_TMP=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-container-fixtures.XXXXXX")
trap 'rm -rf "$FIXTURE_TMP"' 0 HUP INT TERM

assert_eq() {
  expected="$1"
  actual="$2"
  label="$3"
  if [ "$expected" = "$actual" ]; then
    return 0
  fi
  printf '[fixture] %s ... FAIL: expected [%s], got [%s]\n' "$label" "$expected" "$actual" >&2
  return 1
}

run_case() {
  case_name="$1"
  shift
  if "$@"; then
    printf '[fixture] %s ... PASS\n' "$case_name"
  else
    FIXTURE_FAILED=1
  fi
}

scrub_detection_environment() {
  unset CI GITHUB_ACTIONS CONTAINER_ID DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER
}

case_detect_at() {
  detect_root="$1"
  detect_expected="$2"
  detect_label="$3"
  scrub_detection_environment
  if dfc_in_container_at "$detect_root"; then
    detect_actual=container
  else
    detect_actual=not-container
  fi
  assert_eq "$detect_expected" "$detect_actual" "$detect_label"
}

case_unreadable_environ() {
  scrub_detection_environment
  if dfc_in_container_at "$ROOT_UNREADABLE"; then
    unreadable_actual=container
  else
    unreadable_actual=not-container
  fi
  assert_eq not-container "$unreadable_actual" "unreadable proc environ is no signal"
}

case_container_id() {
  scrub_detection_environment
  if dfc_in_container_at "$ROOT_EMPTY"; then
    printf '[fixture] CONTAINER_ID empty-root setup ... FAIL: empty fake root has a container signal\n' >&2
    return 1
  fi
  CONTAINER_ID=some-container
  export CONTAINER_ID
  if dfc_in_container; then
    container_id_actual=container
  else
    container_id_actual=not-container
  fi
  assert_eq container "$container_id_actual" "CONTAINER_ID detects a container"
}

case_ci_precedence() {
  scrub_detection_environment
  CI=true
  CONTAINER_ID=fixture
  export CI CONTAINER_ID
  if dfc_in_container; then
    ci_actual=container
  else
    ci_actual=not-container
  fi
  assert_eq not-container "$ci_actual" "CI takes precedence over CONTAINER_ID"
}

case_github_actions_precedence() {
  scrub_detection_environment
  GITHUB_ACTIONS=true
  CONTAINER_ID=fixture
  export GITHUB_ACTIONS CONTAINER_ID
  if dfc_in_container; then
    github_actions_actual=container
  else
    github_actions_actual=not-container
  fi
  assert_eq not-container "$github_actions_actual" "GITHUB_ACTIONS takes precedence over CONTAINER_ID"
}

case_override_precedence() {
  scrub_detection_environment
  DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER=1
  CONTAINER_ID=fixture
  export DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER CONTAINER_ID
  if dfc_in_container; then
    override_actual=container
  else
    override_actual=not-container
  fi
  assert_eq not-container "$override_actual" "override takes precedence over container signals"
}

case_override_requires_one() {
  scrub_detection_environment
  DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER=0
  CONTAINER_ID=fixture
  export DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER CONTAINER_ID
  if dfc_in_container; then
    override_zero_actual=container
  else
    override_zero_actual=not-container
  fi
  assert_eq container "$override_zero_actual" "only override value 1 opts in"
}

ROOT_CONTAINERENV="$FIXTURE_TMP/containerenv"
ROOT_DOCKERENV="$FIXTURE_TMP/dockerenv"
ROOT_PROC="$FIXTURE_TMP/proc-container"
ROOT_EMPTY="$FIXTURE_TMP/empty"
ROOT_MISSING_PROC="$FIXTURE_TMP/missing-proc"
ROOT_UNREADABLE="$FIXTURE_TMP/unreadable-proc"
ROOT_SIGNAL="$FIXTURE_TMP/signal"

mkdir -p "$ROOT_CONTAINERENV/run" "$ROOT_DOCKERENV" "$ROOT_PROC/proc/1"
mkdir -p "$ROOT_EMPTY" "$ROOT_MISSING_PROC" "$ROOT_UNREADABLE/proc/1"
mkdir -p "$ROOT_SIGNAL"
: > "$ROOT_CONTAINERENV/run/.containerenv"
: > "$ROOT_DOCKERENV/.dockerenv"
printf 'LANG=C\000container=podman\000PATH=/bin\000' > "$ROOT_PROC/proc/1/environ"
: > "$ROOT_UNREADABLE/proc/1/environ"
chmod 000 "$ROOT_UNREADABLE/proc/1/environ"
: > "$ROOT_SIGNAL/.dockerenv"

run_case "run/.containerenv signal" case_detect_at "$ROOT_CONTAINERENV" container "run/.containerenv detects a container"
run_case ".dockerenv signal" case_detect_at "$ROOT_DOCKERENV" container ".dockerenv detects a container"
run_case "proc container= signal" case_detect_at "$ROOT_PROC" container "NUL-separated container= entry detects a container"
run_case "empty root" case_detect_at "$ROOT_EMPTY" not-container "empty root is not a container"
run_case "missing proc environ" case_detect_at "$ROOT_MISSING_PROC" not-container "missing proc environ is no signal"

if [ "$(id -u)" -eq 0 ]; then
  printf '[fixture] unreadable proc environ ... SKIP: test runs as root\n'
else
  run_case "unreadable proc environ" case_unreadable_environ
fi

run_case "CONTAINER_ID wrapper signal" case_container_id
run_case "CI precedence" case_ci_precedence
run_case "GITHUB_ACTIONS precedence" case_github_actions_precedence
run_case "override precedence" case_override_precedence
run_case "override requires value 1" case_override_requires_one

setup_integration() {
  INTEGRATION_DIR="$FIXTURE_TMP/integration"
  INTEGRATION_BIN="$INTEGRATION_DIR/bin"
  INTEGRATION_MARKER="$INTEGRATION_DIR/curl-called"
  HOMEBREW_SCRIPT="$BIN/dotfiles-homebrew"
  mkdir -p "$INTEGRATION_BIN"
  cat > "$INTEGRATION_BIN/curl" <<'EOF'
#!/bin/sh
: > "${CURL_MARKER:?}"
printf '# harmless Homebrew installer stub\n'
EOF
  chmod +x "$INTEGRATION_BIN/curl"

  if (
    unset CI GITHUB_ACTIONS CONTAINER_ID DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER
    dfc_in_container
  ); then
    INTEGRATION_MODE=local
  elif command -v docker >/dev/null 2>&1; then
    INTEGRATION_MODE=docker
  elif command -v podman >/dev/null 2>&1; then
    INTEGRATION_MODE=podman
  else
    INTEGRATION_MODE=skip
  fi
}

run_homebrew_integration() {
  integration_override="$1"
  rm -f "$INTEGRATION_MARKER"

  if [ "$INTEGRATION_MODE" = local ]; then
    if [ "$integration_override" = 1 ]; then
      env -i \
        PATH="$INTEGRATION_BIN:$PATH" \
        HOME="${HOME:-/tmp}" \
        CURL_MARKER="$INTEGRATION_MARKER" \
        DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER=1 \
        sh "$HOMEBREW_SCRIPT" install
    else
      env -i \
        PATH="$INTEGRATION_BIN:$PATH" \
        HOME="${HOME:-/tmp}" \
        CURL_MARKER="$INTEGRATION_MARKER" \
        sh "$HOMEBREW_SCRIPT" install
    fi
  else
    docker_args=
    if [ "$INTEGRATION_MODE" = podman ]; then
      docker_args=podman
    else
      docker_args=docker
    fi
    if [ "$integration_override" = 1 ]; then
      "$docker_args" run --rm \
        -v "$REPO_ROOT:/repo:ro" \
        -v "$INTEGRATION_DIR:/fixture:rw" \
        alpine:3.20 sh -c '
          if [ ! -x /bin/bash ]; then
            ln -s /bin/sh /bin/bash
          fi
          env -i PATH=/fixture/bin:/usr/bin:/bin HOME=/tmp \
            CURL_MARKER=/fixture/curl-called \
            DOTFILES_ALLOW_HOMEBREW_IN_CONTAINER=1 \
            sh /repo/linux/systems/.local/bin/org.jcchikikomori.dotfiles/bin/dotfiles-homebrew install
        ' >/dev/null 2>&1
    else
      "$docker_args" run --rm \
        -v "$REPO_ROOT:/repo:ro" \
        -v "$INTEGRATION_DIR:/fixture:rw" \
        alpine:3.20 sh -c '
          if [ ! -x /bin/bash ]; then
            ln -s /bin/sh /bin/bash
          fi
          env -i PATH=/fixture/bin:/usr/bin:/bin HOME=/tmp \
            CURL_MARKER=/fixture/curl-called \
            sh /repo/linux/systems/.local/bin/org.jcchikikomori.dotfiles/bin/dotfiles-homebrew install
        ' >/dev/null 2>&1
    fi
  fi
}

case_homebrew_integration() {
  status=0
  scrub_detection_environment

  if run_homebrew_integration 0 >/dev/null 2>&1; then
    integration_skip_status=0
  else
    integration_skip_status=$?
  fi
  assert_eq 0 "$integration_skip_status" "container install skip exits successfully" || status=1
  if [ -e "$INTEGRATION_MARKER" ]; then
    printf '[fixture] integration skip does not invoke curl ... FAIL: marker exists\n' >&2
    status=1
  fi

  # With the override, the stub must be reached. Its output is a shell comment,
  # so even the positive control cannot install Homebrew.
  run_homebrew_integration 1 >/dev/null 2>&1 || :
  if [ ! -e "$INTEGRATION_MARKER" ]; then
    printf '[fixture] integration override reaches curl ... FAIL: marker is missing\n' >&2
    status=1
  fi

  return "$status"
}

setup_integration
if [ "$INTEGRATION_MODE" = skip ]; then
  printf '[fixture] integration: SKIP: not in a container and docker/podman is unavailable\n'
else
  run_case "dotfiles-homebrew install integration" case_homebrew_integration
fi

if [ "$FIXTURE_FAILED" -eq 0 ]; then
  printf 'RESULT: PASS\n'
  exit 0
fi

printf 'RESULT: FAIL\n'
exit 1
