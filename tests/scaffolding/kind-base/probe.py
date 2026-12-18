#!/usr/bin/env python3
"""Phase C probe, M2 (E-official-services-runbook.md, OS21): where does the kind rule take its 3-way base from? OM10's prototype (kindrule.py) unchanged, fed by four ways
of finding the base, over the situations that can break them. Real git merges (--no-commit, as M1 decided).
    tests/scaffolding/kind-base/probe.py <empty workdir> tests/scaffolding/om10/kindrule.py     (git only)
  tree     the app's own copy of kinds/ before the merge
  mbase    kinds/ at the merge base (no version recorded)
  marker   kinds/ at the version the marker names, read from Oliva's release line (first parent)
  marker+  the same, plus a fingerprint: the slot's owned files must not match another version better
  nearest  the marker's version, plus a finer fingerprint: over owned and shared files, no other version older than
           the target may be fewer changed lines away from the slot's files
  evidence the marker's version, plus: what that version brought over the previous one must be in the slot. None of it ->
           refused; some files without it -> named (chosen, OS21)
  receipt  a tracked copy of the kind's files inside the app
Verdicts: ok | REFUSED | SILENT (a change of Oliva's or the app's lost with no conflict on that file) | FALSE (refused
or conflicted although the true base was knowable; a file the app
edited and marked `owned` is always conflicted on purpose, C3: main.py under heavy edits or CRLF is that) | ANNOUNCED (lost,
but the sync named the file).
Exit 1 when the chosen way loses anything silently, or when no other way does (then the probe proves nothing) `review` = the one conflict expected everywhere (owned + app edit)."""
import os, shutil, subprocess, sys
W, RULE = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
assert os.path.isdir(W) and not os.listdir(W), "workdir must exist and be empty"
ENV = dict(os.environ, HOME=W, GIT_CONFIG_NOSYSTEM='1', **{f'GIT_{r}_{k}': v for r in ('AUTHOR', 'COMMITTER') for k, v in (('NAME', 't'), ('EMAIL', 't@t'))})
KD, SLOT, RC = 'scripts/oliva/kinds/backend/tk', 'backend', '.oliva-kind/backend'
def sh(d, *a, ok=True):
    r = subprocess.run(a, cwd=d, env=ENV, capture_output=True, text=True)
    if ok and r.returncode: raise RuntimeError(f'{a} in {d}: {r.stdout}{r.stderr}')
    return r
def g(d, *a, ok=True): return sh(d, 'git', *a, ok=ok)
def put(p, s): os.makedirs(os.path.dirname(p), exist_ok=True); open(p, 'w').write(s)
def get(p): return open(p).read() if os.path.exists(p) else None
def edit(p, a, b): s = open(p).read(); assert a + '\n' in s, (p, a); put(p, s.replace(a + '\n', b + '\n', 1))
L = lambda n: ''.join(f'{n} {i}\n' for i in range(1, 25 if n == 'big' else 13))
FILES = {'main.py': 'owned', 'fix.py': 'owned', 'mine.py': 'owned', 'cfg.txt': 'shared', 'once.txt': 'shared', 'big.txt': 'shared'}
# what each version changes
CH = {'v2': [('main.py', 3), ('fix.py', 6), ('cfg.txt', 10), ('once.txt', 8)] + [('big.txt', i) for i in range(1, 21)], 'v3': [('main.py', 9), ('cfg.txt', 6), ('mine.py', 11)]}
def upstream():
    u = f'{W}/up'; os.makedirs(u); g(u, 'init', '-q', '-b', 'main')
    for f in FILES: put(f'{u}/{KD}/{f}', L(f.split('.')[0]))
    put(f'{u}/{KD}/kind.txt', ''.join(f'{c} {f}\n' for f, c in FILES.items()))
    put(f'{u}/{KD}/old.py', L('ren')); put(f'{u}/{KD}/gone.py', L('gone')); put(f'{u}/{KD}/logo.bin', 'BIN\0v1')
    kt = get(f'{u}/{KD}/kind.txt'); put(f'{u}/{KD}/kind.txt', kt + 'owned old.py\nowned gone.py\nowned logo.bin\n')
    put(f'{u}/OLIVA_VERSION', '1.0.0\n'); g(u, 'add', '-A'); g(u, 'commit', '-qm', 'v1'); g(u, 'branch', 'release')
    for v, n in (('v2', '2.0.0'), ('v3', '3.0.0')):
        for f, i in CH[v]:                        # as on Oliva's main: the change lands while OLIVA_VERSION is still the old one
            edit(f'{u}/{KD}/{f}', f"{f.split('.')[0]} {i}", f"{f.split('.')[0]} {i} {v}"); g(u, 'commit', '-qam', f'{v} {f}')
        if v == 'v2':
            g(u, 'mv', f'{KD}/old.py', f'{KD}/new.py'); edit(f'{u}/{KD}/new.py', 'ren 4', 'ren 4 v2'); g(u, 'rm', '-q', f'{KD}/gone.py'); put(f'{u}/{KD}/logo.bin', 'BIN\0v2')
            put(f'{u}/{KD}/kind.txt', kt + 'owned new.py\nrenamed old.py new.py\nowned logo.bin\n'); g(u, 'add', '-A'); g(u, 'commit', '-qm', 'v2 files')
        put(f'{u}/OLIVA_VERSION', n + '\n'); g(u, 'commit', '-qam', f'release {n}')
        g(u, 'switch', '-q', 'release'); g(u, 'merge', '-q', '--no-ff', '-m', f'cut {n}', 'main'); g(u, 'branch', f'r{v}'); g(u, 'switch', '-q', 'main')
    g(u, 'branch', 'rv1', 'release~2')
    return u
