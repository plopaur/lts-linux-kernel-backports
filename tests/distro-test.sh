#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Boot a built kernel with a distribution's real userspace in QEMU.
#
# Usage: tests/distro-test.sh <distro> <package-dir>
#
# Takes TEST_IMAGE (a container image of the distro) and TEST_SETUP (shell
# commands that install the init system, udev and the initrd tool) from
# distros/<distro>.conf. In a container of that image it installs the kernel
# package from <package-dir> (linux-image-<version>*.deb or kernel6.12-*.rpm, whatever the
# distro's variant produces) with the distro's own tools, builds the initrd and
# adds a boot hook (rc.local) that prints
# "LTS-BOOT-OK <uname -r>" and powers off. The hook reports on a second serial
# port (ttyS1): on the console (ttyS0) kernel and systemd messages can split
# its lines. Its report is appended to the console log. The container's file system becomes
# an ext4 disk (mke2fs -d, no root needed), which QEMU boots with the installed
# kernel and initrd. 64-bit kernels run under KVM when /dev/kvm is accessible,
# 32-bit kernels are emulated (TCG): under nested KVM on AMD hosts (e.g. the
# GitHub runners) every 32-bit PAE kernel, also Debian's and Ubuntu's own,
# crashes right after init starts (#PF reserved bit violation). TEST_ACCEL=kvm
# or TEST_ACCEL=tcg overrides the choice.
# TEST_RELEASE=<release> tests an older release of the distro instead, one of
# TEST_RELEASES in the conf, with TEST_IMAGE_<release> and TEST_SETUP_<release>
# (dots as underscores), e.g. TEST_RELEASE=7.0 for centos-7.
# The package's install output must not show that depmod failed or that the
# initrd tool missed modules ("depmod: FATAL", "Did you run depmod?",
# "Failed to install module", a failed rpm scriptlet).
# Before that it is installed in the same setup with a small /boot (tmpfs): with
# 28 MB the package must refuse and change nothing, and with that check skipped
# the missing initrd must be reported; with 90 MB it must install, and removing
# it again must leave none of its files behind.
# TEST_OLD_PKG=<package> is the same variant's kernel package of an older
# version (CI: of the previous release). It is installed before the new one and
# removed after it: both must work side by side, the removal must leave nothing
# of the old kernel and not touch the new one. The boot then runs on that
# upgraded system. Without it the new kernel is installed alone.
# Passes when the marker appears, i.e. init, udev, the initrd and the root file
# system all work with the new kernel. Failed systemd units are listed. The
# hook also checks that the cgroup v1 memory and cpuset controllers work
# (CONFIG_MEMCG_V1, CONFIG_CPUSETS_V1); a missing one fails the test. The
# initrd must contain hv_vmbus and hv_storvsc (unless built in), without which a
# Hyper-V or Azure VM finds no root disk; QEMU cannot boot that path, so only
# the contents are checked (listed with the distro's lsinitramfs or lsinitrd).
#
# The hook also reports the sysctls behind the distributions' security defaults
# (user namespaces, io_uring, perf, links in /tmp). They must have the value the
# kernel has built in, or the one in the conf's TEST_SYSCTL ("<key>=<value> ..."),
# which the packages set with a sysctl file, unless there is a setting already
# (checked in the test with a small /boot).
#
# TEST_PLATFORMS (default "kvm") names the boots, each with the devices of one
# hypervisor; the hook checks that their drivers bound (udev loads modules):
#   kvm     root on virtio-blk; virtio-net, -scsi, -balloon, -rng. Under KVM
#           also: "Hypervisor detected: KVM" and the kvm-clock clocksource.
#   vmware  root on PVSCSI; vmxnet3, LSI Logic SAS (mptsas), e1000. QEMU cannot
#           make the guest detect VMware (no VMware CPUID signature), so the
#           balloon, VMCI and the SVGA driver are not covered.
#   hyperv  KVM with Hyper-V enlightenments (kvm=off) and QEMU's VMBus with a
#           Hyper-V balloon: Hyper-V detected, its clocksource, the VMBus and
#           hv_balloon. QEMU has no Hyper-V storage or network devices. Needs
#           KVM (VMBus needs KVM's SynIC); 32-bit kernels skip it.
# The kvm boot always runs first; a failed boot or check fails the test.
# TEST_LOG=<file> saves the console output (the other boots' go to
# <file without .log>-<platform>.log), TEST_TIMEOUT the boot timeout (s).
# Exit status: 0 passed, 1 install, /boot check or boot failed, 3 setup failed
# (image or mirror not reachable): says nothing about the kernel.
# Needs podman or docker, qemu-system-x86, e2fsprogs >= 1.47.1, GNU tar.
set -euo pipefail

. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

distro=${1:?usage: $0 <distro> <package-dir>}
pkgdir=$(readlink -f "${2:?usage: $0 <distro> <package-dir>}")
load_distro "$distro"
TEST_IMAGE="" TEST_SETUP="" TEST_RELEASES="" TEST_SYSCTL=""
# shellcheck source=/dev/null
. "$DISTRO_DIR/$distro.conf"
release=${TEST_RELEASE:-}
if [ -n "$release" ]; then
    case " $TEST_RELEASES " in
        *" $release "*) ;;
        *) die "$distro: no test of release '$release' (TEST_RELEASES: ${TEST_RELEASES:-none})" ;;
    esac
    v=TEST_IMAGE_${release//./_}; TEST_IMAGE=${!v:-}
    v=TEST_SETUP_${release//./_}; TEST_SETUP=${!v:-}
    [ -n "$TEST_IMAGE" ] || die "$distro: release $release has no ${v/SETUP/IMAGE}"
    distro="$distro $release"   # in the messages
fi
[ -n "$TEST_IMAGE" ] || die "$distro has no TEST_IMAGE; no userspace boot test for it"
case ${TEST_ACCEL:-auto} in kvm|tcg|auto) ;; *) die "TEST_ACCEL must be kvm, tcg or auto" ;; esac
platforms=kvm
for p in ${TEST_PLATFORMS:-kvm}; do
    case $p in
        kvm) ;;
        vmware|hyperv) platforms="$platforms $p" ;;
        *) die "TEST_PLATFORMS: unknown platform '$p' (kvm, vmware, hyperv)" ;;
    esac
done

# The package in <package-dir> decides the variant (64-bit or 32-bit).
pkg="" arch=""
for f in "$pkgdir"/linux-image-[0-9]*.deb "$pkgdir"/kernel[0-9]*.rpm; do
    [ -e "$f" ] || continue
    case $f in *-devel-*.rpm) continue ;; esac
    [ -z "$pkg" ] || die "more than one kernel package in $pkgdir"
    pkg=$f
done
[ -n "$pkg" ] || die "no linux-image-[0-9]*.deb or kernel[0-9]*.rpm in $pkgdir"
# pkg_kver <package>: the kernel release (uname -r) in it.
pkg_kver() {
    case $1 in
        *.deb) dpkg-deb -f "$1" Package | sed 's/^linux-image-//' ;;
        # "kernel-<uname -r>", also in packages up to v6.12.123-2 (name "kernel")
        *.rpm) rpm -qp --provides "$1" 2>/dev/null | sed -n 's/^kernel-\([0-9][^ ]*-.*\)$/\1/p' ;;
    esac
}
kver=$(pkg_kver "$pkg")
case $pkg in
    *.deb) arch=$(dpkg-deb -f "$pkg" Architecture) ;;
    *.rpm) arch=$(rpm -qp --qf '%{ARCH}' "$pkg" 2>/dev/null) ;;
esac
oldpkg=${TEST_OLD_PKG:-} oldkver=""
if [ -n "$oldpkg" ]; then
    [ -f "$oldpkg" ] || die "TEST_OLD_PKG: no such file: $oldpkg"
    oldpkg=$(readlink -f "$oldpkg")
    oldkver=$(pkg_kver "$oldpkg")
    [ "${oldpkg##*.}" = "${pkg##*.}" ] && [ -n "$oldkver" ] && [ "$oldkver" != "$kver" ] &&
        [ "$(printf '%s\n' "$oldkver" "$kver" | sort -V | head -n1)" = "$oldkver" ] ||   # rpm -i refuses an older one
        die "TEST_OLD_PKG must be a .${pkg##*.} of an older kernel version than $kver: $oldpkg"
fi
case $arch in
    amd64|x86_64) platform=linux/amd64 qemu=qemu-system-x86_64 ;;
    i386|i686)    platform=linux/386   qemu=qemu-system-i386 ;;
    *)            die "unsupported architecture '$arch'" ;;
