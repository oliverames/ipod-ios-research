import SwiftUI

/// Whether the title bar and the controls are up: while the pointer is over the window, and for a moment after.
/// In full screen, where the pointer cannot leave, only while it moves.
@MainActor @Observable
final class Pointer {
    private(set) var awake = true
    /// Set while the pointer is on the controls, which keeps them there.
    @ObservationIgnored var holding = false { didSet { if oldValue && !holding { stir(for: 1.5) } } }
    @ObservationIgnored var inside = false
    @ObservationIgnored var fullScreen = false { didSet { stir() } }
    @ObservationIgnored private var sleep: DispatchWorkItem?
    private var staying: Bool { holding || inside && !fullScreen }

    func stir(for seconds: Double = 2.5) {
        if !awake { awake = true }
        sleep?.cancel()
        let w = DispatchWorkItem { [weak self] in if let self, !self.staying { self.awake = false } }
        sleep = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
    /// Playing with the keys puts the controls away at once, unless the pointer is there.
    func rest() { guard !staying, awake else { return }; sleep?.cancel(); awake = false }
}

/// Follows the pointer over the whole window, clear parts included.
struct PointerWatch: NSViewRepresentable {
    let pointer: Pointer
    final class View: NSView {
        var pointer: Pointer?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { pointer?.inside = true; pointer?.stir() }
        override func mouseMoved(with e: NSEvent) { pointer?.inside = true; pointer?.stir() }
        override func mouseExited(with e: NSEvent) { pointer?.inside = false; pointer?.stir(for: 1.2) }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> View { let v = View(); v.pointer = pointer; return v }
    func updateNSView(_ v: View, context: Context) { v.pointer = pointer }
}

/// A title bar as wide as the iPod, so that the two and the controls read as one set.
struct TitleBar: View {
    let name: String, status: String?
    @Environment(\.appearsActive) private var active
    var body: some View {
        HStack(spacing: 6) {
            Text(name).fontWeight(.bold).foregroundStyle(active ? .primary : .secondary)
            if let status { Text(status).foregroundStyle(.secondary) }
        }
        .font(.system(size: 15)).lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 88).frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .leading) { WindowButtons().frame(width: 60, height: 16).padding(.leading, 16) }
        .floating(in: .rect(cornerRadius: 18, style: .continuous))
        .contentShape(.rect(cornerRadius: 18))
        .gesture(WindowDragGesture())
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Glass with enough of the window color in it to read over any desktop.
    func floating(in shape: some InsettableShape = .capsule, interactive: Bool = false) -> some View {
        background { shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.7)).allowsHitTesting(false) }
            .glassEffect(.regular.interactive(interactive), in: shape).modifier(Edge(shape: shape))
    }
}

/// A fine edge and a shadow, so that glass stands out from a document of its own color.
private struct Edge<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let strong = contrast == .increased
        content
            .overlay { shape.strokeBorder(scheme == .dark ? .white.opacity(strong ? 0.8 : 0.22) : .black.opacity(strong ? 0.8 : 0.16), lineWidth: strong ? 1.5 : 1).allowsHitTesting(false) }
            .background {
                shape.fill(.black).shadow(color: .black.opacity(0.32), radius: 10, y: 5).shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .mask { Rectangle().padding(-40).overlay { shape.blendMode(.destinationOut) }.compositingGroup() }
                    .allowsHitTesting(false)
            }
    }
}

