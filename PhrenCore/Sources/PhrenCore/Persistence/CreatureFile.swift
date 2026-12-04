import Foundation

/// A Phren on disk: everything needed to bring it back, on this app or any future one.
/// Plain JSON so it stays readable even if this code is gone.
public struct CreatureFile: Codable, Equatable, Sendable {
    /// Bump only with a decoder for the old format and fixture tests for both.
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var genome: Genome
    public var moment: Moment
    public var derivationVersion: Int
    public var ruleVersion: Int
    public var log: [LoggedEvent]
    public var snapshot: Snapshot?

    public init(_ life: Life) {
        formatVersion = Self.currentFormatVersion
        genome = life.genome
        moment = life.moment
        derivationVersion = life.derivationVersion
        ruleVersion = life.ruleVersion
        log = life.log
        snapshot = life.snapshot()
    }

    public func life() throws -> Life {
        guard formatVersion == Self.currentFormatVersion else {
            throw LifeError.unsupportedFormatVersion(formatVersion)
        }
        return try Life(
            genome: genome, moment: moment, derivationVersion: derivationVersion,
            ruleVersion: ruleVersion, log: log, snapshot: snapshot)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> CreatureFile {
        try JSONDecoder().decode(CreatureFile.self, from: data)
    }
}
