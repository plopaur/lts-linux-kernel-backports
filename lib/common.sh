# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Common helpers: logging, paths, prerequisite checks.

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DOWNLOAD_DIR=${DOWNLOAD_DIR:-$ROOT_DIR/downloads}
BUILD_DIR=${BUILD_DIR:-$ROOT_DIR/build}
OUT_DIR=${OUT_DIR:-$ROOT_DIR/out}
CONFIG_DIR=$ROOT_DIR/configs
DISTRO_DIR=$ROOT_DIR/distros
VARIANT_DIR=$ROOT_DIR/variants
EXTRA_DIR=$ROOT_DIR/extras
PATCH_DIR=$ROOT_DIR/patches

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

# Load a distro definition: VARIANT (one or more build variants, space-separated)
# and REQUIRED_OPTS. Does not load the variants themselves.
load_distro() {
    local name=$1 file=$DISTRO_DIR/$1.conf v
    [ -f "$file" ] || die "unknown distro '$name' (available: $(list_distros | tr '\n' ' '))"
    VARIANT="" REQUIRED_OPTS=()
    # shellcheck source=/dev/null
    . "$file"
    [ -n "$VARIANT" ] || die "distro '$name' sets no VARIANT"
    for v in $VARIANT; do
        [ -f "$VARIANT_DIR/$v.conf" ] || die "distro '$name': unknown variant '$v' (available: $(list_variants | tr '\n' ' '))"
    done
}

# Load a build variant (PKG, LOCALVERSION, CONFIG, KARCH, CROSS_COMPILE, MARCH,
# IGNORE_OPTS). All distros of one variant share a single kernel build and the
# same packages.
load_variant() {
    local name=$1 file=$VARIANT_DIR/$1.conf
    [ -f "$file" ] || die "unknown variant '$name' (available: $(list_variants | tr '\n' ' '))"
    PKG=deb LOCALVERSION="" CONFIG="" TITLE=""
    KARCH=x86_64 CROSS_COMPILE="" MARCH=x86-64 IGNORE_OPTS=()
    # shellcheck source=/dev/null
    . "$file"
    [ -n "$LOCALVERSION" ] || die "variant '$name' sets no LOCALVERSION"
    # An extra (extras/<name>.config, build.sh -x) gets a kernel name of its own.
    [ -z "${EXTRA:-}" ] || LOCALVERSION+="-$EXTRA"
    CONFIG=${CONFIG:-$CONFIG_DIR/$name.config}
    case $CONFIG in /*) ;; *) CONFIG=$ROOT_DIR/$CONFIG ;; esac
    [ -f "$CONFIG" ] || die "config file '$CONFIG' for variant '$name' not found"
}

# Names. The revision is part of the kernel release (uname -r), so that every
# revision is a kernel of its own and can be installed next to the others, e.g.
# 6.12.123-3-plopaur-lts-deb. <suffix> is the variant's LOCALVERSION.
# For rpm 6.12.123-3.plopaur-lts-el, with a dot like Red Hat's 5.14.0-775.el9: their
# microcode_ctl wants a number between the first "-" and the next ".", else it
# keeps the Intel microcode out of the initramfs.
# kernel_release <version> <revision> <suffix> <deb|rpm>
kernel_release() {
    case $4 in
        rpm) printf '%s-%s.%s\n' "$1" "$2" "${3#-}" ;;
        *)   printf '%s-%s%s\n' "$1" "$2" "$3" ;;
    esac
}

# kernel_series <version>: 6.12.123 -> 6.12
kernel_series() { cut -d. -f1,2 <<<"$1"; }

# meta_name <image|headers> <version> <suffix>: the deb that depends on the
# newest kernel of the series. The series is at the end: linux-image-<digit>...
# is what apt and the scripts here take for a kernel.
meta_name() { printf 'linux-%s%s-%s\n' "$1" "$3" "$(kernel_series "$2")"; }

# rpm_name <version> <suffix>: kernel6.12-plopaur-lts-el. Not just "kernel", see
# patch_spec_name in lib/rpm.sh.
rpm_name() { printf 'kernel%s%s\n' "$(kernel_series "$1")" "$2"; }

# List all extra names (basename of extras/*.config).
list_extras() {
    local f
    for f in "$EXTRA_DIR"/*.config; do
        [ -e "$f" ] || continue
        basename "$f" .config
    done
}

# extra_variants <extra>: the variants an extra is meant for (its "# Variants:" line).
extra_variants() {
    local file=$EXTRA_DIR/$1.config
    [ -f "$file" ] || die "unknown extra '$1' (available: $(list_extras | tr '\n' ' '))"
    sed -n 's/^# Variants: *//p' "$file"
}

