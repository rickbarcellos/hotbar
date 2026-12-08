#!/usr/bin/env python3
"""Check an open bench CSV (Hotbar with HOTBAR_BENCH=<csv>) against the approved open target.

Target (architecture.md, The hot path): show() at most 0.5 ms p50 and 0.75 ms p95; at least 90% of opens
in the first eligible frame; none more than one frame late. The frame share uses uniform arrival within the
frame, as the approved S1 numbers did; the timer-measured share and the arrival phases are printed beside it.
Standard library only. Exits 1 when a check fails.
"""
import csv
import statistics
import sys

SHOW_P50_US = 500
SHOW_P95_US = 750
FIRST_FRAME_SHARE = 0.90
MIN_SAMPLES = 100


def pct(values, p):
    v = sorted(values)
    k = (len(v) - 1) * p
    f = int(k)
    c = min(f + 1, len(v) - 1)
    return v[f] + (v[c] - v[f]) * (k - f)


def uniform_arrival(commits_us, period_us):
    """Share of opens in the first eligible frame, and the latest frame any open can land in, if events
    arrive at a uniformly random point in the frame: a commit c after the event lands floor(u + c/P) frames late."""
    first, latest = 0.0, 0
    for c in commits_us:
        q = c / period_us
        whole, part = int(q), q - int(q)
        first += (1 - part) if whole == 0 else 0
        latest = max(latest, whole + (1 if part > 0 else 0))
    return first / len(commits_us), latest


def main(path):
    with open(path) as f:
        rows = [r for r in csv.DictReader(f) if r["kind"] == "sample"]
    if not rows:
        print(f"{path}: no samples")
        return 1
    show = [float(r["show_us"]) for r in rows]
    commit = [float(r["commit_us"]) for r in rows]
    frames = [int(r["frames"]) for r in rows]
    hz = statistics.median(float(r["refresh_hz"]) for r in rows)
    period_us = 1e6 / hz
    first_uniform, latest_uniform = uniform_arrival(commit, period_us)
    first_timer = sum(1 for f in frames if f == 0) / len(frames)
    phases = [float(r["phase"]) for r in rows if r["phase"]]
    bins = [0] * 10
    for p in phases:
        bins[min(int(p * 10), 9)] += 1

    checks = [
        (f"at least {MIN_SAMPLES} samples", len(rows) >= MIN_SAMPLES, f"{len(rows)}"),
        ("every open on the measured display", all(r["display"] == r["link_display"] for r in rows),
         f"{sum(r['display'] != r['link_display'] for r in rows)} on another display"),
        ("every open reached the display", all(r["view_tick_us"] for r in rows),
         f"{sum(not r['view_tick_us'] for r in rows)} without a panel frame"),
        (f"show p50 <= {SHOW_P50_US / 1000:.2f} ms", pct(show, 0.5) <= SHOW_P50_US, f"{pct(show, 0.5) / 1000:.3f} ms"),
        (f"show p95 <= {SHOW_P95_US / 1000:.2f} ms", pct(show, 0.95) <= SHOW_P95_US, f"{pct(show, 0.95) / 1000:.3f} ms"),
        (f"first eligible frame >= {FIRST_FRAME_SHARE:.0%} (uniform arrival)", first_uniform >= FIRST_FRAME_SHARE,
         f"{first_uniform:.1%}"),
        ("never more than one frame late (measured)", max(frames) <= 1, f"worst {max(frames)}"),
        ("never more than one frame late (uniform arrival)", latest_uniform <= 1, f"worst {latest_uniform}"),
    ]

    print(f"{path}")
    print(f"{len(rows)} opens at {hz:.0f} Hz; show p50 {pct(show, 0.5) / 1000:.3f} ms, p95 {pct(show, 0.95) / 1000:.3f} ms, "
          f"max {max(show) / 1000:.3f} ms; event to commit p50 {pct(commit, 0.5) / 1000:.3f} ms, "
          f"p95 {pct(commit, 0.95) / 1000:.3f} ms, max {max(commit) / 1000:.3f} ms")
    print(f"first eligible frame: {first_uniform:.1%} with uniform arrival, {first_timer:.1%} as the timer arrived; "
          f"arrival phase in tenths of a frame: {bins}")
    for name, ok, value in checks:
        print(f"{'PASS' if ok else 'FAIL'}  {name}: {value}")
    return 0 if all(ok for _, ok, _ in checks) else 1


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: analyze.py <bench.csv>")
    sys.exit(main(sys.argv[1]))
