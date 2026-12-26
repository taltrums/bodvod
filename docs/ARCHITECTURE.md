# Architecture

Reflects what exists today: the domain model, exercise catalog, strength maths,
recovery model, progression engine, personal records, persistence, and the SwiftUI
layer. Sections describing later layers are marked as planned — they are design
intent, not code.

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
BodVodSecurity ──────► BodVodCore                    (namespace only so far)
BodVodStore ─────────► BodVodCore  + libsqlite3
BodVodUI ────────────► BodVodCore  + SwiftUI
BodVodDemo ──────────► BodVodUI, BodVodCore, BodVodStore
BodVodTestRunner ────► BodVodCore, BodVodSecurity, BodVodStore
```

Dependencies point one way. `BodVodCore` never learns about crypto, storage, or UI.

Each external dependency is quarantined in exactly one target: SwiftUI in `BodVodUI`,
`libsqlite3` in `BodVodStore`, platform crypto in `BodVodSecurity`. That is what
keeps Core compilable and testable with nothing but the Command Line Tools — and
why the whole suite runs with no Xcode installed.

Note what is *absent*: `BodVodUI` does not depend on `BodVodStore`. The UI knows
only the `WorkoutStore` protocol, and `BodVodDemo` — the app host — picks the
concrete implementation. Swapping storage touches one file.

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

Hand-tagging five more axes across 193 exercises would have guaranteed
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

## Strength

`Strength/OneRepMax.swift` blends Epley, Brzycki, and Lombardi rather than
picking one. Below roughly 6 reps they agree within a percent or two; by 15 they
can differ by 10%, and reporting a single number there would be false precision.
So `StrengthEstimate` carries the blend, a confidence band, *and* what each
formula said — the UI can show its working, which is the difference between a
number you shrug at and one you can argue with.

Two guards that matter more than they look:

- **A single rep is the max, not an estimate of it.** Plain Epley returns 1.033×
  at one rep, so an unguarded implementation reports a max 3% above a weight you
  demonstrably lifted.
- **Every entry point returns `Optional` and rejects non-finite results.** Above
  30 reps the formulas are extrapolating past their evidence, and Brzycki's
  denominator reaches zero at 37 and goes negative after. A NaN or negative
  estimate would propagate silently into personal records and prescribed loads.

`totalLoadKg` is where most trackers quietly go wrong: `SetRecord.weightKg`
means different things per `LoadStyle` — per hand for a dumbbell pair, *added*
load for a weighted pull-up. Every caller goes through it, so a +20 kg pull-up is
treated as the ~100 kg lift it is.

Reps in reserve are added to reps before estimating, since 8 with 2 left is the
same evidence as 10 to failure. When RIR is absent, 0 is assumed — the opposite
of `SetRecord.effort`'s assumption of 2. The asymmetry is deliberate: for fatigue,
guessing mid-range is right; for a number that will load a bar, guessing low is
safe and guessing high puts you under a weight you cannot lift.

`Strength/PlateMath.swift` solves loading by **bounded exhaustive search** in
integer milligrams.

Exhaustive rather than greedy heaviest-first because greedy strands itself: asked
for 30 kg per side from one 25, one 20, and two 10s, it takes the 25 and is stuck
5 kg short, while 20 + 10 lands exactly. Any fix to greedy is backtracking
wearing a hat. The space is small — the standard metric set is ~2,400
combinations — and depth-first search with suffix-sum pruning visits a fraction.

Integer arithmetic because 1.25 kg has no exact binary representation, and a
float plate sum compared against a float target fails unpredictably. Milligrams
rather than grams because imperial plates are stored in kilograms: 45 lb is
20.41165665 kg, which is not a whole number of grams.

The solver **never overshoots**, for the reason already stated in `Units.swift`:
coming in one increment light costs you almost nothing, coming in heavy can cost
you the set. A target under the bar's own weight yields the bare bar, because
that *is* the answer.

## Recovery

Three axes decaying independently, in `Recovery/FatigueModel.swift`. One number
cannot represent them:

| Axis | Explains | Default half-life |
|---|---|---|
| Per-muscle | why you should not squat again tomorrow | 18–30 h by muscle size |
| Systemic | why a day of heavy squats and pulls leaves you unable to do *anything* well | 36 h |
| Per-joint | why your shoulders ache after six weeks of productive pressing | 60 h |

The third axis is the one purely per-muscle models cannot see, and it is the
failure mode of every tracker that only heat-maps muscles.

Decay is exponential — half-life, not a linear "recovered after 48 h" rule, which
produces a cliff edge where a muscle is fully fatigued one hour and fresh the
next. `decayed` returns 0 rather than a NaN for nonsense inputs, because a NaN
here would poison every readiness figure in the app.

Fatigue **saturates**: `1 − e^(−load/8)`. Ten hard sets is not "ten units" of
fatigue on a 0…1 scale, and linear accumulation would peg every axis at 1.0 after
one session and leave it there.

Per-set cost multiplies two deliberately distinct factors. `SetRecord.effort` is
proximity to failure, from RIR. Intensity is load relative to max, inferred from
rep count via `OneRepMax.intensityFraction`. They come apart — a triple with 3 in
reserve is heavy but easy, a set of 20 to failure is light but brutal — and a
model using only one mis-prices both. Intensity is floored at 0.5 so high-rep
work does not look free.

Per-muscle fatigue uses `fatigueCredit`, which unlike `setCredit` **includes
stabilisers**. Bracing your trunk under a heavy bar is tiring even though it
builds nothing, and the invariant that a stabiliser accrues fatigue while earning
zero volume credit is asserted directly in the test suite.

`Recovery/VolumeLandmarks.swift` holds MEV/MAV/MRV per muscle size, multiplied by
`ExperienceLevel.volumeScale` so one table serves all three training ages.
Accumulation counts *effective* sets via `setCredit`, keeping totals comparable
to the published landmarks, which are quoted in direct sets. Sets referencing an
exercise the catalog does not know are skipped rather than guessed at — a deleted
custom exercise must not silently become volume for the wrong muscle.

### Sleep, lifestyle, and readiness

The optional lifestyle log stores the most recent 400 daily entries in
`UserProfile`, including habit answers, custom labels, notes, and manually
entered sleep times. The profile travels in exports and encrypted backups.

With Apple Health enabled, `HealthReader` reads sleep shared by a watch or
another app. `SleepNight` groups sleep by wake day and counts overlapping
periods once. `LifestyleHistory` covers 30 wake days. A manual sleep entry
replaces that night's duration and hides the watch stages and overnight HRV
that belonged to the original recording.

Each day's habits pair with the following night's sleep and HRV and the next
day's resting heart rate and check-in. `HabitComparison` skips unanswered days
and missing measurements. It shows averages once each group has at least five
measurements for the selected metric. Apple Health readings and comparisons
stay in memory.

`ReadinessReport` asks one optional question with five possible answers each
day. Your answer takes priority over the suggestion from sleep, HRV and resting
heart rate (`HealthSnapshot.readiness`). Sleep times you enter can also inform
that day's suggestion, even with Apple Health off. Until you check in, the
suggestion's fatigue effect applies at half strength. When it suggests a rough
day, the prescription also removes one or two working sets per exercise and
leaves one more rep in reserve. Under five hours of
recorded sleep, Today offers a rest day, with the lighter workout still available by
choice. Workouts from other apps count toward recovery (`OutsideWorkoutKind`), and so
does a day with at least 5,000 more steps than usual, as a little extra calf and thigh
load (`HealthSnapshot.extraWalking`). These
readings are handed to the engine as plain values; `BodVodCore` still imports no
HealthKit. A poor report multiplies accumulated fatigue by up to 1.6 before saturation
— applied before rather than after, so the result stays inside 0…1 by construction
and a bad morning cannot push an already-saturated axis past 1.

The range is deliberately narrow, because a self-report is noisy and one bad morning
should shade the plan rather than rewrite it. A rough or wrecked self-report, or a
rough Health inference before check-in, changes the prescription directly: one or two
fewer working sets per exercise (at least one kept) and **one more rep in reserve on
every set**, so each set is easier as well as there being fewer of them. Fewer sets
alone still asked for the same distance from failure on a morning you said you felt
rough. **Declaring a rest day is separate**, and
the generator honours it outright instead of scoring around it — a generator that
answered "here are eight exercises anyway" would be ignoring the one explicit
instruction it was given.

Without a report, manual sleep entry, or usable same-day Health reading, the
multiplier defaults to 1.0.

One question rather than a wellness questionnaire, because eight sliders get filled in
honestly for a week and then ignored — and the model would keep consuming stale input
while trusting it, which is worse than not asking.

`Recovery/RecoveryProfile.swift` makes all of it per-user, and
`recalibrated(comparing:rate:)` moves the recovery scale toward reported session
RPE: if the model says you are fresh and you keep reporting 9s, the model is
wrong about you. Deliberately gradual, requires at least three samples, and stays
clamped to 0.5–2.0 — one session logged while ill must not be able to wreck it.

## Progression

`Progression/ProgressionEngine.swift` is **double progression, autoregulated by
reps in reserve.** Reps climb through the range at a fixed load; reaching the top
of the range *with reps to spare* earns load, and reps reset to the bottom.

The RIR condition is what makes it autoregulation rather than a spreadsheet.
Hitting 12 reps with 3 left and hitting 12 with nothing left are different
outcomes, and a program that treats them alike either stalls you or buries you.
This is what `SetRecord.rir` was collected for.

The decision table, in priority order:

| Last session | Next prescription |
|---|---|
| Deload triggered | lighter and shorter, overriding everything below |
| Under the rep range | load down by 2× the progression rate |
| Top of range, RIR ≥ target | load up, reps reset to range bottom |
| Top of range, RIR < target | repeat it |
| In range, RIR ≥ target + 0.5 | add a rep |
| Otherwise | repeat it |

The **weakest set is the binding constraint**, not the top set: finishing 12, 12,
6 is not finishing the range, and rewarding the best set is how people stall.

Users who never log RIR still progress. Unrecorded RIR is assumed on target,
which is enough to earn load at the top of the range but not enough to earn an
early rep — that needs a real margin of headroom.

Two rules the engine will not break:

- **Never prescribe a weight that cannot be loaded.** Every load goes through
  `PlateMath.nearestLoadable`, and the test suite asserts that snapping any
  prescription is a no-op.
- **Never silently prescribe no change.** When the earned increase is smaller than
  the smallest achievable jump — an advanced lifter has earned 1.25%, which on a
  40 kg lift is 0.5 kg against a 2.5 kg minimum plate jump — taking the jump
  anyway is a 6% increase, which stalls someone in three weeks. The engine reports
  `incrementTooCoarse` and advances reps instead, letting the next cycle earn the
  plate. Running out of plates or dumbbells is reported as `atEquipmentCeiling`
  rather than silently holding.

A weight-tracked lift logged at zero load is treated as *no usable history* rather
than progressed from. Carrying the zero forward would prescribe 0 kg, which reads
as "lift nothing".

Bodyweight, band, and timed work progress on reps alone and are allowed past the
nominal rep range: there is no plate to add once you can do 20 push-ups.

`Progression/Deload.swift` is the only thing in the engine that can say no — every
other rule points upward. Two independent triggers, because the failure modes are
independent: systemic fatigue past 0.75, or a *primary* muscle past MRV. Primaries
only, because a bench press burying the front delts is a reason to stop doing
lateral raises, not a reason to stop benching. Load is cut modestly and volume
heavily, which is the well-supported way round — intensity preserves the training
effect, volume is what drives the fatigue.

`ProgressionReason` is a structured enum with an `explanation`, not a prose
string, so the UI can branch on it and the rationale lives in one place.

**Rest after a hard set.** `Progression/RestAdvice.swift`: when a set is logged closer
to failure than its target RIR, the rest timer runs 10% longer per rep under the
target, capped at 30% and rounded to 5 seconds. It never runs shorter for an easy set —
rest is cheap next to a failed set, and an easy set is a sign the load should go up
next time, not that the next set should be rushed. The target is the goal's, plus the
extra rep a rough day adds.

## The UI layer

`BodVodUI` is the "shell" this document's opening decision anticipated. It is the
**only** target that imports SwiftUI; `BodVodCore` still imports nothing but
`Foundation`, and the dependency points one way.

`BodVodDemo` is a macOS host for it. Xcode is not installed, so there is no iOS
SDK and no simulator — but SwiftUI compiles fine against the Command Line Tools
macOS SDK, so `make app` puts the real views on screen today. `BodVodUI` uses no
UIKit and no iOS-only modifiers, so the same views build for iOS unchanged once an
app target exists. SwiftPM cannot produce an iOS `.app` bundle, which is the one
thing that genuinely still needs Xcode.

`AppModel` is the translation layer: the engine returns plain values and knows
nothing about observation, so something has to hold the inputs and recompute the
derived views. It recomputes **wholesale** on any input change rather than
invalidating selectively — the engine is pure functions over a few dozen sessions,
so it is cheap, and wholesale means there is no cache-invalidation bug to have.

### Every number explains itself

Each metric on screen has an ⓘ beside it (`BodVodUI/MetricInfo.swift`), and Settings →
How BodVod works lists all of them. The explanations live in
`BodVodCore/Guide/InfoLibrary.swift` rather than the UI, and are **built from the
engine's own constants and the user's profile** — the deload threshold is
`Deload.systemicFatigueThreshold`, the landmarks are the ones for your experience level,
the half-lives are at your recovery scale. A help screen that says "halves every 36
hours" while the model uses 30 would teach people to trust a number they cannot check,
so `Suites/InfoSuite.swift` fails if an explanation stops quoting the engine, or if a
topic is missing from the guide.

One ⓘ per card, not per line: the progression explanation on each exercise card links
on to RIR, rest, loading, and the estimated max, rather than scattering five icons
across every card.

### The first-launch introduction

Welcome offers Quick Start with your age, gender, bodyweight, goal, equipment and time, a backup restore, and
a guided setup. Age, gender and bodyweight are required in both, with "Prefer not to say" for gender. Guided setup covers
logging, backups and the recovery key, and the app lock. The introduction waits
until the app is unlocked.

### Why the recovery screen is a grid, not a body

An anatomical silhouette would look better and lie more. It implies a spatial
precision the model does not have — the model knows "lats", not where your lats
are — and there is nowhere on a body outline to honestly put *systemic* fatigue,
which is one of the three axes. The grid states exactly what is known.

### Building your own session

The generated plan is a suggestion, not an instruction, so "build my own" sits beside
"start this workout" rather than in a menu. An empty session opens with
`SessionOrigin.freestyle`, and exercises are added from a searchable picker filtered by
`UserProfile.permits` — so it can only offer things your equipment, injuries, and
experience allow.

Added exercises arrive **already calibrated**: sets, reps, and load come from
`ProgressionEngine`, the same prescription the generator would have produced. Choosing
your own session should mean choosing the movements, not re-deriving your working weight
from memory.

Removing an exercise is refused once any of its sets are logged. Silently discarding
completed sets is data loss, so they have to be un-ticked first and the decision made
explicitly.

The origin distinction is not cosmetic. `WorkoutSession.origin` exists so it can
eventually be answered whether generated sessions produce better results *for you* than
the ones you write yourself — recording a hand-built session as `.generated` would make
that question unanswerable. It survives export, and the engine otherwise treats both
identically: freestyle work counts toward volume, fatigue, and records like anything
else.

### In the gym: swaps, supersets, warm-ups, rest alerts

**Swapping an exercise** (`Generator/ExerciseAlternatives.swift`) ranks stand-ins by how
alike they are — the cosine of the two exercises' set-credit profiles, plus a little for
the same movement pattern — not by the generator's full score: a swap should replace
*this* exercise, not re-plan the session around whatever is most owed. Only exercises the
profile permits that share a main muscle are offered. `WorkoutSession.swapEntry` never
loses logged work: an exercise with sets done keeps them and the replacement follows it
with the sets still to do.

**Supersets** use `ExerciseEntry.supersetGroup`, which has been in the model since the
start. The one question the screen needs answered — after this set, rest or go straight
on? — is `WorkoutSession.nextInSuperset(after:)`: the next exercise in the group that is
*behind on sets* and has one to do, otherwise rest. Counting sets rather than following a
fixed order is what copes with partners of unequal length. Routines do not keep supersets
yet: `TemplateItem` has no group.

**Warm-ups** (`Model/WarmUp.swift`) go on compound lifts heavy enough to need them
(thresholds per load style), only when nothing earlier in the session has worked the
lift's main muscles, and in weights the equipment can make. They are `SetKind.warmup`, so
they change nothing the engine measures: volume, fatigue, and records already skip them.
`UserProfile.warmUpSets` switches them off.

**Rest alerts** (`BodVodUI/RestAlerts.swift`) are one local notification, scheduled when a
rest starts and withdrawn when it is skipped or replaced or the workout ends. A rest
skipped while the alert is still being set up is caught by checking again once scheduling
finishes. iOS keeps a foreground app's notifications to itself, so in the app the timer
card and a haptic do the job instead.

**A past workout** is a hand-built session whose clock is when it happened
(`AppModel.workoutClock`): prescriptions come from history before that instant, sets are
stamped then, and it ends `pastWorkoutMinutes` later. No rest timer, and no warm-ups —
it is writing down what was done.

**The clock.** `AppModel.asOf` is the instant everything is computed as of. On the phone
it used to be fixed at launch, so an app left suspended for days dated every workout at
the launch and thought no time had passed. Now the phone's model follows the wall clock
(`followsWallClock`): starting, logging, and finishing use the real time, finishing
moves `asOf` up to the end of the workout, and coming back to the app moves it when an
hour has passed or the day has changed — not on every return, since moving it rebuilds
the plan and would throw away on-device personalization after a glance at another app.
The macOS demo keeps the fixed instant its sample history is laid out around.

**An empty log to start.** Only the demo seeds sample history (`seedsSampleHistory`).
On the phone a new person starts with nothing: records, recovery, weekly volume, the
Progress charts, and the loads the plan suggests are all worked out from the log, and
six weeks of workouts nobody did would make every one of them wrong. The engine was
built for the cold start — a never-logged lift is marked "First time" and calibrated
from the first set — so there is nothing to fake. Deleting every workout from Settings
asks first, and on the phone starts empty again rather than reseeding.

### Saved routines

`WorkoutTemplate` — "my push day", reusable. `SessionOrigin.template(templateID:)` had
been in the model since M1 waiting for it.

**A template stores the shape, never the loads.** That is the whole design. Freezing
weights in would mean a routine written in January still prescribing January's numbers
in June, quietly capping progress at whatever you could lift when you wrote it — and
progressive overload is the point of the app. So a template records which exercises, in
what order, for how many sets, and `ProgressionEngine` supplies the load fresh on every
use. The consequence is intended: **the same routine gets harder on its own.**

The template's stored rep target is a *fallback*, used only when an exercise has no
history and the engine therefore declines to prescribe a load at all.

Capturing a session records what was **performed**, not what was prescribed — save a
workout where you dropped the fifth set and the routine says four sets, because that is
what you are choosing to repeat.

Routines rot: equipment gets sold, muscles get injured, custom exercises get deleted.
Unavailable items are **skipped rather than forced**, `order` is renumbered densely so
no gap is left, and the UI counts them up front — "2 of 5 unavailable right now" — rather
than silently handing back a shorter workout than the name implies.

Stored as one JSON array under a single `settings` key rather than in a table of their
own. Same reasoning as sessions-as-payloads and stronger: templates number in the
handful, are always read wholesale, and enable no new query — so a table would buy a
schema migration and nothing else. The moment one needs to ask "which routines use the
deadlift", that is when to promote them.

### History and corrections

`BodVodUI/HistoryView.swift`. The Workout tab lists recent sessions and Today links to
the full history, a month at a time (`WorkoutHistory` in Core). A session can be
corrected — reps, weight, and RIR typed rather than stepped, sets and exercises removed,
the session RPE changed or cleared — or deleted, or saved as a routine.

**Corrections are complete because nothing downstream is stored.** Records, fatigue,
weekly volume, and the next prescription are all recomputed from the log, so replacing
one session is the whole of fixing everything a mis-logged set touched: the record it
wrongly earned disappears on the recompute. `HistorySuite` checks exactly that.

Editing works on a **draft** and saves the whole session once (`AppModel.saveEdits`), so
a half-made change never reaches the store and Cancel leaves nothing behind. A session
edited down to nothing is deleted, the same rule finishing a workout applies. The edits
themselves (`Model/SessionEditing.swift`) are plain mutations on `WorkoutSession`, in
Core, so their clamping is testable without a UI.

Numbers are typed into text fields checked on every keystroke (`NumberEntry` in Core
accepts a comma or a point and refuses "1e3", "inf", and the like) rather than
formatted-value fields, which commit only when editing ends — and whether that lands
before or after a tap on Save is not something to depend on.

### Settings the log cannot supply

`BodVodUI/ProfileSettings.swift`. Bodyweight, equipment, injuries, and priorities are the
inputs no amount of logging reveals. The rules live in Core (`Model/ProfileEditing.swift`,
`Model/EquipmentPreset.swift`) so they are tested: a ruled-out muscle cannot also be a
priority, "no equipment" is always available, a bodyweight must be between 25 and 350
kg, and switching gear back on restores the plates and dumbbell steps a bodyweight-only
setup had cleared — in pounds for someone who trains in pounds.

A muscle ruled out for an injury removes every exercise that works it as a primary or
secondary mover — Front Delts takes every press with it, which Settings says up front —
and leaves the weekly volume targets, so neither the generator nor the Today and Volume
screens ask for it. "Never suggest this" is on every plan card and form guide as well as
in Settings; those edits apply synchronously and save on their own, since no Settings
screen is there to save them.

Priority muscles aim for MAV where every other muscle aims for its minimum
(`VolumeAccounting.targetSets`). Under the minimum a priority's shortfall is more urgent
(`WorkoutGenerator.priorityDeficitSaturationSets`, `priorityDeficitMultiplier`); past
it, it keeps a pull of its own, `priorityTargetWeight`, that eases to nothing at MAV.
The explanation quotes those numbers, and the Volume screen shows how far a priority
still is from MAV.

### Planning when you train

`Schedule/TrainingSchedule.swift` and `Schedule/ScheduleReminders.swift` in Core;
`ScheduleView.swift`, `WeekStrip.swift`, `ScheduleNotifications.swift` and
`AppModel+Schedule.swift` in the UI. The schedule is your usual weekdays and time plus
the days that differ, kept on the profile. The calendar (Today → Schedule) shows past
days from the log and later ones from the plan. A planned day that passes with nothing
logged shows nothing: nothing is ever marked missed. The current week sits at the top of
Today with the same marks, so the plan is seen without opening anything, and today and
the days after it open the plan-a-day sheet in one tap.

**A usual time from when you actually start** (`Schedule/TimeSuggestion.swift`).
`UsualTimeSuggestion.habit` reads the first workout of each day over the last
`lookbackDays` (imported ones left out, since some files carry only a date) and finds the
widest run of starts within `windowMinutes` either side of each other. With at least
`minimumWorkouts` going back `minimumSpanDays`, and `minimumShare` of them in that run, its
median to the quarter hour is the habit. The usual week offers it as the usual time when
there is none, or when the one set is `minimumDifferenceMinutes` or more away: one tap
takes it, "Not now" keeps it away for `quietDaysAfterDismissal` days (this phone's,
like the reminder switches). Time pickers with nothing planned open at the habit too.
Counting, not a model, so the card can say what it rests on.

**Plans are dates and clock times, not instants.** `CalendarDay` and `ClockTime` are read
in the phone's time zone each time, so "Tuesday at 18:00" stays that through travel and
clock changes. Lead times are subtracted as elapsed time, so the meal reminder comes two
real hours before a session even on the night the clocks change.

**A notification can't check anything when it goes off, so everything is decided ahead
and decided again whenever something changes.** `ReminderPlanner` is pure: the schedule,
the switches, a calendar, and the days trained, rested and answered in; the reminders
that should be waiting out. A workout logged or started, a rest day, a plan moved, a
switch flipped, the app coming back, midnight, a time zone or clock change: each runs it
again, and `ScheduleNotificationCenter.sync` changes only what differs. It never removes
everything at once, which would take the rest alert with it, and it takes down
notifications already on screen that are no longer true. Requests are one-off calendar
triggers, `ReminderPlanner.windowDays` ahead and at most `maximumPending`, inside the 64
iOS keeps for an app.

Three reminders, each off until turned on:

- **The daily question**, on usual days, or every day with no usual week. Morning people
  are asked the evening before, everyone else that morning, and a question that would
  come less than `askMarginMinutes` before the session or its first reminder moves to the
  evening before. Never in the quiet hours, 22:00 to 06:00. "Not today" leaves the day
  free; it is not a rest day, so recovery doesn't change.
- **The meal reminder**, two hours before a session with a time, skipped when that falls
  in the quiet hours. No amounts and nothing about your body: a nudge, not advice.
- **Starts soon**, 30 minutes before, at whatever time was picked.

**Answering without opening the app.** `NotificationResponder`, the notification
centre's delegate, is set in the app's `init` so it is there when a tap is what launches
the app. It isn't tied to the main actor and needs nothing loaded: it queues the answer
in `UserDefaults` and fixes that day's reminders from what the notification carries, and
the app writes queued answers into the plan once `load()` has read the profile. Buttons
that answer in the background need the phone unlocked, so nobody can change the plan
from a locked phone. Nothing syncs before the first load, or over a saved profile
that couldn't be read, so a stand-in profile can never wipe the phone's reminders. After
`unansweredLimit` questions in a row go unanswered, Today offers to stop asking.

The old "Remind me to train" (`WorkoutReminderSchedule`) is carried over once: its days
become the usual week, and its time the question's.

### Charts

Three encodings, each picked from the data's job rather than by taste:

- **Per-muscle fatigue → sequential heatmap.** Magnitude, so one hue, five
  discrete steps. Binned rather than interpolated because neighbouring cells in a
  continuous gradient differ by an amount nobody can perceive. The ramp is
  validated in both modes for lightness monotonicity, adjacent-step separation,
  light-end contrast against the surface, and single-hue — light and dark are
  *selected* palettes, not an automatic flip, and the ramp direction inverts with
  the surface so more fatigue always means more ink.
- **Weekly volume → meter, not a bar chart.** The reader's job is "am I inside the
  limits", not "which muscle got the most sets". The MEV/MAV/MRV ticks are the
  point; the same bar without them is a number with nothing attached.
- **Week summary → stat tiles.** Four headline numbers are a KPI row, not a
  grouped bar chart of four bars.

The interface is **dark by default** — near-black planes, one blue accent. That is
not only taste: the dark values are validated against the actual near-black card
surface (`#0E1116`) rather than a generic grey, and on it all four status colours
clear 3:1, where two of them fall below that on the light surface. The light
palette is still validated and still works; removing one `preferredColorScheme`
line restores it.

