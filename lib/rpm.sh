# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Build RPM packages (kernel, kernel-devel) for old RPM-based distros.

# build_rpm <srcdir> <version> <localversion> <jobs> <outdir> <revision>
build_rpm() {
    local src=$1 ver=$2 lv=$3 jobs=$4 out=$5 rev=$6 f
    command -v rpmbuild >/dev/null || die "rpmbuild not found (sudo apt install rpm)"
    log "building .rpm packages for $ver$lv with $jobs jobs"
    # The rpm release is taken from .version + 1 (scripts/build-version).
    echo $((rev - 1)) > "$src/.version"
    # Make old rpm (4.11 on CentOS 7) able to install the result:
    #  - rpm v4 package format (rpm >= 6 writes v6 by default)
    #  - gzip payload instead of zstd/xz
    #  - sha256 file digests
    make -C "$src" -j"$jobs" binrpm-pkg "${STATIC_HOSTPROGS[@]}" \
        LOCALVERSION="$lv" \
        RPMOPTS="--define '_rpmformat 4' \
--define '_binary_payload w9.gzdio' --define '_source_payload w9.gzdio' \
--define '_binary_filedigest_algorithm 8' --define '_source_filedigest_algorithm 8'"
    mkdir -p "$out"
    for f in "$src"/rpmbuild/RPMS/*/*.rpm; do
        [ -e "$f" ] || die "no rpm packages produced"
        # kernel-headers (headers for user programs) is not shipped: it
        # obsoletes the distribution's own, which glibc-headers is built against.
        case $f in */kernel-headers-*.rpm) rm -f "$f"; continue ;; esac
        mv -f "$f" "$out/"
    done
    if command -v rpm >/dev/null; then
        for f in "$out"/kernel-*"${ver}"*.rpm; do
            [ "$(rpm -qp --qf '%{PAYLOADCOMPRESSOR}' "$f" 2>/dev/null)" = gzip ] \
                || die "$f does not have a gzip payload"
        done
    fi
    log "packages in ${out#"$ROOT_DIR"/}:"
    ls -1 "$out"/*.rpm >&2
}
