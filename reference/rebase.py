#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
"""Build configs/<variant>.config from the distributions' own kernels.

For each variant:
  1. start from the config of the distribution kernel named by BASE_CONFIG in
     variants/<variant>.conf (the newest kernel of the family);
  2. apply exactly: the REQUIRED_OPTS of every distro of the variant
     (distros/*.conf), reference/fragments/common.config and, if there is one,
     reference/fragments/<variant>.config;
  3. raise to at least a module every module that any reference kernel of the
     variant's distros had (reference/<distro>/<arch>/modules-*.txt) and that
     still exists, and the guest drivers in reference/fragments/hypervisor.config;
  4. enable the menus and bus options those modules depend on (from the
     "depends on" lines of the Kconfig files) and resolve everything with the
     kernel's own `make olddefconfig`, until nothing changes.
New options of the new series keep their Kconfig defaults. What could not be
enabled is listed in reference/REBASE.md, together with every option that
differs from the base config.

Usage: reference/rebase.py --src <kernel tree> [--tmp dir] [variant...]
"""
import argparse, glob, os, re, subprocess, sys, tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compare  # noqa: E402

REF, ROOT = compare.REF, compare.ROOT
FRAG = os.path.join(REF, 'fragments')

# Never enabled to satisfy a dependency: they change what other options
# default to, change how every machine boots, or only make sense for test
# builds. The modules that need them stay off (listed in REBASE.md).
NEVER = {'COMPILE_TEST', 'EXPERT', 'DEBUG_KERNEL', 'BROKEN', 'KUNIT', 'STANDALONE',
         'WERROR', 'GCOV_KERNEL', 'KASAN', 'UBSAN', 'KCSAN', 'KMSAN', 'RUST', 'SAMPLES',
         '64BIT',                                  # the "64-bit kernel" switch of the i386 config
         'OF',                                     # device tree: only for embedded SPI/I2C parts on x86
         'INTEL_IOMMU', 'AMD_IOMMU',               # DMA remapping, on by default once built
         'X86_EXTENDED_PLATFORM', 'X86_INTEL_MID',  # extra platform code at boot
         'EISA'}                                   # probes the EISA bus at boot
LEVEL = {'n': 0, 'm': 1, 'y': 2}


# --- Kconfig dependencies ----------------------------------------------------

class Kconfig:
    """The Kconfig tree for one architecture: per symbol its type, whether it
    has a prompt (can be set in a config file), its dependencies (one
    expression per definition) and the choice it belongs to."""

    def __init__(self, src, srcarch='x86'):
        self.src, self.srcarch = src, srcarch
        self.type, self.prompt, self.deps, self.choice = {}, set(), {}, {}
        self.selectors = {}      # option -> options that select it
        self.nchoice = 0
        self._parse('Kconfig', [])

    def _lines(self, path):
        with open(os.path.join(self.src, path), errors='replace') as f:
            text = f.read().replace('\\\n', ' ')
        return text.split('\n')

    def _parse(self, path, stack):
        lines = self._lines(path)
        stack = list(stack)
        frames = []          # (kind, number of conditions it pushed)
        cur = None           # ('config', name, [deps]) or ('menu'|'choice'|'comment'|'if', ...)
        help_indent = None
        in_help = False

        def finish():
            nonlocal cur
            if cur and cur[0] == 'config':
                name, own = cur[1], cur[2]
                self.deps.setdefault(name, []).append(and_all(stack + own))
            cur = None

        for raw in lines:
            line = raw.expandtabs(8)
            if in_help:
                if not line.strip():
                    continue
                ind = len(line) - len(line.lstrip())
                if help_indent is None:
                    help_indent = ind
                if ind >= help_indent:
                    continue
                in_help = False
            s = line.strip()
            if not s or s.startswith('#'):
                continue
            word = s.split(None, 1)[0]
            rest = s[len(word):].strip()
            if word in ('config', 'menuconfig'):
                finish()
                name = rest.split()[0]
                cur = ('config', name, [])
                if frames and frames[-1][0] == 'choice':
                    self.choice[name] = frames[-1][2]
            elif word in ('bool', 'boolean', 'tristate', 'def_bool', 'def_tristate',
                          'string', 'int', 'hex'):
                if cur and cur[0] == 'config':
                    t = {'boolean': 'bool', 'def_bool': 'bool', 'def_tristate': 'tristate'}.get(word, word)
                    self.type.setdefault(cur[1], t)
                    if word in ('bool', 'boolean', 'tristate', 'string', 'int', 'hex') and rest.startswith('"'):
                        self.prompt.add(cur[1])
            elif word == 'select':
                if cur and cur[0] == 'config' and rest.split():
                    self.selectors.setdefault(rest.split()[0], []).append(cur[1])
            elif word == 'prompt':
                if cur and cur[0] == 'config':
                    self.prompt.add(cur[1])
            elif word == 'depends' and rest.startswith('on'):
                e = parse_expr(rest[2:])
                if cur and cur[0] == 'config':
                    cur[2].append(e)
                elif cur and cur[0] in ('menu', 'choice'):
                    stack.append(e)
                    frames[-1] = (frames[-1][0], frames[-1][1] + 1) + frames[-1][2:]
            elif word in ('help', '---help---'):
                in_help, help_indent = True, None
            elif word == 'menu':
                finish()
                frames.append(('menu', 0))
                cur = ('menu',)
            elif word == 'choice':
                finish()
                self.nchoice += 1
                frames.append(('choice', 0, self.nchoice))
                cur = ('choice',)
            elif word in ('endmenu', 'endchoice', 'endif'):
                finish()
                if frames:
                    n = frames.pop()[1]
                    del stack[len(stack) - n:]
            elif word == 'if':
                finish()
                stack.append(parse_expr(rest))
                frames.append(('if', 1))
            elif word in ('source', 'osource'):
                finish()
                p = rest.strip('"').replace('$(SRCARCH)', self.srcarch)
                for f in sorted(glob.glob(os.path.join(self.src, p))):
                    self._parse(os.path.relpath(f, self.src), stack)
            elif word in ('comment', 'mainmenu'):
                finish()
                cur = ('comment',)
        finish()