The accent is reserved for **interaction** — selection, filters, tint — and never
encodes data. Keeping it off the data channel is what stops "the blue one" meaning
two different things on one screen, which matters here because the magnitude ramp
is also blue.

Status colour never carries meaning alone: every status mark ships with a symbol
*and* a word. The heatmap also has a table view, since a colour-encoded chart must
be readable without colour.

### Progress over time

`BodVodUI/ProgressScreen.swift`, fed by `BodVodCore/Trends/Trends.swift`. Like records,
nothing is stored: the strength lines, weekly counts, and bodyweight are worked out from
the log each time, so a corrected set corrects them — `ProgressSuite` checks it.

The forms follow the same rule as the rest of the app. Four headline numbers are stat
tiles; strength and bodyweight change over time, so each is a line; training per week is a
count per period, so columns, capped in width and rounded only at the data end. Every
chart is one series in `Theme.series` — a step of the fatigue ramp, validated against the
card surface in both modes and distinct from the accent, so a line never reads as a
control — which is why none has a legend: the heading names it. The latest value is
labelled at the end of each line and on the latest column, and a crosshair
(`chartXSelection`) reads out the rest. Each chart has a table view, so no value is only
reachable by hovering.

Strength is small multiples — one card per lift, the lifts logged most in the period
first — rather than one chart with a lift picker: a picker would be a filter inside a chart,
and the one range control above everything is the only filter the screen has.

