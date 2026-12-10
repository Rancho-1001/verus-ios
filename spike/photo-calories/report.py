#!/usr/bin/env python3
"""Read estimates.csv against the rule in README.md and give the verdict.

The thresholds here were written before any data existed. If the spike
fails, change the product, not this file.
"""

from __future__ import annotations

import argparse
import csv
import statistics
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).parent
ESTIMATES = HERE / "estimates.csv"

# From README.md § The decision rule, written down first.
SHIP_MEDIAN = 15.0
SHIP_WITHIN_25 = 80.0
SHIP_BIAS = 10.0
LABELLED_MEDIAN = 30.0
LABELLED_BIAS = 15.0
UNDERCOUNT_LIMIT = -15.0
VARIANCE_LIMIT = 20.0


def load(model: str | None) -> list[dict]:
    if not ESTIMATES.exists():
        sys.exit("no estimates.csv — run estimate.py first")
    with ESTIMATES.open() as handle:
        rows = [r for r in csv.DictReader(handle) if r.get("kcal_estimate")]
    if model:
        rows = [r for r in rows if r["model"] == model]
    if not rows:
        sys.exit("nothing to report on")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", help="report on one model only")
    args = parser.parse_args()

    rows = load(args.model)

    # One estimate per photograph per model: the mean of its runs, since
    # that is what a shipped feature would show after a single attempt.
    by_photo: dict[tuple[str, str], list[float]] = defaultdict(list)
    truth: dict[str, float] = {}
    spend = 0.0
    for row in rows:
        by_photo[(row["model"], row["photo"])].append(float(row["kcal_estimate"]))
        truth[row["photo"]] = float(row["kcal_truth"])
        spend += float(row.get("cost_usd") or 0)

    models = sorted({model for model, _ in by_photo})
    print(f"\n{len(rows)} estimates over {len(truth)} photographs, ${spend:.2f} spent\n")

    for model in models:
        photos = [(photo, runs) for (m, photo), runs in by_photo.items() if m == model]
        photos.sort()

        signed: list[float] = []
        absolute: list[float] = []
        spreads: list[float] = []

        print(f"── {model} " + "─" * max(0, 56 - len(model)))
        print(f"{'photograph':<28}{'true':>7}{'est':>8}{'error':>9}{'spread':>9}")
        for photo, runs in photos:
            actual = truth[photo]
            mean = statistics.fmean(runs)
            error = (mean - actual) / actual * 100
            signed.append(error)
            absolute.append(abs(error))
            # How far apart repeat runs of the same photograph landed.
            spread = (max(runs) - min(runs)) / mean * 100 if len(runs) > 1 else 0.0
            spreads.append(spread)
            shown = photo if len(photo) <= 27 else photo[:24] + "..."
            print(
                f"{shown:<28}{actual:>7.0f}{mean:>8.0f}{error:>8.0f}%"
                + (f"{spread:>8.0f}%" if len(runs) > 1 else f"{'—':>9}")
            )

        median = statistics.median(absolute)
        bias = statistics.fmean(signed)
        within_25 = sum(1 for e in absolute if e <= 25) / len(absolute) * 100
        worst_spread = max(spreads) if spreads else 0.0

        print()
        print(f"  median absolute error   {median:>6.1f}%   (ship ≤{SHIP_MEDIAN:.0f}, labelled ≤{LABELLED_MEDIAN:.0f})")
        print(f"  bias                    {bias:>+6.1f}%   (negative means undercounting)")
        print(f"  within ±25%             {within_25:>6.0f}%   (ship needs ≥{SHIP_WITHIN_25:.0f})")
        if any(s > 0 for s in spreads):
            print(f"  worst repeat spread     {worst_spread:>6.0f}%   (disqualifying above {VARIANCE_LIMIT:.0f})")
        else:
            print("  worst repeat spread          —   (run with --repeats 3 to measure)")

        print(f"\n  {verdict(median, bias, within_25, worst_spread, len(spreads) > 0 and any(s > 0 for s in spreads))}\n")

        worst = sorted(zip([p for p, _ in photos], signed), key=lambda x: -abs(x[1]))[:3]
        if worst:
            print("  worst three, worth looking at the assumptions column for:")
            for photo, error in worst:
                print(f"    {error:>+5.0f}%  {photo}")
            print()


def verdict(median: float, bias: float, within_25: float, spread: float, measured_spread: bool) -> str:
    """The rule from the README, applied without discretion."""
    if bias < UNDERCOUNT_LIMIT:
        return (
            f"DO NOT SHIP — systematically undercounts by {abs(bias):.0f}%. "
            "An app confidently wrong in this direction tells someone they are "
            "in a deficit when they are not."
        )
    if measured_spread and spread > VARIANCE_LIMIT:
        return (
            f"DO NOT SHIP — the same photograph moves {spread:.0f}% between runs. "
            "That is not a measurement."
        )
    if median <= SHIP_MEDIAN and within_25 >= SHIP_WITHIN_25 and abs(bias) <= SHIP_BIAS:
        return "SHIP IT — photo gives the number, the user corrects the outliers."
    if median <= LABELLED_MEDIAN and abs(bias) <= LABELLED_BIAS:
        return (
            "SHIP IT LABELLED — a starting estimate the user is expected to edit. "
            "Never presented as measured."
        )
    return "DO NOT SHIP — keep manual entry, and say so on the screen."


if __name__ == "__main__":
    main()