esac
case " $platforms " in *" hyperv "*)
    if [ "$platform" != linux/amd64 ]; then
        log "no Hyper-V boot for a 32-bit kernel"; platforms=${platforms/ hyperv/}
    elif [ "${TEST_ACCEL:-auto}" = tcg ] || [ ! -w /dev/kvm ]; then
        die "the hyperv boot needs KVM (/dev/kvm writable, TEST_ACCEL not tcg)"
    fi ;;
esac
variant=""
for v in $VARIANT; do
    load_variant "$v"
    # <version>-<revision><suffix> (rpm: "." instead of "-" before it), also with an extra (extras/<name>.config): -<name>.
    for x in "" $(list_extras); do
        [[ ! $kver =~ ^[0-9.]+-[0-9]+[-.]"${LOCALVERSION#-}${x:+-$x}"$ ]] || variant=$v
    done
done
[ -n "$variant" ] || die "$(basename "$pkg") ($kver) is not from a variant of $distro ($VARIANT)"
load_variant "$variant"

ctr=$(command -v podman || command -v docker) || die "podman or docker needed"
work=$(mktemp -d)
name=lts-distro-test-$$
image=localhost/$name:setup   # TEST_IMAGE after TEST_SETUP
cleanup() {
    "$ctr" rm -f "$name" >/dev/null 2>&1 || true
    "$ctr" rmi -f "$image" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT

# In a container with a small /boot: $1 = full (too small) or fits.
cat > "$work/boot-space.sh" <<'SPACE'
fail() { echo "boot space test: $*"; cat /tmp/out; ls -l /boot; df -Pk /boot; exit 1; }
initrd() { ls /boot/initrd.img-"$KVER" /boot/initramfs-"$KVER".img /boot/*/"$KVER"/initrd 2>/dev/null; }
pkg=/pkgs/$PKGFILE
case $PKGFILE in
    *.deb) install() { dpkg -i "$pkg"; }
           remove() { dpkg -P "linux-image-$KVER"; }
           installed() { dpkg -s "linux-image-$KVER" 2>/dev/null | grep -q '^Status: .* installed$'; } ;;
    *.rpm) install() { rpm -ivh --nodeps "$pkg"; }
           remove() { rpm -e "${PKGFILE%.*.rpm}"; }
           installed() { rpm -q "${PKGFILE%.rpm}" >/dev/null 2>&1; } ;;
esac
if [ "$1" = fits ]; then
    # A setting of the administrator: the package must not add its own.
    mkdir -p /etc/sysctl.d; echo 'user.max_user_namespaces=100' > /etc/sysctl.d/local.conf
    install > /tmp/out 2>&1 || fail "refused or failed, but there is enough space"
    [ ! -e /etc/sysctl.d/90-lts-userns.conf ] || fail "user namespace default written despite an own setting"
    case "$(. /etc/os-release; echo "$ID $VERSION_ID")" in
        'centos 7'|'centos 8'|'centos 9') [ -e /etc/sysctl.d/90-lts-io-uring.conf ] || fail "no io_uring default written" ;;
    esac
    installed && [ -n "$(initrd)" ] || fail "installed, but no initrd"
    echo "enough space: installed, $(df -Pk /boot | { read -r _; read -r _ _ u _; echo $((u / 1024)); }) MB used"
    remove > /tmp/out 2>&1 || fail "cannot be removed"
    if installed; then fail "removed, but still installed"; fi
    left=$(find /boot "/lib/modules/$KVER" -path "*$KVER*" ! -type d 2>/dev/null)
    [ -z "$left" ] || fail "removed, but left behind: $left"
    echo "removed without leftovers"
    exit 0
fi
if install > /tmp/out 2>&1; then fail "installed, but /boot is too small"; fi
grep -q 'ERROR: not enough space in /boot' /tmp/out || fail "failed, but not with the /boot space message"
if installed; then fail "refused, but the package is installed"; fi
[ -z "$(ls -A /boot)" ] || fail "refused, but left files in /boot"
[ ! -e "/lib/modules/$KVER" ] || fail "refused, but left /lib/modules/$KVER"
echo "too small: refused, nothing installed"
# Check skipped: the kernel fits, the initrd does not. dpkg must fail, rpm warn.
rc=0; LTS_SKIP_BOOT_CHECK=1; export LTS_SKIP_BOOT_CHECK
install > /tmp/out 2>&1 || rc=$?
[ -e "/boot/vmlinuz-$KVER" ] || fail "check skipped, but no kernel in /boot"
[ -z "$(initrd)" ] || fail "check skipped: an initrd although /boot is too small"
case $PKGFILE in
    *.deb) [ "$rc" != 0 ] || fail "no initrd, but dpkg reports success" ;;
    *.rpm) grep -q 'WARNING: no complete initramfs was created' /tmp/out || fail "no initramfs, but no warning" ;;
esac
echo "too small, check skipped: missing initrd reported"
SPACE

# Inside the container: kernel install, initrd, boot hook.
cat > "$work/inside.sh" <<'INSIDE'
set -e
pkg=/pkgs/$PKGFILE
mkdir -p /boot   # minimal container images may have none
fail() { echo "upgrade test: $*"; ls -l /boot; exit 1; }
initrd_of() { ls "/boot/initrd.img-$1" "/boot/initramfs-$1.img" /boot/*/"$1"/initrd 2>/dev/null || true; }
files_of()  { find /boot "/lib/modules/$1" -path "*$1*" ! -type d 2>/dev/null | sort; }
if [ -n "$OLDFILE" ]; then
    known=""   # a leftover that is the old package's fault
    case $OLDFILE in
        *.deb) dpkg -i "/old/$OLDFILE" || fail "$OLDFILE does not install" ;;
        *.rpm) rpm -ivh --nodeps "/old/$OLDFILE" || fail "$OLDFILE does not install"
               # Up to 6.12.123-1 the rpm did not own its initramfs (CentOS 7).
               rpm -qpl "/old/$OLDFILE" | grep -q '^/boot/initramfs-' || known=/boot/initramfs-$OLDKVER.img ;;
    esac
    [ -n "$(initrd_of "$OLDKVER")" ] || fail "no initrd for $OLDKVER"
    files_of "$OLDKVER" | xargs md5sum > /tmp/old.before
