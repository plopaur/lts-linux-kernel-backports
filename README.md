# lts-linux-kernel-backports

Build the latest longterm (LTS) Linux kernel and package it so it installs and
boots on older Debian, Ubuntu and RHEL-family releases, including ones whose
own kernels are long out of support.

## Why

New Linux kernel vulnerabilities (CVEs) are published constantly, and the
kernels of end-of-life distributions no longer receive fixes. A current LTS
kernel gets the fixes that are backported to its series: 6.12 is maintained
on kernel.org until December 2028 (projected). Running it is better than doing
nothing while important applications and services are being migrated to a
supported distribution as soon as possible.

It is a stopgap, not a replacement for migration: everything outside the
kernel (glibc, OpenSSL, OpenSSH, servers, libraries) stays unpatched on an
unsupported release. Where available, extended security support (e.g.
Freexian ELTS for Debian, Ubuntu Pro/ESM for Ubuntu) also covers userspace.
The distribution vendor does not support a foreign kernel, external modules
(DKMS, proprietary drivers) may not build for it, and it is not signed for
[Secure Boot](#secure-boot). Test each kernel on a non-critical system first
and keep the distribution's own kernel installed as a fallback.

## Distros and tests

| Distro                  | VMware | KVM | Bare metal | VMware 32-bit | KVM 32-bit | Bare metal 32-bit |
|-------------------------|:------:|:---:|:----------:|:-------------:|:----------:|:-----------------:|
| Debian 7 "wheezy"       | [✅](https://github.com/plopaur/lts-linux-kernel-backports/issues/4) |     |            |               |            |                   |
| Debian 8 "jessie"       |        |     |            |               |            |                   |
| Debian 9 "stretch"      |        |     |            |               |            |                   |
| Debian 10 "buster"      | [✅](https://github.com/plopaur/lts-linux-kernel-backports/issues/5) |     |            |               |            |                   |
| Debian 11 "bullseye"    |        |     |            |               |            |                   |
| Debian 12 "bookworm"    |        |     |            |               |            |                   |
| Ubuntu 14.04 "trusty"   | [✅](https://github.com/plopaur/lts-linux-kernel-backports/issues/6) |     |            |               |            |                   |
| Ubuntu 16.04 "xenial"   |        |     |            |               |            |                   |
| Ubuntu 18.04 "bionic"   |        |     |            |               |            |                   |
| Ubuntu 20.04 "focal"    |        |     |            |       –       |     –      |         –         |
| Ubuntu 22.04 "jammy"    |        |     |            |       –       |     –      |         –         |
| Ubuntu 24.04 "noble"    |        |     |            |       –       |     –      |         –         |
| CentOS 7                |        |     |            |       –       |     –      |         –         |
| CentOS 8 / Stream 8     |        |     |            |       –       |     –      |         –         |
| CentOS Stream 9         |        |     |            |       –       |     –      |         –         |

✅: someone installed a release (v6.12.120-2 or later) by hand on that
distribution, in a VMware VM, a KVM/QEMU VM or on bare metal, and it booted
and worked; the ✅ links to the test report where there is one. It stays until
a later report says the distro broke. "–": there is no 32-bit build for that
distro. In production use: Debian 7, Debian 10 and Ubuntu 14.04 (64-bit, VMware).
Tested a kernel? Please open a [test report](https://github.com/plopaur/lts-linux-kernel-backports/issues/new?template=test-report.yml),
whether it works or not.

Every release is also checked by CI before it is published, for every distro
in the table: the packages are built with the distro's compatibility checks,
the kernel boots in QEMU on the oldest supported CPU, and the distro's own
userspace boots with it. A release is published only when all of this passes
(see [How it is tested](#how-it-is-tested)). This shows that a distro boots
with the kernel, not that it works in real use.

## Installing

Ready-built packages are on the
[releases page](https://github.com/plopaur/lts-linux-kernel-backports/releases);
each release's notes contain these commands with the exact file names for
every [variant](#variants). Install with `-i`: the distribution's own kernel
stays installed as fallback.

Download and check the packages on a recent machine and copy them to the old
target with `scp`: old releases often fail to download from GitHub over HTTPS
because their SSL libraries and CA certificates are outdated.

Debian and Ubuntu (64-bit; the 32-bit packages end in `-deb-686-pae_..._i386.deb`):

```sh
# on a recent machine: download and check (version and revision of the release)
v=6.12.121 r=1 s=deb      # Ubuntu: s=ubuntu
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v$v-$r
curl -fL --remote-name-all \
     "$base/linux-image-$v-plopaur-lts-${s}_$v-${r}_amd64.deb" \
     "$base/linux-headers-$v-plopaur-lts-${s}_$v-${r}_amd64.deb" \
     "$base/SHA256SUMS"
grep -E " linux-(image|headers)-$v-plopaur-lts-${s}_" SHA256SUMS | sha256sum -c -
scp linux-*-$v-plopaur-lts-${s}_$v-${r}_amd64.deb old-host:

# on the old target
v=6.12.121 r=1 s=deb      # Ubuntu: s=ubuntu
sudo dpkg -i linux-*-$v-plopaur-lts-${s}_$v-${r}_amd64.deb
```

CentOS (`el`):

```sh
# on a recent machine: download and check
v=6.12.121 r=1 k=el
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v$v-$r
curl -fL --remote-name-all \
     "$base/kernel-${v}_plopaur_lts_$k-$r.x86_64.rpm" \
     "$base/kernel-devel-${v}_plopaur_lts_$k-$r.x86_64.rpm" \
     "$base/SHA256SUMS"
grep -E " kernel(-devel)?-${v}_plopaur_lts_$k-" SHA256SUMS | sha256sum -c -
scp kernel-*${v}_plopaur_lts_$k-$r.x86_64.rpm old-host:

# on the old target (kernel-devel only for external modules, e.g. DKMS)
v=6.12.121 r=1 k=el
sudo rpm -ivh kernel-*${v}_plopaur_lts_$k-$r.x86_64.rpm
sudo grubby --default-kernel     # RHEL family: %post ran kernel-install (dracut + boot entry)
```

### Checking the downloads

- `SHA256SUMS` comes from the same release as the packages, so it only shows
  that a download is complete, not who built it. Every file of a release also
  has a signed [build provenance attestation](https://docs.github.com/en/actions/security-for-github-actions/using-artifact-attestations)
  that ties it to this repository, the commit and the workflow run that built
  it. Check it on the recent machine with the GitHub CLI:
  `gh attestation verify <file> --repo plopaur/lts-linux-kernel-backports`.
- The `grep ... | sha256sum -c -` check works with any coreutils.
  `sha256sum -c SHA256SUMS --ignore-missing` would be shorter, but
  `--ignore-missing` needs coreutils 8.25 or later, which wheezy (8.13),
  trusty (8.21) and CentOS 7 (8.22) do not have.
- Each release also contains the kernel source it was built from
  (`linux-<version>.tar.xz`, unmodified from kernel.org, with its signature
  `linux-<version>.tar.sign`); the configs and scripts are this repository at
  the release tag.

### Headers and external modules

`linux-headers` / `kernel-devel` are only needed to build external modules
(e.g. DKMS). The headers for user programs (`linux-libc-dev`, rpm
`kernel-headers`) are not shipped: they would replace the distribution's own,
which glibc and every program on the system are built against. To build a
program against the new kernel's interfaces, run `make headers_install
INSTALL_HDR_PATH=<dir>` in the kernel source attached to the release.

Building external modules on the target needs **gcc 14 or later**: the kernel
is built with gcc 15, and module builds use its compiler flags (e.g.
`-fmin-function-alignment`). The host programs in these packages (modpost,
sign-file, objtool, ...) are statically linked, so the target's glibc does not
matter. gcc 14 is available on Ubuntu 24.04 (`gcc-14`) and CentOS Stream 8 and 9
(`gcc-toolset-14`, then `source /opt/rh/gcc-toolset-14/enable`).
On Debian 7-12, Ubuntu 14.04-22.04 and CentOS 7 there is none: build external
modules on a recent machine against the same `linux-headers` package instead,
or include them in the kernel config.

### CPU microcode

The new kernel has the software mitigations for the CPU vulnerabilities found
since the old distribution kernels (Spectre variants, MDS, Retbleed, Downfall,
Inception, RFDS, ...), but many of them only work together with a microcode
update of the CPU. The microcode packages of old releases are years out of
date, so the kernel then reports "no microcode" and the vulnerability stays
open. Check it after the first boot:

```sh
grep . /sys/devices/system/cpu/vulnerabilities/*   # look for "Vulnerable", above all "no microcode"
dmesg | grep microcode                             # "Current revision: 0x..."; "Updated early from: 0x..."
                                                   # means the initrd brought newer microcode
```

The kernel takes microcode only from the BIOS/UEFI or early from the initrd.
Loading it on the running system (late loading) is off, as in the current
distribution kernels; the older ones (e.g. CentOS 7 and 8, Debian 7-10)
allowed it, so a tool that loads microcode at runtime, such as CentOS 7's
`microcode.service`, finds no interface and may report an error. After any
of the steps below, rebuild the initrd and reboot.

- **Physical machines:** a BIOS/UEFI update from the vendor brings current
  microcode and works for every distribution. For many AMD desktop and laptop
  CPUs it is the only way: AMD publishes Linux microcode files mostly for
  server CPUs.
- **Debian, Ubuntu:** install `intel-microcode` or `amd64-microcode` (Debian:
  section `non-free`, from Debian 12 `non-free-firmware`); their initramfs hook
  puts the microcode into the initrd. Supported releases (Debian 12, Ubuntu
  22.04 and 24.04) get updates of these packages as security updates; Ubuntu
  14.04-20.04 with Ubuntu Pro (ESM). For the older Debian releases, take the
  package of the oldest supported release if its dependencies can be met.
  Then `sudo update-initramfs -u -k all`.
- **RHEL family:** `microcode_ctl` (Intel) and `linux-firmware` (AMD); dracut
  adds the microcode to the initrd. CentOS 7 and 8 get no updates any more.
  Intel publishes its microcode at
  [Intel-Linux-Processor-Microcode-Data-Files](https://github.com/intel/Intel-Linux-Processor-Microcode-Data-Files):
  copy its `intel-ucode/` files to `/lib/firmware/intel-ucode/`, then
  `sudo dracut -f --early-microcode --kver <new kernel version>`.
- **Virtual machines:** a guest cannot load microcode; it runs with the
  host's. Update the host (BIOS/UEFI and microcode, or the hypervisor's own
  patches such as ESXi updates), and make sure the VM's CPU model passes the
  mitigation features to the guest (KVM/libvirt: `host-passthrough` or
  `host-model`; VMware: the VM hardware version and EVC mode). New CPU features
  often only reach a VM after a full power off and on, not after a reboot
  from inside.

### Secure Boot

The kernels are not signed for UEFI Secure Boot. On a machine or VM that boots
with Secure Boot on (`mokutil --sb-state` shows `SecureBoot enabled`), shim and
GRUB refuse to start them, typically with `bad shim signature`; the
distribution's kernel stays in the menu and still boots. Either turn Secure
Boot off in the firmware or VM settings, or sign the kernel with a key of your
own and enroll it as a Machine Owner Key:

```sh
# once: create a key and enroll it (asks for a one-time password, which the
# MOK manager wants at the next boot)
openssl req -new -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=local kernel signing/" \
    -keyout MOK.key -outform DER -out MOK.der
sudo mokutil --import MOK.der
# for each installed kernel
openssl x509 -inform DER -in MOK.der -out MOK.pem
sudo sbsign --key MOK.key --cert MOK.pem --output /boot/vmlinuz-<uname -r> /boot/vmlinuz-<uname -r>
```

`sbsign` is in the `sbsigntool` package (Debian/Ubuntu) or `sbsigntools`
(EPEL); keep `MOK.key` off the machine if you can.

With Secure Boot on, the kernel also loads only signed modules (the IMA
architecture policy enforces module signatures then, although
`CONFIG_MODULE_SIG_FORCE` is off). Its own modules are signed with a key made
during each build; an external module (e.g. from DKMS) must be signed with an
enrolled MOK. The kernel trusts MOKs for modules
(`CONFIG_INTEGRITY_MACHINE_KEYRING`) only if shim says so with the
`MokListTrustedRT` variable. Older shims do not set it; the MOKs then end up in
the `.platform` keyring, which is not used for modules, and a module signed
with one is refused. `sudo keyctl show %:.machine` (package `keyutils`) lists
the MOKs the kernel trusts for modules.
Without Secure Boot, unsigned modules load and only taint the kernel.

### Hyper-V and Azure

All variants have the Hyper-V and Azure guest drivers as modules: VMBus,
storage (`hv_storvsc`), network (`hv_netvsc`), keyboard, mouse, display,
memory balloon, the integration services (`hv_utils`) and vsock. The 64-bit
variants also have PCI passthrough and Accelerated Networking (`pci-hyperv`,
`mana` for Azure's MANA network adapter). None of this has been booted on
real Hyper-V. The [userspace boot test](#userspace-boot-test) boots the 64-bit
kernels on QEMU's Hyper-V emulation (the `hyperv` platform), which covers Hyper-V detection, its
clocksource, the VMBus and the balloon driver, but QEMU has no Hyper-V storage
or network devices: for those the test only checks that `hv_vmbus` and
`hv_storvsc` are built in or in the initrd; without them the VM finds no root
disk. Test reports from Hyper-V or Azure are welcome.

- **Secure Boot:** Hyper-V generation 2 VMs boot with Secure Boot on by
  default, and so do Azure Trusted Launch VMs, so the new kernel does not start
  there until Secure Boot is turned off in the VM's security settings or the
  kernel is signed with a MOK (see [Secure Boot](#secure-boot)). Generation 1
  VMs have no Secure Boot.
- **Integration service daemons** (KVP: the host sees the guest's IP addresses
  and name; VSS: consistent backups) come from the distribution. Debian's and
  the RHEL family's `hyperv-daemons` work with any kernel. Ubuntu's
  `linux-cloud-tools-common` only has wrapper scripts that start
  `/usr/lib/linux-tools/$(uname -r)/<daemon>`, so with the new kernel they stop
  with `hv_kvp_daemon not found for kernel ...`. The stock kernel's daemons
  use interfaces 6.12 still has; linking them for the new kernel should work
  (not tested):

  ```sh
  new=6.12.121-plopaur-lts-ubuntu
  old=$(dirname "$(ls /usr/lib/linux-tools/*/hv_kvp_daemon | sort -V | tail -n 1)")
  sudo mkdir -p /usr/lib/linux-tools/$new
  for f in hv_kvp_daemon hv_vss_daemon lsvmbus; do sudo ln -s "$old/$f" /usr/lib/linux-tools/$new/; done
  ```
- **File copy from the host** (`Copy-VMFile`, guest service interface) does
  not work with the daemons of these releases: since 6.10 the kernel has no
  `hv_fcopy` driver any more; file copy goes through `uio_hv_generic` and the
  new `hv_fcopy_uio_daemon`, which none of them ships.

## Variants

All distros share four kernel builds (variants); every distro of a variant
gets the same packages, built from `configs/<variant>.config`:

| Variant       | For                                     | Based on the config of    | Kernel release (`uname -r`)         | Format       | Default LSM |
|---------------|-----------------------------------------|---------------------------|-------------------------------------|--------------|-------------|
| `deb`         | Debian 7-12                             | Debian 12 6.12 (amd64)    | `<version>-plopaur-lts-deb`         | .deb, amd64  | AppArmor    |
| `ubuntu`      | Ubuntu 14.04-24.04                      | Ubuntu 24.04 6.8          | `<version>-plopaur-lts-ubuntu`      | .deb, amd64  | AppArmor    |
| `deb-686-pae` | Debian 7-12, Ubuntu 14.04-18.04         | Debian 12 6.1 (686-pae)   | `<version>-plopaur-lts-deb-686-pae` | .deb, i386   | AppArmor    |
| `el`          | CentOS 7, 8 / Stream 8, Stream 9        | CentOS Stream 9 5.14      | `<version>-plopaur-lts-el`          | .rpm, x86_64 | SELinux     |

Each variant is meant as a drop-in replacement for the distributions' own
kernels, so its config is the distribution's own config of the newest kernel
of the family, carried over to 6.12 (new options get their defaults), plus:

- every module that any kernel of the variant's distros had and that still
  exists in 6.12, e.g. the drivers CentOS 7 still had and RHEL 9 dropped, or
  those of Ubuntu's 32-bit kernels in `deb-686-pae`;
- the guest drivers of all common hypervisors and clouds (KVM/virtio, Hyper-V,
  VMware, VirtualBox, Xen, AWS, Google), also those the old kernels lacked;
- the options the old userspace needs (`REQUIRED_OPTS`, see below), no debug
  info and no BTF, no module compression, and modules signed at build time.

How the configs are generated, and how to regenerate them, is described in
[How the configs are generated](#how-the-configs-are-generated).

So the defaults follow the distribution: e.g. HZ 250 and ORC unwinder on
Debian, HZ 1000 and frame pointers on Ubuntu, `PREEMPT_VOLUNTARY` everywhere,
SELinux on the RHEL family so file labels keep being maintained as with the
stock kernel. Options that only distribution patches provide (Secure Boot
lockdown, RHEL's `RHEL_DIFFERENCES`, Debian's runtime switch for x32, which is
therefore off) cannot be carried over.

`deb-686-pae` is for the Debian and Ubuntu releases that still had 32-bit
kernels. It matches Debian's own `686-pae` flavor: i686 CPU with PAE (Pentium
Pro and later, except some early Pentium M and VIA C3 models; check with
`grep -w pae /proc/cpuinfo`), up to 64 GB RAM and the NX bit.

On 32-bit Ubuntu it has the modules of Ubuntu's own i386 kernels and the same
HZ, preemption model and CPU type, but Debian's defaults in a few settings that
can be changed at runtime or on the kernel command line. To get Ubuntu's back:

| Setting                       | Ubuntu i386 | `deb-686-pae` | Ubuntu's value back                                       |
|-------------------------------|-------------|---------------|-----------------------------------------------------------|
| Transparent huge pages        | madvise     | always        | boot with `transparent_hugepage=madvise`                  |
| `dmesg` for normal users      | allowed     | root only     | `sysctl kernel.dmesg_restrict=0` (in `/etc/sysctl.d/`)    |
| `/dev/mem` on device memory   | allowed     | restricted    | boot with `iomem=relaxed`                                 |
| Serial ports set up at boot   | 32          | 4             | boot with `8250.nr_uarts=32`                              |

Ubuntu 14.04 used `always` for transparent huge pages, like Debian.

**Outlook for 32-bit:** Linux 6.12 is supported until December 2028. The next
LTS series no longer has two things `deb-686-pae` uses today: 64 GB high memory
(`HIGHMEM64G`; a 32-bit kernel then uses at most 4 GB of RAM, PAE stays for
the NX bit) and support for more than 8 CPUs (`X86_BIGSMP`; today 32). So it
is worth finding out now which 32-bit systems will still run in 2028, and
whether they have more than 4 GB RAM (`free -g`) or more than 8 CPUs
(`nproc`). If the CPU is 64-bit capable (`grep -qw lm /proc/cpuinfo`), the
alternatives are a 64-bit userspace, or a 64-bit kernel under the 32-bit
userspace, which Debian supports (`linux-image-amd64` in its i386 archive);
the latter is not tested by this project.

The suffix contains the project owner's GitHub name, so `uname -r` shows where a
kernel comes from and it can never be mistaken for a distribution kernel:

```
Debian:         Linux host 6.12.121-plopaur-lts-deb #1 SMP PREEMPT_DYNAMIC ... x86_64 GNU/Linux
Ubuntu:         Linux host 6.12.121-plopaur-lts-ubuntu #1 SMP PREEMPT_DYNAMIC ... x86_64 GNU/Linux
32-bit:         Linux host 6.12.121-plopaur-lts-deb-686-pae #1 SMP PREEMPT_DYNAMIC ... i686 GNU/Linux
RHEL family:    Linux host 6.12.121-plopaur-lts-el #1 SMP PREEMPT_DYNAMIC ... x86_64 x86_64 x86_64 GNU/Linux
```

`#1` is the package revision. Packages: `linux-image-<version>-plopaur-lts-deb`
(or `-ubuntu`, `-deb-686-pae`),
`linux-headers-...` (deb); `kernel-<version>_plopaur_lts_el` and `kernel-devel`
(rpm, which does not allow `-` in versions).

## Building it yourself

```sh
git clone https://github.com/plopaur/lts-linux-kernel-backports.git
cd lts-linux-kernel-backports
./build.sh                          # newest 6.12.x for all distros (all variants)
./build.sh -d debian-wheezy-7       # one distro (repeat -d for several)
./build.sh --print-variants -d debian-wheezy-7 -d centos-7   # which builds that needs
./build.sh -s 6.6                   # track another LTS series
./build.sh -v 6.12.119              # exact version
./build.sh --print-version          # only show what would be built
./build.sh -d debian-buster-10 --config-only   # config + checks, no compile
./build.sh --help
```

What it does:

1. Looks up the newest release of the series (default `6.12`) in
   `https://www.kernel.org/releases.json`; if the series has dropped out of that
   list, it falls back to the `cdn.kernel.org` directory index.
2. Downloads the tarball into `downloads/` (cached) and checks its GPG
   signature. The kernel.org keys of Linus Torvalds and Greg Kroah-Hartman come
   with the repository (`keys/kernel.org.asc`) and are imported the first time;
   if the signing key is missing from it or has expired, they are refreshed via
   WKD. Only a signature by one of their keys counts:
   the fingerprints from <https://www.kernel.org/signature.html> are fixed in
   `lib/fetch.sh`, so another key in the keyring with the same name or email is
   rejected. Use `--no-verify` to skip the check.
3. Groups the requested distros by variant (`VARIANT=` in `distros/<distro>.conf`,
   one or more). Each variant is built once, even when several of its distros
   are requested. `-V <variant>` builds only that variant.
4. Unpacks into `build/<variant>/`, copies `configs/<variant>.config` in and runs
   `make olddefconfig`.
5. Checks the [compatibility options](#compatibility-options) of every
   requested distro of the variant (`REQUIRED_OPTS` in `distros/<distro>.conf`)
   and stops if a new kernel version changed one of them.
6. Builds packages into `out/<variant>/`:
   - deb (`lib/deb.sh`): `make bindeb-pkg KDEB_COMPRESS=gzip`. Gzip keeps the
     packages installable with old dpkg (1.16 on wheezy, 1.17 on trusty), which
     cannot read the zstd-compressed members that newer build hosts produce by
     default. `deb-686-pae` is cross-compiled
     (`ARCH=i386 CROSS_COMPILE=i686-linux-gnu-`), and the host programs in its
     `linux-headers` package are built as i386 binaries.
   - rpm (`lib/rpm.sh`): `make binrpm-pkg`, made readable by rpm 4.11 (CentOS 7)
     and later: rpm v4 package format, gzip payload and sha256 file digests.
   - All host programs in the headers packages (modpost, sign-file, ...) are
     linked statically (`HOSTLDFLAGS=-static`,
     `HOSTPKG_CONFIG="pkg-config --static"`), so they run on the target's old
     glibc.

Build trees are deleted after a successful build unless you pass `--keep-build`.

### Requirements

```sh
sudo apt install build-essential bc flex bison libelf-dev libssl-dev \
    zlib1g-dev libzstd-dev pkgconf \
    dpkg-dev rsync cpio xz-utils zstd curl gnupg kmod python3 gawk
# Ubuntu 26.04 and later (OpenSSL links jitterentropy, needed for the static sign-file):
sudo apt install libjitterentropy3-dev
# for rpm targets (rpmbuild):
sudo apt install rpm
# for tests/boot-test.sh and tests/distro-test.sh (the latter also podman or docker):
sudo apt install qemu-system-x86 podman
# for the 32-bit variant (deb-686-pae):
sudo dpkg --add-architecture i386 && sudo apt update
sudo apt install gcc-i686-linux-gnu libc6-dev:i386 libssl-dev:i386 \
    zlib1g-dev:i386 libzstd-dev:i386    # Ubuntu 26.04+: also libjitterentropy3-dev:i386
```

### Package maintainer name and email

The packages record who built them. Set this before building, otherwise your
login name and the build host's hostname end up in the packages:

```sh
export DEBFULLNAME="Your Name"
export DEBEMAIL="you@example.org"
./build.sh
```

- **.deb:** `DEBFULLNAME` and `DEBEMAIL` become the `Maintainer:` field of
  every package and the `debian/changelog` entry (see `scripts/package/mkdebian`
  in the kernel source). Without them it is `<login> <<login>@<hostname>>`.
- **.rpm:** the spec changelog entry uses `git config user.name` and
  `git config user.email` of the build host (see `scripts/package/mkspec`),
  with the same `<login>@<hostname>` fallback.

The email is visible to anyone who gets the packages, e.g. via `dpkg-deb -f
<file>.deb Maintainer` or `rpm -qp --changelog <file>.rpm`. Use an address you
are happy to publish. The GitHub Actions workflow sets both (see
`PKG_MAINTAINER_NAME` and `PKG_MAINTAINER_EMAIL` in
`.github/workflows/build.yml`).

### CPU level

The 64-bit kernels run on any 64-bit x86 CPU (baseline x86-64), the
`deb-686-pae` kernel on any i686 CPU with PAE. With `CONFIG_GENERIC_CPU` the
kernel build passes no `-march`, so the compiler's default CPU level decides
which CPUs can boot the result; some current toolchains default to x86-64-v3
(AVX2/BMI2, Intel Haswell and newer), and such a kernel resets right at boot on
older CPUs (this is why 6.12.120-1 was withdrawn). `build.sh` therefore puts a
`gcc` wrapper first in `PATH` that adds `-march=x86-64` to every compiler call
(also the boot decompressor and the calls inside
`dpkg-buildpackage`/`rpmbuild`), checks that the result really targets baseline
x86-64, and logs the compiler's own default. For `deb-686-pae` the same is done
with `i686-linux-gnu-gcc` and `-march=i686` (no MMX/SSE).

## How it is tested

CI runs both tests below for every distro of each build. A boot that does not
finish fails the build, and no release is made. If a distro's image or package
mirror cannot be reached (exit status 3), its test is skipped with a warning
in the run summary. One image per table row is booted (CentOS 8 for CentOS 8 /
Stream 8).

### Boot test

`tests/boot-test.sh <package>` boots the kernel of a built package in QEMU on
the oldest x86-64 CPU model (`qemu64`), or for i386 packages on a Pentium II
with PAE (`pentium2,+pae`: i686 and MMX, no SSE). It passes when the kernel
gets as far as "Unable to mount root fs" (there is no disk).

### Userspace boot test

`tests/distro-test.sh <distro> <package-dir>` boots the kernel with the real
userspace of a distribution: in a container of the distro's image
(`TEST_IMAGE` in `distros/<distro>.conf`) it installs the init system, udev and
the initrd tool (`TEST_SETUP`), then the kernel package with the distro's own
tools (`dpkg -i` with initramfs-tools, or `rpm -i` plus `dracut`), and adds a
boot hook (`rc.local`). The container's file system
becomes an ext4 disk (`mke2fs -d`, no root needed) that QEMU boots with that
kernel and initrd. The test passes when the hook reports `LTS-BOOT-OK <uname -r>`
on the console, i.e. initrd, root mount, init and udev all worked; failed
systemd units are listed.

The hook also checks the cgroup v1 memory and cpuset controllers: in the
hierarchy the init system mounted, or in one it mounts itself, it looks for a
file only the v1 interface has (`memory.limit_in_bytes`, `cpuset.cpus`). A
missing controller fails the test; `v2` in the output means the system uses
that controller on cgroup v2, so v1 cannot be checked there.

The test also lists the initrd (`lsinitramfs`, `lsinitrd`) and fails if
`hv_vmbus` or `hv_storvsc` is neither in it nor built into the kernel
(`modules.builtin`): without them a Hyper-V or Azure VM
finds no root disk (see [Hyper-V and Azure](#hyper-v-and-azure)), and QEMU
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
`<TEST_LOG without .log>-<platform>.log`. Xen, VirtualBox and the clouds'
own devices cannot be emulated; for them, as for every guest driver, the
[config check](#config-check) makes sure the options are on.

64-bit kernels run under KVM when `/dev/kvm` is writable (about a minute per
distro), otherwise emulated (a few minutes). 32-bit kernels are always
emulated: under nested KVM on AMD hosts, such as the GitHub runners, every
32-bit PAE kernel crashes right after init starts
(`#PF: reserved bit violation`), Debian's and Ubuntu's own as well, while they
boot fine emulated. `TEST_ACCEL=kvm` or `TEST_ACCEL=tcg` overrides the choice.

```sh
tests/distro-test.sh debian-buster-10 out/deb
TEST_LOG=boot.log tests/distro-test.sh centos-7 out/el    # keep the console log
TEST_PLATFORMS="kvm vmware hyperv" tests/distro-test.sh centos-stream-9 out/el   # hyperv needs KVM
```

In CI the results are listed in the run summary, and the console logs are
uploaded as `distro-boot-logs-*`.

## Compatibility options

These are checked on every build (see `distros/*.conf`):

- `MODULE_COMPRESS` off, because old kmod/module-init-tools cannot load compressed modules
- `RD_GZIP`, because initramfs-tools on these releases builds gzip initrds
- `LEGACY_VSYSCALL_XONLY` and `X86_VSYSCALL_EMULATION`, because old glibc still calls the vsyscall page
- `DEVTMPFS` and `DEVTMPFS_MOUNT`, `UEVENT_HELPER`, `FW_LOADER_USER_HELPER`, for old udev
- `IP_NF_IPTABLES_LEGACY=m`, because old iptables uses the legacy interface
- `MEMCG_V1` and `CPUSETS_V1`, because these releases use cgroup v1 by default
  (systemd's legacy or hybrid mode, CentOS 7 and EL8, or LXC/Docker on wheezy
  and trusty); since 6.11/6.12 the kernel leaves the v1 memory and cpuset
  controllers out unless these are set, so memory limits of services and
  containers stop working
- `DEBUG_INFO_NONE`, to keep packages small

Distro-specific checks:

- CentOS 8 and Stream 9 check nftables (`NF_TABLES`, `NFT_COMPAT`) instead of
  legacy iptables, because firewalld uses nftables there. Stream 9 also checks
  `CGROUP_BPF`, which cgroup v2 (its default) needs for device control.

## How the configs are generated

`configs/<variant>.config` is not written by hand. `reference/rebase.py`
generates it from the kernels the distributions ship themselves, so that the
new kernel can replace them without surprises.

**Input** (all in [`reference/`](reference/README.md), kept in the repository):

- the config and module list of the last kernel of every supported release
  and of its newest backport/HWE series (`reference/<distro>/<arch>/`),
  downloaded by `reference/fetch.sh` from the URLs in `reference/sources.tsv`
  and checked against `reference/SHA256SUMS`;
- `BASE_CONFIG` in `variants/<variant>.conf`: the newest of these configs in
  the variant's family (Debian 12's 6.12 for `deb`, Ubuntu 24.04's 6.8 for
  `ubuntu`, Debian 12's 6.1 686-pae for `deb-686-pae`, CentOS Stream 9's 5.14
  for `el`);
- `REQUIRED_OPTS` of the variant's distros (`distros/*.conf`);
- `reference/fragments/`: `common.config` (no debug info and no BTF, modules
  signed at build time with a fresh key, no distribution keys),
  `<variant>.config` for a single variant, and `hypervisor.config` (guest
  drivers for KVM/virtio, Hyper-V, VMware, VirtualBox, Xen and the clouds).

**Steps**, per variant, in an unpacked tree of the new kernel:

1. `make olddefconfig` on the base config: it is carried over to the new
   kernel, and options that are new there get their Kconfig defaults.
2. `REQUIRED_OPTS` and the fragments `common.config` and `<variant>.config`
   are set exactly.
3. Every module that any reference kernel of the variant's distros had and
   that still exists (also under a new name, see `reference/renamed.tsv`) and
   every option of `hypervisor.config` is raised to at least a module;
   nothing is lowered.
4. Options these depend on (menus, buses) are enabled, following the
   `depends on` and `select` lines of the Kconfig files, and everything is
   resolved again with `make olddefconfig`, until nothing changes.

It never changes a choice of the distribution (CPU type, preemption model,
HZ, ...), never turns off an option the distribution has on (the module that
would do so is left out), and never enables options that change how every
machine boots or are meant for test builds (IOMMU, extra x86 platforms, EISA,
device tree, `COMPILE_TEST`, ...; `NEVER` in `rebase.py`).

**Output:**

- `configs/<variant>.config`: the resolved config, used as is by `build.sh`.
  A header says it is generated and from which base config. Options the
  toolchain decides (`CC_VERSION_TEXT`, `GCC_VERSION`, `CC_HAS_*`, `AS_*`, ...,
  computed by a `$(...)` test in Kconfig) are left out: `make olddefconfig`
  sets them for the compiler of the build, and the file does not change with
  the gcc it was generated with;
- `reference/REBASE.md`: per variant every option that differs from the
  distribution's config, and every module that could not be carried over, with
  the reason (mostly drivers built only for 32-bit x86 or other architectures,
  and broken ones);
- `reference/<distro>/NOTES.md` (from `reference/compare.py`): per original
  kernel, its modules that are missing in the new kernel and why (removed
  upstream: `reference/removed.tsv`), and its options the variant does not have.

**When to regenerate:**

- A new point release of the series (6.12.x): usually nothing to do.
  `build.sh` runs `make olddefconfig` on every build, and the compatibility
  checks catch a change that matters. If the release changes what `rebase.py`
  generates, the [config check](#config-check) fails; then regenerate.
- After changing `REQUIRED_OPTS`, a fragment or `BASE_CONFIG`, or after adding
  a reference kernel (a line in `reference/sources.tsv`, then
  `reference/fetch.sh <distro>`).
- For a new LTS series: unpack it, regenerate, and add the modules it dropped
  or renamed to `reference/removed.tsv` or `reference/renamed.tsv`.

```sh
tar -xf downloads/linux-6.12.121.tar.xz -C /tmp       # any unpacked tree of the series
python3 reference/rebase.py --src /tmp/linux-6.12.121  # all variants, or name some
python3 reference/compare.py --src /tmp/linux-6.12.121 # rewrites the NOTES.md files
./build.sh -V deb --config-only                        # compatibility checks, per variant
git diff configs/ reference/REBASE.md                  # review, then commit
```

Both scripts need only Python 3 and the kernel tree; `make olddefconfig` runs
with the host gcc, also for the 32-bit variant. A `rebase.py` run takes about
1.5 minutes for all variants.

### Config check

The configs stay in the repository, like a lock file: the build uses them as
they are, a change of an input shows up as a reviewable diff of the configs,
and the config of every release is the one at its tag. So that they do not
drift from their inputs, `rebase.py --check` generates them again without
writing anything and compares: the committed and the new config are both
resolved with `make olddefconfig` in the same tree, and every option that
differs is listed. It exits with 1 if there is one.

Both `rebase.py` and `rebase.py --check` also fail if an option of
`reference/fragments/hypervisor.config` (the guest drivers of KVM, Hyper-V,
VMware, VirtualBox, Xen and the clouds) ends up off, for example because a
dependency changed in a new series. Options the variant's architecture does not
have are listed in `HYPERVISOR_SKIP` in `variants/<variant>.conf` (the 64-bit-only
ones for `deb-686-pae`); a listed option that is on is an error too, so the
list stays exact.

```sh
python3 reference/rebase.py --src /tmp/linux-6.12.121 --check   # all variants, or name some
```

`.github/workflows/config-check.yml` runs it against the latest kernel of the
series on every push and pull request that changes `configs/`, `distros/`,
`variants/` or `reference/`, and on demand (`gh workflow run config-check.yml`,
optionally `-f version=6.12.120`). It downloads and verifies the kernel source
like the build, builds no kernel and takes a few minutes. A failure means: a
config was edited by hand, an input changed without regenerating, or a new
point release changes the result; run `rebase.py` and commit.

## Adding a distro

Create `distros/<name>.conf`:

```sh
VARIANT=deb        # or ubuntu, el; several: VARIANT="deb deb-686-pae"
REQUIRED_OPTS=( CONFIG_DEVTMPFS=y CONFIG_MODULE_COMPRESS=n ... )
# optional, for tests/distro-test.sh:
TEST_IMAGE=docker.io/debian/eol:buster
TEST_SETUP='apt-get update
apt-get install -y --no-install-recommends systemd-sysv udev kmod initramfs-tools busybox'
```

(`=n` means "not set".) Then run `reference/rebase.py` (it applies the
`REQUIRED_OPTS` of every distro of the variant to `configs/<variant>.config`).
To carry over the modules of the distro's own kernels, add them to
`reference/sources.tsv` and run `reference/fetch.sh` first.

## Adding a variant

Create `variants/<name>.conf` and generate `configs/<name>.config` with
`reference/rebase.py <name>` (or write it yourself):

```sh
PKG=deb                       # or rpm
LOCALVERSION=-plopaur-lts-foo # becomes part of uname -r and the package names
TITLE="Foo Linux 1-3"         # heading in the release notes (which distros)
# CONFIG=path                 # optional, default configs/<name>.config
# BASE_CONFIG=reference/...   # distribution config reference/rebase.py builds it from
# KARCH=i386                  # optional, kernel ARCH (default x86_64)
# CROSS_COMPILE=i686-linux-gnu-  # optional cross compiler prefix
# MARCH=i686                  # optional, baseline -march (default x86-64)
# IGNORE_OPTS=(CONFIG_...)    # distro checks that do not apply to this arch
# HYPERVISOR_SKIP=(CONFIG_...) # guest options this arch does not have (config check)
```

## Extras

An extra adds a few options on top of a variant's config for a handful of
users, without changing `configs/` or the releases: it is built only on request
and never published as a release. Each one is a fragment
`extras/<name>.config` with a `# Variants:` line naming the variants it is
for. The kernel gets a name of its own, `<version><variant suffix>-<name>`
(e.g. `6.12.121-plopaur-lts-deb-binder`), so its packages install next to the
release kernels and an update of one never replaces the other.

| Extra | Variants | What it adds |
|---|---|---|
| `binder` | `deb` | Android binder IPC and binderfs, built in (Debian/Ubuntu ship it as the module `binder_linux`, which needs their own patch), no device created at boot: for Waydroid |

**binder caveat:** binderfs can be mounted inside a user namespace, so on a
system that allows unprivileged user namespaces (Debian 11 and later by
default) every local user can reach the binder code, which has had serious
security holes. Meant for desktops running Waydroid, not for production
servers. Users of an extra get no automatic updates: each new kernel is a new
run.

```sh
./build.sh -x binder -d debian-bullseye-11              # locally
gh workflow run build.yml -f extra=binder -f distros=debian-bullseye-11   # in CI
```

The CI run builds only the variants of the extra (the other variants of the
given distros are skipped), runs the same tests and keeps the packages as
workflow artifacts for 30 days (download needs a GitHub login), named
`linux-<version>-<variant>-<extra>`. `release=true` is ignored with a warning.
A new extra also needs its name in the `extra` options of
`.github/workflows/build.yml`.

## CI and releases

`.github/workflows/build.yml` builds the variants needed by all distros (or,
in a manual run, only by those given in `distros`), one job per variant, in
parallel on GitHub-hosted runners. It runs the [tests](#how-it-is-tested) and
uploads the packages as workflow artifacts (kept 30 days). Each job ends with
a short report in the run summary: build time, peak disk use and package size.
A build takes about 1.5-2 hours per variant; GitHub-hosted jobs are limited to
6 hours each, and builds are free for public repositories.

The jobs run on `ubuntu-26.04`, not `ubuntu-latest`: the runner image decides
the compiler and with it the CPU level and the gcc needed for external modules
(see [CPU level](#cpu-level)), so a new image is a deliberate change. Actions
are pinned to commit SHAs; Dependabot proposes updates monthly.

Every job of every workflow starts with `.github/runner-info.sh`, which logs
where it runs: cloud, region and instance type (from the metadata service or
the image's apt mirror; GitHub's runners run on AWS and Azure), public and
local IP addresses, CPU model, cores and GHz, memory, free disk space, KVM,
runner name and image version, and adds one row to the run summary. It is
there to analyse failures that may depend on the runner, such as the
`HTTP 403` when publishing a release.

### Releases

The workflow runs every 3 hours from 05:37 to 20:37 UTC. kernel.org publishes
stable releases between about 04:00 and 19:00 UTC, so a new one is built
within about 3 hours. Each scheduled run looks up the latest point release of
the series in `SERIES` (currently only 6.12) and checks whether a GitHub
Release of it exists, in any revision (`v6.12.121-1`, `v6.12.121-2`, ...). If
one does, nothing is built and the run ends after a few seconds. If not, it
builds revision 1 for every distro and, when all builds and tests pass,
publishes a release with every package, the kernel source tarball and its
signature, a `SHA256SUMS` file and a signed build provenance attestation for
each of these files. The release notes contain the install commands for each
variant. If a build fails, no release is made and the next scheduled run tries
again.

Manual runs always build; they only publish a release with `-f release=true`.
To re-release a version (e.g. after a config change), raise the revision.

```sh
gh workflow run build.yml                                   # latest 6.12.x, all distros (four variants)
gh workflow run build.yml -f version=6.12.120
gh workflow run build.yml -f distros="centos-7 centos-stream-9"  # only these targets (builds el only)
gh workflow run build.yml -f release=true                   # build and publish a release
gh workflow run build.yml -f release=true -f revision=2     # re-release the same version
gh workflow run build.yml -f extra=binder -f distros=debian-bullseye-11  # an extra, no release
gh workflow disable build.yml                               # turn it off (enable: turn it on)
```

## Layout

```
build.sh          entry point
lib/common.sh     paths, logging, distro and variant loading, prerequisite check
lib/fetch.sh      version lookup, download, signature check, unpacking
lib/config.sh     olddefconfig and compatibility checks
lib/deb.sh        .deb packaging
lib/rpm.sh        .rpm packaging (CentOS 7 and later)
configs/          kernel configs per variant (deb, ubuntu, deb-686-pae, el), generated
variants/         per-variant settings: format, kernel suffix, config
extras/           option fragments built only on request, never released (binder)
distros/          per-distro settings: variant, compatibility checks, test image
keys/             kernel.org release signing keys (Torvalds, Kroah-Hartman)
tests/boot-test.sh  boots a built kernel in QEMU on its baseline CPU (x86-64 or i686+PAE)
tests/distro-test.sh  boots a built kernel with a distro's real userspace in QEMU
reference/        the distributions' own kernel configs and module lists, compared with 6.12
.github/workflows/build.yml          build, test and release
.github/workflows/config-check.yml   checks that configs/ matches reference/rebase.py
.github/workflows/release-check.yml  manual check of the release permissions
.github/ISSUE_TEMPLATE/test-report.yml  test report form
```

## License

The scripts in this repository are released under the [MIT License](LICENSE).
The Linux kernel they download and build is licensed under GPL-2.0.
