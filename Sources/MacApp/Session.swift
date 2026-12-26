import AppKit
import IPodCore

/// One iPod while it is in use.
@MainActor @Observable
final class Session {
    enum Power: Equatable { case off, starting, on, saving, failed(String) }
    let id: UUID
    private(set) var power = Power.off
    private(set) var paused = false
    private(set) var hold = false
    private(set) var resetting = false
    /// Whether this start continued from where the iPod was put away.
    private(set) var resumed = false
    /// What the grid shows, renewed now and then while the iPod runs.
    private(set) var picture: NSImage?
    /// The screenshot just taken, while its note is up.
    var shot: Shot?
    /// The measurements to show while the wheel comes or goes.
    var changing: Layout?
    @ObservationIgnored weak var pointer: Pointer?
    @ObservationIgnored let emulator = Emulator()
    @ObservationIgnored let screen = ScreenView(frame: .zero)
    @ObservationIgnored private unowned let store: Store
    @ObservationIgnored private var lastPicture = Date.distantPast
    @ObservationIgnored private var saved: [() -> Void] = []
    @ObservationIgnored private var startAfterSaving = false

    init(_ id: UUID, _ store: Store) {
        self.id = id; self.store = store
        screen.session = self
        emulator.onFrame = { [weak self] p in MainActor.assumeIsolated { self?.frame(p) } }
        emulator.onBacklight = { [weak self] on in MainActor.assumeIsolated { self?.screen.backlight = on } }
        emulator.onState = { [weak self] s in MainActor.assumeIsolated { self?.changed(s) } }
        if let r = store[id] { apply(r) }
    }

    var isOn: Bool { power == .on || power == .starting }
    var isSaving: Bool { power == .saving }
    var controllable: Bool { power == .on && !paused }

    func apply(_ r: IPodRecord) {
        emulator.volume = r.sound ? r.volume : 0
        screen.swipes = r.swipes; screen.speed = r.scrollSpeed; screen.reversed = r.reversed
    }

    func start() {
        if power == .saving { startAfterSaving = true; return }
        guard !isOn, store.syncs[id]?.isRunning != true else { return }
        paused = false; hold = false; resetting = false
        screen.backlight = true; screen.dimmed = false
        store.edit(id) { $0.lastUsed = Date() }
        do {
            let plan = try store.plan(id)
            resumed = FileManager.default.fileExists(atPath: store.state(id).path)
            power = .starting
            emulator.start { plan }
        } catch { power = .failed(error.localizedDescription) }
    }

    /// Puts the iPod away as it is, to continue from there.
    func suspend(_ done: @escaping () -> Void = {}) {
        if power == .saving { saved.append(done); return }
        guard isOn else { done(); return }
        keepPicture()
        saved.append(done)
        power = .saving
        emulator.suspend(to: store.state(id)) { _ in
            MainActor.assumeIsolated {
                self.power = .off; self.paused = false; self.hold = false; self.resetting = false
                let all = self.saved; self.saved = []
                all.forEach { $0() }
                if self.startAfterSaving { self.startAfterSaving = false; self.start() }
            }
        }
    }
    func turnOff() {
        emulator.stop()
        power = .off; paused = false; hold = false; resetting = false
        screen.show(nil)
    }

    private func changed(_ s: Emulator.State) {
        switch s {
        case .stopped: break
        case .starting: if power != .saving { power = .starting; resetting = false; screen.show(nil); screen.backlight = true }
        case .running: if power != .saving { power = .on; if !Hints.shared.introduced { Hints.shared.introducing = id } }
        case .failed(let why): power = .failed(why)
        }
        screen.updateAccessibility()
    }

    private func frame(_ p: [UInt16]) {
        screen.show(p)
        if Date().timeIntervalSince(lastPicture) > 2 { lastPicture = Date(); picture = screen.image.map { NSImage(cgImage: $0, size: ScreenView.native) } }
    }
    private func keepPicture() {
        guard let small = screen.small, let png = NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:]) else { return }
        picture = NSImage(cgImage: small, size: ScreenView.native)
        try? png.write(to: store.picture(id))
    }

    // MARK: Controls

    private func button(_ b: WheelButtons, _ down: Bool) { emulator.input { i, now in down ? i.press(b, at: now) : i.release(b, at: now) } }

    /// `down` left out means a short press, as from a menu.
    func perform(_ a: Action, down: Bool? = nil) {
        switch a {
        case .pause:
            guard power == .on, !resetting, down != false else { return }
            paused.toggle(); releaseAll(); emulator.setPaused(paused); screen.dimmed = paused
            screen.updateAccessibility()
            return
        case .hold:
            guard controllable, down != false else { return }
            hold.toggle(); emulator.setHold(hold)
        case .reset:
            guard controllable, !resetting, down != false else { return }
            // Menu and Select together until the iPod restarts, as on the real one.
            releaseAll(); resetting = true; button(.menu, true); button(.select, true)
        case .scrollUp, .scrollDown:
            guard controllable else { return }
            let d: WheelInput.Direction = a == .scrollUp ? .up : .down
            emulator.input { i, now in
                if down != false { i.startTurning(d, at: now) }
                if down != true { i.stopTurning(d) }
            }
        case .mainMenu:
            guard controllable, down != false else { return }
            button(.menu, true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.button(.menu, false) }
        case .select, .menu, .play, .next, .previous:
            guard controllable || down == false else { return }
            let b: WheelButtons = switch a { case .select: .select; case .menu: .menu; case .play: .play; case .next: .next; default: .previous }
            if down != false { button(b, true) }
            if down != true { button(b, false) }
        case .volume, .controls: return
        }
        if down != false { Hints.shared.used(a, id) }
    }
    func releaseAll() { emulator.input { i, _ in i.releaseAll() } }

    func scroll(notches: Double) {
        guard controllable else { return }
        emulator.input { i, _ in i.scroll(notches: notches) }
        Hints.shared.used(.scrollDown, id)
    }
    /// Wheel positions, as a thumb on the wheel would turn it.
    func turn(_ positions: Double) {
        guard controllable else { return }
        emulator.input { i, _ in i.turn(by: positions) }
    }
    func scroll(dx: Double, dy: Double, phase: WheelInput.ScrollPhase?) {
        guard controllable else { return }
        let swipes = screen.swipes
        emulator.input { i, now in
            guard let phase else { i.scroll(points: dy, momentum: false); return } // a smooth mouse wheel has no gesture
            guard let swipe = i.trackpad(dx: swipes ? dx : 0, dy: dy, phase: phase) else { return }
            let b: WheelButtons = swipe == .back ? .menu : .select
            i.press(b, at: now); i.release(b, at: now)
        }
        if abs(dy) > 1 { Hints.shared.used(.scrollDown, id) }
    }

    var statusText: String {
        switch power {
        case .off: "Off"
        case .starting: resetting ? "Restarting" : "Starting"
        case .saving: "Saving"
        case .failed: "Could not start"
        case .on: resetting ? "Resetting" : paused ? "Paused" : hold ? "On hold" : "On"
        }
    }
}