fi
case $PKGFILE in
    *.deb)
        dpkg -i "$pkg" > /boot/lts-test-install.log 2>&1 || { cat /boot/lts-test-install.log; exit 1; }
        cat /boot/lts-test-install.log
        # bindeb-pkg's postinst runs the initramfs-tools hook; make sure.
        [ -e "/boot/initrd.img-$KVER" ] || update-initramfs -c -k "$KVER"
        # Its metapackage: old dpkg must be able to read it, its dependency match.
        dpkg -i /pkgs/linux-image-[!0-9]*.deb || { echo "metapackage does not install"; exit 1; }
        initrd=/boot/initrd.img-$KVER ;;
    *.rpm)
        rpm -ivh --nodeps "$pkg" > /boot/lts-test-install.log 2>&1 || { cat /boot/lts-test-install.log; exit 1; }
        cat /boot/lts-test-install.log
        # The RHEL family's dracut builds host-only initrds, which here would
        # only cover the container, not the VM's disk: build a generic one
        # (-N) at a path of its own, apart from any the package's %post built.
        initrd=/boot/lts-test-initrd-$KVER
        dracut -f -N --add-drivers "virtio_blk virtio_pci ext4" "$initrd" "$KVER" ;;
esac
if [ -n "$OLDFILE" ]; then
    [ -n "$(initrd_of "$KVER")" ] || fail "no initrd for $KVER, installed next to $OLDKVER"
    files_of "$OLDKVER" | xargs md5sum | diff /tmp/old.before - || fail "installing $KVER changed files of $OLDKVER"
    files_of "$KVER" | xargs md5sum > /tmp/new.before
    case $OLDFILE in
        *.deb) dpkg -P "linux-image-$OLDKVER" ;;
        *.rpm) rpm -e "${OLDFILE%.*.rpm}" ;;
    esac || fail "$OLDFILE cannot be removed"
    files_of "$KVER" | xargs md5sum | diff /tmp/new.before - || fail "removing $OLDKVER changed files of $KVER"
    left=$(files_of "$OLDKVER")
    if [ -n "$known" ] && [ "$left" = "$known" ]; then
        echo "upgrade test: $OLDFILE leaves $known behind (fixed in later packages)"
        rm -f "$known"; left=""
    fi
    [ -z "$left" ] || fail "removing $OLDKVER left behind: $left"
    echo "upgrade test: $OLDKVER, then $KVER installed, $OLDKVER removed: $KVER untouched, no leftovers"
