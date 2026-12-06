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
# package from <package-dir> (linux-image-*.deb or kernel-*.rpm, whatever the
# distro's variant produces) with the distro's own tools, builds the initrd and
# adds a boot hook (rc.local) that prints
# "LTS-BOOT-OK <uname -r>" and powers off. The container's file system becomes
# an ext4 disk (mke2fs -d, no root needed), which QEMU boots with the installed
# kernel and initrd. 64-bit kernels run under KVM when /dev/kvm is accessible,
# 32-bit kernels are emulated (TCG): under nested KVM on AMD hosts (e.g. the
# GitHub runners) every 32-bit PAE kernel, also Debian's and Ubuntu's own,
# crashes right after init starts (#PF reserved bit violation). TEST_ACCEL=kvm
# or TEST_ACCEL=tcg overrides the choice.
# Passes when the marker appears, i.e. init, udev, the initrd and the root file
# system all work with the new kernel. Failed systemd units are listed. The
# hook also checks that the cgroup v1 memory and cpuset controllers work
# (CONFIG_MEMCG_V1, CONFIG_CPUSETS_V1); a missing one fails the test. The
# initrd must contain hv_vmbus and hv_storvsc (unless built in), without which a
# Hyper-V or Azure VM finds no root disk; QEMU cannot boot that path, so only
# the contents are checked (listed with the distro's lsinitramfs or lsinitrd).
# TEST_LOG=<file> saves the console output, TEST_TIMEOUT the boot timeout (s).
# Exit status: 0 passed, 1 boot failed, 3 setup failed (image or mirror not
# reachable, package install failed): says nothing about the kernel.
# Needs podman or docker, qemu-system-x86, e2fsprogs >= 1.47.1, GNU tar.
set -euo pipefail

. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

distro=${1:?usage: $0 <distro> <package-dir>}
pkgdir=$(readlink -f "${2:?usage: $0 <distro> <package-dir>}")
load_distro "$distro"
TEST_IMAGE="" TEST_SETUP=""
# shellcheck source=/dev/null
. "$DISTRO_DIR/$distro.conf"
[ -n "$TEST_IMAGE" ] || die "$distro has no TEST_IMAGE; no userspace boot test for it"
case ${TEST_ACCEL:-auto} in kvm|tcg|auto) ;; *) die "TEST_ACCEL must be kvm, tcg or auto" ;; esac

# The package in <package-dir> decides the variant (64-bit or 32-bit).
pkg="" arch=""
for f in "$pkgdir"/linux-image-*.deb "$pkgdir"/kernel-[0-9]*.rpm; do
    [ -e "$f" ] || continue
    [ -z "$pkg" ] || die "more than one kernel package in $pkgdir"
    pkg=$f
done
[ -n "$pkg" ] || die "no linux-image-*.deb or kernel-*.rpm in $pkgdir"
case $pkg in
    *.deb) arch=$(dpkg-deb -f "$pkg" Architecture) kver=$(dpkg-deb -f "$pkg" Package); kver=${kver#linux-image-} ;;
    *.rpm) arch=$(rpm -qp --qf '%{ARCH}' "$pkg" 2>/dev/null)
           kver=$(rpm -qp --qf '%{VERSION}' "$pkg" 2>/dev/null | tr _ -) ;;
esac
case $arch in
    amd64|x86_64) platform=linux/amd64 qemu=qemu-system-x86_64 ;;
    i386|i686)    platform=linux/386   qemu=qemu-system-i386 ;;
    *)            die "unsupported architecture '$arch'" ;;
esac
variant=""
for v in $VARIANT; do
    load_variant "$v"
    # Also a build with an extra (extras/<name>.config): <version><suffix>-<name>.
    for x in "" $(list_extras); do
        [ "$kver" != "${kver%%-*}$LOCALVERSION${x:+-$x}" ] || variant=$v
    done
done
[ -n "$variant" ] || die "$(basename "$pkg") ($kver) is not from a variant of $distro ($VARIANT)"
load_variant "$variant"

