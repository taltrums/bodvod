# BodVod 1.0 App Store release checklist

Release checklist reviewed November 11, 2026. Sleep, tips and build results updated December 13, 2026. Check each item against the build you intend to ship.

**Release scope.** Free iPhone strength planner and workout log, portrait, iOS 17 or later. The main flow works offline and requires no account. Lead with the recovery- and equipment-aware plan and the explanations for each exercise and weight. Optional tips require StoreKit product setup and sandbox testing. Exercise videos open through external links. The iPhone app can read sleep that Apple Watch and other devices share with Apple Health. A standalone watchOS app is outside this release.

**Verified locally on December 13.** The iOS simulator and unsigned iPhone Release builds succeeded. The Release app includes the BodVodRestActivity extension. All 428 tests passed with 9,146 assertions. Simulator checks covered Today, Workout, Recovery at larger text sizes and Sleep & lifestyle with sample data. The updated privacy page is generated locally. Verify the published page, a complete workout and watch import on a real device, the signed archive and App Store Connect setup before submitting.

**Earlier checks.** On an iPhone 18 Pro simulator, Welcome and Today rendered, and a sample draft reopened with its logged set after a simulated file access failure. The 1024×1024 app icon had no alpha. The website, privacy, support and terms URLs returned HTTP 200 during the November review.

## 1. Close the release blockers

