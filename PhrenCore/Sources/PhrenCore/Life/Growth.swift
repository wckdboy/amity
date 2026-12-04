/// Where a Phren is on its path from a single cell to an elder (spec, *Growing up*). Names for
/// regions of one continuous `Growth.maturity`, not levels it is promoted through.
///
/// The app draws a jellyfish and maps these to the cnidarian life cycle: cell = planula,
/// larva = ephyra, juvenile = young medusa, adult = medusa, elder = old medusa.
public enum Phase: Int, Codable, CaseIterable, Comparable, Sendable {
    /// Hatching to about a day: one luminous cell.
    case cell
    /// Days to about two weeks: comb rows, swimming, first traces.
    case larva
    /// Weeks: tentacles, organs, pigment; plays, builds, grazes.
    case juvenile
    /// Months: its form settled.
    case adult
    /// A year and more: slower, calmer, still changing a little.
    case elder

    public static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }

    /// The phase for a maturity value; anything out of range or NaN lands on the nearest end.
    public init(maturity: Double) {
        let m = maturity.isNaN ? 0 : PortableMath.clamp(maturity, 0, 4.999)
        self = Phase(rawValue: Int(m)) ?? .cell
    }
}

/// How its body has developed: the genome's tendencies bent by how it lived. For the app's body
/// layer to draw. Every value is in [0, 1] except `organs`.
///
/// Names are body-plan neutral and stay as they are (they are part of the fingerprint). How a
/// medusa body reads each one is given per field.
public struct Form: Codable, Equatable, Sendable {
    /// 0 round, 1 long and streamlined. Being carried lengthens it.
    /// Medusa: bell height, from a flat saucer (0) to a tall, deep bell (1).
    public var elongation: Double
    /// Depth of color in its skin. Light deepens it.
    /// Medusa: color in the bell and oral arms, from glassy clear (0) to richly tinted (1).
    public var pigment: Double
    /// How vividly its surface shimmers; 0 before it appears (from the larva on). Music
    /// brightens it. Medusa: iridescence, the travelling rainbow along the bell margin.
    public var combVividness: Double
    /// 0 before tentacles appear (from the juvenile on). Touch lengthens them.
    /// Medusa: marginal tentacle length, relative to bell diameter.
    public var tentacleLength: Double
    /// How soft and yielding its body is. Touch softens it.
    /// Medusa: how deeply and slowly the bell flexes with each pulse.
    public var softness: Double
    /// Size relative to the largest a Phren grows. Medusa: bell diameter.
    public var size: Double
    /// Visible organs, 0 to 6 (from the juvenile on).
    /// Medusa: gonads, drawn as glowing lobes around the center of the bell (real medusae show
    /// four; more reads as an older, fuller life).
    public var organs: Int
    /// The patina of age; 0 until it becomes an elder.
    /// Medusa: a frosted, faintly speckled bell.
    public var patina: Double

    public init(
        elongation: Double = 0, pigment: Double = 0, combVividness: Double = 0,
        tentacleLength: Double = 0, softness: Double = 0, size: Double = 0, organs: Int = 0,
        patina: Double = 0
    ) {
        self.elongation = elongation
        self.pigment = pigment
        self.combVividness = combVividness
        self.tentacleLength = tentacleLength
        self.softness = softness
        self.size = size
        self.organs = organs
        self.patina = patina
    }
}

/// How much of each shaping influence it has lived through. Each is in [0, 1), only ever grows,
/// and saturates, so form changes gradually and never reverses.
public struct Exposure: Codable, Equatable, Sendable {
    public var music: Double
    public var light: Double
    public var carried: Double
    public var touch: Double
    public var food: Double

    public init(music: Double = 0, light: Double = 0, carried: Double = 0, touch: Double = 0, food: Double = 0) {
        self.music = music
        self.light = light
        self.carried = carried
        self.touch = touch
        self.food = food
    }
}

/// Growing up (rule versions from 2 on). Nil under RulesV1; see `CreatureState.growth`.
public struct Growth: Codable, Equatable, Sendable {
    /// One continuous value: 0 a new cell, 1 larva, 2 juvenile, 3 adult, 4 elder, below 5.
    /// Never decreases.
    public var maturity: Double
    /// Nourishment stored and not yet grown into, in [0, 1].
    public var energy: Double
    /// Care it has received, ever: gentle touch, being held, looked at, time together. Never
    /// decreases; rough handling costs trust, not growth.
    public var care: Double
    public var exposure: Exposure
    /// Its body now. Recomputed as it grows.
    public var form: Form

    public init(maturity: Double = 0, energy: Double = 0, care: Double = 0, exposure: Exposure = Exposure(), form: Form = Form()) {
        self.maturity = maturity
        self.energy = energy
        self.care = care
        self.exposure = exposure
        self.form = form
    }

    public var phase: Phase { Phase(maturity: maturity) }

    /// Every value finite and in range: a snapshot whose growth isn't is ignored.
    public var isWellFormed: Bool {
        let e = exposure
        let f = form
        let unit = [energy, e.music, e.light, e.carried, e.touch, e.food,
                    f.elongation, f.pigment, f.combVividness, f.tentacleLength, f.softness, f.size, f.patina]
        return maturity.isFinite && maturity >= 0 && maturity < 5 && care.isFinite && care >= 0
            && unit.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 } && (0...6).contains(f.organs)
    }
}
