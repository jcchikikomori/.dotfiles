#!/bin/sh

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DOTFILES_BIN="${DOTFILES_BIN:-$SCRIPT_DIR/../linux/systems/.local/bin/org.jcchikikomori.dotfiles/bin}"

if [ ! -r "$DOTFILES_BIN/dotfiles-lib-output" ]; then
  echo "[dotfiles:rhel-setup] Error: dotfiles-lib-output not found" >&2
  exit 1
fi

# shellcheck source=/dev/null
. "$DOTFILES_BIN/dotfiles-lib-output"

RHEL_SETUP_VERBOSE=0
for arg in "$@"; do
  case "$arg" in
    --verbose|-v)
      RHEL_SETUP_VERBOSE=1
      ;;
  esac
done

DF_PREFIX="rhel-setup"
if [ "$RHEL_SETUP_VERBOSE" -eq 1 ]; then
  df_output_init --verbose
  export DOTFILES_VERBOSE=1
else
  df_output_init
fi

# Prime the sudo credential cache once, before any step owns the terminal
# line (#284). No-op as root, without sudo, or when the cache is already
# valid -- so CI output is unchanged.
df_sudo_prime

run_step() {
  label="$1"
  shift
  df_step "$label"
  if "$@"; then
    code=0
  else
    code=$?
  fi
  # df_step_end returns the effective status: non-zero when $code is non-zero
  # OR when a df_run inside the step failed but the command swallowed it.
  df_step_end "$code"
  return "$?"
}

df_info "Installing dependencies from system..."
run_step "Installing development tools" df_run_priv sudo dnf group install -y "development-tools" || df_fail "Failed to install development-tools"
run_step "Installing compiler prerequisites" df_run_priv sudo dnf install -y gcc-c++ make ccache || df_fail "Failed to install compiler prerequisites"
# NOTES:
# - xorg-x11-server-Xvfb = X virtual framebuffer (Camoufox MCP / headless browser automation)
# - podman-compose = compose-compatible wrapper for podman
run_step "Installing base utilities" df_run_priv sudo dnf install -y vim gvim nano htop iftop stow git zsh unzip xclip xsel ncdu wget gawk xorg-x11-server-Xvfb podman-compose || df_fail "Failed to install base utilities"
run_step "Installing perl" df_run_priv sudo dnf install -y perl || df_fail "Failed to install perl"
run_step "Installing php/composer" df_run_priv sudo dnf install -y php composer || df_fail "Failed to install php/composer"
run_step "Installing zenity" df_run_priv sudo dnf install -y zenity || df_fail "Failed to install zenity"

# Installing rclone
run_step "Installing rclone" df_run_priv sudo dnf install -y rclone || df_fail "Failed to install rclone"

# Rust toolchain + cargo + exiftool
run_step "Installing rust/cargo/exiftool" df_run_priv sudo dnf install -y rust cargo perl-Image-ExifTool || df_fail "Failed to install rust/cargo/exiftool"

# Install xdvdfs-cli via cargo
if command -v cargo >/dev/null 2>&1; then
  run_step "Installing xdvdfs-cli" df_run cargo install xdvdfs-cli || df_warn "xdvdfs-cli install via cargo failed/skipped"
else
  df_warn "cargo not found, skipping xdvdfs-cli install"
fi

# Python
python_runtime_packages_for_distro() {
  case "$1:$2" in
    rhel:8|rhel:8.*)
      printf '%s\n' "python2 python3 libssh-devel libgcrypt libgcrypt-devel tk-devel"
      ;;
    *)
      printf '%s\n' "python3 libssh-devel libgcrypt libgcrypt-devel tk-devel"
      ;;
  esac
}

if [ -r /etc/os-release ]; then
  # shellcheck source=/dev/null
  . /etc/os-release
fi
PYTHON_RUNTIME_PACKAGES=$(python_runtime_packages_for_distro "${ID:-}" "${VERSION_ID:-}")
# The package list is a space-separated set of dnf arguments.
# shellcheck disable=SC2086
run_step "Installing Python runtime/deps" df_run_priv sudo dnf install -y $PYTHON_RUNTIME_PACKAGES || df_fail "Failed to install Python runtime/deps"
run_step "Installing Python build deps" df_run_priv sudo dnf install -y bzip2-devel ncurses-devel libffi-devel readline-devel openssl-devel xz-devel libuuid-devel gdbm-libs libnsl2 || df_fail "Failed to install Python build deps"
run_step "Installing Python tooling" df_run_priv sudo dnf install -y python3-tmuxp python3-packaging python3-pip python3-virtualenv || df_fail "Failed to install Python tooling"

# PHP
# TODO(#267): dnf fails to resolve the transaction on Fedora CI; "No match for
# argument: cmake3" (Fedora ships `cmake`, not the RHEL `cmake3` name).
# Tolerated for now; the failure is still printed.
run_step "Installing PHP build dependencies" df_run_soft_priv sudo dnf install -y \
      bash \
      bison \
      bzip2 \
      bzip2-devel \
      curl \
      diffutils \
      findutils \
      gcc \
      libarchive \
      libcurl-devel \
      libicu-devel \
      libjpeg-turbo-devel \
      libmcrypt-devel \
      libpng-devel \
      libtidy-devel \
      libxml2-devel \
      libxslt-devel \
      openssl-devel \
      patch \
      pkgconf \
      readline-devel \
      sqlite-devel \
      zlib-devel \
      cmake3 || df_warn "PHP build dependencies install failed/skipped"

if command -v zenity >/dev/null 2>&1; then
  zenity --info --title="Setup Completed" --text="Please install dependencies into your home directory (Execute: dotfiles-post-setup)."
else
  df_ok "Setup Completed."
  df_info "Please install dependencies into your home directory (Execute: dotfiles-post-setup)."
fi

exit 0
