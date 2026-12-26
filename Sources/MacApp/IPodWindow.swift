import IPodCore
import SwiftUI

struct IPodWindow: View {
    let id: UUID, last: IPodRecord
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hints = Hints.shared
    @State private var fullScreen = false
    @State private var pointer = Pointer()

    /// The clear space around the iPod, where the controls float.
    static let sides: CGFloat = 28, above: CGFloat = 46, below: CGFloat = 112
    /// The front of the iPod for a screen drawn at `k` times its size.
    static func front(_ k: CGFloat) -> CGSize {
        let edge = 2 * (14 + 4 * k + ScreenView.bezelWidth)
        return CGSize(width: ScreenView.native.width * k + edge, height: ScreenView.native.height * k + edge)
    }
    static func content(_ scale: CGFloat) -> CGSize {
        let f = front(scale)
        return CGSize(width: f.width + 2 * sides, height: f.height + above + below)
    }
    /// The largest screen that fits a window of this size.
    static func scale(for size: CGSize) -> CGFloat {
        let fixed = 2 * (14 + ScreenView.bezelWidth)
        return max(0.5, min((size.width - 2 * sides - fixed) / (ScreenView.native.width + 8), (size.height - above - below - fixed) / (ScreenView.native.height + 8)))
    }

    var body: some View {
        let s = store.session(id), r = store[id] ?? last
        // They stay for as long as there is something to do with them.
        let shown = pointer.awake || s.power != .on || s.paused || NSWorkspace.shared.isVoiceOverEnabled
        GeometryReader { g in
            if fullScreen { wide(s, r, shown) } else { floating(s, r, shown, Self.scale(for: g.size)) }
        }
        .ignoresSafeArea()
        .frame(minWidth: Self.content(1).width, minHeight: Self.content(1).height)
        .background { PointerWatch(pointer: pointer) }
        .animation(still ? .easeOut(duration: 0.2) : .smooth(duration: 0.35), value: shown)
        .navigationTitle(r.name)
        .containerBackground(.clear, for: .window)
        .windowFullScreenBehavior(.enabled)
        .focusedSceneValue(\.session, s)
        .focusedSceneValue(\.chosen, id)
        .sheet(isPresented: Binding(get: { hints.introducing == id }, set: { if !$0 { hints.finishIntroduction() } })) { Introduction() }
        .onAppear { s.pointer = pointer; s.start(); DispatchQueue.main.async { s.resize(r.scale, animate: false); s.showFrame(shown) } }
        .onDisappear { s.suspend() }
        .onChange(of: shown) { s.showFrame(shown) }
        .onChange(of: s.power) { if s.power == .on { pointer.stir(for: 4); firstTips(r) } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { if $0.object as? NSWindow === s.screen.window { fullScreen = true } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { if $0.object as? NSWindow === s.screen.window { fullScreen = false; s.resize(r.scale, animate: false) } }
    }

    private func floating(_ s: Session, _ r: IPodRecord, _ shown: Bool, _ k: CGFloat) -> some View {
        let front = Self.front(k)
        return VStack(spacing: 0) {
            HStack {
                if shown { NamePlate(name: r.name, status: s.statusText).transition(.opacity) }
                Spacer(minLength: 0)
            }.frame(height: Self.above, alignment: .top)
            IPodFront(finish: r.finish ?? .glass, scale: k) {
                ScreenHost(session: s).overlay { Notice(session: s, id: id) }
                    .frame(width: ScreenView.native.width * k + 2 * ScreenView.bezelWidth, height: ScreenView.native.height * k + 2 * ScreenView.bezelWidth)
            }
            .frame(width: front.width, height: front.height)
            .overlay { Corners(session: s) }
            VStack(spacing: 10) {
                if shown { ControlBar(session: s, id: id, r: r, axis: .horizontal) }
                Message(session: s, id: id)
            }
            .padding(.top, 14)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Full screen: the picture as large as it goes, with the controls beside it.
    private func wide(_ s: Session, _ r: IPodRecord, _ shown: Bool) -> some View {
        ZStack {
            Color.black
            ScreenHost(session: s).overlay { Notice(session: s, id: id) }
            HStack { Spacer(); if shown { ControlBar(session: s, id: id, r: r, axis: .vertical) } }.padding(16)
            VStack { Spacer(); Message(session: s, id: id) }.padding(24)
        }
        .environment(\.colorScheme, .dark)
    }

    private func firstTips(_ r: IPodRecord) {
        Task {
            try? await Task.sleep(for: .seconds(4))
            if r.music.isEmpty && (r.sync?.songs ?? 0) == 0 { hints.offer(.music, id) }
            else if store.session(id).resumed { hints.offer(.resume, id) } else { hints.offer(.scroll, id) }
        }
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
                        Button { session.perform(.pause) } label: { Label("Resume", systemImage: "play.fill").font(.title3).padding(.horizontal, 16).padding(.vertical, 9).background(.black.opacity(0.7), in: .capsule) }
                            .buttonStyle(.plain).foregroundStyle(.white).help(Control.of(.pause).tooltip)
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
        let size = IPodWindow.content(CGFloat(k))
        var f = NSRect(origin: NSPoint(x: w.frame.midX - size.width / 2, y: w.frame.maxY - size.height), size: size)
        if let room = w.screen?.visibleFrame {
            f.origin.x = max(room.minX, min(f.origin.x, room.maxX - f.width)); f.origin.y = max(room.minY, min(f.origin.y, room.maxY - f.height))
        }
        w.setFrame(f, display: true, animate: animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    /// The window itself is clear, so that only the iPod and its controls are seen.
    func dress(_ w: NSWindow) {
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        w.isMovableByWindowBackground = false
    }
    /// The close, minimize and full screen buttons come and go with the controls.
    func showFrame(_ on: Bool) {
        guard let w = screen.window else { return }
        let fade = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup {
            $0.duration = fade ? 0.3 : 0
            for b in [.closeButton, .miniaturizeButton, .zoomButton] as [NSWindow.ButtonType] {
                w.standardWindowButton(b)?.animator().alphaValue = on || w.styleMask.contains(.fullScreen) ? 1 : 0
            }
        }
    }

    func copyScreen() {
        guard let image = screen.picture(Screenshots.scale) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: ScreenView.native)])
    }
    /// Saves exactly what the iPod shows: its own pixels, without the light, the pause or the window.
    func takeScreenshot() {
        guard let image = screen.picture(Screenshots.scale) else { return }
        do {
            let url = try Screenshots.save(image)
            screen.flash()
            let shot = Shot(url: url, picture: NSImage(cgImage: image, size: ScreenView.native))
            self.shot = shot
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if self.shot == shot { self.shot = nil } }
        } catch { if let w = screen.window { NSAlert(error: error).beginSheetModal(for: w) } }
    }
}

struct Shot: Equatable { let url: URL, picture: NSImage }

/// Where screenshots go, and how large they are.
enum Screenshots {
    static let sizeKey = "screenshotScale", folderKey = "screenshotFolder"
    static var scale: Int { let k = UserDefaults.standard.integer(forKey: sizeKey); return k == 0 ? 4 : k }
    @MainActor static var folder: URL {
        if let p = UserDefaults.standard.string(forKey: folderKey), !p.isEmpty { return URL(fileURLWithPath: p) }
        if ProcessInfo.processInfo.environment["IPODSIM_HOME"] != nil { return Store.shared.home.appendingPathComponent("Screenshots") }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
    @MainActor static func save(_ image: CGImage) throws -> URL {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "iPod Screenshot " + f.string(from: Date())
        var url = folder.appendingPathComponent(base + ".png"), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(base) \(n).png"); n += 1 }
        try png.write(to: url, options: .withoutOverwriting)
        return url
    }
}
