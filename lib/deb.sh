# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Build Debian packages (linux-image, linux-headers and their metapackages).

# build_deb <srcdir> <version> <suffix> <jobs> <outdir> <revision>
build_deb() {
    local src=$1 ver=$2 lv=$3 jobs=$4 out=$5 rev=$6
    local parent f kver
    parent=$(dirname "$src")
    kver=$(kernel_release "$ver" "$rev" "$lv" deb)
    log "building .deb packages for $kver with $jobs jobs"
    patch_builddeb "$src"
    # gzip-compressed members: old dpkg (wheezy 1.16, trusty 1.17) can't read zstd.
    make -C "$src" -j"$jobs" bindeb-pkg "${STATIC_HOSTPROGS[@]}" \
        LOCALVERSION="${kver#"$ver"}" KDEB_COMPRESS=gzip \
        KDEB_PKGVERSION="$ver-$rev"
    mkdir -p "$out"
    for f in "$parent"/*.deb "$parent"/*.buildinfo "$parent"/*.changes; do
        [ -e "$f" ] || continue
        # linux-libc-dev (headers for user programs) is not shipped: it would
        # replace the distribution's own, which its programs are built against.
        case $f in */linux-libc-dev_*.deb) rm -f "$f"; continue ;; esac
        mv -f "$f" "$out/"
    done
    for f in "$out"/linux-image-"$kver"_*.deb; do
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
    build_meta_debs "$ver" "$lv" "$out" "$rev"
    log "packages in ${out#"$ROOT_DIR"/}:"
    ls -1 "$out"/*"$ver"*.deb >&2
}

# build_meta_debs <version> <suffix> <outdir> <revision>
# Every kernel is a package with a name of its own, so apt would never see an
# update. linux-image-plopaur-lts-deb-6.12 depends on the newest kernel of the
# series, like the distributions' linux-image-amd64; the same for the headers.
# The section must not be "metapackages": apt would then not mark the kernels
# as automatically installed, and "apt-get autoremove" would keep them all.
build_meta_debs() {
    local ver=$1 lv=$2 out=$3 rev=$4 kver kind name real arch tmp
    kver=$(kernel_release "$ver" "$rev" "$lv" deb)
    for kind in image headers; do
        real=$(find "$out" -name "linux-$kind-${kver}_$ver-${rev}_*.deb")
        [ -f "$real" ] || die "no linux-$kind package for its metapackage"
        name=$(meta_name "$kind" "$ver" "$lv")
        arch=$(dpkg-deb -f "$real" Architecture)
        tmp=$(mktemp -d)
        chmod 755 "$tmp"
        mkdir "$tmp/DEBIAN"
        cat > "$tmp/DEBIAN/control" <<-CONTROL
	Package: $name
	Source: $(dpkg-deb -f "$real" Source)
	Version: $ver-$rev
	Architecture: $arch
	Maintainer: $(dpkg-deb -f "$real" Maintainer)
	Depends: linux-$kind-$kver (= $ver-$rev)
	Section: kernel
	Priority: optional
	Homepage: https://github.com/plopaur/lts-linux-kernel-backports
	Description: newest Linux $(kernel_series "$ver") LTS $kind (metapackage)
	 This package only depends on the newest linux-$kind package of the series
	 $(kernel_series "$ver") with the name *$lv, so that apt installs updates.
	CONTROL
        # gzip and root as owner, see build_deb
        dpkg-deb --root-owner-group -Zgzip -b "$tmp" "$out/${name}_$ver-${rev}_$arch.deb" >/dev/null
        rm -rf "$tmp"
    done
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