def tokenize(s):
    toks, i = [], 0
    while i < len(s):
        c = s[i]
        if c.isspace():
            i += 1
        elif s.startswith(('&&', '||', '!=', '<=', '>='), i):
            toks.append(s[i:i + 2])
            i += 2
        elif c in '!()=<>':
            toks.append(c)
            i += 1
        elif c == '$':      # $(macro,...): a toolchain test, assumed true
            depth, j = 0, i + 1
            while j < len(s):
                depth += {'(': 1, ')': -1}.get(s[j], 0)
                j += 1
                if depth == 0:
                    break
            toks.append('$')
            i = j
        elif c in '"\'':
            j = s.index(c, i + 1) if c in s[i + 1:] else len(s)
            toks.append(s[i:j + 1])
            i = j + 1
        else:
            m = re.match(r'[A-Za-z0-9_.-]+', s[i:])
            if not m:
                break
            toks.append(m[0])
            i += len(m[0])
    return toks


def parse_expr(s):
    toks = tokenize(s)
    pos = [0]

    def peek():
        return toks[pos[0]] if pos[0] < len(toks) else None

    def take():
        pos[0] += 1
        return toks[pos[0] - 1]

    def atom():
        t = take() if peek() is not None else 'y'
        if t == '!':
            return ('not', atom())
        if t == '(':
            e = orx()
            if peek() == ')':
                take()
            return e
        if t == '$':
            a = ('const', 2)
        elif t in ('y', 'm', 'n'):
            a = ('const', LEVEL[t])
        elif t[0] in '"\'':
            a = ('str', t.strip('"\''))
        else:
            a = ('sym', t)
        if peek() in ('=', '!=', '<', '>', '<=', '>='):
            op = take()
            b = take() if peek() is not None else 'n'
            b = ('const', LEVEL[b]) if b in LEVEL else ('str', b.strip('"\'')) if b[0] in '"\'' \
                else ('sym', b)
            return ('cmp', op, a, b)
        return a

    def andx():
        e = atom()
        while peek() == '&&':
            take()
            e = ('and', e, atom())
        return e

    def orx():
        e = andx()
        while peek() == '||':
            take()
            e = ('or', e, andx())
        return e
    return orx()


def and_all(exprs):
    e = ('const', 2)
    for x in exprs:
        e = x if e == ('const', 2) else ('and', e, x)
    return e