def marker(a, v=None, drop=False):
    p = f'{a}/.oliva-app'
    if v is None and not drop: return next((l.split('=')[1] for l in (get(p) or '').split() if l.startswith('backend_version=')), None)
    put(p, 'backend=tk\n' + ('' if drop else f'backend_version={v}\n'))
def receipt_from(a, ref): 
    shutil.rmtree(f'{a}/{RC}', ignore_errors=True); export(a, ref, KD, f'{a}/{RC}')
def export(a, ref, path, dst):
    names = g(a, 'ls-tree', '-r', '--name-only', ref, '--', path).stdout.split()
    if not names: return False
    for n in names: put(f'{dst}/{os.path.relpath(n, path)}', g(a, 'show', f'{ref}:{n}').stdout)
    return True
def born(name):
    a = f'{W}/{name}'; g(W, 'clone', '-q', '-b', 'release', f'{W}/up', a); g(a, 'reset', '-q', '--hard', 'origin/rv1')
    export(a, 'HEAD', KD, f'{a}/{SLOT}'); os.remove(f'{a}/{SLOT}/kind.txt'); marker(a, '1.0.0'); receipt_from(a, 'HEAD')
    g(a, 'add', '-A'); g(a, 'commit', '-qm', 'born')
    edit(f'{a}/{SLOT}/cfg.txt', 'cfg 2', 'cfg 2 APP'); edit(f'{a}/{SLOT}/mine.py', 'mine 1', 'mine 1 APP'); g(a, 'commit', '-qam', 'app work'); return a
def line_of(a, ref):                             # version -> commit on Oliva's release line
    out = {}
    for c in g(a, 'rev-list', '--first-parent', ref).stdout.split():
        out[g(a, 'show', f'{c}:OLIVA_VERSION').stdout.strip()] = c
    return out
def fingerprint(a, vers, claimed):
    score = {}
    for v, c in vers.items():
        score[v] = sum(g(a, 'show', f'{c}:{KD}/{f}', ok=False).stdout == get(f'{a}/{SLOT}/{f}') for f, k in FILES.items() if k == 'owned')
    best = max(score.values())
    return None if score[claimed] == best else f'the files are {[v for v in score if score[v] == best]}, the marker says {claimed}'
def nearest(a, vers, claimed, target):
    import difflib
    dist = {}
    for v, c in vers.items():
        if v == target: continue                 # the base is never the version being merged (a backport looks like it)
        dist[v] = 0
        for f in tree(a, c):
            if '.bin' in f: continue
            x, y = g(a, 'show', f'{c}:{KD}/{f}', ok=False).stdout.split('\n'), (get(f'{a}/{SLOT}/{f}') or '').split('\n')
            dist[v] += sum(l[0] in '+-' for l in difflib.ndiff(x, y))
    best = min(dist.values())
    return None if dist.get(claimed) == best else f'the files are nearest to {[v for v in dist if dist[v] == best]}, the marker says {claimed} {dist}'