fi
cp "$initrd" /boot/lts-test-initrd
# Hyper-V root disk: each module must be built in or in the initrd.
case $PKGFILE in
    *.deb) lsinitramfs "$initrd" ;;
    *.rpm) lsinitrd "$initrd" ;;
esac > /tmp/lts-test-initrd.list
for m in hv_vmbus hv_storvsc; do
    if grep -q "/$m\.ko" "/lib/modules/$KVER/modules.builtin"; then echo "$m built-in"
    elif grep -q "/$m\.ko" /tmp/lts-test-initrd.list; then echo "$m initrd"
    else echo "$m missing"; fi
done > /boot/lts-test-hyperv
cp "/boot/vmlinuz-$KVER" /boot/lts-test-vmlinuz

cat > /usr/local/sbin/lts-boot-ok <<'HOOK'
#!/bin/sh
# Boot test hook: report success on the second serial port and power off.
{
    echo "LTS-BOOT-OK $(uname -r)"
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --failed --no-legend --plain 2>/dev/null | sed 's/^/LTS-FAILED-UNIT /'
    fi
    # cgroup v1 controllers (CONFIG_MEMCG_V1, CONFIG_CPUSETS_V1): look for a
    # file that only the v1 interface has, in the hierarchy the init system
    # mounted, or else in one mounted here. "v2" means the controller is in
    # use on the cgroup v2 hierarchy, so v1 cannot be checked on this system.
    for c in memory:memory.limit_in_bytes cpuset:cpuset.cpus; do
        ctl=${c%%:*} file=${c#*:} dir="" mnt=""
        while read -r _ mp fs opts _; do
            [ "$fs" = cgroup ] || continue
            case ,$opts, in *,$ctl,*) dir=$mp; break ;; esac
        done < /proc/mounts
        if [ -z "$dir" ]; then
            mnt=/tmp/lts-cgroup-$ctl
            mkdir -p "$mnt"
            if mount -t cgroup -o "$ctl" "lts-$ctl" "$mnt" 2>/dev/null; then
                dir=$mnt
            else
                rmdir "$mnt"; mnt=""
            fi
        fi
        if [ -n "$dir" ]; then
            if [ -e "$dir/$file" ]; then res=ok; else res=missing; fi
        else
            ctls=""
            [ ! -r /sys/fs/cgroup/cgroup.controllers ] || read -r ctls < /sys/fs/cgroup/cgroup.controllers
            case " $ctls " in *" $ctl "*) res=v2 ;; *) res=missing ;; esac
        fi
        echo "LTS-CGROUP1 $ctl $res"
        [ -z "$mnt" ] || { umount "$mnt"; rmdir "$mnt"; }
    done
    # The security defaults, see check_sysctls.
    for f in kernel/unprivileged_userns_clone user/max_user_namespaces kernel/io_uring_disabled \
            kernel/perf_event_paranoid fs/protected_symlinks fs/protected_hardlinks; do
        echo "LTS-SYSCTL $(echo "$f" | tr / .)=$(cat "/proc/sys/$f")"
    done
    # Platform checks (lts.platform=<name> on the command line), one line each:
    # "LTS-CHECK <name> ok|missing".
    say() { if [ "$2" = 0 ]; then echo "LTS-CHECK $1 ok${3:+ $3}"; else echo "LTS-CHECK $1 missing${3:+ $3}"; fi; }
    # bound <bus> <driver>: a device is bound to the driver; udev may still be
    # loading the module, so wait up to 20 s.
    bound() {
        i=0
        while [ $i -lt 20 ]; do
            for l in /sys/bus/$1/drivers/$2/*; do
                case ${l##*/} in bind|unbind|uevent|new_id|remove_id|module) continue ;; esac
                [ -L "$l" ] && return 0
            done
            sleep 1; i=$((i + 1))
        done
        return 1
    }
    drv() { bound "$1" "$2"; say "$2" $?; }
    detected() { dmesg | grep -q "Hypervisor detected: $1"; say hypervisor $?; }
    clock() {
        cs=/sys/devices/system/clocksource/clocksource0
        grep -qw "$1" "$cs/available_clocksource" 2>/dev/null
        say clocksource $? "(in use: $(cat "$cs/current_clocksource" 2>/dev/null))"
    }
    case $(sed -n 's/.*lts\.platform=\([a-z]*\).*/\1/p' /proc/cmdline) in
        kvm)
            detected KVM; clock kvm-clock
            for d in virtio_blk virtio_net virtio_scsi virtio_balloon virtio_rng; do drv virtio $d; done ;;
        vmware)
            for d in vmw_pvscsi vmxnet3 mptsas e1000; do drv pci $d; done ;;
        hyperv)
            detected 'Microsoft Hyper-V'; clock hyperv_clocksource_tsc_page
            [ -n "$(ls /sys/bus/vmbus/devices 2>/dev/null)" ]; say vmbus $?
            drv vmbus hv_balloon ;;
    esac
} > /dev/ttyS1 2>&1
sync
poweroff -f
HOOK
chmod +x /usr/local/sbin/lts-boot-ok
rc=/etc/rc.local; [ -d /etc/rc.d ] && rc=/etc/rc.d/rc.local
printf '#!/bin/sh -e\n/usr/local/sbin/lts-boot-ok\nexit 0\n' > "$rc"
chmod +x "$rc"
[ "$rc" = /etc/rc.local ] || ln -sf rc.d/rc.local /etc/rc.local
# A password-less root login on the console helps when debugging a failed boot.
passwd -d root >/dev/null 2>&1 || true
# Docker images disable init scripts and services; undo that.
rm -f /usr/sbin/policy-rc.d
if dpkg-divert --list /sbin/initctl 2>/dev/null | grep -q local; then
    rm -f /sbin/initctl && dpkg-divert --local --rename --remove /sbin/initctl
