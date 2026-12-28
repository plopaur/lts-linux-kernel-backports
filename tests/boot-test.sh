#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Boot the kernel from a built package in QEMU on the oldest CPU model it targets.
#
# Usage: tests/boot-test.sh <linux-image-*.deb | kernel6.12-*.rpm>
#
# 64-bit packages boot on qemu64 (no SSE4, POPCNT, AVX or BMI), 32-bit (i386)
# packages on a Pentium II with PAE (i686 with MMX, no SSE). A kernel compiled
# for a newer CPU level resets or stops before it mounts root. There is no root
# disk, so a good kernel ends with "Unable to mount root fs"; that is the
# success condition. QEMU_CPU overrides the CPU model (e.g. QEMU_CPU=max).
set -euo pipefail

pkg=$(readlink -f "${1:?usage: $0 <linux-image-*.deb | kernel6.12-*.rpm>}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

case $pkg in
    *.deb) arch=$(dpkg-deb -f "$pkg" Architecture)
           dpkg-deb --fsys-tarfile "$pkg" | tar -x -C "$tmp" --wildcards './boot/vmlinuz-*' ;;
    *.rpm) arch=$(rpm -qp --qf '%{ARCH}' "$pkg" 2>/dev/null)
           (cd "$tmp" && rpm2cpio "$pkg" | cpio -id --quiet '*/vmlinuz') ;;
    *)     echo "unknown package type: $pkg" >&2; exit 2 ;;
esac
case $arch in
    amd64|x86_64)    qemu=qemu-system-x86_64 cpu=${QEMU_CPU:-qemu64} ;;
    i386|i686|i586)  qemu=qemu-system-i386 cpu=${QEMU_CPU:-pentium2,+pae} ;;
    *)               echo "unsupported architecture '$arch' in $pkg" >&2; exit 2 ;;
esac
kernel=$(find "$tmp" -type f -name 'vmlinuz*' | head -n1)
[ -n "$kernel" ] || { echo "no vmlinuz in $pkg" >&2; exit 2; }

echo "booting ${kernel#"$tmp"/} on QEMU CPU '$cpu' (no KVM, takes a minute)"
# panic=-1 reboots at once on the expected panic; -no-reboot then ends QEMU.
timeout 600 "$qemu" -cpu "$cpu" -m 1024 -nographic -no-reboot \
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
