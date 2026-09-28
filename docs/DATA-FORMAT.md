# Data format

Rules governing anything BodVod writes down — persisted state, exports, and the
bundled catalog. Sections marked *planned* are design intent; everything else
describes code that exists.

The guiding constraint: **your data must outlive this app.** A file you cannot
open and understand in ten years is not your data, it is the app's data. That
rules out opaque binary formats, and it is why the encoders below go to some
trouble to stay legible.

## Schema version

`BodVod.schemaVersion` (currently **1**) is bumped whenever the persisted shape
changes in a way an older reader would get wrong.

Every export embeds it. An importer that meets a version it does not understand
must **refuse or migrate** — never half-read. A partially imported training
history is worse than a failed import, because you will not notice until the
numbers have been wrong for months.

Adding an optional field does **not** require a bump: every decoder in the model
is lenient (see below), so old readers skip unknown keys and new readers supply
defaults for absent ones.

## Raw values are permanent

Every `String`-backed enum raw value is a stable on-disk identifier:
`Muscle`, `Equipment`, `MovementPattern`, `LoadStyle`, `SetKind`, `MuscleRole`,
`Joint`, `SkillLevel`, `PRKind`, `TrainingGoal`, `ExperienceLevel`, `Side`,
`VolumeStatus`, `OneRepMaxFormula`.

**Never rename one.** Add a new case and migrate. A rename silently orphans
every historical record that referenced the old spelling — no crash, no error,
just training history that quietly stops counting.

The same applies to `Exercise.id` slugs. They are written into every logged set
and every export, so a slug is a promise. Correcting an exercise's *name* is
free; changing its id is not.

Note the raw values are not always the Swift case name — `upperChest` is
`"upper_chest"` on disk. The wire format is the raw value, always.

## Units

**Every weight is kilograms.** No exceptions, no per-record unit tags.

`UnitSystem` is a display preference applied at the edges via `Mass.display`
and `Mass.canonical`. Storing whatever the user last typed is how trackers end
up with corrupt histories: change the setting once and every past number
silently means something different.

Weights are `Double` on disk. Internal plate arithmetic uses integer
milligrams (`PlateMath`) because 1.25 kg has no exact binary representation, but
that is an implementation detail and never reaches the file.

Other units, all explicit in their field names: `durationSeconds`,
`distanceMeters`, `restSecondsTaken`, `*HalfLifeHours`, `sessionMinutes`.

**Dates are ISO-8601** everywhere they are persisted. The model types do not pin a
strategy themselves, so the encoder sets it: `SQLiteWorkoutStore` configures
`.iso8601` on both its encoder and decoder, and exports will do the same. A bare
number of seconds is not legible in a file you are meant to be able to open, which
is the whole argument for plain JSON in the first place.

The cost is sub-second precision, which ISO-8601 without fractional seconds drops.
That is deliberate: nothing in the engine resolves finer than a set, and the
persistence tests assert date equality to within a second rather than pretending
otherwise.

Session `startedAt` and `endedAt` are *additionally* stored as SQLite `REAL`
columns (Unix epoch seconds) so date-range queries are indexed rather than a scan.
The JSON payload remains the source of truth; the columns are derived from it on
write.

## Encoding conventions

**Optional fields are omitted, not written as null.** Every model type
hand-writes `encode(to:)` to skip defaults, so the bundled catalog and exports
stay readable rather than tripling in size with `"aliases": []` noise.

**Every decoder is lenient.** Missing optional keys fall back to defaults via
`decodeIfPresent` rather than failing the whole file. A hand-edited export with
one typo should lose one field, not your entire history. Only genuinely
identifying fields are required — `Exercise.id`, `exerciseID`, `startedAt`.

**Values are clamped on the way in, not trusted.** `RepRange` reorders reversed
bounds and caps them, `SetRecord` floors negative reps at zero, `MuscleContribution`
clamps fractions to 0…1, `PlateSpec` bounds weight and count, `RecoveryProfile`
clamps its scale to 0.5–2.0, and `VolumeLandmarks` sorts misordered landmarks and
drops non-finite ones. Imported data is hostile input.

**A clamp only counts if the decoder runs it.** Swift's *synthesized* `Codable`
conformance assigns stored properties directly and never calls your initialiser, so
validation written in a memberwise `init` is dead code on every decode path — the
one path that matters. An earlier version of this file claimed the four clamps above
were protecting stored data while three of them were being bypassed exactly that way:
a `MuscleContribution.fraction` of `1e6` decoded happily and multiplied one muscle's
volume and fatigue credit by a million, silently.

So every validating type here declares `init(from:)` explicitly and **delegates to
`self.init(...)`**. If you add a type with a validating initialiser, it needs its own
decoder too, and a test that decodes hostile JSON rather than constructing the value
in Swift — constructing it proves nothing, because that path was never broken.

