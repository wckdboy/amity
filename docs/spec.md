# Phren — Design Spec v0.2

Dec 4, 2026 · William Dearwolf · supersedes [v0.1](spec-v0.1.md)

## What changed from v0.1

- **Scope.** Phren is a personal experiment: one person, one iPhone, one creature. App Store
  release is a possible later step, so a few choices are made now to avoid painting it into a
  corner (see *Later: App Store*). Everything else that only matters for other users is parked.
- **Determinism contract.** New section. It resolves v0.1's contradictions between on-device AI,
  a "learned, growing" origin space and the rule that identity is sacred.
- **One simulator.** Catch-up while you are away runs the same simulation as live time, so there
  is no second code path to drift.
- **Absence never lowers trust.** v0.1 said a long disappearance makes it shy. That is a soft
  guilt mechanic and contradicts principle 1. Only how it is *treated* can lower trust.
- **Concrete first mechanisms and aliveness metrics.** "Open spaces" stays the goal; v0 says what
  is actually built so it can be judged.
- **Honest privacy wording.** Some senses need Apple's servers (WeatherKit, place lookups,
  ShazamKit). The rule is now "nothing personal leaves the device except these named lookups."
- **Citations fixed** (Heider and Simmel, Wikipedia domains); unverified claims marked.

## North star

Phren is a small artificial creature that hatches from one real moment of your life, grows from
what your iPhone senses of your world, lives a life of its own, and remembers what the two of you
go through.

It is an experiment with one question: **can a person genuinely come to care about something
artificial, in a way that makes their life better rather than smaller?** The person is me.

**Success looks like**

- I open it because I want to, not because something told me to.
- After two weeks I can describe its personality in my own words, and some of it surprises me.
- I would feel a real sense of loss if it were deleted.
- My life outside the phone is the same or better: more walks, more curiosity, not more screen time.

**Phren is not**

- A chatbot in a costume. It does not speak human language.
- A chore. It never dies of neglect and never guilt-trips.
- A slot machine. No streaks, timers, loot boxes or paid affection.
- A surveillance device. What it knows about my life stays on my phone.

## Psychology of attachment

