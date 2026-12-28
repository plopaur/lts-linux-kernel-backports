# Building it yourself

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
4. Unpacks into `build/<variant>/`, applies the [patches](#patches), copies
   `configs/<variant>.config` in and runs `make olddefconfig`.
5. Checks the [compatibility options](CONFIGS.md#compatibility-options) of every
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
     The kernel's `%post` copies vmlinuz, System.map and config to `/boot`
     before it runs `kernel-install`, not after: CentOS 7.0's `kernel-install`
     hands over to grubby's `new-kernel-pkg` at once, which runs
     `depmod -F /boot/System.map-<kver>` and dracut.
   - Both check the space in `/boot` before anything is written
     (`lib/scriptlets/boot-space.sh`, in the deb's `preinst` and the rpm's
     `%pre`), and the rpm's `%post` checks the initramfs afterwards
     (`lib/scriptlets/initramfs-check.sh`), because `rpm` reports success even
     when dracut failed. The rpm also owns its initramfs (`%ghost`, like Red
     Hat's kernels): CentOS 7's own tools leave it in `/boot` when a kernel is
     removed. The scripts are patched into the kernel's
     `scripts/package/builddeb` and `kernel.spec`; the build stops if they are
     missing from the packages.
   - The revision (`-r`) is part of the kernel release, so every revision is a kernel
     and a package of its own. For the debs a metapackage
     (`linux-image-plopaur-lts-deb-6.12`, `linux-headers-...`) depends on the newest one,
     for updates with apt. It is for an apt repository and not part of the releases.
   - The rpm is called `kernel6.12-plopaur-lts-el`, not `kernel`: `yum` and `dnf` keep
     only the newest few packages of a name and would remove the distribution's kernel.
     It provides `installonlypkg(kernel)`, so they install a new version next to the old one.
   - All host programs in the headers packages (modpost, sign-file, ...) are
     linked statically (`HOSTLDFLAGS=-static`,
     `HOSTPKG_CONFIG="pkg-config --static"`), so they run on the target's old
     glibc.

Build trees are deleted after a successful build unless you pass `--keep-build`.

## Requirements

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

## Package maintainer name and email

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

## CPU level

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

## Extras

An extra adds a few options on top of a variant's config for a handful of
users, without changing `configs/` or the releases: it is built only on request
and never published as a release. Each one is a fragment
`extras/<name>.config` with a `# Variants:` line naming the variants it is
for. The kernel gets a name of its own, `<version>-<revision><variant suffix>-<name>`
(e.g. `6.12.123-3-plopaur-lts-deb-binder`), so its packages install next to the
release kernels and an update of one never replaces the other.

| Extra | Variants | What it adds |
|---|---|---|
| `binder` | `deb` | Android binder IPC and binderfs, built in (Debian/Ubuntu ship it as the module `binder_linux`, which needs their own patch), no device created at boot: for Waydroid |

**binder caveat:** binderfs can be mounted inside a user namespace, so on a
system that allows unprivileged [user namespaces](INSTALLING.md#user-namespaces)
(Debian 11 and later by default) every local user can reach the binder code,
which has had serious security holes. Meant for desktops running Waydroid, not
for production servers. Users of an extra get no automatic updates: each new
kernel is a new run.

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

## Patches

`patches/*.patch` are applied to the kernel.org source of every variant, with
`patch -p1` right after unpacking. They are a selection of the original patches in
Debian's `linux` package (6.12.117-1), unchanged: only those that keep the
distributions' [security defaults](INSTALLING.md#security-defaults). Debian's other
patches are not applied:

| Patch | What it does |
|---|---|
| `add-sysctl-to-disallow-unprivileged-CLONE_NEWUSER-by-default` | adds the sysctl `kernel.unprivileged_userns_clone` (1: everybody may create user namespaces) |
| `security-perf-allow-further-restriction-of-perf_event_open` | adds the value 3 to `kernel.perf_event_paranoid`, only root, and the option `SECURITY_PERF_EVENTS_RESTRICT` that makes it the default (on in the Debian and Ubuntu variants) |
| `fs-enable-link-security-restrictions-by-default` | `fs.protected_symlinks` and `fs.protected_hardlinks` are 1; Debian 7-9 have no sysctl file for it |
| `af_802154-...`, `dccp-...`, `hamradio-...`, `rds-...` | opening a socket no longer loads these rarely used protocols |

Take another one only if a distribution's kernel behaves differently without it:
each has to be carried along with every new kernel. Lines may have moved, but
the lines around a change must be the same (no fuzz); if a new point release
changes them, the build stops with `does not apply`. Then take the current
version from
[Debian's package](https://salsa.debian.org/kernel-team/linux/-/tree/debian/latest/debian/patches)
or adapt it. A patch can add options, so `reference/rebase.py` needs a tree with
the patches applied, see
[How the configs are generated](CONFIGS.md#how-the-configs-are-generated).

## Adding a distro

Create `distros/<name>.conf`:

```sh
VARIANT=deb        # or ubuntu, ubuntu-legacy, el; several: VARIANT="deb deb-686-pae"
REQUIRED_OPTS=( CONFIG_DEVTMPFS=y CONFIG_MODULE_COMPRESS=n ... )
# optional, for tests/distro-test.sh:
TEST_SYSCTL="kernel.unprivileged_userns_clone=0"   # security defaults that differ from the kernel's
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
# MODULES_FROM="..."          # optional, further distros whose modules rebase.py enables
# KARCH=i386                  # optional, kernel ARCH (default x86_64)
# CROSS_COMPILE=i686-linux-gnu-  # optional cross compiler prefix
# MARCH=i686                  # optional, baseline -march (default x86-64)
# IGNORE_OPTS=(CONFIG_...)    # distro checks that do not apply to this arch
# HYPERVISOR_SKIP=(CONFIG_...) # guest options this arch does not have (config check)
```

## Layout

```
build.sh          entry point
lib/common.sh     paths, logging, distro and variant loading, prerequisite check
lib/fetch.sh      version lookup, download, signature check, unpacking
lib/config.sh     olddefconfig and compatibility checks
lib/deb.sh        .deb packaging
lib/rpm.sh        .rpm packaging (CentOS 7 and later)
lib/scriptlets/   added to the packages' install scripts (/boot space, initramfs, sysctl defaults)
docs/             installing, building, configs, testing and releases (this file and others)
configs/          kernel configs per variant (deb, ubuntu, ubuntu-legacy, deb-686-pae, el), generated
variants/         per-variant settings: format, kernel suffix, config
patches/          patches on top of the kernel.org source (security defaults, from Debian)
extras/           option fragments built only on request, never released (binder)
distros/          per-distro settings: variant, compatibility checks, test image
keys/             kernel.org release signing keys (Torvalds, Kroah-Hartman)
downloads/        kernel tarballs and signatures (cache, not in git)
build/, out/      build trees and finished packages per variant (not in git)
tests/boot-test.sh  boots a built kernel in QEMU on its baseline CPU (x86-64 or i686+PAE)
tests/distro-test.sh  boots a built kernel with a distro's real userspace in QEMU
tests/boot-menu-test.sh  does the boot loader of a CentOS cloud image pick the new kernel (run by hand)
tests/release-notes-test.sh  tests .github/release-notes.sh with sample file names
reference/        the distributions' own kernel configs and module lists, compared with 6.12
tools/trigger-build.sh  starts the release build when kernel.org has a new kernel
.github/workflows/build.yml          build, test and release
.github/workflows/config-check.yml   checks that configs/ matches reference/rebase.py
.github/workflows/release-notes-check.yml  runs tests/release-notes-test.sh
.github/workflows/release-check.yml  manual check of the release permissions
.github/release-notes.sh  writes the release notes
.github/runner-info.sh  logs where a CI job runs (cloud, CPU, disk, KVM)
.github/dependabot.yml  monthly updates of the pinned actions
.github/ISSUE_TEMPLATE/test-report.yml  test report form
```
