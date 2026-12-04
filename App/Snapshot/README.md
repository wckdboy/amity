# Snapshot

Renders the app's own 3D `Renderer` and `BodyModel` offscreen on the Mac, so a visual change can be
looked at without a device, and measures GPU frame time.

```sh
App/Snapshot/render.sh [name]   # writes App/Snapshot/out/<name>*.png and prints GPU times
```

It compiles `App/Phren/Renderer.metal` and `App/Phren/Egg.metal` into one library with
`xcrun metal` and builds this package. `Sources/Snapshot` holds symlinks to the app's `Body.swift`,
`Scene.swift`, `Renderer.swift`, `Meshes.swift`, `Flora.swift`, `Surface.swift`, `Expression.swift`, `Dreams.swift`, `DreamLight.swift` and `World.swift`, so what it
renders is the app code, not a copy. `main.swift` holds the scenes, and `ExpressionScenes.swift` the body-language ones:

| File | Shows |
| --- | --- |
| `<name>.png` | four full frames: adult awake, with a finger near, asleep, another genome |
| `.close.png` | a framed close-up: refraction, depth of field |
| `.sleep.png` | asleep, framed |
| `.strip.png` | motion, 0.4 s apart, a finger to the left from frame 4, then rough handling |
| `.pulse.png` | one beat in eight frames: quick contraction, slow relaxation with overshoot |
| `.touch.png` | poke burst and drain-back, stroke, hold, hold release, shake |
| `.genomes.png` | six adult genomes from different moments |
| `.growth.png` | maturity 0 to 5: planula, ephyra, young medusa, medusa, elder |
| `.life.png`, `.life.wide.png` | a real RulesV2 life, hatched as a cell and lived with scripted light, music, touch, a face and walks, at days 0, 1, 5, 20, 60 and 400 |
| `.world.png` | its world: high summer, deep winter after a long absence (both real lives), then grazed and lush (the same life's patches, staged in the harness) |
| `.tilt.png` | the phone level, tipped right, held, tipped back and left, shaken, settled |
| `.daynight.png`, `.daynight.close.png` | the same creature at noon and in a dark room (the world's light staged) |
| `.camera.png` | the documentary camera over 50 s of an adult's day |
| `.wake.png`, `.ripple.png` | the jet wake across two beats; the surface rippling after a poke |
| `.flora.png` | every flora kind on one seabed (kinds staged), by day and by night |
| `.egg.png` | the hatch screen's egg (a SwiftUI shader) |
| `.feelings.png` | body language (`ExpressionScenes.swift`): calm, excited, afraid, sleepy, joyful, curious, shy, content, staged by pressures |
| `.light.png` | the light language: greeting, joy, curiosity, fear, contentment, sleep, its song, a first, a thought, the beat, eye contact, face down |
| `.startle.png` | a sudden loud sound: before, the flinch, fleeing, curled, settled |
| `.dreams.png`, `.dreams.shapes.png`, `.dreams.tone.png`, `.dreams.strip.png`, `.dreams.cell.png` | dreams (`DreamScenes.swift`, `DreamLight.swift`): each memory motif mid-dream, each shape, troubled to warm, one whole dream wide (fade in, camera push, fade out), and on a new cell. `render.sh dreams` renders only these |

GPU times are taken from `MTLCommandBuffer.gpuStartTime`/`gpuEndTime` over 240 frames at
1320x2868, at native scale and at the shipping 0.67 scale with MetalFX. A Mac GPU is not an iPhone:
read them as relative figures only.

The motion uses a seeded generator, so two runs give the same frames. `out/` and `.build/` are
ignored. The app target (`App/project.yml`, `sources: [Phren]`) never sees this folder.
