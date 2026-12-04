/// FNV-1a, 64-bit. A stable hash for fingerprints that must match across devices, OS versions
/// and app launches. Swift's `Hasher` is seeded per process and must never be used for this.
public struct Fnv1a: Sendable {
    public private(set) var value: UInt64 = 0xCBF2_9CE4_8422_2325

    public init() {}

    public mutating func add(byte: UInt8) {
        value ^= UInt64(byte)
        value &*= 0x0000_0100_0000_01B3
    }

    public mutating func add(_ v: UInt64) {
        for shift in stride(from: 0, to: 64, by: 8) {
            add(byte: UInt8(truncatingIfNeeded: v >> UInt64(shift)))
        }
    }

    public mutating func add(_ v: Int64) { add(UInt64(bitPattern: v)) }
    public mutating func add(_ v: Int) { add(Int64(v)) }
    public mutating func add(_ v: Bool) { add(byte: v ? 1 : 0) }

    /// Hashes the exact bit pattern, so `0.1 + 0.2` and `0.3` hash differently, as they should.
    public mutating func add(_ v: Double) {
        // Treat -0.0 and 0.0 as one value so harmless sign flips can't change a fingerprint.
        add(v == 0 ? UInt64(0) : v.bitPattern)
    }

    public mutating func add(_ s: String) {
        add(s.utf8.count)
        for b in s.utf8 { add(byte: b) }
    }

    public static func hash(_ s: String) -> UInt64 {
        var h = Fnv1a()
        h.add(s)
        return h.value
    }
}