/// Keeps the close, minimize and full screen buttons where this view is.
private struct WindowButtons: NSViewRepresentable {
    final class Place: NSView {
        /// The Mac's own distance between the buttons.
        private var step: CGFloat?
        private var putting = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            for n in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(moved), name: n, object: window)
            }
            // The Mac puts them back in its own corner now and then.
            if let close = window.standardWindowButton(.closeButton) {
                close.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: close)
            }
            moved()
        }
        override func layout() { super.layout(); moved() }
        /// Again on the next turn, when the views have settled into a new size.
        @objc private func moved() {
            guard !putting else { return }
            put(); DispatchQueue.main.async { [weak self] in self?.put() }
        }
        private func put() {
            guard let w = window, !w.styleMask.contains(.fullScreen), let bar = w.standardWindowButton(.closeButton)?.superview, let box = bar.superview else { return }
            if step == nil, let a = w.standardWindowButton(.closeButton), let b = w.standardWindowButton(.miniaturizeButton) { step = b.frame.minX - a.frame.minX }
            let here = convert(bounds, to: nil), low = here.minY - 8
            guard !putting else { return }
            putting = true
            defer { putting = false }
            box.frame = NSRect(x: 0, y: low, width: w.frame.width, height: w.frame.height - low)
            bar.frame = box.bounds
            for (i, t) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let b = w.standardWindowButton(t) else { continue }
                b.setFrameOrigin(NSPoint(x: here.minX + CGFloat(i) * (step ?? 23), y: here.midY - low - b.frame.height / 2))
            }
        }
    }
    func makeNSView(context: Context) -> Place { Place() }
    func updateNSView(_ v: Place, context: Context) { v.needsLayout = true }
}

