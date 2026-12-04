/// Who a Phren is at birth, as explicit numbers. Frozen when it hatches and stored, never
/// re-derived: improving `GenomeDerivation` must not change an existing creature.
public struct Genome: Codable, Equatable, Sendable {
    /// Seeds the creature's own random generator.
    public var seed: UInt64
    public var body: Body
    public var temperament: Temperament
    public var voice: Voice

    public init(seed: UInt64, body: Body, temperament: Temperament, voice: Voice) {
        self.seed = seed
        self.body = body
        self.temperament = temperament
        self.voice = voice
    }

    /// The body's look. All values in [0, 1] unless noted.
    public struct Body: Codable, Equatable, Sendable {
        /// Up to three hues in [0, 1), from the hatching moment.
        public var hues: [Double]
        public var saturation: Double
        public var lightness: Double
        /// Relative size; hatchlings start small.
        public var size: Double
        /// 1 is a near-perfect sphere; lower is lumpier.
        public var roundness: Double
        public var translucency: Double
        public var glow: Double
        /// How far apart its eyes sit, and how big they are.
        public var eyeSpacing: Double
        public var eyeSize: Double
        /// How much its outline ripples.
        public var wobble: Double
        /// Phase offsets for its outline ripples; part of what makes its shape its own.
        public var ripplePhases: [Double]

        public init(
            hues: [Double], saturation: Double, lightness: Double, size: Double, roundness: Double,
            translucency: Double, glow: Double, eyeSpacing: Double, eyeSize: Double, wobble: Double,
            ripplePhases: [Double]
        ) {
            self.hues = hues
            self.saturation = saturation
            self.lightness = lightness
            self.size = size
            self.roundness = roundness
            self.translucency = translucency
            self.glow = glow
            self.eyeSpacing = eyeSpacing
            self.eyeSize = eyeSize
            self.wobble = wobble
            self.ripplePhases = ripplePhases
        }
    }

    /// Tendencies, not destiny. All in [0, 1].
    public struct Temperament: Codable, Equatable, Sendable {
        /// Where each inner pressure settles when nothing is happening.
        public var baseline: Pressures
        /// How strongly its pressures push on each other.
        public var coupling: Double
        /// How much its inner weather drifts on its own.
        public var volatility: Double
        /// How firmly it commits to the most appealing choice. High is predictable, low is whimsical.
        public var decisiveness: Double
        public var sociability: Double
        public var boldness: Double
        public var playfulness: Double
        public var makerness: Double
        public var curiosity: Double
        /// How quickly habits form from what went well.
        public var learning: Double

        public init(
            baseline: Pressures, coupling: Double, volatility: Double, decisiveness: Double,
            sociability: Double, boldness: Double, playfulness: Double, makerness: Double,
            curiosity: Double, learning: Double
        ) {
            self.baseline = baseline
            self.coupling = coupling
            self.volatility = volatility
            self.decisiveness = decisiveness
            self.sociability = sociability
            self.boldness = boldness
            self.playfulness = playfulness
            self.makerness = makerness
            self.curiosity = curiosity
            self.learning = learning
        }
    }

    /// For the voice synthesizer (not built yet).
    public struct Voice: Codable, Equatable, Sendable {
        /// Base pitch in Hz.
        public var pitch: Double
        public var breathiness: Double
        /// Favorite interval in semitones.
        public var interval: Int

        public init(pitch: Double, breathiness: Double, interval: Int) {
            self.pitch = pitch
            self.breathiness = breathiness
            self.interval = interval
        }
    }
}
