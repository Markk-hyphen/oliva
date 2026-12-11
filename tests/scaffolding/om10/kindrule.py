#!/usr/bin/env python3
"""OM10 prototype of the kind rule (scaffolding runbook, OS8 / phase C3). Not the product: a measurement.

    kindrule.py <old kind dir> <new kind dir> <slot dir in the app>     (run from the app's root, a git repo)

A kind dir holds `kind.txt` and the files. kind.txt lines:
    <class> <path> [<mode>]      class: owned | shared | app | lock; mode 644 (default) or 755
    renamed <old path> <new path>
Applies the difference old -> new to the app's slot, by class, and seeds every conflict in git's index
(stages 1/2/3) so git itself refuses the commit and rerere records it. Prints one line per action.
"""
import os, subprocess, sys

old_dir, new_dir, slot = sys.argv[1:4]

def manifest(d):
    files, renames = {}, {}
    for ln in open(os.path.join(d, 'kind.txt')):
        f = ln.split()
        if not f or f[0].startswith('#'):
            continue
        if f[0] == 'renamed':
            renames[f[2]] = f[1]
        else:
            files[f[1]] = (f[0], f[2] if len(f) > 2 else '644')
    return files, renames

def read(p):
    try:
        with open(p, 'rb') as fh:
            return fh.read()
    except FileNotFoundError:
        return None

def git(*a, inp=None):
    return subprocess.run(['git', *a], input=inp, capture_output=True, check=True).stdout

def blob(data):
    return git('hash-object', '-w', '--stdin', inp=data).decode().strip()

def write(path, data, mode):
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    with open(path, 'wb') as fh:
        fh.write(data)
    os.chmod(path, 0o755 if mode == '755' else 0o644)   # OM5: never inherit the app file's mode

def seed(path, base, ours, theirs, mode):
    """Conflict in the index: stage 1 base, 2 the app's, 3 the kind's (absent stages left out)."""
    m = '100755' if mode == '755' else '100644'
    lines = ['0 %s\t%s' % ('0' * 40, path)]           # drop stage 0
    for stage, data in ((1, base), (2, ours), (3, theirs)):
        if data is not None:
            lines.append('%s %s %d\t%s' % (m, blob(data), stage, path))
    git('update-index', '--index-info', inp=('\n'.join(lines) + '\n').encode())

def binary(*datas):
    return any(d is not None and b'\0' in d[:8000] for d in datas)

def merge3(path, base, ours, theirs, mode, label, force_seed=False):
    """git merge-file into the work tree; conflicts seeded. -> 'merged' | 'conflict'."""
    if binary(base, ours, theirs):
        write(path, ours, mode); seed(path, base, ours, theirs, mode); return 'conflict (binary)'
    crlf = ours.count(b'\r\n') > 0 and ours.count(b'\r\n') == ours.count(b'\n') \
        and b'\r' not in (base or b'') and b'\r' not in theirs        # the app's copy re-encoded CRLF
    m_ours = ours.replace(b'\r\n', b'\n') if crlf else ours
    tmp = [path + s for s in ('.ours~', '.base~', '.theirs~')]
    for t, d in zip(tmp, (m_ours, base or b'', theirs)):
        with open(t, 'wb') as fh: fh.write(d)
    r = subprocess.run(['git', 'merge-file', '-L', 'app', '-L', 'base', '-L', label, tmp[0], tmp[1], tmp[2]])
    merged = read(tmp[0])
    if crlf: merged = merged.replace(b'\n', b'\r\n')
    for t in tmp: os.remove(t)
    write(path, merged, mode)
    if r.returncode == 0 and not force_seed:
        git('add', path); return 'merged'
    seed(path, base, ours, theirs, mode); return 'conflict' if r.returncode else 'review'

ofiles, _ = manifest(old_dir)
nfiles, renames = manifest(new_dir)
done = set()
for rel, (cls, mode) in sorted(nfiles.items()):
    prev = renames.get(rel, rel)                                     # the path at the old version
    if prev not in ofiles or rel in ofiles:                          # a `renamed` line applies to one hop only
        prev = rel
    base = read(os.path.join(old_dir, prev)) if prev in ofiles else None
    theirs = read(os.path.join(new_dir, rel))
    app_old = os.path.join(slot, prev)
    app = os.path.join(slot, rel)
    ours = read(app_old)
    done.add(prev)
    if prev != rel:                                                  # a rename by manifest
        if ours is not None:
            git('mv', app_old, app); print('rename   %s -> %s' % (app_old, app))
    if cls == 'lock':
        print('lock     %s (left to sync.sh locks)' % app); continue
    if cls == 'app':
        if ours is None and base is None:
            write(app, theirs, mode); git('add', app); print('new app  %s (announced: yours from now on)' % app)
        continue
    if ours is None and base is not None:                            # the app deleted it
        if base == theirs:
            print('kept del %s (deleted by the app, unchanged in the kind)' % app)
        else:
            seed(app, base, None, theirs, mode); write(app, theirs, mode)
            print('CONFLICT %s (deleted by the app, changed in the kind)' % app)
        continue
    if ours is None:                                                 # new in the kind
        write(app, theirs, mode); git('add', app); print('new      %s' % app); continue
    if cls == 'owned':
        if base == theirs and ours != base:
            print('drift    %s (owned, edited by the app; the kind did not change it: left, C4 reports it)' % app); continue
        if ours == base or ours == theirs:
            write(app, theirs, mode); git('add', app)
            print('update   %s' % app if ours != theirs else 'same     %s' % app)
        else:
            r = merge3(app, base, ours, theirs, mode, 'oliva', force_seed=True)   # C3: owned + app edit -> always seeded
            print('CONFLICT %s (owned, edited by the app%s)' % (app, '; merged cleanly, review and git add' if r == 'review' else ''))
        continue
    # shared
    if ours == base:
        write(app, theirs, mode); git('add', app); print('update   %s' % app)
    elif base == theirs:
        cur = os.stat(app).st_mode & 0o777
        if (cur == 0o755) != (mode == '755'): os.chmod(app, 0o755 if mode == '755' else 0o644); git('add', app)
        print('keep     %s (app edit, kind unchanged)' % app)
    else:
        r = merge3(app, base, ours, theirs, mode, 'oliva')
        print(('%s %s' % ('CONFLICT' if r.startswith('conflict') else 'merged  ', app)) + ('' if r == 'merged' else ' (%s)' % r))
for rel, (cls, mode) in sorted(ofiles.items()):                       # deleted by the manifest
    if rel in done or cls == 'app':
        continue
    app = os.path.join(slot, rel)
    ours, base = read(app), read(os.path.join(old_dir, rel))
    if ours is None:
        continue
    if ours == base:
        git('rm', '-q', app); print('delete   %s' % app)
    else:
        seed(app, base, ours, None, mode); print('CONFLICT %s (edited by the app, deleted in the kind)' % app)
