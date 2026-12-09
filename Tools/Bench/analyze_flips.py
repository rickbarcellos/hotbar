#!/usr/bin/env python3
"""Check a flip bench CSV (Hotbar with HOTBAR_FLIP_BENCH=<csv>) against the flip target.

Target (architecture.md, The hot path): zero hitches at the display's own rate over 50 trackpad and 50 wheel flips.
The period is the median display-link interval. A hitch is an interval over 1.5 periods; dropped frames are the sum
of round(interval / period) - 1; a tracking commit is late when Core Animation's commit for a tick the bench drove
lands after that frame's target timestamp. Each tick's interval is the time since the tick before it. First-visit
flips, the first flip onto each page, get their own line. The bench forces the springs even with Reduce Motion on, and
a flip that settles in under MIN_SETTLE_S means it measured something shorter than a spring. Standard library only.
Exits 1 on any hitch, dropped frame or late commit, a flip shorter than a spring, or fewer than 100 flips.
"""
import csv
import statistics
import sys

MIN_FLIPS = 100
HITCH = 1.5
MIN_SETTLE_S = 0.25


def pct(values, p):
    v = sorted(values)
    k = (len(v) - 1) * p
    f = int(k)
    c = min(f + 1, len(v) - 1)
    return v[f] + (v[c] - v[f]) * (k - f)


def summary(ticks, period):
    intervals = [t["interval"] for t in ticks if t["interval"] is not None]
    commits = [t for t in ticks if t["commit"] is not None]
    return {
        "flips": len({t["flip"] for t in ticks}),
        "frames": len(ticks),
        "p50": pct(intervals, 0.5) if intervals else 0,
        "p95": pct(intervals, 0.95) if intervals else 0,
        "max": max(intervals, default=0),
        "hitches": sum(1 for i in intervals if i > HITCH * period),
        "dropped": sum(max(round(i / period) - 1, 0) for i in intervals),
        "commits": len(commits),
        "late": sum(1 for t in commits if t["commit"] > t["target"]),
    }


def line(name, s):
    return (f"{name:<22} {s['flips']:>5} flips {s['frames']:>6} frames  interval p50 {s['p50'] / 1000:.3f} "
            f"p95 {s['p95'] / 1000:.3f} max {s['max'] / 1000:.3f} ms  hitches {s['hitches']}  dropped {s['dropped']}  "
            f"late commits {s['late']}/{s['commits']}")


def main(path):
    with open(path) as f:
        text = f.read()
    if text.startswith("error,"):
        print(f"{path}: {text.strip()}")
        print("FAIL  the bench ran")
        return 1
    rows = list(csv.DictReader(text.splitlines()))
    if len(rows) < 2:
        print(f"{path}: no ticks")
        return 1
    ticks = []
    previous = None
    for r in rows:
        ts = float(r["timestamp_us"])
        ticks.append({
            "flip": int(r["flip"]) if r["flip"] else None,
            "kind": r["kind"],
            "phase": r["phase"],
            "first": r["first_visit"] == "1",
            "ts": ts,
            "target": float(r["target_us"]),
            "commit": float(r["commit_us"]) if r["commit_us"] else None,
            "interval": ts - previous if previous is not None else None,
        })
        previous = ts
    period = statistics.median(t["interval"] for t in ticks if t["interval"] is not None)
    flips = [t for t in ticks if t["phase"] != "idle" and t["flip"] is not None]
    groups = [
        ("all flips", flips),
        ("trackpad", [t for t in flips if t["kind"] == "trackpad"]),
        ("wheel", [t for t in flips if t["kind"] == "wheel"]),
        ("first visits", [t for t in flips if t["first"]]),
        ("first visits, trackpad", [t for t in flips if t["first"] and t["kind"] == "trackpad"]),
        ("first visits, wheel", [t for t in flips if t["first"] and t["kind"] == "wheel"]),
    ]
    summaries = {name: summary(group, period) for name, group in groups if group}
    overall = summaries.get("all flips") or summary([], period)

    print(path)
    print(f"period {period / 1000:.3f} ms ({1e6 / period:.0f} Hz); hitch over {HITCH * period / 1000:.3f} ms")
    for name, s in summaries.items():
        print(line(name, s))
    first = summaries.get("first visits")
    settles = {}
    for t in flips:
        if t["phase"] == "settling":
            settles[t["flip"]] = settles.get(t["flip"], 0) + 1
    shortest = min((n * period / 1e6 for n in settles.values()), default=0)
    reduce_motion = rows[0].get("system_reduce_motion")
    if reduce_motion is not None:
        print(f"system Reduce Motion {'on' if reduce_motion == '1' else 'off'}; the bench forces the springs either way")
    print(f"shortest settle {shortest:.3f} s over {len(settles)} flips")
    checks = [
        (f"at least {MIN_FLIPS} flips", overall["flips"] >= MIN_FLIPS, f"{overall['flips']}"),
        ("no hitches", overall["hitches"] == 0, f"{overall['hitches']}"),
        ("no dropped frames", overall["dropped"] == 0, f"{overall['dropped']}"),
        ("no late tracking commits", overall["late"] == 0, f"{overall['late']} of {overall['commits']}"),
        ("first visits measured", first is not None, f"{first['flips'] if first else 0} flips"),
        (f"every flip ran a spring (settles in at least {MIN_SETTLE_S} s)", len(settles) >= MIN_FLIPS and shortest >= MIN_SETTLE_S,
         f"shortest {shortest:.3f} s"),
    ]
    for name, ok, value in checks:
        print(f"{'PASS' if ok else 'FAIL'}  {name}: {value}")
    return 0 if all(ok for _, ok, _ in checks) else 1


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: analyze_flips.py <flips.csv>")
    sys.exit(main(sys.argv[1]))
