# Architecture

Reflects what exists today: the domain model and exercise catalog. Sections
describing later layers are marked as planned — they are design intent, not code.

## The one decision everything else follows from

**The brains are platform-agnostic; the UI is a shell.**

`BodVodCore` imports nothing but `Foundation`. No SwiftUI, no SwiftData, no
HealthKit, no UIKit. Every decision about what you should lift, how heavy, and
whether you have recovered will live there.

Two reasons:

1. **It is verifiable immediately.** Xcode is not installed on the development
   machine, so there is no iOS SDK and no simulator. A design that put the
   recovery model inside a SwiftUI view would be unwritable and untestable until
   that was fixed. Instead the whole package compiles and runs today via
   `swift build`.
2. **It keeps the security surface small.** The code that will touch secrets is a
   separate module small enough to read in one sitting. The engine cannot leak
   data because it has no way to send any.

The cost is real: the SwiftUI layer will need view models that translate engine
types into observable state, rather than binding straight to persistence. That is
an acceptable price for a testable core.

## Module boundaries

```
BodVodCore ──────────► nothing (Foundation only)
BodVodSecurity ──────► BodVodCore (namespace only so far)
BodVodTestRunner ────► both
```

Dependencies point one way. `BodVodCore` never learns about crypto or UI.

## Model

Plain `Codable`, `Sendable` structs and enums. No behaviour beyond derived
properties. Deliberately *not* reference types or `@Model` classes: the engine
will be full of pure functions over training history, and value semantics mean a
generator can never accidentally mutate your log.

Types: `Muscle`, `Equipment`, `MovementPattern`, `Exercise`, `SetRecord`,
`ExerciseEntry`, `WorkoutSession`, `UserProfile`, `PersonalRecord`, plus `Mass`
and `LoadStyle` in `Units.swift`.

### Muscle granularity

21 muscles. The rule for splitting: each case must be something you can
meaningfully bias training toward through exercise selection.

Upper chest is separate from chest, and all three deltoid heads are separate,
because those respond to genuinely different movements and are the ones that end
up lagging. Individual triceps heads are *not* split — that would create volume
targets you cannot steer, adding noise without adding control.

### Why fields are derived rather than authored

`Exercise` hand-tags only what genuinely varies: name, pattern, mechanics, load
style, required equipment, muscle contributions, skill, cues.

Systemic cost, stimulus-to-fatigue ratio, joint stress, default rest, and suitable
rep range are **derived** from pattern + mechanics + load style, with optional
per-exercise overrides.

Hand-tagging five more axes across 177 exercises would have guaranteed
inconsistency — two barbell hinges would end up with different joint-stress
numbers for no reason. Deriving them means every barbell hinge is treated alike
unless there is a stated reason not to, and the reason appears in the JSON as an
explicit override.

### Effective set credit

A muscle contribution carries a `fraction` (0–1) and a `role`
(primary / secondary / stabiliser). A bench press credits chest 1.0, front delts
0.5, triceps 0.5, and abs 0.3 as a stabiliser.

Stabilisers accrue fatigue but earn **zero** growth credit. Bracing your trunk
under a heavy bar is tiring and belongs in the fatigue model; it is not ab
training and must not count toward weekly ab volume.

This convention exists so weekly volume stays comparable to the published
MEV/MAV/MRV landmarks, which are quoted in *direct* sets. Counting a bench press
as a full set of triceps work would systematically overstate arm volume and cause
the generator to under-prescribe arm work.

### Equipment as a requirement set

`Exercise.equipment` is a `Set<Equipment>`, not a single category. A barbell bench
press needs `[barbell, flat_bench]`, and an exercise is only offered when the user
has *all* of it. Coarse equipment buckets get exactly the barbell-but-no-bench
case wrong.

### Units

All weights are stored in **kilograms**, always. Unit preference is applied at
display time only.

Storing whatever the user last typed is how trackers end up with corrupt
histories: change the setting once and every past number silently means something
different. `LoadStyle` additionally records whether a weight is per-hand, whether
bodyweight must be added in, and whether a numeric weight is meaningful at all —
so a paired dumbbell press, a weighted pull-up, and a plank are each interpreted
correctly rather than compared as bare numbers.

## Catalog

`ExerciseCatalog` indexes exercises by id and provides lookup, search, equipment
filtering, and coverage analysis. The library lives in
`Catalog/Resources/catalog-*.json`, loaded once via `Bundle.module`.

JSON rather than Swift literals because: a few hundred exercises as source would
slow every compile, JSON diffs are readable when a muscle weighting is corrected,
and the same decoder will handle custom exercises and imported files.

`validate()` checks the data mechanically — unique ids, valid muscle references,
primary muscles credited at least 0.5, load style agreeing with equipment,
isolation exercises not claiming to train five muscles. Hand-authored training
data fails *silently*: a muscle credited 0.1 instead of 1.0 produces no crash,
just months of subtly wrong workouts.

Loading returns a `CatalogLoadResult` carrying any failure reason rather than
trapping or silently returning an empty list. An app that launches with no
exercises and no explanation is far worse to debug than one that can say why.

## Testing

`swift test` cannot run — the Command Line Tools toolchain ships neither `XCTest`
nor `swift-testing`. Tests run through `BodVodTestRunner`, an executable with an
assert harness.

The harness is itself tested, including that its float comparison rejects `NaN`
and infinity. A naive `abs(a - b) > tolerance` check silently *passes* `NaN`,
because NaN compares false against everything — and a NaN strength estimate or
fatigue value is exactly the class of bug worth catching.

Suites are registered explicitly in `Suites/AllSuites.swift` rather than
auto-discovered, so a suite cannot silently stop running.

Coverage tests assert that every muscle is directly trainable in a full gym, and
that a bodyweight-only user still has options in every region. These are not
box-ticking: the second one immediately caught that every back exercise required a
bar, rack, or machine, leaving a no-equipment user with no back work at all.

## Planned

Not written yet. Recorded here so the intent is not lost.

- **Strength** — e1RM estimation blending Epley, Brzycki, and Lombardi, with a
  confidence band, since the formulas diverge above roughly 12 reps. Plate maths
  solved by bounded exhaustive search rather than greedy heaviest-first, because
  greedy strands itself with a limited plate set; arithmetic in whole grams,
  because 1.25 kg has no exact binary representation.
- **Recovery** — three fatigue axes decaying independently: per-muscle (half-life
  scaled by muscle size), systemic, and per-joint on a slower curve. The third
  axis is what catches "my chest feels fine but my shoulders ache after six weeks
  of pressing", which a purely per-muscle model cannot see.
- **Generator** — scores candidates on volume deficit, freshness, equipment,
  pattern balance, staleness, and stimulus-to-fatigue, then selects under a time
  budget, emitting a human-readable rationale per pick.
- **Persistence** — a `WorkoutStore` protocol with an in-memory implementation for
  tests and hand-rolled SQLite for real use. Deliberately not SwiftData, whose
  macros would make the core un-compilable without Xcode, and not CloudKit, which
  would mean data leaving the device.

### On the training numbers

Recovery half-lives and volume landmarks are population-level estimates from the
hypertrophy literature — the 48–72 hour "trained-muscle-is-recovered" heuristic,
and Renaissance-Periodization-style volume landmarks. They are **not**
measurements of any individual.

Between-person variation in recovery is large, which is why they will be exposed
as tunable settings rather than hard-coded, and why session RPE is collected on
`WorkoutSession` — so the model can be checked against reported experience rather
than assumed correct.

A defensible starting point, not medical advice.
