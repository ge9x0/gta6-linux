#!/usr/bin/env python3
"""Rewrite HLSL (Raw)ByteAddressBuffer use into StructuredBuffer<uint> inside a source file,
for Wine's vkd3d HLSL compiler (which rejects the methods), and drop [allow_uav_condition].
Usage: bab2sb.py <file> ; prints counts. Local tool (VIctory-7900 Linux port)."""
import re, sys
p = sys.argv[1]; s = open(p).read()
names = set()
def decl(m):
    names.add(m.group(2)); return ('RWStructuredBuffer<uint> ' if m.group(1) else 'StructuredBuffer<uint> ') + m.group(2)
s = re.sub(r'\b(RW)?ByteAddressBuffer\s+(\w+)(?=\s*:\s*register)', decl, s)
def args_at(s, i):
    """s[i] == '(' : return (list of top-level args, index after ')')"""
    depth, start, out = 0, i + 1, []
    for j in range(i, len(s)):
        c = s[j]
        if c in '([': depth += 1
        elif c in ')]':
            depth -= 1
            if depth == 0: out.append(s[start:j].strip()); return out, j + 1
        elif c == ',' and depth == 1: out.append(s[start:j].strip()); start = j + 1
    raise ValueError('unbalanced')
n = 0
pat = re.compile(r'\b(' + '|'.join(sorted(names)) + r')\.(Load[234]?|Store[234]?|Interlocked\w+)\s*\(') if names else None
while pat:
    m = pat.search(s)
    if not m: break
    buf, meth = m.group(1), m.group(2); a, end = args_at(s, m.end() - 1)
    at = lambda k: f'{buf}[({a[0]}) / 4{" + " + str(k) if k else ""}]'
    if meth.startswith('Load'):
        w = int(meth[4:] or 1)
        r = at(0) if w == 1 else f'uint{w}(' + ', '.join(at(k) for k in range(w)) + ')'
    elif meth.startswith('Store'):
        w = int(meth[5:] or 1)
        if w == 1: r = f'{at(0)} = {a[1]}'
        else:
            comps = 'xyzw'[:w]
            r = '{ ' + f'uint{w} _v = {a[1]}; ' + ' '.join(f'{at(k)} = _v.{c};' for k, c in enumerate(comps)) + ' }'
    else:
        r = f'{meth}({at(0)}, ' + ', '.join(a[1:]) + ')'
    s = s[:m.start()] + r + s[end:]; n += 1
k = len(re.findall(r'^\s*\[allow_uav_condition\]\s*\n', s, flags=re.M))
s = re.sub(r'^\s*\[allow_uav_condition\]\s*\n', '', s, flags=re.M)
open(p, 'w').write(s)
print(f'{p}: buffers {sorted(names)}; {n} calls rewritten; {k} [allow_uav_condition] removed')
