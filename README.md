<img src="assets/icon.svg" width="64" height="64" alt="">

# amity

Home of **Phren**, a small artificial creature that hatches from one real moment of your life,
lives a life of its own on your iPhone, and remembers what the two of you go through.

It is an experiment with one question: can a person genuinely come to care about something
artificial, in a way that makes their life better rather than smaller?

- No chat. It does not speak human language.
- No guilt. It never dies of neglect; long absence means hibernation and a glad reunion.
- No manipulation. No streaks, timers, notifications asking you back, or paid affection.
- Private. It keeps derived signals ("mostly orange, dim"), never pictures or sound.
- It stays itself. A Phren is its frozen origin plus an append-only log of its life. Replaying
  that log reproduces it exactly, and updates never rewrite an existing Phren's nature.

Read the [design spec](docs/spec.md) for the full picture.

## Status

v0, the seed: hatching from a camera moment, a body that breathes, looks and moves with intent,
inner pressures and wants, touch (stroke, poke, hold, rough handling), trust and familiarity,
memory with firsts, a life while you're away that leaves traces, hibernation, and an inspector.

## Layout

| Path | What |
| --- | --- |
| `PhrenCore/` | Swift package: the creature's whole life. Foundation only, runs anywhere Swift does. |
| `App/` | The iOS app (SwiftUI). `project.yml` is the XcodeGen source. |
| `docs/` | The design spec. |
| `AGENTS.md` | How people and coding agents work here, including the determinism contract. |

## Build

Requires Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
swift test --package-path PhrenCore      # the life core and its golden tests
cd App && xcodegen generate && open Phren.xcodeproj
```

Hidden gestures: a long, still press on empty space opens the inspector; a quick double tap
beside it is praise for what it just did.

## License

Licensed under either of [Apache License, Version 2.0](LICENSE-APACHE) or
[MIT license](LICENSE-MIT), at your option. Unless you explicitly state otherwise, any contribution
you intentionally submit for inclusion in this work, as defined in the Apache-2.0 license, is dual
licensed as above, without any additional terms or conditions.