fi
# By label: the root disk is /dev/vda (virtio) or /dev/sda (PVSCSI).
echo "LABEL=root / ext4 defaults 0 1" > /etc/fstab
INSIDE

log "distro test: $distro, $(basename "$pkg") in $TEST_IMAGE ($platform)"
"$ctr" run --name "$name" --platform "$platform" "$TEST_IMAGE" sh -ec "$TEST_SETUP
# kernel-install's dracut hook reads the host's /proc/cmdline otherwise, and
# skips the initramfs when that has root=PARTUUID= (GitHub's runners).
case $pkg in *.rpm) mkdir -p /etc/kernel; echo root=LABEL=root > /etc/kernel/cmdline ;; esac
" > "$work/setup.log" 2>&1 && "$ctr" commit "$name" "$image" >> "$work/setup.log" 2>&1 || {
    tail -n 40 "$work/setup.log" >&2
    printf '\033[1;31mERROR:\033[0m %s\n' "container setup failed (log above)" >&2
    exit 3
}
"$ctr" rm -f "$name" >/dev/null

# in_setup <script> <podman/docker args...> -- <script args...>: run a script
# from $work in a container of the prepared image.
in_setup() {
    local script=$1 args=()
    shift
    while [ "$1" != -- ]; do args+=("$1"); shift; done
    shift
    "$ctr" run --platform "$platform" -v "$pkgdir:/pkgs:ro" -v "$work/$script:/$script:ro" \
        -e PKGFILE="$(basename "$pkg")" -e KVER="$kver" -e OLDFILE="${oldpkg##*/}" -e OLDKVER="$oldkver" "${args[@]}" "$image" sh "/$script" "$@"
}
for t in full:28m fits:90m; do
    in_setup boot-space.sh --rm --tmpfs "/boot:size=${t#*:}" -- "${t%:*}" > "$work/space.log" 2>&1 || {
        tail -n 60 "$work/space.log" >&2
        die "distro test FAILED: $(basename "$pkg") on $distro with a /boot of ${t#*:} (log above)"
    }
    log "/boot of ${t#*:}: $(paste -sd';' "$work/space.log" | sed 's/;/; /g')"
done
old_mount=()
[ -z "$oldpkg" ] || old_mount=(-v "$(dirname "$oldpkg"):/old:ro")
in_setup inside.sh --name "$name" "${old_mount[@]}" -- > "$work/setup.log" 2>&1 || {
    tail -n 40 "$work/setup.log" >&2
    die "distro test FAILED: installing $(basename "$pkg")${oldpkg:+ as an upgrade of $oldkver} on $distro (log above)"
}
grep '^upgrade test: ' "$work/setup.log" | while read -r l; do log "$l"; done || true

"$ctr" export "$name" > "$work/rootfs.tar"
# Container runtime marker files would make systemd think it runs in a container.
for f in .dockerenv run/.containerenv; do
    tar --delete -f "$work/rootfs.tar" "$f" 2>/dev/null || true
