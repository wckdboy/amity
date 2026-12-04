import PhrenCore
import SwiftUI

/// The creature fills the screen; there is no other interface until you touch.
struct CreatureScreen: View {
    @Environment(Store.self) private var store
    @Environment(SensorHub.self) private var senses
    @Environment(Expressive.self) private var expressive
    @State private var bodyModel = BodyModel()
    @State private var touch = TouchReader()
    @State private var showingInspector = false
    /// Into the room (ARRoom.swift): the creature leaves the glass and swims in the real room.
    @State private var room = RoomSession()

    var body: some View {
        GeometryReader { geo in
            if let life = store.life {
                ZStack {
                    CreatureView(store: store, senses: senses, bodyModel: bodyModel, expressive: expressive, room: room)
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { g in
                                    touch.changed(g, in: geo.size, life: life, body: bodyModel)
                                }
                                .onEnded { g in
                                    touch.ended(g, in: geo.size, life: life, body: bodyModel)
                                }
                        )
                }
                .ignoresSafeArea()
                .onAppear {
                    touch.onTouch = { kind, strength in
                        store.touch(kind, strength: strength)
                        bodyModel.react(to: kind)
                    }
                    touch.onPraise = { store.praise() }
                    touch.onInspector = { showingInspector = true }
                    // The way into the room: a long press on the pool's surface (the top of the
                    // screen), or a swipe up off it with the phone held upright. The same press, or
                    // a swipe down from the top, brings it home.
                    touch.onSurface = { swipe in
                        switch room.phase {
                        case .off:
                            let gravity: SIMD3<Double> = senses.ambient().gravity
                            let upright: Bool = gravity.y < -0.7
                            let invited: Bool = swipe.isSwipe ? (upright && !swipe.down) : true
                            guard invited, RoomSession.isSupported, let device = MTLCreateSystemDefaultDevice() else { return }
                            room.enter(device: device)
                        case .entering, .inside:
                            if !swipe.isSwipe || swipe.down { room.leave() }
                        case .leaving:
                            break
                        }
                    }
                    // The front camera can't look out while the back one looks at the room.
                    room.onEntered = { senses.setCameraPaused(true) }
                    room.onLeft = { senses.setCameraPaused(false) }
                    if TestMode.isOn && ProcessInfo.processInfo.arguments.contains("-PhrenTestAdult") {
                        bodyModel.maturityOverride = 3.5
                    }
                    if TestMode.isOn && ProcessInfo.processInfo.arguments.contains("-PhrenTestRoom") {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(3))
                            if let device = MTLCreateSystemDefaultDevice() { room.enter(device: device) }
                        }
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(Describe.state(life.state))
                .accessibilityIdentifier("phren.creature")
                .accessibilityValue(TestMode.isOn ? TestProbe.shared.text : "")
                .accessibilityAction(named: "Stroke") { store.touch(.stroke, strength: 0.6) }
                .accessibilityAction(named: "Hold") { store.touch(.hold, strength: 0.6) }
                .accessibilityAction(named: "Praise") { store.praise() }
                .sheet(isPresented: $showingInspector) {
                    InspectorView()
                        .presentationDetents([.medium, .large])
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Turns raw finger movement into strokes, pokes, holds and rough handling.
@MainActor
final class TouchReader {
    var onTouch: (Touch.Kind, Double) -> Void = { _, _ in }
    var onPraise: () -> Void = {}
    var onInspector: () -> Void = {}
    /// A press or swipe on the pool's surface, the top strip of the screen (into the room and back).
    var onSurface: ((isSwipe: Bool, down: Bool)) -> Void = { _ in }
    private var startedOnSurface = false
    private var startPoint = CGPoint.zero

    private var startedOnBody = false
    private var startDate = Date()
    private var travelled = 0.0
    private var lastPoint: CGPoint?
    private var lastStroke = Date.distantPast
    private var lastBackgroundTap = Date.distantPast
    private var inspectorTask: Task<Void, Never>?

    func changed(_ g: DragGesture.Value, in size: CGSize, life: Life, body: BodyModel) {
        let scene = CGPoint(x: g.location.x / size.width, y: g.location.y / size.height)
        if lastPoint == nil {
            startedOnBody = body.touches(scene)
            startDate = Date()
            travelled = 0
            startPoint = g.location
            // The pool's surface: a strip near the top, below the system's own top-edge gestures.
            startedOnSurface = !startedOnBody && scene.y > 0.06 && scene.y < 0.18
            if startedOnSurface {
                inspectorTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(0.9))
                    guard let self, !Task.isCancelled, self.travelled < 12 else { return }
                    self.onSurface((isSwipe: false, down: false))
                }
            } else if !startedOnBody {
                // A long, still press on empty space opens the inspector.
                inspectorTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1.2))
                    guard let self, !Task.isCancelled, self.travelled < 12 else { return }
                    self.onInspector()
                }
            }
        }
        if let last = lastPoint {
            let dx = g.location.x - last.x
            let dy = g.location.y - last.y
            travelled += (dx * dx + dy * dy).squareRoot()
        }
        lastPoint = g.location
        body.finger = scene

        if startedOnBody && travelled > 24 && Date().timeIntervalSince(lastStroke) > 0.8 {
            let speed = hypot(g.velocity.width, g.velocity.height)
            if speed < 2200 {
                lastStroke = Date()
                onTouch(.stroke, min(max(0.3 + speed / 2000, 0.3), 0.9))
            }
        }
    }

    func ended(_ g: DragGesture.Value, in size: CGSize, life: Life, body: BodyModel) {
        inspectorTask?.cancel()
        let duration = Date().timeIntervalSince(startDate)
        let speed = hypot(g.velocity.width, g.velocity.height)
        defer {
            lastPoint = nil
            body.finger = nil
        }
        if startedOnSurface && duration < 0.8 {
            let dy = g.location.y - startPoint.y
            if abs(dy) > 60 { onSurface((isSwipe: true, down: dy > 0)) }
        }
        guard startedOnBody else {
            if travelled < 12 && duration < 0.3 {
                if TestMode.isOn { TestProbe.shared.backgroundTaps += 1 }
                // Two quick taps beside it: approval for whatever it just did.
                if Date().timeIntervalSince(lastBackgroundTap) < 0.4 {
                    onPraise()
                    lastBackgroundTap = .distantPast
                } else {
                    lastBackgroundTap = Date()
                }
            }
            return
        }
        if speed > 2500 {
            onTouch(.shake, min(speed / 5000, 1))
        } else if travelled < 12 && duration < 0.3 {
            onTouch(.poke, 0.5)
        } else if travelled < 20 && duration >= 0.7 {
            onTouch(.hold, min(0.4 + duration / 6, 1))
        }
    }
}

enum Describe {
    static func state(_ s: CreatureState) -> String {
        let doing: String = switch s.activity {
        case .sleep: s.hibernating ? "deeply asleep" : "asleep"
        case .drift: "drifting"
        case .explore: "exploring"
        case .approach: "coming closer"
        case .watch: "watching you"
        case .hide: "hiding"
        case .play: "playing"
        case .gather: "gathering something"
        case .build: "making something"
        }
        let made = s.traces.count
        return "Your Phren is \(doing)." + (made > 0 ? " \(made) things it made lie around." : "")
    }
}
