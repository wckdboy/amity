/// The small world a Phren lives in: a pool of water and light with patches of glowing flora
/// (spec, *Its world*). Part of creature state, stepped by the rules and replayed like everything
/// else. Nil under RulesV1; see `CreatureState.world`. All values in [0, 1] unless noted.
public struct World: Codable, Equatable, Sendable {
    public struct Water: Codable, Equatable, Sendable {
        public var clarity: Double
        public var warmth: Double
        public var oxygen: Double
        public var nutrients: Double
        /// How much the surface is stirred: sound and touch set it rippling, and it settles.
        public var ripple: Double

        public init(clarity: Double, warmth: Double, oxygen: Double, nutrients: Double, ripple: Double) {
            self.clarity = clarity
            self.warmth = warmth
            self.oxygen = oxygen
            self.nutrients = nutrients
            self.ripple = ripple
        }
    }

    public enum Flora: String, Codable, CaseIterable, Sendable {
        case algae
        case moss
        case plankton
        /// Grows best on substrate its traces leave.
        case reef
        case bloom
        case lace
    }

    /// A patch of glowing flora on the floor of its world.
    public struct Patch: Codable, Equatable, Sendable {
        public var kind: Flora
        /// Position in the scene, like a trace's.
        public var x: Double
        public var y: Double
        /// How much is growing there. Never below `RulesV2.sporeLevel`, so it can always regrow.
        public var biomass: Double
        /// How good the ground is for growing, built up by its traces nearby.
        public var substrate: Double
        /// Recent grazing; it fades over hours. A grazed-out patch is left alone to recover.
        public var pressure: Double

        public init(kind: Flora, x: Double, y: Double, biomass: Double, substrate: Double, pressure: Double) {
            self.kind = kind
            self.x = x
            self.y = y
            self.biomass = biomass
            self.substrate = substrate
            self.pressure = pressure
        }
    }

    public var water: Water
    /// Light in the water now: daylight from local time, brightened or dimmed by real light.
    public var light: Double
    /// 0 deep winter, 1 high summer (northern hemisphere, from the real calendar).
    public var season: Double
    /// 0 normally; toward 1 during a long absence, when the flora retreat into spores.
    public var winter: Double
    /// Always `RulesV2.patchCount` patches, in a fixed order.
    public var patches: [Patch]
    /// The patch it is heading to (an index into `patches`), while gathering or building.
    public var target: Int?

    public init(water: Water, light: Double, season: Double, winter: Double, patches: [Patch], target: Int?) {
        self.water = water
        self.light = light
        self.season = season
        self.winter = winter
        self.patches = patches
        self.target = target
    }

    /// The patch it is heading to, if any.
    public var targetPatch: Patch? {
        target.flatMap { patches.indices.contains($0) ? patches[$0] : nil }
    }

    /// Every value finite and in range: a snapshot whose world isn't is ignored.
    public var isWellFormed: Bool {
        let w = water
        let unit = [w.clarity, w.warmth, w.oxygen, w.nutrients, w.ripple, light, season, winter]
        guard patches.count == RulesV2.patchCount,
            unit.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 })
        else { return false }
        if let t = target, !patches.indices.contains(t) { return false }
        return patches.allSatisfy { p in
            [p.x, p.y, p.biomass, p.substrate, p.pressure].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }
        }
    }
}
