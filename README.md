# TrainingPlanKit

![Swift 5.9+](https://img.shields.io/badge/Swift-5.9+-F05138?logo=swift&logoColor=white)
![Platforms](https://img.shields.io/badge/platforms-macOS%2013%20|%20iOS%2016-blue)
![SPM](https://img.shields.io/badge/SPM-compatible-brightgreen)
![License: MIT](https://img.shields.io/badge/license-MIT-lightgrey)

The running-plan generator behind [RunPlan](https://runplan.app). Give it a
goal — a distance, a fitness level, a number of weeks — and a catalog of
workouts, and it lays out a periodized training plan: base, sharpening, peak,
taper, with the weekly load rising and backing off the way a coach would
write it.

This is the real engine, not a rewrite. It's the same code RunPlan ships,
with the iOS app, the watch app, and the localization stripped away. If you
want to know why Tuesday says 6×800m — or you disagree with a taper — the
logic is all here.

```swift
import TrainingPlanKit

var config = PlanConfiguration.intermediate21Default
config.planner = .curve                              // the 1.16 planner; .classic is the default
let plan = generatePlan(config: config,
                        totalWeeks: 12,
                        catalog: loadSampleCatalog())

for week in plan.keys.sorted() {
    print("Week \(week + 1):")
    for session in plan[week]! {
        print("  \(session.workout.title), \(session.workout.duration / 60) min")
    }
}
```

The new planner is on `main` and will be tagged with 0.8.0. The latest tag, 0.7.0,
has only the classic one:

```swift
.package(url: "https://github.com/swarog46/training_plan_kit.git", branch: "main")
```

## The 1.16 planner

RunPlan 1.16 makes its new plans with a new planner. Race plans start from tables you
can read: `Sources/TrainingPlanKit/Engine/PlanTables.swift` has one line per plan
length and one entry per week. This is the 5-week intermediate 5K:

```
5:111 L40 H7x1;117 L41 R4x3 T2x6;124 L42 R4x4 V6x1;102 L36 R4x2
```

Week one is 111 minutes in total, a 40-minute long run and 7 × 1 minute of hills. `T` is
threshold, `V` is 5K effort, `R` is race pace, and `*` marks a recovery week. Race week
is added by the code.

The code turns those rows into a runner's plan. It places the sessions on their
training days, fits the length to their race date, starts from what they run now if that
is known, and sets the paces. After missed weeks it builds a gradual way back.

This is part of what the 12-week intermediate half marathon comes out as:

| Week | Long run | Hard session |
|---|---|---|
| 1 | 80 min | 3 × 7 min threshold |
| 4 (recovery) | 70 min | 2 × 10 min threshold |
| 7 | 102 min, 27 at half-marathon pace | 6 × 3 min intervals |
| 9 | 106 min, 36 at half-marathon pace | 3 × 10 min threshold |
| 11 | 70 min | 3 × 8 min tempo |

**How the plans are checked.** Rule checks and side-by-side plan comparisons shaped the
tables. Tests check the shape of the weeks for plans from 6 to 40 weeks, and a lighter
week before race week from 4 weeks up. They also check a spread of plan lengths and race
days for hard sessions back to back and for gaps before the race. The tables are fixed,
so the same inputs give the same plan.

Plans made with the classic planner keep it, so an existing plan doesn't change shape.

## Deterministic on purpose

Same inputs, same plan, every time. No randomness, no network, no state.
This is the engine's testing story: the CLI renders whole plan catalogs to
text, and every rule change gets reviewed as a diff over hundreds of
generated plans. A refactor that should change nothing has to produce
identical output. The habit has caught more real regressions than the unit
tests, and it means you can read any plan before a runner ever gets it.

```bash
./scripts/plan_debug/build.sh
./scripts/plan_debug/plan_debug                 # one-line summary per plan
./scripts/plan_debug/plan_debug dump 21K        # week-by-week, half-marathon plans
./scripts/plan_debug/plan_debug pacedump Adv    # pace-converted target zones
```

## What's encoded (and where it comes from)

The pacing and the classic planner follow well-known coaching books, turned into
configuration and generators rather than prose:

| Source | What the engine took from it |
|---|---|
| Jack Daniels — *Daniels' Running Formula* | VDOT: a race result → training paces and HR zones; intensity distribution |
| Pete Pfitzinger — *Advanced Marathoning* | Long-run progressions, medium-long runs, marathon-pace blocks, race rehearsals |
| Hal Higdon | The accessibility instinct: beginner plans a normal person can actually finish |
| Standard periodization | Base → speed → peak → taper phases, deload cadence, weekly ramp caps |

## The plans it makes

**Distances.** 5K, 10K, 15K, 10 miles, half marathon, 30K, marathon, 50K —
plus non-race blocks: maintenance, Short Runs (every run 40 minutes or less,
`.shortRunsIntermediate`), a VO2-max development block
(`.vo2maxIntermediate`), and a Couch-to-5K program (`.couchTo5K`).

**Levels.** Beginner, Intermediate, Advanced — level sets weekly volume,
quality-session count, and how aggressive the progression is. Each level
also has an *accessible* variant (`.accessibleIntermediate42Default`) with
lighter loads.

**Pro vs. non-Pro.** Two ways to anchor intensity:

- **Non-Pro** plans target a *fitness level*. Intensity is prescribed as
  heart-rate zones, so they work without knowing your race times.
- **Pro** plans (`.competitive42Default`, …) target a *time* — Sub-3:00
  Marathon, Sub-1:30 Half. You give a recent race result; the engine derives
  your VDOT and prescribes every quality session as a pace band, holding the
  zones at goal pace instead of easing them down for comfort. Stricter,
  longer, and they assume you can already run close to the target.

## Mid-plan recalibration

Runners get faster mid-plan, or they get sick and lose two weeks. The
`PlanRecalculator` re-anchors the *remaining* weeks of a plan to a new
fitness estimate — from a time trial, or from a detraining model after a
gap — while everything already completed stays untouched. Regeneration is
deterministic, so the recalibrated plan keeps the original's structure; only
the pace anchors move, clamped to a sanity rail. The detraining model is
deliberately slow to panic: no fitness loss for gaps under 10 days, then a
gradual decay.

## The catalog

The classic planner picks its sessions from a catalog you pass in; the 1.16 planner
writes its own. A catalog
is a JSON array of `Workout` (schema in
`Sources/TrainingPlanKit/Models/Workout.swift`); the generator filters it by
subtype, duration, and target as it fills each slot. The bundled sample
(75 workouts) is enough to generate real plans at every distance and level,
but it is deliberately not RunPlan's full tuned library — that's the app's
core and stays in the app. `scripts/generate_sample_catalog.py` shows how the
sample was pulled from a larger catalog; point it at your own.

## Tests

```bash
swift test                                  # unit tests
python3 scripts/plan_debug/test_plans.py    # plan regression suite
```

The regression suite checks structural invariants — volume progresses then
tapers, deloads land on cadence, long runs build monotonically, paces
converge to target — and those run against the bundled sample. A second
group asserts the exact volumes of RunPlan's full catalog and prints `SKIP`
on the sample:

```bash
WORKOUTS_PATH=/path/to/full_catalog.json python3 scripts/plan_debug/test_plans.py
```

Run both from the repo root — the CLI resolves the bundled sample catalog
relative to the working directory.

A few checks track known-open issues (marked in the inline comments). They
print `KNOWN-FAIL` and are listed in the summary, but don't fail the build —
so CI flags real regressions, not documented gaps.

## Status

Pre-1.0. The API is extracted from production code, and it shows in
places — it still moves between minor versions, with deprecations where we
can manage them. The engine logic is the stable part: twenty-plus
full-catalog audits so far, and every distance added in 0.7 went through
its own certification pass.

## Reading more

- [How the plans actually work](https://runplan.app/blog/how-training-plans-work) — the methodology, in prose
- [How we built RunPlan](https://runplan.app/blog/how-we-built-runplan) — the engine's design story, including the byte-diff testing habit
- [Three things we haven't figured out](https://runplan.app/blog/three-things-we-havent-figured-out) — the honest open problems

## Contributing

Issues and disagreements are welcome — especially methodology disagreements
("this taper is wrong because…") with a source. One rule for PRs: the
determinism contract holds. A refactor must leave the rendered catalog
unchanged. A behavior change should include the catalog diff in the PR —
that diff is how we review it.

## License

MIT. See [LICENSE](LICENSE).
