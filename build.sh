#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Download the latest kernel of an LTS series and package it for old distributions.
set -euo pipefail

. "$(dirname "$(readlink -f "$0")")/lib/common.sh"
. "$ROOT_DIR/lib/fetch.sh"
. "$ROOT_DIR/lib/config.sh"
. "$ROOT_DIR/lib/deb.sh"
. "$ROOT_DIR/lib/rpm.sh"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

  -s, --series X.Y      kernel series to track (default: ${SERIES:-6.12})
  -v, --version X.Y.Z   build this exact version instead of the latest of the series
  -d, --distro NAME     target distro, repeatable, or 'all' (default: all);
                        distros of the same variant are compiled only once
  -V, --variant NAME    build only this variant of the selected distros, repeatable
                        (default: every variant the distros list)
  -x, --extra NAME      also apply extras/NAME.config (e.g. binder) and add
                        -NAME to the kernel name; only for the variants the
                        extra names, the others are skipped
  -f, --format FMT      deb|rpm, overrides the variant's PKG setting
  -j, --jobs N          parallel make jobs (default: nproc)
  -r, --revision N      package revision, part of the kernel's name, e.g.
                        6.12.119-N-plopaur-lts-deb (default: 1)
      --no-verify       skip GPG signature verification
      --keep-build      keep build/<variant>/ after a successful build
      --config-only     stop after config + compatibility check (no compile)
      --print-version   only print the resolved kernel version and exit
      --print-variants  print the variants of the selected distros and exit
                        (tab-separated: variant, format, suffix, distros, title)
  -l, --list            list available distros
  -h, --help            this help

Distros:  $(list_distros | tr '\n' ' ')
Variants: $(list_variants | tr '\n' ' ')
Extras:   $(list_extras | tr '\n' ' ')
EOF
}

SERIES=${SERIES:-6.12}
VERSION=""
DISTROS=()
ONLY_VARIANTS=()
FORMAT=""
EXTRA=""
JOBS=$(nproc)
REVISION=1
VERIFY=1
KEEP_BUILD=0
PRINT_VERSION=0
PRINT_VARIANTS=0
CONFIG_ONLY=0

while [ $# -gt 0 ]; do
    case $1 in
        -s|--series)    SERIES=${2:?}; shift ;;
        -v|--version)   VERSION=${2:?}; shift ;;
        -d|--distro)    DISTROS+=("${2:?}"); shift ;;
        -V|--variant)   ONLY_VARIANTS+=("${2:?}"); shift ;;
        -x|--extra)     EXTRA=${2:?}; shift ;;
        -f|--format)    FORMAT=${2:?}; shift ;;
        -j|--jobs)      JOBS=${2:?}; shift ;;
        -r|--revision)  REVISION=${2:?}; shift ;;
        --no-verify)    VERIFY=0 ;;
        --keep-build)   KEEP_BUILD=1 ;;
        --config-only)  CONFIG_ONLY=1; KEEP_BUILD=1 ;;
        --print-version) PRINT_VERSION=1 ;;
        --print-variants) PRINT_VARIANTS=1 ;;
        -l|--list)      list_distros; exit 0 ;;
        -h|--help)      usage; exit 0 ;;
        *)              usage >&2; die "unknown option: $1" ;;
    esac
    shift
done

