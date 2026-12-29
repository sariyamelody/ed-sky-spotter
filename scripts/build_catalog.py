#!/usr/bin/env python3
"""Build Sources/SkyCore/Resources/stars.json from the HYG database (CC BY-SA 4.0).

Usage: python3 -I scripts/build_catalog.py path/to/hygdata_v41.csv
Source: https://github.com/astronexus/HYG-Database  (hyg/CURRENT/hygdata_v41.csv)
Keeps stars with apparent magnitude <= 6.5 (naked-eye / phone-camera visible).
"""
import csv, json, sys, pathlib

src, out = sys.argv[1], pathlib.Path(__file__).resolve().parent.parent / "Sources/SkyCore/Resources/stars.json"
MAX_MAG = 6.5
rows = []
for r in csv.DictReader(open(src, newline="", encoding="utf-8")):
    if r["id"] == "0" or not r["mag"] or float(r["mag"]) > MAX_MAG:
        continue
    d = float(r["dist"]) if r["dist"] else 0
    s = {
        "id": int(r["id"]),
        "ra": round(float(r["ra"]) * 15, 5),   # hours -> degrees, J2000
        "dec": round(float(r["dec"]), 5),
        "m": round(float(r["mag"]), 2),
    }
    if 0 < d < 99999: s["d"] = round(d, 3)            # parsecs
    for k, key in (("absmag", "am"), ("lum", "lum"), ("ci", "ci")):
        if r[k]: s[key] = round(float(r[k]), 3)
    for k, key in (("proper", "n"), ("var", "v"), ("bayer", "b"), ("flam", "f"), ("con", "c"),
                   ("spect", "sp"), ("hip", "hip"), ("hd", "hd"), ("hr", "hr"), ("gl", "gl")):
        if r[k]: s[key] = r[k] if key not in ("hip", "hd", "hr") else int(r[k])
    rows.append(s)
rows.sort(key=lambda s: s["m"])
out.write_text(json.dumps(rows, separators=(",", ":")), encoding="utf-8")
print(f"{len(rows)} stars -> {out} ({out.stat().st_size/1024:.0f} KiB)")
