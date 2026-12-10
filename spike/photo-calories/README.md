# Spike: can a photograph give a usable calorie estimate?

The Food screen logs by hand. The concept wants a photograph instead. Whether
that is possible is an empirical question about a vision model's accuracy on
**real food on real plates in real kitchens**, and it has to be answered
before any of it is built — because if the estimates are bad, the product
changes shape rather than acquiring a worse feature.

This folder is the measuring instrument, not the feature.

---

## The decision rule, written down first

Recorded **before any data was collected**, so the result cannot be argued
into whatever is convenient afterwards. The numbers below are the standard;
the spike either clears them or it does not.

| Median absolute error | Also requires | Verdict |
|---|---|---|
| **≤ 15%** | 80% of meals within ±25%, bias within ±10% | **Ship it.** Photo gives the number; the user corrects outliers. |
| **≤ 30%** | bias within ±15% | **Ship it labelled.** Photo gives a *starting* estimate the user is expected to edit. Never presented as measured. |
| **> 30%** | — | **Do not ship.** Keep manual entry, and say so on the screen. |

Two disqualifiers that override the table:

- **Systematic underestimation beyond −15%.** An app that quietly undercounts
  tells someone they are in a deficit when they are not. That is worse than an
  app with no photo feature, because it is confidently wrong about the one
  number the user cannot check. Overestimation is less harmful and still bad.
- **Variance above ±20% on repeat runs of the same photograph.** If one
  picture gives 480 kcal and then 790 kcal, the number is not a measurement
  and no amount of averaging makes it one.

---

## Collecting truth

Twenty meals is enough to see which band you are in. Thirty is better.

**Shoot the photograph the way you would actually use the app** — from where
you sit, your kitchen light, the plate as served. A styled overhead photo in
daylight measures a product nobody is using.

For each meal, before eating:

1. Photograph it. One shot, no fuss.
2. Weigh what you can, in grams. A kitchen scale and the packet are the two
   good sources of truth. Weigh components separately where it is easy
   (150 g rice, 180 g chicken thigh, 30 g oil).
3. Work out the real calories from labels or a reference database, and write
   down which you used.
4. Add a row to `truth.csv`.

A meal you cannot pin down to about ±10% is not usable truth — leave it out
rather than guess, because a guessed truth makes the model look wrong (or
right) for no reason.

**`truth.csv` columns**

```
photo          file name inside photos/, e.g. 2026-12-11-lunch.jpg
description    what it was, in your words — not shown to the model
grams          total weight if you have it, else blank
kcal_truth     the number you are confident in
truth_source   "label", "scale + USDA", "restaurant site", ...
notes          anything odd: half eaten, sauce not visible, dark room
```

The description and notes are **never sent to the model** — the whole point
is what it can tell from the picture alone. They are there for reading the
failures afterwards.

---

## Running it

```bash
pip install -r requirements.txt
```

Credentials: `ant auth login` is the simplest — a browser sign-in, no key to
create or paste, and the SDK picks it up by itself. Otherwise export
`ANTHROPIC_API_KEY`. (If Claude Code warns that its own `/login` is expiring
or has ended, run `/login` first — otherwise it can switch to the Console
sign-in without asking, which sends this conversation to that organization
and bills it there.)

```bash
# estimate every photo listed in truth.csv that has not been done yet
python3 estimate.py

# three runs each, to measure how much the same photograph wobbles
python3 estimate.py --repeats 3

# compare models on the same photographs
python3 estimate.py --model claude-sonnet-5-5 --tag sonnet

# read the result against the rule above
python3 report.py
```

`estimate.py` appends to `estimates.csv` and skips work already recorded, so
it is safe to stop it and run it again. Every row carries the model, the run
number, the tokens and the cost.

Expect roughly **two to five cents a photograph**. Twenty photographs, three
runs each, is a couple of dollars.

---

## What this sends where

The photographs go to the Anthropic API and nowhere else. They are
photographs of your food, which is less sensitive than the progress
photographs the app keeps on-device and more sensitive than nothing — worth
knowing before you point this at a folder of them.

Nothing here runs inside the app. The app has no network calls at all, and
if the photo path is ever built, that will be the first one.
