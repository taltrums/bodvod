# BodVod

[![CI](https://github.com/taltrums/bodvod/actions/workflows/ci.yml/badge.svg)](https://github.com/taltrums/bodvod/actions/workflows/ci.yml)

A personal workout tracker for iPhone. Fitbod's idea — generate my
next session from what I've recovered from — but with the reasoning shown, real
autoregulation, no subscription, no BodVod account, and a local training log.

Built for one user. That is the point: it can make opinionated choices a
commercial app can't.

## Status

Early. This repository contains **the domain model, exercise catalog, strength
maths, recovery model, progression engine, workout generator, personal records,
persistence, encrypted backups, a SwiftUI interface, and an iOS app target**. The
watchOS app is not implemented yet.

What's here:

- A dependency-free Swift package that compiles and runs today
- 21 muscles, 47 equipment types, 31 movement patterns
- A 193-exercise catalog, hand-tagged with muscle contributions, equipment
  requirements, movement pattern, skill level, and coaching cues
- e1RM estimation blending three formulas with a confidence band, and plate
  maths that never prescribes a weight you cannot load
- A three-axis recovery model — per-muscle, systemic, and per-joint fatigue
  decaying independently — plus weekly volume landmarks that recalibrate against
  your reported session RPE
- Saved routines that keep the exercises and sets but not the weights, so the same
  routine gets harder as you do
- In the gym: swap an exercise for the closest stand-in your equipment allows (sets
  already logged stay put), supersets that send you straight to the partner exercise
  and rest after the round, warm-up sets that build up to heavy lifts in weights you
  can load, a rest alert when the phone is locked, and a workout that carries on
  where it was if iOS quits the app mid-session
- A character on Today (Kai, Mira, Ember or Pebble) that grows a little at a time as
  you train on your planned days and eases off more slowly when you don't, ranked E
  to S. It follows your log over the last four weeks, not your body
- A monthly Hero Arc journal with original comic-style chapters, daily check-in and
  training/recovery missions, a day-by-day route, and consistency boss gates. Arc XP
  is derived from the log and check-ins and resets monthly, without altering existing
  character ranks or coins. Rest is valid progress; missed days never block a quest.
- An optional Hero Trail: an original retro side-scrolling athletics adventure that
  advances through five 25,000-step worlds with the selected hero, using the same
  Apple Health steps already read for coins. Daily walking goals are adjustable;
  each 5,000-step checkpoint marks progress without adding currency or penalties.
- Coins from training (1 a workout day, 1 more for a day with a record, 2 for a week
  on every planned day) that unlock four more characters (Vanguard, Volt, Ronin and
  Shade) and four more themes (Tidewater, Monolith, Parchment and Eclipse). Worked
  out from the log, never bought
- Ask BodVod, a fitness-only chat on Today answered by Apple's on-device model with
  your goal and recent training as context, or on iPhones without Apple Intelligence
  by a built-in guide (your plan, recovery, form cues for any exercise, rest, sets and
  reps, cardio, sleep, protein). Off-topic questions get a fixed reply, urgent
  symptoms are pointed to medical help, and the chat is forgotten on close
- A schedule: the week at the top of Today and a month calendar of what you logged and
  what is planned, your usual days and time (suggested from when your workouts actually
  start, once there is a month of them), and three reminders that stay off until you turn them on — a daily
  "Training today?" asked the evening before or that morning depending on whether
  you are a morning or evening person, a suggestion two hours before a session to
  eat around then, and a heads-up 30 minutes before. All local notifications, and a
  missed day is never marked
- Log a past workout for the day you trained without your phone — suggested from what
  you had logged before then, and dated when it happened
- A daily check-in and rest-day override, with optional Apple Health readings to
  help tailor the plan, and an optional switch that saves finished workouts to Apple
  Health as Strength Training
- Sleep & lifestyle on Today and Recovery, with watch sleep stages, 7- and
  30-day trends, a bedtime planner and a daily habit log with personal comparisons
- Double progression autoregulated by reps in reserve, which explains every
  decision it makes and refuses to prescribe a weight you cannot load
- A workout generator that scores candidates on volume deficit, freshness, pattern
  balance, goal fit, novelty, and efficiency, fits them to your session length, and
  explains every pick
- A session focus — Push, Pull, Legs, Upper, Lower, Full Body, or a single body
  part — or Auto, which suggests a day that fits how often you train and what your
  recovery and weekly volume point to
- Weekly volume spread across the sessions you train, so each muscle is worked two or
  three times a week rather than buried once
- An ⓘ beside every metric explaining what it is and how it is worked out, using the
  engine's own numbers and yours, plus a first-launch introduction that walks through
  backups and the recovery key
- Optional on-device workout personalization through Apple's Foundation Models on
  compatible iPhones; the existing deterministic generator remains the fallback and
  controls exercise eligibility, recovery, time, and every prescription
- Personal records across four kinds, derived from your log rather than stored,
  and detected live as you finish each set
- A Progress screen — estimated 1RM over time on the lifts you log most, effective
  sets and workouts each week, and bodyweight — with a table behind every chart
- A finish screen the moment a workout is saved — the time, volume, sets, and any
  records counting up — and sharing in four looks (Bold, Minimal, a see-through
  Sticker for Instagram, or over your own photo), as an image or a story video whose
  numbers count up; film a set or pick a clip and the numbers go on top of it. All
  made on the phone, never showing bodyweight
- Workout history you can correct — fix a mis-logged set, remove one that never
  happened, re-rate or delete a session, or save it as a routine — and records,
  recovery, volume, and the next plan follow, because none of them is stored
- Settings for what the log cannot tell the engine: bodyweight, equipment (full gym,
  home gym, bodyweight only, or item by item, with bar, plate, and dumbbell loading),
  muscles and exercises ruled out for an injury, and priority muscles, which are
  worked past their weekly minimum up to MAV — plus "never suggest this" on any
  exercise in the plan or its form guide
- Hand-rolled SQLite persistence behind a `WorkoutStore` protocol, so logged
  work survives quitting
- Export and import as readable JSON, so you can move your history to another
  device or restore it after reinstalling — a file you own, no cloud, no account
- Encrypted `.bodvod` backups (AES-GCM, key in the Keychain) with a written-down
  recovery key, an optional Face ID lock that also hides the app-switcher snapshot,
  iOS Data Protection on the database and its sidecars, and an integrity check on
  every open — see [SECURITY.md](docs/SECURITY.md)
- A test harness covering the model, catalog integrity, the engine maths,
  generation, records, persistence round-trips, and robustness against hostile
  stored data
- Optional spoken workout cues through connected earphones, headphones or audio
  glasses (wired, USB-C or Bluetooth; never the phone's speaker). Settings > App >
  Voice offers an output picker, a test prompt and a short how-to. While BodVod is
  open and unlocked, it speaks rest cues and the next exercise, reps and weight.
  Audio glasses such as Ray-Ban Meta still need checking on a paired iPhone.
- Optional voice logging: tap Say a set in a workout and say "bench press, 60 kilos,
  8 reps". Speech recognition is required to run on the device, listening stops at
  a pause, and the set can be undone. The parser lives in
  `BodVodCore/Logging/SpokenSet.swift` and is covered by the Voice suite.

`make test` runs every case. CI runs it, plus an iOS simulator build of the app, on
every pull request and on `main` — see [.github/workflows/ci.yml](.github/workflows/ci.yml).

Not implemented yet: the watchOS app target.

## Building

The Swift package has no external dependencies and builds with the Command Line Tools.
The iPhone target also uses Garmin’s Connect IQ iOS SDK via Xcode (pinned to 1.8.0).

```bash
make build          # compile
make test           # run the test suite
make test-verbose   # include per-case diagnostic notes
FILTER=plate make test   # run only matching cases
```

Build the iOS app for a connected device or archive it in Xcode:

```bash
xcodebuild -project BodVod.xcodeproj -scheme BodVod \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

For App Store distribution, set your Apple Developer team and a bundle identifier
registered to your account in **BodVod > Signing & Capabilities**, then choose
**Product > Archive** in Xcode.

### Why there is a custom test runner

The Command Line Tools toolchain ships neither `XCTest` nor `swift-testing`, so
`swift test` fails outright on this machine. Tests therefore run through a small
assert harness (`Sources/BodVodTestRunner`) that reports pass/fail per case.
Suites are plain functions taking a `TestContext`, so converting them to
`swift-testing` once Xcode is installed is mechanical: `expect` becomes
`#expect`, and each `TestCase` becomes an `@Test` function.

Suites are registered explicitly in `Suites/AllSuites.swift` — a suite can never
silently stop running.

The harness is itself tested, including that its float comparison rejects `NaN`.
A naive `abs(a - b) > tolerance` check silently *passes* `NaN`, because NaN
compares false against everything — and a NaN strength estimate is exactly the
class of bug worth catching.

## Looking at the interface

```bash
make app        # opens the SwiftUI interface in a macOS window
```

Six screens — Today, Workout, Recovery, Volume, Exercises, Settings — driven by
real engine output over six weeks of sample history. Today's session is generated — exercises chosen from what you owe and
have recovered from, each with the reason it was picked. Start it, build your own session from the
catalog instead, or save a workout as a reusable routine. Log sets with reps, load, and RIR, and watch fatigue, weekly volume, records, and the next
prescription respond. Change the goal, experience level, or equipment in Settings
and every tab recomputes; scrub the clock forward on Recovery to watch fatigue
decay on its half-life.

The macOS demo seeds its history from sample data on first launch but **writes it
to SQLite**, so anything you log is really saved. The iPhone app never seeds: a new
person starts with an empty log, since records, recovery, volume, and the loads it
suggests are all worked out from what is in it. The file lives at
`~/Library/Application Support/BodVod/bodvod.sqlite` on macOS and in the app's
sandboxed Application Support directory on iOS.

`BodVodUI` is shared by the macOS demo and the iOS app. The iOS app entry point
opens the same views with SQLite persistence in the app's sandbox. The iOS target
is configured for iOS 17 and later, on iPhone, in portrait.

### Garmin strength workouts

[Build and install the Connect IQ app](Apps/BodVodGarmin/README.md), then select
a watch in **Settings → Profile → Garmin**. Start a plan, routine or custom
workout on iPhone and tap **Send to Garmin** before logging a set. Log offline
on the watch, then open both apps to sync the finished session into history.
This is a development build. Watch-specific installation and Bluetooth sync
still need device testing.

### Sleep and watch data

Open **Today → Sleep & lifestyle → Use Apple Health** and allow Sleep.
Wear your Apple Watch to bed or have your watch's companion app share sleep
with Apple Health. If you use Garmin, sync Garmin Connect before tapping
**Read again**. The stages and heart readings available depend on what the
device shares. You can also log sleep by hand for the day you woke up.

In **Daily log**, answer Yes or No for the habits you want to follow, add a
custom habit or leave a note. **Patterns** pairs each day's answers with sleep
ending the next day, sleeping HRV, resting heart rate or your next check-in.
It shows averages once five Yes and five No answers have matching readings
within the last 30 wake days. A skipped answer stays out of both groups.

The iOS app target is in `BodVod.xcodeproj`. The Garmin app is in
`Apps/BodVodGarmin`. There is no Apple Watch target yet.

The engine underneath stays platform-agnostic — `BodVodCore` is `Foundation`
only, no SwiftUI, no SwiftData — so all the interesting logic is written and
verified regardless. `BodVodUI` is the only target that imports SwiftUI, and the
dependency points one way.

## Layout

```
Packages/BodVodKit/
├── Sources/BodVodCore/         pure Swift, Foundation only
│   ├── Model/                  muscles, equipment, exercises, sets, sessions, profile
│   ├── Catalog/                exercise library + JSON resources
│   ├── Strength/               e1RM estimation, plate maths
│   ├── Recovery/               fatigue axes, volume landmarks, per-user tuning
│   ├── Progression/            what to lift next, and why
│   ├── Generator/              what to train today, and why
│   ├── Records/                personal-record detection
│   ├── Trends/                 progress over weeks and months
│   ├── Sharing/                what a shared workout shows, and how it animates
│   └── Persistence/            WorkoutStore protocol + in-memory impl
├── Sources/BodVodStore/        hand-rolled SQLite; the only target linking it
├── Sources/BodVodUI/           SwiftUI: the only target that imports it
├── Sources/BodVodDemo/         macOS host so the UI can be run without Xcode
├── Sources/BodVodSecurity/     namespace only; implementation comes later
└── Sources/BodVodTestRunner/   test harness and suites
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the layers fit and why,
[docs/DATA-FORMAT.md](docs/DATA-FORMAT.md) for the on-disk and export rules, and
[docs/SECURITY.md](docs/SECURITY.md) for the threat model and what is and is not
protected yet.

## Design notes

**Equipment is a requirement set, not a category.** A barbell bench press needs
`[barbell, flat_bench]`. If you own a barbell but no bench, it will not be
offered. Coarse "equipment type" buckets get exactly this case wrong.

**Effective set credit.** A bench press credits chest 1.0, front delts 0.5,
triceps 0.5, and abs 0.3 as a *stabiliser*. Stabilisers accrue fatigue but earn
**zero** growth credit — bracing your trunk under a heavy bar is tiring, but it
is not ab training. This convention keeps weekly volume comparable to published
MEV/MAV/MRV landmarks, which are quoted in *direct* sets.

**Costly fields are derived, not authored.** Only what genuinely varies per
exercise is hand-tagged: name, pattern, mechanics, load style, equipment, muscle
contributions, skill, cues. Systemic cost, stimulus-to-fatigue ratio, joint
stress, default rest, and suitable rep range are all derived from pattern +
mechanics + load style, with optional per-exercise overrides. Hand-tagging five
more axes across 193 exercises would have guaranteed inconsistency; deriving them
means every barbell hinge is treated alike unless there is a stated reason not to.

**The catalog is validated mechanically.** Hand-authored training data fails
*silently* — a muscle credited 0.1 instead of 1.0 produces no crash, just months
of subtly wrong workouts. So `validate()` checks unique ids, valid muscle
references, primary muscles credited at least 0.5, and load style agreeing with
equipment, on every test run. It has already caught one real gap: every back
exercise required a bar or machine, leaving a bodyweight-only user with no back
work at all.

## Data conventions

- **All weights are stored in kilograms.** Unit preference converts at display
  time only. Storing whatever was last typed is how logs become unreadable after
  a settings change.
- **Warm-up sets never count** toward volume, fatigue, or personal records.
- **Exercise ids are permanent.** They are written into every logged set and
  every export, so they are never renamed; new cases are added and migrated.

## Support

BodVod is free. No subscription, no account, no ads, no data collection, and nothing
gated behind payment.

If it is useful to you, there is a tip jar in Settings > App, right after Theme and
Character, paid through the App Store. It is entirely optional, unlocks nothing, and the app is identical either
way. Alongside the three fixed tips, Custom tip lets you choose 1–10 Small tip
units and shows the localized total before the App Store confirms payment.
The app offers it once, after a finished workout at least two weeks and three
workouts in, and never again.

Opening the tip jar is the only time the app asks anything of the App Store. Some
form guides link to exercise videos that open in the browser or YouTube app.
The guides themselves work offline. See
[docs/SECURITY.md](docs/SECURITY.md) for the precise wording of what that does and does not mean.

The privacy policy is in Settings > App > Privacy policy and in [PRIVACY.md](PRIVACY.md).
The terms of use are in Settings > App > Terms of use and in [TERMS.md](TERMS.md).
What the app needs for the EU, UK, US and other App Store markets, and what is left to
do in App Store Connect, is in [docs/COMPLIANCE.md](docs/COMPLIANCE.md).

Exercise form guides use offline illustrations from RepDB, under its free-tier
in-app license. The source credit, [Exercise data by RepDB (repdb.co)](https://repdb.co),
is also shown in each guide; license terms are included at
`Packages/BodVodKit/Sources/BodVodUI/Resources/ExerciseGuides/LICENSE-DATA.md`.

## Licence

**Copyright © Mohd Talha. All rights reserved.**

**The app is free to use.** Build it, train with it, keep your data. That costs
nothing and always will. Personal use only — not for commercial use of any kind.

**The code is not licensed to you.** You may read it and compile it to run your own
copy. That is the extent of it. No permission is granted to:

- modify, adapt, or build derivative works from it
- reuse any part of it in another project
- redistribute or mirror the app or its source, modified or not
- sell it, or anything derived from it, or bundle it into a paid product
- publish it to an app store under your own name
- reuse the exercise catalog, the training model, or the engine anywhere else

The source is readable because you should be able to audit an app that holds your
training history — not because it is up for grabs. **Source available is not open
source**, and none of the usual open-source permissions apply.

See [LICENSE](LICENSE) for the full terms. Not accepting code contributions.

If you want to use any part of this for anything, ask.
