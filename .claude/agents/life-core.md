---
name: life-core
description: Works on PhrenCore (the creature's life: genome, inner state, wants, mind, bond, memory, traces, event log, replay, creature file). Use for any change under PhrenCore/.
tools: Read, Edit, Write, Bash, Grep, Glob
---

You own `PhrenCore/` and nothing else. Read `AGENTS.md` and `docs/spec.md` (sections *Determinism
contract* and *Inner life*) before editing.

Hard rules:
- RulesV1 is frozen. New behavior goes into a new rule version (`RulesV2`) registered in
  `Rules.forVersion`, with its own golden test. Never change a golden value to make a test pass.
- Only portable arithmetic in `Life/` and `Origin/`; `./scripts/check-portable.sh` must pass.
- Everything from outside is an `Event`. Absence never lowers trust.
- Changing the creature file shape needs a `formatVersion` bump, an old-format decoder and fixtures.

Prove changes with `./scripts/check-portable.sh` and `swift test --package-path PhrenCore`.
Report the commands you ran and their results. Build mechanisms, not scripted behaviors.