def show(e):
    k = e[0]
    if k == 'const':
        return 'nmy'[e[1]]
    if k == 'str':
        return f'"{e[1]}"'
    if k == 'sym':
        return e[1]
    if k == 'not':
        return '!' + show(e[1])
    if k == 'cmp':
        return f'{show(e[2])}{e[1]}{show(e[3])}'
    return f'({show(e[1])} {"&&" if k == "and" else "||"} {show(e[2])})'


class Resolver:
    def __init__(self, kc, values, exact, blocked=()):
        self.kc, self.v, self.exact, self.blocked = kc, values, exact, blocked

    def val(self, name):
        x = self.v.get(name, 'n')
        return LEVEL.get(x, 2 if x not in ('', 'n') else 0)

    def ev(self, e):
        k = e[0]
        if k == 'const':
            return e[1]
        if k == 'str':
            return 0
        if k == 'sym':
            return self.val(e[1])
        if k == 'not':
            return 2 - self.ev(e[1])
        if k == 'and':
            return min(self.ev(e[1]), self.ev(e[2]))
        if k == 'or':
            return max(self.ev(e[1]), self.ev(e[2]))
        op, a, b = e[1], e[2], e[3]
        va = self.v.get(a[1], 'n') if a[0] == 'sym' else ('nmy'[a[1]] if a[0] == 'const' else a[1])
        vb = self.v.get(b[1], 'n') if b[0] == 'sym' else ('nmy'[b[1]] if b[0] == 'const' else b[1])
        if op in ('=', '!='):
            return 2 if (va == vb) == (op == '=') else 0
        try:
            x, y = int(va, 0), int(vb, 0)
        except ValueError:
            return 0
        return 2 if {'<': x < y, '>': x > y, '<=': x <= y, '>=': x >= y}[op] else 0

    def settable(self, name):
        # never a member of a choice: that would change the choice (e.g. the CPU type)
        return name in self.kc.prompt and name not in NEVER and name not in self.blocked and \
            name not in self.kc.choice and \
            self.exact.get(name, 'y') != 'n' and self.kc.type.get(name) in ('bool', 'tristate')

    def dep_level(self, name, lvl):
        # A bool option is visible as soon as its dependencies are at least m.
        return 1 if self.kc.type.get(name) == 'bool' else lvl

    def need_sym(self, name, lvl, seen):
        """Options to raise so that name >= lvl, with everything they depend
        on, or None."""
        if self.val(name) >= lvl:
            return {}
        if name in seen or len(seen) > 8:
            return None
        if not self.settable(name):
            return self.via_selector(name, lvl, seen)
        lvl = 2 if self.kc.type[name] == 'bool' else lvl
        for e in self.kc.deps.get(name, []):
            r = self.needs(e, self.dep_level(name, lvl), seen | {name})
            if r is not None:
                return {name: lvl, **r}
        return None

    def via_selector(self, name, lvl, seen):
        """An option without a prompt: enable one that selects it, preferring
        those whose name contains it (e.g. MFD_WM831X_I2C for MFD_WM831X)."""
        if name in NEVER or name in self.blocked or name in self.kc.prompt:
            return None
        cands = sorted(self.kc.selectors.get(name, []), key=lambda t: (name not in t, len(t), t))
        for t in cands[:6]:
            r = self.need_sym(t, 1, seen | {name})
            if r:
                return r
        return None

    def needs(self, e, lvl, seen=frozenset()):
        """Options to raise so that e >= lvl: {name: level}, or None if that
        takes turning something off, an option without a prompt or one that
        is kept off."""
        if self.ev(e) >= lvl:
            return {}
        k = e[0]
        if k == 'sym':
            return self.need_sym(e[1], lvl, seen)
        if k == 'and':
            a, b = self.needs(e[1], lvl, seen), self.needs(e[2], lvl, seen)
            return None if a is None or b is None else {**a, **b}
        if k == 'or':
            a = self.needs(e[1], lvl, seen)
            return a if a is not None else self.needs(e[2], lvl, seen)
        if k == 'cmp' and e[2][0] == 'sym' and e[3][0] == 'const':
            if e[1] == '=' and e[3][1] == 2:
                return self.need_sym(e[2][1], 2, seen)
            if e[1] == '!=' and e[3][1] == 0:
                return self.need_sym(e[2][1], 1, seen)
        return None

    def enable(self, name, lvl):
        """Options needed to give name at least lvl, or a reason string."""
        if not self.settable(name) and self.val(name) < lvl:
            r = self.via_selector(name, lvl, frozenset())
            if r:
                return r
            if name in self.blocked:
                return f'{name} {self.blocked[name]}'
            if name in NEVER or self.exact.get(name) == 'n':
                return f'{name} is kept off'
            if name in self.kc.choice:
                return f'{name} is one of a choice; the distribution\'s choice is kept'
            return f'{name} has no prompt (only selected by other options)' \
                if name in self.kc.type else f'{name} does not exist on this architecture'
        exprs = self.kc.deps.get(name, [])
        for e in exprs:
            r = self.needs(e, self.dep_level(name, lvl))
            if r is not None:
                return r
        return 'depends on ' + ' or '.join(show(e) for e in exprs)

    def negated(self, e, out):
        """Options that e needs to be off (under ! or compared with n)."""
        k = e[0]
        if k == 'not':
            out |= {x[1] for x in walk(e[1]) if x[0] == 'sym'}
        elif k in ('and', 'or'):
            self.negated(e[1], out)
            self.negated(e[2], out)
        elif k == 'cmp' and e[2][0] == 'sym' and e[3] == ('const', 0) and e[1] == '=':
            out.add(e[2][1])
        return out