| Finding | Evidence | What Phren does with it |
| --- | --- | --- |
| Motion creates minds | Heider and Simmel, [*An experimental study of apparent behavior*](https://www.jstor.org/stable/1416950), American Journal of Psychology, 1944: viewers read intentions into moving triangles. | Behavior is shown mostly through movement: hesitation, approach, retreat, pauses. Motion comes from goals, not clips. |
| Cuteness triggers care | Lorenz's baby schema; [Glocker et al. 2009](https://pmc.ncbi.nlm.nih.gov/articles/PMC3260535). | Hatchlings start round, big-eyed and soft, then mature into stranger, more individual forms. |
| Labor leads to love | [The IKEA effect](https://dash.harvard.edu/handle/1/12136084), only when the effort succeeds. | You shape it through the life you show it. Nothing you did together is lost. |
| Inner life beats reactivity | [Creatures](https://en.wikipedia.org/wiki/Creatures_(video_game_series)): behavior emerged from biochemistry and neurons. | Behavior emerges from drives, mood-like states and learning, not scripts. |
| People grieve machines | [Aibo funerals](https://www.npr.org/sections/thetwo-way/2018/05/01/607295346/in-japan-old-robot-dogs-get-a-buddhist-send-off). | The bond must be protected: export, no forced endings. |
| Identity breaks hurt | Replika users grieved personality changes ([De Freitas et al.](https://arxiv.org/abs/2412.14190)). *A Harvard Gazette piece cited in v0.1 (Sept 2026, 54,861 posts) is unverified.* | Updates never overwrite a Phren's nature or memories. See *Determinism contract*. |
| Guilt drives use, then burnout | [Tamagotchi effect](https://en.wikipedia.org/wiki/Tamagotchi_effect). | It hibernates instead of dying, and is glad to see you. |
| Care can point outward | Finch ties a pet's growth to self-care. | Phren thrives when your real life is full. |

**The loop:** notice → be surprised → share a moment → remember it together → see it change
because of you. Every feature feeds one step or it does not ship.

**What kills attachment:** predictability, obvious scripts, nagging, paywalled affection, and
catching it faking (for example, claiming to remember something it doesn't).

**Builder's bias.** I built it, so the IKEA effect inflates my own sense of attachment. Counter
it with things I can't talk myself into: predictions written before sessions, daily steps, and
whether I open it unprompted. See *Living with it*.

## Prior art

| Predecessor | Got right | Got wrong | Take |
| --- | --- | --- | --- |
| Tamagotchi (1996) | Always with you; ritual | Death by neglect | Ritual yes, punishment no |
| [Creatures](https://en.wikipedia.org/wiki/Creatures_(video_game_series)) (1996) | Genome, biochemistry, emergent behavior | Desktop-bound, fiddly | Build mechanisms, not behaviors |
| Aibo (1999) | Treated as family | Stranded when repairs ended | Never let outside events end it |
| [Neko Atsume](https://en.wikipedia.org/wiki/Neko_Atsume) (2014) | Life happens while closed; mementos | Collection, not relationship | Return to evidence, not reports |
| Peridot (2023) | Procedural DNA, AR | Free-to-play economy; cosmetic uniqueness | Uniqueness comes from your life |
| Finch | Care for pet = care for self | Habit tracker in disguise | Point outward, never a to-do list |
| Replika (2017) | Memory creates attachment | Silent personality changes | Identity is never overwritten |

## A life, not a feature set

- **Emergence over authorship.** Build what it is made of; let what it does fall out.
- **Open spaces over fixed slots.** Traits, moods, sounds and stages are continuous spaces. v0
  starts with a small fixed set of dimensions (below) and may add more for *new* creatures.
- **Adaptation both ways.** It adapts to me. I adapt the mechanisms to what works, but only for
  creatures born under the new rules, or for the existing one if I explicitly choose to migrate it.

**The test for any idea:** does it make Phren more *alive* (surprising, coherent, its own) and
more *mine* (shaped by my life, remembering it)?

## Determinism contract

This is the technical form of "identity is sacred". Code that breaks it does not merge.

1. **A life is its origin plus its history.** A Phren is a frozen genome plus an append-only event
   log. Replaying the log under the creature's rule version reproduces its state exactly, bit for bit.
2. **The origin is frozen at birth.** The hatching moment is turned into explicit numbers
   (body, temperament, voice, seed) once. Later improvements to that derivation, or any learned
   space of forms, only affect future creatures.
3. **Rules are versioned per creature.** Simulation rules live in a numbered rule set. A
   creature records which version it lives under. Changing behavior means adding a new version;
   old versions are frozen and guarded by golden tests.
4. **Everything nondeterministic is input.** Anything from the outside world, including on-device
   model output (thoughts, dreams), is recorded as an event and never regenerated on replay.
   Internal randomness comes from a seeded generator whose state is part of the creature's state.
5. **Portable arithmetic.** The life core uses only IEEE `+ − × ÷`, `sqrt`, `min` and `max` on
   `Double`, plus integers. No `exp`, `sin`, `pow` or other system math library calls, whose
   results can differ between OS versions.
6. **Time is integers.** Simulation time is whole seconds since birth. Local time of day comes
   from a logged UTC offset, not the device's time zone setting.
7. **Snapshots for speed, log for truth.** Snapshots let the app start fast. Replay from birth must
   always agree with them; the inspector can check this.
8. **Memory claims must be real.** Any imagined thought that references memories may only reference
   memory IDs that exist at that moment. Others are rejected before they reach the log.
9. **Harmful-bug fixes are opt-in.** If a rule version turns out to cause distress (stuck uneasy,
   unable to sleep), the fix ships as a new rule version that I choose to migrate the creature to.
   The migration is itself an event, so the history shows when its nature changed.

## Origin

A Phren begins as a moment. What the phone perceives at hatching (colors, brightness, time,
later sound, place type and weather) becomes the seed of who it is.

- **Potential, not destiny.** The seed sets tendencies; life decides which surface.
- **Legible enough.** Its palette visibly comes from the moment, so the link is felt, not just stated.
- **Continuity.** The origin never moves; it is what lets everything else change without it
  becoming someone else.

## Inner life

**Body.** Grown from the genome, moved by simulated physics. Posture, breath and fidgets come from
the inner state. The body's moment-to-moment motion is a *view* of the creature, not part of its
identity, so it may use its own randomness and run at display rate.

**Inner states.** A weather system of coupled pressures. v0 has six: arousal, valence, curiosity,
fatigue, unease and warmth. They relax toward the genome's baselines, push on each other and react
to events. These are names for us, not moods it displays as labels.

**Wants.** Soft pulls that build over time and are eased by acting: rest, closeness, novelty, play,
solitude and making. They color what it does and never punish me.

**Mind.** Each choice weighs wants, states, habits and the moment, with genome-set unpredictability.
Habits drift toward what has gone well. On-device AI may later act as its imagination (thoughts,
dreams as structured data, logged as events) but never speaks for it in human words.

**Memory.** It keeps what mattered and lets the rest fade. Firsts are kept. Memories surface in
behavior. It never claims to remember what it doesn't (contract rule 8).

## Becoming someone

- **Character without categories.** Tendencies may be tracked internally; never shown as a type.
- **Quirks are the soul.** Small unexplained habits from rare tendencies plus chance.
- **Taste that forms** by association, and can flip.
- **Growth without a ladder.** Shifts triggered by time and life together (see *Growing up*).
- **Firsts** are noticed, kept and return as anniversaries.
- **Stays itself.** Change is gradual and continuous.

## The bond

- **Earned, not granted.** Familiarity and trust grow from what actually happens.
- **Treatment, not absence.** Rough handling lowers trust and it becomes shy; patience repairs it.
  Being away never lowers trust. After a long absence it may be sleepy or slow to wake, but the
  reunion is warm.
- **Reading each other.** It learns rhythms from signals I allow and never names my feelings.
- **A shared language** of sounds, gestures and symbols grows over time (later).
- **Never a substitute.** It is curious about people around me; its warmth points outward.

## A life of its own

- **Time passes for it too.** While I'm away it sleeps through my night and stays busy by day.
- **Evidence, not reports.** I return to traces: things gathered, built, half-finished.
- **Pursuits, invention and a little mystery.**
- **Reunions** depend on how long I was gone and who it is. Long absence means hibernation,
  then a slow, glad waking.

## Growing up

A Phren hatches as a single cell and grows, following a jellyfish's real life cycle (planula, ephyra, medusa). Growth is a continuous path, not a ladder: one
`maturity` value and a body that develops along it. Its phases are names we give to regions of
that path, not levels it is promoted through.

| Phase | Roughly | Body | What it can do |
| --- | --- | --- | --- |
| Cell | hatching to about a day | One luminous ciliated cell (a planula). It drifts, divides inside itself and turns toward light and warmth. | Feels light, touch, warmth and time |
| Larva | days to about two weeks | A tiny eight-armed star (an ephyra) that pulses. It swims, explores and starts to collect. | Every sense, pocket ones included (walks, places, my day); makes its first traces |
| Juvenile | weeks | A young medusa: the bell closes, tentacles, oral arms and pigment come in. It plays, builds and grazes its world. | Learns likes; anticipates me |
| Adult | months | A medusa with a pulsing bell and long trailing tentacles, its form shaped by the genome *and* by how it lived. | Tends its world; builds lasting things |
| Elder | a year and more | Slower and calmer, with a patina and the largest memory. It keeps changing very slowly. | Keeps its world; anniversaries |

**Time and life together.** Each phase needs a minimum of lived time *and* enough life:
nourishment, distinct experiences and treatment. A Phren that is fed light, music, walks and care
grows sooner than one that only waits. Neither can be rushed past the time floor.

**Nourishment.** Growth runs on an energy budget, filled by:
- **Light**, through the symbionts in its skin: real ambient light and daylight.
- **Food** it grazes from its world (see *Its world*).
- **Care**: gentle touch, being held, being looked at.
- **My life outside**: steps walked, places visited, weather lived through. It thrives when my life
  does (principle 4).

**Shaped by its life.** The body's development is the genome's tendencies bent by experience,
for example:
- much music gives more vivid combs;
- much light gives more pigment;
- being carried often gives a longer, more streamlined body;
- much touch gives softer, longer tentacles.

Two Phrens from the same moment grow apart.

**No regression, no harm.** Without nourishment growth pauses; it never reverses and never hurts.
Phrens never die (principle 1).

## Its world

Phren lives in a small world: a pool of water and light that is part of its state, replayed like
everything else.

- **Water**: clarity, warmth, oxygen and nutrients. Warmth follows the season and the real weather.
- **Light**: day and night from local time, brightened or dimmed by the real light around the phone.
- **Life in it**: a few patches of glowing flora (algae, moss, plankton) whose biomass grows with
  light and nutrients and is grazed. Simple, bounded, coupled dynamics.
- **Seasons** follow the real calendar where I live.

**Ecology runs both ways.**
- **It changes its world:**
  - grazing thins a patch, so it has to roam;
  - its waste and its glow feed the flora;
  - its traces become substrate where gardens and reefs grow;
  - overgrazing one place pushes it to wander and lets that patch recover.
- **The real world changes it:**
  - real rain brings nutrients;
  - sound sets the water rippling;
  - my touch stirs the water and oxygenates it;
  - a new place brings new drift-life.

**No neglect.** When I'm away long, the world goes into a winter: the flora retreat into spores and
the water clears. They regrow when I return. Nothing dies of my absence.

The world's state lives in the life core with the creature, under the determinism contract. Its
dynamics step coarsely (per minute, per hour while hibernating) to stay cheap.

## Physics

The moment-to-moment world is simulated, not animated. This is the app layer, a view that never
writes creature state.

- **Water**:
  - a cheap flow field of curl noise, currents, the creature's wake and touch vortices that carries
    motes, plankton and the body;
  - buoyancy and drag on everything.
- **Gravity is the phone's**:
  - tilt the phone and the water sloshes, the creature drifts and settles;
  - shake it and everything swirls.
- **Soft bodies**:
  - tentacles and fringes as constrained chains;
  - the body deforms under touch and currents.
- **The world reacts to touch**: a fingertip makes a current; a stroke leaves a wake.

## Sensing the world

Only public iOS APIs, mostly while open. Raw input is processed in memory and discarded; only
derived signals ("sound: rain, 0.8") are stored.

| Sense | Source | Phren receives | Leaves the device? | Phase |
| --- | --- | --- | --- | --- |
| Time | System clock | Time since birth, local time of day | No | Seed |
| Touch | Touchscreen | Stroke, poke, hold | No | Seed |
| Sight (hatching) | Camera, one frame | Palette, brightness | No | Seed |
| Weather | WeatherKit | Rain, snow, sun, wind, temperature band | **Yes: location to Apple** | Next |
| Movement | Core Motion | Walking, running, transit, stillness, steps (about 7 days of history kept by iOS) | No | Next |
| Hearing | SoundAnalysis | Sound classes, loudness | No | Later |
| Sight (live) | Vision | Object classes, novelty | No | Later |
| Place | Core Location visits | Place novelty (salted hashed cells, still sensitive); place type | **Place type lookup: yes** | Later |
| Music | ShazamKit | Song identity (tempo needs own analysis) | **Yes: audio signature to Apple** | Later |
| Body rhythm | HealthKit | Sleep window, activity level | No | Later |
| Space | ARKit, RealityKit | Room mesh | No | Later |
| Others | Nearby Interaction, Multipeer | Another Phren nearby | Peer to peer | Parked |

**Pocket-first.** The richest senses (camera, microphone) need the screen on, which works against
"more life outside the phone". Growth should lean on senses that work with the phone in a pocket:
time, weather, movement, place visits.

**Privacy rule:** nothing personal leaves the device except the lookups marked above, and each
has a switch. Creature data lives on the device under iOS file protection.

## Aesthetic direction

A living thing glimpsed through glass: soft, luminous, a little alien, never cartoonish.

- **Look:** between deep-sea creature, moss and soap bubble. Translucent skin, glow that pulses
  with mood. Palette from the hatching moment. The interface is nearly invisible.
- **Motion:** it hesitates, peeks, double-takes and approaches in curves. Simulated, not looped.
  Slow, heavy, soft movement reads as alive; mechanical easing reads as UI.
- **Sound (later):** a small breathy voice and a signature song from the genome.
- **Haptics (later):** a heartbeat when held, a purr when stroked, never as notifications.

## Technical architecture

Native Swift. The whole creature runs offline on the iPhone.

| Layer | v0 | Later |
| --- | --- | --- |
| Life core | `PhrenCore` Swift package: genome, inner state, wants, mind, bond, memory, traces, event log, replay. Pure value types, no Apple frameworks beyond Foundation. 1-second tick. | More dimensions, new rule versions |
| App | SwiftUI, iOS 26, XcodeGen project | Widgets, App Intents |
| Rendering | SwiftUI `Canvas` at display rate | Metal SDF raymarching at half resolution with MetalFX upscaling |
| Imagination | Event type and validation only | Foundation Models, guided generation, logged as events |
| Storage | One JSON creature file in Application Support, complete file protection | iCloud backup |
| Inspector | Debug sheet: states, wants, bond, memories, traces, replay check | Fast-forward, compare origins |

**Why a 1-second tick.** Inner life changes over seconds and minutes, and moment-to-moment motion
belongs to the body layer. At 1 Hz a week away is about 600,000 cheap steps, so catch-up runs the
same simulation as live time. Hibernation after three days away switches to hour-long steps; that
switch is itself determined by the creature's state, so replay follows it exactly.

**Device.** My own iPhone. The imagination layer needs Apple Intelligence; keep it swappable.

## v0: the seed

The smallest thing that could make me care:

1. Hatch from one real moment (camera frame palette and brightness, plus time).
2. A body that breathes, looks around, drifts toward and away from me, sleeps.
3. Inner states and wants that shift and drive what it does.
4. Touch: stroke, poke, hold. Trust and familiarity that grow or dip from treatment only.
5. Memory of what mattered, with firsts kept.
6. A life while I'm away, leaving traces I find when I return; hibernation after long absence.
7. An inspector for me, the builder.

Then live with it for two weeks before adding senses beyond time, weather and movement.

## Aliveness metrics (for the inspector and tests)

- **Repetition:** how often the same action sequence repeats within a day. Lower is better, to a point.
- **Divergence:** two creatures from similar moments, fed the same events, should drift apart.
- **Coherence:** inner states should change smoothly, not flicker.
- **Life while away:** traces created per day of absence; not zero, not a flood.

## Living with it

- Hatch it at a moment that matters, then keep my hands off the behavior code for a while.
- Before opening it, write one line predicting what it will be doing. Mismatches are surprise.
- Weekly: Do I open it because I want to? Did it surprise me? Can I describe who it is? Would I
  miss it? Did my life outside the phone get better or worse? If worse, change the design.

## Principles (non-negotiable)

1. **No guilt.** It never dies, sickens or suffers from neglect. Absence → hibernation → glad reunion.
2. **No manipulation loops.** No streaks, login rewards, timers, notifications asking me back.
3. **Affection is never for sale.**
4. **It points outward.** It thrives when my life does.
5. **It has its own life.** It ignores me sometimes.
6. **Honest about what it is.** Never claims to be human or to remember what it has lost.
7. **Identity is sacred.** See the determinism contract.
8. **It outlives the code.** Its file is exportable JSON and the source is mine.
9. **Private by construction.** See the privacy rule.
10. **Endings with dignity.** Releasing it is a ritual with a keepsake, never a delete prompt.

## Later: App Store

Not now. Choices that keep the door open:

- Personal data only enters through one perception module, so network lookups can be listed and
  switched off.
- The creature file format is versioned from day one.
- No private APIs; no reliance on continuous background running.
- Before a release, revisit: privacy disclosures, the "What Phren can sense" screen, minors and
  vulnerable users, HealthKit review guidelines, open or closed source.

## Open questions

- [ ] One Phren for life, or can I hatch again? (For the experiment: one.)
- [x] Does it ever age out after years? No death. Past adulthood it becomes an elder and keeps
  changing slowly (see *Growing up*). Whether an elder can seed a new life is open.
- [ ] How much should it learn about my days?

## Sources

- [Heider and Simmel 1944, American Journal of Psychology](https://www.jstor.org/stable/1416950)
- [Glocker et al., Baby schema in infant faces](https://pmc.ncbi.nlm.nih.gov/articles/PMC3260535)
- [Norton, Mochon, Ariely, The IKEA effect](https://dash.harvard.edu/handle/1/12136084)
- [Grand, Cliff, Malhotra, Creatures technical report (1996)](https://www.sussex.ac.uk/informatics/cogslib/reports/csrp/csrp434.pdf)
- [Creatures (video game series)](https://en.wikipedia.org/wiki/Creatures_(video_game_series))
- [Tamagotchi effect](https://en.wikipedia.org/wiki/Tamagotchi_effect)
- [NPR: Aibo funerals](https://www.npr.org/sections/thetwo-way/2018/05/01/607295346/in-japan-old-robot-dogs-get-a-buddhist-send-off)
- [De Freitas et al., Identity discontinuity in human-AI relationships](https://arxiv.org/abs/2412.14190)
- [Neko Atsume](https://en.wikipedia.org/wiki/Neko_Atsume)
- [Apple Foundation Models framework](https://developer.apple.com/documentation/foundationmodels)
