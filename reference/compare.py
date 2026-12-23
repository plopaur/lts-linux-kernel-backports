#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
"""Compare the distributions' own kernels (reference/<distro>/<arch>/) with
the kernel series built here and with the build variants' configs, and write
reference/<distro>/NOTES.md.

For each reference kernel:
  - modules: still in the new series, and enabled in the variant config?
    Modules that no longer exist are listed with the reason when it is known
    (reference/removed.tsv).
  - options: set (y/m) in the reference kernel, but not available in the new
    series for that architecture, or available but off in the variant config.
  - compatibility options: side by side with the variant config.

Usage: reference/compare.py --src <unpacked kernel tree> [distro...]
"""
import argparse, json, os, re, subprocess, sys, tempfile
from collections import defaultdict

REF = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(REF)

# Options shown side by side for every kernel: what old userspace depends on,
# and settings that change behaviour.
COMPAT = """
DEVTMPFS DEVTMPFS_MOUNT UEVENT_HELPER FW_LOADER_USER_HELPER FW_LOADER_COMPRESS
MODULES MODULE_SIG MODULE_COMPRESS MODULE_COMPRESS_GZIP MODULE_COMPRESS_XZ MODULE_COMPRESS_ZSTD
BLK_DEV_INITRD RD_GZIP RD_BZIP2 RD_LZMA RD_XZ RD_LZO RD_LZ4 RD_ZSTD
IA32_EMULATION X86_X32 X86_X32_ABI X86_VSYSCALL_EMULATION LEGACY_VSYSCALL_NATIVE
LEGACY_VSYSCALL_EMULATE LEGACY_VSYSCALL_XONLY LEGACY_VSYSCALL_NONE UID16 USELIB SYSVIPC
X86_PAE HIGHMEM4G HIGHMEM64G NR_CPUS HZ PREEMPT_NONE PREEMPT_VOLUNTARY PREEMPT
TRANSPARENT_HUGEPAGE_ALWAYS TRANSPARENT_HUGEPAGE_MADVISE
CGROUPS MEMCG MEMCG_V1 MEMCG_SWAP MEMCG_KMEM CPUSETS CPUSETS_V1 CGROUP_BPF BLK_CGROUP
CFS_BANDWIDTH RT_GROUP_SCHED USER_NS FHANDLE AUTOFS4_FS AUTOFS_FS SECCOMP BPF_SYSCALL
SECURITY_SELINUX SECURITY_APPARMOR DEFAULT_SECURITY_SELINUX DEFAULT_SECURITY_APPARMOR
DEFAULT_SECURITY_DAC LSM AUDIT SECURITY_YAMA SECURITY_DMESG_RESTRICT
IP_NF_IPTABLES IP_NF_IPTABLES_LEGACY IP6_NF_IPTABLES IP6_NF_IPTABLES_LEGACY NF_TABLES NFT_COMPAT
BRIDGE_NETFILTER NETFILTER_XT_MATCH_CONNTRACK NF_CONNTRACK_PROCFS IP_VS VETH OVERLAY_FS AUFS_FS
EXT2_FS EXT3_FS EXT4_FS EXT4_USE_FOR_EXT2 XFS_FS XFS_SUPPORT_V4 BTRFS_FS REISERFS_FS JFS_FS
NFS_FS NFS_V2 NFS_V3 NFS_V4 NFS_V4_1 NFS_V4_2 NFSD NFSD_V2 NFSD_V3 NFSD_V4 CIFS
FUSE_FS SQUASHFS ISO9660_FS UDF_FS VFAT_FS NTFS_FS NTFS3_FS
BLK_DEV_DM BLK_DEV_MD MD_RAID456 DM_CRYPT DM_MULTIPATH BLK_DEV_LOOP
EFI EFI_STUB EFI_VARS EFIVAR_FS FB_EFI FB_VESA DRM_SIMPLEDRM SYSFB_SIMPLEFB DRM_FBDEV_EMULATION
VT VT_CONSOLE INPUT_EVDEV KEXEC KEXEC_FILE CRASH_DUMP HIBERNATION IKCONFIG IKCONFIG_PROC
HYPERVISOR_GUEST PARAVIRT KVM_GUEST XEN HYPERV VMWARE_PVSCSI VMXNET3 VBOXGUEST
VIRTIO_PCI VIRTIO_BLK VIRTIO_NET VIRTIO_SCSI VIRTIO_CONSOLE VIRTIO_BALLOON
""".split()

