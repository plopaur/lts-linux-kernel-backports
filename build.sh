#!/usr/bin/env bash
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
  -f, --format FMT      deb|rpm, overrides the variant's PKG setting
  -j, --jobs N          parallel make jobs (default: nproc)
  -r, --revision N      package revision, e.g. 6.12.119-N (default: 1)
      --no-verify       skip GPG signature verification
      --save-config     write the resolved .config back to configs/<distro>.config
      --keep-build      keep build/<distro>/ after a successful build
      --config-only     stop after config + compatibility check (no compile)
      --print-version   only print the resolved kernel version and exit
      --print-variants  print the variants of the selected distros and exit
                        (tab-separated: variant, format, suffix, distros)
  -l, --list            list available distros
  -h, --help            this help

Distros:  $(list_distros | tr '\n' ' ')
Variants: $(list_variants | tr '\n' ' ')
EOF
}

SERIES=${SERIES:-6.12}
VERSION=""
DISTROS=()
FORMAT=""
JOBS=$(nproc)
REVISION=1
VERIFY=1
SAVE_CONFIG=0
KEEP_BUILD=0
PRINT_VERSION=0
PRINT_VARIANTS=0
CONFIG_ONLY=0

while [ $# -gt 0 ]; do
    case $1 in
        -s|--series)    SERIES=${2:?}; shift ;;
        -v|--version)   VERSION=${2:?}; shift ;;
        -d|--distro)    DISTROS+=("${2:?}"); shift ;;
        -f|--format)    FORMAT=${2:?}; shift ;;
        -j|--jobs)      JOBS=${2:?}; shift ;;
        -r|--revision)  REVISION=${2:?}; shift ;;
        --no-verify)    VERIFY=0 ;;
        --save-config)  SAVE_CONFIG=1 ;;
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
# Group the distros by variant (validates them before the long download/build).
VARIANTS=()
declare -A VARIANT_DISTROS=()
for d in "${DISTROS[@]}"; do
    load_distro "$d"
    case " ${VARIANT_DISTROS[$VARIANT]:-} " in *" $d "*) continue ;; esac
    [ -n "${VARIANT_DISTROS[$VARIANT]:-}" ] || VARIANTS+=("$VARIANT")
    VARIANT_DISTROS[$VARIANT]+="${VARIANT_DISTROS[$VARIANT]:+ }$d"
done

if [ "$PRINT_VARIANTS" = 1 ]; then
    for v in "${VARIANTS[@]}"; do
        load_variant "$v"
        printf '%s\t%s\t%s\t%s\n' "$v" "${FORMAT:-$PKG}" "$LOCALVERSION" "${VARIANT_DISTROS[$v]}"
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
done

if [ "$CONFIG_ONLY" = 1 ]; then
    check_prereqs ""
else
    for fmt in $FORMATS; do check_prereqs "$fmt"; done
fi
fetch_kernel "$VERSION" "$VERIFY"
use_baseline_gcc

for v in "${VARIANTS[@]}"; do
    load_variant "$v"
    fmt=${FORMAT:-$PKG} lv=$LOCALVERSION cfg=$CONFIG
    log "=== $v: linux $VERSION$lv ($fmt) for ${VARIANT_DISTROS[$v]} ==="
    src=$(extract_kernel "$VERSION" "$v")
    apply_config "$src" "$cfg"
    for d in ${VARIANT_DISTROS[$v]}; do
        load_distro "$d"
        log "checking compatibility options for $d"
        check_required "$src" "${REQUIRED_OPTS[@]}"
    done
    [ "$SAVE_CONFIG" = 1 ] && save_config "$src" "$cfg"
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
