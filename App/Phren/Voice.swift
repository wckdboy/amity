@preconcurrency import AVFoundation
import AudioToolbox
import Foundation
import PhrenCore
import Synchronization

// Phren's small voice: breaths with its pulse, a chirp when you arrive, a hum of its own song
// when content, silence asleep. Procedural (filtered noise and soft glassy tones), never samples,
// never words. Very quiet, and only while the creature is on screen.

// MARK: The audio session, shared by the ear and the voice

/// One audio session serves the microphone (`SoundSource`) and the voice. Listening needs
/// play-and-record, which the ring/silent switch does not silence; the voice alone uses ambient,
/// which it does. Both mix with whatever else plays and never take the route.
@MainActor
final class AudioRoute {
    static let shared = AudioRoute()

    private(set) var listening = false
    private(set) var speaking = false

    /// Whether the system itself silences the voice with the ring/silent switch. While the
    /// microphone listens it does not, and the voice asks `SilentProbe` instead.
    var switchHonouredBySystem: Bool { !listening }

    func setListening(_ on: Bool) throws {
        listening = on
        try apply()
    }

    func setSpeaking(_ on: Bool) {
        speaking = on
        try? apply()
    }

    private func apply() throws {
        let session = AVAudioSession.sharedInstance()
        if listening {
            try session.setCategory(
                .playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            // Otherwise iOS mutes all haptics while the microphone is in use.
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true)
        } else if speaking {
            try session.setCategory(.ambient, mode: .default, options: [])
            try session.setActive(true)
        } else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// Closed while Phren makes a sound, so its own voice never reaches the sound classifier, the
/// beat detector or the startle. Read from the audio analysis queue; written on the main actor.
final class VoiceGate: Sendable {
    static let shared = VoiceGate()
    private let until = Atomic<UInt64>(0)

    /// Closes the gate for `seconds` from now (plus a tail for the room's echo).
    func close(for seconds: Double) {
        let end = ProcessInfo.processInfo.systemUptime + seconds + 0.3
        let current = Double(bitPattern: until.load(ordering: .relaxed))
        if end > current { until.store(end.bitPattern, ordering: .relaxed) }
    }

    var isClosed: Bool {
        ProcessInfo.processInfo.systemUptime < Double(bitPattern: until.load(ordering: .relaxed))
    }
}

/// Whether the ring/silent switch is on silent, while the microphone keeps the session in
/// play-and-record (where iOS would not silence us). There is no public API for the switch: it
/// plays a short silent system sound, which iOS skips at once when the phone is silenced. Until
/// it has answered, and whenever it can't, the voice assumes silent.
@MainActor
final class SilentProbe {
    private(set) var silenced = true
    private var sound: SystemSoundID = 0
    private var lastProbe = Date.distantPast
    private var probing = false

    func probeIfDue() {
        guard !probing, Date().timeIntervalSince(lastProbe) > 15 else { return }
        lastProbe = Date()
        if sound == 0 {
            guard let url = Self.writeSilence() else { return }
            AudioServicesCreateSystemSoundID(url as CFURL, &sound)
        }
        guard sound != 0 else { return }
        probing = true
        AudioServicesPlaySystemSoundWithCompletion(sound, Self.timer { [weak self] elapsed in
            Task { @MainActor in
                self?.probing = false
                // A 0.3 s sound that "finishes" almost at once was not played: silent.
                self?.silenced = elapsed < 0.15
            }
        })
    }

    /// Made outside the main actor: the completion runs on an audio services thread.
    nonisolated private static func timer(_ done: @escaping @Sendable (Double) -> Void) -> @Sendable () -> Void {
        let start = ProcessInfo.processInfo.systemUptime
        return { done(ProcessInfo.processInfo.systemUptime - start) }
    }

    func reset() {
        if sound != 0 { AudioServicesDisposeSystemSoundID(sound) }
        sound = 0
        silenced = true
        probing = false
        lastProbe = .distantPast
    }

    /// 0.3 s of 16-bit silence as a WAV in the caches folder.
    private static func writeSilence() -> URL? {
        let url = URL.cachesDirectory.appending(path: "phren-quiet.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let rate: UInt32 = 22_050, frames = rate * 3 / 10
        var d = Data()
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + frames * 2))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1))
        le(rate); le(rate * 2); le(UInt16(2)); le(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); le(UInt32(frames * 2))
        d.append(Data(count: Int(frames) * 2))
        return (try? d.write(to: url)) != nil ? url : nil
    }
}

// MARK: The synthesizer

/// Renders the voice on the audio thread. The main actor only pushes small commands into a
/// lock-free single-producer, single-consumer ring; the render callback never allocates or locks.
final class Synth: @unchecked Sendable {
    enum Kind: UInt8 { case breath, chirp, note, gasp }

