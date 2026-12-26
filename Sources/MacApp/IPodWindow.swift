import IPodCore
import SwiftUI
import UniformTypeIdentifiers

struct IPodWindow: View {
    let id: UUID, last: IPodRecord
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hints = Hints.shared
    @State private var fullScreen = false

    static let margin: CGFloat = 22, footer: CGFloat = 46
    static func content(_ scale: Int) -> CGSize {
        CGSize(width: ScreenView.native.width * CGFloat(scale) + 2 * ScreenView.bezelWidth + 2 * margin,
               height: ScreenView.native.height * CGFloat(scale) + 2 * ScreenView.bezelWidth + margin + footer)
    }

    var body: some View {
        let s = store.session(id), r = store[id] ?? last
        VStack(spacing: 0) {
            ScreenHost(session: s)
                .overlay { Notice(session: s, id: id) }
                .shadow(color: .black.opacity(fullScreen ? 0 : 0.28), radius: 14, y: 6)
                .padding([.top, .horizontal], fullScreen ? 0 : Self.margin)
            if !fullScreen { Footer(id: id, r: r).frame(height: Self.footer) }
        }
        .frame(minWidth: Self.content(1).width, minHeight: Self.content(1).height)
        .frame(idealWidth: Self.content(r.scale).width, idealHeight: Self.content(r.scale).height)
        .background { if fullScreen { Color.black.ignoresSafeArea() } }
        .navigationTitle(r.name)
        .navigationSubtitle(s.statusText)
        .toolbar { tools(s, r) }
        .toolbarTitleDisplayMode(.inline)
        .windowFullScreenBehavior(.enabled)
        .focusedSceneValue(\.session, s)
        .focusedSceneValue(\.chosen, id)
        .sheet(isPresented: Binding(get: { hints.introducing == id }, set: { if !$0 { hints.finishIntroduction() } })) { Introduction() }
        .onAppear { s.start(); DispatchQueue.main.async { s.resize(r.scale, animate: false) } }
        .onDisappear { s.suspend() }
        .onChange(of: s.power) { if s.power == .on { firstTips(r) } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { if $0.object as? NSWindow === s.screen.window { fullScreen = true } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { if $0.object as? NSWindow === s.screen.window { fullScreen = false } }
    }

    private func firstTips(_ r: IPodRecord) {
        Task {
            try? await Task.sleep(for: .seconds(4))
            if r.music.isEmpty && (r.sync?.songs ?? 0) == 0 { hints.offer(.music, id) }
            else if store.session(id).resumed { hints.offer(.resume, id) } else { hints.offer(.scroll, id) }
        }
    }

    @ToolbarContentBuilder private func tools(_ s: Session, _ r: IPodRecord) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { s.hold }, set: { _ in s.perform(.hold) })) { Label("Hold", systemImage: s.hold ? "lock.fill" : "lock.open") }
                .help(Control.of(.hold).tooltip).disabled(!s.controllable)
            Button { s.perform(.pause) } label: { Label(s.paused ? "Resume" : "Pause", systemImage: s.paused ? "play.fill" : "pause.fill") }
                .help(s.paused ? "Resume the iPod" : Control.of(.pause).tooltip).disabled(s.power != .on)
            Button { store.edit(id) { $0.sound.toggle() } } label: { Label(r.sound ? "Mute" : "Unmute", systemImage: r.sound ? "speaker.wave.2.fill" : "speaker.slash.fill") }
                .help(r.sound ? "Mute (\u{21E7}\u{2318}M)" : "Unmute (\u{21E7}\u{2318}M)")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Button { openWindow(id: "controls") } label: { Label("Controls", systemImage: Control.of(.controls).symbol) }.help(Control.of(.controls).tooltip)
            Button { openWindow(id: "iPodSettings", value: id) } label: { Label("Settings", systemImage: "slider.horizontal.3") }.help("Settings for this iPod (\u{2318}I)")
        }
    }
}

/// The line under the screen: what is on the iPod, or a tip.
private struct Footer: View {
    let id: UUID, r: IPodRecord
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var hints = Hints.shared

