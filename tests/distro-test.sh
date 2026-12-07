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
# TEST_HYPERV=1 boots 64-bit kernels a second time, under KVM with Hyper-V
# enlightenments and QEMU's VMBus with a Hyper-V balloon device, and checks
# that the kernel detects Hyper-V, offers the Hyper-V clocksource, finds the
# VMBus and binds hv_balloon. QEMU has no Hyper-V storage or network devices.
# 32-bit kernels skip it; without KVM it cannot run (VMBus needs KVM's SynIC).
# TEST_LOG=<file> saves the console output (the Hyper-V boot's goes to
# <file without .log>-hyperv.log), TEST_TIMEOUT the boot timeout (s).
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
case ${TEST_HYPERV:-0} in 0|1) ;; *) die "TEST_HYPERV must be 0 or 1" ;; esac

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
hyperv=${TEST_HYPERV:-0}
if [ "$hyperv" = 1 ]; then
    if [ "$platform" != linux/amd64 ]; then
        log "TEST_HYPERV=1: no Hyper-V boot for a 32-bit kernel"; hyperv=0
    elif [ "${TEST_ACCEL:-auto}" = tcg ] || [ ! -w /dev/kvm ]; then
        die "TEST_HYPERV=1 needs KVM (/dev/kvm writable, TEST_ACCEL not tcg)"
    fi
fi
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
    # Hyper-V boot (lts.hyperv on the command line): QEMU's Hyper-V emulation.
    if grep -q 'lts\.hyperv' /proc/cmdline; then
        res=missing
        dmesg | grep -q 'Hypervisor detected: Microsoft Hyper-V' && res=ok
        echo "LTS-HYPERV detected $res"
        res=missing cs=/sys/devices/system/clocksource/clocksource0
        grep -q hyperv_clocksource_tsc_page "$cs/available_clocksource" 2>/dev/null && res=ok
        echo "LTS-HYPERV clocksource $res (in use: $(cat "$cs/current_clocksource" 2>/dev/null))"
        res=missing
        [ -z "$(ls /sys/bus/vmbus/devices 2>/dev/null)" ] || res=ok
        echo "LTS-HYPERV vmbus $res"
        # udev loads hv_balloon for the device; give it a few seconds.
        res=missing i=0
        while [ $i -lt 15 ]; do
            for l in /sys/bus/vmbus/drivers/hv_balloon/*; do
                [ -e "$l/class_id" ] && res=ok
            done
            [ $res = missing ] || break
            sleep 1; i=$((i + 1))
        done
        echo "LTS-HYPERV hv_balloon $res"
    fi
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

# boot <name> <cpu> <extra kernel args> [<extra QEMU args>...]: console in
# $work/<name>.txt, and in TEST_LOG (<name> other than boot: -<name>.log).
boot() {
    local name=$1 bcpu=$2 args=$3
    shift 3
    # selinux=0: the image's files have no SELinux labels.
    timeout "${TEST_TIMEOUT:-1200}" "$qemu" "${accel[@]}" -cpu "$bcpu" -m 2048 -smp 2 \
        -nographic -no-reboot -kernel "$work/boot/lts-test-vmlinuz" \
        -initrd "$work/boot/lts-test-initrd" \
        -drive file="$work/disk.img",if=virtio,format=raw "$@" \
        -append "root=/dev/vda rw console=ttyS0 panic=-1 selinux=0 net.ifnames=0${args:+ $args}" \
        </dev/null > "$work/$name.log" 2>&1 || true
    tr -d '\r' < "$work/$name.log" > "$work/$name.txt"
    # TEST_LOG=<file> keeps the console output (CI uploads it).
    if [ -n "${TEST_LOG:-}" ]; then
        if [ "$name" = boot ]; then cp "$work/$name.txt" "$TEST_LOG"
        else cp "$work/$name.txt" "${TEST_LOG%.log}-$name.log"; fi
    fi
}

log "booting $kver with $distro userspace (${accel[*]:-TCG, slow})"
boot boot "$cpu" ""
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

[ "$hyperv" = 1 ] || exit 0
# Second boot on the same disk, with the Hyper-V enlightenments the Linux
# Hyper-V code uses (VMBus needs SynIC and VP index, its timers stimer) and
# QEMU's VMBus with a balloon device; log_buf_len keeps early dmesg lines.
# kvm=off hides KVM's own CPUID signature: with both offered, Linux takes the
# one at the higher CPUID leaf, which is KVM's (0x40000100, Hyper-V 0x40000000).
log "booting $kver with $distro userspace on QEMU's Hyper-V emulation"
hv="kvm=off,hv-relaxed,hv-vapic,hv-spinlocks=0x1fff,hv-vpindex,hv-runtime,hv-time"
hv="$hv,hv-synic,hv-stimer,hv-tlbflush,hv-ipi,hv-frequencies,hv-reset,hv-crash"
boot hyperv "$cpu,$hv" "lts.hyperv log_buf_len=4M" -device vmbus-bridge -device hv-balloon
if ! grep -aq "^LTS-BOOT-OK $kver" "$work/hyperv.txt"; then
    tail -n 60 "$work/hyperv.txt" >&2
    die "distro test FAILED: $distro did not finish booting $kver on QEMU's Hyper-V emulation (console above)"
fi
# Not anchored: systemd's status line can end up in front of a hook line.
grep -ao 'LTS-HYPERV [a-z_]* .*' "$work/hyperv.txt" > "$work/hyperv.res" || true
sed 's/^LTS-HYPERV /Hyper-V: /' "$work/hyperv.res" >&2
if [ "$(wc -l < "$work/hyperv.res")" -ne 4 ] ||
   grep -q '^LTS-HYPERV [a-z_]* missing' "$work/hyperv.res"; then
    die "distro test FAILED: $distro boots $kver on QEMU's Hyper-V emulation, but a Hyper-V check failed"
fi
log "Hyper-V test passed: $kver detects Hyper-V and binds hv_balloon on QEMU's VMBus"