    struct Command {
        var kind: Kind
        var pitch: Float
        var seconds: Float
        var level: Float
    }

    private struct Voice {
        var active = false
        var kind = Kind.breath
        var t: Float = 0
        var duration: Float = 0
        var pitch: Float = 0
        var level: Float = 0
        var phase: Float = 0
        var phase2: Float = 0
        // Two resonators (formants) for breath.
        var b1 = Biquad(), b2 = Biquad()
    }

    private struct Biquad {
        var b0: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

        /// A band-pass at `f` Hz with quality `q`.
        init(f: Float = 1000, q: Float = 4, rate: Float = 48_000) {
            let w = 2 * Float.pi * f / rate
            let alpha = sin(w) / (2 * q)
            let a0 = 1 + alpha
            b0 = alpha / a0
            b2 = -alpha / a0
            a1 = -2 * cos(w) / a0
            a2 = (1 - alpha) / a0
        }

        mutating func run(_ x: Float) -> Float {
            let y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            return y
        }
    }

    let rate: Float
    private let capacity = 64
    private let ring: UnsafeMutablePointer<Command>
    private let head = Atomic<Int>(0)
    private let tail = Atomic<Int>(0)
    // Audio-thread state only.
    private var voices = [Voice](repeating: Voice(), count: 8)
    private var noise: UInt32 = 0x1234_5678
    let breathiness: Float

    init(rate: Double, breathiness: Double) {
        self.rate = Float(rate)
        self.breathiness = Float(min(max(breathiness, 0), 1))
        ring = .allocate(capacity: capacity)
        ring.initialize(repeating: Command(kind: .breath, pitch: 0, seconds: 0, level: 0), count: capacity)
    }

    deinit {
        ring.deinitialize(count: capacity)
        ring.deallocate()
    }

    /// Main actor: queue a sound. Dropped if the ring is full.
    func push(_ c: Command) {
        let h = head.load(ordering: .relaxed)
        let next = (h + 1) % capacity
        guard next != tail.load(ordering: .acquiring) else { return }
        ring[h] = c
        head.store(next, ordering: .releasing)
    }

    private func white() -> Float {
        noise ^= noise << 13
        noise ^= noise >> 17
        noise ^= noise << 5
        return Float(noise) / Float(UInt32.max) * 2 - 1
    }

    /// Audio thread: fill `frames` mono samples.
    func render(_ out: UnsafeMutablePointer<Float>, frames: Int) {
        var t = tail.load(ordering: .relaxed)
        while t != head.load(ordering: .acquiring) {
            start(ring[t])
            t = (t + 1) % capacity
        }
        tail.store(t, ordering: .releasing)

        let dt = 1 / rate
        for i in 0..<frames { out[i] = 0 }
        for v in voices.indices where voices[v].active {
            var s = voices[v]
            for i in 0..<frames {
                let u = s.t / s.duration
                if u >= 1 {
                    s.active = false
                    break
                }
                out[i] += sample(&s, u: u, dt: dt)
                s.t += dt
            }
            voices[v] = s
        }
        // A soft limiter, so nothing ever clips.
        for i in 0..<frames { out[i] = out[i] / (1 + abs(out[i])) }
    }

    private func start(_ c: Command) {
        let slot = voices.firstIndex { !$0.active } ?? 0
        var v = Voice()
        v.active = true
        v.kind = c.kind
        v.duration = max(c.seconds, 0.02)
        v.pitch = c.pitch
        v.level = c.level
        // Formants a little above the pitch: a small throat.
        let f1 = min(c.pitch * (c.kind == .gasp ? 2.4 : 1.6), rate * 0.4)
        let f2 = min(c.pitch * (c.kind == .gasp ? 6.5 : 4.2), rate * 0.45)
        v.b1 = Biquad(f: f1, q: 3, rate: rate)
        v.b2 = Biquad(f: f2, q: 5, rate: rate)
        voices[slot] = v
    }

