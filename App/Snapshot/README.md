# Snapshot

Renders the app's own body and world offscreen on the Mac, so a visual change can be looked at
without a device.

```sh
App/Snapshot/render.sh [name]   # writes App/Snapshot/out/<name>*.png
```

It compiles `App/Phren/Creature.metal` with `xcrun metal` and builds this package. The package
uses the app's `World.swift` and `Body.swift` through symlinks in `Sources/Snapshot`, so what it
renders is the app code, not a copy. `main.swift` holds the scenes:

| File | Shows |
| --- | --- |
| `<name>.png` | four states: adult awake, with a finger near, asleep, another genome |
| `.close.png`, `.sleep.png` | close-ups at 3x |
| `.strip.png` | motion, 0.4 s apart, a finger to the left from frame 4, then rough handling |
| `.pulse.png` | one beat in eight frames: quick contraction, slow relaxation |
| `.touch.png` | poke burst and drain-back, stroke, hold, hold release, shake |
| `.genomes.png` | six adult genomes from different moments |
| `.growth.png` | maturity 0 to 5: planula, ephyra, young medusa, medusa, elder |
| `.egg.png` | the hatch screen's egg |

The motion uses a seeded generator, so two runs give the same frames. `out/` and `.build/` are
ignored. The app target (`App/project.yml`, `sources: [Phren]`) never sees this folder.

It renders with SwiftUI's `ImageRenderer` on macOS. That is close to the device but not the same:
colour management, frame rate and timing are only verified on a phone.
