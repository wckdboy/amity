import Foundation
import Testing
@testable import PhrenCore

/// Runs next to PhrenCore's own tests (compiled from `PhrenCore/Tests/PhrenCoreTests`) and prints
/// the golden values as computed on this device, so a run on an iPhone shows them, not only a pass.
@Suite("Golden values on this device")
struct GoldenOnThisDevice {
    static var machine: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    @Test func goldenValuesMatchHere() throws {
        let genome = Fingerprint.hex(Fingerprint.of(GenomeDerivation.derive(from: Scenario.dusk)))
        let v1 = Fingerprint.hex(try Scenario.live().fingerprint)
        let v2 = Fingerprint.hex(try Scenario.liveSensing().fingerprint)
        let migrated = Fingerprint.hex(try Scenario.liveMigrated().fingerprint)
        print("PHREN-GOLDEN machine=\(Self.machine) genomeV1=\(genome) lifeV1=\(v1) sensingV2=\(v2) migratedV2=\(migrated)")
        #expect(genome == RulesV1GoldenTests.genomeFingerprint)
        #expect(v1 == RulesV1GoldenTests.lifeFingerprint)
        #expect(v2 == RulesV2GoldenTests.sensingLifeFingerprint)
        #expect(migrated == RulesV2GoldenTests.migratedLifeFingerprint)
    }
}
