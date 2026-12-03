wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.119.tar.xz
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.119.tar.sign
xz -dc linux-6.12.119.tar.xz | gpg --verify linux-6.12.119.tar.sign -    # optional: Signatur prüfen
tar xf linux-6.12.119.tar.xz
cd linux-6.12.119

cp /pfad/zur/wheezy.config .config
make olddefconfig
grep -E '^CONFIG_(LEGACY_VSYSCALL_XONLY|IP_NF_IPTABLES_LEGACY|DEBUG_INFO_NONE|DEVTMPFS_MOUNT)=|MODULE_COMPRESS' .config

make -j"$(nproc)" bindeb-pkg LOCALVERSION=-buster KDEB_COMPRESS=gzip
cd .. && ar t linux-image-6.12.119-buster_*.deb      # control.tar.gz, data.tar.gz

