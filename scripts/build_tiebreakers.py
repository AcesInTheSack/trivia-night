#!/usr/bin/env python3
"""Builds TriviaNight/Resources/tiebreakers.json from questions/tiebreakers.txt.

Each line is: question|numeric answer|answer as shown on screen.
IDs are "t" plus 12 hex characters from a hash of the normalized question text,
so they stay the same across rebuilds, like the main bank's "q" IDs.
"""
import hashlib, json, os, sys
sys.path.insert(0, os.path.dirname(__file__))
from import_questions import normalize

root = os.path.join(os.path.dirname(__file__), "..")
src = os.path.join(root, "questions", "tiebreakers.txt")
out = os.path.join(root, "TriviaNight", "Resources", "tiebreakers.json")

items, seen = [], set()
for n, line in enumerate(open(src, encoding="utf-8"), 1):
    line = line.strip()
    if not line or line.startswith("#"):
        continue
    parts = line.split("|")
    if len(parts) != 3:
        sys.exit(f"line {n}: expected question|answer|display")
    q, a, display = (p.strip() for p in parts)
    tid = "t" + hashlib.sha1(normalize(q).encode()).hexdigest()[:12]
    if tid in seen:
        sys.exit(f"line {n}: duplicate question: {q}")
    seen.add(tid)
    num = float(a)
    items.append({"id": tid, "q": q, "a": int(num) if num.is_integer() else num, "display": display})

json.dump({"version": 1, "questions": items}, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
print(f"{len(items)} tiebreakers -> {os.path.relpath(out, root)}")
