/// Arithmetic the life core is allowed to use: IEEE `+ - * /`, `sqrt`, `min`, `max`.
/// These give identical results on every conforming platform. Library functions such as `exp`,
/// `pow` and `sin` may differ between OS versions and are not allowed in `Life/`.
public enum PortableMath {
    @inline(__always)
    public static func clamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
        min(max(x, lo), hi)
    }

    /// Moves `current` toward `target` by `fraction` of the gap, with `fraction` capped at 1.
    @inline(__always)
    public static func approach(_ current: Double, _ target: Double, _ fraction: Double) -> Double {
        current + (target - current) * clamp(fraction)
    }

    @inline(__always)
    public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    /// A smooth S-curve from (-inf, inf) to (-1, 1) without `exp`: x / (1 + |x|).
    @inline(__always)
    public static func squash(_ x: Double) -> Double {
        x / (1 + abs(x))
    }

    /// 0 below `lo`, 1 above `hi`, smooth in between (smoothstep).
    @inline(__always)
    public static func smoothstep(_ lo: Double, _ hi: Double, _ x: Double) -> Double {
        let t = clamp((x - lo) / (hi - lo))
        return t * t * (3 - 2 * t)
    }

    /// Integer power by repeated multiplication.
    @inline(__always)
    public static func ipow(_ x: Double, _ n: Int) -> Double {
        var r = 1.0
        for _ in 0..<max(n, 0) { r *= x }
        return r
    }
}