    var body: some View {
        ZStack {
            if let t = hints.tip, hints.owner == id {
                HStack(spacing: 8) {
                    Image(systemName: t.symbol).foregroundStyle(.tint).accessibilityHidden(true)
                    Text(t.text).lineLimit(2).minimumScaleFactor(0.85)
                    if t == .music { Button("Open Settings") { openWindow(id: "iPodSettings", value: id); hints.close() }.controlSize(.small) }
                    Button("Close Tip", systemImage: "xmark") { hints.close() }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Close this tip")
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.tint.opacity(0.10), in: .capsule)
                .transition(.opacity)
            } else if store.waiting.contains(id) {
                HStack(spacing: 8) {
                    Text("Your folders have changed.").foregroundStyle(.secondary)
                    Button("Sync and Restart") { store.sync(id) }.controlSize(.small).help("The iPod restarts to read its new library")
                }
            } else { Text(summary(r)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .font(.callout)
        .padding(.horizontal, IPodWindow.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: hints.tip)
    }
    private func summary(_ r: IPodRecord) -> String {
        [r.contentText, r.freeText].compactMap { $0 }.joined(separator: "  \u{00B7}  ")
    }
}

extension IPodRecord {
    var contentText: String {
        let songs = sync?.songs ?? 0, games = sync?.games.count ?? 0
        if songs == 0 && games == 0 { return "No music" }
        return [songs == 1 ? "1 song" : "\(songs.formatted()) songs", games == 0 ? nil : games == 1 ? "1 game" : "\(games) games"].compactMap { $0 }.joined(separator: ", ")
    }
    var freeText: String? { totalBytes > 0 ? "\((totalBytes - usedBytes).formatted(.byteCount(style: .file))) free" : nil }
}

/// What stands in for the screen while the iPod itself has nothing to show.
private struct Notice: View {
    let session: Session, id: UUID
    @Environment(Store.self) private var store
    @State private var choosing = false

    var body: some View {
        VStack(spacing: 10) {
            if let job = store.syncs[id], job.isRunning, !session.isOn {
                Text(job.title).font(.headline).monospacedDigit()
                ProgressView(value: job.fraction).frame(width: 220).id(job.fraction == nil)
                Text(job.progress.current.isEmpty ? " " : job.progress.current).foregroundStyle(.secondary).lineLimit(1)
                Button("Stop") { job.cancel() }
            } else {
                switch session.power {
                case .on:
                    if session.paused {
                        Button { session.perform(.pause) } label: { Label("Resume", systemImage: "play.fill").font(.title3).padding(6) }
                            .buttonStyle(.glass).help(Control.of(.pause).tooltip)
                    }
                case .starting: wait(session.resetting ? "Restarting" : "Starting")
                case .saving: wait("Saving")
                case .off: EmptyView()
                case .failed(let why):
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.yellow)
                    Text("The iPod Could Not Start").font(.headline)
                    Text(why).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack {
                        if let m = store[id]?.model, !store.shelf.has(m) { Button("Get the Software\u{2026}") { choosing = true } }
                        Button("Try Again") { session.start() }.keyboardShortcut(.defaultAction)
                    }.padding(.top, 4)
                }
            }
        }
        .padding(16).frame(maxWidth: 340)
        .environment(\.colorScheme, .dark) // it always sits on the black screen
        .sheet(isPresented: $choosing) {
            if let m = store[id]?.model { SoftwareSheet(model: m) { session.start() } }
        }
    }
    private func wait(_ t: String) -> some View {
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(t).foregroundStyle(.secondary) }.accessibilityElement(children: .combine)
    }
}

extension Session {
    func resize(_ k: Int, animate: Bool = true) {
        Store.shared.edit(id) { $0.scale = k }
        guard let w = screen.window, !w.styleMask.contains(.fullScreen) else { return }
        let size = IPodWindow.content(k), bar = w.frame.height - w.contentLayoutRect.height
        var f = NSRect(x: 0, y: 0, width: size.width, height: size.height + bar)
        f.origin = NSPoint(x: w.frame.midX - f.width / 2, y: w.frame.maxY - f.height)
        if let room = w.screen?.visibleFrame {
            f.origin.x = max(room.minX, min(f.origin.x, room.maxX - f.width)); f.origin.y = max(room.minY, min(f.origin.y, room.maxY - f.height))
        }
        w.setFrame(f, display: true, animate: animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    func copyScreen() {
        guard let image = screen.image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: ScreenView.native)])
    }
    func saveScreen() {
        guard let image = screen.image, let window = screen.window, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "iPod Screen"
        panel.beginSheetModal(for: window) { answer in
            guard answer == .OK, let url = panel.url else { return }
            do { try png.write(to: url) } catch { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }
}
