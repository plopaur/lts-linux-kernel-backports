# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Resolve the latest kernel of a series, download and verify it.

RELEASES_URL=https://www.kernel.org/releases.json
CDN_URL=https://cdn.kernel.org/pub/linux/kernel

# Print the newest released version X.Y.Z of series X.Y.
resolve_latest() {
    local series=$1 json ver major
    if json=$(curl -fsSL "$RELEASES_URL" 2>/dev/null); then
        ver=$(printf '%s' "$json" | python3 -I -c '
import json, sys
series = sys.argv[1]
rels = json.load(sys.stdin)["releases"]
c = [r["version"] for r in rels
     if r["moniker"] in ("longterm", "stable")
     and (r["version"] == series or r["version"].startswith(series + "."))]
key = lambda v: [int(x) for x in v.split(".")]
print(max(c, key=key) if c else "")
' "$series")
    fi
    if [ -z "${ver:-}" ]; then
        # releases.json only lists active series; fall back to the CDN index.
        major=${series%%.*}
        ver=$(curl -fsSL "$CDN_URL/v$major.x/" \
            | grep -oE "linux-${series//./\\.}(\.[0-9]+)?\.tar\.xz" \
            | sed 's/^linux-//; s/\.tar\.xz$//' | sort -uV | tail -n1)
    fi
    [ -n "$ver" ] || die "could not find any release for series $series"
    printf '%s\n' "$ver"
}

# Download linux-$1.tar.xz (+ .tar.sign) into DOWNLOAD_DIR, verify if $2=1.
fetch_kernel() {
    local ver=$1 verify=$2 major=${1%%.*}
    local base=$CDN_URL/v$major.x/linux-$ver
    local tarball=$DOWNLOAD_DIR/linux-$ver.tar.xz sig=$DOWNLOAD_DIR/linux-$ver.tar.sign
    mkdir -p "$DOWNLOAD_DIR"
    # --retry alone does not repeat after "connection reset by peer"
    local retry=(--retry 5 --retry-all-errors)
    if [ ! -s "$tarball" ]; then
        log "downloading linux-$ver.tar.xz"
        curl -fL "${retry[@]}" -o "$tarball.part" "$base.tar.xz" && mv "$tarball.part" "$tarball" \
            || die "download of $base.tar.xz failed"
    fi
    if [ "$verify" = 1 ]; then
        [ -s "$sig" ] || curl -fsSL "${retry[@]}" -o "$sig" "$base.tar.sign" \
            || die "download of $base.tar.sign failed"
        verify_kernel "$tarball" "$sig"
    else
        warn "skipping signature verification"
    fi
}

# Primary key fingerprints of the kernel.org release signers, as published on
# https://www.kernel.org/signature.html (Linus Torvalds, Greg Kroah-Hartman).
# A signature counts only if it was made by one of these keys, whatever else
# is in the keyring. KERNEL_SIGNING_KEYS (space-separated) overrides the list.
KERNEL_SIGNING_KEYS=${KERNEL_SIGNING_KEYS:-"ABAF11C65A2970B130ABE3C479BE3E4300411886 647F28654894E3BD457199BE38DBBDC86092693E"}

# The public keys themselves come with the repository (exported from WKD,
# primary fingerprints checked against the list above), so a build does not
# depend on WKD lookups, which sometimes time out on CI runners.
KERNEL_KEYS_FILE=${KERNEL_KEYS_FILE:-$ROOT_DIR/keys/kernel.org.asc}

# Fetch the current kernel.org keys via WKD (fallback for keys the file lacks).
locate_keys_wkd() {
    local try
    for try in 1 2 3 4 5; do
        log "importing kernel.org release keys via WKD (attempt $try of 5)"
        gpg --auto-key-locate clear,wkd --locate-keys torvalds@kernel.org gregkh@kernel.org \
            >/dev/null && return 0
        [ "$try" = 5 ] || sleep $((try * 10))
    done
    warn "could not fetch the kernel.org release keys via WKD"
    return 1
}

# Print gpg's status lines for the signature $2 of the tarball $1.
gpg_verify() {
    xz -dc "$1" | LC_ALL=C gpg --batch --status-fd 1 --verify "$2" - 2>/dev/null || true
}

verify_kernel() {
    local tarball=$1 sig=$2 status fpr
    # shellcheck disable=SC2086
    if ! gpg --batch --list-keys $KERNEL_SIGNING_KEYS >/dev/null 2>&1; then
        log "importing kernel.org release keys from ${KERNEL_KEYS_FILE#"$ROOT_DIR"/}"
        gpg --batch --quiet --import "$KERNEL_KEYS_FILE" \
            || die "could not import $KERNEL_KEYS_FILE (use --no-verify to skip)"
    fi
    log "verifying signature of $(basename "$tarball")"
    status=$(gpg_verify "$tarball" "$sig")
    # Signed by a key the keyring lacks, or one that has expired or been revoked
    # since keys/kernel.org.asc was exported: refresh via WKD and try once more.
    if grep -qE '^\[GNUPG:\] (ERRSIG|NO_PUBKEY|EXPKEYSIG|REVKEYSIG) ' <<<"$status" &&
       locate_keys_wkd; then
        status=$(gpg_verify "$tarball" "$sig")
    fi
    # VALIDSIG <fpr> <date> <timestamp> <expire> <version> <reserved> <pubkey-algo>
    #          <hash-algo> <class> <primary-key-fpr>: the last field names the key.
    fpr=$(sed -n 's/^\[GNUPG:\] VALIDSIG .* \([0-9A-F]\{40\}\)$/\1/p' <<<"$status" | head -n1)
    if [ -z "$fpr" ] || ! grep -q '^\[GNUPG:\] GOODSIG' <<<"$status"; then
        die "signature verification FAILED for $tarball"
    fi
    case " $KERNEL_SIGNING_KEYS " in
        *" $fpr "*) ;;
        *) die "$tarball is signed by key $fpr, which is not a kernel.org release key" ;;
    esac
    log "good signature from $(sed -n 's/^\[GNUPG:\] GOODSIG [0-9A-F]* //p' <<<"$status") ($fpr)"
}

# Extract into BUILD_DIR/<name>/ (name = build variant) and print the source path.
extract_kernel() {
    local ver=$1 name=$2 dest=$BUILD_DIR/$2
    rm -rf "$dest"
    mkdir -p "$dest"
    log "extracting linux-$ver into build/$name/"
    tar -xf "$DOWNLOAD_DIR/linux-$ver.tar.xz" -C "$dest"
    printf '%s\n' "$dest/linux-$ver"
}

# apply_patches <srcdir>
# Apply patches/*.patch. Moved lines are fine, but the lines around a change must
# be the same (no fuzz): rather no build than a security check in the wrong place.
apply_patches() {
    local src=$1 p
    for p in "$PATCH_DIR"/*.patch; do
        [ -e "$p" ] || continue
        log "applying patch $(basename "$p")"
        patch -d "$src" -p1 --fuzz=0 --forward --batch --no-backup-if-mismatch < "$p" >&2 \
            || die "$p does not apply to $(basename "$src"); update it (see docs/BUILDING.md, Patches)"
    done
}
