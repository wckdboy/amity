/// What the phone perceived at hatching, already reduced to derived signals.
/// No image or audio ever reaches this type. It is kept in the creature file as a keepsake.
public struct Moment: Codable, Equatable, Sendable {
    /// One dominant color: hue, saturation and brightness, each in [0, 1].
    public struct Swatch: Codable, Equatable, Sendable {
        public var hue: Double
        public var saturation: Double
        public var brightness: Double
        /// Share of the frame this color covers, in [0, 1].
        public var weight: Double

        public init(hue: Double, saturation: Double, brightness: Double, weight: Double) {
            self.hue = hue
            self.saturation = saturation
            self.brightness = brightness
            self.weight = weight
        }
    }

    /// Seconds since 1970, UTC.
    public var unixTime: Int64
    /// Offset from UTC at the hatching place, in seconds.
    public var utcOffsetSeconds: Int32
    /// Dominant colors, most prominent first. May be empty if no camera was available.
    public var palette: [Swatch]
    /// Mean scene brightness in [0, 1], or nil if unknown.
    public var brightness: Double?
    /// Mean loudness in [0, 1], or nil if not sensed.
    public var loudness: Double?

    public init(
        unixTime: Int64,
        utcOffsetSeconds: Int32,
        palette: [Swatch] = [],
        brightness: Double? = nil,
        loudness: Double? = nil
    ) {
        self.unixTime = unixTime
        self.utcOffsetSeconds = utcOffsetSeconds
        self.palette = palette
        self.brightness = brightness
        self.loudness = loudness
    }

    /// Local second of the day at the hatching place, 0..<86400.
    public var localSecondOfDay: Int64 {
        let s = (unixTime + Int64(utcOffsetSeconds)) % 86_400
        return s < 0 ? s + 86_400 : s
    }
}
