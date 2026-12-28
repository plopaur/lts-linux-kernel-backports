#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Write the notes of a release to stdout (GitHub Markdown), see docs/RELEASES.md.
#
# Usage: .github/release-notes.sh <dist-dir>
#
# <dist-dir> holds the release's files; only their names matter. A missing
# package is an error. Called by the release job of .github/workflows/build.yml.
# Environment:
#   VERSION, TAG   kernel version and release tag, e.g. 6.12.123, v6.12.123-1
#   MATRIX         the variants of this release: the build job's matrix (JSON)
#   GH_TOKEN, GH_REPO and GitHub's GITHUB_SERVER_URL, GITHUB_REPOSITORY,
#   GITHUB_SHA (the released commit), GITHUB_RUN_ID
# Needs gh and jq.
set -euo pipefail

dist=${1:?usage: $0 <dist-dir>}
: "${VERSION:?}" "${TAG:?}" "${MATRIX:?}"
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

major=${VERSION%%.*}
rev=${TAG##*-}
repo=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY
readme=$repo/blob/main/README.md
details=$repo/blob/$TAG/docs/INSTALLING.md   # as of this release
url=$repo/releases/download/$TAG
# Commits in this repository since the previous release; usually none, only
# the kernel version is new. By publishedAt: createdAt is the date of the
# tagged commit, the same for all releases built from one commit.
prev=$(gh release list --limit 100 --json tagName,publishedAt \
         -q "[.[] | select(.tagName != \"$TAG\")] | sort_by(.publishedAt) | last | .tagName // empty")
changes=
if [ -n "$prev" ]; then
  changes=$(gh api "repos/$GH_REPO/compare/$prev...$GITHUB_SHA" \
              -q '.commits[] | select(.parents | length == 1) | "- " + (.commit.message | split("\n")[0])')
fi
# Distros of each variant in a full build: the variant's title is the
# heading only if this release has all of them, else the distros are listed.
declare -A all=()
while IFS=$'\t' read -r variant _ _ distros _; do
  all[$variant]=$(tr ' ' '\n' <<<"$distros" | sort | xargs)
done < <("$root/build.sh" --print-variants)
# GitHub shows every newline of release notes as a line break: write
# each paragraph and list item as one line.
para() { echo "$*"; }
install=$(mktemp)   # the install commands, written along with the table
trap 'rm -f "$install"' EXIT

echo "Linux $VERSION (LTS) for older Debian, Ubuntu and RHEL-family releases."
echo
echo "Kernel changes: [ChangeLog-$VERSION](https://cdn.kernel.org/pub/linux/kernel/v$major.x/ChangeLog-$VERSION)"
if [ -n "$changes" ]; then
  echo
  echo "Changes in this repository since $prev:"
  echo
  echo "$changes"
fi
echo
para "Checked by CI for every distro below before this release: built with the" \
     "distro's compatibility checks, booted in QEMU on the oldest supported CPU and" \
     "with the distro's own userspace on the devices of KVM, VMware and Hyper-V" \
     "(Hyper-V: 64-bit only), see [Testing]($repo/blob/$TAG/docs/TESTING.md). This shows that each distro" \
     "boots, not that it works in real use. Results and skipped tests:" \
     "[build run]($repo/actions/runs/$GITHUB_RUN_ID)."
echo
echo "### Packages"
echo
echo "| Distribution | Kernel | Headers (optional) |"
echo "|---|---|---|"
# The table row of each variant; its install commands go to $install.
# In the order of the README's variant table; other variants last.
jq -r '.include | sort_by(.variant as $v | ["deb", "ubuntu", "ubuntu-legacy", "deb-686-pae", "el"] | (index($v) // 99), $v)[]
       | [.variant, .format, .suffix, .distros, .title] | @tsv' <<<"$MATRIX" |
while IFS=$'\t' read -r variant fmt suffix distros title; do
  kver=$VERSION-$rev$suffix   # uname -r
  rpm=kernel${VERSION%.*}$suffix
  [ "$fmt" != rpm ] || kver=$VERSION-$rev.${suffix#-}   # see kernel_release in lib/common.sh
  # files: the kernel, then the headers (optional, linked below the commands)
  case $fmt in
    deb) files=("$dist"/linux-image-${kver}_*.deb "$dist"/linux-headers-${kver}_*.deb)
         check="grep ' linux-image-${kver}_' SHA256SUMS | sha256sum -c -"
         initrd=/boot/initrd.img-$kver
         cmd="sudo dpkg -i" ;;
    rpm) files=("$dist"/$rpm-$VERSION-$rev.x86_64.rpm "$dist"/$rpm-devel-$VERSION-$rev.x86_64.rpm)
         check="grep ' $rpm-$VERSION-$rev' SHA256SUMS | sha256sum -c -"
         initrd=/boot/initramfs-$kver.img
         cmd="sudo rpm -ivh" ;;
  esac
  for f in "${files[@]}"; do
    [ -e "$f" ] || { echo "::error::missing package $f" >&2; exit 1; }
  done
  kernel=${files[0]##*/} headers=${files[1]##*/}
  if [ "$(tr ' ' '\n' <<<"$distros" | sort | xargs)" != "${all[$variant]:-}" ]; then
    title="$(echo $distros | sed 's/ /, /g') ($variant)"
  fi
  arch=x86_64
  if [ "$fmt" = deb ]; then arch=${kernel##*_}; arch=${arch%.deb}; fi
  case $fmt in
    deb) names=(linux-image linux-headers) ;;
    rpm) names=(kernel kernel-devel) ;;
  esac
  echo "| $title | [${names[0]} ($arch .$fmt)]($url/$kernel) | [${names[1]} ($arch .$fmt)]($url/$headers) |"
  {
  echo
  echo "<details>"
  echo "<summary><b>$title</b></summary>"
  echo
  echo "Kernel \`$kver\`:"
  echo
  echo '```sh'
  echo "# on a recent machine: download and check"
  echo "base=$url"
  echo "curl -fL --remote-name-all \\"
  echo "     \"\$base/$kernel\" \\"
  echo "     \"\$base/SHA256SUMS\""
  echo "$check"
  echo "scp $kernel old-host:"
  echo
  echo "# on the old target"
  echo "df -h /boot   # less than 100 MB free: first remove an old kernel, see below"
  echo "$cmd $kernel"
  if [ "$fmt" = rpm ]; then
    echo "sudo grubby --default-kernel   # /boot/vmlinuz-$kver"
  fi
  echo "# reboot only if the initrd exists; if not, /boot was full, see below"
  echo "ls -lh $initrd && sudo reboot"
  echo
  echo "# after the reboot"
  echo "uname -r   # $kver"
  echo '```'
  echo
  echo "Optional, only to build external modules (DKMS): [\`$headers\`]($url/$headers)"
  echo
  echo "</details>"
  } >> "$install"