# Out-of-tree or distro-only module locations (path prefixes, relative to
# lib/modules/<release>/).
OUT_OF_TREE = [
    (r'^kernel/ubuntu/', 'Ubuntu-only driver (ubuntu/ in the Ubuntu kernel tree)'),
    (r'^kernel/(zfs|spl)/', 'ZFS (OpenZFS, built only into Ubuntu kernels, not in Linux)'),
    (r'^(updates|extra|weak-updates)/', 'out-of-tree module shipped with the distribution kernel'),
]


def parse_config(path):
    d = {}
    with open(path, errors='replace') as f:
        for line in f:
            m = re.match(r'^CONFIG_(\w+)=(.*)$', line)
            if m:
                d[m[1]] = m[2]
                continue
            m = re.match(r'^# CONFIG_(\w+) is not set', line)
            if m:
                d[m[1]] = 'n'
    return d


def walk(top):
    """os.walk in a fixed order: the file system's own order differs between
    machines, and with it which of two equal names would be found first."""
    for dp, dns, fns in os.walk(top):
        dns.sort()
        yield dp, dns, sorted(fns)


def kbuild_map(src):
    """module path (e.g. drivers/net/foo.ko) -> set of gating symbols."""
    skip = {'tools', 'Documentation', 'scripts', 'usr'}
    # "<prefix>-<cond> += items"; <cond> is $(CONFIG_X), ${CONFIG_X}, y, m or an
    # expression such as $(subst y,$(CONFIG_A),$(CONFIG_B)) (its last CONFIG_
    # symbol, the module's own option).
    asg_re = re.compile(r'^\s*([A-Za-z0-9_]+(?:-[A-Za-z0-9_]+)*?)-(\$[({].*?[)}]+|y|m)\s*[:+]?=\s*(.*)$')
    sym_re = re.compile(r'CONFIG_(\w+)')
    gate, entries = {}, []
    for dp, dns, fns in walk(src):
        rel = os.path.relpath(dp, src)
        if rel.split(os.sep)[0] in skip:
            dns[:] = []
            continue
        for fn in fns:
            if not (fn in ('Makefile', 'Kbuild') or fn.startswith('Makefile.')):
                continue
            with open(os.path.join(dp, fn), errors='replace') as f:
                txt = f.read().replace('\\\n', ' ')
            lists = defaultdict(list)   # helper variable (e.g. infiniband-y) -> [(item, sym)]
            for line in txt.splitlines():
                m = asg_re.match(line)
                if not m:
                    continue
                prefix, cond = m[1], m[2]
                s = sym_re.findall(cond)
                sym = s[-1] if s else None
                items = []
                for item in m[3].split('#')[0].split():
                    v = re.fullmatch(r'\$\(([A-Za-z0-9_-]+)-(y|m)\)', item)
                    if v:
                        items += [(i, s2 or sym) for i, s2 in lists.get(v[1], [])]
                    else:
                        items.append((item, sym))
                if prefix != 'obj':
                    lists[prefix] += items
                    for item, _ in items:
                        if item.endswith('.o'):
                            COMPOSITE[os.path.normpath(os.path.join(rel, item[:-2]))] = \
                                os.path.normpath(os.path.join(rel, prefix))
                    continue
                for item, isym in items:
                    if item.endswith('/'):
                        if isym:
                            gate.setdefault(os.path.normpath(os.path.join(rel, item)), isym)
                    elif item.endswith('.o'):
                        p = os.path.normpath(os.path.join(rel, item[:-2]))
                        entries.append((os.path.dirname(p), os.path.basename(p), isym))

    def gating(d):
        while d and d != '.':
            if d in gate:
                return gate[d]
            d = os.path.dirname(d)
        return None
    out = defaultdict(set)
    for d, name, sym in entries:
        s = sym or gating(d)
        if s:
            out[f'{d}/{name}.ko'].add(s)
    return out


