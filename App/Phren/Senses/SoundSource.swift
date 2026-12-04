@preconcurrency import AVFoundation
import Foundation
import PhrenCore
import SoundAnalysis

/// The sound around the phone: a class from on-device sound classification and a loudness.
///
/// Audio is classified as it arrives and dropped. Only the class label and loudness reach the
/// main actor; nothing is recorded or stored. The audio session mixes with others, so the owner's
/// music keeps playing.
@MainActor
final class SoundSource: SenseSource {
    let channels: [Sense.Channel] = [.sound]
    private var listener: Listener?
    private weak var hub: SensorHub?
    private var recent: [String] = []
    private var loudness = 0.0
    private var heardAnything = false
    private var voice = 0.0
    private var music = 0.0

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        self.hub = hub
        guard AVAudioApplication.shared.recordPermission != .denied else {
            hub.report(.sound, .notAllowed)
            return
        }
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard self.hub != nil else { return }
        guard allowed else {
            hub.report(.sound, .notAllowed)
            return
        }
        let session = AVAudioSession.sharedInstance()
        guard session.isInputAvailable else {
            hub.report(.sound, .unavailable)
            return
        }
        do {
            // Record-capable, mixing with whatever already plays, and never taking the route
            // from headphones or the speaker. Shared with Phren's voice (see `AudioRoute`).
            try AudioRoute.shared.setListening(true)
            let listener = Listener(
                level: { [weak self] rms in
                    Task { @MainActor in self?.heard(rms: rms) }
                },
                label: { [weak self] label, confidence in
                    Task { @MainActor in self?.heard(label: label, confidence: confidence) }
                },
                hearing: { [weak self] tempo, startle in
                    let at = Date()
                    Task { @MainActor in self?.heard(tempo: tempo, startle: startle, at: at) }
                })
            try listener.start()
            self.listener = listener
            hub.report(.sound, .on)
        } catch {
            try? AudioRoute.shared.setListening(false)
            hub.report(.sound, .unavailable)
        }
    }

    func stop() {
        guard hub != nil || listener != nil else { return }
        listener?.stop()
        listener = nil
        hub = nil
        recent.removeAll()
        loudness = 0
        heardAnything = false
        voice = 0
        music = 0
        try? AudioRoute.shared.setListening(false)
    }

    /// Live, for the body only: a sudden loud sound, and the beat of music.
    private func heard(tempo: Hearing.Tempo?, startle: Double?, at: Date) {
        guard let hub else { return }
        let musicNow = music
        hub.updateLive { a in
            if let startle { a.startle.fire(startle) }
            // A beat counts when the classifier hears music, or the pulse is unmistakable.
            if let t = tempo, t.confidence > 0.2, musicNow > 0.25 || t.confidence > 0.6 {
                a.beat = Rhythm(bpm: t.bpm, anchor: at.addingTimeInterval(-t.sinceBeat), confidence: t.confidence)
            } else {
                a.beat = nil
            }
        }
    }

    private func heard(rms: Double) {
        guard let hub else { return }
        // Decibels below full scale, from -60 dB (silent room) to -10 dB (shouting close by).
        let db = 20 * log10(max(rms, 1e-7))
        let level = min(max((db + 60) / 50, 0), 1)
        loudness += (level - loudness) * 0.3
        heardAnything = true
        hub.updateLoudness(loudness)
    }

    private func heard(label: String, confidence: Double) {
        guard let hub, heardAnything else { return }
        let kind = confidence >= 0.45 ? Self.kind(for: label) : nil
        // Live: voices nearby, and music, eased over a few labels.
        let isVoice = kind == "speech" || kind == "laughter"
        voice += ((isVoice ? confidence : 0) - voice) * 0.4
        music += ((kind == "music" ? confidence : 0) - music) * 0.4
        let (v, m) = (voice, music)
        hub.updateLive { a in
            a.voice = v
            a.music = m
        }
        // A few seconds of agreement, so one cough doesn't change the room.
        recent.append(kind ?? (loudness < 0.3 ? "quiet" : "noise"))
        if recent.count > 4 { recent.removeFirst() }
        let counts = Dictionary(recent.map { ($0, 1) }, uniquingKeysWith: +)
        guard let (top, n) = counts.max(by: { $0.value < $1.value }), n * 2 > recent.count else { return }
        hub.receive(Sense(.sound, top, level: loudness))
    }

    /// Maps a classifier label to Phren's vocabulary. Nil for sounds it has no word for.
    static func kind(for label: String) -> String? {
        if let kind = vocabulary[label] { return kind }
        if label.hasPrefix("dog") { return "dog" }
        if label.hasPrefix("cat") { return "cat" }
        if label.hasPrefix("bird") { return "bird" }
        if label.hasPrefix("engine") || label.hasSuffix("_siren") { return "traffic" }
        if instruments.contains(label) { return "music" }
        return nil
    }

    private static let vocabulary: [String: String] = {
        var map: [String: String] = [:]
        func add(_ kind: String, _ labels: [String]) { for l in labels { map[l] = kind } }
        add("quiet", ["silence"])
        add("speech", ["speech", "shout", "yell", "whispering", "children_shouting"])
        add("laughter", ["laughter", "baby_laughter", "giggling", "snicker", "belly_laugh", "chuckle_chortle"])
        add("music", ["music", "singing", "choir_singing", "humming", "whistling", "rapping", "yodeling"])
        add("rain", ["rain", "raindrop", "thunderstorm", "thunder"])
        add("traffic", [
            "traffic_noise", "car_horn", "car_passing_by", "vehicle_skidding", "truck", "bus", "motorcycle",
            "air_horn", "reverse_beeps", "race_car", "emergency_vehicle", "siren", "train", "rail_transport",
            "subway_metro", "railroad_car", "train_horn", "train_whistle",
        ])
        add("crowd", ["crowd", "babble", "chatter", "cheering", "applause", "clapping", "booing"])
        add("crying", ["crying_sobbing", "baby_crying"])
        add("wind", ["wind", "wind_rustling_leaves"])
        add("water", ["water", "stream_burbling", "waterfall", "ocean", "sea_waves"])
        add("bird", ["fowl", "owl_hoot", "crow_caw", "pigeon_dove_coo"])
        return map
    }()

    private static let instruments: Set<String> = [
        "plucked_string_instrument", "guitar", "electric_guitar", "bass_guitar", "acoustic_guitar",
        "steel_guitar_slide_guitar", "guitar_tapping", "guitar_strum", "banjo", "sitar", "mandolin", "zither",
        "ukulele", "keyboard_musical", "piano", "electric_piano", "organ", "electronic_organ", "hammond_organ",
        "synthesizer", "harpsichord", "percussion", "drum_kit", "drum", "snare_drum", "bass_drum", "timpani",
        "tabla", "cymbal", "hi_hat", "tambourine", "rattle_instrument", "gong", "mallet_percussion",
        "marimba_xylophone", "glockenspiel", "vibraphone", "steelpan", "orchestra", "brass_instrument",
        "french_horn", "trumpet", "trombone", "bowed_string_instrument", "violin_fiddle", "cello", "double_bass",
        "wind_instrument", "flute", "saxophone", "clarinet", "oboe", "bassoon", "harp", "harmonica", "accordion",
        "bagpipes", "didgeridoo", "theremin", "singing_bowl",
    ]
}

