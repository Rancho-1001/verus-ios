#!/usr/bin/env python3
"""Ask a vision model what a plate of food is worth, in calories.

Reads truth.csv, sends each photograph to the Claude API, appends the answer
to estimates.csv. Nothing here judges the result — report.py does that
against the rule written in README.md before any of this was run.

Safe to interrupt: work already in estimates.csv is skipped.
"""

from __future__ import annotations

import argparse
import base64
import csv
import os
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

# Imported where they are used rather than here, so --dry-run can check the
# setup — photographs present, truth parsed — on a machine with nothing
# installed yet. Finding out you mistyped a file name should not require a
# pip install first.

HERE = Path(__file__).parent
TRUTH = HERE / "truth.csv"
ESTIMATES = HERE / "estimates.csv"
PHOTOS = HERE / "photos"

# Per million tokens, from the model table. Only used to report what the
# spike cost; wrong numbers here change nothing but the receipt.
PRICES = {
    "claude-opus-5-5": (4.00, 20.00),
    "claude-sonnet-5-5": (2.00, 10.00),
    "claude-haiku-5-5": (0.10, 0.50),
}

MEDIA_TYPES = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".heic": "image/jpeg",  # converted on the way through
    ".webp": "image/webp",
}


def schema():
    """The shape the model must answer in.

    Built on demand so the module imports without pydantic installed.
    """
    try:
        from pydantic import BaseModel, Field
    except ImportError:
        sys.exit("pip install -r requirements.txt first")

    class Item(BaseModel):
        """One component of the meal, as the model sees it."""

        name: str
        estimated_grams: float | None = Field(
            default=None, description="Portion weight in grams, if it can be judged."
        )
        kilocalories: float

    class Estimate(BaseModel):
        items: list[Item]
        total_kilocalories: float
        confidence: float = Field(description="0 to 1, the model's own confidence.")
        assumptions: list[str] = Field(
            description="What had to be assumed: portion size, oil, hidden ingredients."
        )

    return Estimate


# Deliberately plain. The spike measures what a vision model does with a
# photograph, not how far a prompt can be tuned — tuning comes after there is
# a baseline to beat, and only if the baseline is close enough to be worth it.
PROMPT = """This is a photograph of a meal, taken by someone logging what they eat.

Estimate the total calories. Break it into the components you can see, give a
portion weight in grams for each where you can judge one, and say what you had
to assume — portion size, cooking oil, anything hidden under or behind what is
visible.

Be honest in `confidence`: a plate of three identifiable things is not the same
as a stew. Do not round to a comfortable number."""


@dataclass
class Row:
    photo: str
    kcal_truth: float


def read_truth() -> list[Row]:
    if not TRUTH.exists():
        sys.exit(f"no {TRUTH.name} — see README.md")
    rows: list[Row] = []
    with TRUTH.open() as handle:
        for record in csv.DictReader(handle):
            name = (record.get("photo") or "").strip()
            truth = (record.get("kcal_truth") or "").strip()
            if not name or name.startswith("#"):
                continue
            if not truth:
                print(f"  skipping {name}: no kcal_truth yet")
                continue
            rows.append(Row(photo=name, kcal_truth=float(truth)))
    return rows


def already_done() -> set[tuple[str, str, str]]:
    """(photo, model, run) triples already in estimates.csv."""
    if not ESTIMATES.exists():
        return set()
    with ESTIMATES.open() as handle:
        return {
            (r["photo"], r["model"], r["run"])
            for r in csv.DictReader(handle)
            if r.get("photo")
        }


def encode(path: Path) -> tuple[str, str]:
    """Base64 the photograph, shrunk to what the API actually uses.

    An iPhone photograph is several thousand pixels on the long edge and the
    API gains nothing above 1568 — it costs tokens and upload time for detail
    that is thrown away. `sips` ships with macOS, so there is no Pillow
    dependency for a script that will run on one machine.
    """
    suffix = path.suffix.lower()
    media_type = MEDIA_TYPES.get(suffix)
    if media_type is None:
        sys.exit(f"{path.name}: unsupported image type {suffix}")

    if shutil.which("sips"):
        with tempfile.TemporaryDirectory() as workspace:
            smaller = Path(workspace) / "resized.jpg"
            result = subprocess.run(
                ["sips", "-s", "format", "jpeg", "-Z", "1568",
                 str(path), "--out", str(smaller)],
                capture_output=True,
            )
            if result.returncode == 0 and smaller.exists():
                data = smaller.read_bytes()
                return base64.standard_b64encode(data).decode(), "image/jpeg"

    return base64.standard_b64encode(path.read_bytes()).decode(), media_type


