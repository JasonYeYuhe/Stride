#!/usr/bin/env python3
"""Where Stride appears in App Store search, for a fixed list of phrases (RELEASE-1.5.2.md S1.3).

    scripts/search_rank.py                 every store, about a minute
    scripts/search_rank.py --store us      one store (repeatable)
    scripts/search_rank.py --out FILE      also write the table to FILE

Read-only, no key: Apple's public Search API (itunes.apple.com/search), which returns at most 200
apps. It is a proxy: its order is not exactly the App Store app's. Compare runs of this script with
each other, never with a phone. `-` means Stride was not among the N results. "top-10 ratings" is
the median number of ratings of the first ten: how crowded the phrase is.

Keep the list stable, or the weekly runs stop being comparable: add phrases, don't replace them.
"""
import argparse
import datetime as dt
import json
import statistics
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

STRIDE = 6761262334
PHRASES = {
    "us": ["habit tracker", "streak tracker", "daily habits", "stride habit", "unlimited habit tracker",
           "habit heatmap", "habit checklist", "weekly habit tracker", "weekly habit goals", "habit schedule",
           "measurable habits", "water workout habit tracker", "habit planner", "weekly habit review"],
    "mx": ["hábitos", "hábitos diarios", "rachas hábitos", "seguimiento de hábitos"],
    "es": ["hábitos diarios", "rachas hábitos", "seguimiento de hábitos"],
    "jp": ["習慣トラッカー", "習慣化", "習慣 無制限", "習慣 ヒートマップ", "三日坊主"],
    "cn": ["习惯打卡", "习惯 无限 免费", "习惯 热力图"],
    "tw": ["習慣追蹤", "習慣 免費 無限", "習慣 熱力圖"],
    "kr": ["습관 트래커", "습관 무제한", "습관 히트맵"],
}


def search(store, phrase):
    query = urllib.parse.urlencode({"term": phrase, "country": store, "entity": "software", "limit": 200})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(f"https://itunes.apple.com/search?{query}", timeout=25) as r:
                apps = json.load(r)["results"]
            break
        except (urllib.error.URLError, TimeoutError, ValueError) as e:
            if attempt == 3:
                return store, phrase, None, 0, None, str(e)[:60]
            time.sleep(4 * (attempt + 1))  # the API throttles bursts with a 403
    rank = next((i for i, app in enumerate(apps, 1) if app["trackId"] == STRIDE), None)
    top = [app.get("userRatingCount", 0) for app in apps[:10]]
    return store, phrase, rank, len(apps), int(statistics.median(top)) if top else None, None


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--store", action="append", choices=sorted(PHRASES))
    parser.add_argument("--out")
    args = parser.parse_args()
    jobs = [(s, p) for s in (args.store or PHRASES) for p in PHRASES[s]]
    with ThreadPoolExecutor(3) as pool:
        rows = list(pool.map(lambda job: search(*job), jobs))

    lines = [f"Stride search positions — {dt.datetime.now(dt.timezone.utc):%Y-%m-%d %H:%M} UTC — Apple Search API (a proxy)", "",
             f"{'STORE':<6}{'RANK':>5}{'OF':>5}{'TOP-10 RATINGS':>16}  PHRASE"]
    for store, phrase, rank, total, top, error in rows:
        lines.append(f"{store:<6}{'ERROR' if error else rank or '-':>5}{total:>5}{'' if top is None else top:>16}  {phrase}"
                     + (f"  ({error})" if error else ""))
    ranks = [r[2] for r in rows if r[2]]
    lines += ["", f"{len(ranks)} of {len(rows)} phrases show Stride; {sum(r <= 50 for r in ranks)} in the top 50"]
    text = "\n".join(lines)
    print(text)
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            f.write(text + "\n")
    sys.exit(1 if any(r[5] for r in rows) else 0)


if __name__ == "__main__":
    main()
