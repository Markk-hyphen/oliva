#!/usr/bin/env python3
"""OM8 prototype: split Oliva's compose files by slot and joint, by text (comments and anchors kept).

Run from an app's root. Writes compose/<slot>/<level>.yml, compose/joints/<joint>/<level>.yml and a new root
compose.base.yml (gateway + networks: the slot that is never absent, first file so the project dir is the root).
Edges that cross slots are cut out of their service block and written to the joint file (OM2).
"""
import re, os, sys

SLOT_OF = {  # service -> owner (a slot, or a joint "a+b")
    'gateway': 'gateway', 'frontend': 'frontend', 'database': 'database', 'rabbitmq': 'queue',
    'realtime': 'realtime', 'migrate': 'backend', 'backend': 'backend', 'realtime-relay': 'backend',
    'scheduler': 'scheduler', 'worker': 'backend+queue',
}
VOLUME_OF = {'db_data': 'database', 'rabbitmq_data': 'queue', 'gateway_caddy_data': 'gateway',
             'gateway_caddy_config': 'gateway'}
# depends_on edges that cross slots: (service, dependency) -> joint that owns the edge
EDGE_JOINT = {('migrate', 'database'): 'backend+database', ('scheduler', 'database'): 'scheduler+database'}

SOURCES = {'base': ['compose.base.yml'], 'prod': ['compose.prod.yml'], 'shared': ['compose.shared-infra.yml'],
           'staging': ['compose.staging.yml'],
           'dev': sorted('compose/%s/dev.yml' % d for d in os.listdir('compose') if os.path.isfile('compose/%s/dev.yml' % d))}

out = {}   # (owner, level) -> {'pre': [...], 'services': [(name, lines)], 'top': {key: [lines]}}

def bucket(owner, level):
    return out.setdefault((owner, level), {'services': [], 'top': {}, 'anchor': False})

def parse(path):
    """-> (anchor_block_lines, [(service, lines)], {topkey: [lines]})"""
    lines = open(path).read().split('\n')
    anchor, services, tops = [], [], {}
    i, n, top, buf = 0, len(lines), None, []
    cur = None
    for ln in lines:
        if re.match(r'^[A-Za-z][A-Za-z0-9_.-]*:', ln):            # a top-level key
            if cur: services.append(cur); cur = None
            top = ln.split(':')[0]
            if top.startswith('x-'):
                anchor = buf + [ln]; buf = []
            elif top in ('networks', 'volumes'):
                tops[top] = [ln]; buf = []
            else:
                buf = []
            continue
        if top is None:                                             # header comments before any key
            continue
        if top.startswith('x-'):
            if ln.strip() == '' or ln.startswith(' '):
                anchor.append(ln); continue
            buf.append(ln); continue
        if top in ('networks', 'volumes'):
            tops[top].append(ln); continue
        if top == 'services':
            m = re.match(r'^  ([a-zA-Z0-9_-]+):\s*$', ln)
            if m:
                if cur: services.append(cur)
                cur = (m.group(1), buf + [ln]); buf = []
            elif re.match(r'^  #', ln) or ln.strip() == '':
                buf.append(ln)                                      # belongs to the next service
            else:
                if cur is None: continue
                cur[1].extend(buf); buf = []; cur[1].append(ln)
    if cur: services.append(cur)
    return anchor, services, tops

def cut_edge(svc, lines, level):
    """Remove `depends_on: <dep>:` entries that cross slots; return (lines, [(joint, dep, entry_lines)])."""
    res, cuts, i = [], [], 0
    while i < len(lines):
        ln = lines[i]
        res.append(ln); i += 1
        if re.match(r'^    depends_on:\s*$', ln):
            while i < len(lines) and (lines[i].startswith('      ') or lines[i].strip() == ''):
                m = re.match(r'^      ([a-zA-Z0-9_-]+):', lines[i])
                if m and (svc, m.group(1)) in EDGE_JOINT:
                    entry = [lines[i]]; i += 1
                    while i < len(lines) and lines[i].startswith('        '):
                        entry.append(lines[i]); i += 1
                    cuts.append((EDGE_JOINT[(svc, m.group(1))], m.group(1), entry))
                else:
                    res.append(lines[i]); i += 1
            if res[-1].strip() == 'depends_on:' or (res and re.match(r'^    depends_on:\s*$', res[-1])):
                res.pop()                                           # nothing left under it
    return res, cuts

for level, paths in SOURCES.items():
    for path in paths:
        anchor, services, tops = parse(path)
        for svc, lines in services:
            owner = SLOT_OF[svc]
            lines, cuts = cut_edge(svc, lines, level)
            b = bucket(owner, level)
            if any('*backend-build' in l for l in lines): b['anchor'] = anchor
            if any(l.strip() for l in lines[1:] if not l.strip().startswith('#')) or True:
                b['services'].append((svc, lines))
            for joint, dep, entry in cuts:
                bucket(joint, level)['services'].append((svc, ['  %s:' % svc, '    depends_on:'] + entry))
        for key, tl in tops.items():
            if key == 'networks':
                bucket('gateway', level)['top'].setdefault('networks', []).extend(tl if not bucket('gateway', level)['top'].get('networks') else tl[1:])
            else:   # volumes: one per owner
                cur = None
                for ln in tl[1:]:
                    m = re.match(r'^  ([a-zA-Z0-9_-]+):', ln)
                    if m: cur = VOLUME_OF[m.group(1)]
                    if cur:
                        t = bucket(cur, level)['top'].setdefault('volumes', ['volumes:'])
                        t.append(ln)

def path_of(owner, level):
    if owner == 'gateway' and level == 'base':
        return 'compose.base.yml'
    if '+' in owner:
        return 'compose/joints/%s/%s.yml' % (owner, level)
    return 'compose/%s/%s.yml' % (owner, level)

written = []
for (owner, level), b in sorted(out.items()):
    p = path_of(owner, level)
    os.makedirs(os.path.dirname(p) or '.', exist_ok=True)
    body = ['# OM8 prototype: %s, %s level (split by text from Oliva\'s files)' % (owner, level)]
    if b['anchor']:
        body += [l for l in b['anchor']]
    if b['services']:
        body.append('services:')
        for svc, lines in b['services']:
            body += lines
    for key in ('networks', 'volumes'):
        if key in b['top']:
            body.append(''); body += b['top'][key]
    open(p, 'w').write('\n'.join(body).rstrip('\n') + '\n')
    written.append(p)
print('\n'.join(written))
