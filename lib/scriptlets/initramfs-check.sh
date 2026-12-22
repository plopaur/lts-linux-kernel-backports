# End of the rpm's %post (lib/rpm.sh): rpm reports success even if dracut could
# not write the initramfs, e.g. because /boot is full. Say so, loudly.
# CentOS 7.0's dracut leaves a cut-off file behind then: with less than 1 MB
# free (blocks - used, as root may use the reserved ones), test it, and delete
# it if it is damaged, so that nobody takes it for a good one.
if command -v dracut >/dev/null 2>&1; then
	found=
	for f in /boot/initramfs-@KVER@.img /boot/*/@KVER@/initrd /boot/efi/*/@KVER@/initrd /efi/*/@KVER@/initrd; do
		[ ! -s "$f" ] || found=$f
	done
	if [ -n "$found" ]; then
		free=$(df -Pk "$found" 2>/dev/null | { read -r _ && read -r _ b u _ && echo "$((b - u))"; }) || free=
		if [ -n "$free" ] && [ "$free" -lt 1024 ] && ! gzip -t "$found" 2>/dev/null; then
			rm -f "$found"
			found=
		fi
	fi
	if [ -z "$found" ]; then
		cat >&2 <<-MSG

		WARNING: no complete initramfs was created for Linux @KVER@.
		DO NOT REBOOT into it, it will most likely not boot. Is /boot full (df -h /boot)?
		How to repair it:
		https://github.com/plopaur/lts-linux-kernel-backports/blob/main/docs/INSTALLING.md#boot-was-full

		MSG
		exit 1
	fi
fi