def kconfig_symbols(src):
    syms = set()
    for dp, dns, fns in walk(src):
        if os.path.relpath(dp, src).split(os.sep)[0] in ('Documentation', 'tools'):
            dns[:] = []
            continue
        for fn in fns:
            if fn.startswith('Kconfig'):
                with open(os.path.join(dp, fn), errors='replace') as f:
                    for line in f:
                        m = re.match(r'^\s*(?:menu)?config\s+(\w+)', line)
                        if m:
                            syms.add(m[1])
    return syms


def resolve(src, karch, config, tmp):
    """olddefconfig of a reference config in the new tree for that arch."""
    out = os.path.join(tmp, 'o')
    os.makedirs(out, exist_ok=True)
    with open(config, 'rb') as fi, open(os.path.join(out, '.config'), 'wb') as fo:
        fo.write(fi.read())
    subprocess.run(['make', '-s', '-C', src, f'O={out}', f'ARCH={karch}', 'olddefconfig'],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return parse_config(os.path.join(out, '.config'))


VARIANT_CONFIGS = {}


def variant_config(args, variant, karch):
    """configs/<variant>.config as the build sees it: resolved with `make
    olddefconfig`, which also fills in the options the toolchain decides
    (CC_HAS_*, AS_*, ...) that the file leaves out."""
    if variant not in VARIANT_CONFIGS:
        with tempfile.TemporaryDirectory(dir=args.tmp) as tmp:
            VARIANT_CONFIGS[variant] = resolve(
                args.src, karch, os.path.join(ROOT, 'configs', variant + '.config'), tmp)
    return VARIANT_CONFIGS[variant]


def load_removed():
    """reference/removed.tsv: regex on module path or CONFIG name -> note."""
    rules = []
    path = os.path.join(REF, 'removed.tsv')
    if os.path.exists(path):
        with open(path) as f:
            for line in f:
                if line.strip() and not line.startswith('#'):
                    pat, note = line.rstrip('\n').split('\t', 1)
                    rules.append((re.compile(pat), note))
    return rules


def load_renamed():
    """reference/renamed.tsv: old module name -> module name in the new series."""
    ren = {}
    path = os.path.join(REF, 'renamed.tsv')
    if os.path.exists(path):
        with open(path) as f:
            for line in f:
                if line.strip() and not line.startswith('#'):
                    old, new = line.rstrip('\n').split('\t')[:2]
                    ren[norm(old)] = norm(new)
    return ren


def kver(krel):
    m = re.match(r'(\d+)\.(\d+)(?:\.(\d+))?', krel)
    return tuple(int(x or 0) for x in m.groups()) if m else (0,)


def reference_distros():
    """The distros that have reference kernels: the first column of sources.tsv
    (not fragments/ or other folders of reference/)."""
    with open(os.path.join(REF, 'sources.tsv')) as f:
        return sorted({l.split('\t', 1)[0] for l in f if l.strip() and not l.startswith('#')})


def scan_lastseen(distros):
    for distro in distros:
        for arch in sorted(os.listdir(os.path.join(REF, distro)), reverse=True):   # x86_64 first
            d = os.path.join(REF, distro, arch)
            if not os.path.isdir(d):
                continue
            for f in sorted(os.listdir(d)):
                if not (f.startswith('modules-') and f.endswith('.txt')):
                    continue
                krel = f[len('modules-'):-len('.txt')]
                v = kver(krel)
                with open(os.path.join(d, f)) as fh:
                    for line in fh:
                        name = norm(os.path.basename(line.strip())[:-3])
                        if name not in LASTSEEN or v > LASTSEEN[name][0]:
                            LASTSEEN[name] = (v, f'{distro} {krel}')


def distro_variants(distro):
    with open(os.path.join(ROOT, 'distros', distro + '.conf')) as f:
        m = re.search(r'^VARIANT=("?)([^"#\n]*)\1', f.read(), re.M)
    return m[2].split() if m else []


def variant_arch(variant):
    with open(os.path.join(ROOT, 'variants', variant + '.conf')) as f:
        m = re.search(r'^KARCH=(\S+)', f.read(), re.M)
    return m[1] if m else 'x86_64'


RENAMED = {}
SERIES = []      # the new series as [major, minor, 999], for comparisons with LASTSEEN
LASTSEEN = {}    # module name -> (version tuple, "distro release") of the newest reference kernel with it
ALIASES = {}     # old module name still accepted by modprobe -> modules
COMPOSITE = {}   # object path without .o -> composite module path without .ko


def module_aliases(src, kmap):
    """MODULE_ALIAS(_CRYPTO|_FS) names in the new series -> module paths."""
    alias_re = re.compile(r'MODULE_ALIAS(?:_CRYPTO|_FS)?\("([A-Za-z0-9_-]+)"\)')
    out = defaultdict(list)
    for dp, dns, fns in walk(src):
        rel = os.path.relpath(dp, src)
        top = rel.split(os.sep)
        if top[0] in ('tools', 'Documentation', 'samples', 'scripts') or \
                (top[0] == 'arch' and len(top) > 1 and top[1] != 'x86'):
            dns[:] = []
            continue
        for fn in fns:
            if not fn.endswith('.c'):
                continue
            with open(os.path.join(dp, fn), errors='replace') as f:
                names = alias_re.findall(f.read())
            if not names:
                continue
            obj = os.path.normpath(os.path.join(rel, fn[:-2]))
            mod = obj if obj + '.ko' in kmap else COMPOSITE.get(obj)
            if not mod or mod + '.ko' not in kmap:
                continue
            for n in names:
                out[norm(n)].append(mod + '.ko')
    return out


def closest(rel, cands):
    """Of several modules with the same file name the one that shares the most
    leading directories with rel: drivers/media/cec/cec.ko is now
    drivers/media/cec/core/cec.ko, not drivers/ras/cec.ko."""
    dirs = rel.split('/')[:-1]

    def rank(cand):
        shared = os.path.commonprefix([dirs, cand.split('/')[:-1]])
        return -len(shared), cand
    return min(cands, key=rank)


def module_symbols(path, kmap, byname):
    """Module path of a reference kernel -> (path relative to kernel/, the
    options that build it in the new series, its new path if it moved or was
    renamed). The options are empty if the module no longer exists."""
    rel = path[len('kernel/'):] if path.startswith('kernel/') else path
    syms, moved = kmap.get(rel), None
    if not syms:
        base = norm(os.path.basename(rel)[:-3])
        # same file name elsewhere: only within the same top directory
        # (drivers/, sound/, ...), else e.g. onenand/generic.ko would be kasan/generic.ko
        top = rel.split('/')[0]
        cands = [c for c in byname.get(base + '.ko', []) if c.split('/')[0] == top] \
            or byname.get(RENAMED.get(base, '') + '.ko', [])
        if cands:
            moved = closest(rel, cands)
        elif base in ALIASES:
            moved = closest(rel, ALIASES[base])
        if moved:
            syms = kmap[moved]
    return rel, syms or set(), moved


def load_tree(src):
    """Module map of the new series: (module path -> options, module file name
    -> paths). Also loads RENAMED and ALIASES."""
    kmap = kbuild_map(src)
    byname = defaultdict(list)
    for p in kmap:
        byname[norm(os.path.basename(p))].append(p)
    RENAMED.update(load_renamed())
    ALIASES.update(module_aliases(src, kmap))
    return kmap, byname


def norm(name):
    return name.replace('-', '_')


def fmt(v):
    return '–' if v is None else v


def analyse(args, distro, arch, krel, kmap, byname, ksyms, removed, series):
    refdir = os.path.join(REF, distro, arch)
    cfg = parse_config(os.path.join(refdir, f'config-{krel}'))
    with open(os.path.join(refdir, f'modules-{krel}.txt')) as f:
        modules = [l.strip() for l in f if l.strip()]
    karch = 'i386' if arch == 'i386' else 'x86_64'
    variants = [v for v in distro_variants(distro) if variant_arch(v) == karch]
    variant = variants[0] if variants else None
    var = variant_config(args, variant, karch) if variant else {}
    with tempfile.TemporaryDirectory(dir=args.tmp) as tmp:
        res = resolve(args.src, karch, os.path.join(refdir, f'config-{krel}'), tmp)

    def note_for(*keys):
        for rx, note in removed:
            if any(rx.search(k) or rx.search('/' + k) for k in keys):
                return note
        return None

    # --- modules
    gone, off, renamed, builtin, ok = [], [], [], 0, 0
    for p in modules:
        rel, syms, moved = module_symbols(p, kmap, byname)
        if not syms:
            why = None
            for rx, n in OUT_OF_TREE:
                if re.search(rx, p):
                    why = n
                    break
            if not why and LASTSEEN.get(norm(os.path.basename(p)[:-3]), ((0,),))[0] > tuple(SERIES):
                why = (f'still in a kernel newer than {series}: a driver added after {series}, '
                       f'a module split or renamed later, or a backport by the distribution')
            gone.append((p, note_for(p, os.path.basename(p)) or why))
            continue
        if moved and norm(os.path.basename(moved)) != norm(os.path.basename(rel)):
            renamed.append((p, moved))
        vals = [var.get(s, 'n') for s in syms]
        if 'm' in vals:
            ok += 1
        elif 'y' in vals:
            builtin += 1
        else:
            off.append((p, sorted(syms), moved))

    # --- options
    setopts = {k: v for k, v in cfg.items() if v not in ('n', '')}
    boolopts = {k for k, v in setopts.items() if v in ('y', 'm')}
    unknown = sorted(k for k in boolopts if k not in ksyms)
    unavailable = sorted(k for k in boolopts if k in ksyms and res.get(k, 'n') not in ('y', 'm'))
    var_off = sorted(k for k in boolopts if res.get(k) in ('y', 'm') and var.get(k, 'n') not in ('y', 'm'))

    L = []
    L.append(f'### {krel} ({arch})\n')
    L.append(f'Variant compared: `{variant}` (`configs/{variant}.config`)\n' if variant else
             'No build variant for this architecture.\n')
    L.append(f'- modules: {len(modules)}; in {series} and a module in the variant: {ok}; '
             f'built in: {builtin}; in {series} but off in the variant: {len(off)}; '
             f'**not in {series}: {len(gone)}**')
    L.append(f'- options set (y/m): {len(boolopts)}; unknown in {series}: {len(unknown)}; '
             f'in {series} but not available on {karch}: {len(unavailable)}; '
             f'available but off in the variant: {len(var_off)}\n')
    if gone:
        L.append(f'#### Modules not in {series}\n')
        L.append('Newest reference kernel that still has it: the module left Linux (or the\n'
                 'distribution\'s own patches) after that version.\n')
        L.append('| module | last in | note |\n|---|---|---|')
        for p, why in gone:
            last = LASTSEEN.get(norm(os.path.basename(p)[:-3]), (None, ''))[1]
            L.append(f'| `{p}` | {last} | {why or "not in the new series: removed, merged into another module, or not built for x86"} |')
        L.append('')
    if renamed:
        L.append(f'#### Modules renamed or merged in {series}\n')
        L.append(f'Counted as present above. Loading by the old name works where {series} '
                 'keeps it as a module alias.\n')
        L.append(f'| module | in {series} | old name is an alias |\n|---|---|---|')
        for p, moved in renamed:
            old = norm(os.path.basename(p)[:-3])
            L.append(f'| `{p}` | `{moved}` | {"yes" if moved in ALIASES.get(old, ()) else "no"} |')
        L.append('')
    if off:
        L.append(f'#### Modules in {series}, off in `{variant}`\n')
        L.append('| module | option(s) |\n|---|---|')
        for p, syms, moved in off:
            m = f' (now `{moved}`)' if moved and moved != p.removeprefix('kernel/') else ''
            L.append(f'| `{p}`{m} | {", ".join("`" + s + "`" for s in syms)} |')
        L.append('')
    nonmod_off = [k for k in var_off if setopts[k] == 'y']
    if nonmod_off:
        L.append(f'#### Built-in options (y) of this kernel that are off in `{variant}`\n')
        L.append(', '.join(f'`{k}`' for k in nonmod_off) + '\n')
    if unknown:
        L.append(f'<details><summary>Options (y/m) that do not exist in {series} ({len(unknown)})</summary>\n')
        for k in unknown:
            n = note_for('CONFIG_' + k)
            L.append(f'- `{k}={setopts[k]}`' + (f': {n}' if n else ''))
        L.append('\n</details>\n')
    if unavailable:
        L.append(f'<details><summary>Options in {series} whose dependencies are not met on {karch} ({len(unavailable)})</summary>\n')
        L.append(', '.join(f'`{k}`' for k in unavailable))
        L.append('\n</details>\n')
    L.append('<details><summary>Compatibility options</summary>\n')
    L.append(f'| option | {krel} | `{variant}` |\n|---|---|---|')
    for k in COMPAT:
        a, b = cfg.get(k), var.get(k)
        if a is None and b is None:
            continue
        flag = ' ⚠' if (a not in (None, 'n')) and (b in (None, 'n')) else ''
        L.append(f'| `{k}` | {fmt(a)} | {fmt(b)}{flag} |')
    L.append('\n</details>\n')
    summary = dict(krel=krel, arch=arch, modules=len(modules), gone=len(gone), off=len(off),
                   unknown=len(unknown), var_off=len(var_off), variant=variant)
    return '\n'.join(L), summary


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', required=True, help='unpacked kernel tree of the new series')
    ap.add_argument('--tmp', default=None, help='directory for temporary build dirs')
    ap.add_argument('--json', help='write a summary of all kernels to this file')
    ap.add_argument('distros', nargs='*')
    args = ap.parse_args()
    with open(os.path.join(args.src, 'Makefile')) as f:
        mk = f.read()
    series = '.'.join(re.search(rf'^{k} = (\d+)', mk, re.M)[1] for k in ('VERSION', 'PATCHLEVEL'))
    SERIES[:] = [int(x) for x in series.split('.')] + [999]
    kmap, byname = load_tree(args.src)
    ksyms = kconfig_symbols(args.src)
    removed = load_removed()
    known = reference_distros()
    unknown = [d for d in args.distros if d not in known]
    if unknown:
        ap.error(f'no reference kernels for {", ".join(unknown)} (see reference/sources.tsv)')
    distros = args.distros or known
    scan_lastseen(known)
    summaries = []
    for distro in distros:
        parts = []
        for arch in sorted(os.listdir(os.path.join(REF, distro))):
            d = os.path.join(REF, distro, arch)
            if not os.path.isdir(d):
                continue
            krels = sorted((f[len('config-'):] for f in os.listdir(d) if f.startswith('config-')),
                           key=lambda s: [int(x) if x.isdigit() else x for x in re.split(r'(\d+)', s)])
            for krel in krels:
                print(f'{distro} {arch} {krel}', file=sys.stderr)
                text, s = analyse(args, distro, arch, krel, kmap, byname, ksyms, removed, series)
                parts.append(text)
                summaries.append(dict(distro=distro, **s))
        head = (f'# {distro}: the distribution\'s own kernels compared with {series}\n\n'
                f'Generated by `reference/compare.py` from the configs and module lists in this\n'
                f'directory (see `reference/README.md`). Do not edit by hand.\n')
        with open(os.path.join(REF, distro, 'NOTES.md'), 'w') as f:
            f.write(head + '\n' + '\n'.join(parts))
    if args.json:
        with open(args.json, 'w') as f:
            json.dump(summaries, f, indent=1)


if __name__ == '__main__':
    main()
