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

| Distro                | Config                               | Package suffix | Format | Tested        |
|-----------------------|--------------------------------------|----------------|--------|---------------|
| Debian 7 "wheezy"     | `configs/debian-wheezy-7.config`     | `-wheezy`      | .deb   | yes, 6.12.118 |
| Debian 8 "jessie"     | `configs/debian-jessie-8.config`     | `-jessie`      | .deb   | config only   |
| Debian 9 "stretch"    | `configs/debian-stretch-9.config`    | `-stretch`     | .deb   | config only   |
| Debian 10 "buster"    | `configs/debian-buster-10.config`    | `-buster`      | .deb   | yes, 6.12.119 |
| Debian 11 "bullseye"  | `configs/debian-bullseye-11.config`  | `-bullseye`    | .deb   | config only   |
| Debian 12 "bookworm"  | `configs/debian-bookworm-12.config`  | `-bookworm`    | .deb   | config only   |
| Ubuntu 14.04 "trusty" | `configs/ubuntu-trusty-14.04.config` | `-trusty`      | .deb   | yes, 6.12.118 |
| Ubuntu 16.04 "xenial" | `configs/ubuntu-xenial-16.04.config` | `-xenial`      | .deb   | config only   |
| Ubuntu 18.04 "bionic" | `configs/ubuntu-bionic-18.04.config` | `-bionic`      | .deb   | config only   |
| Ubuntu 20.04 "focal"  | `configs/ubuntu-focal-20.04.config`  | `-focal`       | .deb   | config only   |
| Ubuntu 22.04 "jammy"  | `configs/ubuntu-jammy-22.04.config`  | `-jammy`       | .deb   | config only   |
| Ubuntu 24.04 "noble"  | `configs/ubuntu-noble-24.04.config`  | `-noble`       | .deb   | config only   |
| CentOS 7              | `configs/centos-7.config`            | `-centos7`     | .rpm   | config only   |
| CentOS 8 / Stream 8   | `configs/centos-8.config`            | `-centos8`     | .rpm   | config only   |
| Rocky Linux 8         | `configs/rocky-8.config`             | `-rocky8`      | .rpm   | config only   |
| AlmaLinux 8           | `configs/almalinux-8.config`         | `-alma8`       | .rpm   | config only   |
| CentOS Stream 9       | `configs/centos-stream-9.config`     | `-centos9`     | .rpm   | config only   |
| Rocky Linux 9         | `configs/rocky-9.config`             | `-rocky9`      | .rpm   | config only   |
| AlmaLinux 9           | `configs/almalinux-9.config`         | `-alma9`       | .rpm   | config only   |

**Tested**: "yes" means the packages were installed and booted on that
distribution. Those packages were built with the same steps `build.sh` now runs
(`olddefconfig` plus `bindeb-pkg KDEB_COMPRESS=gzip`), but by hand, before
`build.sh` existed. "config only" means `build.sh --config-only` passes the
compatibility checks, but no package has been tried on that distribution yet.

## Usage

```sh
git clone https://github.com/plopaur/lts-linux-kernel-backports.git
cd lts-linux-kernel-backports
```

```sh
./build.sh                          # newest 6.12.x for all distros
./build.sh -d debian-wheezy-7       # one distro (repeat -d for several)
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
3. Unpacks into `build/<distro>/`, copies the distro config in and runs `make olddefconfig`.
4. Checks the compatibility options listed in `distros/<distro>.conf`
   (`REQUIRED_OPTS`) and stops if a new kernel version changed one of them.
5. Builds packages into `out/<distro>/`: `make bindeb-pkg KDEB_COMPRESS=gzip`
   for deb targets, `make binrpm-pkg` for rpm targets (see below).
   Gzip keeps the packages installable with old dpkg (1.16 on wheezy, 1.17 on
   trusty), which cannot read the zstd-compressed members that newer build hosts
   produce by default.

Build trees are deleted after a successful build unless you pass `--keep-build`.

## Requirements (build host)

```sh
sudo apt install build-essential bc flex bison libelf-dev libssl-dev \
    dpkg-dev rsync cpio xz-utils curl gnupg kmod python3
