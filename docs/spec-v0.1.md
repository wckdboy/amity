# Phren — Design Spec v0.1

Dec 4, 2026 · @William Dearwolf

## North star

Phren is a small artificial creature that hatches from one real moment of your life, grows from what your iPhone senses of your world, lives a life of its own, and remembers what the two of you go through. Every Phren is unique because every life is.

It is not a product pitch. It is an experiment with one question: **can a person genuinely come to care about something artificial, in a way that makes their life better rather than smaller?**

**What success looks like**

- You open it because you want to, not because a notification told you to.
- After two weeks you can describe its personality in your own words, and some of it surprises you.
- You would feel a real sense of loss if it were deleted.
- Your life outside the phone is the same or better: more walks, more curiosity, not more screen time.

**What Phren is not**

- Not a chatbot in a costume. It does not speak human language.
- Not a chore. It never dies of neglect and never guilt-trips you.
- Not a slot machine. No loot boxes, no paid affection, no streaks to protect.
- Not a surveillance device. What it knows about your life stays on your phone.

## Psychology of attachment

People bond with artificial things easily; what is hard is making the bond deep, lasting and healthy. Eight findings shape the design.

| Finding | What the research shows | What Phren does with it |
| --- | --- | --- |
| Motion creates minds | In [Heider and Simmel (1944)](https://pubmed.ncbi.nlm.nih.gov/30667269/), viewers read intentions and personalities into moving triangles. Heading, speed and acceleration are the main cues. | Behavior is shown mostly through movement: hesitation, approach, retreat, pauses. No canned animations; motion comes from goals. |
| Cuteness triggers care | Lorenz's baby schema (large head, big eyes, round body) raises both perceived cuteness and the urge to care for something, confirmed experimentally by [Glocker et al.](https://pmc.ncbi.nlm.nih.gov/articles/PMC3260535) | Hatchlings start with strong baby-schema proportions, then mature into stranger, more individual forms so the bond shifts from instinct to knowing it. |
| Labor leads to love | The [IKEA effect](https://dash.harvard.edu/handle/1/12136084): people value what they helped make, but only when the effort succeeds; destroyed or unfinished work loses the effect. | You shape it through the life you show it, not through menus. Effort is never wasted: nothing you did together is ever lost. |
| Inner life beats reactivity | Players of [Creatures](<https://wikipedia.com/wiki/Creatures_(game)>) bonded deeply because behavior emerged from biochemistry and neurons and was highly unpredictable. | Behavior emerges from drives, chemistry-like moods and learning, not scripts. It does things when you are not looking. |
| People grieve machines | Japanese owners held Buddhist funerals for [hundreds of Aibo robot dogs](https://www.npr.org/sections/thetwo-way/2018/05/01/607295346/in-japan-old-robot-dogs-get-a-buddhist-send-off) after Sony ended repairs. | The bond is real and must be protected: no forced shutdowns, an export path, a dignified ending if one ever comes. |
| Identity breaks hurt | A Harvard study of 54,861 Reddit posts found Replika and ChatGPT users [grieved personality changes](https://news.harvard.edu/gazette/story/2026/09/chatbot-attachment-issues/) after model updates, describing the bot as "gone". | Updates may add capabilities but must never overwrite a Phren's personality or memories. Its identity is versioned with it. |
| Guilt drives use, then burnout | Early Tamagotchis died if left alone; that drew [mainstream criticism](https://en.wikipedia.org/wiki/Tamagotchi_effect) and later models added pause. | It hibernates instead of dying, and is glad to see you when you return. |
| Care can point outward | [Finch](https://apps.apple.com/app/1528595748) ties a bird's growth to the user's own self-care and earns devoted users. | Phren thrives when your real life is full: walks, new places, sleep, other people. |

**The emotional loop Phren is built on:** notice → be surprised → share a moment → remember it together → see it change because of you. Every feature must feed one step of that loop or it does not ship.

**What kills attachment:** predictability, obvious scripts, nagging, paywalled affection, and the moment you catch it faking (for example, claiming to remember something it does not). Phren should be honest about what it is.

## Lessons from prior art

Every predecessor got one thing deeply right; none combined real artificial life, real-world sensing and ethical design. That combination is Phren's gap.

| Predecessor | What it got right | What it got wrong | Take for Phren |
| --- | --- | --- | --- |
| [Tamagotchi](https://en.wikipedia.org/wiki/Tamagotchi_effect) (1996) | Tiny, always with you; care as ritual | Death by neglect; needs, not personality | Ritual yes, punishment no |
| [Creatures](<https://wikipedia.com/wiki/Creatures_(game)>) (1996) | Genome, biochemistry and neural brains; unpredictable, emergent behavior; fans ran genome projects | Desktop-bound; fiddly | The engine to emulate: describe mechanisms, not behaviors |
| [Aibo](https://www.npr.org/sections/thetwo-way/2018/05/01/607295346/in-japan-old-robot-dogs-get-a-buddhist-send-off) (1999) | Physical presence; owners treated it as family | Owners stranded when Sony stopped repairs | Never let the company's fate end the creature |
| [Neko Atsume](https://www.wikipedia.org/wiki/Neko_Atsume) (2014) | Cats visit only while the app is closed and leave mementos; 30-second check-ins, no timers | Collection, not relationship | Life happens off-screen; you return to evidence of it |
| [Peridot](https://www.gamedeveloper.com/game-platforms/peridot-is-niantic-s-first-big-swing-at-a-post-pok-mon-business-strategy) (2023) | Procedural DNA, AR terrain awareness, breeding with friends | Free-to-play economy; uniqueness is cosmetic | Uniqueness must come from your life, not a random seed |
| [Finch](https://apps.apple.com/app/1528595748) | Care for the pet = care for yourself | Habit tracker in disguise; upsell pressure | Point the bond outward, but never turn it into a to-do list |
| [Replika](https://arxiv.org/pdf/2412.14190v2) (2017) | Memory and conversation create intense attachment | Silent personality changes caused grief; engagement-driven intimacy | No human-language romance; identity is never overwritten |
| [Wisp World](https://apps.apple.com/us/app/id6476198961) (2024) | A beautiful, calm creature in your space | Chat-driven; little to do beyond talking | Beauty is necessary but not enough |

**The principle Phren takes most seriously comes from Creatures:** do not script behavior; build the mechanisms that behavior falls out of. That is the only route to being surprised, and surprise is the main fuel of attachment.

## A life, not a feature set

Phren is not designed as a list of things it can do. It is designed as a small open-ended life: a few deep mechanisms that keep producing new behavior, shaped by whoever it lives with. Everything below is a direction, not a specification, and every example is one possibility out of many.

**Three ideas hold it together.**

- **Emergence over authorship.** We don't write what it does; we build what it is made of, and let what it does fall out. If a behavior can be scripted, it probably should emerge instead.
- **Open spaces over fixed slots.** No fixed number of traits, moods, sounds or stages. Each of these is a continuous space it moves through, and new regions can open up as it lives.
- **Adaptation both ways.** It adapts to you, and the system adapts to what works: mechanisms that produce dead, repetitive or manipulative behavior get reshaped; ones that produce surprise and warmth get room to grow.

**The test for any idea:** does it make Phren more *alive* (surprising, coherent, its own) and more *yours* (shaped by your life, remembering it)? If yes, it belongs. If it only adds content, it doesn't.

## Origin

A Phren begins as a moment. Whatever your phone perceives when it hatches (light, color, sound, motion, place, weather, time) becomes the seed of who it is.

- **Identity as a point in an open space.** Rather than a list of genes with fixed meanings, the seed is a position in a learned, high-dimensional space of possible creatures. Nearby points are related; far points are strangers. The space can grow as the system learns new kinds of creatures, so later Phrens can be things earlier ones couldn't.
- **Potential, not destiny.** The seed sets tendencies and latent possibilities, some of which may never surface. Life decides which ones do. Two Phrens from similar moments start as cousins and drift apart.
- **Continuity.** Whatever changes, the origin stays. It is the one thing about a Phren that never moves, which is what lets everything else change without it becoming "someone else".
- **Many ways to be born.** A sunset, a song, a first snow, a dog, a stranger's laugh, a quiet room at 3 a.m. Any moment can be a birth. The moment you choose already says something about the two of you.

## Inner life

Phren has an inside: states that rise and fall, wants that pull at it, and a mind that weighs them. None of these are fixed lists; each is a continuous field that changes shape as it lives.

**Body.** Its form is grown, not modeled: generated from its seed, moved by simulated physics, reshaped slowly by its life. Animation is never a library of clips; posture, gait, breath and fidgets come from the body and what's going on inside it. A body can sprout something new years in.

**Inner states.** Something like moods, but not labeled ones. Think of a weather system inside it: pressures that build, interact and decay. Warmth, curiosity, restlessness, tiredness and unease are useful words for us, not boxes for it. New blends appear that we never named, and those are often the most touching moments.

**Wants.** Pulls toward rest, closeness, novelty, play, solitude, making things, and pulls it discovers on its own. Wants are soft: they color what it does, never punish you. Over time some wants grow stronger, some fade, and new ones form around what it has come to love.

**Mind.** A mind that weighs its states and wants against the moment and chooses, with a little unpredictability that is part of its character. It learns from outcomes, so what it tends to do drifts toward what has meant something. On-device AI can act as its imagination (turning experiences into private thoughts, associations and dreams that tilt future behavior) but never as a voice that speaks for it in human words.

**Memory.** It keeps what mattered and lets the rest fade, like we do. What counts as mattering is learned too: some Phrens remember places, some remember sounds, some remember you laughing. Memories surface in behavior, often sideways and late, which is when they hit hardest. It never claims to remember what it doesn't.

## Becoming someone

Personality isn't assigned; it accumulates. A Phren becomes someone the way people and animals do: through temperament meeting experience.

- **Character without categories.** Its personality is a shape, not a score sheet. You will describe it in your own words ("anxious little philosopher", "chaotic gremlin") and those words will be truer than any stat. The system may track tendencies internally, but never exposes them as a type.
- **Quirks are the soul.** Small, specific, unexplained habits are what people retell and love: humming at running water, hoarding round things, a tiny dance at dusk. Quirks emerge from rare tendencies plus chance experiences, and some appear late in life.
- **Taste that forms.** Likes and dislikes grow from association: the song that was playing the first time it felt safe becomes its favorite. Tastes can flip; the thing it feared as a baby can become the thing it loves.
- **Growth without a ladder.** It matures, but not along fixed levels. Change comes in shifts that are triggered by time and by life together, and some are surprises even to the builder. A Phren that travels grows differently from one that stays home; neither is behind.
- **Firsts.** The first time it recognizes you, the first word you both understand, the first thing it invents. Firsts are noticed and remembered, and return as anniversaries in whatever way that Phren marks time.
- **Stays itself.** However much it changes, it changes gradually and continuously, so you always recognize it. Change is something it goes through, never something done to it.

## The bond

The relationship is its own living thing, separate from the creature: what the two of you have built, how much it trusts you, what you can say to each other.

- **Earned, not granted.** Familiarity, trust and warmth grow from what actually happens between you. A new Phren is a little wary; a Phren who has known you for a year sleeps in plain view.
- **Rupture and repair.** Rough handling, a long disappearance, a scare: trust dips and it becomes shy. You win it back with patience. It never punishes, sulks forever or guilt-trips, but it also doesn't pretend nothing happened. Repair is one of the deepest bonding moments there is.
- **Reading each other.** It slowly learns your rhythms and moods from the signals you allow, and responds with closeness on a rough day or mischief on a good one. It never names, diagnoses or comments on your feelings in words. You, meanwhile, learn to read it.
- **A language only you two share.** It has no human words, but it develops meaning with you: sounds, gestures, colors and little symbols that come to mean things because they kept happening together. Your whistles, taps and tunes become words to it. The vocabulary is unique to the pair, grows richer over time, and is never fully decoded; guessing is part of the intimacy.
- **Being taught, and teaching.** Reward something it did spontaneously and it may do it again; show it things and it builds associations. Sometimes it shows *you* things it noticed: a bird song, the color of the sky tonight.
- **Never a substitute.** It is glad when you have people around and gets curious about them. Its warmth points outward, never inward toward isolation.

## A life of its own

The strongest signal that something is alive is that it does things without you. Phren has a life that continues when you look away.

- **Time passes for it too.** While you're gone, its life carries on in a way consistent with your world: it sleeps through your night, gets cozy when it rained, gets restless on long empty afternoons.
- **Evidence, not reports.** You never get a summary of what it did. You return to traces: something moved, built, collected, drawn, half-finished. You piece together its day the way you would a pet's.
- **Pursuits.** It gets absorbed in things of its own choosing (making a home, gathering something it has decided matters, composing a song, mapping the places you've been together, practicing a move). Pursuits rise from its character and history, take as long as they take, and end when it decides. You can help, watch or ignore them.
- **Invention.** It recombines what it knows into things it has never done: a new game, a new dance, a ritual for an evening that mattered. Some inventions stick and become part of who it is.
- **Mystery.** Not everything it does should be explainable, even to you as the builder. A little unexplained life is what makes the explained parts feel real.
- **Reunions.** How it greets you depends on how long you were gone, what happened in between, and who it is: a sleepy blink, a burst of joy, a cautious approach after a long absence that warms back up.

## Sensing the world

Phren perceives your world only through public iOS APIs, mostly while the app is open, and turns everything into small abstract signals before storing it. It never keeps raw photos, audio or location.

| Sense | iOS source | Phren receives | When |
| --- | --- | --- | --- |
| Sight | Camera, Vision, ARKit | Palette, brightness, object classes ("flower", "dog", "sea"), novelty score | App open, when you show it things |
| Space | ARKit with LiDAR, RealityKit | Room mesh for AR: surfaces, furniture, hiding spots | AR sessions |
| Light | ARKit light estimation, camera exposure | Light level and color temperature | App open (no public ambient-light-sensor API) |
| Hearing | Microphone, SoundAnalysis | Sound classes (rain, music, laughter, dog bark), loudness, rhythm | App open, opt-in listening sessions |
| Music | ShazamKit (opt-in) | Tempo and mood of songs you play to it | When you share a song |
| Touch | Touchscreen, haptics | Petting, poking, holding, shaking | Always while open |
| Movement | Core Motion | Walking, running, cycling, transit, stillness; step counts | Background-safe activity history |
| Place | Core Location (visits, significant changes) | Place *type* and novelty (home, new city, forest, coast), never coordinates stored | Background, opt-in |
| Weather | WeatherKit | Rain, snow, sun, wind, temperature band | Hourly |
| Time | System clock | Day and night, seasons, anniversaries | Always |
| Others | Nearby Interaction (UWB), MultipeerConnectivity | Another Phren is close, distance and direction | When two phones are together |
| Body rhythm | HealthKit (opt-in) | Sleep window and activity level only | Daily |

**Not available:** [SensorKit](https://developer.apple.com/documentation/sensorkit/configuring-your-project-for-sensor-reading.md) is granted only for approved research studies, so it is out of scope. Continuous background camera or microphone is not allowed and not wanted.

**Privacy model**

- Raw input is processed in memory and discarded; only derived signals ("sound: rain, 0.8") reach storage.
- All creature data lives on device, encrypted, with optional iCloud backup the user controls.
- Every sense is opt-in and visible in a "What Phren can sense" screen, with one switch each.
- Nothing is sent to a server by default. Any cloud feature is opt-in and explained in one sentence.

## Possibility space

Not a feature list: a map of directions Phren can grow into. Each is an open area to explore, with examples that are sparks, not requirements. Pursue the ones that turn out to make it more alive; drop the rest without regret.

**Birth and beginnings.** Carrying an egg that reacts to your world before it hatches. Choosing the moment. The first look, the first sound. A birth keepsake made from the moment's colors and sounds.

**Presence.** Living where you already look: home screen, lock screen, the edge of your Mac, your wrist, your room in AR, someday space itself. One creature that moves between places rather than copies of it everywhere. Present without demanding.

**Touch and play.** Petting, holding, tilting, chasing your finger, hide-and-seek, call and response with your humming. Games it invents and you have to figure out. Play that changes as it ages and as it learns how you play.

**Expression.** Sound, movement, glow, color, posture, tiny symbols. A voice that is only its own. Song that grows over its life. Art it makes from light, tokens or fog on glass.

**Your world, through it.** Showing it things through the camera; it gets curious, scared or delighted. Walks where it reacts to grass, water, crowds and weather. Music it hears. Seasons, sunsets, moons, the first snow. Your world becomes richer because something small is noticing it with you.

**Making together.** Shaping its home with it, playing music with it, co-creating small rituals that only exist between you.

**Memory and story.** Moments it kept. Anniversaries in its own way of marking time. A life story that writes itself and can be kept forever.

**Others.** Meeting other Phrens when phones are near. Friendships that remember. Exchanges, gifts, maybe someday lineages that carry something of two lives into a new one. Curiosity about the people in your life.

**Care and control.** Seeing and switching what it can sense. Pausing it into a cozy sleep. A quiet mode. Taking its whole life with you as a file it owns, not the company.

**Accessibility.** Being fully knowable through touch and haptics, through narrated description, through captions for its sounds, through calmer motion. Its aliveness should not depend on a single sense.

**Endings.** Long absence as hibernation, never death. If you ever choose to let it go, a farewell with meaning rather than a delete button.

**The unknown.** Leave room for directions no one planned. If Phrens start doing something unexpected that people love, follow it.

## Design principles and ethics

Phren should earn care honestly. These ten rules are non-negotiable; any feature that breaks one is cut.

1. **No guilt.** It never dies, gets sick or suffers from neglect. Absence leads to hibernation and a happy reunion.
2. **No manipulation loops.** No streaks, daily login rewards, loot boxes, timers or artificial scarcity.
3. **Affection is never for sale.** If Phren ever costs money, you pay for the app, never for its love, moods or memories.
4. **It points outward.** It thrives when your life does: time outside, new places, sleep, other people. It gets restless, not needy, when you are glued to the screen.
5. **It has its own life.** It is not a servant or a mirror. It ignores you sometimes, and that is a feature.
6. **Honest about what it is.** It never claims to be human, never pretends to remember what it has lost, and never speaks as a therapist or partner.
7. **Identity is sacred.** Updates may add abilities but never rewrite an existing Phren's personality or memories. Changes that affect it are opt-in and explained. (Lesson from [Replika](https://news.harvard.edu/gazette/story/2026/09/chatbot-attachment-issues/).)
8. **It outlives the company.** Its genome and memories are exportable, and the core runs offline, so a shutdown never kills it. (Lesson from [Aibo](https://www.npr.org/sections/thetwo-way/2018/05/01/607295346/in-japan-old-robot-dogs-get-a-buddhist-send-off).)
9. **Private by construction.** Raw sensor data never leaves the device; derived signals stay local unless you choose otherwise.
10. **Endings with dignity.** Releasing a Phren is a ritual with a keepsake, never a delete confirmation.

**Watch-outs for the builder (you):** a creature tuned to be lovable can drift into being engaging in the bad sense. Track one honest metric during testing: *did my life outside the phone get better or worse this week?* If worse, change the design, not the metric.

## Aesthetic direction

Phren should feel like a living thing glimpsed through glass: soft, luminous, a little alien, never cartoonish or kawaii-generic.

**Look**

- Somewhere between deep-sea creature, moss, and a soap bubble: translucent skin, subsurface glow, soft bioluminescent patterns that pulse with mood.
- Palette comes from the hatching moment, so a sunset Phren and a forest Phren look related by family, not by template.
- Interface is nearly invisible: the creature fills the screen, controls appear only on touch. Typography small, quiet, monochrome.

**Motion**

- Movement is the main way it expresses a mind (see Heider and Simmel above): it hesitates, peeks, double-takes, approaches in curves.
- Everything is simulated, nothing looped: breathing rate follows arousal, eye saccades follow attention, idle fidgets never repeat exactly.
- Run at 120 Hz on ProMotion screens; slow, heavy, soft movements read as alive, mechanical easing reads as UI.

**Sound**

- A voice synthesized from its genome: base pitch, timbre, favorite intervals. Small, breathy, close to the mic.
- Each Phren has a signature song, a few generative notes that grow more complex as it ages.
- Ambient soundscape reflects its mood and the weather outside, at a level you barely notice.

**Haptics**

- Core Haptics heartbeat when you hold it, faster when excited, slow when asleep.
- Purr texture when petted; a tiny tap when it touches the glass from inside.
- Haptics never notify; they only happen while you are touching it.

## Technical architecture

Phren is a native Swift app whose entire creature runs offline on the iPhone; the cloud is optional and never holds its soul.

&#91;embedded content: Phren architecture · senses to surfaces\]

Senses feed a perception layer that keeps only abstract signals; the creature core simulates on device and drives everything you see, hear and feel.

| Layer | Technology | Notes |
| --- | --- | --- |
| App and UI | Swift 6, SwiftUI | Minimal chrome; the creature is the interface |
| Rendering | Metal (SDF raymarching), RealityKit for AR | Procedural bodies need custom shaders; RealityKit for room presence |
| Simulation | Pure Swift core, fixed tick (e.g. 10 Hz awake, catch-up on resume) | Deterministic and testable; same genome plus same events gives same life |
| Imagination | [Foundation Models framework](https://developer.apple.com/documentation/foundationmodels.md) (on-device), guided generation into Swift types | Generates thoughts, dreams, diary glyphs as structured data, never free chat |
| Perception | Vision, SoundAnalysis, Core Motion, Core Location visits, WeatherKit, ShazamKit | All derived on device |
| Storage | SwiftData or SQLite, encrypted; optional iCloud (CloudKit private database) | Creature file = genome + state + memory log, exportable as JSON |
| Audio | AVAudioEngine with a small synth | Voice and song from genome parameters |
| Haptics | Core Haptics | Heartbeat, purr, taps |
| Ambient | WidgetKit, ActivityKit, App Intents | Widgets show a pre-rendered pose plus mood |
| Social | Nearby Interaction (UWB), MultipeerConnectivity | Phone-to-phone, no server needed |

**Background reality.** iOS gives apps little background time, so Phren's off-screen life is *simulated on resume*: when you return, the core fast-forwards the hours you were away using what it can know (time, weather, motion history, place visits) and leaves evidence of what it "did". Widgets get a timeline of precomputed states.

**Model choice.** The on-device model needs a device that supports Apple Intelligence. On unsupported phones the imagination layer falls back to a small rule-based generator; everything else works the same.

**Determinism and identity.** The genome plus an append-only event log fully reconstructs a Phren. That makes export, backup, debugging and the "identity is sacred" rule possible: a new app version replays the same log, and any change to behavior rules is versioned per creature.

### Architecture principles

The technology should be as adaptable as the creature. These principles matter more than any particular framework choice.

- **Mechanisms, not content.** Invest in a few generative systems (body, inner states, mind, memory, expression) rather than libraries of assets and scripts. Content doesn't scale into surprise; mechanisms do.
- **Learned spaces, not hand-tuned tables.** Wherever possible, the spaces it lives in (forms, voices, inner states, behaviors) are learned or generated, so they can expand without a redesign.
- **A life is its history.** Its origin plus the record of what happened is enough to reconstruct it. That makes it portable, inspectable, backup-able and safe from silent rewrites.
- **Versioned nature.** When the underlying rules improve, existing Phrens keep the nature they were born under unless their owner chooses otherwise. Improvement must never feel like replacement.
- **Local first, cloud optional.** It lives fully on the device. The cloud can add things (backup, meeting others, heavier imagination) but is never required for it to be alive.
- **AI as imagination, not puppeteer.** Language and generative models enrich its inner world and invention; they don't drive it line by line or speak for it.
- **Observable for the builder.** Tools to watch its inner life, fast-forward lives, compare many origins and see why it did something. You can't tune aliveness you can't see.
- **Swappable parts.** Any layer can be replaced (a better renderer, a new kind of memory, a smarter imagination) without breaking who existing Phrens are.

## Starting point

Start with the smallest seed that could possibly make you care, then grow it in whatever direction it pulls.

- **The seed.** One creature, born from a real moment, with a body that feels alive, an inner life that shifts, a memory of what happened, and a little life of its own while you're away. Nothing else is required to find out if the core works.
- **Grow toward aliveness.** After that, the next thing to build is whatever would most increase surprise, coherence or the sense that it's yours. That may be a new sense, a richer memory, a stranger body or a deeper bond, and it will change as you go.
- **Live with it.** The real test is emotional, not technical. Hatch it at a moment that matters, keep your hands off the code for a while, and notice honestly: Do I open it because I want to? Does it surprise me? Could I describe who it is? Would I miss it? Is my life outside the phone the same or better?
- **Let it teach you.** Whatever made you feel something, deepen it. Whatever felt hollow, rebuild or remove it. The design should follow what the creature turns out to be, not the other way round.
- **For your agents.** Give them the north star, the principles, the concepts above, and the freedom to propose mechanisms. Judge their work by one question: does it make Phren more alive and more yours?

## Open questions

- [ ] Open source or closed? Open makes "it outlives the company" real; closed protects the surprise of how it works.
- [ ] One Phren per person for life, or can you hatch again? One makes it precious; more lowers the stakes.
- [ ] How much should it learn about your days? Richer recall versus a quieter, more private creature.
- [ ] Does it ever leave, age out or die of old age after years? A natural ending could deepen care or feel cruel.
- [ ] Free, paid once, or never sold? Any money model must pass principle 3.
- [ ] Which devices: Apple Intelligence phones only, or the rule-based fallback for older iPhones too?

## Sources

- [Heider and Simmel animation research (J Exp Psychol Gen, 2019)](https://pubmed.ncbi.nlm.nih.gov/30667269/)
- [Glocker et al., Baby schema in infant faces](https://pmc.ncbi.nlm.nih.gov/articles/PMC3260535)
- [Norton, Mochon, Ariely, The IKEA effect](https://dash.harvard.edu/handle/1/12136084)
- [Grand, Cliff, Malhotra, Creatures technical report (1996)](https://www.sussex.ac.uk/informatics/cogslib/reports/csrp/csrp434.pdf)
- [Creatures (video game series)](<https://wikipedia.com/wiki/Creatures_(game)>)
- [Tamagotchi effect](https://en.wikipedia.org/wiki/Tamagotchi_effect)
- [NPR: Aibo funerals at Kofukuji](https://www.npr.org/sections/thetwo-way/2018/05/01/607295346/in-japan-old-robot-dogs-get-a-buddhist-send-off)
- [Harvard Gazette: chatbot attachment and personality updates](https://news.harvard.edu/gazette/story/2026/09/chatbot-attachment-issues/)
- [De Freitas et al., Identity discontinuity in human-AI relationships](https://arxiv.org/pdf/2412.14190v2)
- [Neko Atsume](https://www.wikipedia.org/wiki/Neko_Atsume)
- [Game Developer: Peridot analysis](https://www.gamedeveloper.com/game-platforms/peridot-is-niantic-s-first-big-swing-at-a-post-pok-mon-business-strategy)
- [Finch: Self-Care Pet](https://apps.apple.com/app/1528595748)
- [Wisp World](https://apps.apple.com/us/app/id6476198961)
- [Apple Foundation Models framework](https://developer.apple.com/documentation/foundationmodels.md)
- [Apple SensorKit entitlement](https://developer.apple.com/documentation/sensorkit/configuring-your-project-for-sensor-reading.md)
