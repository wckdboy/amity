/// SplitMix64: a small, fast generator whose whole state is one integer.
///
/// The state is part of a creature's state, so every random choice it makes is reproduced
/// exactly on replay. Never use `Double.random` or `SystemRandomNumberGenerator` in the life core.
public struct Rng: Codable, Equatable, Sendable {
    public private(set) var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1). Exact: built from the top 53 bits, no rounding differences anywhere.
    public mutating func unit() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    /// Uniform in [-1, 1).
    public mutating func signed() -> Double {
        unit() * 2 - 1
    }

    /// Roughly bell-shaped in [-1, 1]: the mean of three uniforms, rescaled.
    public mutating func soft() -> Double {
        (signed() + signed() + signed()) / 3
    }

    public mutating func below(_ bound: Int) -> Int {
        precondition(bound > 0)
        return Int(next() % UInt64(bound))
    }
}