done
echo
echo "### Before installing"
echo
para "- **Secure Boot:** the kernels are not signed for it and do not start while it" \
     "is on (the default in Hyper-V generation 2 VMs): turn it off or sign the kernel" \
     "yourself, see [Secure Boot]($details#secure-boot)."
para "- **Security defaults:** user namespaces, io_uring and perf are open to normal users" \
     "only where the distribution's own kernel allows it; for some the package writes a" \
     "file in \`/etc/sysctl.d\`, unless you have a setting of your own. Only Ubuntu 24.04's" \
     "AppArmor restriction of user namespaces is missing. See" \
     "[Security defaults]($details#security-defaults)."
para "- **Ubuntu 14.04 to 20.04:** use the \`-ubuntu-legacy\` packages; up to v6.12.123-1" \
     "these releases had the \`-ubuntu\` ones. Remove the old kernel under its old name."
para "- **New names:** in releases after v6.12.123-2 the revision is part of the kernel's name, and the" \
     "CentOS package is called \`kernel6.12-plopaur-lts-el\` instead of \`kernel\`. Remove older" \
     "kernels under their old name, see [Older names]($details#older-names)."
para "- **Fallback:** the distribution's own kernel stays installed; choose it in the" \
     "boot menu if the new one does not boot."
echo
echo "### Install commands"
echo
if [ "$rev" -gt 1 ]; then
  para "**Already installed an earlier revision of $VERSION?** This one is installed next" \
       "to it, like a new version. Remove the earlier one once this one works, see" \
       "[Space in /boot]($details#space-in-boot)."
  echo
fi
echo "Open the entry of your distribution:"
cat "$install"
echo
echo "### Before and after installing: space in /boot"
echo
para "Every version is installed next to the older ones and takes about 50-70 MB in" \
     "\`/boot\`, more with firmware in the initrd. On old systems \`/boot\` is often a" \
     "partition of 256 MB or less, which is full after a few updates; the new kernel" \
     "then has no initrd and does not boot. The packages check this and refuse to" \
     "install when there is too little space."
echo
para "- **Before:** have 100 MB free. If not, remove older kernels, but keep the running" \
     "one (\`uname -r\`) and one of the distribution's own as fallback."
para "- **After** the new kernel has booted and works: remove the previous version."
echo
para "Commands to remove a kernel, and what to do if \`/boot\` was full:" \
     "[Space in /boot]($details#space-in-boot)."
echo
echo "### Notes"
echo
para "- **Hypervisors:** guest drivers for KVM/QEMU, VMware, Hyper-V, Xen and VirtualBox" \
     "are included. Ubuntu's Hyper-V integration daemons need a link for the new kernel," \
     "see [Hyper-V]($details#hyper-v)."
para "- **Download on a recent machine** and copy the files with \`scp\`: old releases" \
     "often fail to download from GitHub over HTTPS because their SSL libraries and" \
     "CA certificates are outdated."
para "- **CPU microcode:** many mitigations for CPU vulnerabilities only work with" \
     "current microcode, and the microcode packages of old releases are years out of" \
     "date. Check after the first boot with" \
     "\`grep . /sys/devices/system/cpu/vulnerabilities/*\`, see" \
     "[CPU microcode]($details#cpu-microcode)."
para "- **Checking:** SHA256SUMS only shows that a download is complete. To check that" \
     "this repository's workflow built it:" \
     "\`gh attestation verify <file> --repo $GITHUB_REPOSITORY\`, see" \
     "[Checking the downloads]($details#checking-the-downloads)."
para "- **Headers** (\`linux-headers\`, \`kernel-devel\`) are optional, only needed to build" \
     "external modules (DKMS), which needs gcc 14 or later. Check them with" \
     "\`grep <file> SHA256SUMS | sha256sum -c -\`, copy and install them like the kernel, see" \
     "[Headers and external modules]($details#headers-and-external-modules)."
para "- **Source:** \`linux-$VERSION.tar.xz\` (as released on kernel.org; its" \
     "signature \`linux-$VERSION.tar.sign\` covers the uncompressed tar) is attached" \
     "below. Kernel configs, build scripts and the patches in \`patches/\` are this" \
     "repository at tag \`$TAG\`."
echo
para "Tested this release in a VM or on bare metal? Please open a" \
     "[test report]($repo/issues/new?template=test-report.yml), whether it works or not;" \
     "positive reports go into the [test table]($readme#distros-and-tests)."
