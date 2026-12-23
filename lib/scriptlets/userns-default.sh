# Keep the distribution's own rule for user namespaces: Debian 7-10 let only
# root create them, CentOS 7 nobody; the kernel of these packages, one for all
# releases of a family, lets every user. Added to the deb's postinst and to the
# rpm's %post (lib/deb.sh, lib/rpm.sh). Writes a sysctl file, unless the
# administrator has a setting already. It applies from the next boot.
# POSIX sh; no percent signs (rpm macros).
lts_userns_default() {
	conf=/etc/sysctl.d/90-lts-userns.conf
	[ -r /etc/os-release ] && [ -d /etc/sysctl.d ] || return 0
	os=$(. /etc/os-release && echo "${ID:-} ${VERSION_ID:-}") || return 0
	case $os in
		'debian 7'|'debian 8'|'debian 9'|'debian 10') key=kernel.unprivileged_userns_clone ;;
		'centos 7') key=user.max_user_namespaces ;;
		*) return 0 ;;
	esac
	# Our file from an earlier kernel, perhaps changed: never touch it.
	[ ! -e "$conf" ] || return 0
	# Either setting made by the administrator, in any form sysctl reads.
	for f in /etc/sysctl.conf /etc/sysctl.d/*.conf /run/sysctl.d/*.conf /usr/local/lib/sysctl.d/*.conf \
			/usr/lib/sysctl.d/*.conf /lib/sysctl.d/*.conf; do
		[ -f "$f" ] || continue
		if grep -Eq '^[[:space:]]*-?(kernel[./]unprivileged_userns_clone|user[./]max_user_namespaces)[[:space:]]*=' "$f"; then
			return 0
		fi
	done
	# Allowed on the running distribution kernel (set by hand or by a script, or
	# a newer backports kernel): keep it so. Only if that kernel is installed
	# here (not in a container or chroot), and not one of ours, where it is
	# allowed anyway.
	run=$(uname -r)
	case $run in
		*-plopaur-lts-*) ;;
		*)	now=0
			if [ -d "/lib/modules/$run" ]; then
				now=$(cat "/proc/sys/$(echo "$key" | tr . /)" 2>/dev/null) || now=0
			fi
			[ "$now" = 0 ] || return 0 ;;
	esac
	cat > "$conf" <<-CONF || return 0
	# Written by the kernel package of Linux @KVER@ from
	# https://github.com/plopaur/lts-linux-kernel-backports
	# Only root may create user namespaces (CentOS 7: nobody), as with this
	# distribution's own kernels. To allow them change the value, do not delete
	# the file: the next kernel package would write it again. Delete it after an
	# upgrade to a newer release of the distribution. More:
	# https://github.com/plopaur/lts-linux-kernel-backports/blob/main/docs/INSTALLING.md#user-namespaces
	$key = 0
	CONF
	echo "User namespaces stay restricted as with the distribution's own kernels: $conf"
}
# dpkg also calls the postinst to undo a failed upgrade or removal: nothing to do then.
case "${1:-}" in
	abort-*) ;;
	*) lts_userns_default ;;
esac
