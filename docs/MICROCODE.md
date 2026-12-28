# CPU microcode on old distributions

How to give the new kernel current CPU microcode when there is no BIOS/UEFI
update for the machine.

- [Do you need this?](#do-you-need-this)
- [What your distribution has](#what-your-distribution-has)
- [Step 1: get the file for your CPU](#step-1-get-the-file-for-your-cpu)
- [Step 2: Debian 8-12, Ubuntu](#step-2-debian-8-12-ubuntu)
- [Step 2: Debian 7](#step-2-debian-7)
- [Step 2: CentOS 7, 8, Stream 8 and Stream 9](#step-2-centos-7-8-stream-8-and-stream-9)
- [Step 3: reboot and check](#step-3-reboot-and-check)
- [Undo](#undo)
- [What was tested](#what-was-tested)

The packages of this project contain no microcode. The kernel takes it from an
uncompressed cpio archive at the very start of the initrd, at every boot; it is
not stored in the CPU, so removing it and switching the machine off is enough to
go back. Loading it into the running system (late loading) is off in this kernel.

## Do you need this?

1. **Virtual machine?** Stop here: a guest cannot load microcode, it runs with
   the host's. Update the host.
2. **Is something missing?** After the first boot of the new kernel:

   ```sh
   grep . /sys/devices/system/cpu/vulnerabilities/*   # look for "Vulnerable", above all "no microcode"
   dmesg | grep microcode                             # Current revision: 0x...
   ```
3. **Is there a BIOS/UEFI update from the vendor?** Install that instead, if you
   can: it works for every system on the machine. AMD Zen 5 (family 1ah) needs
   one in any case, see [AMD](#amd).
4. Else continue. Keep the distribution's kernel as fallback; its initrd is not
   touched until you rebuild it.

## What your distribution has

The age of the microcode in the last versions of the free packages (as of December 2026):

| Distribution | Intel package | AMD package | Do this |
|---|---|---|---|
| Debian 12 | November 2025, updated | March 2025, updated | install the package |
| Ubuntu 24.04 | February 2026, updated | December 2025, updated | install the package |
| Ubuntu 22.04 | February 2026, updated | December 2019 with later fixes | Intel: install the package; AMD: steps 1-3 |
| Debian 11 | August 2025 | March 2025 | the package, or steps 1-3 for newer files |
| Ubuntu 20.04 | May 2025 | December 2019 with later fixes | steps 1-3 |
| Debian 10 | March 2024 | July 2023 | steps 1-3 |
| Ubuntu 18.04 | February 2023 | November 2018 | steps 1-3 |
| Ubuntu 16.04 | February 2021 | May 2018 | steps 1-3 |
| Debian 9 | June 2021 | November 2018 | steps 1-3 |
| Debian 8 | June 2020 | November 2018 | steps 1-3 |
| Ubuntu 14.04 | June 2019 | not loaded by this kernel | steps 1-3 |
| Debian 7 | not loaded by this kernel | not loaded by this kernel | steps 1-3 |
| CentOS Stream 9 | August 2026, updated | August 2026, updated | install the package |
| CentOS 7 | October 2023 | January 2024 | steps 1-3 |
| CentOS Stream 8 | August 2023 | January 2024 | steps 1-3 |
| CentOS 8 | June 2021 | July 2021 | steps 1-3 |

The packages are `intel-microcode` and `amd64-microcode` on Debian (section
`non-free`, from Debian 12 `non-free-firmware`) and Ubuntu, `microcode_ctl` and
`linux-firmware` on CentOS. Ubuntu Pro (ESM) has newer ones for 14.04 to 20.04.

Where the table says "install the package", this is all; then go on with
[step 3](#step-3-reboot-and-check):

```sh
# Debian, Ubuntu
sudo apt install intel-microcode      # AMD: amd64-microcode
sudo update-initramfs -u -k all

# CentOS Stream 9
sudo dnf install microcode_ctl        # AMD: linux-firmware
sudo dracut -f --kver "$(uname -r)"
```

## Step 1: get the file for your CPU

On the old machine: which file does its CPU need?

```sh
awk -F': *' '/^vendor_id/ {v=$2} /^cpu family/ {f=$2} /^model\t/ {m=$2} /^stepping/ {s=$2} /^$/ {exit}
  END {if (v ~ /Intel/) printf "intel-ucode/%02x-%02x-%02x\n", f, m, s
       else if (f < 21) print "amd-ucode/microcode_amd.bin"
       else printf "amd-ucode/microcode_amd_fam%02xh.bin\n", f}' /proc/cpuinfo
```

On a recent machine: download it and copy it over.

```sh
f=intel-ucode/06-3c-03        # the output of the command above
case $f in
  intel*) url=https://raw.githubusercontent.com/intel/Intel-Linux-Processor-Microcode-Data-Files/main ;;
  amd*)   url=https://gitlab.com/kernel-firmware/linux-firmware/-/raw/main ;;
esac
curl -fL -o microcode.bin "$url/$f" && scp microcode.bin old-host:
```

`404` for an Intel CPU: Intel has no update for it in this collection, there is
nothing to load. The one exception is `06-4f-01` (Broadwell-E/EX), which is in
`intel-ucode-with-caveats/` instead of `intel-ucode/`.

### AMD

Always take the current file. CPUs with the signature weakness of 2025 (EntrySign,
Zen 1 to Zen 5) only accept the newest updates after a BIOS update; for Zen 1 to
Zen 4 the file also has the last ones for older BIOS versions, and the kernel
picks the right one. For Zen 5 it has none: without a BIOS update nothing is loaded.
The list of updates in the files, by family, model and stepping, is in
[linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware/-/blob/main/amd-ucode/README).

## Step 2: Debian 8-12, Ubuntu

As root, in the directory with `microcode.bin`:

- [ ] Keep the files of the distribution's packages out of the initrd, if they are
      installed. They are older, and the kernel only looks at the first microcode
      file in the initrd, which would be theirs:

  ```sh
  [ ! -e /etc/default/intel-microcode ] || echo IUCODE_TOOL_INITRAMFS=no >> /etc/default/intel-microcode
  [ ! -e /etc/default/amd64-microcode ] || echo AMD64UCODE_INITRAMFS=no >> /etc/default/amd64-microcode
  ```
- [ ] Pack the file under the name the kernel looks for:

  ```sh
  name=GenuineIntel           # AMD: name=AuthenticAMD
  mkdir -p early/kernel/x86/microcode
  cp microcode.bin early/kernel/x86/microcode/$name.bin
  (cd early && find kernel | cpio -o -H newc) > /usr/local/share/early-microcode.cpio
  ```
- [ ] Have it added to every initrd from now on, also those of later kernels:

  ```sh
  cat > /etc/initramfs-tools/hooks/early-microcode <<'END'
  #!/bin/sh
  [ "$1" != prereqs ] || exit 0
  . /usr/share/initramfs-tools/hook-functions
  prepend_earlyinitramfs /usr/local/share/early-microcode.cpio
  END
  chmod +x /etc/initramfs-tools/hooks/early-microcode
  ```
- [ ] Rebuild the initrd of the new kernel (its version, if it is not running):

  ```sh
  update-initramfs -u -k "$(uname -r)"
  ```

Then [step 3](#step-3-reboot-and-check).

## Step 2: Debian 7

Its initramfs-tools cannot put anything in front of the initrd, and the microcode
packages of Debian 7 only support late loading, which this kernel does not have.
So a script adds it afterwards. As root:

- [ ] Do the first two points, packages and packing the file, as
      [above](#step-2-debian-8-12-ubuntu).
- [ ] Have it added after every `update-initramfs`:

  ```sh
  mkdir -p /etc/initramfs/post-update.d
  cat > /etc/initramfs/post-update.d/early-microcode <<'END'
  #!/bin/sh
  # $1: kernel version, $2: its initrd. update-initramfs keeps a checksum of it.
  cat /usr/local/share/early-microcode.cpio "$2" > "$2.new" && mv "$2.new" "$2" &&
      sha1sum "$2" > "/var/lib/initramfs-tools/$1"
  END
  chmod +x /etc/initramfs/post-update.d/early-microcode
  ```
- [ ] Rebuild the initrd: `update-initramfs -u -k "$(uname -r)"`

Then [step 3](#step-3-reboot-and-check).

## Step 2: CentOS 7, 8, Stream 8 and Stream 9

Needs a kernel package newer than v6.12.123-2: with older ones the initramfs of
CentOS 8 gets no microcode at all.

As root, in the directory with `microcode.bin`:

- [ ] Put the file where dracut looks first, `f` is the output of step 1:

  ```sh
  f=intel-ucode/06-3c-03
  install -D -m 644 microcode.bin "/lib/firmware/updates/$f"
  ```
- [ ] Intel only: switch off the older files of the package `microcode_ctl`. For some
      CPUs they would come before yours. This applies to every kernel on the machine:

  ```sh
  mkdir -p /etc/microcode_ctl/ucode_with_caveats
  touch /etc/microcode_ctl/ucode_with_caveats/disallow-early
  ```
- [ ] Rebuild the initramfs of the new kernel (its version, if it is not running):

  ```sh
  dracut -f --kver "$(uname -r)"
  ```

Later kernels get the file when they are installed. Then
[step 3](#step-3-reboot-and-check).

## Step 3: reboot and check

- [ ] Is the microcode in the initrd? Before you reboot, the command must print
      `GenuineIntel.bin` or `AuthenticAMD.bin`:

  ```sh
  head -c 4096 /boot/initrd.img-"$(uname -r)" | grep -ao 'microcode/[A-Za-z]*\.bin'          # Debian, Ubuntu
  lsinitrd /boot/initramfs-"$(uname -r)".img | grep 'microcode/[A-Za-z]*\.bin'               # CentOS
  ```
- [ ] Reboot, then:

  ```sh
  dmesg | grep microcode
  grep . /sys/devices/system/cpu/vulnerabilities/*
  ```

  `Updated early from: 0x...` means that the CPU took it. Only `Current revision:`
  means that nothing was loaded: the BIOS already has this revision or a newer one,
  the file is for another CPU, or (AMD) it needs a newer BIOS.

The microcode does not update itself: look for a new file from time to time and
repeat steps 1 and 2.

If the machine does not boot any more, start the distribution's kernel from the boot
menu, or add `dis_ucode_ldr` to the kernel command line: the kernel then loads none.

## Undo

As root; then switch the machine off and on again, a reboot may keep the microcode.

```sh
# Debian, Ubuntu
rm -f /etc/initramfs-tools/hooks/early-microcode /etc/initramfs/post-update.d/early-microcode /usr/local/share/early-microcode.cpio
[ ! -e /etc/default/intel-microcode ] || sed -i '/^IUCODE_TOOL_INITRAMFS=no$/d' /etc/default/intel-microcode
[ ! -e /etc/default/amd64-microcode ] || sed -i '/^AMD64UCODE_INITRAMFS=no$/d' /etc/default/amd64-microcode
update-initramfs -u -k "$(uname -r)"

# CentOS (f as in step 2)
rm -f "/lib/firmware/updates/$f" /etc/microcode_ctl/ucode_with_caveats/disallow-early
rmdir --ignore-fail-on-non-empty "/lib/firmware/updates/${f%/*}"   # an empty one hides the distribution's files
dracut -f --kver "$(uname -r)"
```

## What was tested

In December 2026, with test builds of Linux 6.12.123:

- **Commands of step 2, the check of the initrd and undo:** run as they are written
  here, each with a file for Intel and one for AMD, in containers of all Debian
  and Ubuntu versions of the table (64-bit; 32-bit up to Debian 12 and Ubuntu
  18.04) and in the cloud images of CentOS 7, 8, Stream 8 and Stream 9. On Debian
  and Ubuntu with the distribution's packages installed, and with the initrd
  rebuilt again afterwards.
- **AMD files:** which update the kernel picks for old and new BIOS versions
  follows from its source code and the files, it was not tried.
- **Not tested: that a real CPU takes the update.** That needs the hardware; in a
  virtual machine the kernel does not even try. If you did it on a real machine,
  please report the CPU, the distribution and the `dmesg` line in an
  [issue](https://github.com/plopaur/lts-linux-kernel-backports/issues).
