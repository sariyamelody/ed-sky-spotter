#!/usr/bin/env python3
"""Match every catalog star against a full EDSM dump, by name and by position.

    build-ed-map --targets targets.jsonl
    pigz -dc systemsWithCoordinates.json.gz | python3 match_dump.py targets.jsonl > matches.json
    build-ed-map --merge matches.json            # writes Sources/SkyCore/Resources/ed_systems.json

Per star it records every system carrying one of its candidate names, and the nearest few *catalogue-named*
systems (not procedural "Xxxx AB-C d1-2" names, which would swamp the result) in a narrow cone along the expected direction.
"""
import sys, json, re, math, collections

targets = [json.loads(l) for l in open(sys.argv[1])]
by_name = collections.defaultdict(list)
for t in targets:
    for n in t["candidates"]: by_name[n.lower().encode()].append(t["id"])
# Direction-first search. ED shares HYG's directions to ~0.01°, but ~1% of stars (multiples, revised parallaxes) have a
# different distance, so look in a narrow cone along the expected direction and allow the distance to differ by -25%/+35%.
CELLDEG = 1.0
grid = collections.defaultdict(list)
def cone_deg(dist): return min(0.5, max(0.06, 5.7 / dist))        # also covers ED's 1/32 ly rounding of near stars
for t in targets:
    if "x" not in t: continue
    d = t["dist"]; u = (t["x"] / d, t["y"] / d, t["z"] / d)
    lon = math.degrees(math.atan2(u[1], u[0])); lat = math.degrees(math.asin(max(-1, min(1, u[2]))))
    th = cone_deg(d); dl = 360.0 if abs(lat) + th >= 89 else th / max(math.cos(math.radians(lat)), 0.02)
    for i in range(int(math.floor((lon - dl) / CELLDEG)), int(math.floor((lon + dl) / CELLDEG)) + 1):
        for j in range(int(math.floor((lat - th) / CELLDEG)), int(math.floor((lat + th) / CELLDEG)) + 1):
            grid[(i % 360, j)].append((t["id"], u, d, th))
procgen = re.compile(rb"^.+ [A-Z]{2}-[A-Z] [a-h]\d+(-\d+)?$")
ID, ID64 = re.compile(rb'"id":(\d+)'), re.compile(rb'"id64":(\d+)')
NAME, COORDS = b'"name":"', b'"coords":{"x":'
name_hits = collections.defaultdict(list)
near = collections.defaultdict(list)

def info(line, name, x, y, z):
    i, i64 = ID.search(line), ID64.search(line)
    return dict(name=name.decode(), id=int(i.group(1)) if i else None, id64=int(i64.group(1)) if i64 else None, x=x, y=y, z=z)

seen = 0
for line in sys.stdin.buffer:
    seen += 1
    a = line.find(NAME, 0, 160)
    if a < 0: continue
    a += len(NAME); b = line.find(b'"', a)
    name = line[a:b]
    if b"\\" in name: continue
    c = line.find(COORDS)
    if c < 0: continue
    try:
        x, y, z = (float(v) for v in re.split(rb'[,}]', line[c + len(COORDS):c + 80].replace(b'"y":', b'').replace(b'"z":', b''))[:3])
    except ValueError:
        continue
    ids = by_name.get(name.lower())
    if ids:
        h = info(line, name, x, y, z)
        for i in ids: name_hits[i].append(h)
    r = math.sqrt(x * x + y * y + z * z)
    if r > 1 and not procgen.match(name):
        cell = grid.get((int(math.floor(math.degrees(math.atan2(y, x)) / CELLDEG)) % 360, int(math.floor(math.degrees(math.asin(z / r)) / CELLDEG))))
        h = None
        for (tid, u, d, th) in (cell or ()):
            if not (0.75 * d <= r <= 1.35 * d): continue
            ang = math.degrees(math.acos(max(-1, min(1, (u[0] * x + u[1] * y + u[2] * z) / r))))
            if ang <= th:
                h = h or info(line, name, x, y, z)
                score = math.hypot(d * math.radians(ang), (r - d) / 5)       # a 25 ly distance gap counts as 5 ly
                lst = near[tid]; lst.append(dict(h, offset=round(score, 3), angle=round(ang, 4), dr=round(r - d, 2)))
                if len(lst) > 12: lst.sort(key=lambda e: e["offset"]); del lst[5:]
    if seen % 10_000_000 == 0: sys.stderr.write(f"{seen // 1_000_000}M systems\n"); sys.stderr.flush()
out = []
for t in targets:
    i = t["id"]
    out.append(dict(id=i, nameHits=name_hits.get(i, []), near=sorted(near.get(i, []), key=lambda e: e["offset"])[:5]))
json.dump(dict(systemsScanned=seen, results=out), sys.stdout)
sys.stderr.write(f"done: {seen} systems\n")
