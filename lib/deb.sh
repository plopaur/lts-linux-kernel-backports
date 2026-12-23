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
    patch_builddeb "$src"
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
        # not "dpkg-deb | grep -q": with pipefail that fails when grep exits first
        grep -q '^lts_boot_space() {$' <<<"$(dpkg-deb -I "$f" preinst)" \
            || die "$f: preinst has no /boot space check"
        grep -q '^lts_sysctl_defaults() {$' <<<"$(dpkg-deb -I "$f" postinst)" \
            || die "$f: postinst does not set the sysctl defaults"
        if grep -qvE '^(debian-binary|control\.tar\.gz|data\.tar\.gz)$' <<<"$(ar t "$f")"; then
            die "$f has non-gzip members: $(ar t "$f" | tr '\n' ' ')"
        fi
    done
    log "packages in ${out#"$ROOT_DIR"/}:"
    ls -1 "$out"/*"$ver"*.deb >&2
}

# patch_builddeb <srcdir>
# Add the /boot space check (lib/scriptlets/boot-space.sh) to the preinst that
# scripts/package/builddeb writes, right after its "set -e". The kernel's files
# are in the package directory by then, so their real size goes in. The initrd
# takes 28 MB (Debian 7) to 49 MB (Ubuntu 16.04) on minimal systems.
# The postinst gets the sysctl defaults (lib/scriptlets/sysctl-defaults.sh)
# the same way.
patch_builddeb() {
    local pkg=$1/scripts/package line
    cp "$ROOT_DIR/lib/scriptlets/boot-space.sh" "$pkg/lts-boot-space.sh"
    cp "$ROOT_DIR/lib/scriptlets/sysctl-defaults.sh" "$pkg/lts-sysctl-defaults.sh"
    # shellcheck disable=SC2016 # expanded by builddeb
    line='[ "$script" != preinst ] || sed -i -e "/^set -e\$/r ${srctree}/scripts/package/lts-boot-space.sh" "${pdir}/DEBIAN/${script}"\
		[ "$script" != postinst ] || sed -i -e "/^set -e\$/r ${srctree}/scripts/package/lts-sysctl-defaults.sh" "${pdir}/DEBIAN/${script}"\
		sed -i -e "s/@KVER@/${KERNELRELEASE}/g" -e "s/@FILES_KB@/$(du -sk "${pdir}/boot" | cut -f1)/g" -e "s/@INITRD_KB@/51200/g" "${pdir}/DEBIAN/${script}"'
    grep -q 'lts-boot-space' "$pkg/builddeb" ||
        sed -i "/^\t\tchmod 755 \"\${pdir}\/DEBIAN\/\${script}\"\$/i \\\t\t$line" "$pkg/builddeb"
    grep -q 'lts-boot-space' "$pkg/builddeb" || die "could not patch $pkg/builddeb"
    log "builddeb: preinst checks the space in /boot, postinst sets the sysctl defaults"
}
