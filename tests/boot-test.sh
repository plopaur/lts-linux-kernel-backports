#!/usr/bin/env bash
# Boot the kernel from a built package in QEMU on the oldest x86-64 CPU model.
#
# Usage: tests/boot-test.sh <linux-image-*.deb | kernel-*.rpm>
#
# qemu64 has no SSE4, POPCNT, AVX or BMI. A kernel compiled for a newer CPU
# level resets before printing anything. There is no root disk, so a good
# kernel ends with "Unable to mount root fs"; that is the success condition.
# QEMU_CPU overrides the CPU model (e.g. QEMU_CPU=max to compare).
set -euo pipefail

pkg=$(readlink -f "${1:?usage: $0 <linux-image-*.deb | kernel-*.rpm>}")
cpu=${QEMU_CPU:-qemu64}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

case $pkg in
    *.deb) dpkg-deb --fsys-tarfile "$pkg" | tar -x -C "$tmp" --wildcards './boot/vmlinuz-*' ;;
    *.rpm) (cd "$tmp" && rpm2cpio "$pkg" | cpio -id --quiet '*/vmlinuz') ;;
    *)     echo "unknown package type: $pkg" >&2; exit 2 ;;
esac
kernel=$(find "$tmp" -type f -name 'vmlinuz*' | head -n1)
[ -n "$kernel" ] || { echo "no vmlinuz in $pkg" >&2; exit 2; }

echo "booting ${kernel#"$tmp"/} on QEMU CPU '$cpu' (no KVM, takes a minute)"
# panic=-1 reboots at once on the expected panic; -no-reboot then ends QEMU.
timeout 600 qemu-system-x86_64 -cpu "$cpu" -m 1024 -nographic -no-reboot \
    -kernel "$kernel" -append "console=ttyS0 panic=-1 root=/dev/nonexistent" \
    </dev/null >"$tmp/boot.log" 2>&1 || true

if grep -aq 'Unable to mount root fs' "$tmp/boot.log"; then
    grep -a -m1 'Linux version' "$tmp/boot.log" | sed 's/^.*\] //'
    echo "boot test passed: kernel starts on CPU '$cpu'"
else
    echo "boot test FAILED: kernel did not start on CPU '$cpu'. Last output:" >&2
    tail -n 20 "$tmp/boot.log" | tr -d '\r' >&2
    exit 1
fi