def walk(e):
    yield e
    if e[0] in ('not',):
        yield from walk(e[1])
    elif e[0] in ('and', 'or'):
        yield from walk(e[1])
        yield from walk(e[2])


# --- configs -----------------------------------------------------------------

def read_conf(path, key):
    with open(path) as f:
        m = re.search(rf'^{key}=("?)([^"#\n]*)\1', f.read(), re.M)
    return m[2].strip() if m else ''


def read_required(path):
    with open(path) as f:
        m = re.search(r'^REQUIRED_OPTS=\((.*?)^\)', f.read(), re.M | re.S)
    out = {}
    for line in (m[1] if m else '').splitlines():
        r = re.match(r'\s*CONFIG_(\w+)=(\S+)', line)
        if r:
            out[r[1]] = r[2]
    return out


def read_fragment(path):
    out = {}
    if os.path.exists(path):
        for k, v in compare.parse_config(path).items():
            out[k] = v
    return out


def write_config(path, values):
    with open(path, 'w') as f:
        for k, v in values.items():
            f.write(f'# CONFIG_{k} is not set\n' if v == 'n' else f'CONFIG_{k}={v}\n')


def olddefconfig(src, karch, values, out):
    os.makedirs(out, exist_ok=True)
    write_config(os.path.join(out, '.config'), values)
    subprocess.run(['make', '-s', '-C', src, f'O={out}', f'ARCH={karch}', 'olddefconfig'],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return compare.parse_config(os.path.join(out, '.config'))


def rebase(args, variant, kc, kmap, byname):
    vconf = os.path.join(ROOT, 'variants', variant + '.conf')
    karch = read_conf(vconf, 'KARCH') or 'x86_64'
    base_rel = read_conf(vconf, 'BASE_CONFIG')
    if not base_rel:
        sys.exit(f'variants/{variant}.conf has no BASE_CONFIG')
    with open(vconf) as f:
        m = re.search(r'^IGNORE_OPTS=\((.*)\)', f.read(), re.M)
    ignore = set(re.findall(r'CONFIG_(\w+)', m[1])) if m else set()
    refarch = 'i386' if karch == 'i386' else 'x86_64'
    distros = sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(ROOT, 'distros', '*.conf'))
                     if variant in read_conf(p, 'VARIANT').split())

    # exact settings
    exact, conflicts = {}, []
    for d in distros:
        for k, v in read_required(os.path.join(ROOT, 'distros', d + '.conf')).items():
            if k in ignore:
                continue
            if exact.get(k, v) != v:
                conflicts.append(f'{k}: {exact[k]} ({d}: {v})')
            exact[k] = v
    exact.update(read_fragment(os.path.join(FRAG, 'common.config')))
    exact.update(read_fragment(os.path.join(FRAG, variant + '.config')))

    base = compare.parse_config(os.path.join(ROOT, base_rel))

    def compose(raise_to):
        values = dict(base)
        for k, lvl in raise_to.items():
            if LEVEL.get(values.get(k, 'n'), 0) < lvl:
                values[k] = 'nmy'[lvl]
        for k, v in exact.items():
            values[k] = v
            if v == 'y' and k in kc.choice:       # the other members of the choice off
                for o, c in kc.choice.items():
                    if c == kc.choice[k] and o != k:
                        values[o] = 'n'
        return values

    with tempfile.TemporaryDirectory(dir=args.tmp) as tmp:
        base_resolved = olddefconfig(args.src, karch, base, os.path.join(tmp, 'base'))
        base_exact = olddefconfig(args.src, karch, compose({}), os.path.join(tmp, 'exact'))
        on = Resolver(kc, base_exact, exact).val

        # minimum settings: hypervisor fragment and the modules of every reference kernel
        want, why = {}, {}
        for k, v in read_fragment(os.path.join(FRAG, 'hypervisor.config')).items():
            if k in kc.type:
                want[k] = LEVEL[v]
                why[k] = 'hypervisor'
        kernels = []
        for d in distros:
            for mf in sorted(glob.glob(os.path.join(REF, d, refarch, 'modules-*.txt'))):
                kernels.append(f'{d} {os.path.basename(mf)[8:-4]}')
                with open(mf) as f:
                    for line in f:
                        rel, syms, _ = compare.module_symbols(line.strip(), kmap, byname)
                        syms = sorted(s for s in syms if s in kc.type)
                        # A module that several options build is there if one of them is on.
                        if not syms or any(want.get(s, 0) or on(s) for s in syms):
                            continue
                        s = next((s for s in syms if s in kc.prompt), syms[0])
                        want[s] = 2 if kc.type.get(s) == 'bool' else 1
                        why.setdefault(s, rel)

        deps, failed, blocked = {}, {}, {}
        for rnd in range(20):
            cur = olddefconfig(args.src, karch, compose({**want, **deps}), os.path.join(tmp, 'r'))
            res = Resolver(kc, cur, exact, blocked)
            # Nothing may turn off what the distribution (with the exact settings) has on.
            culprits = {}
            for k, v in base_exact.items():
                if v in ('y', 'm') and res.val(k) == 0:
                    for e in kc.deps.get(k, []):
                        for c in res.negated(e, set()):
                            if (c in want or c in deps) and res.val(c) and not on(c):
                                culprits.setdefault(c, k)
            if culprits:
                for c, k in culprits.items():
                    blocked[c] = f'would turn off {k}'
                    want.pop(c, None)
                    deps.pop(c, None)
                print(f'{variant}: round {rnd + 1}: {len(culprits)} options dropped', file=sys.stderr)
                continue
            added, failed = 0, {}
            for k, lvl in sorted({**want, **deps}.items()):
                if res.val(k) >= lvl:
                    continue
                r = res.enable(k, lvl)
                if isinstance(r, str):
                    failed[k] = r
                    continue
                new = {d2: l2 for d2, l2 in r.items() if max(deps.get(d2, 0), want.get(d2, 0)) < l2}
                for d2, l2 in new.items():
                    deps[d2] = l2
                    why.setdefault(d2, f'needed by {k}')
                added += len(new)
                if not new:
                    failed[k] = ('needs ' + ', '.join(sorted(r)) if r else
                                 'turned off again by olddefconfig (a choice or a conflict)')
            print(f'{variant}: round {rnd + 1}: {added} dependencies added, {len(failed)} open',
                  file=sys.stderr)
            if not added:
                break
        for k, reason in blocked.items():
            if k in why:
                failed[k] = reason
        # options needed only by modules that could not be enabled
        for k in [k for k in deps if res.val(k) == 0]:
            failed.setdefault(k, 'not needed: what needs it could not be enabled')

    wrong = {k: (v, cur.get(k, 'n')) for k, v in exact.items()
             if cur.get(k, 'n') != v and not (v == '""' and k not in cur)}
    header = ''
    out = os.path.join(ROOT, 'configs', variant + '.config')
    if os.path.exists(out):
        with open(out) as f:
            header = ''.join(l for l in f.readlines()[:3] if l.startswith(('# SPDX', '# Copyright')))
    with open(out, 'w') as f:
        f.write(header)
        for k, v in cur.items():
            f.write(f'# CONFIG_{k} is not set\n' if v == 'n' else f'CONFIG_{k}={v}\n')

    # report
    def changed(k):
        return base_resolved.get(k, 'n') != cur.get(k, 'n')
    mods = [k for k in want if why[k] != 'hypervisor' and changed(k)]
    hyp = [k for k in want if why[k] == 'hypervisor' and changed(k)]
    dep = [k for k in deps if changed(k)]
    ex = [k for k in exact if changed(k)]
    other = sorted(k for k in set(cur) | set(base_exact)       # not counting the exact settings' effects
                   if base_exact.get(k, 'n') != cur.get(k, 'n')
                   and k not in want and k not in deps and k not in exact)
    L = [f'## {variant}\n',
         f'Base: `{base_rel}` ({len(base_resolved)} options after `olddefconfig`).',
         f'Modules taken from {len(kernels)} reference kernels: {", ".join(kernels)}.\n',
         f'- modules of older kernels enabled: {len(mods)}',
         f'- hypervisor and cloud guest options enabled: {len(hyp)}',
         f'- options enabled because these depend on them: {len(dep)}',
         f'- options set exactly (REQUIRED_OPTS, fragments/common.config, fragments/{variant}.config): {len(ex)}',
         f'- other options that follow from these: {len(other)}',
         f'- modules that could not be enabled: {len(failed)}\n']
    if conflicts:
        L.append('**REQUIRED_OPTS that differ between distros:** ' + '; '.join(conflicts) + '\n')
    lost = sorted(k for k, v in base_exact.items() if v in ('y', 'm') and cur.get(k, 'n') == 'n')
    if lost:
        L.append('**Options of the base config that are off now:** ' + ', '.join(f'`{k}`' for k in lost) + '\n')
    if wrong:
        L.append('**Exact settings that did not stick:** ' +
                 ', '.join(f'`{k}` (want {a}, got {b})' for k, (a, b) in sorted(wrong.items())) + '\n')

    def table(title, keys, col):
        if not keys:
            return
        L.append(f'<details><summary>{title} ({len(keys)})</summary>\n')
        L.append(f'| option | base | now | {col} |\n|---|---|---|---|')
        for k in sorted(keys):
            L.append(f'| `{k}` | {base_resolved.get(k, "–")} | {cur.get(k, "–")} | {why.get(k, "")} |')
        L.append('\n</details>\n')
    table('Set exactly (compatibility)', ex, '')
    table('Hypervisor and cloud guests', hyp, '')
    table('Modules of older kernels', mods, 'module')
    table('Dependencies', dep, 'reason')
    if failed:
        L.append(f'<details><summary>Not enabled ({len(failed)})</summary>\n')
        L.append('| option | module | reason |\n|---|---|---|')
        for k in sorted(failed):
            L.append(f'| `{k}` | {why.get(k, "")} | {failed[k].replace("|", "∣")} |')
        L.append('\n</details>\n')
    table('Other options that changed as a consequence', other, '')
    return '\n'.join(L)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', required=True, help='unpacked kernel tree of the new series')
    ap.add_argument('--tmp', default=None, help='directory for temporary build dirs')
    ap.add_argument('variants', nargs='*')
    args = ap.parse_args()
    variants = args.variants or sorted(
        os.path.basename(p)[:-5] for p in glob.glob(os.path.join(ROOT, 'variants', '*.conf'))
        if read_conf(p, 'BASE_CONFIG'))
    kc = Kconfig(args.src)
    print(f'Kconfig: {len(kc.type)} options', file=sys.stderr)
    kmap, byname = compare.load_tree(args.src)
    parts = [rebase(args, v, kc, kmap, byname) for v in variants]
    with open(os.path.join(args.src, 'Makefile')) as f:
        mk = f.read()
    series = '.'.join(re.search(rf'^{k} = (\d+)', mk, re.M)[1] for k in ('VERSION', 'PATCHLEVEL'))
    report = os.path.join(REF, 'REBASE.md')
    old = {}
    if os.path.exists(report) and args.variants:   # keep the sections of the other variants
        with open(report) as f:
            for sec in re.split(r'(?m)^(?=## )', f.read())[1:]:
                old[sec.split()[1]] = sec.rstrip() + '\n'
    for v, p in zip(variants, parts):
        old[v] = p
    with open(report, 'w') as f:
        f.write(f'# How configs/ was built from the distributions\' kernels ({series})\n\n'
                'Generated by `reference/rebase.py` (see `reference/README.md`). Do not edit by hand.\n'
                '"base" is the distribution config after `make olddefconfig` in the new series,\n'
                '"now" the value in `configs/<variant>.config`.\n\n')
        f.write('\n'.join(old[v] for v in sorted(old)))


if __name__ == '__main__':
    main()
