#!/usr/bin/env python3
"""Flags questions that may clash with each other.

Checks the shipped bank (TriviaNight/Resources/questions.json) against itself, plus any
lines in questions/raw/**.txt that haven't been imported yet. (Earlier versions compared
the bank with the raw batches, which are already in the bank, so every batch question
matched its own copy.)

Two kinds of clash:
  1. SAME ANSWER: two questions in the same category with the same answer. Often they ask
     about the same thing, so a game could show both.
  2. GIVE-AWAY: a question whose answer appears in another question's text, so one
     question can hand the room the answer to the other.

Pairs a person has looked at and decided are fine go in questions/check_pool_ok.txt
(one "id|id" per line, either order) and are skipped.

Usage:
  python3 scripts/check_pool.py                 # summary plus every flagged item
  python3 scripts/check_pool.py --summary       # counts only
  python3 scripts/check_pool.py --csv out.csv   # also write a review sheet
  python3 scripts/check_pool.py --same-category # give-aways only within one category
"""
import argparse, collections, csv, glob, hashlib, json, os, sys
sys.path.insert(0, os.path.dirname(__file__))
from import_questions import normalize, question_id

ROOT = os.path.join(os.path.dirname(__file__), "..")


def load():
    rows = []
    bank = json.load(open(os.path.join(ROOT, "TriviaNight", "Resources", "questions.json"), encoding="utf-8"))
    known = set()
    for c in bank["categories"]:
        for q in c["questions"]:
            rows.append({"src": "bank", "id": q["id"], "cat": c["name"], "d": q["d"], "q": q["q"], "a": q["a"]})
            known.add(normalize(q["q"]))
    for f in sorted(glob.glob(os.path.join(ROOT, "questions", "raw", "**", "*.txt"), recursive=True)):
        cat = os.path.basename(f)[:-4]
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            d, q, a = line.split("|", 2)
            if normalize(q) in known:
                continue          # already imported
            known.add(normalize(q))
            rows.append({"src": "new", "id": question_id(q), "cat": cat, "d": int(d), "q": q, "a": a})
    return rows


def load_ok():
    path = os.path.join(ROOT, "questions", "check_pool_ok.txt")
    ok = set()
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            line = line.split("#", 1)[0].strip()
            if "|" in line:
                a, b = (x.strip() for x in line.split("|", 1))
                ok.add(frozenset((a, b)))
    return ok


def core_answer(a):
    a = normalize(a)
    return a[4:] if a.startswith("the ") else a


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--summary", action="store_true")
    ap.add_argument("--csv")
    ap.add_argument("--same-category", action="store_true")
    args = ap.parse_args()

    rows = load()
    ok = load_ok()
    texts = [" " + normalize(r["q"]) + " " for r in rows]

    groups = collections.defaultdict(list)
    for i, r in enumerate(rows):
        a = normalize(r["a"])
        if len(a) > 2:
            groups[(r["cat"], a)].append(i)
    same = []
    for (cat, a), ix in sorted(groups.items()):
        if len(ix) < 2:
            continue
        pairs = [(x, y) for n, x in enumerate(ix) for y in ix[n + 1:]]
        if all(frozenset((rows[x]["id"], rows[y]["id"])) in ok for x, y in pairs):
            continue
        same.append((cat, a, ix))

    give = []
    for i, r in enumerate(rows):
        a = core_answer(r["a"])
        if len(a) < 5:
            continue
        needle = f" {a} "
        for j, t in enumerate(texts):
            if i == j or needle not in t:
                continue
            if args.same_category and rows[j]["cat"] != r["cat"]:
                continue
            if frozenset((r["id"], rows[j]["id"])) in ok:
                continue
            give.append((i, j))

    print(f"Checked {len(rows)} questions ({sum(r['src'] == 'new' for r in rows)} not yet imported).")
    print(f"Same answer, same category: {len(same)} groups ({sum(len(ix) for _, _, ix in same)} questions)")
    print(f"Answer given away by another question: {len(give)} pairs"
          f" ({sum(rows[i]['cat'] == rows[j]['cat'] for i, j in give)} within one category)")
    if args.summary and not args.csv:
        return

    if not args.summary:
        print("\nSAME ANSWER, SAME CATEGORY:")
        for cat, a, ix in same:
            print(f"  [{cat}] {a}")
            for i in ix:
                r = rows[i]
                print(f"      {r['id']} (d{r['d']}, {r['src']}) {r['q']}")
        print("\nANSWER GIVEN AWAY IN ANOTHER QUESTION:")
        for i, j in give:
            r, s = rows[i], rows[j]
            print(f"  {r['id']} [{r['cat']}] {r['q']} -> {r['a']}")
            print(f"      given away by {s['id']} [{s['cat']}] {s['q']}")

    if args.csv:
        with open(args.csv, "w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["kind", "id", "category", "difficulty", "question", "answer", "other_id", "other_category", "other_question", "other_answer"])
            for cat, a, ix in same:
                first = rows[ix[0]]
                for i in ix[1:]:
                    r = rows[i]
                    w.writerow(["same answer", first["id"], cat, first["d"], first["q"], first["a"], r["id"], r["cat"], r["q"], r["a"]])
            for i, j in give:
                r, s = rows[i], rows[j]
                w.writerow(["give-away", r["id"], r["cat"], r["d"], r["q"], r["a"], s["id"], s["cat"], s["q"], s["a"]])
        print(f"\nWrote {args.csv}")


if __name__ == "__main__":
    main()