def estimate_one(client, model: str, path: Path):
    data, media_type = encode(path)
    response = client.messages.parse(
        model=model,
        max_tokens=4_000,
        messages=[{
            "role": "user",
            "content": [
                {
                    "type": "image",
                    "source": {"type": "base64", "media_type": media_type, "data": data},
                },
                {"type": "text", "text": PROMPT},
            ],
        }],
        output_format=schema(),
    )
    if response.stop_reason == "refusal":
        raise RuntimeError("the model declined to answer")
    usage = response.usage
    return response.parsed_output, usage.input_tokens, usage.output_tokens


def cost(model: str, input_tokens: int, output_tokens: int) -> float:
    rate_in, rate_out = PRICES.get(model, (0.0, 0.0))
    return (input_tokens * rate_in + output_tokens * rate_out) / 1_000_000


FIELDS = [
    "photo", "model", "run", "tag", "kcal_truth", "kcal_estimate",
    "confidence", "items", "assumptions",
    "input_tokens", "output_tokens", "cost_usd",
]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", default="claude-opus-5-5")
    parser.add_argument("--repeats", type=int, default=1,
                        help="runs per photograph, for measuring variance")
    parser.add_argument("--tag", default="", help="label this batch in the output")
    parser.add_argument("--dry-run", action="store_true",
                        help="check the setup and the photographs, call nothing")
    args = parser.parse_args()

    rows = read_truth()
    if not rows:
        sys.exit("nothing in truth.csv with a kcal_truth — see README.md")

    missing = [r.photo for r in rows if not (PHOTOS / r.photo).exists()]
    if missing:
        sys.exit(f"missing photographs in {PHOTOS.name}/: {', '.join(missing)}")

    done = already_done()
    work = [
        (row, run)
        for row in rows
        for run in range(1, args.repeats + 1)
        if (row.photo, args.model, str(run)) not in done
    ]

    print(f"{len(rows)} photographs, {args.repeats} run(s) each, {args.model}")
    print(f"{len(work)} to do, {len(rows) * args.repeats - len(work)} already recorded")

    if args.dry_run:
        print("\ndry run: photographs found, truth parsed, nothing sent.")
        return
    if not work:
        print("nothing to do — run report.py")
        return

    if not (os.environ.get("ANTHROPIC_API_KEY") or os.environ.get("ANTHROPIC_AUTH_TOKEN")):
        print("\nno ANTHROPIC_API_KEY set — relying on an `ant auth login` profile.")

    try:
        import anthropic
    except ImportError:
        sys.exit("pip install -r requirements.txt first")
    client = anthropic.Anthropic()

    is_new = not ESTIMATES.exists()
    with ESTIMATES.open("a", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS)
        if is_new:
            writer.writeheader()

        spent = 0.0
        for index, (row, run) in enumerate(work, start=1):
            label = f"[{index}/{len(work)}] {row.photo} run {run}"
            try:
                estimate, tokens_in, tokens_out = estimate_one(
                    client, args.model, PHOTOS / row.photo
                )
            except Exception as error:  # noqa: BLE001 — one bad photo must not end the run
                print(f"{label}: failed — {error}")
                continue

            spend = cost(args.model, tokens_in, tokens_out)
            spent += spend
            error_pct = (estimate.total_kilocalories - row.kcal_truth) / row.kcal_truth * 100
            print(
                f"{label}: {estimate.total_kilocalories:.0f} kcal "
                f"vs {row.kcal_truth:.0f} true ({error_pct:+.0f}%)"
            )

            writer.writerow({
                "photo": row.photo,
                "model": args.model,
                "run": run,
                "tag": args.tag,
                "kcal_truth": row.kcal_truth,
                "kcal_estimate": round(estimate.total_kilocalories, 1),
                "confidence": round(estimate.confidence, 2),
                "items": "; ".join(
                    f"{i.name} {i.kilocalories:.0f}kcal" for i in estimate.items
                ),
                "assumptions": "; ".join(estimate.assumptions),
                "input_tokens": tokens_in,
                "output_tokens": tokens_out,
                "cost_usd": round(spend, 5),
            })
            handle.flush()

    print(f"\nspent ${spent:.2f}. now: python3 report.py")


if __name__ == "__main__":
    main()
