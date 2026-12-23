# Kernel configs

## Compatibility options

Every build checks the `REQUIRED_OPTS` of each requested distro
(`distros/<distro>.conf`). All distros check:

- `MODULE_COMPRESS` off, because old kmod/module-init-tools cannot load compressed modules
- `RD_GZIP` and the other compressors the distro's initrd tool uses (`RD_XZ`,
  `RD_LZ4`, `RD_ZSTD`, per distro)
- `LEGACY_VSYSCALL_XONLY` and `X86_VSYSCALL_EMULATION`, because old glibc still
  calls the vsyscall page, and `IA32_EMULATION` for 32-bit programs
- `DEVTMPFS` and `DEVTMPFS_MOUNT`, for old udev
- `DEBUG_INFO_NONE`, to keep packages small

Most distros also check:

- `UEVENT_HELPER` (Debian and Ubuntu) and `FW_LOADER_USER_HELPER` (Debian,
  Ubuntu and CentOS 7), for old udev
- `IP_NF_IPTABLES_LEGACY=m` (all but CentOS 8 and Stream 9), because old
  iptables uses the legacy interface
- `MEMCG_V1` and `CPUSETS_V1` (all whose default is cgroup v1: Debian 7-10,
  Ubuntu 14.04-20.04, CentOS 7 and 8), because systemd's legacy or hybrid mode
  and LXC/Docker on these releases use the v1 controllers; since 6.11/6.12
  the kernel leaves the v1 memory and cpuset controllers out unless these are
  set, so memory limits of services and containers stop working

RHEL family:

- `XFS_FS` and `XFS_SUPPORT_V4` (XFS is the default root file system; file
  systems made by older releases may still have the v4 format), `BLK_DEV_DM`
  (LVM), `SECURITY_SELINUX` as default LSM, and `AUDIT`
- CentOS 8 and Stream 9 check nftables (`NF_TABLES`, `NFT_COMPAT`) instead of
  legacy iptables, because firewalld uses nftables there. Stream 9 also checks
  `CGROUP_BPF` and `BPF_SYSCALL`, which cgroup v2 (its default) needs for
  device control.

## How the configs are generated

`configs/<variant>.config` is not written by hand. `reference/rebase.py`
generates it from the kernels the distributions ship themselves, so that the
new kernel can replace them without surprises.

**Input** (all in [`reference/`](../reference/README.md), kept in the repository):

- the config and module list of the last kernel of every supported release
  and of its newest backport/HWE series (`reference/<distro>/<arch>/`),
  downloaded by `reference/fetch.sh` from the URLs in `reference/sources.tsv`
  and checked against `reference/SHA256SUMS`;
- `BASE_CONFIG` in `variants/<variant>.conf`: the newest of these configs in
  the variant's family (Debian 12's 6.12 for `deb`, Ubuntu 24.04's 6.8 for
  `ubuntu` and `ubuntu-legacy`, Debian 12's 6.1 686-pae for `deb-686-pae`, CentOS Stream 9's 5.14
  for `el`);
- `REQUIRED_OPTS` of the variant's distros (`distros/*.conf`);
- `reference/fragments/`: `common.config` (no debug info and no BTF, modules
  signed at build time with a fresh key, no distribution keys, every zram
  compressor: since 6.12 zram has its own backends, which configs from older
  kernels leave off except lzo, although their zram took any compressor of
  the crypto API; the default compressor stays the distribution's),
  `<variant>.config` for a single variant, and `hypervisor.config` (the
  guest drivers, see [Hypervisors](../README.md#hypervisors)).

**Steps**, per variant, in an unpacked tree of the new kernel with
[`patches/`](BUILDING.md#patches) applied:

1. `make olddefconfig` on the base config: it is carried over to the new
   kernel, and options that are new there get their Kconfig defaults.
2. `REQUIRED_OPTS` and the fragments `common.config` and `<variant>.config`
   are set exactly. The latter hold what the base config decides otherwise than
   the kernels of the variant's releases, e.g. in `el.config` features RHEL 9 turned
   off, and in `ubuntu-legacy.config` the HZ, IOMMU and console settings of 14.04
   to 20.04.
3. Every module that any reference kernel of the variant's distros had (and of
   those in `MODULES_FROM`: `ubuntu-legacy` also gets those of 22.04 and 24.04) and
   that still exists (also under a new name, see `reference/renamed.tsv`) and
   every option of `hypervisor.config` is raised to at least a module;
   nothing is lowered.
4. Options these depend on (menus, buses) are enabled, following the
   `depends on` and `select` lines of the Kconfig files, and everything is
   resolved again with `make olddefconfig`, until nothing changes.

It never changes a choice of the distribution (CPU type, preemption model, HZ,
...), never turns off an option the distribution has on (the module that would
do so is left out, e.g. `ext2` on Debian, whose ext2 file systems ext4 mounts),
and never enables options that change how every machine boots or are meant for
test builds (IOMMU, extra x86 platforms, EISA, device tree, `COMPILE_TEST`,
...; `NEVER` in `rebase.py`).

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
  broken ones, and embedded parts whose bus or platform is off);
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
for p in patches/*.patch; do patch -d /tmp/linux-6.12.121 -p1 < "$p"; done
python3 reference/rebase.py --src /tmp/linux-6.12.121  # all variants, or name some
python3 reference/compare.py --src /tmp/linux-6.12.121 # rewrites the NOTES.md files
./build.sh -V deb --config-only                        # compatibility checks, per variant
git diff configs/ reference/REBASE.md                  # review, then commit
```

Both scripts need only Python 3 and the kernel tree; `make olddefconfig` runs
with the host gcc, also for the 32-bit variant. A `rebase.py` run takes about
1.5 minutes for all variants.

## Config check

The configs stay in the repository, like a lock file: the build uses them as
they are, a change of an input shows up as a reviewable diff of the configs,
and the config of every release is the one at its tag. So that they do not
drift from their inputs, `rebase.py --check` generates them again without
writing anything and compares: the committed and the new config are both
resolved with `make olddefconfig` in the same tree, and every option that
differs is listed. It exits with 1 if there is one.

Both `rebase.py` and `rebase.py --check` also fail if an option of
`reference/fragments/hypervisor.config` (the guest drivers of the
[hypervisors](../README.md#hypervisors)) ends up off, for example because a
dependency changed in a new series. Options the variant's architecture does not
have are listed in `HYPERVISOR_SKIP` in `variants/<variant>.conf` (the 64-bit-only
ones for `deb-686-pae`); a listed option that is on is an error too, so the
list stays exact.

```sh
python3 reference/rebase.py --src /tmp/linux-6.12.121 --check   # all variants, or name some
```

`.github/workflows/config-check.yml` runs it against the latest kernel of the
series on every push and pull request that changes `configs/`, `distros/`,
`variants/`, `patches/` or `reference/`, and on demand (`gh workflow run config-check.yml`,
optionally `-f version=6.12.120`). It downloads and verifies the kernel source
like the build, builds no kernel and takes a few minutes. A failure means: a
config was edited by hand, an input changed without regenerating, or a new
point release changes the result; run `rebase.py` and commit.
