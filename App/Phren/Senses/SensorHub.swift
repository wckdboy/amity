import Foundation
import Observation
import PhrenCore

/// Something that senses for one or two channels. Sources own their hardware, reduce what it
/// gives them to `Sense` values in memory, and hand those to the hub. Nothing raw leaves a source.
@MainActor
protocol SenseSource: AnyObject {
    var channels: [Sense.Channel] { get }
    /// Asks for permission if needed, then starts sensing for `channels`. Reports each channel's
    /// status to the hub. May be followed by `stop()` at any point, including during the await.
    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async
    /// Stops all hardware. Safe to call when not started.
    func stop()
}

/// The phone's senses while Phren is open and on screen.
///
/// Each channel has a source and a gate. Only meaningful changes become events, through
/// `Store.sense`. Live values (gravity, acceleration, loudness, a face) are here for the body to
/// read frame by frame; they never become events by themselves.
@MainActor
@Observable
final class SensorHub {
    enum Status: Equatable {
        case off
        case starting
        case on
        /// This phone (or the simulator) has no such sensor.
        case unavailable
        /// Permission was refused. The channel stays quiet.
        case notAllowed
        case paused
    }

    // MARK: State shown in the inspector

    private(set) var last: [Sense.Channel: Sense] = [:]
    private(set) var status: [Sense.Channel: Status] = [:]
    private(set) var enabled: [Sense.Channel: Bool] = [:]
    private(set) var running = false

    // MARK: Live values for the body (not events)

    /// Gravity in device coordinates, in g. Zero when unknown.
    private(set) var gravity = SIMD3<Double>(0, 0, 0)
    /// Magnitude of the acceleration the person gives the phone, in g.
    private(set) var userAcceleration = 0.0
    /// Loudness around the phone in [0, 1].
    private(set) var loudness = 0.0
    /// Whether a face is in front of the screen right now.
    private(set) var facePresent = false
    /// Everything else the body reads live (hearing, the face, the phone in the hand, its
    /// surroundings). Deliberately not observed: it changes many times a second and only the
    /// renderer reads it, never SwiftUI. Nothing in it is stored or becomes an event.
    @ObservationIgnored private(set) var live = Ambient()

    /// Use the TrueDepth camera for the face (gaze, smile, blinks) where the phone has one. Off, the
    /// face sense falls back to the plain front camera, which only sees whether someone is there.
    private(set) var faceTracking: Bool

    /// Channels whose data leaves the device, and what leaves.
    static func leavesDevice(_ channel: Sense.Channel) -> String? {
        channel == .weather ? "Approximate location goes to Apple Weather" : nil
    }

    static func defaultOn(_ channel: Sense.Channel) -> Bool {
        // Proximity blanks the screen whenever something covers the sensor.
        channel != .proximity
    }

    @ObservationIgnored private weak var store: Store?
    @ObservationIgnored private var gates: [Sense.Channel: SenseGate] = [:]
    @ObservationIgnored private var releases: [Sense.Channel: Task<Void, Never>] = [:]
    @ObservationIgnored private var chain: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var cameraPaused = false
    @ObservationIgnored private(set) var sessionStart = Date()
    /// When the previous session's senses stopped, if there was one.
    @ObservationIgnored private(set) var previousStop: Date?

    @ObservationIgnored let location = LocationFix()
    @ObservationIgnored private let surroundings = Surroundings()
    @ObservationIgnored private lazy var sources: [SenseSource] = [
        PowerSource(),
        MotionSource(),
        ActivityRecall(),
        SoundSource(),
        CameraSource(),
        ProximitySource(),
        PlaceSource(),
        WeatherSource(),
    ]

    private let defaults = UserDefaults.standard
    private static let lastStopKey = "senses.lastStop"
    private static let faceTrackingKey = "senses.faceTracking"

    init() {
        faceTracking = defaults.object(forKey: Self.faceTrackingKey) as? Bool ?? true
        for channel in Sense.Channel.allCases {
            let key = Self.enabledKey(channel)
            enabled[channel] = defaults.object(forKey: key) as? Bool ?? Self.defaultOn(channel)
            status[channel] = .off
        }
    }

    private static func enabledKey(_ channel: Sense.Channel) -> String { "senses.enabled.\(channel.rawValue)" }

    func isEnabled(_ channel: Sense.Channel) -> Bool { enabled[channel] ?? Self.defaultOn(channel) }

    func setEnabled(_ channel: Sense.Channel, _ on: Bool) {
        guard isEnabled(channel) != on else { return }
        enabled[channel] = on
        if !TestMode.isOn { defaults.set(on, forKey: Self.enabledKey(channel)) }
        guard running, let source = sources.first(where: { $0.channels.contains(channel) }) else {
            if !on { status[channel] = .off }
            return
        }
        source.stop()
        for c in source.channels { status[c] = .off }
        enqueueStart(source)
    }

    // MARK: Lifecycle