### Finishing and sharing a workout

Saving a workout opens `WorkoutCompleteView`: the time, volume, sets, and records count
up, the records earned are listed, and the share looks are one tap away. It reads the
saved session `AppModel.finishWorkout` now returns, so what it shows is what History
will show.

Records there are the ones that beat something (`AppModel.celebratedRecords`). A lift's
first session sets every kind of record at once — nothing came before it — so a new
person's first workout would otherwise announce dozens; those stay all-time bests,
listed in History and on Today, but the finish screen, the share card, and the badges
while you log leave them out (`RecordDetector.exercisesWithHistory`), and the finish
screen says how many lifts were done for the first time instead.

What a share says is decided once, in `BodVodCore/Sharing/ShareSummary.swift` — working
sets only, the first five lifts with each one's best set and share of the volume, the
three most-worked muscles, the records — so every look, and the video made from one,
tells the same story, and `ShareSuite` checks it. It carries workout facts only: no
bodyweight, readiness, or notes, because a share leaves the phone.

`WorkoutShareCard` draws four looks at story size, 360 × 640 points, always in the dark
palette so a card looks the same wherever it lands. Every look takes a `progress`, 0 to
1: `ShareAnimation` eases it out over 1.4 s, and the numbers count up and the volume
bars grow with it. The preview drives it from a `TimelineView`; the video drives it
frame by frame. One curve for both, so the video moves exactly as the preview did.