if [ ${#DISTROS[@]} -eq 0 ] || [ "${DISTROS[0]}" = all ]; then
    mapfile -t DISTROS < <(list_distros)
fi
for v in "${ONLY_VARIANTS[@]}"; do load_variant "$v"; done
# Group the distros by variant (validates them before the long download/build).
# A distro can list several variants (e.g. 64-bit and 32-bit).
VARIANTS=()
declare -A VARIANT_DISTROS=()
for d in "${DISTROS[@]}"; do
    load_distro "$d"
    for v in $VARIANT; do
        if [ ${#ONLY_VARIANTS[@]} -gt 0 ]; then
            case " ${ONLY_VARIANTS[*]} " in *" $v "*) ;; *) continue ;; esac
        fi
        case " ${VARIANT_DISTROS[$v]:-} " in *" $d "*) continue ;; esac
        [ -n "${VARIANT_DISTROS[$v]:-}" ] || VARIANTS+=("$v")
        VARIANT_DISTROS[$v]+="${VARIANT_DISTROS[$v]:+ }$d"
    done
done
[ ${#VARIANTS[@]} -gt 0 ] || die "none of the selected distros uses variant(s) ${ONLY_VARIANTS[*]}"

if [ -n "$EXTRA" ]; then
    extra_for=$(extra_variants "$EXTRA")
    kept=()
    for v in "${VARIANTS[@]}"; do
        case " $extra_for " in
            *" $v "*) kept+=("$v") ;;
            *) log "skipping variant $v: extra $EXTRA is only for: $extra_for" ;;
        esac
    done
    [ ${#kept[@]} -gt 0 ] || die "extra $EXTRA is only for variant(s) $extra_for, none of them selected"
    VARIANTS=("${kept[@]}")
fi

[[ $REVISION =~ ^[1-9][0-9]*$ ]] || die "the revision must be a number from 1: '$REVISION'"

if [ "$PRINT_VARIANTS" = 1 ]; then
    for v in "${VARIANTS[@]}"; do
        load_variant "$v"
        printf '%s\t%s\t%s\t%s\t%s\n' "$v" "${FORMAT:-$PKG}" "$LOCALVERSION" "${VARIANT_DISTROS[$v]}" "${TITLE:-$v}"
    done
    exit 0
fi

if [ -z "$VERSION" ]; then
    log "resolving latest $SERIES.x release"
    VERSION=$(resolve_latest "$SERIES")
fi
if [ "$PRINT_VERSION" = 1 ]; then
    echo "$VERSION"
    exit 0
fi
log "kernel version: $VERSION"

FORMATS=""
for v in "${VARIANTS[@]}"; do
    load_variant "$v"
    case " $FORMATS " in *" ${FORMAT:-$PKG} "*) ;; *) FORMATS+=" ${FORMAT:-$PKG}" ;; esac
    if [ -n "$CROSS_COMPILE" ] && ! command -v "${CROSS_COMPILE}gcc" >/dev/null; then
        die "variant $v needs ${CROSS_COMPILE}gcc (Debian/Ubuntu: sudo apt install gcc-${CROSS_COMPILE%-}; for linux-headers also libc6-dev:$KARCH libssl-dev:$KARCH zlib1g-dev:$KARCH libzstd-dev:$KARCH after dpkg --add-architecture $KARCH)"
    fi
    # linux-headers rebuilds its host programs (modpost, sign-file, ...) with
    # the cross compiler, statically linked; find out now instead of at the
    # end of the build.
    if [ -n "$CROSS_COMPILE" ] && [ "$CONFIG_ONLY" != 1 ] &&
       ! static_link_ok "${CROSS_COMPILE}gcc" libcrypto; then
        die "variant $v: ${CROSS_COMPILE}gcc cannot link a static program against libcrypto (Debian/Ubuntu: sudo dpkg --add-architecture $KARCH && sudo apt install pkgconf libc6-dev:$KARCH libssl-dev:$KARCH zlib1g-dev:$KARCH libzstd-dev:$KARCH; Ubuntu 26.04 and later also libjitterentropy3-dev:$KARCH)"
    fi
done

if [ "$CONFIG_ONLY" = 1 ]; then
    check_prereqs ""
else
    for fmt in $FORMATS; do check_prereqs "$fmt"; done
fi
fetch_kernel "$VERSION" "$VERIFY"

for v in "${VARIANTS[@]}"; do
    load_variant "$v"
    fmt=${FORMAT:-$PKG} lv=$LOCALVERSION cfg=$CONFIG
    log "=== $v: linux $(kernel_release "$VERSION" "$REVISION" "$lv" "$fmt") ($fmt, $KARCH) for ${VARIANT_DISTROS[$v]} ==="
    # Every make call below (also those inside dpkg-buildpackage and rpmbuild)
    # builds for this architecture with this compiler.
    export ARCH=$KARCH CROSS_COMPILE
    use_baseline_gcc "${CROSS_COMPILE}gcc" "$MARCH"
    src=$(extract_kernel "$VERSION" "$v")
    apply_patches "$src"
    apply_config "$src" "$cfg"
    [ -z "$EXTRA" ] || apply_extra "$src" "$EXTRA_DIR/$EXTRA.config"
    for d in ${VARIANT_DISTROS[$v]}; do
        load_distro "$d"
        log "checking compatibility options for $d"
        check_required "$src" "${REQUIRED_OPTS[@]}"
    done
    if [ "$CONFIG_ONLY" = 1 ]; then
        log "config ready in ${src#"$ROOT_DIR"/}/.config"
        continue
    fi
    case $fmt in
        deb) build_deb "$src" "$VERSION" "$lv" "$JOBS" "$OUT_DIR/$v" "$REVISION" ;;
        rpm) build_rpm "$src" "$VERSION" "$lv" "$JOBS" "$OUT_DIR/$v" "$REVISION" ;;
        *)   die "unknown package format '$fmt'" ;;
    esac
    [ "$KEEP_BUILD" = 1 ] || rm -rf "${BUILD_DIR:?}/$v"
done

log "done. packages are in ${OUT_DIR#"$ROOT_DIR"/}/"
