# shellcheck shell=bash
# Common helpers: logging, paths, prerequisite checks.

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DOWNLOAD_DIR=${DOWNLOAD_DIR:-$ROOT_DIR/downloads}
BUILD_DIR=${BUILD_DIR:-$ROOT_DIR/build}
OUT_DIR=${OUT_DIR:-$ROOT_DIR/out}
CONFIG_DIR=$ROOT_DIR/configs
DISTRO_DIR=$ROOT_DIR/distros
VARIANT_DIR=$ROOT_DIR/variants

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

# List all build variant names (basename of variants/*.conf).
list_variants() {
    local f
    for f in "$VARIANT_DIR"/*.conf; do
        [ -e "$f" ] || continue
        basename "$f" .conf
    done
}

# Load a distro definition (VARIANT, REQUIRED_OPTS) and then its variant.
load_distro() {
    local name=$1 file=$DISTRO_DIR/$1.conf
    [ -f "$file" ] || die "unknown distro '$name' (available: $(list_distros | tr '\n' ' '))"
    VARIANT="" REQUIRED_OPTS=()
    # shellcheck source=/dev/null
    . "$file"
    [ -n "$VARIANT" ] || die "distro '$name' sets no VARIANT"
    load_variant "$VARIANT"
}

# Load a build variant (PKG, LOCALVERSION, CONFIG). All distros of one variant
# share a single kernel build and the same packages.
load_variant() {
    local name=$1 file=$VARIANT_DIR/$1.conf
    [ -f "$file" ] || die "unknown variant '$name' (available: $(list_variants | tr '\n' ' '))"
    PKG=deb LOCALVERSION="" CONFIG=""
    # shellcheck source=/dev/null
    . "$file"
    [ -n "$LOCALVERSION" ] || die "variant '$name' sets no LOCALVERSION"
    CONFIG=${CONFIG:-$CONFIG_DIR/$name.config}
    case $CONFIG in /*) ;; *) CONFIG=$ROOT_DIR/$CONFIG ;; esac
    [ -f "$CONFIG" ] || die "config file '$CONFIG' for variant '$name' not found"
}

# Make every gcc call build for the baseline x86-64 CPU.
# With CONFIG_GENERIC_CPU the kernel passes only -mtune=generic, never -march, so
# the compiler's default -march decides which CPUs can boot the result. A
# compiler that defaults to x86-64-v3 (as on GitHub's ubuntu-latest runner,
# Dec 2026) produces a kernel that resets right at boot on CPUs without
# AVX2/BMI2 (before Intel Haswell). A gcc wrapper first in PATH also covers the
# boot decompressor and the make calls inside dpkg-buildpackage and rpmbuild,
# which KCFLAGS would not reach.
use_baseline_gcc() {
    local real dir=$BUILD_DIR/.toolchain default
    real=$(command -v gcc) || die "gcc not found"
    default=$("$real" -Q --help=target 2>/dev/null | awk '$1 == "-march=" { print $2; exit }')
    mkdir -p "$dir"
    printf '#!/bin/sh\nexec %s -march=x86-64 "$@"\n' "$real" > "$dir/gcc"
    chmod +x "$dir/gcc"
    PATH=$dir:$PATH
    export PATH
    # Anything above baseline x86-64 (SSE3 and newer) must be off now.
    if echo | gcc -dM -E -x c - | grep -qE '^#define __(SSE3|SSSE3|SSE4_1|SSE4_2|POPCNT|AVX|AVX2|BMI|BMI2|MOVBE)__ '; then
        die "gcc still targets a CPU above baseline x86-64; refusing to build"
    fi
    log "compiler: $("$real" --version | head -n1); default -march=${default:-unknown}, building for -march=x86-64"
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