    /// Starts every enabled channel, one source after another so permission prompts come one at
    /// a time. Call after the session has begun in the store.
    func start(store: Store) {
        guard !running else { return }
        running = true
        generation += 1
        self.store = store
        sessionStart = Date()
        previousStop = defaults.object(forKey: Self.lastStopKey) as? Date
        for channel in Sense.Channel.allCases { gates[channel] = SenseGate.forChannel(channel) }
        for source in sources { enqueueStart(source) }
        // The surroundings last, once Motion & Fitness permission has been asked (the barometer
        // needs it). They never ask for anything themselves.
        let previous = chain
        let generation = generation
        chain = Task { [weak self] in
            await previous?.value
            guard let self, self.running, self.generation == generation else { return }
            self.surroundings.start(hub: self, barometer: self.isEnabled(.motion), compass: self.isEnabled(.handling))
        }
    }

    /// Stops all hardware at once. Nothing runs in the background.
    func stop() {
        guard running else { return }
        running = false
        generation += 1
        chain?.cancel()
        chain = nil
        for source in sources { source.stop() }
        surroundings.stop()
        live = Ambient()
        for task in releases.values { task.cancel() }
        releases.removeAll()
        location.reset()
        for channel in Sense.Channel.allCases { status[channel] = .off }
        facePresent = false
        loudness = 0
        userAcceleration = 0
        if !TestMode.isOn { defaults.set(Date(), forKey: Self.lastStopKey) }
    }

    /// Pauses the front camera while something else needs the screen's attention (the inspector).
    func setCameraPaused(_ paused: Bool) {
        guard cameraPaused != paused else { return }
        cameraPaused = paused
        guard let camera = sources.first(where: { $0 is CameraSource }) else { return }
        guard running else { return }
        if paused {
            camera.stop()
            facePresent = false
            clearFace()
            for c in camera.channels where isEnabled(c) { status[c] = .paused }
        } else {
            enqueueStart(camera)
        }
    }

    func setFaceTracking(_ on: Bool) {
        guard faceTracking != on else { return }
        faceTracking = on
        if !TestMode.isOn { defaults.set(on, forKey: Self.faceTrackingKey) }
        guard running, !cameraPaused, let camera = sources.first(where: { $0 is CameraSource }) else { return }
        camera.stop()
        facePresent = false
        clearFace()
        enqueueStart(camera)
    }

    private func enqueueStart(_ source: SenseSource) {
        let previous = chain
        let generation = generation
        chain = Task { [weak self] in
            await previous?.value
            guard let self, self.running, self.generation == generation else { return }
            let wanted = Set(source.channels.filter { self.isEnabled($0) })
            for c in source.channels where !wanted.contains(c) { self.status[c] = .off }
            guard !wanted.isEmpty else { return }
            if source is CameraSource && self.cameraPaused {
                for c in wanted { self.status[c] = .paused }
                return
            }
            for c in wanted { self.status[c] = .starting }
            if source is CameraSource {
                // Let the hatch camera (or another app's) let go of the hardware first.
                try? await Task.sleep(for: .seconds(1.5))
                guard self.running, self.generation == generation, !self.cameraPaused else { return }
            }
            await source.start(wanted, hub: self)
            // Stopped (or restarted) while waiting for permission: undo.
            if !self.running || self.generation != generation || (source is CameraSource && self.cameraPaused) {
                source.stop()
            }
        }
    }

    // MARK: From sources

    func report(_ channel: Sense.Channel, _ newStatus: Status) {
        guard running else { return }
        status[channel] = newStatus
    }

    /// A reading from a source. Becomes an event only if its gate lets it through.
    func receive(_ sense: Sense) {
        let channel = sense.channel
        guard running, isEnabled(channel), var gate = gates[channel] else { return }
        let decision = gate.offer(sense, now: Date())
        gates[channel] = gate
        switch decision {
        case .send:
            deliver(sense)
        case .hold(let until):
            guard releases[channel] == nil else { return }
            let generation = generation
            releases[channel] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(until.timeIntervalSinceNow, 0) + 0.05))
                guard let self, !Task.isCancelled, self.generation == generation else { return }
                self.releases[channel] = nil
                guard self.running, self.isEnabled(channel), var gate = self.gates[channel] else { return }
                let released = gate.release(now: Date())
                self.gates[channel] = gate
                if let released { self.deliver(released) }
            }
        case .drop:
            break
        }
    }

    private func deliver(_ sense: Sense) {
        last[sense.channel] = sense
        store?.sense(sense)
    }

    func updateMotion(gravity: SIMD3<Double>, userAcceleration: Double) {
        guard running else { return }
        self.gravity = gravity
        self.userAcceleration = userAcceleration
    }

    func updateLoudness(_ value: Double) {
        guard running else { return }
        loudness = value
    }

    func updateFace(_ present: Bool) {
        guard running else { return }
        if facePresent != present { facePresent = present }
    }

    /// Everything the body reads live, as one value.
    func ambient() -> Ambient {
        var a = live
        a.gravity = gravity
        a.shake = userAcceleration
        a.loudness = loudness
        a.face = facePresent
        return a
    }

    /// Changes live, view-only values. Ignored while the senses are stopped.
    func updateLive(_ change: (inout Ambient) -> Void) {
        guard running else { return }
        change(&live)
    }

    private func clearFace() {
        live.gaze = nil
        live.smile = 0
        live.surprise = 0
        live.blink = 0
    }
}