/// The controls that float beside the iPod.
struct ControlBar: View {
    let session: Session, id: UUID, r: IPodRecord, axis: Axis
    /// Whether to show Menu, Previous, Play and Next, which the wheel has already.
    let playback: Bool
    /// Too little room for every button, so sound moves into the menu.
    var narrow = false
    private static let target: CGFloat = 44
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = session
        GlassEffectContainer(spacing: 8) {
            stack(16) {
                if playback { group {
                    ForEach([Action.menu, .previous, .play, .next]) { a in
                        let c = Control.of(a)
                        icon(c.title, a == .menu ? c.symbol : c.symbol + ".fill", help: c.tooltip) { s.perform(a) }.disabled(!s.controllable)
                    }
                }.transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.3)), removal: .opacity.animation(.easeOut(duration: 0.08)))) }
                group {
                    shutter.disabled(!s.isOn)
                    icon("Hold", s.hold ? "lock.fill" : "lock.open", on: s.hold, help: Control.of(.hold).tooltip) { s.perform(.hold) }.disabled(!s.controllable)
                    if !narrow { icon(r.sound ? "Mute" : "Unmute", r.sound ? "speaker.wave.2" : "speaker.slash", help: r.sound ? "Mute (\u{21E7}\u{2318}M)" : "Unmute (\u{21E7}\u{2318}M)") { store.edit(id) { $0.sound.toggle() } } }
                    more
                }
            }
        }
        .onHover { s.pointer?.holding = $0 }
        .onDisappear { s.pointer?.holding = false }
    }

    /// The one button that stands out.
    private var shutter: some View {
        Button { session.takeScreenshot(); session.screen.window?.makeFirstResponder(session.screen) } label: {
            Image(systemName: "camera.fill").foregroundStyle(.white).frame(width: Self.target, height: Self.target).background(.tint, in: .circle).contentShape(.circle)
        }
        .buttonStyle(Quiet()).help("Take a screenshot (\u{2318}S)").accessibilityLabel("Take Screenshot")
    }

    private var more: some View {
        Menu {
            Text([r.contentText, r.freeText].compactMap { $0 }.joined(separator: ", "))
            Divider()
            Button(session.paused ? "Resume" : "Pause", systemImage: session.paused ? "play" : "pause") { session.perform(.pause) }.disabled(session.power != .on)
            if narrow { Button(r.sound ? "Mute" : "Unmute", systemImage: r.sound ? "speaker.slash" : "speaker.wave.2") { store.edit(id) { $0.sound.toggle() } } }
            Button("Main Menu", systemImage: Control.of(.mainMenu).symbol) { session.perform(.mainMenu) }.disabled(!session.controllable)
            Button("Reset", systemImage: Control.of(.reset).symbol) { session.perform(.reset) }.disabled(!session.controllable)
            Divider()
            Picker("Size", systemImage: "arrow.up.left.and.arrow.down.right", selection: Binding(get: { r.scale }, set: { session.resize($0) })) { Text("Actual").tag(1); Text("Double").tag(2); Text("Triple").tag(3) }.pickerStyle(.menu)
            Button(r.body == .whole ? "Hide Wheel" : "Show Wheel", systemImage: r.body == .whole ? "rectangle" : "ipod") { session.showWheel(r.body == .large) }
            Picker("Finish", systemImage: "paintpalette", selection: Binding(get: { r.finish ?? .white }, set: { f in store.edit(id) { $0.finish = f } })) { ForEach(Finish.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.menu)
            Divider()
            Button("Controls", systemImage: Control.of(.controls).symbol) { openWindow(id: "controls") }
            Button("Settings\u{2026}", systemImage: "slider.horizontal.3") { openWindow(id: "iPodSettings", value: id) }
        } label: { Image(systemName: "ellipsis").frame(width: Self.target, height: Self.target).contentShape(.circle) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More").accessibilityLabel("More")
    }

    private func icon(_ title: String, _ symbol: String, on: Bool = false, help: String, _ act: @escaping () -> Void) -> some View {
        Button { act(); session.screen.window?.makeFirstResponder(session.screen) } label: {
            Image(systemName: symbol).contentTransition(.symbolEffect(.replace)).foregroundStyle(on ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                .frame(width: Self.target, height: Self.target).contentShape(.circle)
        }
        .buttonStyle(Quiet()).help(help).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func stack(_ space: CGFloat, @ViewBuilder _ c: () -> some View) -> some View {
        if axis == .horizontal { HStack(spacing: space, content: c) } else { VStack(spacing: space, content: c) }
    }
    private func group(@ViewBuilder _ c: () -> some View) -> some View {
        stack(4, c).font(.system(size: 21, weight: .medium)).padding(6)
            .floating(interactive: true).glassEffectTransition(.materialize)
    }
    private struct Quiet: ButtonStyle {
        @Environment(\.isEnabled) private var enabled
        @State private var over = false
        func makeBody(configuration c: Configuration) -> some View {
            c.label.background(.primary.opacity(!enabled ? 0 : c.isPressed ? 0.18 : over ? 0.09 : 0), in: .circle).opacity(enabled ? 1 : 0.35).onHover { over = $0 }
        }
    }
}

/// One line under the controls: a new screenshot, a tip, or folders that have changed.
struct Message: View {
    let session: Session, id: UUID
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var hints = Hints.shared

    var body: some View {
        Group {
            if let shot = session.shot {
                line {
                    Image(nsImage: shot.picture).resizable().frame(width: 32, height: 24).clipShape(.rect(cornerRadius: 3)).accessibilityHidden(true)
                    Text("Screenshot saved")
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([shot.url]) }.controlSize(.small).help("Show in Finder")
                }.onDrag { NSItemProvider(contentsOf: shot.url) ?? NSItemProvider() }
            } else if let t = hints.tip, hints.owner == id {
                line {
                    Image(systemName: t.symbol).foregroundStyle(.tint).accessibilityHidden(true)
                    Text(t.text).lineLimit(2).minimumScaleFactor(0.85)
                    if t == .music { Button("Open Settings") { openWindow(id: "iPodSettings", value: id); hints.close() }.controlSize(.small) }
                    Button("Close Tip", systemImage: "xmark") { hints.close() }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Close this tip")
                }
            } else if store.waiting.contains(id) {
                line {
                    Text("Your folders have changed.")
                    Button("Sync and Restart") { store.sync(id) }.controlSize(.small).help("The iPod restarts to read its new library")
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: hints.tip).animation(.easeOut(duration: 0.2), value: session.shot)
    }
    private func line(@ViewBuilder _ c: () -> some View) -> some View {
        HStack(spacing: 8, content: c).font(.callout).padding(.horizontal, 14).frame(minHeight: 34)
            .floating().padding(.horizontal, 8).transition(.opacity)
    }
}
