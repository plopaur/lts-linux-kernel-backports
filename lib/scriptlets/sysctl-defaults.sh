# Keep the distribution's own security defaults where they differ within a
# family, so that the kernel, one for several releases, cannot have them built in:
# - user namespaces: Debian 7-10 let only root create them, CentOS 7 nobody;
# - io_uring: off on CentOS Stream 9, not there at all on CentOS 7 and 8.
# Added to the deb's postinst and to the rpm's %post (lib/deb.sh, lib/rpm.sh).
# Writes one sysctl file per setting, unless the administrator has the setting
# already. It applies from the next boot. POSIX sh; no percent signs (rpm macros).

# lts_sysctl_default <topic> <key> <value> <other key or ""> <who may use it>
lts_sysctl_default() {
	conf=/etc/sysctl.d/90-lts-$1.conf
	# Our file from an earlier kernel, perhaps changed: never touch it.
	[ ! -e "$conf" ] || return 0
	# The setting made by the administrator, in any form sysctl reads.
	keys=$(echo "$2${4:+|$4}" | sed 's,[.],[./],g')
	for f in /etc/sysctl.conf /etc/sysctl.d/*.conf /run/sysctl.d/*.conf /usr/local/lib/sysctl.d/*.conf \
			/usr/lib/sysctl.d/*.conf /lib/sysctl.d/*.conf; do
		[ -f "$f" ] || continue
		if grep -Eq "^[[:space:]]*-?($keys)[[:space:]]*=" "$f"; then
			return 0
		fi
	done
	# Another value on the running distribution kernel (set by hand or by a
	# script, or a newer backports kernel): keep it so. Only if that kernel is
	# installed here (not in a container or chroot), and not one of ours, which
	# does not have the distribution's default.
	run=$(uname -r)
	case $run in
		*-plopaur-lts-*) ;;
		*)	if [ -d "/lib/modules/$run" ]; then
				now=$(cat "/proc/sys/$(echo "$2" | tr . /)" 2>/dev/null) || now=$3
				[ "$now" = "$3" ] || return 0
			fi ;;
	esac
	cat > "$conf" <<-CONF || return 0
	# Written by the kernel package of Linux @KVER@ from
	# https://github.com/plopaur/lts-linux-kernel-backports
	# $5, as with this distribution's own kernels.
	# To allow more change the value, do not delete the file: the next kernel
	# package would write it again. Delete it after an upgrade to a newer
	# release of the distribution. More:
	# https://github.com/plopaur/lts-linux-kernel-backports/blob/main/docs/INSTALLING.md#security-defaults
	$2 = $3
	CONF
	echo "$5, as with the distribution's own kernels: $conf"
}

lts_sysctl_defaults() {
	[ -r /etc/os-release ] && [ -d /etc/sysctl.d ] || return 0
	os=$(. /etc/os-release && echo "${ID:-} ${VERSION_ID:-}") || return 0
	case $os in
		'debian 7'|'debian 8'|'debian 9'|'debian 10')
			lts_sysctl_default userns kernel.unprivileged_userns_clone 0 user.max_user_namespaces \
				'Only root may create user namespaces' ;;
		'centos 7')
			lts_sysctl_default userns user.max_user_namespaces 0 kernel.unprivileged_userns_clone \
				'Nobody may create user namespaces' ;;
	esac
	case $os in
		'centos 7'|'centos 8'|'centos 9')
			lts_sysctl_default io-uring kernel.io_uring_disabled 2 '' 'Nobody may use io_uring' ;;
	esac
}

# dpkg also calls the postinst to undo a failed upgrade or removal: nothing to do then.
case "${1:-}" in
	abort-*) ;;
	*) lts_sysctl_defaults ;;
esac
