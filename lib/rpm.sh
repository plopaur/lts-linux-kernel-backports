# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Build RPM packages (kernel6.12-plopaur-lts-el and its -devel) for old
# RPM-based distros.

# build_rpm <srcdir> <version> <suffix> <jobs> <outdir> <revision>
build_rpm() {
    local src=$1 ver=$2 lv=$3 jobs=$4 out=$5 rev=$6 f scripts files config kver name
    kver=$(kernel_release "$ver" "$rev" "$lv" rpm) name=$(rpm_name "$ver" "$lv")
    command -v rpmbuild >/dev/null || die "rpmbuild not found (sudo apt install rpm)"
    log "building .rpm packages for $kver with $jobs jobs"
    patch_spec_name "$src/scripts/package/kernel.spec" "$name" "$ver"
    patch_spec_post "$src/scripts/package/kernel.spec"
    patch_spec_boot_check "$src/scripts/package/kernel.spec"
    patch_spec_initramfs "$src/scripts/package/kernel.spec"
    patch_spec_microcode "$src/scripts/package/kernel.spec"
    # The rpm release is taken from .version + 1 (scripts/build-version).
    echo $((rev - 1)) > "$src/.version"
    # Make old rpm (4.11 on CentOS 7) able to install the result:
    #  - rpm v4 package format (rpm >= 6 writes v6 by default)
    #  - gzip payload instead of zstd/xz
    #  - sha256 file digests
    # No links in /usr/lib/.build-id, which rpm makes on some build hosts (not on
    # GitHub's): the host programs in -devel can be the same in two versions, whose
    # links would then conflict, so that only one could be installed.
    make -C "$src" -j"$jobs" binrpm-pkg "${STATIC_HOSTPROGS[@]}" \
        LOCALVERSION="${kver#"$ver"}" \
        RPMOPTS="--define '_rpmformat 4' --define '_build_id_links none' \
--define '_binary_payload w9.gzdio' --define '_source_payload w9.gzdio' \
--define '_binary_filedigest_algorithm 8' --define '_source_filedigest_algorithm 8'"
    mkdir -p "$out"
    for f in "$src"/rpmbuild/RPMS/*/*.rpm; do
        [ -e "$f" ] || die "no rpm packages produced"
        # -headers (headers for user programs) is not shipped: it obsoletes the
        # distribution's own kernel-headers, which glibc-headers is built against.
        case $f in */"$name"-headers-*.rpm) rm -f "$f"; continue ;; esac
        mv -f "$f" "$out/"
    done
    if command -v rpm >/dev/null; then
        for f in "$out/$name"-*"$ver-$rev".*.rpm; do
            [ -e "$f" ] || die "no $name package produced"
            [ "$(rpm -qp --qf '%{PAYLOADCOMPRESSOR}' "$f" 2>/dev/null)" = gzip ] \
                || die "$f does not have a gzip payload"
            if grep -q '/\.build-id/' <<<"$(rpm -qpl "$f" 2>/dev/null)"; then
                die "$f has build-id links, two versions would conflict"
            fi
            grep -qxF 'installonlypkg(kernel)' <<<"$(rpm -qp --provides "$f" 2>/dev/null)" \
                || die "$f does not provide installonlypkg(kernel)"
            case $f in */"$name"-devel-*) continue ;; esac
            # not "rpm | grep -q": with pipefail that fails when grep exits first
            scripts=$(rpm -qp --scripts "$f" 2>/dev/null) files=$(rpm -qpl "$f" 2>/dev/null)
            grep -q '^lts_boot_space() {$' <<<"$scripts" \
                || die "$f has no /boot space check"
            grep -q '^lts_sysctl_defaults() {$' <<<"$scripts" \
                || die "$f does not set the sysctl defaults"
            grep -q '^/boot/initramfs-' <<<"$files" || die "$f does not own its initramfs"
            config=$(rpm2cpio "$f" | cpio -i --quiet --to-stdout "*/lib/modules/$kver/config")
            grep -qx 'CONFIG_MICROCODE=y' <<<"$config" &&
                grep -qx 'CONFIG_MICROCODE_INTEL=y' <<<"$config" &&
                grep -qx 'CONFIG_MICROCODE_AMD=y' <<<"$config" \
                || die "$f: CentOS 8's dracut would leave out the microcode"
        done
    fi
    log "packages in ${out#"$ROOT_DIR"/}:"
    ls -1 "$out"/*.rpm >&2
}

# patch_spec_name <kernel.spec> <name> <version>
# The spec calls the package "kernel", like the distribution's own. yum and dnf
# keep only the newest installonly_limit (5 on CentOS 7, 3 later) packages of a
# name and would delete the distribution's kernel, the fallback, after a few
# updates; "rpm -U" would do so at once. So a name of its own, with the series, as
# an update must not jump to the next one. "installonlypkg(kernel)" tells yum and
# dnf to install a new version next to the old one, as with "kernel". The version
# is the plain one (the spec's has the suffix in it). "kernel" and "kernel-devel"
# are also provided, for packages that need one.
patch_spec_name() {
    local spec=$1 name=$2 ver=$3
    sed -i -e "s/^Name: kernel\$/Name: $name/" -e "s/^Version: .*/Version: $ver/" \
        -e 's/^%description -n kernel-devel$/%description devel/' \
        -e '/^Provides: kernel-%{KERNELRELEASE}$/a\
Provides: kernel = %{version}-%{release}\
Provides: installonlypkg(kernel)' \
        -e '/^%package devel$/a\
Provides: kernel-devel = %{version}-%{release}\
Provides: installonlypkg(kernel)' "$spec"
    grep -qx "Name: $name" "$spec" && grep -qx "Version: $ver" "$spec" &&
        grep -qx '%description devel' "$spec" &&
        [ "$(grep -cxF 'Provides: installonlypkg(kernel)' "$spec")" = 2 ] \
        || die "could not change the package name in $spec"
    log "kernel.spec: package name $name"
}