    private func sample(_ s: inout Voice, u: Float, dt: Float) -> Float {
        let twoPi = 2 * Float.pi
        switch s.kind {
        case .breath, .gasp:
            // Breath: noise through two formants, swelling and fading with no edge.
            let env = sin(Float.pi * u) * sin(Float.pi * u)
            let n = white()
            let air = s.b1.run(n) * 0.7 + s.b2.run(n) * 0.4
            // A trace of tone in the less breathy voices.
            s.phase += s.pitch * dt
            if s.phase >= 1 { s.phase -= 1 }
            let tone = sin(twoPi * s.phase) * 0.15 * (1 - breathiness)
            return (air + tone) * env * s.level
        case .chirp:
            // A glassy chirp: a rising sine with an inharmonic glass partial, quick decay.
            let f = s.pitch * (1 + 0.6 * u)
            s.phase += f * dt
            s.phase2 += f * 2.76 * dt
            if s.phase >= 1 { s.phase -= 1 }
            if s.phase2 >= 1 { s.phase2 -= 1 }
            let env = min(u * 25, 1) * exp(-4 * u)
            return (sin(twoPi * s.phase) + 0.22 * sin(twoPi * s.phase2)) * env * s.level
        case .note:
            // A hum: soft sine, a little octave and glass, slow vibrato, breath on the onset.
            let vib = 1 + 0.004 * sin(twoPi * 5 * s.t)
            s.phase += s.pitch * vib * dt
            s.phase2 += s.pitch * 2.76 * dt
            if s.phase >= 1 { s.phase -= 1 }
            if s.phase2 >= 1 { s.phase2 -= 1 }
            let env = min(u * 8, 1) * min((1 - u) * 5, 1)
            let body = sin(twoPi * s.phase) + 0.12 * sin(2 * twoPi * s.phase) + 0.05 * sin(twoPi * s.phase2)
            let air = s.b1.run(white()) * breathiness * 0.5 * (1 - min(u * 4, 1))
            return (body + air) * env * s.level
        }
    }
}

// MARK: The voice

/// Owns the voice's engine while the creature is on screen. Reads cues from the body, sings in
/// its genome's pitch, and keeps the microphone's analysis deaf to itself through `VoiceGate`.
@MainActor
final class Voice {
    private var engine: AVAudioEngine?
    private var synth: Synth?
    private var genomeSeed: UInt64?
    private var song: Song?
    private var observer: NSObjectProtocol?
    private let probe = SilentProbe()
    private var lastBreath = 0.0

    /// Overall loudness: very quiet.
    private let volume: Float = 0.5

    var running: Bool { engine != nil }

    func start(genome: Genome) {
        guard engine == nil else { return }
        AudioRoute.shared.setSpeaking(true)
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            AudioRoute.shared.setSpeaking(false)
            return
        }
        let synth = Synth(rate: rate, breathiness: genome.voice.breathiness)
        let node = Self.sourceNode(format: format, synth: synth)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        do {
            try engine.start()
        } catch {
            AudioRoute.shared.setSpeaking(false)
            return
        }
        self.engine = engine
        self.synth = synth
        genomeSeed = genome.seed
        song = Song(genome)
        // A category change (the microphone starting or stopping) or a route change stops the
        // engine; start it again.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let engine = self.engine, !engine.isRunning else { return }
                try? engine.start()
            }
        }
    }

    /// Made outside the main actor: the render block runs on the real-time audio thread.
    nonisolated private static func sourceNode(format: AVAudioFormat, synth: Synth) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard let first = buffers.first, let data = first.mData else { return noErr }
            synth.render(data.assumingMemoryBound(to: Float.self), frames: Int(frameCount))
            return noErr
        }
    }

    func stop() {
        guard let engine else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.stop()
        self.engine = nil
        synth = nil
        probe.reset()
        AudioRoute.shared.setSpeaking(false)
    }

    /// Whether it may make a sound now: asleep it is silent; on silent it is silent.
    private func mayVocalize() -> Bool {
        guard engine?.isRunning == true else { return false }
        if AudioRoute.shared.switchHonouredBySystem { return true }
        probe.probeIfDue()
        return !probe.silenced
    }

    /// One cue from the body. `music` mutes its breathing, so it listens.
    func hear(_ cue: Cue, asleep: Bool, music: Bool, time: Double) {
        guard !asleep, let synth, let song, mayVocalize() else { return }
        // The song's base is an octave below its speaking pitch.
        let base = Float(song.base), speak = base * 2
        switch cue {
        case .pulse(let strength, _):
            // A breath on a contraction, at most one every 1.2 s, and none over music.
            guard !music, time - lastBreath > 1.2 else { return }
            lastBreath = time
            synth.push(.init(kind: .breath, pitch: base, seconds: 0.9, level: Float(0.05 * strength)))
            // Breaths are soft and slow-edged, so they never read as onsets; no gate.
        case .greet:
            synth.push(.init(kind: .chirp, pitch: speak, seconds: 0.22, level: 0.12))
            VoiceGate.shared.close(for: 0.25)
        case .first:
            synth.push(.init(kind: .chirp, pitch: speak * 1.5, seconds: 0.3, level: 0.12))
            VoiceGate.shared.close(for: 0.3)
        case .startle(let level):
            synth.push(.init(kind: .gasp, pitch: speak, seconds: 0.18, level: Float(0.08 * level)))
            VoiceGate.shared.close(for: 0.2)
        case .sing(let semitone, let seconds):
            let f = base * Float(pow(2, Double(semitone) / 12))
            synth.push(.init(kind: .note, pitch: f, seconds: Float(seconds) * 0.95, level: 0.09))
            VoiceGate.shared.close(for: seconds)
        case .touched, .jolt:
            break
        }
    }
}