`ShareExport` turns a card into what gets sent. A still is `ImageRenderer` at 3×, 1080 ×
1920. The story video (`StoryVideo`: four seconds at 30 fps — the count-up, then a hold
long enough to read) renders each frame and writes H.264 with `AVAssetWriter`; frames
after the count-up are identical, so the last is drawn once and reused. The sticker keeps
its transparency and goes on the clipboard, to paste onto an Instagram story; there is
no direct Instagram hand-off, because that needs an app registered with Meta. Your own
video — filmed with `CameraPicker` or picked with `PhotosPicker` — gets the sticker laid
over its lower part with `AVVideoCompositionCoreAnimationTool`, sound kept, capped at a
minute; the clip's rotation is recomputed from its frame rather than trusted, and the
output is standard dynamic range. Every file gets a folder of its own under one
temporary folder, so a file already handed to the share sheet is never overwritten;
the folder is emptied when a new share begins, and leaves only through the share sheet.
An export still running when the screen closes is cancelled: its task lives in a
reference held in the screen's state, released only when the screen goes for good —
not when the camera covers it.

## Persistence

`WorkoutStore` is a protocol in `BodVodCore`, with `InMemoryWorkoutStore` beside it
for tests. The SQLite driver lives in a **separate target**, `BodVodStore`, for the
same reason `BodVodSecurity` is separate: Core imports nothing but `Foundation`, and
linking a C library into it would end that. Only `BodVodStore` links `sqlite3`.