# for rpm targets (CentOS, Rocky Linux, AlmaLinux):
sudo apt install rpm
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
resolved config back to `configs/`, then review and commit the diff.

## Adding a distro

1. Copy a config to `configs/<name>.config`.
2. Create `distros/<name>.conf`:
   ```sh
   PKG=deb            # or rpm
   LOCALVERSION=-foo
   REQUIRED_OPTS=( CONFIG_DEVTMPFS=y CONFIG_MODULE_COMPRESS=n ... )
   ```
   (`CONFIG=path` overrides the config file location; `=n` means "not set".)

## CentOS, Rocky Linux, AlmaLinux (RPM)

`lib/rpm.sh` builds with `make binrpm-pkg` and makes the packages readable by
rpm 4.11 (CentOS 7) and later: rpm v4 package format, gzip payload and sha256
file digests. It produces `kernel-<ver>_<suffix>` (e.g. `_centos7`, `_rocky9`), `kernel-headers` and
`kernel-devel`.

The RPM configs differ from the Debian/Ubuntu ones only in the LSM:
SELinux is the active default (`CONFIG_LSM=...,selinux,...`) instead of AppArmor,
so file labels keep being maintained as with the stock kernel.

CentOS 8 and Stream 9 check nftables (`NF_TABLES`, `NFT_COMPAT`) instead of
legacy iptables, because firewalld uses nftables there. Stream 9 also checks
`CGROUP_BPF`, which cgroup v2 (its default) needs for device control. Rocky
Linux and AlmaLinux 8 and 9 have their own targets with the same checks as
CentOS 8 and Stream 9 respectively.

Installing (all RPM targets):

```sh
rpm -ivh kernel-6.12.*_centos7-*.x86_64.rpm   # -i, not -U: the stock kernel stays as fallback
                                              # (or _centos8, _centos9, _rocky8/9, _alma8/9)
grubby --default-kernel                       # %post ran kernel-install (dracut + boot entry); check the default
```

Do **not** install the `kernel-headers` rpm unless you really need it: it
obsoletes CentOS's own `kernel-headers`, which glibc-headers is built against.

Build host needs `rpmbuild` (`sudo apt install rpm`).

## GitHub Actions

`.github/workflows/build.yml` builds the distros listed in `CI_DISTROS` in
parallel on GitHub-hosted runners and uploads the packages as workflow
artifacts (kept 30 days). It runs weekly (Mondays 03:00 UTC) to pick up new
point releases, or manually with an optional series/version/revision/distros.

Each job ends with a short report in the run summary: build time, peak disk
use and package size. A build takes about 1.5-2 hours per distro (first run:
wheezy 1h 26m, trusty 1h 43m, buster 1h 53m). A disk cleanup step is included
but disabled, since the runners currently have far more free disk than the
build needs. GitHub-hosted jobs are limited to 6 hours each; builds are free for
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
`linux-libc-dev` has the same file name for every distro, so in releases it is
prefixed with the distro name.

```sh
gh workflow run build.yml                                   # latest 6.12.x, CI_DISTROS
gh workflow run build.yml -f version=6.12.120
gh workflow run build.yml -f distros="centos-7 rocky-9"     # other targets, once
gh workflow run build.yml -f distros=all                    # every target
gh workflow run build.yml -f release=true                   # build and publish a release
gh workflow run build.yml -f release=true -f revision=2     # re-release the same version
gh workflow disable build.yml                               # turn it off again
```

## Layout

```
build.sh          entry point
lib/common.sh     paths, logging, distro loading, prerequisite check
lib/fetch.sh      version lookup, download, signature check, unpacking
lib/config.sh     olddefconfig and compatibility checks
lib/deb.sh        .deb packaging
lib/rpm.sh        .rpm packaging (CentOS 7)
configs/          kernel configs per distro
distros/          per-distro settings
```

## License

The scripts in this repository are released under the [MIT License](LICENSE).
The Linux kernel they download and build is licensed under GPL-2.0.
