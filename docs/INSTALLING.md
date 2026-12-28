# Installing: details

Background for [installing](../README.md#installing) the packages, beyond the
summary in the README:

- [Space in /boot](#space-in-boot): removing old kernels, `/boot` was full
- [Older names](#older-names): packages up to v6.12.123-2
- [Checking the downloads](#checking-the-downloads)
- [Headers and external modules](#headers-and-external-modules)
- [CPU microcode](#cpu-microcode)
- [Security defaults](#security-defaults): user namespaces, io_uring, perf, per distribution
- [Secure Boot](#secure-boot)
- [Hyper-V](#hyper-v): integration daemons, file copy, Secure Boot
- [32-bit kernels (`deb-686-pae`)](#32-bit-kernels-deb-686-pae)

## Space in /boot

Each version is a package of its own, so installing a new one never removes an
older one. Measured with a minimal system of each distro, one kernel takes in
`/boot` (kernel, `System.map`, config and initrd):

| Distro              | One kernel | of it initrd |
|---------------------|-----------:|-------------:|
| Debian 7            | 46 MB      | 28 MB        |
| Debian 10           | 52 MB      | 35 MB        |
| Ubuntu 14.04        | 53 MB      | 31 MB        |
| Ubuntu 16.04        | 71 MB      | 49 MB        |
| Ubuntu 18.04        | 59 MB      | 37 MB        |
| CentOS 7            | 33-48 MB   | 11-26 MB     |

Installed firmware packages and extra initrd modules make the initrd larger,
so have 100 MB free. A `/boot` of 256 MB holds the distribution's own kernel, the
running one and a new one, but not many more: remove the previous version
after each successful update.

Packages of releases after v6.12.123-1 check this themselves: with too little space
in `/boot` for the kernel and its initrd (about 65-80 MB, more if an initrd
already there is larger) they refuse to install and change nothing. To install anyway,
skip the check:

```sh
sudo LTS_SKIP_BOOT_CHECK=1 dpkg -i linux-image-...      # or rpm -ivh kernel6.12-...
```

List the installed kernels; keep the running one and one of the
distribution's own:

```sh
uname -r                                  # running: do not remove
df -h /boot
dpkg -l 'linux-image*' | grep '^i'        # Debian, Ubuntu
rpm -qa 'kernel*' | sort                  # CentOS
```

Remove an old version, on Debian and Ubuntu (suffix `-deb`, `-ubuntu`,
`-ubuntu-legacy` or `-deb-686-pae`; the headers only if they are installed):

```sh
old=6.12.123-3-plopaur-lts-deb
sudo dpkg -P linux-headers-$old           # only if installed
sudo dpkg -P linux-image-$old             # also removes its initrd
```

On CentOS give the full name with version and revision, else `rpm -e` refuses as soon
as several versions are installed:

```sh
sudo rpm -e kernel6.12-plopaur-lts-el-devel-6.12.123-3   # only if installed
sudo rpm -e kernel6.12-plopaur-lts-el-6.12.123-3         # also removes its initramfs
```

Install with `rpm -ivh`, never with `rpm -U`, which removes all older versions at once.
Kernels up to v6.12.123-2 have [other names](#older-names).

### /boot was full

The new kernel then has no initrd and does not boot. `dpkg` stops with an error
(`No space left on device`), but `rpm` only prints it and still reports
success, so check that the initrd exists before every reboot. CentOS 7.0 can
even leave a cut-off initramfs behind; `gzip -t /boot/initramfs-...` finds it.
Packages of releases after v6.12.123-1 warn (`no complete initramfs was
created`) and delete a cut-off one. Do not reboot
yet; remove an old kernel as above, then:

```sh
# Debian, Ubuntu: finish the installation
sudo dpkg --configure -a

# CentOS: remove the new kernel and install it again
sudo rpm -e kernel6.12-plopaur-lts-el-6.12.123-3
sudo rpm -ivh kernel6.12-plopaur-lts-el-6.12.123-3.x86_64.rpm
```

On Ubuntu 14.04 to 20.04 the kernels are called `-ubuntu-legacy` in releases after
v6.12.123-1, before that `-ubuntu`: install the new one, then remove the old one
under its old name.

## Older names

In releases after v6.12.123-2 two names are different:

| | up to v6.12.123-2 | later |
|---|---|---|
| `uname -r` | `6.12.123-plopaur-lts-deb` | `6.12.123-3-plopaur-lts-deb`, with the revision |
| Debian, Ubuntu package | `linux-image-6.12.123-plopaur-lts-deb` | `linux-image-6.12.123-3-plopaur-lts-deb` |
| CentOS package | `kernel`, version `6.12.123_plopaur_lts_el` | `kernel6.12-plopaur-lts-el`, version `6.12.123` |

- **Every revision is a kernel of its own.** v6.12.123-4 is installed next to v6.12.123-3,
  like a new version, and the older one stays as a fallback. Before, it replaced the
  older one, and on CentOS that one had to be removed first.
- **The CentOS package no longer has the name of the distribution's kernel.** `yum` and
  `dnf` only keep the newest few packages of a name (`installonly_limit`), and `rpm -U`
  only one: with the same name they could remove the distribution's kernel, the fallback.

The new kernel is installed next to an old one as usual. Remove the old one under its
old name when the new one works:

```sh
# Debian, Ubuntu (suffix -deb, -ubuntu, -ubuntu-legacy or -deb-686-pae)
sudo dpkg -P linux-headers-6.12.122-plopaur-lts-deb      # only if installed
sudo dpkg -P linux-image-6.12.122-plopaur-lts-deb

# CentOS: always with version and revision, "kernel" is also the distribution's
sudo rpm -e kernel-devel-6.12.122_plopaur_lts_el-1       # only if installed
sudo rpm -e kernel-6.12.122_plopaur_lts_el-1
sudo rm -f /boot/initramfs-6.12.122-plopaur-lts-el.img   # CentOS 7 leaves it behind up to v6.12.123-1
```

Do not use `rpm -U` for these old packages: it removes all other packages named
`kernel`, the distribution's too.

## Checking the downloads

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
  (`linux-<version>.tar.xz`, as published on kernel.org, with its signature
  `linux-<version>.tar.sign`); the configs, scripts and the
  [patches](BUILDING.md#patches) applied to it are this repository at the
  release tag.

## Headers and external modules

`linux-headers` / `kernel-devel` are optional: the kernel runs without them,
they are only needed to build external modules (e.g. DKMS). The headers for user programs (`linux-libc-dev`, rpm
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

## CPU microcode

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
  adds the microcode to the initrd. In releases up to v6.12.123-2 CentOS 8's
  dracut left it out ("Disabling early microcode, because kernel does not
  support it"), even with `--early-microcode`: it looks for two options in the
  kernel's config file that Linux 6.12 no longer has. Later packages name them.
  CentOS 7 and 8 get no updates any more.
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

## Security defaults

The distributions' own kernels are stricter than the kernel.org kernel in some
places, by patches or settings of their own. Packages of releases after
v6.12.123-1 keep these defaults; with older ones most of this is open.

| Who may ...                                  | Distribution's own rule                 | With this kernel |
|----------------------------------------------|-----------------------------------------|------------------|
| create user namespaces                       | Debian 7-10: only root; CentOS 7: nobody; Ubuntu 24.04: restricted by AppArmor; others: everybody | the same, but on **Ubuntu 24.04 everybody**, see [User namespaces](#user-namespaces) |
| use io_uring                                 | CentOS Stream 9: nobody; CentOS 7 and 8 do not have it; others: everybody | the same (`kernel.io_uring_disabled = 2`) |
| use perf events (`perf`, `perf_event_open`)  | Debian 9-12 (8 with its 4.9 kernel) and Ubuntu 16.04 (with 4.15) to 24.04: only root | only root on every Debian and Ubuntu (`kernel.perf_event_paranoid = 3`), own programs on CentOS (2) |
| follow others' links in `/tmp`, hard-link others' files | nobody                       | nobody (`fs.protected_symlinks`, `fs.protected_hardlinks` = 1) |
| load the modules for RDS, DCCP, IEEE 802.15.4 and amateur radio (AX.25, NET/ROM, ROSE) by opening a socket | Debian: nobody; Ubuntu: nobody, except DCCP; CentOS 8 and Stream 9 have no DCCP | nobody; root can `modprobe` them |

Most of this is built into the kernel with a selection of
[Debian's original patches](BUILDING.md#patches).
Where the releases of a family differ, the package writes a file when it is
installed, which applies from the next boot:

- `/etc/sysctl.d/90-lts-userns.conf` on Debian 7-10 and CentOS 7;
- `/etc/sysctl.d/90-lts-io-uring.conf` on CentOS.

It does not write a file if

- the file exists already, also a changed one;
- the setting is in `/etc/sysctl.conf` or a `sysctl.d` directory;
- the distribution's kernel is running and is less strict at that moment, e.g.
  because a script changed the setting.

**To allow more**, set another value in that file, or for the built-in defaults in
a file of your own, e.g. `kernel.perf_event_paranoid = 2`. Do not delete the
package's file, or the next kernel package writes it again. Only after an upgrade
to a newer release of the distribution delete it: it stays when the kernels are
removed. To load one of the protocols at every boot, put its module (e.g. `ax25`)
into `/etc/modules` (Debian, Ubuntu) or `/etc/modules-load.d/` (CentOS).

**What still differs:**

- Debian's kernels leave Yama's `kernel.yama.ptrace_scope` at 0. Here it is 1, so
  a normal user can debug only programs started by the debugger; `gdb -p` and
  `strace -p` need root, or `kernel.yama.ptrace_scope = 0` in `/etc/sysctl.d`.
  Ubuntu sets 1 itself; CentOS sets 0 itself.
- Debian 11, 12 and 10 with its 5.10 kernel turn the Intel IOMMU on, except for the
  integrated graphics. Here it is off on Debian, as on Debian 7-9; to pass PCI devices
  through to VMs, boot with `intel_iommu=on`.
- With Secure Boot the distributions lock the kernel down; these kernels
  are not signed and do not, see [Secure Boot](#secure-boot).

### User namespaces

With user namespaces any local user can become root inside a namespace of their
own and reach kernel code that is otherwise for root only (nftables, mounts,
network setup). Many local privilege escalations of the last years started
there.

**To allow them** on Debian 7-10 or CentOS 7 (e.g. for rootless containers), set the
value in `/etc/sysctl.d/90-lts-userns.conf` to 1, on CentOS 7 to e.g. 10000.

**To restrict them** on the other distributions, if nothing there needs them:

```sh
echo 'kernel.unprivileged_userns_clone = 0' | sudo tee /etc/sysctl.d/90-userns.conf   # only root
sudo sysctl -p /etc/sysctl.d/90-userns.conf   # at once, if this kernel is running
```

This is worth it above all on Ubuntu 24.04, whose setting
`kernel.apparmor_restrict_unprivileged_userns` does not exist in this kernel.
What a normal user starts and needs them then fails with `Operation not
permitted`: rootless Podman and Docker, unprivileged LXC containers, Flatpak
and the sandbox of Chrome and Firefox. Docker and LXC started by root keep
working. `user.max_user_namespaces = 0` turns them off for root as well.

## Secure Boot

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

## Hyper-V

The guest drivers of all hypervisors are listed under
[Hypervisors](../README.md#hypervisors).

- **Secure Boot:** a VM that boots with UEFI Secure Boot on, as Hyper-V
  generation 2 VMs do by default, does not start the new kernel until Secure
  Boot is turned off in the VM's settings or the kernel is signed (see
  [Secure Boot](#secure-boot)).
- **Hyper-V integration daemons** (KVP: the host sees the guest's IP addresses
  and name; VSS: consistent backups) come from the distribution. Debian's and
  the RHEL family's `hyperv-daemons` work with any kernel. Ubuntu's
  `linux-cloud-tools-common` only has wrapper scripts that start
  `/usr/lib/linux-tools/$(uname -r)/<daemon>`, so with the new kernel they stop
  with `hv_kvp_daemon not found for kernel ...`. The stock kernel's daemons
  use interfaces 6.12 still has; linking them for the new kernel should work
  (not tested):

  ```sh
  new=6.12.123-3-plopaur-lts-ubuntu
  old=$(dirname "$(ls /usr/lib/linux-tools/*/hv_kvp_daemon | sort -V | tail -n 1)")
  sudo mkdir -p /usr/lib/linux-tools/$new
  for f in hv_kvp_daemon hv_vss_daemon lsvmbus; do sudo ln -s "$old/$f" /usr/lib/linux-tools/$new/; done
  ```
- **Hyper-V file copy from the host** (`Copy-VMFile`) does not work with the
  daemons of these releases: since 6.10 it needs `hv_fcopy_uio_daemon`, which
  none of them ships.

## 32-bit kernels (`deb-686-pae`)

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