Hand-rolled SQLite, not SwiftData — whose macros would make the core un-compilable
without Xcode — and not CloudKit, which would mean data leaving the device. SQLite
ships with the OS, so there is still no third-party dependency to audit.

The workout in progress is not in the database. It lives in `AppModel.activeSession`
and, from the moment it starts, in one JSON file beside the database
(`WorkoutDraft`, written by `FileWorkoutDraftStore` a quarter of a second after each
change and on the way out of the app), so iOS quitting the app mid-workout loses
nothing: the next launch reads the file back into `activeSession`, rest timer and
all. A file rather than a table because a workout in progress is not history yet:
nothing that reads history has to filter it out, there is no schema change, and a
draft that cannot be read is dropped without touching the log.

Only you end a workout. However long it was left, it comes back as it was; after more
than six hours (`WorkoutDraft.longBreak`) the workout screen asks "Still going?",
with Carry on or Save as it was, which ends it at its last logged set so yesterday's
workout does not last until today. Finishing saves to history first and clears the
draft second. If saving to history fails, nothing is closed: the workout stays open
with every set, the finish panel says so and offers to try again, and because a
session is saved by its id a retry replaces rather than adds.

`BodVodUI` depends on the protocol only, never on `BodVodStore`. The app host picks
the concrete store, so swapping it later touches one file.

