# lts-linux-kernel-backports

Build the latest longterm (LTS) Linux kernel and package it so it installs and
boots on older Debian, Ubuntu, RHEL-family and openSUSE Leap releases, including ones whose own
kernels are long out of support.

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

## Targets

All targets share four kernel builds (variants). The 64-bit configs differ only
in the default security module; `deb-686-pae` is the `deb` config converted to
32-bit x86 (i686, PAE). Every distro of a variant gets the same packages:

| Variant       | Kernel release (`uname -r`)         | Config                       | Format       | Default LSM |
|---------------|-------------------------------------|------------------------------|--------------|-------------|
| `deb`         | `<version>-plopaur-lts-deb`         | `configs/deb.config`         | .deb, amd64  | AppArmor    |
| `deb-686-pae` | `<version>-plopaur-lts-deb-686-pae` | `configs/deb-686-pae.config` | .deb, i386   | AppArmor    |
| `el`          | `<version>-plopaur-lts-el`          | `configs/el.config`          | .rpm, x86_64 | SELinux     |
| `suse`        | `<version>-plopaur-lts-suse`        | `configs/suse.config`        | .rpm, x86_64 | AppArmor    |

| Distro                  | Variant              | VMware                  | KVM                                      | Hardware |
|-------------------------|----------------------|-------------------------|------------------------------------------|----------|
| Debian 7 "wheezy"       | `deb`, `deb-686-pae` | 6.12.120-2 (production) | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Debian 8 "jessie"       | `deb`, `deb-686-pae` | -                       | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Debian 9 "stretch"      | `deb`, `deb-686-pae` | -                       | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Debian 10 "buster"      | `deb`, `deb-686-pae` | 6.12.120-2 (production) | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Debian 11 "bullseye"    | `deb`, `deb-686-pae` | -                       | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Debian 12 "bookworm"    | `deb`, `deb-686-pae` | -                       | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Ubuntu 14.04 "trusty"   | `deb`, `deb-686-pae` | 6.12.120-2 (production) | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Ubuntu 16.04 "xenial"   | `deb`, `deb-686-pae` | -                       | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Ubuntu 18.04 "bionic"   | `deb`, `deb-686-pae` | -                       | 6.12.120-3 (CI), 32-bit: 6.12.120-3 (CI) | -        |
| Ubuntu 20.04 "focal"    | `deb`                | -                       | 6.12.120-3 (CI)                          | -        |
| Ubuntu 22.04 "jammy"    | `deb`                | -                       | 6.12.120-3 (CI)                          | -        |
| Ubuntu 24.04 "noble"    | `deb`                | -                       | 6.12.120-3 (CI)                          | -        |
| CentOS 7                | `el`                 | -                       | 6.12.120-3 (CI)                          | -        |
| CentOS 8 / Stream 8     | `el`                 | -                       | 6.12.120-3 (CI, CentOS 8)                | -        |
| Rocky Linux 8           | `el`                 | -                       | 6.12.120-3 (CI)                          | -        |
| AlmaLinux 8             | `el`                 | -                       | 6.12.120-3 (CI)                          | -        |
| CentOS Stream 9         | `el`                 | -                       | 6.12.120-3 (CI)                          | -        |
| Rocky Linux 9           | `el`                 | -                       | 6.12.120-3 (CI)                          | -        |
| AlmaLinux 9             | `el`                 | -                       | 6.12.120-3 (CI)                          | -        |
| openSUSE Leap 42.3      | `suse`               | -                       | 6.12.120-3 (CI)                          | -        |
| openSUSE Leap 15.0-15.6 | `suse`               | -                       | 6.12.120-3 (CI, 15.6)                    | -        |

The Debian and Ubuntu releases that still had 32-bit kernels also get the
`deb-686-pae` packages, which match Debian's own `686-pae` flavor: i686 CPU with
PAE (Pentium Pro and later, except some early Pentium M and VIA C3 models;
check with `grep -w pae /proc/cpuinfo`), up to 64 GB RAM and the NX bit.