- [ ] **Check sleep on a paired iPhone.** Open Today → Sleep & lifestyle, choose Use Apple Health and allow Sleep. Sync the watch, tap Read again and compare the wake date, duration and available stages with Health. Log a night manually and clear the override to verify the watch reading returns. With Health off, check manual sleep and Daily log still work.
- [ ] **Check the rest timer in the signed build.** Verify that the archive embeds `PlugIns/BodVodRestActivity.appex`. Start a rest timer during a workout, lock the phone and check the Live Activity.
- [ ] **Verify Apple Health on an iPhone.** Health readings and workout IDs now stay in memory. A detected workout opens the manual logger, where users enter the session details and confirm their own sets. BodVod removes previously stored Health workout IDs, and nothing read from Health is written to the database, so the workout directory stays in device backups and a new phone keeps its history. Test the draft on a real device, including an update and an iCloud backup restore. [Apple App Review Guidelines §5.1.3](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research) · [Apple iCloud Backup documentation](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup)
- [x] **Replace the embedded player with an external link.** The offline exercise guides remain available in BodVod. Verify a few links on the signed build and complete App Privacy from the shipped data flows. [Apple App Privacy](https://developer.apple.com/app-store/app-privacy-details/#additional-guidance)
- [ ] **Verify workout draft recovery on a device.** BodVod now surfaces draft errors, retries failed writes, and keeps drafts it cannot read because of a temporary storage problem. Test force quit and locked-device transitions.
- [x] **Make restores atomic.** One transaction commits sessions, profile and recovery settings. The import preview shows settings changes and can restore them even when sessions match. The test harness injects a failed recovery write and verifies rollback and retry. The archive currently covers workout history, profile and recovery settings.
- [x] **Scope out timed and distance-based movements for 1.0.** These guides remain in the catalog, with an explanation of the logging limit. New workouts and routines skip movements that require time or distance.
- [ ] **Verify first run and logger accessibility.** Welcome offers Quick Start and Restore Backup. Both setups ask for age, gender and bodyweight ("Prefer not to say" counts), the numeric fields have distinct VoiceOver names, and the set controls reflow with larger touch targets. Complete the workout flow on a small iPhone with VoiceOver and large text.

Today now previews up to three exercise names in the workout card.

## 2. Configure the account, build and compliance

- [ ] Confirm active Apple Developer Program membership, current agreements and the App Store Connect roles needed to upload and submit. Create or verify the iOS app record with the explicit bundle ID `dev.taltrums.bodvod`, primary language and a stable SKU. Confirm the intended team and enable HealthKit for that App ID if retained. [Create an app record](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)
- [ ] Confirm the shipping version and choose a build number higher than previously uploaded builds for that version. Archive **BodVod** in **Release** for a generic iOS device with distribution signing. In Organizer, validate the archive and upload to App Store Connect with symbols. Inspect the signed entitlements, purpose strings, icon, privacy manifest and resource bundles. This review used the unsigned build. Apple’s upload minimum is Xcode 26 with iOS SDK 26 as of November 2026. The announced April 2027 minimum is the iOS 27 SDK. Both are separate from BodVod’s iOS 17 deployment target. [Apple SDK requirements](https://developer.apple.com/news/upcoming-requirements/?id=04282026a) · [Apple submission guidance](https://developer.apple.com/app-store/submitting/)
- [ ] Use Organizer’s **Generate Privacy Report** on the archive. Check the required-reason API inventory, then complete App Privacy from the shipped data flows. On-device processing by itself does not count as collection. Exercise video links open outside the app. [Apple privacy manifests](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests) · [Apple App Privacy](https://developer.apple.com/app-store/app-privacy-details/)
- [ ] Answer export compliance for encrypted backups, which use CryptoKit AES-GCM. Set `ITSAppUsesNonExemptEncryption` only after confirming the correct declaration and any territory-specific paperwork. Complete the declaration in time for TestFlight. [Apple export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/)
- [ ] Set **Health & Fitness** as the primary category. Answer the current age-rating questionnaire based on the shipping app, including any applicable health and web content questions. A 13+ override is an option if it matches the intended audience and the questionnaire produces a lower rating. Complete **Declare Regulated Medical Device** if offered in the U.S., UK or EU/EEA under Health & Fitness. Keep the listing and exercise copy in the app’s general fitness scope. [App information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/) · [Medical device status](https://developer.apple.com/help/app-store-connect/manage-app-information/declare-regulated-medical-device-status/)
- [ ] Choose countries and regions and resolve any prompts or permits shown for them. Complete the DSA trader-status declaration. If declaring as a trader for EU availability, verify the business contact details that Apple displays publicly. Review Apple silicon Mac and Apple Vision Pro compatibility availability explicitly. Smoke-test iPhone compatibility mode on iPad if available. [Apple DSA guidance](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/) · [Compatible device testing](https://developer.apple.com/help/app-review/before-submitting-for-review/test-compatible-devices)
- [ ] Review content rights for all bundled exercise images, videos, character art and any screenshot assets. Keep the RepDB attribution visible and check the provenance of any derived images. Answer Content Rights in App Store Connect based on the release contents. [RepDB terms bundled in the repo](../Packages/BodVodKit/Sources/BodVodUI/Resources/ExerciseGuides/LICENSE-DATA.md) · [Apple App Review Guidelines §5.2](https://developer.apple.com/app-store/review/guidelines/#intellectual-property)
- [ ] Deploy the regenerated pages in `site/public`. Compare the live privacy policy with the in-app text. Open the URLs logged out and verify the support email is monitored. [Privacy](https://taltrums.github.io/bodvod-site/privacy.html) · [Support](https://taltrums.github.io/bodvod-site/support.html) · [Terms](https://taltrums.github.io/bodvod-site/terms.html)

### If tips ship

- [ ] In **Business**, have the Account Holder accept the Paid Apps Agreement and complete tax and banking setup. [Apple agreements](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements/)
- [ ] Create all three consumables with exact IDs `dev.taltrums.bodvod.tip.small`, `dev.taltrums.bodvod.tip.medium` and `dev.taltrums.bodvod.tip.large`. Set localized display names, descriptions, pricing, availability and review screenshots. The local `TipJar.storekit` file is a test fixture. Attach the first set of products to the same submission as version 1.0. [Submit an In-App Purchase](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase/)
- Custom tip reuses the Small tip product with a quantity of 1–10; it does not need a fourth product. At a US Small tip price of $4.99, the selectable totals range from $4.99 to $49.90. Verify the displayed localized total and the App Store confirmation agree.
- [ ] Test prices, success, cancellation, pending approval, failure, retry and a second tip after reopening the sheet. Verify that tips unlock nothing and that the app works when product loading fails. If skipping tips, remove both the settings entry and the post-workout prompt from the shipping build and align the copy. [TipJar.swift](../Packages/BodVodKit/Sources/BodVodUI/TipJar.swift#L60)

## 3. Test the candidate

Run the project harness and an unsigned Release build before creating the signed candidate. The CI workflow currently builds the iOS simulator in Debug. Add a Release compile gate and a UI smoke test for the core loop as coverage grows.

```sh
make test
xcodebuild -project BodVod.xcodeproj -scheme BodVod -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/release-check \
  CODE_SIGNING_ALLOWED=NO build
```

- [ ] **Fresh install and first workout.** On the smallest supported iPhone screen and a current iPhone, generate a plan, start it, log and edit a set, finish, and see exactly one session in History. Test bodyweight-only equipment, kg and lb, constraints and swaps, an empty plan, and a device without Apple Intelligence. Repeat the core flow in Airplane Mode.
- [ ] **Session survival.** Force quit after logging, reopen during rest, background and lock the phone, and finish twice quickly. Inject or simulate a draft or history write failure and verify the UI and saved data after relaunch. Test an update over an existing data set and current draft. Exercise both a current iOS version and the oldest supported iOS version.
- [ ] **History and backups.** Export and restore JSON and `.bodvod` onto a second install. Try the wrong key, a corrupt file, a previous-format archive, a duplicate import, conflicting sessions and a settings-only change. Confirm that records and progression match after edit, delete or restore. Explain which data is removed by Delete All Workouts and which settings remain.
- [ ] **Permissions and accessibility.** Grant, deny, revoke and partially grant Apple Health on real hardware, and check the plan with no readings. Verify Face ID, passcode fallback and app-switcher cover. Check that lock-screen rest previews match the privacy expectations set by the app. Test notifications, camera, microphone, Photos and offline sharing. Complete the entire workout flow with VoiceOver and large text in light and dark mode.
- [ ] **Media and commerce.** If shipped, verify video links on Wi-Fi, cellular and offline, including a removed or non-embeddable clip. Exercise the sandbox IAP cases above using TestFlight. Check that optional features can fail without interrupting the workout flow.
- [ ] **TestFlight.** Upload the signed candidate, complete beta test information, test internally and then invite a small group to use BodVod for real workouts. A first external build goes through TestFlight review. Collect reports on time to first logged set, confusing prescriptions, and any lost or duplicated sessions. Submit the same tested build or repeat the relevant checks for a replacement. [Apple TestFlight workflow](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)

## 4. Prepare the product page

| Field | Draft or action |
| --- | --- |
| App name | BodVod, subject to availability in App Store Connect |
| Subtitle | Strength Planner & Log |
| Primary category and price | Health & Fitness, free |
| Promotional text | Get a strength plan for the equipment you have, see why each lift was picked, and log your workout offline. |
| Keywords | `lifting,gym,sets,reps,progressive overload,recovery,barbell,dumbbell,training` |
| URLs | Use the published support and privacy pages above. Use the [BodVod website](https://taltrums.github.io/bodvod-site/) as Marketing URL if desired. |
| Remaining fields | Enter copyright, reviewer contact details, content rights, age rating and any supported localizations. Use Apple’s standard licence unless a custom EULA has been deliberately selected. |

**Draft description**

> BodVod builds your next strength workout from what you’ve trained, how you’re recovering, and the equipment you have. See why each lift was picked, what to lift next, and how your plan changes as you log.
>
> Start a suggested workout or build your own. Log sets and rest times, swap exercises when equipment is busy, and review personal records and strength trends. Save routines, follow offline exercise guides, and take an encrypted backup of your workout history.
>
> Log sleep by hand or bring in sleep your watch shares with Apple Health. Track daily habits and compare them with your next night's sleep and how you feel the next day.
>
> The core planner and workout log work offline. BodVod requires no account or subscription.

**Screenshots.** Use the final app with fictional training data. Capture five portrait screenshots in this order.

1. Today with a full suggested plan and a clear start action. **Know what to train today.**
2. The explanation for an exercise or load. **See why each lift was picked.**
3. The active logger showing the current set and previous performance. **Log sets as you lift.**
4. A populated Progress chart or Recovery view. **See your strength build.**
5. A routine, equipment picker or offline form guide. **Make the plan yours.**

Apple currently lists an iPhone Dynamic Island medium screenshot set in its requirements. Use an accepted portrait size such as 1206 × 2622 and check the slots shown for your uploaded build in Media Manager. Use PNG or JPEG without transparency, up to 10 screenshots per size. iPhone Duo screenshot requirements for builds using SDK 27.1 or later are announced for April 2027. [Apple screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) · [App Store Connect metadata reference](https://developer.apple.com/help/app-store-connect/reference/app-information/required-localizable-and-editable-properties/)

## 5. Submit and release

- [ ] In App Store Connect, select the tested build, check metadata and screenshot previews, and add a reachable reviewer contact. Provide the core walkthrough below and the optional-feature instructions that apply. Declare accessibility support only after testing it. [Apple accessibility labels](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/manage-accessibility-nutrition-labels)
- [ ] Choose manual release for version 1.0 so approval and the public launch can happen separately. Select **Add for Review**, confirm the correct build and any first IAPs in the draft, then select **Submit for Review**. Respond to review messages in App Store Connect and retest any requested changes on a replacement build. [Apple submission workflow](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/)
- [ ] After approval, release when support is ready. Confirm that the listing appears in the selected regions, install the public build, complete a workout, and test support, privacy and tips if included. Replace the website’s “Coming soon” calls to action with the App Store link. Monitor TestFlight feedback, App Store reviews, support and Organizer crash reports during launch week.

**Draft App Review notes**

> BodVod is a strength workout planner and log. No sign-in is required. On first launch, complete setup, open Today and start the suggested workout. In Workout, mark a working set complete and finish the workout. The saved session appears in History. The planner and logging work offline, and the app starts with an empty history.

> Open Today → Sleep & lifestyle → Log manually to enter sleep without a watch. Daily log lets you record habits. Apple Health is optional. Sleep, heart rate variability and resting heart rate support trends, habit comparisons and training suggestions. Steps count toward character rewards, and detected workouts can prompt you to log a session. Health readings and comparisons stay in memory. BodVod saves Health preferences, the day step rewards began and data you enter yourself, including sleep times, habit answers and notes. Saving finished workouts to Health as Strength Training is a separate opt-in setting.
>
> Settings → App → Tip jar offers three optional consumable tips. Custom tip lets you choose 1–10 units of the Small tip. Tips grant no features or coins.

For YouTube, name one exercise verified on the candidate and explain what happens after Play. For local personalization, note device eligibility and the standard planner fallback. For encrypted backups, point to the Data area in Settings after saving one workout.

## Product priorities after 1.0

Before mentioning audio glasses, pair the intended glasses with an
iPhone, select them in Settings > App > Voice and test prompts, a complete
workout, supersets, interruptions, disconnects, the privacy lock, and the foreground
and background transition. Check wired or USB-C earphones and AirPods the same way.
This feature uses iOS audio routing and speech synthesis. Confirm Ray-Ban Meta Gen 3 behavior on hardware.
Test voice logging the same way: in a workout tap Say a set, allow the microphone and
speech recognition, and say sets through the glasses' microphone, AirPods and the
iPhone's own microphone, in a quiet room and with gym noise. Check that a device
without on-device English recognition keeps it off, and that Undo restores the set.

1. **Time available today.** Put a 20/30/45/60-minute picker beside Today’s estimate using the existing time-budget logic. Keep the usual session length and an active workout intact. Later, let people shorten the remaining plan and preview which exercises or sets will drop while preserving every completed set.
2. **Complete backup and restore.** Include saved routines and relevant local settings in a versioned format. Support settings-only exports, and keep old backup files readable. A restore path on Welcome makes this useful on a replacement phone.
3. **Lock Screen rest timer.** Add a Live Activity with the countdown and a return-to-workout action. Hide workout details when the privacy lock is on. Keep the local rest alert for devices or settings where Live Activities are unavailable.
4. **Custom exercises.** Let users log local exercises and include them in routines, history and backup. Require the equipment, muscle and movement information the engine needs before a custom exercise can appear in generated plans.
