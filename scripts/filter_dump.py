#!/usr/bin/env python3
"""Pre-filter an EDSM systems dump (gunzipped, one system per line) down to the systems whose name is in a list.

    pigz -dc systemsWithCoordinates.json.gz | python3 filter_dump.py names.txt > matches.jsonl

Output lines are unchanged dump lines, so they can be piped straight into `build-ed-map --dump`.
"""
import sys

wanted = {l.rstrip("\n").lower().encode() for l in open(sys.argv[1], encoding="utf-8") if l.strip()}
prefix = b'"name":"'   # key order differs between dumps, so search for the key rather than assume a position
seen = hits = 0
out = sys.stdout.buffer
for line in sys.stdin.buffer:
    seen += 1
    a = line.find(prefix, 0, 120)
    if a < 0: continue
    a += len(prefix)
    b = line.find(b'"', a)
    if b < 0: continue
    name = line[a:b]
    if b"\\" in name: continue
    if name.lower() in wanted:
        out.write(line); hits += 1
    if seen % 10_000_000 == 0:
        sys.stderr.write(f"{seen // 1_000_000}M systems, {hits} hits\n"); sys.stderr.flush()
sys.stderr.write(f"done: {seen} systems, {hits} hits\n")
