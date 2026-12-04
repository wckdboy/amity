# On-device tests

Runs Phren's tests on a real iPhone: PhrenCore's own suite (the golden fingerprints on the
phone's chip), app unit tests, UI tests and performance tests. Everything is in the
`PhrenDeviceTests` scheme. The `Phren` scheme, which CI builds, has no test targets.

| Target | What | Host |
| --- | --- | --- |
| `PhrenCoreDeviceTests` | `PhrenCore/Tests/PhrenCoreTests`, compiled in place, plus `GoldenOnThisDevice`, which prints the computed golden values (`PHREN-GOLDEN ...`) | `PhrenTestHost` |
| `PhrenAppTests` | test-mode path isolation, `SenseGate`, the `Hearing` beat detector, `Form` bounds, frame statistics | `PhrenTestHost` |
| `PhrenUITests` | the app in test mode: hatch, touches, praise, inspector and replay, background/foreground, 60 s soak, relaunch; `PhrenPerformanceTests`: 20 s `measure()` and a 3-minute thermal run | Phren |

`PhrenTestHost` (`sh.amity.phren.testhost`) is a separate, empty app. Devices can't run test
bundles without a host app, and hosting them in Phren would open the owner's creature.

## Test mode keeps the real creature safe

The UI tests launch Phren with `-PhrenTestMode`. Without that argument the app behaves normally.

- The creature lives in `Library/Application Support/PhrenTest/`. `TestMode.creatureFile` has a
  precondition that stops it from resolving to `Phren/phren.creature.json`, and `TestModeTests`
  covers this.
- `-PhrenTestReset` deletes `PhrenTest/` and nothing else. `-PhrenTestHatch` hatches from the
  current time and a fixed palette, without the camera.
- No sense starts, so there are no permission prompts. Voice and haptics are off. Nothing is
  written to user defaults. The screen stays awake.
- The creature's accessibility value carries a `key=value;...` probe that the tests read: event
  counts, where the bell is on screen, fps, frame-time percentiles, GPU time and thermal state.
  Every 15 s a perf line is also appended to `PhrenTest/perf.log`.

Reinstalling over the app keeps its data. Never uninstall Phren to reset a test: `-PhrenTestReset`
does that.

## Run

Replace `<DEVICE_ID>` with the phone's UDID (`xcrun devicectl list devices`). Keep the phone
unlocked. A run fails with `Locked` errors if it locks.

```sh
cd App && xcodegen generate

# Everything (about 10 minutes):
xcodebuild test -project Phren.xcodeproj -scheme PhrenDeviceTests \
  -destination 'platform=iOS,id=<DEVICE_ID>' -allowProvisioningUpdates \
  -resultBundlePath /tmp/phren-device.xcresult

# One part:
#   -only-testing:PhrenCoreDeviceTests
#   -only-testing:PhrenAppTests
#   -only-testing:PhrenUITests/PhrenUITests
#   -only-testing:PhrenUITests/PhrenPerformanceTests

# Summary, and the attachments (probe values, thermal samples):
xcrun xcresulttool get test-results summary --path /tmp/phren-device.xcresult
xcrun xcresulttool get test-results tests --path /tmp/phren-device.xcresult
xcrun xcresulttool export attachments --path /tmp/phren-device.xcresult --output-path /tmp/phren-attachments
```

The golden values computed on the phone appear in the log as a `PHREN-GOLDEN machine=... ` line.

## Metal System Trace

Launch the app in test mode, then record. Keep `-PhrenTestMode` in the arguments: without it
the app opens the real creature.

```sh
xcrun devicectl device process launch --device <DEVICE_ID> --terminate-existing \
  -- sh.amity.phren -PhrenTestMode -PhrenTestReset -PhrenTestHatch
xcrun xctrace record --device <DEVICE_ID> --template 'Metal System Trace' --all-processes \
  --no-prompt --time-limit 20s --output /tmp/phren.trace
xcrun xctrace export --input /tmp/phren.trace --toc
xcrun xctrace export --input /tmp/phren.trace \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="displayed-surfaces-interval"]'
```

`--attach <pid|name>` could not find the app on iOS 27.2.1 and Xcode 27.2, so record all
processes and filter on `Phren` in the export. The useful tables are
`displayed-surfaces-interval` (frames on screen) and `metal-gpu-intervals` (GPU time per encoder:
scene, jelly, bloom, composite, MetalFX).

The per-frame signpost (subsystem `sh.amity.phren`, category `Frame`, name `Frame`) covers the
CPU side of each frame (update and encode) and is always on. Its cost is negligible when nothing is
recording.

## Release build afterwards

The tests install a Debug build. To put the normal app back without touching its data:

```sh
xcodebuild -project Phren.xcodeproj -scheme Phren -configuration Release \
  -destination 'generic/platform=iOS' -allowProvisioningUpdates -derivedDataPath /tmp/phren-release build
xcrun devicectl device install app --device <DEVICE_ID> \
  /tmp/phren-release/Build/Products/Release-iphoneos/Phren.app
```
