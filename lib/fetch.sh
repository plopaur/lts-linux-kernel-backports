# shellcheck shell=bash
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
    if [ ! -s "$tarball" ]; then
        log "downloading linux-$ver.tar.xz"
        curl -fL --retry 3 -o "$tarball.part" "$base.tar.xz" && mv "$tarball.part" "$tarball" \
            || die "download of $base.tar.xz failed"
    fi
    if [ "$verify" = 1 ]; then
        [ -s "$sig" ] || curl -fsSL --retry 3 -o "$sig" "$base.tar.sign" \
            || die "download of $base.tar.sign failed"
        verify_kernel "$tarball" "$sig"
    else
        warn "skipping signature verification"
    fi
}

verify_kernel() {
    local tarball=$1 sig=$2
    # Make sure the kernel.org release signing keys are available.
    if ! gpg --list-keys torvalds@kernel.org gregkh@kernel.org >/dev/null 2>&1; then
        log "importing kernel.org release keys via WKD"
        gpg --auto-key-locate clear,wkd --locate-keys torvalds@kernel.org gregkh@kernel.org >/dev/null \
            || die "could not import kernel.org signing keys (use --no-verify to skip)"
    fi
    log "verifying signature of $(basename "$tarball")"
    local status
    status=$(xz -dc "$tarball" | LC_ALL=C gpg --batch --status-fd 1 --verify "$sig" - 2>/dev/null) || true
    if ! grep -q '^\[GNUPG:\] GOODSIG' <<<"$status"; then
        die "signature verification FAILED for $tarball"
    fi
    log "good signature from $(sed -n 's/^\[GNUPG:\] GOODSIG [0-9A-F]* //p' <<<"$status")"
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