**Enum-keyed dictionaries encode as objects, not arrays.** `Muscle`, `Joint`,
and `OneRepMaxFormula` conform to `CodingKeyRepresentable`, so per-muscle
fatigue is `{"quads": 0.62}` rather than Swift's default flat alternating
`["quads", 0.62]`. Valid either way; only one is readable.

**Sets encode as sorted arrays.** `Exercise.equipment` is a `Set` in memory but
encodes sorted, so round-tripping a catalog file produces no spurious diff.

**Enums with payloads are tag-and-fields, not nested objects.**
`SessionOrigin` encodes as `{"kind": "program", "programID": "...", "week": 3,
"day": 1}` rather than Swift's default single-key nesting.

## Catalog files

`Sources/BodVodCore/Catalog/Resources/catalog-*.json` — one file per body
region, each a top-level array of `Exercise` objects, loaded via `Bundle.module`.

JSON rather than Swift literals so a few hundred exercises do not slow every
compile, so a corrected muscle weighting is a readable diff, and so the same
decoder handles custom and imported exercises.

Derived fields (`systemicCost`, `stimulusToFatigue`, `jointStress`,
`restSeconds`, `repRange`) are **absent by default** and computed from pattern,
mechanics, and load style. When present they are explicit per-exercise
overrides, and the fact that an override exists is itself the signal that the
exercise is unusual.

`ExerciseCatalog.validate()` runs on every test run: unique ids, valid muscle
references, primary muscles credited ≥ 0.5, load style agreeing with equipment.
Hand-authored training data fails *silently* — a muscle credited 0.1 instead of
1.0 produces no crash, just months of subtly wrong workouts.

## Export container

`Transfer/ExportArchive.swift`. Written by Settings → Your data → Export, read back by
Import. The shape:

```json
{
  "schemaVersion": 1,
  "exportedAt": "2026-09-02T10:30:00Z",
  "profile": { },
  "recovery": { },
  "sessions": [ ],
  "customExercises": [ ]
}
```

**There is no `personalRecords` key**, despite an earlier draft of this file listing
one. Records are derived from the sessions by `RecordDetector`, so shipping them would
put a second copy of the same information in the file — one that can disagree with the
log it came from. Recomputing on import is cheaper and impossible to get wrong.

Constraints, and what enforces them:

- **Plain JSON, uncompressed, unencrypted at rest inside the file.** Protection
  is the container's job (see [SECURITY.md](SECURITY.md)); a file you cannot
  read without the app defeats the purpose of exporting.
- **Catalog exercises are referenced by slug, never inlined.** Only custom
  exercises travel with the export, so improving a catalog entry retroactively
  improves your history.
- **Deterministic ordering** — sessions by date, everything else by id — so two
  exports of unchanged data are byte-identical and diffable.
- **No network.** Export writes a file you own. Nothing is uploaded, and
  `Exercise.mediaFileName` is a container-relative filename, never a URL.

### Import is the one untrusted channel

Checks run in this order, and the order is the point:

1. **Size**, before decoding — a 64 MB cap, so a crafted file cannot exhaust memory
   while being parsed.
2. **Schema version**, read on its own via a minimal probe type before the full decode
   — a newer file is refused outright rather than partially understood.
3. **Structure**, then a 50,000-session cap.

Nothing is written until all of it passes. `DataTransfer.plan(importing:into:)` then
reports exactly what would change, and the UI shows that before the user commits.

**Import merges, it never replaces.** Sessions match on `id`, a UUID minted once at
creation and preserved through every save, so the same workout is recognised across
devices while two different workouts never collide. Anything local that the file does
not mention is left untouched — restoring a two-year-old backup must not delete last
week. Importing the same file twice is a no-op.

## Encrypted backup

`BodVodSecurity/EncryptedArchive.swift`. Written by Settings → Your data → Encrypted
backup. A `.bodvod` file is the export container above, byte for byte, sealed:

```
offset  size  content
0       6     "BODVOD" (ASCII)
6       2     envelope format version, UInt16 little-endian — currently 1
8       12    AES-GCM nonce
20      n     ciphertext of the JSON export
20+n    16    AES-GCM tag
```

- AES-256-GCM, with bytes 0–7 authenticated as associated data.
- The envelope version is independent of `schemaVersion`: how bytes are sealed can
  change without the payload changing. A newer envelope is refused before any
  decryption, exactly as a newer schema is refused before decoding.
- Opening yields the plain export, which then goes through every import check above.
- The key is 32 random bytes in the Keychain, `ThisDeviceOnly`. Its **recovery key** is
  those bytes plus the first two bytes of their SHA-256, as 55 Crockford base32
  characters in groups of five; with it, the backup opens on any device.