NOTES = []
def tree(a, c):
    return {os.path.relpath(n, KD): g(a, 'show', f'{c}:{n}').stdout for n in g(a, 'ls-tree', '-r', '--name-only', c, '--', KD).stdout.split() if not n.endswith('kind.txt')}
def evidence(a, vers, claimed):
    '''What the marker's version brought over the previous different one: is it in the slot? None of it -> refuse. Some files
    without it -> named (the app's choice, or a false record: the content cannot tell which).'''
    order = list(vers); C = tree(a, vers[claimed])        # newest first
    X = next((t for t in (tree(a, vers[v]) for v in order[order.index(claimed) + 1:]) if t != C), None)
    if X is None: return None
    has, lacks = [], []
    for f in sorted(set(C) | set(X)):
        c, x, o = C.get(f), X.get(f), get(f'{a}/{SLOT}/{f}')
        if c == x: continue
        if c is None: (has if o is None else lacks).append(f); continue
        if o is None: lacks.append(f); continue
        if '\0' in c: (has if o == c else lacks if o == x else has).append(f); continue
        cl, xl, ol = set(c.split('\n')), set((x or '').split('\n')), set(o.split('\n'))
        (has if (cl - xl) & ol or (not cl - xl and not (xl - cl) & ol) else lacks).append(f)
    if lacks and not has: return f'nothing {claimed} brought is in the slot ({len(lacks)} files)'
    NOTES.extend(lacks); return None
def base_for(a, how, ref, tmp):
    pre = 'HEAD'
    if how == 'tree': return None if export(a, pre, KD, tmp) else 'no kinds/ in the tree'
    if how == 'mbase':
        mb = g(a, 'merge-base', pre, ref, ok=False).stdout.strip()
        return 'no merge base' if not mb else None if export(a, mb, KD, tmp) else 'no kind there'
    if how == 'receipt': return None if export(a, pre, RC, tmp) and os.path.exists(f'{tmp}/kind.txt') else 'no receipt'
    v = marker(a); vers = line_of(a, ref)
    if not v: return 'the marker has no kind version'
    if v not in vers: return f'{v} is not on the release line (a typo, or a shallow clone)'
    if how == 'marker+':
        e = fingerprint(a, vers, v)
        if e: return e
    if how == 'evidence':
        e = evidence(a, vers, v)
        if e: return e
    if how == 'nearest':
        e = nearest(a, vers, v, g(a, 'show', f'{ref}:OLIVA_VERSION').stdout.strip())
        if e: return e
    return None if export(a, vers[v], KD, tmp) else 'no kind there'
def sync(a, how, ref, commit=True):
    """-> (error or None, the rule's output). Merged, not committed, when there are conflicts."""
    tmp = f'{W}/tmp'; shutil.rmtree(tmp, ignore_errors=True)
    err = base_for(a, how, ref, f'{tmp}/old')
    if err: return err, ''
    export(a, ref, KD, f'{tmp}/new')
    m = g(a, 'merge', '--no-ff', '--no-commit', ref, ok=False)
    r = sh(a, 'python3', RULE, f'{tmp}/old', f'{tmp}/new', SLOT)
    marker(a, g(a, 'show', f'{ref}:OLIVA_VERSION').stdout.strip()); receipt_from(a, ref); g(a, 'add', '.oliva-app', RC)
    if commit and not g(a, 'diff', '--name-only', '--diff-filter=U').stdout: g(a, 'commit', '-qm', f'sync {ref}')
    return None, r.stdout