### Sessions are JSON payloads with their dates lifted out

Not a normalised sessions/entries/sets schema, deliberately:

- **The engine always consumes whole sessions.** `FatigueModel`,
  `VolumeAccounting`, and `ProgressionEngine` each walk the complete list, so there
  is no query a normalised schema would enable and this one does not.
- **The JSON shape is already the export format**, already schema-versioned, and
  already covered by round-trip tests. Normalising means a second encoding of the
  same model, kept in step by hand.
- **`started_at` and `ended_at` are still real indexed columns**, so date-range
  queries are real queries rather than a full scan and filter.

The moment a feature needs to query *inside* a session — "every set above 90% of
estimated max" — is the moment to normalise, and the payload can migrate into tables
then.

Two schema versions exist and move independently: `PRAGMA user_version` versions the
*database layout*, `BodVod.schemaVersion` versions the *encoded model*. Adding a
table is not a change to the payload format. A file from a newer layout is **refused**
rather than half-read.

WAL journalling and `synchronous=FULL`: a training log is written a few times a
minute at most, so there is nothing to gain by risking the last write, and a crash
mid-write must not cost months of history.

The raw `sqlite3` handle is owned by a small `SQLiteHandle` class rather than held
directly by the actor. An actor's `deinit` is nonisolated and cannot touch
non-Sendable isolated state — which a bare `OpaquePointer?` is — so without an owner
the actor could not close its own database.

## Personal records

`Records/RecordDetector.swift`. Four kinds, because "personal record" is ambiguous
and the ambiguity hides progress: adding a rep at the same weight *is* progress even
though the weight did not move, and grinding out a heavier single while your
estimated max falls is getting worse at a flattering number.

