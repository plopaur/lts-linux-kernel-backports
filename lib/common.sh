# shellcheck shell=bash
# Common helpers: logging, paths, prerequisite checks.

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DOWNLOAD_DIR=${DOWNLOAD_DIR:-$ROOT_DIR/downloads}
BUILD_DIR=${BUILD_DIR:-$ROOT_DIR/build}
OUT_DIR=${OUT_DIR:-$ROOT_DIR/out}
CONFIG_DIR=$ROOT_DIR/configs
DISTRO_DIR=$ROOT_DIR/distros

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# List all distro names (basename of distros/*.conf).
list_distros() {
    local f
    for f in "$DISTRO_DIR"/*.conf; do
        [ -e "$f" ] || continue
        basename "$f" .conf
    done
}

# Load a distro definition into the current shell. Resets known vars first.
load_distro() {
    local name=$1 file=$DISTRO_DIR/$1.conf
    [ -f "$file" ] || die "unknown distro '$name' (available: $(list_distros | tr '\n' ' '))"
    PKG=deb LOCALVERSION="" CONFIG="" REQUIRED_OPTS=() DESCRIPTION=""
    # shellcheck source=/dev/null
    . "$file"
    CONFIG=${CONFIG:-$CONFIG_DIR/$name.config}
    case $CONFIG in /*) ;; *) CONFIG=$ROOT_DIR/$CONFIG ;; esac
    [ -f "$CONFIG" ] || die "config file '$CONFIG' for distro '$name' not found"
    LOCALVERSION=${LOCALVERSION:--${name%%-[0-9]*}}
}

# Check that build prerequisites exist. $1 = package format (deb|rpm).
check_prereqs() {
    local fmt=$1 missing=() cmd
    local cmds=(gcc make bc flex bison perl xz tar curl gpg rsync cpio)
    case $fmt in
        "") ;;
        deb) cmds+=(dpkg-deb dpkg-buildpackage) ;;
        rpm) cmds+=(rpmbuild) ;;
    esac
    for cmd in "${cmds[@]}"; do
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
    done
    # Header checks (libelf, openssl) via the compiler.
    echo '#include <gelf.h>'        | gcc -E -x c - >/dev/null 2>&1 || missing+=("libelf headers")
    echo '#include <openssl/evp.h>' | gcc -E -x c - >/dev/null 2>&1 || missing+=("openssl headers")
    if [ ${#missing[@]} -gt 0 ]; then
        warn "missing prerequisites: ${missing[*]}"
        warn "on Debian/Ubuntu: sudo apt install build-essential bc flex bison libelf-dev libssl-dev \\"
        warn "    dpkg-dev rsync cpio xz-utils curl gnupg kmod python3$( [ "$fmt" = rpm ] && echo ' rpm')"
        die "install the missing tools and retry"
    fi
}