done
tar -x -f "$work/rootfs.tar" -C "$work" boot/lts-test-vmlinuz boot/lts-test-initrd \
    boot/lts-test-hyperv boot/lts-test-install.log
# The package's scripts (depmod, initrd) must have worked on their own: an
# initrd built without modules.dep can miss the root disk's drivers.
if grep -E 'depmod: (FATAL|ERROR)|Did you run depmod|Failed to install module|scriptlet failed' \
        "$work/boot/lts-test-install.log" >&2; then
    die "distro test FAILED: installing $(basename "$pkg") on $distro reported the errors above"
fi
# Features that old e2fsck versions (wheezy, trusty, CentOS 7) do not know are off.
truncate -s 6G "$work/disk.img"
mke2fs -q -F -t ext4 -O ^metadata_csum,^metadata_csum_seed,^orphan_file -L root \
    -d "$work/rootfs.tar" "$work/disk.img"

accel=() cpu=max
case ${TEST_ACCEL:-auto} in
    kvm)  [ -w /dev/kvm ] || die "TEST_ACCEL=kvm, but /dev/kvm is not accessible"
          accel=(-enable-kvm) cpu=host ;;
    tcg)  ;;
    auto) if [ -w /dev/kvm ] && [ "$platform" = linux/amd64 ]; then accel=(-enable-kvm) cpu=host; fi ;;
    *)    die "TEST_ACCEL must be kvm, tcg or auto" ;;   # checked at the start already
esac

# boot <name> <cpu> <root> [<QEMU args>...]: console in $work/<name>.txt, and
# in TEST_LOG (the kvm boot) or <TEST_LOG without .log>-<name>.log.
boot() {
    local name=$1 bcpu=$2 root=$3
    shift 3
    # selinux=0: the image's files have no SELinux labels. log_buf_len keeps
    # the early dmesg lines for the "Hypervisor detected" check.
    timeout "${TEST_TIMEOUT:-1200}" "$qemu" "${accel[@]}" -cpu "$bcpu" -m 2048 -smp 2 \
        -nographic -no-reboot -kernel "$work/boot/lts-test-vmlinuz" \
        -initrd "$work/boot/lts-test-initrd" -serial mon:stdio -serial "file:$work/$name.hook" "$@" \
        -append "root=$root rw console=ttyS0 panic=-1 selinux=0 net.ifnames=0 lts.platform=$name log_buf_len=4M" \
        </dev/null > "$work/$name.log" 2>&1 || true
    tr -d '\r' < "$work/$name.log" > "$work/$name.txt"
    # The hook's report (ttyS1), after the console output.
    { echo "--- boot hook report (ttyS1) ---"; tr -d '\r' < "$work/$name.hook"; } >> "$work/$name.txt" 2>/dev/null || true
    # TEST_LOG=<file> keeps the console output (CI uploads it).
    if [ -n "${TEST_LOG:-}" ]; then
        if [ "$name" = kvm ]; then cp "$work/$name.txt" "$TEST_LOG"
        else cp "$work/$name.txt" "${TEST_LOG%.log}-$name.log"; fi
    fi
}

