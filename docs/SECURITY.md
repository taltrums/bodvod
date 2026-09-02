# Security

Scope: a single-user iOS and watchOS app holding personal training history on
device. No server, no account, no third party.

**Current state:** the engine, SQLite persistence, and a macOS SwiftUI host all
exist. **There is no crypto and no at-rest protection of any kind** — training
history sits on disk in plaintext today. There is no iOS app target yet, which is the
only reason the Data Protection gap below is not already live.

An earlier version of this section claimed no persistence and no app existed, which
was true when written and became false without anyone noticing. That staleness is
what let the plaintext-at-rest gap ship: "Known gaps" is the artifact you read to
decide whether at-rest work is outstanding, and it asserted the work was not needed
yet. A security document that under-reports the attack surface is worse than none.

Legend: ✅ true today · 🚧 designed, not built · ⬜ planned

## Threat model

What is actually being protected, and from whom. Being explicit here is what stops
security work from drifting into theatre.

| Asset | Threat | Realistic? | Control |
|---|---|---|---|
| Workout history, bodyweight | Someone picks up an unlocked phone | **Yes** — the likeliest scenario by far | Optional Face ID lock, auto-lock timeout, snapshot blurring 🚧 |
| Workout history | Phone lost or stolen while locked | Yes | iOS Data Protection; DB file at `completeUnlessOpen` 🚧 |
| Workout history | Extracted from an unencrypted backup | Yes | Exported archives sealed with AES-GCM 🚧 |
| Everything | Third-party SDK exfiltration | **Eliminated** | Zero external dependencies ✅ |
| Everything | Network interception | **Eliminated** | No networking code exists ✅ |
| App integrity | Malicious import file | Yes | Schema validation, bounded allocation before any write 🚧 |
| Backup key | Key lost, data unrecoverable | Yes — the most likely *real* failure | Displayable recovery key 🚧 |

### Explicitly out of scope

Stated so the boundary is a decision rather than an oversight:

- **A jailbroken or physically compromised device.** If an attacker has root, the
  app has already lost. Jailbreak detection is trivially bypassed and would only
  add false confidence.
- **A determined attacker who knows your passcode.** The passcode is the trust
  root; nothing above it can compensate.
- **Forensic recovery below the filesystem.** `deleteEverything()` now checkpoints
  and `VACUUM`s, which was measured to take recoverable records from 34-of-36 to zero.
  What remains out of scope is recovery from unlinked disk blocks or SSD
  wear-levelling spare area, which no application-level control can reach.
- **Traffic analysis.** There is no traffic.

## Controls that are true today

### No dependencies

✅ `BodVodKit` has **zero** external Swift packages — Apple frameworks only. There
is no supply chain to audit or pin, and no transitive dependency can start phoning
home in a minor version bump. `Package.swift` declares no `dependencies` array at
all, so this is structurally enforced rather than merely observed.

### No networking

✅ **The app makes no network requests.** No `URLSession`, no sockets, no analytics,
no crash reporting, no remotely-fetched exercise images. Nothing is uploaded, and
there is no code path that could upload anything.

This is the single largest security property here, and it is nearly free: it follows
from there being nothing to synchronise.

⚠️ **One exception, and it is worth stating precisely rather than rounding to "no
networking":** Settings contains a single donation link (`Sources/BodVodUI/Support.swift`)
which hands off to the system browser on an explicit tap. The app does not connect to
it, and sends nothing — no identifier, no training data. What the donation host learns
is your IP, because your *browser* requested a page, exactly as if you had typed the
address. The destination host is shown in the UI before you tap it.

