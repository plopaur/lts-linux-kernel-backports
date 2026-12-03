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
  -d, --distro NAME     target distro, repeatable, or 'all' (default: all)
  -f, --format FMT      deb|rpm, overrides the distro's PKG setting
  -j, --jobs N          parallel make jobs (default: nproc)
  -r, --revision N      package revision, e.g. 6.12.119-N (default: 1)
      --no-verify       skip GPG signature verification
      --save-config     write the resolved .config back to configs/<distro>.config
      --keep-build      keep build/<distro>/ after a successful build
      --config-only     stop after config + compatibility check (no compile)
      --print-version   only print the resolved kernel version and exit
  -l, --list            list available distros
  -h, --help            this help

Distros: $(list_distros | tr '\n' ' ')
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
        -l|--list)      list_distros; exit 0 ;;
        -h|--help)      usage; exit 0 ;;
        *)              usage >&2; die "unknown option: $1" ;;
    esac
    shift
done

if [ -z "$VERSION" ]; then
    log "resolving latest $SERIES.x release"
    VERSION=$(resolve_latest "$SERIES")
fi
if [ "$PRINT_VERSION" = 1 ]; then
    echo "$VERSION"
    exit 0
fi
log "kernel version: $VERSION"

if [ ${#DISTROS[@]} -eq 0 ] || [ "${DISTROS[0]}" = all ]; then
    mapfile -t DISTROS < <(list_distros)
fi
# Validate all distros before the long download/build and collect package formats.
FORMATS=""
for d in "${DISTROS[@]}"; do
    load_distro "$d"
    case " $FORMATS " in *" ${FORMAT:-$PKG} "*) ;; *) FORMATS+=" ${FORMAT:-$PKG}" ;; esac
done

if [ "$CONFIG_ONLY" = 1 ]; then
    check_prereqs ""
else
    for fmt in $FORMATS; do check_prereqs "$fmt"; done
fi
fetch_kernel "$VERSION" "$VERIFY"

for d in "${DISTROS[@]}"; do
    load_distro "$d"
    fmt=${FORMAT:-$PKG}
    log "=== $d: linux $VERSION$LOCALVERSION ($fmt) ==="
    src=$(extract_kernel "$VERSION" "$d")
    apply_config "$src" "$CONFIG"
    check_required "$src" "${REQUIRED_OPTS[@]}"
    [ "$SAVE_CONFIG" = 1 ] && save_config "$src" "$CONFIG"
    if [ "$CONFIG_ONLY" = 1 ]; then
        log "config ready in ${src#"$ROOT_DIR"/}/.config"
        continue
    fi
    case $fmt in
        deb) build_deb "$src" "$VERSION" "$LOCALVERSION" "$JOBS" "$OUT_DIR/$d" "$REVISION" ;;
        rpm) build_rpm "$src" "$VERSION" "$LOCALVERSION" "$JOBS" "$OUT_DIR/$d" "$REVISION" ;;
        *)   die "unknown package format '$fmt'" ;;
    esac
    [ "$KEEP_BUILD" = 1 ] || rm -rf "${BUILD_DIR:?}/$d"
done

log "done. packages are in ${OUT_DIR#"$ROOT_DIR"/}/"
