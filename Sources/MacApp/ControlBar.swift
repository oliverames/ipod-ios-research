import SwiftUI

/// Whether the controls are up: when the pointer moves over the window, and for a moment after.
@MainActor @Observable
final class Pointer {
    private(set) var awake = true
    /// Set while the pointer is on the controls, which keeps them there.
    @ObservationIgnored var holding = false { didSet { if oldValue && !holding { stir(for: 1.5) } } }
    @ObservationIgnored private var sleep: DispatchWorkItem?

    func stir(for seconds: Double = 2.5) {
        if !awake { awake = true }
        sleep?.cancel()
        let w = DispatchWorkItem { [weak self] in if let self, !self.holding { self.awake = false } }
        sleep = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
    /// Playing with the keys puts the controls away at once.
    func rest() { guard !holding, awake else { return }; sleep?.cancel(); awake = false }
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
        override func mouseEntered(with e: NSEvent) { pointer?.stir() }
        override func mouseMoved(with e: NSEvent) { pointer?.stir() }
        override func mouseExited(with e: NSEvent) { pointer?.stir(for: 0.6) }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> View { let v = View(); v.pointer = pointer; return v }
    func updateNSView(_ v: View, context: Context) { v.pointer = pointer }
}

/// The name of the iPod, behind the window's own buttons.
struct NamePlate: View {
    let name: String, status: String
    var body: some View {
        HStack(spacing: 6) {
            Text(name).fontWeight(.semibold)
            Text(status).foregroundStyle(.secondary)
        }
        .font(.callout).lineLimit(1)
        .padding(.leading, 78).padding(.trailing, 14).frame(height: 32)
        .glassEffect(.regular, in: .capsule)
        .gesture(WindowDragGesture())
        .accessibilityElement(children: .combine)
    }
}

/// The controls that float beside the iPod.
struct ControlBar: View {
    let session: Session, id: UUID, r: IPodRecord, axis: Axis
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = session
        GlassEffectContainer(spacing: 8) {
            stack(12) {
                group {
                    ForEach([Action.menu, .previous, .play, .next]) { a in
                        let c = Control.of(a)
                        icon(c.title, c.symbol, help: c.tooltip) { s.perform(a) }.disabled(!s.controllable)
                    }
                }
                group {
                    icon("Take Screenshot", "camera", help: "Take a screenshot (\u{2318}S)") { s.takeScreenshot() }.disabled(!s.isOn)
                    icon("Hold", s.hold ? "lock.fill" : "lock.open", on: s.hold, help: Control.of(.hold).tooltip) { s.perform(.hold) }.disabled(!s.controllable)
                    icon(r.sound ? "Mute" : "Unmute", r.sound ? "speaker.wave.2" : "speaker.slash", help: r.sound ? "Mute (\u{21E7}\u{2318}M)" : "Unmute (\u{21E7}\u{2318}M)") { store.edit(id) { $0.sound.toggle() } }
                    more
                }
            }
        }
        .onHover { s.pointer?.holding = $0 }
        .onDisappear { s.pointer?.holding = false }
    }

    private var more: some View {
        Menu {
            Text([r.contentText, r.freeText].compactMap { $0 }.joined(separator: ", "))
            Divider()
            Button(session.paused ? "Resume" : "Pause", systemImage: session.paused ? "play" : "pause") { session.perform(.pause) }.disabled(session.power != .on)
            Button("Main Menu", systemImage: Control.of(.mainMenu).symbol) { session.perform(.mainMenu) }.disabled(!session.controllable)
            Button("Reset", systemImage: Control.of(.reset).symbol) { session.perform(.reset) }.disabled(!session.controllable)
            Divider()
            Picker("Size", systemImage: "arrow.up.left.and.arrow.down.right", selection: Binding(get: { r.scale }, set: { session.resize($0) })) { Text("Actual").tag(1); Text("Double").tag(2); Text("Triple").tag(3) }.pickerStyle(.menu)
            Picker("Finish", systemImage: "paintpalette", selection: Binding(get: { r.finish ?? .glass }, set: { f in store.edit(id) { $0.finish = f } })) { ForEach(Finish.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.menu)
            Divider()
            Button("Controls", systemImage: Control.of(.controls).symbol) { openWindow(id: "controls") }
            Button("Settings\u{2026}", systemImage: "slider.horizontal.3") { openWindow(id: "iPodSettings", value: id) }
        } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36).contentShape(.circle) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More").accessibilityLabel("More")
    }

    private func icon(_ title: String, _ symbol: String, on: Bool = false, help: String, _ act: @escaping () -> Void) -> some View {
        Button { act(); session.screen.window?.makeFirstResponder(session.screen) } label: {
            Image(systemName: symbol).contentTransition(.symbolEffect(.replace)).foregroundStyle(on ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                .frame(width: 36, height: 36).contentShape(.circle)
        }
        .buttonStyle(Quiet()).help(help).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func stack(_ space: CGFloat, @ViewBuilder _ c: () -> some View) -> some View {
        if axis == .horizontal { HStack(spacing: space, content: c) } else { VStack(spacing: space, content: c) }
    }
    private func group(@ViewBuilder _ c: () -> some View) -> some View {
        stack(2, c).font(.system(size: 15, weight: .medium)).padding(4)
            .glassEffect(.regular.interactive(), in: .capsule).glassEffectTransition(.materialize)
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
            .glassEffect(.regular, in: .capsule).padding(.horizontal, 8).transition(.opacity)
    }
}
