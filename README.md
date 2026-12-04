# lts-linux-kernel-backports

Build the latest longterm (LTS) Linux kernel and package it so it installs and
boots on older Debian, Ubuntu and RHEL-family releases, including ones whose own
kernels are long out of support.

## Why

New Linux kernel vulnerabilities (CVEs) are published constantly, and the
kernels of end-of-life distributions no longer receive fixes. Running a
current LTS kernel on such a system closes the kernel-side issues and is
better than doing nothing while important applications and services are
being migrated to a supported distribution.

It is a stopgap, not a replacement for migration: everything outside the
kernel (glibc, OpenSSL, OpenSSH, servers, libraries) stays unpatched on an
unsupported release. Where available, extended security support (e.g.
Freexian ELTS for Debian, Ubuntu Pro/ESM for Ubuntu) also covers userspace.
Test each kernel on a non-critical system first and keep the distribution's
own kernel installed as a fallback.

## Targets

All targets share two kernel builds (variants). Their configs differ only in the
default security module, so every distro of a variant gets the same packages:

| Variant | Kernel release (`uname -r`) | Config              | Format | Default LSM |
|---------|-----------------------------|---------------------|--------|-------------|
| `deb`   | `<version>-plopaur-lts-deb` | `configs/deb.config` | .deb   | AppArmor    |
| `el`    | `<version>-plopaur-lts-el`  | `configs/el.config`  | .rpm   | SELinux     |

| Distro                | Variant | Tested        |
|-----------------------|---------|---------------|
| Debian 7 "wheezy"     | `deb`   | yes, 6.12.120 |
| Debian 8 "jessie"     | `deb`   | config only   |
| Debian 9 "stretch"    | `deb`   | config only   |
| Debian 10 "buster"    | `deb`   | yes, 6.12.119 |
| Debian 11 "bullseye"  | `deb`   | config only   |
| Debian 12 "bookworm"  | `deb`   | config only   |
| Ubuntu 14.04 "trusty" | `deb`   | yes, 6.12.118 |
| Ubuntu 16.04 "xenial" | `deb`   | config only   |
| Ubuntu 18.04 "bionic" | `deb`   | config only   |
| Ubuntu 20.04 "focal"  | `deb`   | config only   |
| Ubuntu 22.04 "jammy"  | `deb`   | config only   |
| Ubuntu 24.04 "noble"  | `deb`   | config only   |
| CentOS 7              | `el`    | config only   |
| CentOS 8 / Stream 8   | `el`    | config only   |
| Rocky Linux 8         | `el`    | config only   |
| AlmaLinux 8           | `el`    | config only   |
| CentOS Stream 9       | `el`    | config only   |
| Rocky Linux 9         | `el`    | config only   |
| AlmaLinux 9           | `el`    | config only   |

**Tested**: "yes" means the packages were installed and booted on that
distribution. Wheezy ran the first 6.12.120-1 release packages
(`6.12.120-plopaur-lts-deb`, since withdrawn because they needed an x86-64-v3
CPU, see "CPU level"; the wheezy test machine has such a CPU). The buster and trusty tests used packages built
with the same steps `build.sh` now runs (`olddefconfig` plus `bindeb-pkg
KDEB_COMPRESS=gzip`), but by hand, before `build.sh` existed, with a per-distro
suffix (e.g. `6.12.118-trusty`) and the same config as today's `deb` variant.
"config only" means `build.sh --config-only` passes the compatibility checks,
but no package has been tried on that distribution yet.

### Package names

The suffix contains the project owner's GitHub name, so `uname -r` shows where a
kernel comes from and it can never be mistaken for a distribution kernel:

```
Debian/Ubuntu:  Linux host 6.12.120-plopaur-lts-deb #1 SMP PREEMPT_DYNAMIC ... x86_64 GNU/Linux
RHEL family:    Linux host 6.12.120-plopaur-lts-el #1 SMP PREEMPT_DYNAMIC ... x86_64 x86_64 x86_64 GNU/Linux
```

`#1` is the package revision. Packages: `linux-image-<version>-plopaur-lts-deb`,
`linux-headers-...` and `linux-libc-dev` (deb); `kernel-<version>_plopaur_lts_el`,
`kernel-devel` and `kernel-headers` (rpm, which does not allow `-` in versions).

