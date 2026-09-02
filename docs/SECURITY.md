# Security

Scope: a single-user iOS and watchOS app holding personal training history on
device. No server, no account, no third party.

**Current state:** only the domain model and exercise catalog exist. There is no
persistence, no crypto, and no app yet — so most controls below are design intent.
Marked honestly rather than implied.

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
- **Forensic recovery of deleted rows.** SQLite leaves data in free pages. A
  `VACUUM` on delete is planned, but this is not a hard guarantee.
- **Traffic analysis.** There is no traffic.

## Controls that are true today

### No dependencies

✅ `BodVodKit` has **zero** external Swift packages — Apple frameworks only. There
is no supply chain to audit or pin, and no transitive dependency can start phoning
home in a minor version bump. `Package.swift` declares no `dependencies` array at
all, so this is structurally enforced rather than merely observed.

### No networking

✅ There is no networking code anywhere in the package, and no plan to add any.
Not analytics, not crash reporting, not exercise images.

This is the single largest security property here, and it is free: it follows from
the app being for one person, so there is nothing to synchronise.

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

- No persistence exists yet, so none of the at-rest protections are real.
- The recovery key flow is designed but unbuilt, so encrypted export cannot be
  relied on as a backup.
- No `VACUUM` on delete, so deleted rows may persist in free pages.
- No integrity check on the database — corruption would surface as a decode
  failure rather than a clear diagnostic.
- Nothing beyond the model and catalog has been security-reviewed, because
  nothing beyond that is written.