# use_baseline_gcc <compiler> <march>
# Make every call of <compiler> (gcc, or a cross gcc such as i686-linux-gnu-gcc)
# build for the baseline CPU <march> (x86-64 or i686).
# With CONFIG_GENERIC_CPU the kernel passes only -mtune=generic, never -march, so
# the compiler's default -march decides which CPUs can boot the result. A
# compiler that defaults to x86-64-v3 (as on GitHub's ubuntu-latest runner,
# Dec 2026) produces a kernel that resets right at boot on CPUs without
# AVX2/BMI2 (before Intel Haswell). A gcc wrapper first in PATH also covers the
# boot decompressor and the make calls inside dpkg-buildpackage and rpmbuild,
# which KCFLAGS would not reach.
use_baseline_gcc() {
    local cc=$1 march=$2 dir=$BUILD_DIR/.toolchain real default above
    real=$(PATH=${PATH//"$dir:"/} command -v "$cc") || die "$cc not found"
    default=$("$real" -Q --help=target 2>/dev/null | awk '$1 == "-march=" && !m { m = $2 } END { print m }')
    mkdir -p "$dir"
    printf '#!/bin/sh\nexec %s -march=%s "$@"\n' "$real" "$march" > "$dir/$cc"
    chmod +x "$dir/$cc"
    case ":$PATH:" in *":$dir:"*) ;; *) PATH=$dir:$PATH; export PATH ;; esac
    # Anything above the baseline must be off now: SSE3 and newer for x86-64,
    # also MMX/SSE/SSE2 for i686.
    above='SSE3|SSSE3|SSE4_1|SSE4_2|POPCNT|AVX|AVX2|BMI|BMI2|MOVBE'
    [ "$march" = i686 ] && above="MMX|SSE|SSE2|$above"
    if grep -qE "^#define __($above)__ " <<<"$("$cc" -dM -E -x c - </dev/null)"; then
        die "$cc still targets a CPU above $march; refusing to build"
    fi
    log "compiler: $("$real" --version | head -n1); default -march=${default:-unknown}, building for -march=$march"
}

# Check that build prerequisites exist. $1 = package format (deb|rpm).
# Make arguments for the package builds: link every host program statically
# (fixdep, modpost, sign-file, objtool, ...). The linux-headers / kernel-devel
# packages ship these programs; static ones also run on targets whose glibc is
# older than the build host's.
STATIC_HOSTPROGS=(HOSTLDFLAGS=-static "HOSTPKG_CONFIG=pkg-config --static")

# static_link_ok <cc> <pkg-config modules...>: can <cc> link a static program
# against these libraries?
static_link_ok() {
    local cc=$1; shift
    printf '#include <stdio.h>\nint main(void){return 0;}\n' |
        "$cc" -x c - -static -o /dev/null $(pkg-config --static --libs "$@" 2>/dev/null) 2>/dev/null
}

check_prereqs() {
    local fmt=$1 missing=() cmd
    local cmds=(gcc make patch bc flex bison perl gawk xz zstd tar curl gpg rsync cpio pkg-config)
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
    # Static libraries for the host programs (sign-file: libcrypto, objtool: libelf).
    if [ -n "$fmt" ] && command -v pkg-config >/dev/null; then
        static_link_ok gcc libcrypto libelf || missing+=("static libcrypto/libelf (see pkg-config --static --libs libcrypto libelf)")
    fi
    if [ ${#missing[@]} -gt 0 ]; then
        warn "missing prerequisites: ${missing[*]}"
        warn "on Debian/Ubuntu: sudo apt install build-essential bc flex bison libelf-dev libssl-dev \\"
        warn "    zlib1g-dev libzstd-dev pkgconf dpkg-dev rsync cpio xz-utils curl gnupg kmod python3 gawk zstd$( [ "$fmt" = rpm ] && echo ' rpm')"
        warn "    (Ubuntu 26.04 and later also libjitterentropy3-dev)"
        die "install the missing tools and retry"
    fi
}
