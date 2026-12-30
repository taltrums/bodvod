# Security

Scope: a single-user iOS and watchOS app holding personal training history on
device. No server, no account, no third party.

**Current state:** the engine, SQLite persistence, an iOS app, and a macOS SwiftUI
host all exist. On iOS the database and its sidecars carry the `completeUnlessOpen`
Data Protection class, an optional Face ID lock covers the app and its app-switcher
snapshot, encrypted `.bodvod` backups exist with a written-down recovery key, and the
database is integrity-checked on every open. What remains open is under
[Known gaps](#known-gaps).

This section has gone stale twice. The first time it claimed no persistence and no app
existed; the second time it still said "no iOS target yet" for weeks after the iOS
target shipped — which quietly turned the Data Protection gap from latent to live on a
real phone. "Known gaps" is the artifact you read to decide whether security work is
outstanding, so a version that under-reports the attack surface is worse than none.
**Update this file in the same change as the code it describes.**

Legend: ✅ true today · 🚧 designed, not built · ⬜ planned

## Threat model

What is actually being protected, and from whom. Being explicit here is what stops
security work from drifting into theatre.

| Asset | Threat | Realistic? | Control |
|---|---|---|---|
| Workout history, bodyweight | Someone picks up an unlocked phone | **Yes** — the likeliest scenario by far | Optional Face ID lock, auto-lock timeout, app-switcher cover ✅ |
| Workout history | Phone lost or stolen while locked | Yes | iOS Data Protection; DB, sidecars and the workout-in-progress file at `completeUnlessOpen` ✅ |
| Workout history | Read from a backup file left in iCloud Drive or email | Yes | `.bodvod` backups sealed with AES-GCM ✅ |
| Everything | Third-party SDK exfiltration | **Eliminated** | Zero external dependencies ✅ |
| Everything | Network interception | **Eliminated** for app data | No networking code sends app data; exercise video links open in the browser or YouTube app ✅ |
| App integrity | Malicious import file | Yes | Size checked before reading, schema version before decoding, full validation before any write ✅ |
| Backup key | Key lost, data unrecoverable | Yes — the most likely *real* failure | Displayable recovery key with a typo-catching checksum ✅ |
| Workout history | Database silently damaged | Yes | `quick_check` on every open; refused and left untouched ✅ |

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
- **Traffic analysis.** The app sends no traffic of its own. Watching a video demo
  tells YouTube that this video was watched, from this IP address.

## Controls that are true today

### No dependencies

✅ `BodVodKit` has **zero** external Swift packages — Apple frameworks only. There
is no supply chain to audit or pin, and no transitive dependency can start phoning
home in a minor version bump. `Package.swift` declares no `dependencies` array at
all, so this is structurally enforced rather than merely observed.

### No networking

✅ **The app makes no network requests of its own.** No `URLSession`, no sockets, no
analytics, no crash reporting, no remotely-fetched exercise images. Nothing is
uploaded, and there is no code path that could upload anything. The one exception is
the video demo below, which is YouTube's page, not a request the app makes.

This is the single largest security property here, and it is nearly free: it follows
from there being nothing to synchronise.

⚠️ **One user-initiated link:** exercise guides link to their illustration source
(`repdb.co`). It hands off to the system browser on an explicit tap. The app does not
connect to the host, and sends nothing — no identifier, no training data. The host
learns your IP because your *browser* requested a page, exactly as if you had typed
the address. The destination is shown in the UI before you tap.

**Video links open outside BodVod.** Some exercise guides link to YouTube. The
system opens the video in the browser or YouTube app when the user taps it. The
link contains the video ID. The offline guide works without opening it.

⚠️ **The tip jar talks to the App Store, through StoreKit, and only once opened.**
Opening it (`Sources/BodVodUI/TipJar.swift`) asks Apple for the tips' local prices,
and leaving a tip is an ordinary App Store purchase handled by iOS. That is Apple's
system talking to Apple, with Apple's privacy terms; BodVod hands it three product
ids and nothing else. Until someone opens the tip jar, StoreKit is not asked for
anything. At launch the app only listens, locally, for a tip finished while it was
closed. The one-time prompt is decided on the device from the install date and the
number of saved workouts, and that decision goes nowhere.

The app bundles guide illustrations locally, so it does not fetch them. `grep` for
`URLSession` still returns nothing; `WKWebView` appears only in the video demo. This is called out precisely because an earlier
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

## Controls built on the device

### Data at rest ✅

`BodVodSecurity/StoreProtection.swift`, applied by `SQLiteWorkoutStore` on open and
on every flush. The database lives in the app container with
`FileProtectionType.completeUnlessOpen` — readable while the app holds it open,
unreadable once the device locks.

**The class goes on the directory and on the `-wal`, `-shm`, and `-journal` sidecars
as well as the database.** SQLite creates the sidecars after the main file and they
inherit nothing from it, and in WAL mode the `-wal` file is where recent writes live —
protecting `bodvod.sqlite` alone would protect the container and not the contents. New
files inherit the directory's class, and the class is re-applied whenever the store
flushes on the way to the background, which catches any sidecar created since open.
Applying it is best-effort rather than fatal: a store that cannot set its class still
saves, which beats a phone that silently falls back to memory.

`.complete` was rejected because a background Watch sync needs to write while
locked. `.completeUntilFirstUserAuthentication` (the iOS default) was rejected
because it stays readable for the rest of the boot after a single unlock.

Deliberately **not** using SQLCipher or a comparable encrypted-database library:
it would add a large third-party dependency to defend against an attacker who
already has your unlocked device. The wrong trade, given the no-dependencies
property above is worth more.

### App lock ✅

Settings → Privacy. Optional Face ID / Touch ID via `LocalAuthentication`'s
`.deviceOwnerAuthentication` policy, so a failed Face ID falls back to the passcode
rather than locking you out. Ask again immediately, or after 1, 5, or 15 minutes in
the background (`AppLockPolicy`, tested without a device). A clock moved backwards
locks rather than dodging the timeout. While the lock is on, an opaque cover replaces
the app whenever it is not in the foreground, so the app-switcher snapshot shows the
cover instead of your log. On the phone the cover is a window of its own
(`PrivacyCoverWindow.swift`) above the app's, so it also hides whatever is presented
over the main screen — a workout opened from History, the share screen, the share
sheet, the camera — and nothing under it can be used while Face ID asks; the
keyboard is dismissed and keys and VoiceOver move to the cover as it goes up. Coming
back from the background, it stays up until the timeout has been checked, so an app
that is about to lock never shows for a frame first. Turning the lock on or off asks
first.

The setting lives in `UserDefaults`, not the profile: it is a fact about this device,
not your training, and has no business travelling inside an export.

Optional because mandatory biometrics on a gym app is friction that gets the
feature switched off. The threat is a curious housemate, not a nation state. The lock
is an interface control — the at-rest protection above is what holds when the phone
itself is locked.

### Encrypted backups ✅

Settings → Your data → Encrypted backup. `BodVodSecurity/EncryptedArchive.swift`. A
`.bodvod` file is the plain JSON export, sealed:

```
"BODVOD" ‖ format version (UInt16 LE) ‖ nonce (12) ‖ ciphertext ‖ tag (16)
```

- `AES.GCM` (256-bit) from CryptoKit — authenticated encryption, so tampering is
  detected rather than silently decrypted into garbage.
- **The header is authenticated as associated data**, so a file cannot be relabelled
  as another format version without the open failing.
- Size, magic, length, and version are all checked before any key is tried, so an
  unrelated or truncated file is refused with a clear reason.
- A fresh random nonce per seal: the same history never seals to the same bytes.
- Key generated randomly, stored in the Keychain as
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` — never synced to iCloud
  Keychain, never carried to a new phone by a device backup. (The unsigned macOS host
  cannot use the data-protection keychain, so there it lands in the login keychain.)
  Writing it updates the item in place rather than deleting and re-adding it, so
  there is never a moment with no key.
- Archive format version tracked separately from the data schema version, since
  how bytes are sealed can change without the payload shape changing.

**The recovery key is what makes this safe to rely on.** Settings → Your data → Show
recovery key, after authenticating, displays the key as 55 Crockford base32
characters in groups of five, with a two-byte checksum. Crockford has no I, L, O, or U
and reads `O` as zero and `I`/`L` as one, so handwriting survives; the checksum
turns a mistyped character into "check for typos" instead of a baffling decryption
failure. Importing a backup this device's key cannot open asks for the recovery key; a
new phone with no key of its own then adopts it, so the key already written down keeps
working. The first-launch introduction walks through all of this — make a backup, write
the key down, restore on a new phone — and offers to show the key on the spot, because
the moment someone needs it is after the phone is already gone. Losing years of training history to a lost device is a far more likely harm
than anyone stealing it — encryption that can permanently destroy your own data is a
bug.

Plain JSON export remains available and unencrypted by design — data ownership means
being able to read your own file without this app.

### Import hardening ✅

Parsing untrusted files is the one genuine attack surface, since an import may come
from anywhere. Therefore (`DataTransfer.archive(from:)`, `TransferSection`):

- The file's size is checked **before it is read**, so a huge file is never loaded.
- Encrypted backups: envelope checked, then authenticated decryption, before the
  JSON inside is looked at.
- Schema version checked first; newer-than-supported is refused, not guessed at.
- Size and record-count caps before allocation, so a crafted file cannot exhaust
  memory.
- Full validation *before* anything is written, so a partial import cannot leave
  the database half-migrated, and the user sees exactly what would change first.
- Picked files are opened with security-scoped access on iOS, rather than failing
  outright outside the app's own container.

### Database integrity ✅

`SQLiteWorkoutStore` runs `PRAGMA quick_check` on every open, **before anything
writes**, so a damaged file is refused as it is rather than "repaired" by a migration
or a WAL switch rewriting its header. A file that is not a database at all fails the
same check. The error is `StoreError.corruptDatabase`, the file is left byte-for-byte
untouched so it can be recovered, and the app says so on the Today screen and in
Settings — including that nothing logged will be saved until it is fixed — instead of
quietly running on an in-memory store.

A history that opens but cannot be read — one workout that no longer decodes, say — is
still refused rather than half-read, and Today says so, with the details in Settings.
The history and each setting are read on their own (`AppModel.load`), so one that
cannot be read hides none of the others. Nothing unreadable is written over, either:
running on defaults was the dangerous part, since the next save from Settings, a
readiness check-in, or one "never suggest this" would have written the defaults over
a profile a fixed update could still read. Those saves skip it, and Today says that
changes are used but not kept, until it is replaced on purpose: from Settings (which
asks first), by importing a backup, or by deleting everything. Routines are read
before every change, so one that cannot be read refuses the change. Export and import
are off while the history cannot be read, since a backup made then would leave it
out; a backup made while the settings cannot be read says it holds the ones in use.

### Deleting for real ✅

`PRAGMA secure_delete=ON`, set explicitly: SQLite's default is off, and some builds
use `FAST`, which zeroes deleted content only where that costs nothing extra — so the
overflow pages of any workout past a few kilobytes were unlinked and left in plain
text. Measured on this schema, a 7 KB session left 23 readable copies after being
deleted and checkpointed under `FAST`, and none under `ON`. Deleting a workout or a
routine also checkpoints straight away, because in WAL mode the main file keeps the
old pages until then; an edit's old version is cleared by the checkpoint the app does
whenever it leaves the foreground. `StoreSuite` reads the raw file bytes to check
both, as it does for deleting everything, which additionally `VACUUM`s.

Store writes inside a transaction never `await`, so nothing else on the store's actor
can run in the middle of one, and the template list is changed in a single
read-change-write transaction.

### What the app does not know — surfaced in the UI

The optional Health readings and manual log cannot tell BodVod whether a movement
is contraindicated for someone. The interface explains this limitation in
a compact note on the Today screen where loads are actually prescribed, and the full
version in Settings. Someone reading a licence file before their first workout is not
who a disclaimer needs to reach.

### Privacy manifest ✅

`Apps/BodVodIOS/PrivacyInfo.xcprivacy` declares no tracking, no tracking domains, no
collected data, and no required-reason API use.

### Sharing a workout ✅

A share card or video is drawn and encoded on the device from `ShareSummary`, which
carries workout facts only — exercises, sets, volume, time, records — and never
bodyweight, readiness, or notes. Nothing is uploaded; it goes only where the person
sends it through the share sheet. The camera and microphone are asked for only when
someone chooses to take a photo or film a clip, and picked photos and videos come
through the system picker, so the app never reads the library. Working copies are
written to one temporary folder with the store's `completeUnlessOpen` class, never into
the database or a backup; the folder is emptied when a new share begins and by "Delete
everything", and a picked or filmed clip is deleted as soon as the overlay is made.

## Planned controls

### HealthKit ✅

After the user opts in, BodVod requests read access to sleep analysis, HRV
(SDNN), resting heart rate, step count, and workouts. Each type is optional.
Apple Health readings stay in memory, including the 30-day sleep history,
sleep stages, source names, overnight HRV, and daily resting heart rate. The
app calculates comparisons with logged habits on the device and excludes both
the comparisons and the readings from the database and BodVod backups.

The profile stores up to 400 daily lifestyle entries. The user's habit answers,
custom labels, notes, and manually entered sleep times travel with the profile
in JSON exports, encrypted backups, and any device backup that includes the app.

Saving workouts to Apple Health is a separate opt-in. Each finished workout is
saved as Strength Training with start, end and BodVod's session id
(`HKMetadataKeyExternalUUID`, so a retry never saves twice). A detected workout
can open the manual logger, where the user enters the details and sets.
Preferences record the on/off switch, the permission version,
whether the invitation was shown and when step coins began. A dismissed workout is
remembered only as the day it was dismissed, not by its Health identifier. The
workout directory stays in device backups (see Known gaps).

### Watch link ⬜

`WatchConnectivity` payloads validated and size-bounded on both ends. The Watch is
a trusted peer, but a malformed payload must not crash the phone app.

## Known gaps

Honest list of what is *not* handled:

- **The macOS demo host stores history in plaintext.** macOS has no Data Protection
  classes for an unsandboxed app, so `StoreProtection` is a documented no-op there.
  The parent directory is `drwx------`, which keeps other local accounts out, but any
  process running as this user can read the store. No file mode fixes same-user
  access.
- **Plaintext-at-rest reaches device backups, deliberately.** Excluding the database
  from backup was reviewed and *rejected*: it would trade a small confidentiality gain
  for a real availability loss — a restore or a new phone would come back with every
  setting intact and no training history. On iOS the backup's own encryption and the
  file's protection class carry that risk; the encrypted `.bodvod` backup is the
  answer for a copy you keep yourself.
- **Lose both the phone and the recovery key, and encrypted backups are gone.** That
  is the price of the key never leaving the device, and it is why the recovery key is
  shown with a warning and why plain JSON export still exists.
- **The recovery key can be screenshotted** while it is on screen. It is shown only
  after authenticating, only until you hide it, and never once the app leaves the
  foreground — so it is not in the app-switcher snapshot even with the lock off — and
  it is hidden while the screen is recorded or shared. On the phone, copying it puts
  it on this device's clipboard only, for two minutes (`RecoveryKeyText`). But the app
  cannot stop a screenshot.
- **The Keychain store is not exercised by the test runner.** The data-protection
  keychain needs an entitlement the unsigned runner lacks, so tests use an in-memory
  store behind the same protocol. The real one is exercised only by running the app.
- **No automatic backups.** Encrypted backups are made when you tap the button.
  The one automatic copy is local: before a schema migration changes a database
  that already holds data, the store copies it to `bodvod.sqlite-before-migration`
  beside it (`SQLiteWorkoutStore.writeMigrationSnapshot`). It is plaintext like the
  database, gets the same protection class, replaces any earlier copy, and is
  removed by "Delete all workouts". It guards against a bad migration, not a lost
  phone, and restoring from it is manual.
- **The integrity check reports; it does not repair.** A damaged database is refused
  and left intact for recovery, but restoring it is manual — from a backup, or with
  the SQLite tools.
