# "Hey Meta, start BodVod" (developer build)

This branch adds Meta's Wearables Device Access Toolkit so that saying
**"Hey Meta, start BodVod"** on Meta AI glasses opens BodVod's workout and starts
listening for a set, as if Say a set was tapped. Meta marks voice invocations as
experimental, and apps that use them can't be published yet. So this stays off `main`
and out of the App Store build until Meta opens publishing.

## One-time setup

1. **Xcode 26.4 or newer.** The toolkit needs Swift 6.3.
2. **Developer Mode in the Meta AI app.** Open Settings > App Info, tap the app
   version five times, then turn on Developer Mode.
3. **Register BodVod in the Wearables Developer Center** at
   https://wearables.developer.meta.com/ with your Meta account. Create a project for
   the bundle ID `dev.taltrums.bodvod`, turn on the Voice Invocation permission, and
   set the spoken app name to `BodVod`. Meta's docs say the launch phrase is
   "Hey Meta, start {app name}" and the name must not contain "AI".
4. **Build this branch to your iPhone** from Xcode
   (`git fetch origin && git checkout -B feature/hey-meta origin/feature/hey-meta`).
   The first build downloads Meta's package.
5. In BodVod, open **Settings > App > Voice**, turn on **Log sets by voice**, then tap
   **Connect Meta glasses**. The Meta AI app opens. Approve BodVod there, and you're
   sent back.

## Using it

Start a workout. Then, with the glasses on, say "Hey Meta, start BodVod". BodVod
opens the workout and listens. Say the set, like "bench press, 60 kilos, 8 reps". It
logs the set, starts the rest, and reads it back through the glasses if spoken prompts
are on.

## What to check

- Whether it works with the iPhone locked or in a pocket. Meta's docs say the launch
  "launches or foregrounds" the app, but iOS may not let an app start the
  microphone from the background.
- Whether the launch arrives when BodVod was closed, not just in the background.

## Privacy

Meta's toolkit analytics and crash reporting are turned off in
`Apps/BodVodIOS/Info.plist` (`MWDAT > Analytics/CrashReporting > OptOut`). The launch
carries no words. The set itself is still heard by BodVod's own on-device speech
recognition. Before any public release, the privacy policy would need a line about
the Meta connection, and the App Store privacy answers would need a check.
