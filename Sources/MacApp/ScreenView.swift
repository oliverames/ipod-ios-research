import AppKit
import IPodCore
import SwiftUI

/// Shows the LCD as large as the window allows, with crisp pixels at any size,
/// and turns keys, trackpad and mouse into the iPod's controls.
final class ScreenView: NSView {
    static let native = NSSize(width: BCM2722.width, height: BCM2722.height)
    static let bezelWidth: CGFloat = 5

    weak var session: Session?
    var swipes = true, speed = 1.0, reversed = false
    private var monitor: Any?
    private var held: [Int: Action] = [:]
    private var keysDown: Set<UInt16> = []
    private let bezel = CALayer(), picture = CALayer()
    private var pixels: [UInt16]?
    private var scale = 0
    private(set) var image: CGImage?

    /// Drawn like a real LCD with its light off: still readable, but dark.
    var backlight = true { didSet { if backlight != oldValue { updateLight() } } }
    var dimmed = false { didSet { updateLight() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(bezel)
        bezel.addSublayer(picture)
        bezel.backgroundColor = NSColor.black.cgColor
        bezel.cornerCurve = .continuous
        bezel.masksToBounds = true
        picture.contentsGravity = .resize
        picture.magnificationFilter = .nearest
        picture.minificationFilter = .linear
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("iPod screen")
        updateAccessibility()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
    override var mouseDownCanMoveWindow: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    private var fullScreen: Bool { window?.styleMask.contains(.fullScreen) == true }

    var screenFrame: NSRect {
        let inset = fullScreen ? 0 : Self.bezelWidth
        let room = bounds.insetBy(dx: inset, dy: inset)
        let fit = max(0.1, min(room.width / Self.native.width, room.height / Self.native.height))
        let size = NSSize(width: Self.native.width * fit, height: Self.native.height * fit)
        return backingAlignedRect(NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height), options: .alignAllEdgesNearest)
    }

    func show(_ panel: [UInt16]?) { pixels = panel; render() }

    override func layout() { super.layout(); place() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); place() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            bezel.borderColor = NSColor(white: 1, alpha: 0.10).cgColor
            bezel.borderWidth = fullScreen ? 0 : 1
        }
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let edge = fullScreen ? 0 : Self.bezelWidth
        bezel.frame = screenFrame.insetBy(dx: -edge, dy: -edge)
        bezel.cornerRadius = fullScreen ? 0 : 8
        picture.frame = bezel.bounds.insetBy(dx: edge, dy: edge)
        CATransaction.commit()
        needsDisplay = true
        let wanted = Int((picture.bounds.width * (window?.backingScaleFactor ?? 2) / Self.native.width).rounded(.up))
        if min(8, max(1, wanted)) != scale { scale = min(8, max(1, wanted)); render() }
    }

    /// The panel at its own size.
    var small: CGImage? { pixels.flatMap { Self.image($0, 1) } }

    /// The panel with each pixel repeated `k` times.
    func picture(_ k: Int) -> CGImage? { pixels.flatMap { Self.image($0, k) } }

    func flash() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let white = CALayer(), fade = CABasicAnimation(keyPath: "opacity")
        white.frame = picture.bounds; white.backgroundColor = NSColor.white.cgColor; white.opacity = 0
        picture.addSublayer(white)
        fade.fromValue = 0.8; fade.toValue = 0; fade.duration = 0.35
        CATransaction.begin()
        CATransaction.setCompletionBlock { white.removeFromSuperlayer() }
        white.add(fade, forKey: "flash")
        CATransaction.commit()
    }

    /// Repeats each pixel a whole number of times, then lets the layer shrink
    /// the result slightly. Uneven window sizes stay sharp and even that way.
    private func render() {
        guard let pixels, scale > 0 else { image = nil; picture.contents = nil; return }
        image = Self.image(pixels, scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = image
        CATransaction.commit()
    }

    static func image(_ pixels: [UInt16], _ k: Int) -> CGImage? {
        let w = BCM2722.width * k, h = BCM2722.height * k
        guard let data = CFDataCreateMutable(nil, w * h * 4) else { return nil }
        CFDataSetLength(data, w * h * 4)
        CFDataGetMutableBytePtr(data).withMemoryRebound(to: UInt32.self, capacity: w * h) { out in
            for y in 0..<BCM2722.height {
                let row = out + y * k * w
                for x in 0..<BCM2722.width {
                    let p = UInt32(pixels[y * BCM2722.width + x])
                    let r = p >> 11, g = (p >> 5) & 63, b = p & 31
                    let v = (r << 3 | r >> 2) << 16 | (g << 2 | g >> 4) << 8 | (b << 3 | b >> 2)
                    for i in 0..<k { row[x * k + i] = v }
                }
                for i in 1..<max(k, 1) where k > 1 { (row + i * w).update(from: row, count: w) }
            }
        }
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private func updateLight() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.35)
        picture.opacity = dimmed ? 0.35 : backlight ? 1 : 0.55
        CATransaction.commit()
    }

    // MARK: Input

    private var accepting: Bool {
        guard let window, let session else { return false }
        return session.controllable && window.isKeyWindow && window.attachedSheet == nil && (window.firstResponder === self || window.firstResponder === window)
    }

    /// Keys come through here rather than as menu shortcuts so that a held key
    /// is a held button.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        window.makeFirstResponder(self)
        session?.dress(window)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .scrollWheel, .flagsChanged]) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            switch e.type {
            case .scrollWheel: return self.scroll(e) ? nil : e
            case .flagsChanged:
                if !e.modifierFlags.isDisjoint(with: [.command, .control, .option]) { self.releaseAll() }
                return e
            default: return self.key(e) ? nil : e
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(lostFocus), name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(lostFocus), name: NSMenu.didBeginTrackingNotification, object: nil)
    }
    @objc private func lostFocus() { if session?.resetting != true { releaseAll() } }
    private func releaseAll() { held = [:]; keysDown = []; session?.releaseAll() }

    private func key(_ e: NSEvent) -> Bool {
        let down = e.type == .keyDown
        guard var action = Control.byKey[e.keyCode] else { return false }
        if !down {
            guard keysDown.remove(e.keyCode) != nil else { return false }
            session?.perform(action, down: false)
            return true
        }
        guard accepting, e.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        NSCursor.setHiddenUntilMouseMoves(true)
        session?.pointer?.rest()
        if e.isARepeat { return true }
        if action == .menu, e.modifierFlags.contains(.shift) { action = .mainMenu; session?.perform(action); return true }
        keysDown.insert(e.keyCode)
        session?.perform(action, down: true)
        return true
    }

    private func scroll(_ e: NSEvent) -> Bool {
        guard accepting else { return false }
        let turn = (reversed ? -1 : 1) * speed
        guard e.hasPreciseScrollingDeltas else {
            session?.scroll(notches: Double(e.scrollingDeltaY) * (reversed ? -1 : 1))
            return true
        }
        let phase: WheelInput.ScrollPhase?
        if e.phase.isEmpty && e.momentumPhase.isEmpty { phase = nil }
        else if !e.momentumPhase.isEmpty { phase = .coasting }
        else if e.phase.contains(.mayBegin) || e.phase.contains(.began) { phase = .began }
        else if !e.phase.isDisjoint(with: [.ended, .cancelled]) { phase = .ended }
        else { phase = .moved }
        // A swipe reads the same way round whichever way scrolling is set.
        let dx = Double(e.scrollingDeltaX)
        session?.scroll(dx: e.isDirectionInvertedFromDevice ? dx : -dx, dy: Double(e.scrollingDeltaY) * turn, phase: phase)
        return true
    }

    private func press(_ e: NSEvent, _ a: Action?) -> Bool {
        guard let a, screenFrame.contains(convert(e.locationInWindow, from: nil)) else { return false }
        window?.makeFirstResponder(self)
        guard accepting else { return true }
        held[e.buttonNumber] = a
        session?.perform(a, down: true)
        return true
    }
    private func letGo(_ e: NSEvent) { if let a = held.removeValue(forKey: e.buttonNumber) { session?.perform(a, down: false) } }

    override func mouseDown(with e: NSEvent) { if !press(e, .select) { window?.performDrag(with: e) } }
    override func mouseUp(with e: NSEvent) { letGo(e) }
    override func rightMouseDown(with e: NSEvent) { if !press(e, Control.byButton[1]) { super.rightMouseDown(with: e) } }
    override func rightMouseUp(with e: NSEvent) { letGo(e) }
    override func otherMouseDown(with e: NSEvent) { if !press(e, Control.byButton[e.buttonNumber]) { super.otherMouseDown(with: e) } }
    override func otherMouseUp(with e: NSEvent) { letGo(e) }

    // MARK: Accessibility

    func updateAccessibility() {
        setAccessibilityValue(session?.statusText)
        setAccessibilityHelp("\(Control.of(.scrollUp).keyText) and \(Control.of(.scrollDown).keyText) scroll, \(Control.of(.select).keyText) selects, \(Control.of(.menu).keyText) goes back.")
        setAccessibilityCustomActions([Action.scrollUp, .scrollDown, .select, .menu, .mainMenu, .play, .previous, .next, .hold].map { a in
            NSAccessibilityCustomAction(name: Control.of(a).title) { [weak self] in self?.session?.perform(a); return self?.session?.controllable == true }
        })
    }
}

/// Hosts a session's screen. The view belongs to the session, so it keeps its picture.
struct ScreenHost: NSViewRepresentable {
    let session: Session
    func makeNSView(context: Context) -> ScreenView { session.screen }
    func updateNSView(_ v: ScreenView, context: Context) {}
}
