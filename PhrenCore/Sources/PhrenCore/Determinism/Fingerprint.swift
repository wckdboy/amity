/// Computes a stable fingerprint of any `Encodable` value by feeding every key and the exact bit
/// pattern of every number into FNV-1a, in encoding order.
///
/// This avoids JSON, whose number formatting is not guaranteed to match across platforms.
/// Synthesized `Codable` encodes properties in declaration order, so the result is stable as long
/// as types don't use dictionaries (the life core doesn't).
public enum Fingerprint {
    public static func of<T: Encodable>(_ value: T) -> UInt64 {
        let sink = Sink()
        let encoder = HashingEncoder(sink: sink, codingPath: [])
        do {
            try value.encode(to: encoder)
        } catch {
            preconditionFailure("Fingerprint encoding cannot fail: \(error)")
        }
        return sink.hash.value
    }

    public static func hex(_ value: UInt64) -> String {
        let s = String(value, radix: 16)
        return String(repeating: "0", count: 16 - s.count) + s
    }
}

private final class Sink {
    var hash = Fnv1a()
    func tag(_ t: UInt8) { hash.add(byte: t) }
}

private struct HashingEncoder: Encoder {
    let sink: Sink
    var codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        sink.tag(0xA1)
        return KeyedEncodingContainer(Keyed<Key>(sink: sink, codingPath: codingPath))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        sink.tag(0xA2)
        return Unkeyed(sink: sink, codingPath: codingPath)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        Single(sink: sink, codingPath: codingPath)
    }
}

private protocol Feeding {
    var sink: Sink { get }
    var codingPath: [any CodingKey] { get }
}

extension Feeding {
    func feedNil() { sink.tag(0x00) }
    func feed(_ v: Bool) { sink.tag(0x01); sink.hash.add(v) }
    func feed(_ v: String) { sink.tag(0x02); sink.hash.add(v) }
    func feed(_ v: Double) { sink.tag(0x03); sink.hash.add(v) }
    func feed(_ v: Float) { feed(Double(v)) }
    func feedInt<I: BinaryInteger>(_ v: I) { sink.tag(0x04); sink.hash.add(Int64(truncatingIfNeeded: v)) }
    func feedValue<T: Encodable>(_ v: T) throws {
        try v.encode(to: HashingEncoder(sink: sink, codingPath: codingPath))
    }
}

private struct Keyed<Key: CodingKey>: KeyedEncodingContainerProtocol, Feeding {
    let sink: Sink
    var codingPath: [any CodingKey]

    private func key(_ k: Key) { sink.hash.add(k.stringValue) }

    mutating func encodeNil(forKey k: Key) throws { key(k); feedNil() }
    mutating func encode(_ v: Bool, forKey k: Key) throws { key(k); feed(v) }
    mutating func encode(_ v: String, forKey k: Key) throws { key(k); feed(v) }
    mutating func encode(_ v: Double, forKey k: Key) throws { key(k); feed(v) }
    mutating func encode(_ v: Float, forKey k: Key) throws { key(k); feed(v) }
    mutating func encode(_ v: Int, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: Int8, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: Int16, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: Int32, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: Int64, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: UInt, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: UInt8, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: UInt16, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: UInt32, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode(_ v: UInt64, forKey k: Key) throws { key(k); feedInt(v) }
    mutating func encode<T: Encodable>(_ v: T, forKey k: Key) throws { key(k); try feedValue(v) }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey k: Key
    ) -> KeyedEncodingContainer<NestedKey> {
        key(k)
        sink.tag(0xA1)
        return KeyedEncodingContainer(Keyed<NestedKey>(sink: sink, codingPath: codingPath + [k]))
    }

    mutating func nestedUnkeyedContainer(forKey k: Key) -> any UnkeyedEncodingContainer {
        key(k)
        sink.tag(0xA2)
        return Unkeyed(sink: sink, codingPath: codingPath + [k])
    }

    mutating func superEncoder() -> any Encoder { HashingEncoder(sink: sink, codingPath: codingPath) }
    mutating func superEncoder(forKey k: Key) -> any Encoder {
        key(k)
        return HashingEncoder(sink: sink, codingPath: codingPath + [k])
    }
}

private struct Unkeyed: UnkeyedEncodingContainer, Feeding {
    let sink: Sink
    var codingPath: [any CodingKey]
    var count = 0

    init(sink: Sink, codingPath: [any CodingKey]) {
        self.sink = sink
        self.codingPath = codingPath
    }

    private mutating func item() { count += 1; sink.tag(0xA3) }

    mutating func encodeNil() throws { item(); feedNil() }
    mutating func encode(_ v: Bool) throws { item(); feed(v) }
    mutating func encode(_ v: String) throws { item(); feed(v) }
    mutating func encode(_ v: Double) throws { item(); feed(v) }
    mutating func encode(_ v: Float) throws { item(); feed(v) }
    mutating func encode(_ v: Int) throws { item(); feedInt(v) }
    mutating func encode(_ v: Int8) throws { item(); feedInt(v) }
    mutating func encode(_ v: Int16) throws { item(); feedInt(v) }
    mutating func encode(_ v: Int32) throws { item(); feedInt(v) }
    mutating func encode(_ v: Int64) throws { item(); feedInt(v) }
    mutating func encode(_ v: UInt) throws { item(); feedInt(v) }
    mutating func encode(_ v: UInt8) throws { item(); feedInt(v) }
    mutating func encode(_ v: UInt16) throws { item(); feedInt(v) }
    mutating func encode(_ v: UInt32) throws { item(); feedInt(v) }
    mutating func encode(_ v: UInt64) throws { item(); feedInt(v) }
    mutating func encode<T: Encodable>(_ v: T) throws { item(); try feedValue(v) }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type
    ) -> KeyedEncodingContainer<NestedKey> {
        item()
        sink.tag(0xA1)
        return KeyedEncodingContainer(Keyed<NestedKey>(sink: sink, codingPath: codingPath))
    }

    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
        item()
        sink.tag(0xA2)
        return Unkeyed(sink: sink, codingPath: codingPath)
    }

    mutating func superEncoder() -> any Encoder { HashingEncoder(sink: sink, codingPath: codingPath) }
}

private struct Single: SingleValueEncodingContainer, Feeding {
    let sink: Sink
    var codingPath: [any CodingKey]

    mutating func encodeNil() throws { feedNil() }
    mutating func encode(_ v: Bool) throws { feed(v) }
    mutating func encode(_ v: String) throws { feed(v) }
    mutating func encode(_ v: Double) throws { feed(v) }
    mutating func encode(_ v: Float) throws { feed(v) }
    mutating func encode(_ v: Int) throws { feedInt(v) }
    mutating func encode(_ v: Int8) throws { feedInt(v) }
    mutating func encode(_ v: Int16) throws { feedInt(v) }
    mutating func encode(_ v: Int32) throws { feedInt(v) }
    mutating func encode(_ v: Int64) throws { feedInt(v) }
    mutating func encode(_ v: UInt) throws { feedInt(v) }
    mutating func encode(_ v: UInt8) throws { feedInt(v) }
    mutating func encode(_ v: UInt16) throws { feedInt(v) }
    mutating func encode(_ v: UInt32) throws { feedInt(v) }
    mutating func encode(_ v: UInt64) throws { feedInt(v) }
    mutating func encode<T: Encodable>(_ v: T) throws { try feedValue(v) }
}