# check_sysctls <log>: the security defaults (LTS-SYSCTL lines of the hook) must be
# the kernel's own or those in TEST_SYSCTL; "+" stands for any value but 0.
check_sysctls() {
    local w key want got bad=0
    local -A exp=([kernel.unprivileged_userns_clone]=1 [user.max_user_namespaces]=+
                  [kernel.io_uring_disabled]=0 [kernel.perf_event_paranoid]=3
                  [fs.protected_symlinks]=1 [fs.protected_hardlinks]=1)
    [ "${pkg##*.}" = deb ] || exp[kernel.perf_event_paranoid]=2   # as on the RHEL family
    for w in $TEST_SYSCTL; do exp[${w%%=*}]=${w#*=}; done
    for key in "${!exp[@]}"; do
        want=${exp[$key]}
        got=$(sed -n "s/^LTS-SYSCTL ${key//./\\.}=//p" "$1")
        if [ "$got" = "$want" ] || { [ "$want" = + ] && [[ $got =~ ^[1-9][0-9]*$ ]]; }; then
            log "sysctl $key: $got"
        else
            log "sysctl $key: ${got:-not reported}, expected $want"; bad=1
        fi
    done
    return "$bad"
}

# checks <name> <expected check names>: the hook's results; fails the test if
# one is missing or not ok.
checks() {
    local name=$1 c bad=""
    shift
    # Not anchored: systemd's status line can end up in front of a hook line.
    grep -ao 'LTS-CHECK [a-z0-9_]* .*' "$work/$name.txt" > "$work/$name.res" || true
    sed "s/^LTS-CHECK /$name: /" "$work/$name.res" >&2
    for c in "$@"; do
        grep -q "^LTS-CHECK $c ok" "$work/$name.res" || bad="$bad $c"
    done
    [ -z "$bad" ] || die "distro test FAILED: $distro boots $kver on the $name platform, but these checks failed:$bad"
}

disk=(-drive "file=$work/disk.img,if=virtio,format=raw")
for p in $platforms; do
    case $p in
        kvm)
            log "booting $kver with $distro userspace: KVM/virtio devices (${accel[*]:-TCG, slow})"
            boot kvm "$cpu" /dev/vda "${disk[@]}" -device virtio-scsi-pci \
                -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
                -device virtio-balloon-pci -device virtio-rng-pci
            ;;
        vmware)
            log "booting $kver with $distro userspace: VMware devices, root on PVSCSI"
            boot vmware "$cpu" /dev/sda -device pvscsi,id=pv \
                -drive "file=$work/disk.img,if=none,id=root,format=raw" \
                -device scsi-hd,drive=root,bus=pv.0 -device mptsas1068 \
                -netdev user,id=n0 -device vmxnet3,netdev=n0 \
                -netdev user,id=n1 -device e1000,netdev=n1
            ;;
        hyperv)
            # kvm=off hides KVM's own CPUID signature: with both offered, Linux
            # takes the one at the higher CPUID leaf, which is KVM's (0x40000100,
            # Hyper-V 0x40000000). VMBus needs SynIC and VP index, its timers stimer.
            log "booting $kver with $distro userspace: Hyper-V emulation"
            hv="kvm=off,hv-relaxed,hv-vapic,hv-spinlocks=0x1fff,hv-vpindex,hv-runtime,hv-time"
            hv="$hv,hv-synic,hv-stimer,hv-tlbflush,hv-ipi,hv-frequencies,hv-reset,hv-crash"
            boot hyperv "$cpu,$hv" /dev/vda "${disk[@]}" -device vmbus-bridge -device hv-balloon
            ;;
    esac
    if ! grep -aq "^LTS-BOOT-OK $kver" "$work/$p.txt"; then
        tail -n 60 "$work/$p.txt" >&2
        die "distro test FAILED: $distro did not finish booting $kver on the $p platform (console above)"
    fi
    case $p in
        kvm)
            grep -a 'LTS-FAILED-UNIT' "$work/kvm.txt" | sed 's/^LTS-FAILED-UNIT /failed unit: /' >&2 || true
            grep -a '^LTS-CGROUP1 ' "$work/kvm.txt" | sed 's/^LTS-CGROUP1 /cgroup v1 controller: /' >&2 || true
            if grep -aq '^LTS-CGROUP1 .* missing$' "$work/kvm.txt"; then
                die "distro test FAILED: $distro boots $kver, but a cgroup v1 controller is missing (CONFIG_MEMCG_V1, CONFIG_CPUSETS_V1)"
            fi
            check_sysctls "$work/kvm.txt" \
                || die "distro test FAILED: $distro boots $kver, but without the distribution's security defaults (above)"
            sed 's/^/Hyper-V root disk module: /' "$work/boot/lts-test-hyperv" >&2
            if grep -q ' missing$' "$work/boot/lts-test-hyperv"; then
                die "distro test FAILED: $distro boots $kver, but a Hyper-V root disk module is neither built in nor in the initrd"
            fi
            # Without KVM no hypervisor is detected and kvm-clock is missing.
            if [ ${#accel[@]} -gt 0 ]; then
                checks kvm hypervisor clocksource virtio_blk virtio_net virtio_scsi virtio_balloon virtio_rng
            else
                checks kvm virtio_blk virtio_net virtio_scsi virtio_balloon virtio_rng
            fi
            ;;
        vmware) checks vmware vmw_pvscsi vmxnet3 mptsas e1000 ;;
        hyperv) checks hyperv hypervisor clocksource vmbus hv_balloon ;;
    esac
    log "distro test passed: $distro boots $kver to the end of its init sequence on the $p platform"
done
