# lts-linux-kernel-backports

[![Latest release](https://img.shields.io/github/v/release/plopaur/lts-linux-kernel-backports?label=release)](https://github.com/plopaur/lts-linux-kernel-backports/releases/latest)
[![Build](https://github.com/plopaur/lts-linux-kernel-backports/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/plopaur/lts-linux-kernel-backports/actions/workflows/build.yml)

**Linux 6.12 LTS for old Debian, Ubuntu and CentOS releases**: ready-built
`.deb` and `.rpm` packages of the current longterm kernel, also for releases
whose own kernels are long out of support.

```console
$ . /etc/os-release; echo "$PRETTY_NAME"; uname -sr
Debian GNU/Linux 7 (wheezy)
Linux 6.12.121-plopaur-lts-deb
```

|              | Debian | Ubuntu                                   | CentOS                         |
|--------------|--------|------------------------------------------|--------------------------------|
| 64-bit       | 7-12   | 14.04, 16.04, 18.04, 20.04, 22.04, 24.04 | 7, 8 / Stream 8, Stream 9      |
| 32-bit (PAE) | 7-12   | 14.04, 16.04, 18.04                      | -                              |

- **Current fixes:** a new 6.12.x from kernel.org is built, tested and
  released automatically.
- **Easy to undo:** the kernel is installed next to the distribution's own,
  which stays in the boot menu as fallback.
- **Familiar:** the configs are the distributions' own, carried over to 6.12,
  plus the guest drivers of all common hypervisors.
- **Tested:** CI boots each release with the userspace of every distro above.
- **Verifiable:** kernel.org source plus a small selection of Debian's original
  patches, public builds, signed provenance; see
  [Can I trust these kernels?](#can-i-trust-these-kernels)

It is a stopgap until you can migrate, [not a replacement for migration](#why).

**[Download](https://github.com/plopaur/lts-linux-kernel-backports/releases/latest)** ·
**[Install](#installing)** ·
**[Report a test](https://github.com/plopaur/lts-linux-kernel-backports/issues/new?template=test-report.yml)**

<details>
<summary>Contents</summary>

- [Why](#why)
- [Can I trust these kernels?](#can-i-trust-these-kernels)
- [Installing](#installing): [space in /boot](#space-in-boot),
  [checking the downloads](#checking-the-downloads),
  [headers and external modules](#headers-and-external-modules),
  [CPU microcode](#cpu-microcode), [security defaults](#security-defaults),
  [Secure Boot](#secure-boot), [hypervisors](#hypervisors)
- [Distros and tests](#distros-and-tests)
- [Variants](#variants)
- [Development](#development): building, configs, tests and releases

</details>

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

## Can I trust these kernels?

A kernel from a stranger deserves suspicion. What you can check yourself:

- **The source is kernel.org's.** The build downloads the release tarball and
  stops unless it is signed by a kernel.org release key
  ([`lib/fetch.sh`](lib/fetch.sh)). The same tarball is attached to each release.
- **The changes to it are few and short.** The files in [`patches/`](patches) are a
  selection of the original patches in Debian's kernel package: seven of them,
  unchanged, only those that keep the distributions'
  [security defaults](#security-defaults). [Patches](docs/BUILDING.md#patches) says
  what each one does. Releases up to v6.12.123-1 have none. The build also changes
  the packaging scripts in `scripts/package`, e.g. for the check for
  [space in /boot](#space-in-boot) ([`lib/deb.sh`](lib/deb.sh),
  [`lib/rpm.sh`](lib/rpm.sh)).
- **The builds are public.** GitHub Actions builds the released packages from this
  repository, with [public logs](https://github.com/plopaur/lts-linux-kernel-backports/actions/workflows/build.yml).
  A signed attestation ties each file to the commit and the run that built it:
  `gh attestation verify <file> --repo plopaur/lts-linux-kernel-backports`.
- **The configs can be compared.** The distributions' original configs are in
  [`reference/`](reference/README.md), next to a script that compares them;
  [Kernel configs](docs/CONFIGS.md) describes every step from there to
  `configs/`.
- **You can build it yourself**, with the same script as CI: `./build.sh`, see
  [Building](docs/BUILDING.md).

What you should know as well: this is a one-person project without warranty.
CI shows that a distro boots, not that your workload runs. The reports from real
use so far are all from the maintainer and from VMware, see
[Distros and tests](#distros-and-tests); reports from other systems help most.

## Installing

Ready-built packages are on the
[releases page](https://github.com/plopaur/lts-linux-kernel-backports/releases);
each release's notes contain these commands with the exact file names for
every [variant](#variants). Install with `-i`: the distribution's own kernel
stays installed as fallback. Background on everything below:
[Installing: details](docs/INSTALLING.md).

Download and check the packages on a recent machine and copy them to the old
target with `scp`: old releases often fail to download from GitHub over HTTPS
because their SSL libraries and CA certificates are outdated.

The commands install only the kernel. The headers (`linux-headers`,
`kernel-devel`) are optional: they are only needed to
[build external modules](#headers-and-external-modules), e.g. with DKMS.

Debian and Ubuntu (64-bit; the 32-bit packages end in `-deb-686-pae_..._i386.deb`):

```sh
# on a recent machine: download and check (version and revision of the release)
v=6.12.124 r=1 s=deb      # Ubuntu 22.04, 24.04: s=ubuntu; 14.04-20.04: s=ubuntu-legacy
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v$v-$r
curl -fL --remote-name-all \
     "$base/linux-image-$v-$r-plopaur-lts-${s}_$v-${r}_amd64.deb" \
     "$base/SHA256SUMS"
grep " linux-image-$v-$r-plopaur-lts-${s}_" SHA256SUMS | sha256sum -c -
scp linux-image-$v-$r-plopaur-lts-${s}_$v-${r}_amd64.deb old-host:

# on the old target
df -h /boot                      # less than 100 MB free: first remove an old kernel, see below
v=6.12.124 r=1 s=deb      # Ubuntu 22.04, 24.04: s=ubuntu; 14.04-20.04: s=ubuntu-legacy
sudo dpkg -i linux-image-$v-$r-plopaur-lts-${s}_$v-${r}_amd64.deb
# reboot only if the initrd exists; if not, /boot was full, see below
ls -lh /boot/initrd.img-$v-$r-plopaur-lts-$s && sudo reboot

# after the reboot
uname -r                         # 6.12.124-1-plopaur-lts-deb (or -ubuntu, -ubuntu-legacy)
```

CentOS (`el`):

```sh
# on a recent machine: download and check
v=6.12.124 r=1
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v$v-$r
curl -fL --remote-name-all \
     "$base/kernel6.12-plopaur-lts-el-$v-$r.x86_64.rpm" \
     "$base/SHA256SUMS"
grep " kernel6.12-plopaur-lts-el-$v-" SHA256SUMS | sha256sum -c -
scp kernel6.12-plopaur-lts-el-$v-$r.x86_64.rpm old-host:

# on the old target
df -h /boot                      # less than 100 MB free: first remove an old kernel, see below
v=6.12.124 r=1
sudo rpm -ivh kernel6.12-plopaur-lts-el-$v-$r.x86_64.rpm
sudo grubby --default-kernel     # /boot/vmlinuz-6.12.124-1.plopaur-lts-el
# reboot only if the initrd exists; if not, /boot was full, see below
ls -lh /boot/initramfs-$v-$r.plopaur-lts-el.img && sudo reboot

# after the reboot
uname -r                         # 6.12.124-1.plopaur-lts-el
```

### Space in /boot

Every version is installed next to the older ones and takes about 50-70 MB in
`/boot`, more with firmware in the initrd. On old systems `/boot` is often a
partition of 256 MB or less, which is full after a few updates; the new
kernel then has no initrd and does not boot. Packages of releases after
v6.12.123-1 refuse to install when there is too little space.

- **Before installing:** have 100 MB free (`df -h /boot`). If not, remove
  older kernels, but keep the running one (`uname -r`) and one of the
  distribution's own as fallback.
- **After the new kernel has booted and works:** remove the previous version.

```sh
sudo dpkg -P linux-image-<old version>-<revision>-plopaur-lts-deb       # Debian; Ubuntu: -ubuntu, -ubuntu-legacy
sudo rpm -e kernel6.12-plopaur-lts-el-<old version>-<revision>            # CentOS
```

A new revision of the same version (e.g. v6.12.123-4 after -3) is a kernel of its
own, too. Releases up to v6.12.123-2 had other package names:
[Older names](docs/INSTALLING.md#older-names).

How to list the installed kernels, and what to do if `/boot` was full:
[Space in /boot](docs/INSTALLING.md#space-in-boot).

### Checking the downloads

`SHA256SUMS` only shows that a download is complete. That a file was built by
this repository's workflow is shown by its signed
[build provenance attestation](https://docs.github.com/en/actions/security-for-github-actions/using-artifact-attestations);
check it on the recent machine with
`gh attestation verify <file> --repo plopaur/lts-linux-kernel-backports`.
Why the commands use `grep ... | sha256sum -c -`, and the kernel source in
each release: [Checking the downloads](docs/INSTALLING.md#checking-the-downloads).

### Headers and external modules

`linux-headers` / `kernel-devel` are optional, the kernel runs without them:
they are only needed to build external modules (e.g. DKMS). Download, check
and install them like the kernel. Building needs **gcc 14 or later** on the target, which only Ubuntu
24.04 and CentOS Stream 8 and 9 have; elsewhere build the modules on a recent
machine. The headers for user programs (`linux-libc-dev`, rpm
`kernel-headers`) are not shipped. Details:
[Headers and external modules](docs/INSTALLING.md#headers-and-external-modules).

### CPU microcode

Many of the kernel's mitigations for CPU vulnerabilities only work with
current microcode, and the microcode packages of old releases are years out
of date. Check after the first boot:

```sh
grep . /sys/devices/system/cpu/vulnerabilities/*   # look for "Vulnerable", above all "no microcode"
```

No BIOS/UEFI update for the machine? How to put current Intel or AMD microcode
into the initrd, a checklist for each distribution:
[CPU microcode on old distributions](docs/MICROCODE.md).

### Security defaults

Packages of releases after v6.12.123-1 keep the distributions' own rules where the
kernel.org kernel is less strict: who may create user namespaces, use io_uring
and perf events, and more. Settings of your own stay as they are. Missing
is only Ubuntu 24.04's restriction of user namespaces, which needs its own AppArmor
patches: consider `kernel.unprivileged_userns_clone = 0` there. The rules
per distribution, and how to change them:
[Security defaults](docs/INSTALLING.md#security-defaults).

### Secure Boot

The kernels are not signed for UEFI Secure Boot. With Secure Boot on
(`mokutil --sb-state`), shim and GRUB refuse to start them (`bad shim
signature`); the distribution's kernel stays in the menu and still boots.
Hyper-V generation 2 VMs have Secure Boot on by default. Turn it off, or sign
the kernel and any external modules with a key of your own:
[Secure Boot](docs/INSTALLING.md#secure-boot).

### Hypervisors

All variants have the guest drivers of these hypervisors, also those the old
distribution kernels lacked. The [config check](docs/CONFIGS.md#config-check) makes sure none
of them is lost when a config is regenerated.

| Hypervisor | Guest drivers | Tested |
|------------|---------------|--------|
| KVM/QEMU   | virtio (block, SCSI, network, balloon, memory, console, RNG, GPU, file system, vsock), KVM clock, QXL and Bochs display | CI boots every distro (`kvm`) |
| VMware     | PVSCSI, vmxnet3, SVGA display, balloon, VMCI and vsock, PTP clock | CI boots every distro with the root disk on PVSCSI (`vmware`); [by hand](#distros-and-tests) |
| Hyper-V    | VMBus, storage, network, keyboard, mouse, display, balloon, integration services, vsock; 64-bit also PCI passthrough | CI boots every 64-bit distro on QEMU's Hyper-V emulation (`hyperv`); not yet on real Hyper-V |
| Xen        | HVM and PVH guests (64-bit also PV): block, network, SCSI and PCI frontends, console, balloon | config check only |
| VirtualBox | guest driver, shared folders, display | config check only |

The cloud drivers are included too (not tested): AWS ENA and Nitro Enclaves,
Google gVNIC, Azure's Mellanox virtual functions and, 64-bit only, Azure MANA.

What the CI boots cover, and what not, is described in
[Testing](docs/TESTING.md#userspace-boot-test). Test reports from any hypervisor
are welcome.

Hyper-V: Ubuntu's integration daemons (KVP, VSS) need a link for the new
kernel, and file copy from the host (`Copy-VMFile`) does not work, see
[Hyper-V](docs/INSTALLING.md#hyper-v).

## Distros and tests

| Distro                  | VMware | KVM | Hyper-V | Bare metal |
|-------------------------|:------:|:---:|:-------:|:----------:|
| Debian 7 "wheezy"       | [✅](https://github.com/plopaur/lts-linux-kernel-backports/issues/7) |     |         |            |
| Debian 8 "jessie"       |        |     |         |            |
| Debian 9 "stretch"      |        |     |         |            |
| Debian 10 "buster"      | [✅](https://github.com/plopaur/lts-linux-kernel-backports/issues/8) |     |         |            |
| Debian 11 "bullseye"    |        |     |         |            |
| Debian 12 "bookworm"    |        |     |         |            |
| Ubuntu 14.04 "trusty"   | [✅](https://github.com/plopaur/lts-linux-kernel-backports/issues/9) |     |         |            |
| Ubuntu 16.04 "xenial"   |        |     |         |            |
| Ubuntu 18.04 "bionic"   |        |     |         |            |
| Ubuntu 20.04 "focal"    |        |     |         |            |
| Ubuntu 22.04 "jammy"    |        |     |         |            |
| Ubuntu 24.04 "noble"    |        |     |         |            |
| CentOS 7                | [✅](https://github.com/plopaur/lts-linux-kernel-backports/issues/10) |     |         |            |
| CentOS 8 / Stream 8     |        |     |         |            |
| CentOS Stream 9         |        |     |         |            |

✅ (64-bit) or ☑️ (32-bit): someone installed a release (v6.12.120-2 or
later) by hand on that distribution, in a VMware, KVM/QEMU or Hyper-V
VM or on bare metal, and it booted and worked; the mark links to the test
report where there is one. It stays until a later report says the distro
broke. Ubuntu 20.04 and later and CentOS have no 32-bit build. In
production use: Debian 7, Debian 10 and Ubuntu 14.04 (64-bit, VMware).
Tested a kernel? Please open a [test report](https://github.com/plopaur/lts-linux-kernel-backports/issues/new?template=test-report.yml),
whether it works or not.

Every release is also checked by CI before it is published, for every distro
in the table: the packages are built with the distro's compatibility checks,
the kernel boots in QEMU on the oldest supported CPU, and the distro's own
userspace boots with it. If one of these fails, there is no release; a distro
whose image or mirror cannot be reached is skipped, with a warning in the run
(see [Testing](docs/TESTING.md)). This shows that a distro boots
with the kernel, not that it works in real use.

## Variants

All distros share five kernel builds (variants); every distro of a variant
gets the same packages, built from `configs/<variant>.config`:

| Variant       | For                                     | Based on the config of    | Kernel release (`uname -r`)         | Format       | Default LSM |
|---------------|-----------------------------------------|---------------------------|-------------------------------------|--------------|-------------|
| `deb`         | Debian 7-12                             | Debian 12 6.12 (amd64)    | `<version>-<revision>-plopaur-lts-deb`         | .deb, amd64  | AppArmor    |
| `ubuntu`      | Ubuntu 22.04, 24.04                     | Ubuntu 24.04 6.8          | `<version>-<revision>-plopaur-lts-ubuntu`      | .deb, amd64  | AppArmor    |
| `ubuntu-legacy` | Ubuntu 14.04-20.04                    | Ubuntu 24.04 6.8, defaults of 20.04 | `<version>-<revision>-plopaur-lts-ubuntu-legacy` | .deb, amd64 | AppArmor |
| `deb-686-pae` | Debian 7-12, Ubuntu 14.04-18.04         | Debian 12 6.1 (686-pae)   | `<version>-<revision>-plopaur-lts-deb-686-pae` | .deb, i386   | AppArmor    |
| `el`          | CentOS 7, 8 / Stream 8, Stream 9        | CentOS Stream 9 5.14      | `<version>-<revision>.plopaur-lts-el`          | .rpm, x86_64 | SELinux     |

Each variant is meant as a drop-in replacement for the distributions' own
kernels, so its config is the distribution's own config of the newest kernel
of the family, carried over to 6.12 (new options get their defaults), plus:

- every module that any kernel of the variant's distros had and that still
  exists in 6.12, e.g. the drivers CentOS 7 still had and RHEL 9 dropped, or
  those of Ubuntu's 32-bit kernels in `deb-686-pae`;
- the guest drivers of all common hypervisors, also those the old kernels
  lacked (see [Hypervisors](#hypervisors));
- every zram compressor (lzo, lzo-rle, lz4, lz4hc, zstd, deflate, 842); the
  default stays the distribution's: lz4 on 64-bit Debian, lzo-rle on the others;
- the options the old userspace needs (`REQUIRED_OPTS`, see
  [Compatibility options](docs/CONFIGS.md#compatibility-options)), no debug
  info and no BTF, no module compression, and modules signed at build time.

So the defaults follow the distribution: e.g. HZ 250 and ORC unwinder on
Debian, HZ 1000 and frame pointers on Ubuntu 22.04 and 24.04, `PREEMPT_VOLUNTARY` everywhere,
SELinux on the RHEL family so file labels keep being maintained as with the
stock kernel. A small selection of [Debian's original patches](docs/BUILDING.md#patches) on top of
the kernel.org source keeps the distributions'
[security defaults](#security-defaults). Options that only other distribution
patches provide (Secure Boot lockdown, RHEL's `RHEL_DIFFERENCES`, Debian's
runtime switch for x32, which is therefore off, Ubuntu 24.04's AppArmor
restriction of user namespaces) are not carried over. How the configs are generated, and how
to regenerate them, is described in
[How the configs are generated](docs/CONFIGS.md#how-the-configs-are-generated).

`ubuntu-legacy` has the drivers of `ubuntu`, but runs like the kernels of Ubuntu 14.04
to 20.04 where 22.04 and 24.04 decided otherwise: HZ 250, the Intel IOMMU off
unless booted with `intel_iommu=on`, the console on the firmware's framebuffer
(`efifb`, `vesafb`), `dmesg` for every user, NFSv2 server. Up to v6.12.123-1 these
releases used `ubuntu`.

`deb-686-pae` is for the Debian and Ubuntu releases that still had 32-bit
kernels, like Debian's own `686-pae` flavor: i686 CPU with PAE (check with
`grep -w pae /proc/cpuinfo`), up to 64 GB RAM and the NX bit. Where it differs
from Ubuntu's i386 kernels, and why to plan now for the next LTS series, which
drops 64 GB high memory and more than 8 CPUs:
[32-bit kernels](docs/INSTALLING.md#32-bit-kernels-deb-686-pae).

The suffix contains the project owner's GitHub name, so `uname -r` shows where a
kernel comes from and it can never be mistaken for a distribution kernel:

```
Debian:         Linux host 6.12.123-3-plopaur-lts-deb #3 SMP PREEMPT_DYNAMIC ... x86_64 GNU/Linux
Ubuntu:         Linux host 6.12.123-3-plopaur-lts-ubuntu #3 SMP PREEMPT_DYNAMIC ... x86_64 GNU/Linux
32-bit:         Linux host 6.12.123-3-plopaur-lts-deb-686-pae #3 SMP PREEMPT_DYNAMIC ... i686 GNU/Linux
RHEL family:    Linux host 6.12.123-3.plopaur-lts-el #3 SMP PREEMPT_DYNAMIC ... x86_64 x86_64 x86_64 GNU/Linux
```

The number after the version is the revision of the release. Packages:
`linux-image-<version>-<revision>-plopaur-lts-deb` (or `-ubuntu`, `-ubuntu-legacy`,
`-deb-686-pae`), `linux-headers-...` (deb); `kernel6.12-plopaur-lts-el` and
`kernel6.12-plopaur-lts-el-devel` (rpm).

## Development

Building the kernels yourself and maintaining this repository is described in
[`docs/`](docs/):

- [Building](docs/BUILDING.md): `build.sh`, requirements, package maintainer,
  CPU level, extras, adding a distro or variant, repository layout
- [Kernel configs](docs/CONFIGS.md): compatibility options, how `configs/` is
  generated from the distributions' own kernels, config check
- [Testing](docs/TESTING.md): boot test and userspace boot test with KVM,
  VMware and Hyper-V devices
- [CI and releases](docs/RELEASES.md): the GitHub Actions build, its schedule
  and how releases are published

## License

The scripts in this repository are released under the [MIT License](LICENSE).
The Linux kernel they download and build is licensed under GPL-2.0, and so are
the patches to it in `patches/`.
