import Foundation
import Testing
@testable import PhrenCore

/// Creature files written before rule version 2 existed must load into exactly the same life.
@Suite("Creature file compatibility")
struct CreatureFileCompatibilityTests {
    @Test func fileWrittenBeforeRulesV2DecodesUnchanged() throws {
        let file = try CreatureFile.decode(Data(Self.v1File.utf8))
        #expect(file.formatVersion == 1)
        #expect(file.ruleVersion == 1)
        #expect(file.snapshot?.state.mind == nil)

        let life = try file.life()
        #expect(life.ruleVersion == 1)
        #expect(life.effectiveRuleVersion == 1)
        #expect(life.state.mind == nil)
        #expect(life.state.tick == 900)
        // Fingerprint of this life when the file was written (commit 90cdc0b).
        #expect(Fingerprint.hex(life.fingerprint) == "9dcfa9fb9b5daeaa")
        #expect(try life.verifyReplay())
    }

    @Test func fileWrittenBeforeRulesV2EncodesBackIdentically() throws {
        let file = try CreatureFile.decode(Data(Self.v1File.utf8))
        let again = try CreatureFile(file.life()).encoded()
        #expect(String(decoding: again, as: UTF8.self) == Self.v1File)
    }

    /// Written by commit 90cdc0b: a RulesV1 life hatched from `Scenario.dusk`, stroked at 30,
    /// praised at 200, left at 300 and advanced to 900. Do not regenerate.
    static let v1File = #"""
{
  "derivationVersion" : 1,
  "formatVersion" : 1,
  "genome" : {
    "body" : {
      "eyeSize" : 0.6832441622469535,
      "eyeSpacing" : 0.4845599656115832,
      "glow" : 0.5210725759282361,
      "hues" : [
        0.07,
        0.62,
        0.95
      ],
      "lightness" : 0.594,
      "ripplePhases" : [
        0.29208993012974904,
        0.878840325882394,
        0.783886768428048,
        0.5412765322299178
      ],
      "roundness" : 0.8787211965031144,
      "saturation" : 0.6103333333333334,
      "size" : 0.35141452473335855,
      "translucency" : 0.5430416803914665,
      "wobble" : 0.3125022403210498
    },
    "seed" : 16859829684475885238,
    "temperament" : {
      "baseline" : {
        "arousal" : 0.45296415732352413,
        "curiosity" : 0.4285550168354534,
        "fatigue" : 0.2,
        "unease" : 0.18063804626457616,
        "valence" : 0.5857667899238344,
        "warmth" : 0.6624631396967859
      },
      "boldness" : 0.5366095989949681,
      "coupling" : 0.4504885379811499,
      "curiosity" : 0.4285550168354534,
      "decisiveness" : 0.45142169033122836,
      "learning" : 0.5379902846740577,
      "makerness" : 0.42668567483421543,
      "playfulness" : 0.5370554814848064,
      "sociability" : 0.5988697782422976,
      "volatility" : 0.4610026027438903
    },
    "voice" : {
      "breathiness" : 0.39561738178088396,
      "interval" : 5,
      "pitch" : 642.576656085949
    }
  },
  "log" : [
    {
      "event" : {
        "sessionBegan" : {

        }
      },
      "tick" : 0
    },
    {
      "event" : {
        "touch" : {
          "_0" : {
            "kind" : "stroke",
            "strength" : 0.7
          }
        }
      },
      "tick" : 30
    },
    {
      "event" : {
        "praise" : {

        }
      },
      "tick" : 200
    },
    {
      "event" : {
        "sessionEnded" : {

        }
      },
      "tick" : 300
    }
  ],
  "moment" : {
    "brightness" : 0.48,
    "loudness" : 0.22,
    "palette" : [
      {
        "brightness" : 0.81,
        "hue" : 0.07,
        "saturation" : 0.72,
        "weight" : 0.46
      },
      {
        "brightness" : 0.35,
        "hue" : 0.62,
        "saturation" : 0.4,
        "weight" : 0.31
      },
      {
        "brightness" : 0.55,
        "hue" : 0.95,
        "saturation" : 0.3,
        "weight" : 0.12
      }
    ],
    "unixTime" : 1796400000,
    "utcOffsetSeconds" : 3600
  },
  "ruleVersion" : 1,
  "snapshot" : {
    "logCount" : 4,
    "state" : {
      "activity" : "sleep",
      "activityEndTick" : 1730,
      "activityStartTick" : 790,
      "activityStartValence" : 0.6209579775950778,
      "birthUnixTime" : 1796400000,
      "bond" : {
        "familiarity" : 0.01409254649297618,
        "lastSeenTick" : 300,
        "roughness" : 0,
        "secondsTogether" : 300,
        "trust" : 0.2576109290134928
      },
      "firsts" : [
        "hatching",
        "touch",
        "stroke"
      ],
      "habits" : [
        0,
        0.00022868508497493647,
        0.14681357670854056,
        0,
        0,
        0,
        0,
        0,
        0
      ],
      "hibernating" : false,
      "lastActivity" : "drift",
      "memories" : [
        {
          "id" : 1,
          "kind" : {
            "first" : {
              "_0" : "hatching"
            }
          },
          "pinned" : true,
          "salience" : 1,
          "tick" : 0
        },
        {
          "id" : 2,
          "kind" : {
            "first" : {
              "_0" : "touch"
            }
          },
          "pinned" : true,
          "salience" : 1,
          "tick" : 30
        },
        {
          "id" : 3,
          "kind" : {
            "first" : {
              "_0" : "stroke"
            }
          },
          "pinned" : true,
          "salience" : 1,
          "tick" : 30
        }
      ],
      "nextID" : 4,
      "pressures" : {
        "arousal" : 0.381390160555331,
        "curiosity" : 0.4444982105029041,
        "fatigue" : 0.20892550882128613,
        "unease" : 0.15034894652386196,
        "valence" : 0.6277582540699733,
        "warmth" : 0.6661920770701139
      },
      "rng" : {
        "state" : 16895235972605699539
      },
      "tick" : 900,
      "traces" : [

      ],
      "userPresent" : false,
      "utcOffsetSeconds" : 3600,
      "wants" : {
        "closeness" : 0.09721349309973788,
        "making" : 0.06889047290285231,
        "novelty" : 0.02699687734132718,
        "play" : 0.06816049446194916,
        "rest" : 0.16714040705702893,
        "solitude" : 0
      }
    }
  }
}
"""#
}