That is the whole outbound surface: one user-initiated external link, in one file, and
`grep` for `URLSession` still returns nothing. It is called out here because an earlier
version of this document claimed an absolute ("no networking code anywhere, and no
plan to add any") and quietly stopped being true — the same failure this file has
already had to correct twice.

### Media is never a URL

✅ `Exercise.mediaFileName` is a relative filename, not a URL. An attached photo or
clip cannot become an outbound request.

### Logging

✅ No PII in logs. Nothing logs weights, bodyweight, or session contents. Verbose
diagnostics are `#if DEBUG` only.

### Repository hygiene

✅ `.gitignore` excludes `*.bodvod`, `*.sqlite`, `exports/`, and signing material
(`*.p12`, `*.mobileprovision`, `*.cer`). Workout logs must never reach version
control.

### Input leniency without input trust

✅ Decoders across the model are hand-written to tolerate missing *optional* fields
while remaining strict about types, and to clamp values into legal ranges on the
way in (`RepRange` tolerates reversed bounds, `MuscleContribution` clamps its
fraction to 0–1, `UserProfile` clamps recovery scale and days per week). A
malformed field fails that record rather than corrupting the model.

This was **not** true until it was audited. `RepRange`, `MuscleContribution`,
`PlateSpec`, and `VolumeLandmarks` had validating memberwise initialisers and
*synthesized* decoders, so their clamps never ran on decode — a `fraction` of `1e6`
was accepted, and unbounded `PlateSpec` values overflowed `Int` inside `PlateMath`
and crashed the app on launch. All four now declare `init(from:)` and delegate to
`self.init(...)`, and `Suites/HardeningSuite.swift` decodes hostile JSON to prove it.
See [DATA-FORMAT.md](DATA-FORMAT.md) for the rule.

## Planned controls

### Data at rest 🚧

The SQLite database will live in the app container with
`FileProtectionType.completeUnlessOpen` — readable while the app holds it open,
unreadable once the device locks.

`.complete` was rejected because a background Watch sync needs to write while
locked. `.completeUntilFirstUserAuthentication` (the iOS default) was rejected
because it stays readable for the rest of the boot after a single unlock.

Deliberately **not** using SQLCipher or a comparable encrypted-database library:
it would add a large third-party dependency to defend against an attacker who
already has your unlocked device. The wrong trade, given the no-dependencies
property above is worth more.

### App lock 🚧

Optional Face ID / Touch ID via `LocalAuthentication`, with passcode fallback, a
configurable auto-lock timeout, and view blurring on backgrounding so the
task-switcher snapshot does not leak your log.

Optional because mandatory biometrics on a gym app is friction that gets the
feature switched off. The threat is a curious housemate, not a nation state.

### Encrypted backups 🚧

A `.bodvod` archive will be:

```
magic bytes ("BODVOD" + version) ‖ AES-GCM sealed JSON payload
```

- `AES.GCM` from CryptoKit — authenticated encryption, so tampering is detected
  rather than silently decrypted into garbage.
- Magic bytes checked before any decryption is attempted, so an unrelated or
  truncated file is rejected early. The constant already exists in
  `BodVodSecurity`.
- Key generated randomly, stored in the Keychain as
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` — never synced to iCloud
  Keychain, never leaving the device.
- Archive format version tracked separately from the data schema version, since
  how bytes are sealed can change without the payload shape changing.

**A displayable recovery key is part of the design, not an afterthought.** Losing
years of training history to a lost device is a far more likely harm than anyone
stealing it. Encryption that can permanently destroy your own data is a bug.

Plain CSV and JSON export will remain available and unencrypted by design — data
ownership means being able to read your own file without this app.

### Import hardening 🚧

Parsing untrusted files is the one genuine attack surface, since an import may come
from anywhere. Therefore:

- Schema version checked first; newer-than-supported is refused, not guessed at.
  `BodVod.schemaVersion` exists and the catalog loader already enforces this.
- Size and record-count caps before allocation, so a crafted file cannot exhaust
  memory.
- Full validation *before* anything is written, so a partial import cannot leave
  the database half-migrated.

### What the app does not know — surfaced in the UI

The app reads no health data and has no way to know a movement is contraindicated for
someone. That limitation is stated **in the interface**, not only here and in `LICENSE`:
a compact note on the Today screen where loads are actually prescribed, and the full
version in Settings. Someone reading a licence file before their first workout is not
who a disclaimer needs to reach.

### HealthKit ⬜

Opt-in, minimal scopes: read bodyweight, write workouts. Nothing implicit, nothing
requested until the feature is used. The app must function fully with HealthKit
denied.

### Watch link ⬜

`WatchConnectivity` payloads validated and size-bounded on both ends. The Watch is
a trusted peer, but a malformed payload must not crash the phone app.

### Privacy manifest ⬜

`PrivacyInfo.xcprivacy` declaring no data collection and no tracking, added with
the app target.

## Known gaps

Honest list of what is *not* handled:

- **Training history is stored in plaintext, with no protection class.** Persistence
  exists; none of the at-rest controls above do. Verified: no `FileProtection`,
  `kSecAttr`, or `CryptoKit` usage anywhere in the package.
- **The `-wal` and `-shm` sidecars will need their own protection class.** SQLite
  creates them *after* the main file and they inherit nothing from it, so setting a
  class on `bodvod.sqlite` alone protects the container and not the contents. Fixed
  since the audit: `WorkoutStore.flush()` checkpoints the WAL into the main file, and
  the app calls it whenever it leaves the foreground, so the data is no longer parked
  in a sidecar as a matter of course. The sidecars still exist during use, and still
  need handling when protection lands.
- **No iOS target yet, so the Data Protection gap is latent rather than live.** When
  one lands, the database will inherit the iOS default
  `completeUntilFirstUserAuthentication` — precisely the class rejected above — unless
  it is set deliberately. Nothing in the code or the tests will flag that.
- **Plaintext history reaches Time Machine and device backups, deliberately.** The
  audit flagged the missing `isExcludedFromBackupKey` as a gap. It was reviewed and
  *rejected as a fix*, because excluding the database would trade a small
  confidentiality gain for a real availability loss — a Mac restore or a new phone
  would come back with every setting intact and no training history. This document
  already names the more likely harm: "losing years of training history to a lost
  device is a far more likely harm than anyone stealing it. Encryption that can
  permanently destroy your own data is a bug." Excluding from backup is the same
  mistake wearing different clothes.

  The right answer is **encryption at rest**, which makes the backed-up bytes useless
  to anyone else while keeping them recoverable by you. Until that exists, the file
  stays in backups and this is a stated decision rather than an oversight. Export
  (Settings → Your data) is the interim manual path.
- The recovery key flow is designed but unbuilt, so encrypted export cannot be
  relied on as a backup.
- No integrity check on the database — corruption would surface as a decode
  failure rather than a clear diagnostic.
- The demo host is unsandboxed with no entitlements, so any process running as this
  user can read the store. No file mode fixes same-user access; the parent directory
  is `drwx------`, so other local accounts cannot reach it.
