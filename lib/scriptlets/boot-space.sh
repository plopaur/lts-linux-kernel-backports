# Refuse to install when /boot has too little space: the kernel would end up
# without an initrd and not boot. Added to the deb's preinst and the rpm's %pre
# (lib/deb.sh, lib/rpm.sh), so nothing has been written yet when it fails.
# POSIX sh, only df, stat and uname; no percent signs (rpm macros).
# @KVER@: kernel release, @FILES_KB@: size of the kernel's own files in /boot,
# @INITRD_KB@: size to expect for the initrd.
lts_boot_space() {
	[ -d /boot ] || return 0
	free=$(df -Pk /boot 2>/dev/null | { read -r _ && read -r _ _ _ a _ && echo "$a"; }) || return 0
	case $free in ''|*[!0-9]*) return 0 ;; esac
	# The new initrd: the expected size, or as large as the largest one here
	# (firmware makes them larger); not the rescue and kdump images.
	initrd=@INITRD_KB@
	for f in /boot/initrd.img-* /boot/initramfs-*.img; do
		case $f in *rescue*|*kdump*) continue ;; esac
		[ -f "$f" ] || continue
		size=$(stat -c '%s' "$f" 2>/dev/null) || continue
		size=$((size / 1024))
		[ "$size" -le "$initrd" ] || initrd=$size
	done
	need=$((@FILES_KB@ + initrd))
	# A new revision replaces the files of the old one: the kernel, then the
	# initrd, are only there twice for a moment.
	if [ -e "/boot/vmlinuz-@KVER@" ]; then
		need=$initrd
		[ "$need" -ge @FILES_KB@ ] || need=@FILES_KB@
	fi
	need=$((need + 5120))
	[ "$free" -lt "$need" ] || return 0
	if [ -n "${LTS_SKIP_BOOT_CHECK:-}" ]; then
		echo "WARNING: only $((free / 1024)) MB free in /boot, about $((need / 1024)) MB needed (LTS_SKIP_BOOT_CHECK is set)" >&2
		return 0
	fi
	cat >&2 <<-MSG

	ERROR: not enough space in /boot for Linux @KVER@:
	$((free / 1024)) MB free, about $((need / 1024)) MB needed. Nothing was installed.

	Remove an older kernel first, but keep the running one ($(uname -r))
	and one of the distribution's own as fallback. How to do that:
	https://github.com/plopaur/lts-linux-kernel-backports/blob/main/docs/INSTALLING.md#space-in-boot
	To install anyway, set LTS_SKIP_BOOT_CHECK=1 (sudo LTS_SKIP_BOOT_CHECK=1 ...).

	MSG
	return 1
}
# dpkg also calls the preinst to undo a failed upgrade: never fail then.
case "${1:-}" in
	abort-*) ;;
	*) lts_boot_space || exit 1 ;;
esac