def handmerge(a, ref): g(a, 'merge', '-q', '--no-ff', '-m', 'by hand', ref)
def judge(a, out, extra=(), skip=()):
    u = {os.path.basename(x) for x in g(a, 'diff', '--name-only', '--diff-filter=U').stdout.split()}
    want = [(f, f"{f.split('.')[0]} {i} {v}") for v in CH for f, i in CH[v]] + [('cfg.txt', 'cfg 2 APP'), ('mine.py', 'mine 1 APP'), *extra]
    want = [w for w in want if not (w[0] in skip and w[1].endswith(' v2'))]
    lost = [w for f, w in want if f not in u and w + '\n' not in (get(f'{a}/{SLOT}/{f}') or '')]
    if 'new.py' not in u and 'ren 4 v2\n' not in (get(f'{a}/{SLOT}/new.py') or ''): lost.append('new.py'); want.append(('new.py', 'new.py'))
    for f in ('old.py', 'gone.py'):
        if f not in u and get(f'{a}/{SLOT}/{f}') is not None: lost.append(f + ' still there'); want.append((f, f + ' still there'))
    if 'logo.bin' not in u and get(f'{a}/{SLOT}/logo.bin') != 'BIN\0v2': lost.append('logo.bin'); want.append(('logo.bin', 'logo.bin'))
    if skip and any('v2' in (get(f'{a}/{SLOT}/{f}') or '') for f in skip): lost.append('THE REJECTION, overwritten')
    extra_u = u - {'mine.py'}
    s = (('ANNOUNCED' if NOTES and {f for f, w in want if w in lost} <= set(NOTES) else 'SILENT') + f' lost: {len(lost)}: ' + ', '.join(lost)[:90]) if lost else ('ok' if not extra_u else 'FALSE conflicts: ' + ' '.join(sorted(extra_u)))
    if NOTES: s += f'  [says: without what the version brought: {" ".join(NOTES)}]'
    return s + ('' if 'mine.py' in u else '  !! mine.py not seeded')
upstream()
def s_control(a, h): return sync(a, h, 'origin/rv2')[0]
def s_abort(a, h):
    sync(a, h, 'origin/rv2', commit=False); g(a, 'merge', '--abort', ok=False); g(a, 'reset', '-q', '--hard')
def s_hand(a, h): handmerge(a, 'origin/rv2')
def s_handbump(a, h): handmerge(a, 'origin/rv2'); marker(a, '2.0.0'); receipt_from(a, 'origin/rv2'); g(a, 'add', '-A'); g(a, 'commit', '-qm', 'the agent "fixes" the version')
def s_editkinds(a, h):
    s_control(a, h)
    for p in (f'{KD}/once.txt', f'{SLOT}/once.txt', f'{RC}/once.txt'): edit(f'{a}/{p}', 'once 2', 'once 2 APP')
    put(f'{a}/{SLOT}/cfg.txt', get(f'{a}/{SLOT}/cfg.txt').replace('cfg 4\n', 'cfg 4 APP\n'))
    for p in (KD, RC): put(f'{a}/{p}/cfg.txt', get(f'{a}/{SLOT}/cfg.txt'))
    g(a, 'commit', '-qam', 'the app edits the reference too')
def s_gone(a, h): s_control(a, h); marker(a, drop=True); shutil.rmtree(f'{a}/{RC}'); g(a, 'add', '-A'); g(a, 'commit', '-qm', 'record deleted')
def s_newer(a, h): marker(a, '2.0.0'); receipt_from(a, 'origin/rv2'); g(a, 'add', '-A'); g(a, 'commit', '-qm', 'record says v2, files v1')
def s_older(a, h): s_control(a, h); marker(a, '1.0.0'); receipt_from(a, 'origin/rv1'); g(a, 'add', '-A'); g(a, 'commit', '-qm', 'record says v1, files v2')
def s_typo(a, h): s_control(a, h); marker(a, '2.0.9'); os.remove(f'{a}/{RC}/kind.txt'); g(a, 'add', '-A'); g(a, 'commit', '-qm', 'unknown version / broken receipt')
def s_squash(a, h):
    pre = g(a, 'rev-parse', 'HEAD').stdout.strip(); s_control(a, h); t = g(a, 'rev-parse', 'HEAD^{tree}').stdout.strip()
    g(a, 'reset', '-q', '--hard', g(a, 'commit-tree', t, '-p', pre, '-m', 'squashed sync').stdout.strip())
def s_allowned(a, h):
    for f in ('main.py', 'fix.py'): put(f'{a}/{SLOT}/{f}', get(f'{a}/{SLOT}/{f}') + 'APP tail\n')
    g(a, 'commit', '-qam', 'every owned file edited'); s_newer(a, h)
def s_handbump_allowned(a, h): s_allowned_edit(a); s_handbump(a, h)
def s_allowned_edit(a):
    for f in ('main.py', 'fix.py'): put(f'{a}/{SLOT}/{f}', get(f'{a}/{SLOT}/{f}') + 'APP tail\n')
    g(a, 'commit', '-qam', 'every owned file edited')
def s_backport(a, h):
    s_control(a, h)
    for f, i in CH['v3'][:2]: edit(f'{a}/{SLOT}/{f}', f"{f.split('.')[0]} {i}", f"{f.split('.')[0]} {i} v3")
    g(a, 'commit', '-qam', 'the app brought v3 changes by hand')
