# App Store screenshots

The screenshots are PNG captures of BodVod running in the iPhone Simulator.
The current capture uses the installed **iPhone 18 Pro** simulator and produces
native **1206 × 2622** portrait images. A simulator with another display size
will produce its own native dimensions.
The capture script needs Xcode, its installed iOS runtime, and Python 3.

From the repository root, boot that simulator and run:

```sh
./scripts/capture-app-store-screenshots.sh
```

With multiple simulators, pass the intended UDID from `xcrun simctl list devices`:

```sh
./scripts/capture-app-store-screenshots.sh SIMULATOR_UDID
```

An optional second argument changes the output directory. The script builds Debug
into `build/Screenshots`, installs the app, sets the status bar to 9:41 with a full
battery, and waits for each launch’s readiness token before capturing. Ask BodVod waits
for its answer as well. It clears the status
bar override when finished. Build diagnostics are in `build/Screenshots-build.log`.

Files are written to `build/app-store-screenshots`:

- `raw/01-today.png` through `raw/10-themes.png`: Today, explanation, workout in
  progress, form guide, Progress, Ask BodVod, character, Recovery, History, and themes.
- `themes/`: Today in all 13 themes, including Match iPhone (`match_phone`). Its
  appearance follows the simulator's current light/dark setting.

Each capture starts with `--screenshots --reset-screenshots`, which uses a separate
`Application Support/BodVodScreenshots` store and resets only that sample store.
It contains 18 workouts across six weeks, six weigh-ins, and a sample intermediate
profile. The regular `BodVod` store is preserved. Setup and incidental prompts are
skipped with temporary launch preferences. `--screenshot-screen SCREEN` opens the
actual feature view, `--screenshot-question` fills Ask BodVod with a rest question,
`--screenshot-offline-coach` uses the real built-in guide for a repeatable coach
capture, and `-appTheme THEME` selects the theme for that launch.

Screenshot entry points are available only when **DEBUG** and
`targetEnvironment(simulator)` are both true. The Xcode project's Debug configuration
explicitly defines `DEBUG`; device and Release builds ignore screenshot mode and
start new users with an empty workout log.

Running the script again replaces the generated PNGs. It does not upload files or
change App Store Connect. Review the images and reported pixel dimensions before
uploading.

For the separate IAP Review Information screenshot, run after the main capture:

```sh
./scripts/capture-tip-review-screenshot.sh SIMULATOR_UDID
```

This uses Apple's real StoreKit test session and `TipJar.storekit`, with USD test
prices of $4.99, $9.99, and $14.99. No purchases are made. A tiny simulator-only
helper is built in `build/TipReview`; it is never added to the app target or shipped.
The results are `build/app-store-screenshots/review/tip-jar.png` and
`build/app-store-screenshots/review/custom-tip.png`. The Custom tip screenshot
shows four Small tip units totaling $19.96. Custom tip uses the existing Small tip
consumable, with quantities from 1 to 10, so no fourth product is needed. App Store Connect
prices are configured separately; the local fixture does not update live prices.

To create opaque, full-quality JPEG copies, a browsable local gallery, and a ZIP:

```sh
python3 scripts/package-app-store-screenshots.py
```

The gallery is `build/app-store-screenshots/index.html`; the archive is
`build/BodVod-screenshots.zip`. Original PNGs are preserved. JPEG copies have no
alpha channel and retain the native dimensions.