# patch_spec_post <kernel.spec>
# The spec's %post runs kernel-install before it copies vmlinuz, System.map
# and config from /lib/modules/<kver>/ to /boot. On CentOS 7.0 (systemd 208)
# kernel-install hands over to grubby's new-kernel-pkg straight away, which
# adds the boot entry without the kernel in /boot, runs
# "depmod -F /boot/System.map-<kver>" (FATAL: file missing) and builds the
# initramfs without modules.dep. CentOS 7.9's kernel-install copies the files
# itself first. Copy them before kernel-install runs; the spec's own copy
# after it then finds them in place.
patch_spec_post() {
    local spec=$1 copy
    # shellcheck disable=SC2016 # spec text, expanded by rpm and the scriptlet
    copy='for file in vmlinuz System.map config; do\
	if ! cmp --silent "/lib/modules/%{KERNELRELEASE}/${file}" "/boot/${file}-%{KERNELRELEASE}"; then\
		cp "/lib/modules/%{KERNELRELEASE}/${file}" "/boot/${file}-%{KERNELRELEASE}"\
	fi\
done'
    # Only a %post that starts with kernel-install has the problem.
    if ! sed -n '/^%post$/{n;p;q}' "$spec" | grep -q 'kernel-install'; then
        log "kernel.spec: %post does not start with kernel-install, left as is"
        return 0
    fi
    sed -i "/^%post\$/a $copy" "$spec"
    sed -n '/^%post$/{n;p;q}' "$spec" | grep -q '^for file in vmlinuz System.map config; do$' \
        || die "could not patch %post in $spec"
    log "kernel.spec: %post copies the kernel to /boot before kernel-install"
}

