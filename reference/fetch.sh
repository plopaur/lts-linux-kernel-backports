#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Download the kernels the distributions ship themselves (reference/sources.tsv)
# and keep their config and module list as reference:
#   reference/<distro>/<arch>/config-<kernel release>
#   reference/<distro>/<arch>/modules-<kernel release>.txt
# Every package is checked against reference/SHA256SUMS; a package not listed
# there yet is added to it. Packages are deleted once read.
#
# Usage: reference/fetch.sh [distro...]   (default: every distro in sources.tsv)
set -euo pipefail

. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
REF_DIR=$ROOT_DIR/reference
SOURCES=$REF_DIR/sources.tsv
SUMS=$REF_DIR/SHA256SUMS

for t in curl sha256sum dpkg-deb rpm2cpio cpio; do
    command -v "$t" >/dev/null || die "missing tool: $t"
done

work=$(mktemp -d "${TMPDIR:-/tmp}/ref-fetch.XXXXXX")
trap 'rm -rf "$work"' EXIT
touch "$SUMS"

# list_pkg <file>: paths in a .deb or .rpm, without leading "./" or "/"
list_pkg() {
    case $1 in
        *.deb) dpkg-deb --fsys-tarfile "$1" | tar -t ;;
        *.rpm) rpm2cpio "$1" | cpio -t --quiet ;;
    esac | sed 's|^\./||; s|^/||'
}

# extract_file <pkg> <path> <dest>
extract_file() {
    case $1 in
        *.deb) dpkg-deb --fsys-tarfile "$1" | tar -xO "./$2" > "$3" 2>/dev/null \
                   || dpkg-deb --fsys-tarfile "$1" | tar -xO "$2" > "$3" ;;
        *.rpm) rpm2cpio "$1" | cpio -i --quiet --to-stdout "./$2" > "$3" ;;
    esac
}

# fetch <url>: download into $work, check or record its SHA-256, print the path
fetch() {
    local url=$1 f sum known
    f=$work/${url##*/}
    curl -fsSL --retry 3 -o "$f" "$url" || die "download failed: $url"
    sum=$(sha256sum "$f" | cut -d' ' -f1)
    known=$(awk -v u="$url" '$2 == u {print $1}' "$SUMS")
    if [ -z "$known" ]; then
        printf '%s  %s\n' "$sum" "$url" >> "$SUMS"
    elif [ "$known" != "$sum" ]; then
        die "checksum mismatch for $url"
    fi
    printf '%s\n' "$f"
}

want=("$@")
# One kernel = all lines with the same distro, arch and kernel version.
grep -v '^#' "$SOURCES" | cut -f1-3 | awk '!seen[$0]++' | while IFS=$'\t' read -r distro arch kver; do
    if [ ${#want[@]} -gt 0 ] && [[ " ${want[*]} " != *" $distro "* ]]; then continue; fi
    log "$distro $arch $kver"
    dir=$REF_DIR/$distro/$arch
    mkdir -p "$dir"
    : > "$work/modules"
    krel="" config=""
    while IFS=$'\t' read -r _ _ _ url; do
        pkg=$(fetch "$url")
        list_pkg "$pkg" > "$work/list"
        # The config: /boot/config-<release> (deb, older rpm) or
        # lib/modules/<release>/config (RHEL 8 and later).
        c=$(grep -m1 -E '^boot/config-[^/]+$|^(usr/)?lib/modules/[^/]+/config$' "$work/list" || true)
        if [ -n "$c" ] && [ -z "$config" ]; then
            config=$c
            case $c in
                boot/config-*) krel=${c#boot/config-} ;;
                *) krel=${c%/config}; krel=${krel##*/} ;;
            esac
            extract_file "$pkg" "$c" "$work/config"
        fi
        # Modules, relative to lib/modules/<release>/, without compression suffix.
        sed -nE 's#^(usr/)?lib/modules/[^/]+/(.*\.ko)(\.(xz|gz|zst))?$#\2#p' "$work/list" >> "$work/modules"
        rm -f "$pkg"
    done < <(grep -v '^#' "$SOURCES" | awk -F'\t' -v d="$distro" -v a="$arch" -v k="$kver" \
                 '$1 == d && $2 == a && $3 == k')
    [ -n "$krel" ] || die "$distro $arch $kver: no kernel config found in its packages"
    cp "$work/config" "$dir/config-$krel"
    LC_ALL=C sort -u "$work/modules" > "$dir/modules-$krel.txt"
    log "  config-$krel, $(wc -l < "$dir/modules-$krel.txt") modules"
done
LC_ALL=C sort -k2 -o "$SUMS" "$SUMS"
