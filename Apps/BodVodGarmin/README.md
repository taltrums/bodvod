# BodVod for Garmin

The iPhone builds one strength workout. The watch guides you through it,
records a Garmin strength activity and returns your logged sets to BodVod.
Once the plan is on the watch you can train without the phone.

This is a Connect IQ development app. It has no public store listing. The
[manifest](manifest.xml) lists the intended round watches. A listed device
still needs a build using its profile and a test on the watch.

## Install a development build

1. Install the [Garmin SDK Manager](https://developer.garmin.com/connect-iq/sdk/).
   Sign in, download a Connect IQ SDK and install the profile for your watch
   under Devices. Set up a developer key using
   [Garmin’s getting started guide](https://developer.garmin.com/connect-iq/connect-iq-basics/getting-started/).
   Keep the private key outside this repository.
2. Open this folder in VS Code with the Monkey C extension. Run **Monkey C → Build
   for Device**. Alternatively run the commands below from this folder with the
   SDK tools on your path. Substitute your device ID and key.
3. Follow [Garmin’s sideload instructions](https://developer.garmin.com/connect-iq/connect-iq-basics/your-first-app/)
   to copy the device-specific `BodVod.prg` into `GARMIN/APPS` on the watch.
4. Pair the watch with Garmin Connect on iPhone. Install the **BodVod** target
   from `BodVod.xcodeproj` on the same iPhone. Xcode fetches Garmin’s
   [official iOS package](https://github.com/garmin/connectiq-companion-app-sdk-ios).
5. In BodVod open **Settings → Profile → Garmin → Choose watch in Garmin Connect**.
   Select one device. Allow Bluetooth when asked.

```sh
DEVICE=fr265
KEY="$HOME/.garmin/developer_key.der"
mkdir -p bin
monkeyc -f monkey.jungle -d "$DEVICE" -y "$KEY" -o bin/BodVod.prg -l 1 -r
```

## Log a workout

1. Open BodVod on your watch. On iPhone start today's plan, a saved routine or
   a custom workout. Make your changes before logging any sets. Tap **Send to
   Garmin** on the Workout tab. Check the title and set count on the watch.
2. Press **Start** or tap to select. Use **Up/Down** or vertical swipes to
   cycle through actions. **Log set** accepts the displayed prescription.
   **Reps**, **Weight** and **RIR** edit the current set. Adjust with the same
   controls and select to apply. RIR is how many reps you had left. Weight
   follows the phone's unit at handoff and is per hand for paired dumbbells.
3. The watch counts down rests, including shorter warm-up rests. Use **+30 sec**
   or **End rest** as needed. **Skip set** advances without logging. **Undo**
   goes back one step, including a skipped step.
4. Select **Finish** or press Back while logging. Optionally rate the session
   from 1 to 10. Select **Save workout**. At least one working set is required.
   Back cancels an edit or confirmation.
5. Keep both apps open nearby until the watch says **Saved**. If the phone
   was away, reopen both and choose **Sync again** on the watch. On iPhone
   check **Workout → History**. You can correct individual sets there.

## Recovery and limits

- One plan at a time, up to 20 exercises and 48 sets. This version supports
  manually logged rep-based workouts. Choose exercises, swap them, add sets
  and set up supersets before sending. There is no live phone mirror, automatic
  rep counting or import of unrelated Garmin activities.
- The iPhone saves the prescription in its protected workout draft. The watch
  saves progress after each set. **Resend plan** on the phone is safe for the
  same draft. A different plan cannot overwrite the watch copy.
- Keep the phone draft until sync finishes. **Return to phone logging** gives
  the phone a fresh workout ID and abandons sync for the old ID. Only use this
  if you intend to lose the watch changes. **Discard** on the watch asks for
  confirmation. Discarding the pending copy leaves a previously saved Garmin
  activity alone.
- If the watch app closes, choose **Resume** to recover logged sets. The
  Garmin FIT recording restarts, so the earlier sensor trace can be missing.
  If FIT recording fails, the watch still lets you log sets for BodVod.
  Garmin Connect receives the strength activity and available sensor data.
  Detailed set logging goes directly to BodVod. BodVod skips writing this
  session to Apple Health to avoid duplicating a Garmin Connect export.
- Both sides use the manifest UUID, also in `Apps/BodVodIOS/GarminBridge.swift`.
  A watch result is accepted only for the matching draft. The phone sends
  a save receipt after writing history. A repeated result for a saved ID
  gets another receipt without overwriting edits.

## Verify

From the repository root run `FILTER=Garmin make test`. For the watch test,
run the commands below from this folder with the simulator open and the
device and key variables from above.

```sh
monkeyc -f monkey.jungle -d "$DEVICE" -y "$KEY" -o bin/BodVodTest.prg -l 1 -t
monkeydo bin/BodVodTest.prg "$DEVICE" -t
```

Test Bluetooth on a paired watch and iPhone. Send a routine with a warm-up and
a superset, disconnect the phone, edit a load and skip a set. Finish offline,
reconnect and retry sync. Verify one history entry with the edited numbers,
the correct workout times and no skipped set. Verify a strength activity in
Garmin Connect. Repeat with a resend during logging and an interrupted save.