ctr=$(command -v podman || command -v docker) || die "podman or docker needed"
work=$(mktemp -d)
name=lts-distro-test-$$
cleanup() { "$ctr" rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$work"; }
trap cleanup EXIT

# Inside the container: distro setup, kernel install, initrd, boot hook.
cat > "$work/inside.sh" <<'INSIDE'
set -e
pkg=/pkgs/$PKGFILE
mkdir -p /boot   # minimal container images may have none
case $PKGFILE in
    *.deb)
        dpkg -i "$pkg"
        # bindeb-pkg's postinst runs the initramfs-tools hook; make sure.
        [ -e "/boot/initrd.img-$KVER" ] || update-initramfs -c -k "$KVER"
        initrd=/boot/initrd.img-$KVER ;;
    *.rpm)
        rpm -ivh --nodeps "$pkg"
        # Generic (not host-only) initrd at a fixed path, as the README says.
        initrd=/boot/lts-test-initrd-$KVER
        dracut -f -N --add-drivers "virtio_blk virtio_pci ext4" "$initrd" "$KVER" ;;
esac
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
# Boot test hook: report success on the serial console and power off.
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
} > /dev/ttyS0 2>&1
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
echo "/dev/vda / ext4 defaults 0 1" > /etc/fstab
INSIDE

log "distro test: $distro, $(basename "$pkg") in $TEST_IMAGE ($platform)"
"$ctr" run --name "$name" --platform "$platform" -v "$pkgdir:/pkgs:ro" \
    -v "$work/inside.sh:/inside.sh:ro" -e PKGFILE="$(basename "$pkg")" -e KVER="$kver" \
    "$TEST_IMAGE" sh -ec "$TEST_SETUP
sh -e /inside.sh" > "$work/setup.log" 2>&1 || {
    tail -n 40 "$work/setup.log" >&2
    printf '\033[1;31mERROR:\033[0m %s\n' "container setup failed (log above)" >&2
    exit 3
}

"$ctr" export "$name" > "$work/rootfs.tar"
# Container runtime marker files would make systemd think it runs in a container.
for f in .dockerenv run/.containerenv; do
    tar --delete -f "$work/rootfs.tar" "$f" 2>/dev/null || true
done
tar -x -f "$work/rootfs.tar" -C "$work" boot/lts-test-vmlinuz boot/lts-test-initrd \
    boot/lts-test-hyperv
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
log "booting $kver with $distro userspace (${accel[*]:-TCG, slow})"
# selinux=0: the image's files have no SELinux labels.
timeout "${TEST_TIMEOUT:-1200}" "$qemu" "${accel[@]}" -cpu "$cpu" -m 2048 -smp 2 \
    -nographic -no-reboot -kernel "$work/boot/lts-test-vmlinuz" \
    -initrd "$work/boot/lts-test-initrd" \
    -drive file="$work/disk.img",if=virtio,format=raw \
    -append "root=/dev/vda rw console=ttyS0 panic=-1 selinux=0 net.ifnames=0" \
    </dev/null > "$work/boot.log" 2>&1 || true
tr -d '\r' < "$work/boot.log" > "$work/boot.txt"
# TEST_LOG=<file> keeps the console output (CI uploads it).
[ -z "${TEST_LOG:-}" ] || cp "$work/boot.txt" "$TEST_LOG"

if grep -aq "^LTS-BOOT-OK $kver" "$work/boot.txt"; then
    grep -a 'LTS-FAILED-UNIT' "$work/boot.txt" | sed 's/^LTS-FAILED-UNIT /failed unit: /' >&2 || true
    grep -a '^LTS-CGROUP1 ' "$work/boot.txt" | sed 's/^LTS-CGROUP1 /cgroup v1 controller: /' >&2 || true
    if grep -aq '^LTS-CGROUP1 .* missing$' "$work/boot.txt"; then
        die "distro test FAILED: $distro boots $kver, but a cgroup v1 controller is missing (CONFIG_MEMCG_V1, CONFIG_CPUSETS_V1)"
    fi
    sed 's/^/Hyper-V root disk module: /' "$work/boot/lts-test-hyperv" >&2
    if grep -q ' missing$' "$work/boot/lts-test-hyperv"; then
        die "distro test FAILED: $distro boots $kver, but a Hyper-V root disk module is neither built in nor in the initrd"
    fi
    log "distro test passed: $distro boots $kver to the end of its init sequence"
else
    tail -n 60 "$work/boot.txt" >&2
    die "distro test FAILED: $distro did not finish booting $kver (console above)"
fi