# patch_spec_boot_check <kernel.spec>
# Add a %pre that refuses to install when /boot has too little space, and a
# check at the end of %post that the initramfs exists (lib/scriptlets/); before
# that check, which can fail, %post sets the sysctl defaults.
# The kernel's files take 23 MB (vmlinuz, System.map, config); 25 are assumed,
# and 40 for the initramfs (11 to 26 MB on minimal systems).
patch_spec_boot_check() {
    local spec=$1 dir=$ROOT_DIR/lib/scriptlets tmp
    if grep -q '^%pre$' "$spec"; then die "$spec already has a %pre"; fi
    grep -q '^%post$' "$spec" && grep -q '^%preun$' "$spec" || die "no %post or %preun in $spec"
    tmp=$(mktemp)
    # Comments out: rpm expands macros in them too.
    { echo '%pre'; grep -v '^#' "$dir/boot-space.sh"; echo; } > "$tmp"
    sed -i -e "/^%post\$/{
        e cat '$tmp'
        }" "$spec"
    { grep -v '^#' "$dir/sysctl-defaults.sh"; grep -v '^#' "$dir/initramfs-check.sh"; echo; } > "$tmp"
    sed -i -e "/^%preun\$/{
        e cat '$tmp'
        }" "$spec"
    rm -f "$tmp"
    sed -i -e 's/@KVER@/%{KERNELRELEASE}/g' -e 's/@FILES_KB@/25600/g' -e 's/@INITRD_KB@/40960/g' "$spec"
    log "kernel.spec: %pre checks the space in /boot, %post sets the sysctl defaults and checks the initramfs"
}

# patch_spec_initramfs <kernel.spec>
# Let the package own its initramfs (%ghost, like Red Hat's kernels), so that
# removing the kernel deletes it. CentOS 7's kernel-install leaves it in /boot:
# it calls new-kernel-pkg --rminitrd without --dracut, which then looks for
# initrd-<kver>.img. With a boot loader spec layout (CentOS 8 and later) the file
# may not exist; rpm does not mind.
patch_spec_initramfs() {
    local spec=$1 line='echo "%ghost /boot/initramfs-%{KERNELRELEASE}.img"'
    # After the loop that lists vmlinuz, System.map and config the same way.
    sed -i "/%ghost \\/boot\\/\${x}-%{KERNELRELEASE}/{n;/^\tdone\$/a\\\\t$line
        }" "$spec"
    grep -qF "$line" "$spec" || die "could not add the initramfs to the file list in $spec"
    log "kernel.spec: the package owns its initramfs"
}

# patch_spec_microcode <kernel.spec>
# dracut leaves the CPU microcode out of the initramfs if the kernel's config file
# has neither CONFIG_MICROCODE_INTEL nor CONFIG_MICROCODE_AMD, even with
# --early-microcode. Since Linux 6.6 both are part of CONFIG_MICROCODE. Red Hat
# fixed the check in later versions, too late for CentOS Linux 8. So add the old
# names to the installed config file; the kernel itself is built without them.
patch_spec_microcode() {
    local spec=$1
    local copy='cp .config %{buildroot}/lib/modules/%{KERNELRELEASE}/config'
    # The next line of the spec may be anything, so one command of its own.
    # shellcheck disable=SC2016 # spec text
    local add='if grep -qx CONFIG_MICROCODE=y .config; then printf "%%s\\n" "" "# Part of CONFIG_MICROCODE since Linux 6.6, for old versions of dracut:" CONFIG_MICROCODE_INTEL=y CONFIG_MICROCODE_AMD=y >> %{buildroot}/lib/modules/%{KERNELRELEASE}/config; fi'
    [ "$(grep -cxF "$copy" "$spec")" = 1 ] || die "could not find the config file in $spec"
    sed -i "\\|^${copy//./\\.}\$|r /dev/stdin" "$spec" <<<"$add"
    grep -A1 -xF "$copy" "$spec" | grep -qxF "$add" || die "could not patch the config file in $spec"
    log "kernel.spec: config file names the microcode options for old dracut"
}