def s_heavy(a, h):
    s_control(a, h)
    for f in ('main.py', 'fix.py', 'cfg.txt', 'once.txt'): put(f'{a}/{SLOT}/{f}', get(f'{a}/{SLOT}/{f}') + ''.join(f'APP extra {i}\n' for i in range(200)))
    g(a, 'commit', '-qam', 'heavy edits, record right')
def s_reject(a, h): s_control(a, h); put(f'{a}/{SLOT}/big.txt', L('big')); g(a, 'commit', '-qam', 'the app keeps its big.txt')
def s_partial(a, h): s_newer(a, h); edit(f'{a}/{SLOT}/fix.py', 'fix 6', 'fix 6 v2'); g(a, 'commit', '-qam', 'one v2 change by hand')
def s_crlf(a, h):
    s_control(a, h)
    for f in ('cfg.txt', 'main.py', 'fix.py'):
        b = open(f'{a}/{SLOT}/{f}', 'rb').read().replace(b'\n', b'\r\n'); open(f'{a}/{SLOT}/{f}', 'wb').write(b)
    g(a, 'commit', '-qam', 'crlf')
SKIP = {s_reject: ('big.txt',)}
SC = [('control: v1 → v2 → v3', s_control), ('aborted, then redone', s_abort), ('v2 merged by hand, rule never ran', s_hand), ('… and the record bumped to v2 by hand', s_handbump),
      ('the app edited kinds/ (or the receipt)', s_editkinds), ('the record deleted', s_gone), ('the record newer than the files', s_newer), ('the record older than the files', s_older),
      ('unknown version / broken receipt', s_typo), ('the v2 sync squashed', s_squash), ('record newer, every owned file edited', s_allowned), ('by hand + bumped, every owned edited', s_handbump_allowned), ('v3 changes backported by hand, record right', s_backport), ('heavy app edits, record right', s_heavy), ('a big v2 change rejected on purpose, record right', s_reject), ('record newer, one v2 change by hand', s_partial), ('CRLF copies, record right', s_crlf)]
SEEN = []
for title, prep in SC:
    print(f'── {title}')
    for how in ('tree', 'mbase', 'marker', 'marker+', 'nearest', 'evidence', 'receipt'):
        NOTES.clear(); a = born(f'a{SC.index((title, prep))}-{how.replace("+", "p")}')
        try:
            e0 = prep(a, how); assert not e0, e0
            assert not g(a, 'status', '--porcelain').stdout, 'prep left a dirty tree'
            NOTES.clear(); err, out = sync(a, how, 'origin/rv3')
            ex = [('once.txt', 'once 2 APP'), ('cfg.txt', 'cfg 4 APP')] if prep is s_editkinds else ()
            res = f'REFUSED: {err}' if err else judge(a, out, ex, SKIP.get(prep, ())); SEEN.append((how, res)); print(f'   {how:8} ' + res)
        except Exception as x: SEEN.append((how, 'SILENT: probe error')); print(f'   {how:8} PROBE ERROR {type(x).__name__}: {str(x)[:300]}')

print('── the version looked up from main instead of release, and in a shallow clone')
a = born('xmain'); s_control(a, 'evidence')
for how in ('marker', 'nearest', 'evidence'):
    tmp = f'{W}/t-{how}'; e = base_for(a, how, 'origin/main', tmp); print(f'   {how:8} main: ' + (e or ('base is v2 exactly' if {k: v for k, v in tree(a, 'origin/rv2').items()} == {f: get(f'{tmp}/{f}') for f in tree(a, 'origin/rv2')} else 'WRONG BASE')))
sh(W, 'git', 'clone', '-q', '--depth', '1', '-b', 'release', f'file://{W}/up', f'{W}/shallow'); a = f'{W}/shallow'; export(a, 'HEAD', KD, f'{a}/{SLOT}'); marker(a, '2.0.0')
print('   evidence shallow: ' + str(base_for(a, 'evidence', 'HEAD', f'{W}/t-sh')))
n = {h: sum(r.startswith('SILENT') for k, r in SEEN if k == h) for h in dict(SEEN)}
print(f'\nsilent losses in {len(SC)} situations: ' + '  '.join(f'{h}={c}' for h, c in n.items()))
sys.exit(1 if n['evidence'] or not n['receipt'] or not n['marker'] else 0)