**Records are derived, never stored.** They are a pure function of the logged sets,
so a saved copy is a cache that can disagree with the log it came from — and a PR
list contradicting your own history is worse than no PR list. Fixing a mis-logged set
correspondingly un-sets any record it wrongly earned, which a stored table would get
wrong. The cost is that `PersonalRecord.id` is a fresh `UUID` on every pass, so
`slotID` exists as a stable key for diffing lists.

Rep records are keyed **per weight**: a rep record at 80 kg says nothing about one at
100 kg, so they are separate slots rather than one competing number.

Weight-based kinds use the **logged** `weightKg`, not the interpreted total load — a
record is something you recognise and repeat, and "30 kg dumbbells" or "+40 kg
pull-up" is what you would say out loud. Estimated 1RM is the exception: it goes
through `OneRepMax`, which interprets per-hand and bodyweight load properly, because
a strength estimate has to be comparable across exercises.

Three rules the detector will not break:

- **Matching is not beating.** `isBeaten(by:)` requires strictly greater, so
  equalling your best reports nothing.
- **Ties keep the earliest date.** You set that record the first time you did it, not
  the last time you matched it.
- **A session is never compared against itself.** Include it in its own baseline and
  every set ties with itself, so nothing is ever a record — a bug with a test of its
  own.

Detection runs **live** during a workout, not at the end: a PR only feels like one in
the moment the set goes down.

## Generator

`Generator/WorkoutGenerator.swift`. Six weighted axes — volume deficit (0.36),
freshness (0.24), pattern balance (0.14), goal fit (0.12), novelty (0.08), efficiency
(0.06) — summing to 1.0 so the total stays a fraction. Equipment, exclusions,
injuries, and skill are hard filters via `UserProfile.permits`, not scores.

**Selection is driven by what you have done, not by your goal.** Four of the six axes
read your logged history, so roughly 80% of the decision is your training log. The
goal only *colours* it, via `goalFit`.

**Greedy, with the state updated after every pick.** Score all candidates, take the
best, then decrement the volume owed to the muscles it trains and record its pattern,
so the next pick is scored against a world where the first already happened. Scoring
once and taking the top five hands you five exercises for the same lagging muscle.

**Spread across the week.** Each muscle's weekly shortfall is shared out over the
sessions you train (`UserProfile.daysPerWeek`, up to three): a session covers a
muscle's share — the weekly minimum divided by that spread, in whole sets, at least
one, never more than is owed — and the muscle then stops attracting picks for the
day, while urgency still ranks by the whole week. Once every share the candidates can
reach is covered, the rest of the week's shortfall is fair game with whatever time is
left, which is what lets a narrow focus like Chest keep going past its share. The
notes and `unmetDeficits` still report the **week**, not today. Before this, every
session tried to pay off the whole weekly minimum at once: a muscle got a week's work
in one session and was then covered for seven days, so it was effectively trained once
a week — and `daysPerWeek` was stored but never read.

Four things the tests forced, each a real design error caught by running it:

- **The deficit axis sums across muscles rather than averaging.** An average scores
  how *urgent* an exercise's muscles are; a sum scores how much owed volume it
  actually retires. Averaging looked right and produced an eight-exercise session of
  cable flyes and leg extensions with no compound lift in it — because with deficits
  broad every exercise has a similar average, so the tiebreak fell to efficiency and
  duration, which both favour short machine work. Exactly the failure
  `Exercise.stimulusToFatigue` warns about.
- **Repeating a movement pattern within a session is halved per repeat.** The
  push/pull axis is too coarse: conventional, sumo, and trap-bar deadlifts are all
  `.hinge` and all `.neutral`, so rewarding coverage cheerfully stacked three variants
  of one movement.
- **Priority muscles raise the urgency of a shortfall, not the weight in the
  average.** As a weight it landed in both numerator and denominator and cancelled —
  entirely for a single-muscle isolation exercise, which is precisely what trains a
  lagging small muscle.
- **A priority is chased to MAV, not only to its minimum.** Stopping at the minimum,
  like every other muscle, meant the setting did nothing at all for anyone who
  trains regularly: every muscle reaches its minimum and the deficit axis falls
  silent. `WorkoutGenerator.weeklyShortfalls` measures each muscle against its target
  and keeps the band between MEV and MAV beside it, so the part under the minimum is
  still what the notes and `unmetDeficits` report, and a priority short only of MAV is
  noted separately. A session is scored in two steps (`scoringShortfalls`): first
  today's share of every reachable muscle's minimum, and then, once every such share is
  covered, the time left, where the week's full shortfalls count. Above its minimum a
  priority pulls (`deficitPull`) at half a saturated shortfall in the time left — like
  an ordinary muscle five sets short — and at half that in the first step, falling to
  zero at MAV, capped at its share of MAV for the day. The first step was once closed
  to it, which sounded safer and made the setting a no-op: on Auto a session almost
  never covers all twenty-one muscles' shares within eight exercises, so the time left
  never came. At a quarter of a saturated shortfall it loses to any muscle more than 2.5
  sets under its minimum that is still owed part of today's share, so it mostly takes
  time from muscles close to theirs — what specialising in one muscle means. A muscle
  whose share is done has no pull until the time left, where a priority competes like
  one five sets short, so there it can cost that muscle a whole exercise. In simulated
  weeks of four Auto sessions, two priorities in three gained work in the first week
  and about half in the second — usually one extra exercise of three to four sets,
  averaging about 1.6 and 0.8 sets a week — while the other muscles' combined shortfall
  moved by under half a set a week. The two parts of the pull add, so it never drops
  as a priority crosses its minimum.

`goalFit` compares `Exercise.compoundness` against
`TrainingGoal.compoundPreference` — how far the exercise's character sits from what
the goal wants. It was added because the goal previously had **no influence on
selection whatsoever**: a powerlifter and a marathon runner with the same history got
the same exercise list, differing only in reps, RIR, and rest. `efficiency` was cut
from 0.10 to 0.06 at the same time, since it favours machine isolation
unconditionally and `goalFit` now answers that question with the goal in hand.

