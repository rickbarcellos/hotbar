#!/usr/bin/env python3
"""Check a bounce bench CSV (Hotbar with HOTBAR_BOUNCE_BENCH=<csv>) against the launch bounce target.

Target (DESIGN.md, Motion; SYST-3-36 Part B): the Dock's bounce, 18 pt and 700 ms per hop for up to three hops, runs
at the display's own rate with no hitch, and an early stop finishes the hop in flight and lands at rest without a jump.
The period is the median display-link interval. A hitch is an interval over 1.5 periods; dropped frames are the sum of
round(interval / period) - 1, over ticks while an icon bounces; a start or land commit is late when Core Animation's
commit for that tick lands after the frame's target timestamp. The curve error is the presentation layer's height
against LaunchBounce.height at the same moment, which also catches a jump at a stop; landing error is the height in
each sequence's rest rows. The bench forces the motion even with Reduce Motion on. Standard library only.
Exits 1 on any hitch, dropped frame or late commit, a curve error over the limits, a peak under PEAK_MIN, a rest row
off zero, fewer than MIN_SEQUENCES sequences, or an error row or no CSV.
"""
import csv
import statistics
import sys

MIN_SEQUENCES = 12
HITCH = 1.5
CURVE_P95 = 0.1
CURVE_MAX = 0.5
PEAK_MIN = 17.5
PEAK_MAX = 18.01
LANDING_MAX = 0.01


def pct(values, p):
    v = sorted(values)
    if not v:
        return 0
    k = (len(v) - 1) * p
    f = int(k)
    c = min(f + 1, len(v) - 1)
    return v[f] + (v[c] - v[f]) * (k - f)


def main(path):
    try:
        with open(path) as f:
            text = f.read()
    except FileNotFoundError:
        print(f"{path}: no CSV; Hotbar quit or was stopped before writing one")
        print("FAIL  the bench ran to the end")
        return 1
    table = [r for r in csv.reader(text.splitlines()) if r]
    errors = [r for r in table if r[0] == "error"]
    if errors:
        stage = errors[-1][1] if len(errors[-1]) > 1 else "unknown stage"
        reason = ",".join(errors[-1][2:]) or "no reason given"
        print(path)
        print(f"ERROR  the bounce bench stopped at {stage}: {reason}")
        print(f"       {len(table) - 1 - len(errors)} rows were recorded first")
        print("FAIL  the bench ran to the end")
        return 1
    rows = list(csv.DictReader(text.splitlines()))
    ticks = [r for r in rows if r["phase"] != "rest"]
    rests = [r for r in rows if r["phase"] == "rest"]
    if len(ticks) < 2:
        print(f"{path}: no ticks")
        return 1
    previous = None
    for t in ticks:
        ts = float(t["timestamp_us"])
        t["interval"] = ts - previous if previous is not None and ts > previous else None
        previous = ts
    period = statistics.median(t["interval"] for t in ticks if t["interval"] is not None)
    moving = [t for t in ticks if t["phase"] != "idle"]
    intervals = [t["interval"] for t in moving if t["interval"] is not None]
    commits = [t for t in moving if t["commit_us"]]
    late = sum(1 for t in commits if float(t["commit_us"]) > float(t["target_us"]))
    hitches = sum(1 for i in intervals if i > HITCH * period)
    dropped = sum(max(round(i / period) - 1, 0) for i in intervals)
    errors = [abs(float(t["presented_dy"]) - float(t["expected_dy"])) for t in moving]
    sequences = sorted({int(t["seq"]) for t in rows})
    peaks = {}
    for t in moving:
        if t["scenario"] == "full":
            s = int(t["seq"])
            peaks[s] = max(peaks.get(s, 0), float(t["presented_dy"]))
    landing = max((abs(float(r["presented_dy"])) for r in rests), default=None)
    handlers = [float(t["handler_us"]) for t in moving]

    print(path)
    print(f"period {period / 1000:.3f} ms ({1e6 / period:.0f} Hz); hitch over {HITCH * period / 1000:.3f} ms")
    print(f"{len(sequences)} sequences, {len(moving)} ticks while bouncing: interval p50 {pct(intervals, 0.5) / 1000:.3f} "
          f"p95 {pct(intervals, 0.95) / 1000:.3f} max {max(intervals, default=0) / 1000:.3f} ms  hitches {hitches}  dropped {dropped}  "
          f"late commits {late}/{len(commits)}")
    print(f"curve error p50 {pct(errors, 0.5):.4f} p95 {pct(errors, 0.95):.4f} max {max(errors, default=0):.4f} pt; "
          f"handler p50 {pct(handlers, 0.5):.1f} max {max(handlers, default=0):.1f} us")
    print("peaks of the full bounces: " + ", ".join(f"{p:.2f}" for p in peaks.values()) + " pt")
    reduce_motion = rows[0].get("system_reduce_motion")
    if reduce_motion is not None:
        print(f"system Reduce Motion {'on' if reduce_motion == '1' else 'off'}; the bench forces the bounce either way")
    checks = [
        (f"at least {MIN_SEQUENCES} sequences", len(sequences) >= MIN_SEQUENCES, f"{len(sequences)}"),
        ("no hitches", hitches == 0, f"{hitches}"),
        ("no dropped frames", dropped == 0, f"{dropped}"),
        ("no late start or land commits", late == 0, f"{late} of {len(commits)}"),
        (f"curve error p95 <= {CURVE_P95} pt", pct(errors, 0.95) <= CURVE_P95, f"{pct(errors, 0.95):.4f}"),
        (f"curve error max <= {CURVE_MAX} pt (no jump at a stop)", max(errors, default=0) <= CURVE_MAX, f"{max(errors, default=0):.4f}"),
        (f"every full bounce peaks at {PEAK_MIN}-{PEAK_MAX} pt", len(peaks) >= 4 and all(PEAK_MIN <= p <= PEAK_MAX for p in peaks.values()),
         ", ".join(f"{p:.2f}" for p in peaks.values())),
        (f"every icon lands at rest (within {LANDING_MAX} pt)", landing is not None and landing <= LANDING_MAX,
         "no rest rows" if landing is None else f"worst {landing:.4f}"),
    ]
    for name, ok, value in checks:
        print(f"{'PASS' if ok else 'FAIL'}  {name}: {value}")
    return 0 if all(ok for _, ok, _ in checks) else 1


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: analyze_bounces.py <bounces.csv>")
    sys.exit(main(sys.argv[1]))