**VMware / KVM / Hardware**: the newest release (`<version>-<revision>`) whose
packages were installed and booted on that distribution, in a VMware VM, a
KVM/QEMU VM or on a physical machine. `(CI)` means booted only by the
userspace boot test of the CI build (see "Userspace boot test"): the distro's
init and udev start with the kernel, but nothing more is known; it is not
production use. The CI test boots one image per row; where a row covers several
versions, the tested one is named, e.g. `(CI, 15.6)`. `(production)` means the
kernel runs that distro in real use.
A plain entry means the 64-bit packages; 32-bit (`deb-686-pae`) tests are
listed separately, e.g. `6.12.120-2, 32-bit: 6.12.120-3`. "-" means not tested
there yet; every listed distro passes the compatibility checks of
`build.sh --config-only`. Tested a kernel? Please open
a [test report](https://github.com/plopaur/lts-linux-kernel-backports/issues/new?template=test-report.yml).

### Package names

The suffix contains the project owner's GitHub name, so `uname -r` shows where a
kernel comes from and it can never be mistaken for a distribution kernel:

```
Debian/Ubuntu:  Linux host 6.12.120-plopaur-lts-deb #1 SMP PREEMPT_DYNAMIC ... x86_64 GNU/Linux
32-bit:         Linux host 6.12.120-plopaur-lts-deb-686-pae #1 SMP PREEMPT_DYNAMIC ... i686 GNU/Linux
RHEL family:    Linux host 6.12.120-plopaur-lts-el #1 SMP PREEMPT_DYNAMIC ... x86_64 x86_64 x86_64 GNU/Linux
openSUSE:       Linux host 6.12.120-plopaur-lts-suse #1 SMP PREEMPT_DYNAMIC ... x86_64 x86_64 x86_64 GNU/Linux
```

`#1` is the package revision. Packages: `linux-image-<version>-plopaur-lts-deb`,
`linux-headers-...` and `linux-libc-dev` (deb); `kernel-<version>_plopaur_lts_el`
or `kernel-<version>_plopaur_lts_suse`, `kernel-devel` and `kernel-headers` (rpm,
which does not allow `-` in versions).

Releases up to 6.12.120 used one suffix per distro (`6.12.120-buster`,
`6.12.120-trusty`, ...). The new packages install alongside those; remove old
ones when no longer needed, e.g. `sudo apt purge linux-image-6.12.120-buster`.

## Installing from a release

Ready-built packages are on the
[releases page](https://github.com/plopaur/lts-linux-kernel-backports/releases);
each release's notes contain these commands with the right file names.
The distribution's own kernel stays installed as fallback.

It is easiest to download and check the packages on a recent machine and copy
them to the old target with `scp`: old releases often fail to download from
GitHub over HTTPS because their SSL libraries and CA certificates are outdated.

Debian / Ubuntu (64-bit; for 32-bit installs take the `-deb-686-pae_..._i386.deb`
files from the release notes instead):

```sh
# on a recent machine: download and check
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v6.12.120-2
curl -fL --remote-name-all \
     "$base/linux-image-6.12.120-plopaur-lts-deb_6.12.120-2_amd64.deb" \
     "$base/linux-headers-6.12.120-plopaur-lts-deb_6.12.120-2_amd64.deb" \
     "$base/SHA256SUMS"
grep -E ' linux-(image|headers)-6.12.120-plopaur-lts-deb_' SHA256SUMS | sha256sum -c -

# copy to the old target
scp linux-image-6.12.120-plopaur-lts-deb_6.12.120-2_amd64.deb \
    linux-headers-6.12.120-plopaur-lts-deb_6.12.120-2_amd64.deb old-host:

# on the old target (the files are in your home directory)
sudo dpkg -i linux-image-6.12.120-plopaur-lts-deb_6.12.120-2_amd64.deb \
             linux-headers-6.12.120-plopaur-lts-deb_6.12.120-2_amd64.deb
```

CentOS / Rocky Linux / AlmaLinux:

```sh
# on a recent machine: download and check
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v6.12.120-2
curl -fL --remote-name-all \
     "$base/kernel-6.12.120_plopaur_lts_el-2.x86_64.rpm" \
     "$base/SHA256SUMS"
grep ' kernel-6.12.120_plopaur_lts_el-' SHA256SUMS | sha256sum -c -

# copy to the old target
scp kernel-6.12.120_plopaur_lts_el-2.x86_64.rpm old-host:

# on the old target (the files are in your home directory)
sudo rpm -ivh kernel-6.12.120_plopaur_lts_el-2.x86_64.rpm
```

openSUSE Leap:

```sh
# on a recent machine: download and check
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v6.12.120-3
curl -fL --remote-name-all \
     "$base/kernel-6.12.120_plopaur_lts_suse-3.x86_64.rpm" \
     "$base/SHA256SUMS"
grep ' kernel-6.12.120_plopaur_lts_suse-' SHA256SUMS | sha256sum -c -

# copy to the old target
scp kernel-6.12.120_plopaur_lts_suse-3.x86_64.rpm old-host:

# on the old target (the files are in your home directory)
sudo rpm -ivh kernel-6.12.120_plopaur_lts_suse-3.x86_64.rpm
sudo dracut -f /boot/initrd-6.12.120-plopaur-lts-suse 6.12.120-plopaur-lts-suse
sudo grub2-mkconfig -o /boot/grub2/grub.cfg
```

Replace the version with the one from the release you want. Notes:

- `SHA256SUMS` comes from the same release as the packages, so it only shows
  that a download is complete, not who built it. Every file of a release also
  has a signed [build provenance attestation](https://docs.github.com/en/actions/security-for-github-actions/using-artifact-attestations)
  that ties it to this repository, the commit and the workflow run that built
  it. Check it on the recent machine with the GitHub CLI:
  `gh attestation verify <file> --repo plopaur/lts-linux-kernel-backports`
  (older releases, up to v6.12.120-3, have none).
- The `grep ... | sha256sum -c -` check works with any coreutils.
  `sha256sum -c SHA256SUMS --ignore-missing` would be shorter, but
  `--ignore-missing` needs coreutils 8.25 or later, which wheezy (8.13),
  trusty (8.21) and CentOS 7 (8.22) do not have.
- `linux-headers` / `kernel-devel` are only needed to build external modules
  (e.g. DKMS). Do not install the rpm `kernel-headers` unless needed (see the
  RPM sections below).
- Building external modules on the target needs **gcc 14 or later**: the
  kernel is built with gcc 15, and module builds use its compiler flags
  (e.g. `-fmin-function-alignment`). The host programs in these packages
  (modpost, sign-file, objtool, ...) are statically linked, so the target's
  glibc does not matter. gcc 14 is available on Ubuntu 24.04 (`gcc-14`),
  Rocky/AlmaLinux/CentOS Stream 8 and 9 (`gcc-toolset-14`, then
  `source /opt/rh/gcc-toolset-14/enable`) and openSUSE Leap 15.6 (`gcc14`).
  On Debian 7-12, Ubuntu 14.04-22.04, CentOS 7 and Leap 42.3 there is none:
  build external modules on a recent machine against the same
  `linux-headers` package instead, or include them in the kernel config.
- Each release also contains the kernel source it was built from
  (`linux-<version>.tar.xz`, unmodified from kernel.org, with its signature
  `linux-<version>.tar.sign`); the configs and scripts are this repository at
  the release tag.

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
(EPEL, openSUSE); keep `MOK.key` off the machine if you can.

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

## Usage

```sh
git clone https://github.com/plopaur/lts-linux-kernel-backports.git
cd lts-linux-kernel-backports
```

```sh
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
   signature. The kernel.org keys of Linus Torvalds and Greg Kroah-Hartman are
   imported via WKD the first time. Only a signature by one of their keys counts:
   the fingerprints from <https://www.kernel.org/signature.html> are fixed in
   `lib/fetch.sh`, so another key in the keyring with the same name or email is
   rejected. Use `--no-verify` to skip the check.
3. Groups the requested distros by variant (`VARIANT=` in `distros/<distro>.conf`,
   one or more). Each variant is built once, even when several of its distros
   are requested. `-V <variant>` builds only that variant.
4. Unpacks into `build/<variant>/`, copies `configs/<variant>.config` in and runs
   `make olddefconfig`.
5. Checks the compatibility options of every requested distro of the variant
   (`REQUIRED_OPTS` in `distros/<distro>.conf`) and stops if a new kernel
   version changed one of them.
6. Builds packages into `out/<variant>/`: `make bindeb-pkg KDEB_COMPRESS=gzip`
   for `deb` and `deb-686-pae`, `make binrpm-pkg` for `el` and `suse` (see below).
   `deb-686-pae` is cross-compiled (`ARCH=i386 CROSS_COMPILE=i686-linux-gnu-`);
   the host programs in its `linux-headers` package (modpost, sign-file, ...)
   are rebuilt as i386 binaries, so they match the target architecture.
   All host programs in the headers packages are linked statically
   (`HOSTLDFLAGS=-static`, `HOSTPKG_CONFIG="pkg-config --static"`), so they
   run on the target's old glibc.
   Gzip keeps the packages installable with old dpkg (1.16 on wheezy, 1.17 on
   trusty), which cannot read the zstd-compressed members that newer build hosts
   produce by default.

Build trees are deleted after a successful build unless you pass `--keep-build`.

### CPU level

The 64-bit kernels run on any 64-bit x86 CPU (baseline x86-64), the
`deb-686-pae` kernel on any i686 CPU with PAE. With
`CONFIG_GENERIC_CPU` the kernel build passes no `-march`, so the compiler's
default CPU level decides which CPUs can boot the result; some current
toolchains default to x86-64-v3 (AVX2/BMI2, Intel Haswell and newer). Such a
kernel resets right at boot on older CPUs, which happened with the first
6.12.120-1 release (withdrawn). `build.sh` therefore puts a `gcc` wrapper first
in `PATH` that adds `-march=x86-64` to every compiler call (also the boot
decompressor and the calls inside `dpkg-buildpackage`/`rpmbuild`), checks that
the result really targets baseline x86-64, and logs the compiler's own default.
For `deb-686-pae` the same is done with `i686-linux-gnu-gcc` and `-march=i686`
(no MMX/SSE).

`tests/boot-test.sh <package>` boots the kernel of a built package in QEMU on
the oldest x86-64 CPU model (`qemu64`), or for i386 packages on a Pentium II
with PAE (`pentium2,+pae`: i686 and MMX, no SSE); it passes when the kernel gets as far as
"Unable to mount root fs" (there is no disk). CI runs it after every build.

### Userspace boot test

`tests/distro-test.sh <distro> <package-dir>` boots the kernel with the real
userspace of a distribution: in a container of the distro's image
(`TEST_IMAGE` in `distros/<distro>.conf`) it installs the init system, udev and
the initrd tool (`TEST_SETUP`), then the kernel package with the distro's own
tools (`dpkg -i` with initramfs-tools, or `rpm -i` plus `dracut`), and adds a
boot hook (`rc.local`, a systemd unit on openSUSE). The container's file system
becomes an ext4 disk (`mke2fs -d`, no root needed) that QEMU boots with that
kernel and initrd. The test passes when the hook reports `LTS-BOOT-OK <uname -r>`
on the console, i.e. initrd, root mount, init and udev all worked; failed
systemd units are listed. The hook also checks the cgroup v1 memory and cpuset
controllers: in the hierarchy the init system mounted, or in one it mounts
itself, it looks for a file only the v1 interface has (`memory.limit_in_bytes`,
`cpuset.cpus`). A missing controller fails the test; `v2` in the output means
the system uses that controller on cgroup v2, so v1 cannot be checked there.
64-bit kernels run under KVM when `/dev/kvm` is writable (about a minute per
distro), otherwise emulated (a few minutes).
32-bit kernels are always emulated: under nested KVM on AMD hosts, such as the
GitHub runners, every 32-bit PAE kernel crashes right after init starts
(`#PF: reserved bit violation`), Debian's and Ubuntu's own as well, while they
boot fine emulated. `TEST_ACCEL=kvm` or `TEST_ACCEL=tcg` overrides the choice.

```sh
tests/distro-test.sh debian-buster-10 out/deb
TEST_LOG=boot.log tests/distro-test.sh centos-7 out/el    # keep the console log
```

CI runs it for every distro of each build and lists the results in
the run summary; the console logs are uploaded as `distro-boot-logs-*`. A boot
that does not finish fails the build (no release); a setup problem (archive
mirror or image not reachable, exit status 3) is only a warning. A passed CI
run counts for the KVM column of the targets table, marked `(CI)`.

## Requirements (build host)

```sh
sudo apt install build-essential bc flex bison libelf-dev libssl-dev \
    zlib1g-dev libzstd-dev pkgconf \
    dpkg-dev rsync cpio xz-utils zstd curl gnupg kmod python3 gawk
# Ubuntu 26.04 and later (OpenSSL links jitterentropy, needed for the static sign-file):
sudo apt install libjitterentropy3-dev
# for rpm targets (CentOS, Rocky Linux, AlmaLinux):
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

When a new kernel series adds options, run with `--save-config` to write the
resolved config back to `configs/<variant>.config`, then review and commit the diff.

## Adding a distro

Create `distros/<name>.conf`:

```sh
VARIANT=deb        # or el, suse; several: VARIANT="deb deb-686-pae"
REQUIRED_OPTS=( CONFIG_DEVTMPFS=y CONFIG_MODULE_COMPRESS=n ... )
# optional, for tests/distro-test.sh:
TEST_IMAGE=docker.io/debian/eol:buster
TEST_SETUP='apt-get update
apt-get install -y --no-install-recommends systemd-sysv udev kmod initramfs-tools busybox'
```

(`=n` means "not set".) If the distro needs an option the variant's config does
not have, change `configs/<variant>.config` (it then applies to every distro of
that variant), or add a new variant.

## Adding a variant

Create `variants/<name>.conf` and `configs/<name>.config`:

```sh
PKG=deb                       # or rpm
LOCALVERSION=-plopaur-lts-foo # becomes part of uname -r and the package names
# CONFIG=path                 # optional, default configs/<name>.config
# KARCH=i386                  # optional, kernel ARCH (default x86_64)
# CROSS_COMPILE=i686-linux-gnu-  # optional cross compiler prefix
# MARCH=i686                  # optional, baseline -march (default x86-64)
# IGNORE_OPTS=(CONFIG_...)    # distro checks that do not apply to this arch
```

## CentOS, Rocky Linux, AlmaLinux (RPM)

`lib/rpm.sh` builds with `make binrpm-pkg` and makes the packages readable by
rpm 4.11 (CentOS 7) and later: rpm v4 package format, gzip payload and sha256
file digests. It produces `kernel-<ver>_plopaur_lts_el`, `kernel-headers` and
`kernel-devel`, the same packages for every RHEL-family target.

The `el` config differs from the `deb` one only in the LSM:
SELinux is the active default (`CONFIG_LSM=...,selinux,...`) instead of AppArmor,
so file labels keep being maintained as with the stock kernel.

CentOS 8 and Stream 9 check nftables (`NF_TABLES`, `NFT_COMPAT`) instead of
legacy iptables, because firewalld uses nftables there. Stream 9 also checks
`CGROUP_BPF`, which cgroup v2 (its default) needs for device control. Rocky
Linux and AlmaLinux 8 and 9 have their own targets with the same checks as
CentOS 8 and Stream 9 respectively.

Installing (all RPM targets):

```sh
rpm -ivh kernel-6.12.*_plopaur_lts_el-*.x86_64.rpm   # -i, not -U: the stock kernel stays as fallback
grubby --default-kernel                              # %post ran kernel-install (dracut + boot entry); check the default
```

Do **not** install the `kernel-headers` rpm unless you really need it: it
obsoletes CentOS's own `kernel-headers`, which glibc-headers is built against.

Build host needs `rpmbuild` (`sudo apt install rpm`).

## openSUSE Leap (RPM)

The `suse` variant is packaged exactly like `el` (same `lib/rpm.sh`, readable
by rpm 4.11 on Leap 42.3), but AppArmor is the default LSM as on openSUSE's own
kernels (`CONFIG_LSM=...,apparmor,...`). Both Leap targets check Btrfs (the
default root fs, loaded from the initrd), XFS, xz-compressed initrds (openSUSE's
dracut default), AppArmor and audit; Leap 42.3 also legacy iptables for
SuSEfirewall2, Leap 15 also nftables for firewalld.

%post copies the kernel to `/boot` and runs `kernel-install`, but on openSUSE
that does not leave a usable initrd: Leap 15.6 writes `/boot/initrd-<version>`,
while Leap 42.3 and older 15.x put it into `/boot/<machine-id>/<version>/initrd`,
where openSUSE's GRUB does not look (tested in containers with the same rpm
packaging). Create the initrd explicitly and regenerate the GRUB menu:

```sh
k=6.12.120-plopaur-lts-suse                           # uname -r of the new kernel
rpm -ivh kernel-6.12.*_plopaur_lts_suse-*.x86_64.rpm   # -i: the stock kernel stays installed
dracut -f /boot/initrd-$k $k                          # initrd where GRUB finds it
grub2-mkconfig -o /boot/grub2/grub.cfg                # add the new kernel to the boot menu
```

A leftover `/boot/<machine-id>/` directory from `kernel-install` can be
removed; uninstalling the rpm removes it too.

GRUB's menu lists the newest kernel first, and the openSUSE default is
`GRUB_DEFAULT=saved`: pick the kernel once in the menu or set it with
`grub2-set-default`. Do **not** install the `kernel-headers` rpm: its files
belong to `linux-glibc-devel` on openSUSE.

## GitHub Actions

The jobs run on `ubuntu-26.04`, not `ubuntu-latest`: the runner image decides
the compiler and with it the CPU level and the gcc needed for external modules
(see "CPU level"), so a new image is a deliberate change. Actions are pinned to
commit SHAs; Dependabot proposes updates monthly.

`.github/workflows/build.yml` builds the variants needed by all distros (or,
in a manual run, only by those given in `distros`), one job per variant, in parallel on GitHub-hosted runners, and
uploads the packages as workflow artifacts (kept 30 days). It runs every 3
hours from 05:37 to 20:37 UTC to pick up new point releases of the series in
`SERIES` (currently only 6.12), or manually with an optional
version/revision/distros. kernel.org publishes stable releases between about
04:00 and 19:00 UTC, so a new one is built within about 3 hours.

Each job ends with a short report in the run summary: build time, peak disk
use and package size. A build takes about 1.5-2 hours per variant (first runs,
then still per distro: wheezy 1h 26m, trusty 1h 43m, buster 1h 53m). A disk
cleanup step is included but disabled, since the runners currently have far
more free disk than the build needs. GitHub-hosted jobs are limited to 6 hours each; builds are free for
public repositories.

### Releases

The scheduled run looks up the latest 6.12 point release on kernel.org and checks
whether a GitHub Release of it exists, in any revision (`v6.12.121-1`,
`v6.12.121-2`, ...). If one does, nothing is built and the run ends after a few
seconds. If not, it builds revision 1 for every distro and, when all builds
succeed (including the boot tests), publishes a release with every package, the
kernel source tarball and its signature, a `SHA256SUMS` file and a signed build
provenance attestation for each of these files. If a build fails, no release
is made and the next scheduled run tries again.

Manual runs always build; they only publish a release with `-f release=true`.
To re-release a version (e.g. after a config change), raise the revision.
The release notes list which distros each set of packages is for.

```sh
gh workflow run build.yml                                   # latest 6.12.x, all distros (four variants)
gh workflow run build.yml -f version=6.12.120
gh workflow run build.yml -f distros="centos-7 rocky-9"     # only these targets (builds el only)
gh workflow run build.yml -f release=true                   # build and publish a release
gh workflow run build.yml -f release=true -f revision=2     # re-release the same version
gh workflow disable build.yml                               # turn it off again
```

## Layout

```
build.sh          entry point
lib/common.sh     paths, logging, distro and variant loading, prerequisite check
lib/fetch.sh      version lookup, download, signature check, unpacking
lib/config.sh     olddefconfig and compatibility checks
lib/deb.sh        .deb packaging
lib/rpm.sh        .rpm packaging (CentOS 7, Leap 42.3 and later)
configs/          kernel configs per variant (deb, deb-686-pae, el, suse)
variants/         per-variant settings: format, kernel suffix, config
distros/          per-distro settings: variant, compatibility checks
tests/boot-test.sh  boots a built kernel in QEMU on its baseline CPU (x86-64 or i686+PAE)
tests/distro-test.sh  boots a built kernel with a distro's real userspace in QEMU
.github/workflows/release-check.yml  manual check of the release permissions
```

## License

The scripts in this repository are released under the [MIT License](LICENSE).
The Linux kernel they download and build is licensed under GPL-2.0.