**Priority muscles double their contribution to the deficit sum**, on top of
saturating sooner. Saturating alone stopped working once the deficit axis began
summing for coverage — a calf raise trains one muscle against a squat's four, so no
amount of urgency made isolation competitive, and "prioritise my calves" measurably
bought zero extra calf work. Doubling inside the *sum* works where an earlier attempt
failed for the opposite reason: a multiplier inside a weighted *average* cancelled out.

Never-done exercises score at most 0.5 on novelty — neutral, not a reward. Favouring
the unfamiliar fights progressive overload, which needs lifts repeated, and a never-done
exercise yields a prescription with a blank weight. For someone new it scores less
(`WorkoutGenerator.neverDoneNovelty`): nothing at first, rising to 0.5 over the first
eight logged workouts. At a flat 0.5 a new person's plans kept choosing lifts they had
never done — anything done a few days earlier scores below neutral — so their first
fortnight was mostly "First time", a new lift and a guessed weight each time, with
nothing repeated often enough to progress on. In simulated first fortnights this cut
"First time" prescriptions from about two in three to about half; novelty is 8% of the
score, so it tips close calls rather than overriding the rest. From the eighth workout
on, nothing changes.

**With no history at all** the generator still produces a full-body session of
compounds — deficits are uniformly maximal, so coverage decides — but every
prescription comes back with `weightKg: nil` and reason `.noHistory`. The progression
engine refuses to guess a starting load, because inventing one from population
averages is how you hand a beginner a weight that hurts them. The first session is
therefore exercises and rep targets with the loads left to you.

`TimeBudget` treats `sessionMinutes` as a real budget: sets, rest between them, and a
per-style setup cost. Unmet deficits are **reported**, never silently dropped — a
generator that quietly omits work reads as "you are covered" when you are not.

### Focus

`Model/WorkoutFocus.swift`. The Today screen offers **Auto** (the default) plus
Push, Pull, Legs, Upper, Lower, Full Body, and the single body parts Chest, Back,
Shoulders, Arms, and Core. Auto is the generator exactly as described above. Every
other focus except Full Body is a **hard filter** on the candidate pool, like
`permits`, not a score: an exercise qualifies only when *all* of its primary muscles
belong to the focus. Choosing among what qualifies is unchanged — recovery, deficits,
pattern variety, and goal fit still decide which chest exercises you get and how heavy.

- **Primaries only.** Nearly every press lists triceps and front delts as
  secondaries, so testing secondaries would push a bench press off a chest day.
- **All primaries.** A close-grip bench press (triceps and chest) is push work but
  neither a chest-only nor an arms-only exercise; a burpee (quads and chest) belongs
  to nothing narrower than Full Body.
- **Lower back is in both Pull and Legs**, so rack pulls land on pull day and
  deadlifts on leg day. Lower is Legs plus core.
- **A narrow focus caps each muscle at 10 direct sets per session**
  (`focusedSessionSetCap`). An unfocused session spreads across the body on its own;
  an arms day has nothing else to spend a long budget on and would otherwise hand
  you twenty sets of curls. When the cap, rather than the clock, ends a session, the
  notes say so.
- **Full Body is a promise, not a bias.** Once a session has started, a half of the
  body with nothing in it takes the next pick outright if anything from it fits. A
  score bonus alone could not keep that promise: the day after heavy legs, fresh and
  owed upper-body work outscores tired, paid-off legs by more than any sensible bonus.
- **Shortfalls are reported within the focus.** Legs going untrained on a push day is
  the plan, not something the session failed to cover.

While the focus is Auto, `WorkoutGenerator.suggestedFocus` offers a day that fits how
often you train — Full Body at up to three sessions a week, Upper or Lower at four,
Push, Pull, or Legs at five or more, each of which trains every muscle about twice a
week at that frequency — scored by each muscle's recovery times the fraction of its
weekly minimum still owed, averaged over the focus. It rotates on its own — yesterday's pull
day leaves back and biceps tired and partly paid off, which hands today to push or
legs. Fractions and an average rather than sets and a sum, or the focus with the most
or the largest muscles would win on size alone. It is only ever a suggestion; nothing
changes until you tap it. The focus is chosen per session and not saved.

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

CI (`.github/workflows/ci.yml`) runs `make build` and `make test` on every pull request
and on `main`, and builds the iOS app for the simulator in a second job. The second job
is the only place code inside `#if os(iOS)` is compiled before it reaches a phone:
`make build` compiles the package for macOS, where those blocks are skipped.

Coverage tests assert that every muscle is directly trainable in a full gym, and
that a bodyweight-only user still has options in every region. These are not
box-ticking: the second one immediately caught that every back exercise required a
bar, rack, or machine, leaving a no-equipment user with no back work at all.

## Planned

Not written yet. Recorded here so the intent is not lost.

- **Export / import** — the container is specified in
  [DATA-FORMAT.md](DATA-FORMAT.md); nothing implements it yet.
- **`BodVodSecurity`** — still a namespace. See [SECURITY.md](SECURITY.md).

### On the training numbers

Recovery half-lives and volume landmarks are population-level estimates from the
hypertrophy literature — the 48–72 hour "trained-muscle-is-recovered" heuristic,
and Renaissance-Periodization-style volume landmarks. They are **not**
measurements of any individual.

Between-person variation in recovery is large, which is why every one of them is
a tunable on `RecoveryProfile` rather than a hard-coded constant, and why session
RPE is collected on `WorkoutSession` — so the model can be checked against
reported experience rather than assumed correct. `RecoveryProfile.recalibrated`
is what closes that loop.

A defensible starting point, not medical advice.
