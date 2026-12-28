#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Install a kernel package in a distribution's cloud image and let its own boot
# loader choose: does the new kernel boot by default, and the distribution's
# again once the package is removed? And does its initramfs have the CPU
# microcode, if the distribution's kernel gets it there?
#
# Usage: tests/boot-menu-test.sh <cloud-image.qcow2> <kernel6.12-*.rpm>
#
# For CentOS 7 and later (rpm). The image is not changed (QEMU writes to an
# overlay). Needs qemu-system-x86, qemu-utils and genisoimage, and KVM to be fast.
# Exit status: 0 passed, 1 failed, 3 the image did not get as far as the install.
set -euo pipefail

[ $# = 2 ] || { echo "usage: $0 <cloud-image.qcow2> <kernel6.12-*.rpm>" >&2; exit 2; }
image=$(readlink -f "$1") pkg=$(readlink -f "$2")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Runs at the end of every boot of the VM (cloud-init), one step per boot.
cat > "$tmp/step.sh" <<'GUEST'
#!/bin/bash
# A serial port of its own: the login prompt on ttyS0 hangs up everybody else there.
exec > /dev/ttyS1 2>&1
dir=/var/lib/boot-menu-test
say() { echo "$*"; }
end() { say "$*"; sync; systemctl poweroff; exit; }
show() {
    say "$1: default $(grubby --default-kernel)"
    grubby --info=ALL | grep -E '^(index|kernel|title)=' | sed 's/^/    /'
}
# The microcode files at the start of an initramfs.
microcode() { lsinitrd "$1" 2>/dev/null | grep -oE 'kernel/x86/microcode/[A-Za-z]+\.bin' | sort -u; }
mkdir -p $dir
case $(cat $dir/step 2>/dev/null) in
    "")
        uname -r > $dir/distro
        . /etc/os-release
        say "$PRETTY_NAME, kernel $(uname -r), $([ -d /sys/firmware/efi ] && echo UEFI || echo BIOS)"
        grep -E '^(UPDATEDEFAULT|DEFAULTKERNEL)=' /etc/sysconfig/kernel | sed 's/^/    /'
        show "before"
        mkdir -p /mnt/seed && mount -o ro /dev/disk/by-label/cidata /mnt/seed
        rpm -qp --qf '%{NAME}-%{VERSION}-%{RELEASE}' /mnt/seed/kernel.rpm > $dir/package
        rpm -qpl /mnt/seed/kernel.rpm | sed -n 's|^/lib/modules/\([^/]*\)/vmlinuz$|\1|p' > $dir/kver
        say "installing $(cat $dir/package)"
        rpm -i /mnt/seed/kernel.rpm || end "FAILED: the package does not install"
        ls /boot/initramfs-"$(cat $dir/kver)".img || end "FAILED: no initramfs"
        # Compare with a new initramfs for the distribution's kernel, built the same way.
        dracut -f /var/tmp/distro.img "$(uname -r)"
        distro_mc=$(microcode /var/tmp/distro.img)
        new_mc=$(microcode /boot/initramfs-"$(cat $dir/kver)".img)
        say "microcode in the initramfs: distribution's kernel" ${distro_mc:-none}
        say "microcode in the initramfs: new kernel" ${new_mc:-none}
        for f in $distro_mc; do
            case $new_mc in *"$f"*) ;; *) end "FAILED: no $f in the new kernel's initramfs" ;; esac
        done
        show "installed"
        echo installed > $dir/step ;;
    installed)
        say "booted by default after the install: $(uname -r)"
        [ "$(uname -r)" = "$(cat $dir/kver)" ] || end "FAILED: the new kernel is not the default"
        rpm -e "$(cat $dir/package)" || end "FAILED: the package cannot be removed"
        show "removed"
        echo removed > $dir/step ;;
    removed)
        say "booted by default after the removal: $(uname -r)"
        [ "$(uname -r)" = "$(cat $dir/distro)" ] || end "FAILED: not the distribution's kernel"
        end "PASSED" ;;
esac
sync
systemctl reboot
GUEST

{
    printf '#cloud-config\nwrite_files:\n'
    printf -- '- path: /var/lib/cloud/scripts/per-boot/boot-menu-test.sh\n'
    printf '  permissions: "0755"\n  encoding: b64\n  content: %s\n' "$(base64 -w0 "$tmp/step.sh")"
} > "$tmp/user-data"
echo "instance-id: boot-menu-test" > "$tmp/meta-data"
cp "$pkg" "$tmp/kernel.rpm"
genisoimage -quiet -V cidata -J -r -o "$tmp/seed.iso" "$tmp/user-data" "$tmp/meta-data" "$tmp/kernel.rpm"
qemu-img create -q -f qcow2 -F qcow2 -b "$image" "$tmp/disk.qcow2"

accel=(-cpu max)
[ ! -w /dev/kvm ] || accel=(-enable-kvm -cpu host)
timeout "${TEST_TIMEOUT:-900}" qemu-system-x86_64 "${accel[@]}" -m 2048 -smp 2 \
    -display none -monitor none -serial "file:$tmp/console.log" -serial "file:$tmp/test.log" \
    -drive file="$tmp/disk.qcow2",if=virtio,format=qcow2 \
    -drive file="$tmp/seed.iso",media=cdrom,readonly=on \
    -nic user,model=virtio-net-pci </dev/null || echo "QEMU ended with status $?"

[ -z "${TEST_LOG:-}" ] || cp "$tmp/console.log" "$TEST_LOG"
tr -d '\r' < "$tmp/test.log" | tee "$tmp/result"
if grep -qx PASSED "$tmp/result"; then
    echo "boot menu test passed"
    exit 0
fi
echo "Last output of the console:" >&2
tail -n 40 "$tmp/console.log" | tr -d '\r' >&2
if grep -q '^installing ' "$tmp/result"; then
    echo "boot menu test FAILED" >&2
    exit 1
fi
echo "the image did not start the test" >&2
exit 3
