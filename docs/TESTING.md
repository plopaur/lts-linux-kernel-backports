# Testing

CI runs both tests below for every distro of each build. A boot that does not
finish fails the build, and no release is made. If a distro's image or package
mirror cannot be reached (exit status 3), its test is skipped with a warning
in the run summary. One image per row of the
[test table](../README.md#distros-and-tests) is booted (CentOS 8 for CentOS 8 /
Stream 8), and CentOS 7 also as its first release, 7.0 (see
[Older releases](#older-releases)).

## Boot test

`tests/boot-test.sh <package>` boots the kernel of a built package in QEMU on
the oldest x86-64 CPU model (`qemu64`), or for i386 packages on a Pentium II
with PAE (`pentium2,+pae`: i686 and MMX, no SSE). It passes when the kernel
gets as far as "Unable to mount root fs" (there is no disk).

## Userspace boot test

`tests/distro-test.sh <distro> <package-dir>` boots the kernel with the real
userspace of a distribution: in a container of the distro's image
(`TEST_IMAGE` in `distros/<distro>.conf`) it installs the init system, udev and
the initrd tool (`TEST_SETUP`), then the kernel package with the distro's own
tools (`dpkg -i` with initramfs-tools, then its metapackage, or `rpm -i` plus `dracut`), and adds a
boot hook (`rc.local`). The container's file system
becomes an ext4 disk (`mke2fs -d`, no root needed) that QEMU boots with that
kernel and initrd. The test passes when the hook reports `LTS-BOOT-OK <uname -r>`
on the console, i.e. initrd, root mount, init and udev all worked; failed
systemd units are listed.

Before that, the package is installed twice in the same setup with a small
`/boot` (a tmpfs), to test the check its `preinst` or `%pre` makes
(`lib/scriptlets/`):

- 28 MB, enough for the kernel but not for the initrd: the package must refuse
  with its message and leave nothing behind. Then once more with
  `LTS_SKIP_BOOT_CHECK=1`: `dpkg` must fail, and the rpm's `%post` must warn that
  there is no complete initramfs (`rpm` itself reports success).
- 90 MB, enough for one kernel: it must install, with an initrd, and respect a
  user namespace setting that is there already. Then it is
  removed, which must leave none of its files in `/boot` and `/lib/modules`.

With `TEST_OLD_PKG=<package>`, an older version's kernel package of the same
variant, the kernel is installed as an upgrade: first the old package, then the
new one next to it, then the old one is removed. Both must have an initrd,
neither step may change a file of the other kernel, and nothing of the old one
may be left. The boot below then runs on that upgraded system. CI uses the newest
release with an older kernel version; without one (or if the download fails) the
kernel is installed alone, with a warning. Not covered: the boot menu (the
images have no boot loader), see [Boot menu test](#boot-menu-test).

A package that does not install or fails these checks fails the test; only a
problem before that (image, mirror) counts as setup problem.

The package's own install scripts must work too: the test fails if their
output shows that `depmod` failed (`depmod: FATAL`, `Did you run depmod?`),
that dracut could not add a module (`Failed to install module`) or that an rpm
scriptlet failed. The initrd the package's scripts build is host-only (RHEL
family) and only fits the container, so the test boots one of its own, built
after the install; this check is what covers the package's initrd.

The hook also checks the cgroup v1 memory and cpuset controllers: in the
hierarchy the init system mounted, or in one it mounts itself, it looks for a
file only the v1 interface has (`memory.limit_in_bytes`, `cpuset.cpus`). A
missing controller fails the test; `v2` in the output means the system uses
that controller on cgroup v2, so v1 cannot be checked there.

The hook also reports the sysctls behind the
[security defaults](INSTALLING.md#security-defaults) (user namespaces, io_uring,
perf, links). Each must have the kernel's built-in value, or the one in
`TEST_SYSCTL` in the distro's conf, which the package's sysctl file sets.

The test also lists the initrd (`lsinitramfs`, `lsinitrd`) and fails if
`hv_vmbus` or `hv_storvsc` is neither in it nor built into the kernel
(`modules.builtin`): without them a Hyper-V VM
finds no root disk (see [Hypervisors](../README.md#hypervisors)), and QEMU
cannot boot that path itself.

`TEST_PLATFORMS` (default `kvm`; CI: `kvm vmware hyperv`) boots the same disk
once per platform, each with the devices a VM of that hypervisor has. The hook
checks that each device's driver is bound, so the distro's udev loaded it; a
failed boot or check fails the test. The `kvm` boot always runs first.

| Platform | Root disk | Other devices | Also checked |
|---|---|---|---|
| `kvm` | virtio-blk | virtio-net, virtio-scsi, virtio-balloon, virtio-rng | under KVM: `Hypervisor detected: KVM`, `kvm-clock` |
| `vmware` | PVSCSI (`vmw_pvscsi`) | vmxnet3, LSI Logic SAS (`mptsas`), e1000 | – |
| `hyperv` | virtio-blk | QEMU's VMBus with a Hyper-V balloon | `Hypervisor detected: Microsoft Hyper-V`, `hyperv_clocksource_tsc_page`, `hv_balloon` |

- `vmware`: QEMU emulates VMware's storage and network adapters, so the root
  disk on PVSCSI also tests the initrd, but it cannot make the guest detect
  VMware (no VMware CPUID signature): the balloon, VMCI and the SVGA driver
  are not covered. LSI Logic SAS and e1000 are VMware's defaults for older
  guest types.
- `hyperv`: KVM with Hyper-V enlightenments
  (`-cpu host,kvm=off,hv-relaxed,...,hv-synic,hv-stimer,...`) and
  `-device vmbus-bridge -device hv-balloon`. `kvm=off` hides KVM's own
  signature, which Linux would otherwise prefer to Hyper-V's. QEMU has no
  Hyper-V storage or network devices. It needs KVM, as QEMU's VMBus needs
  KVM's Hyper-V SynIC; 32-bit kernels skip it.

The `kvm` boot's console log goes to `TEST_LOG`, the others' to
`<TEST_LOG without .log>-<platform>.log`. The devices of Xen and VirtualBox
cannot be emulated; for them, as for every guest driver, the
[config check](CONFIGS.md#config-check) makes sure the options are on.

64-bit kernels run under KVM when `/dev/kvm` is writable (about a minute per
distro), otherwise emulated (a few minutes). 32-bit kernels are always
emulated: under nested KVM on AMD hosts, such as the GitHub runners, every
32-bit PAE kernel crashes right after init starts
(`#PF: reserved bit violation`), Debian's and Ubuntu's own as well, while they
boot fine emulated. `TEST_ACCEL=kvm` or `TEST_ACCEL=tcg` overrides the choice.

```sh
tests/distro-test.sh debian-buster-10 out/deb
TEST_LOG=boot.log tests/distro-test.sh centos-7 out/el    # keep the console log
TEST_OLD_PKG=kernel6.12-plopaur-lts-el-6.12.123-3.x86_64.rpm tests/distro-test.sh centos-7 out/el   # upgrade
TEST_PLATFORMS="kvm vmware hyperv" tests/distro-test.sh centos-stream-9 out/el   # hyperv needs KVM
```

### Older releases

A distro can name older releases to test as well (`TEST_RELEASES` in its
conf, each with `TEST_IMAGE_<release>` and `TEST_SETUP_<release>`, dots as
underscores); `TEST_RELEASE=<release>` selects one, and CI runs each after the
distro's own test. CentOS 7 tests 7.0 (image `centos:7.0.1406`, only its
release repository, with grubby as in a minimal install): its systemd 208
`kernel-install` calls grubby's `new-kernel-pkg` before the kernel is in
`/boot`, where 7.9's copies it there first. That 7.0 image's curl cannot reach
vault.centos.org (TLS), so it uses the plain http mirror archive.kernel.org;
yum still checks the package signatures. The image's leftover
`/etc/dracut.conf.d/ami.conf` sets a fixed driver list that would keep
dracut from adding the usual modules, so the setup removes it.

```sh
TEST_RELEASE=7.0 tests/distro-test.sh centos-7 out/el
```

In CI the results are listed in the run summary, and the console logs are
uploaded as `distro-boot-logs-*`.

## Boot menu test

`tests/boot-menu-test.sh <cloud-image.qcow2> <kernel6.12-*.rpm>` installs the
package with `rpm -i` in a CentOS cloud image, which has a boot loader, and
reboots: the new kernel must be the default. Then it removes the package and
reboots again: the distribution's kernel must be back. Not part of the CI
builds; run it by hand (needs KVM, takes a few minutes). The images are at
<https://cloud.centos.org/centos/>. Revision 3 of 6.12.123 passed on CentOS 7, 8,
Stream 8 and Stream 9 (BIOS boot).

It also fails if a CPU microcode file (Intel, AMD) that the distribution's
kernel gets in its initramfs is missing in the new kernel's.

## Release notes test

The release notes are only written when a release is published. So that a
mistake shows up before that, `tests/release-notes-test.sh` runs
`.github/release-notes.sh` with sample file names and a fake `gh`, without
network or build, in a few seconds. It checks that every variant has its table
row and install commands, that all file names exist, that the links into
`docs/INSTALLING.md` and the README point to existing headings, and that a
missing package or an error from GitHub stops the script. CI runs it when the
script, the variants, the distros or these two documents change
(`.github/workflows/release-notes-check.yml`) and shows the sample notes in the
run summary.

```sh
tests/release-notes-test.sh sample.md    # also save the sample notes
```