/// Owns the audio engine and the analyzer, off the main actor. Buffers live only for the moment
/// they are measured and classified.
private final class Listener: NSObject, SNResultsObserving, @unchecked Sendable {
    // Touched only from `start`/`stop` (main) and the analysis queue, never at the same time as
    // each other: the tap is removed before the engine and analyzer are released.
    private let engine = AVAudioEngine()
    private var analyzer: SNAudioStreamAnalyzer?
    private let queue = DispatchQueue(label: "phren.senses.listen", qos: .utility)
    private let level: @Sendable (Double) -> Void
    private let label: @Sendable (String, Double) -> Void
    private let hearing: @Sendable (Hearing.Tempo?, Double?) -> Void
    /// Onsets, beat and startle; touched only on `queue`.
    private var ear: Hearing?
    private var lastReport = 0.0
    private var sampleRate = 48_000.0
    /// The end of the last gated buffer, in stream frames. Labels from windows that overlap it are
    /// dropped, so its own voice (or the silence put in its place) never becomes a sound event.
    private var gatedUntil: AVAudioFramePosition = -1

    init(level: @escaping @Sendable (Double) -> Void, label: @escaping @Sendable (String, Double) -> Void,
         hearing: @escaping @Sendable (Hearing.Tempo?, Double?) -> Void) {
        self.level = level
        self.label = label
        self.hearing = hearing
    }

    struct NoInput: Error {}

    /// A buffer handed from the tap to the analysis queue, and never touched by the tap again.
    private struct Handoff: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
        let frame: AVAudioFramePosition
    }

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw NoInput() }
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        try analyzer.add(request, withObserver: self)
        self.analyzer = analyzer
        ear = Hearing(sampleRate: format.sampleRate)
        sampleRate = format.sampleRate
        installTap(on: input, format: format)
        engine.prepare()
        try engine.start()
    }

    private func installTap(on input: AVAudioInputNode, format: AVAudioFormat) {
        // About 40 ms per buffer at 48 kHz, so onsets and beats land close to when they sound.
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, time in
            guard let self else { return }
            // While Phren itself makes a sound, everything it hears counts as silence.
            let gated = VoiceGate.shared.isClosed
            if !gated { self.level(Self.rms(buffer)) }
            let handoff = Handoff(buffer: buffer, frame: time.sampleTime)
            self.queue.async { [weak self] in
                self?.analyse(handoff, gated: gated)
            }
        }
    }

    /// On `queue`: the beat and startle, then classification. Gated audio is zeroed first, so
    /// the classifier hears silence, not Phren.
    private func analyse(_ handoff: Handoff, gated: Bool) {
        let buffer = handoff.buffer
        if let data = buffer.floatChannelData, buffer.frameLength > 0 {
            let n = Int(buffer.frameLength)
            if gated {
                for c in 0..<Int(buffer.format.channelCount) { data[c].update(repeating: 0, count: n) }
                gatedUntil = handoff.frame + AVAudioFramePosition(n)
            }
            let startle = ear?.feed(UnsafeBufferPointer(start: data[0], count: n), gated: gated)
            let now = ProcessInfo.processInfo.systemUptime
            if startle != nil || now - lastReport > 0.25 {
                lastReport = now
                hearing(ear?.tempo, startle)
            }
        }
        analyzer?.analyze(buffer, atAudioFramePosition: handoff.frame)
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        queue.sync {
            analyzer?.removeAllRequests()
            analyzer = nil
            ear = nil
        }
    }

    private static func rms(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let samples = data[0]
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += samples[i] * samples[i] }
        return Double((sum / Float(n)).squareRoot())
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult,
            let top = result.classifications.first
        else { return }
        let start = AVAudioFramePosition(CMTimeGetSeconds(result.timeRange.start) * sampleRate)
        if start <= gatedUntil { return }
        label(top.identifier, top.confidence)
    }
}
