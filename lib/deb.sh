# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Build Debian packages (linux-image, linux-headers).

# build_deb <srcdir> <version> <localversion> <jobs> <outdir> <revision>
build_deb() {
    local src=$1 ver=$2 lv=$3 jobs=$4 out=$5 rev=$6
    local parent f
    parent=$(dirname "$src")
    log "building .deb packages for $ver$lv with $jobs jobs"
    # gzip-compressed members: old dpkg (wheezy 1.16, trusty 1.17) can't read zstd.
    make -C "$src" -j"$jobs" bindeb-pkg "${STATIC_HOSTPROGS[@]}" \
        LOCALVERSION="$lv" KDEB_COMPRESS=gzip \
        KDEB_PKGVERSION="$ver-$rev"
    mkdir -p "$out"
    for f in "$parent"/*.deb "$parent"/*.buildinfo "$parent"/*.changes; do
        [ -e "$f" ] || continue
        # linux-libc-dev (headers for user programs) is not shipped: it would
        # replace the distribution's own, which its programs are built against.
        case $f in */linux-libc-dev_*.deb) rm -f "$f"; continue ;; esac
        mv -f "$f" "$out/"
    done
    for f in "$out"/linux-image-"$ver$lv"_*.deb; do
        [ -e "$f" ] || die "no linux-image package produced"
        if ar t "$f" | grep -qvE '^(debian-binary|control\.tar\.gz|data\.tar\.gz)$'; then
            die "$f has non-gzip members: $(ar t "$f" | tr '\n' ' ')"
        fi
    done
    log "packages in ${out#"$ROOT_DIR"/}:"
    ls -1 "$out"/*"$ver"*.deb >&2
}