Releases up to 6.12.120 used one suffix per distro (`6.12.120-buster`,
`6.12.120-trusty`, ...). The new packages install alongside those; remove old
ones when no longer needed, e.g. `sudo apt purge linux-image-6.12.120-buster`.

## Installing from a release

Ready-built packages are on the
[releases page](https://github.com/plopaur/lts-linux-kernel-backports/releases);
each release's notes contain these commands with the right file names.
Download the packages and `SHA256SUMS` with `curl` into one directory, check
them, then install; the distribution's own kernel stays installed as fallback.
(Install curl first if it is missing: `apt-get install curl` / `yum install curl`.)

Debian / Ubuntu:

```sh
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v6.12.120-1
curl -fL --remote-name-all \
     "$base/linux-image-6.12.120-plopaur-lts-deb_6.12.120-1_amd64.deb" \
     "$base/linux-headers-6.12.120-plopaur-lts-deb_6.12.120-1_amd64.deb" \
     "$base/SHA256SUMS"
grep -E ' linux-(image|headers)-6.12.120-plopaur-lts-deb_' SHA256SUMS | sha256sum -c -
sudo dpkg -i linux-image-6.12.120-plopaur-lts-deb_6.12.120-1_amd64.deb \
             linux-headers-6.12.120-plopaur-lts-deb_6.12.120-1_amd64.deb
```

CentOS / Rocky Linux / AlmaLinux:

```sh
base=https://github.com/plopaur/lts-linux-kernel-backports/releases/download/v6.12.120-1
curl -fL --remote-name-all \
     "$base/kernel-6.12.120_plopaur_lts_el-1.x86_64.rpm" \
     "$base/SHA256SUMS"
grep ' kernel-6.12.120_plopaur_lts_el-' SHA256SUMS | sha256sum -c -
sudo rpm -ivh kernel-6.12.120_plopaur_lts_el-1.x86_64.rpm
```

Replace the version with the one from the release you want. Notes:

- **Debian 7 wheezy:** its CA bundle (2013) does not know GitHub's certificate
  authority, so curl needs a current one. Copy it from a trusted, up-to-date
  machine (Debian/Ubuntu: `/etc/ssl/certs/ca-certificates.crt`, RHEL family:
  `/etc/pki/tls/certs/ca-bundle.crt`) and pass it with `--cacert`:

  ```sh
  # on the up-to-date machine:
  scp /etc/ssl/certs/ca-certificates.crt root@wheezy-host:/root/ca.crt
  # on wheezy: the same curl command as above, plus --cacert
  curl -fL --cacert /root/ca.crt --remote-name-all "$base/..." "$base/SHA256SUMS"
  ```

  Do not use `-k` / `--insecure` instead: `SHA256SUMS` would come over the
  same unverified connection, so the check would prove nothing. Ubuntu 14.04
  trusty and CentOS 7 work without this when their last ca-certificates
  update is installed.
- The `grep ... | sha256sum -c -` check works with any coreutils.
  `sha256sum -c SHA256SUMS --ignore-missing` would be shorter, but
  `--ignore-missing` needs coreutils 8.25 or later, which wheezy (8.13),
  trusty (8.21) and CentOS 7 (8.22) do not have.
- `linux-headers` / `kernel-devel` are only needed to build external modules
  (e.g. DKMS). Do not install the rpm `kernel-headers` unless needed (see the
  RPM section below).

## Usage

```sh
git clone https://github.com/plopaur/lts-linux-kernel-backports.git
cd lts-linux-kernel-backports
```

```sh
./build.sh                          # newest 6.12.x for all distros (both variants)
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
   imported via WKD the first time. Use `--no-verify` to skip the check.
3. Groups the requested distros by variant (`VARIANT=` in `distros/<distro>.conf`).
   Each variant is built once, even when several of its distros are requested.
4. Unpacks into `build/<variant>/`, copies `configs/<variant>.config` in and runs
   `make olddefconfig`.
5. Checks the compatibility options of every requested distro of the variant
   (`REQUIRED_OPTS` in `distros/<distro>.conf`) and stops if a new kernel
   version changed one of them.
6. Builds packages into `out/<variant>/`: `make bindeb-pkg KDEB_COMPRESS=gzip`
   for `deb`, `make binrpm-pkg` for `el` (see below).
   Gzip keeps the packages installable with old dpkg (1.16 on wheezy, 1.17 on
   trusty), which cannot read the zstd-compressed members that newer build hosts
   produce by default.

Build trees are deleted after a successful build unless you pass `--keep-build`.

### CPU level

The kernels run on any 64-bit x86 CPU (baseline x86-64). With
`CONFIG_GENERIC_CPU` the kernel build passes no `-march`, so the compiler's
default CPU level decides which CPUs can boot the result; some current
toolchains default to x86-64-v3 (AVX2/BMI2, Intel Haswell and newer). Such a
kernel resets right at boot on older CPUs, which happened with the first
6.12.120-1 release (withdrawn). `build.sh` therefore puts a `gcc` wrapper first
in `PATH` that adds `-march=x86-64` to every compiler call (also the boot
decompressor and the calls inside `dpkg-buildpackage`/`rpmbuild`), checks that
the result really targets baseline x86-64, and logs the compiler's own default.

`tests/boot-test.sh <package>` boots the kernel of a built package in QEMU on
the oldest x86-64 CPU model (`qemu64`); it passes when the kernel gets as far as
"Unable to mount root fs" (there is no disk). CI runs it after every build.

## Requirements (build host)

```sh
sudo apt install build-essential bc flex bison libelf-dev libssl-dev \
    dpkg-dev rsync cpio xz-utils curl gnupg kmod python3
# for rpm targets (CentOS, Rocky Linux, AlmaLinux):
sudo apt install rpm
# for tests/boot-test.sh:
sudo apt install qemu-system-x86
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
- `DEBUG_INFO_NONE`, to keep packages small

When a new kernel series adds options, run with `--save-config` to write the
resolved config back to `configs/<variant>.config`, then review and commit the diff.

## Adding a distro

Create `distros/<name>.conf`:

```sh
VARIANT=deb        # or el
REQUIRED_OPTS=( CONFIG_DEVTMPFS=y CONFIG_MODULE_COMPRESS=n ... )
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

## GitHub Actions

`.github/workflows/build.yml` builds the variants needed by the distros listed
in `CI_DISTROS`, one job per variant, in parallel on GitHub-hosted runners, and
uploads the packages as workflow artifacts (kept 30 days). It runs weekly
(Mondays 03:00 UTC) to pick up new point releases, or manually with an optional
series/version/revision/distros.

Each job ends with a short report in the run summary: build time, peak disk
use and package size. A build takes about 1.5-2 hours per variant (first runs,
then still per distro: wheezy 1h 26m, trusty 1h 43m, buster 1h 53m). A disk
cleanup step is included but disabled, since the runners currently have far
more free disk than the build needs. GitHub-hosted jobs are limited to 6 hours each; builds are free for
public repositories.

`CI_DISTROS` currently holds the targets tested on real systems:
`debian-wheezy-7`, `debian-buster-10` and `ubuntu-trusty-14.04`. Add more there
once they are tested.

### Releases

The weekly run first checks whether a GitHub Release `v<version>-<revision>`
(e.g. `v6.12.121-1`) already exists. If it does, nothing is built. If not, it
builds the packages and, when all builds succeed, publishes a release with
every package and a `SHA256SUMS` file. If a build fails, no release is made
and the next weekly run tries again.

Manual runs always build; they only publish a release with `-f release=true`.
To re-release a version (e.g. after a config change), raise the revision.
The release notes list which distros each set of packages is for.

```sh
gh workflow run build.yml                                   # latest 6.12.x, CI_DISTROS
gh workflow run build.yml -f version=6.12.120
gh workflow run build.yml -f distros="centos-7 rocky-9"     # other targets, once (builds el)
gh workflow run build.yml -f distros=all                    # every target (builds deb and el)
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
lib/rpm.sh        .rpm packaging (CentOS 7 and later)
configs/          kernel configs per variant (deb.config, el.config)
variants/         per-variant settings: format, kernel suffix, config
distros/          per-distro settings: variant, compatibility checks
tests/boot-test.sh  boots a built kernel in QEMU on a baseline x86-64 CPU
```

## License

The scripts in this repository are released under the [MIT License](LICENSE).
The Linux kernel they download and build is licensed under GPL-2.0.
