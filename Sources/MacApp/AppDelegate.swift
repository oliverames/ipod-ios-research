import AppKit
import IPodCore
import SwiftUI
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let library = Library()
    private let emulator = Emulator()
    private let screen = ScreenView(frame: .zero)
    private var overlay: NSHostingView<NoticeView>!
    private var window: NSWindow!
    private var shortcuts: NSWindow?
    private var monitor: Any?
    private var notice = Notice.starting { didSet { show(notice) } }
    private var paused = false, hold = false, resetting = false
    private var mouseHeld = false
    private var holdItem, pauseItem, muteItem: NSMenuItem!

    // MARK: Start

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.mainMenu = makeMenu()
        overlay = NSHostingView(rootView: NoticeView(notice: .none))
        overlay.translatesAutoresizingMaskIntoConstraints = false
        screen.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.centerXAnchor.constraint(equalTo: screen.centerXAnchor), overlay.centerYAnchor.constraint(equalTo: screen.centerYAnchor),
        ])

        window = NSWindow(contentRect: NSRect(origin: .zero, size: size(2)), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "iPod"
        window.contentView = screen
        window.contentMinSize = size(1)
        window.collectionBehavior = .fullScreenPrimary
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("iPod")
        window.makeFirstResponder(screen)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()

        emulator.onFrame = { [weak self] in self?.screen.show($0) }
        emulator.onBacklight = { [weak self] in self?.screen.backlight = $0 }
        emulator.onState = { [weak self] in self?.changed($0) }
        emulator.muted = UserDefaults.standard.bool(forKey: "muted")
        screen.onPress = { [weak self] in self?.click($0) }
        watchInput()
        NotificationCenter.default.addObserver(self, selector: #selector(releaseAll), name: NSMenu.didBeginTrackingNotification, object: nil)
        start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ note: Notification) { emulator.stop() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    private func start() {
        paused = false; hold = false; resetting = false
        screen.show(nil)
        screen.backlight = true
        do {
            let firmware = try library.firmware()
            emulator.start(firmware: firmware) { [library] in try library.disk(for: firmware) }
        } catch Library.Problem.missingFirmware {
            emulator.stop(); notice = .missing(nil)
        } catch {
            emulator.stop(); notice = .failed(error.localizedDescription)
        }
        updateTitle()
    }

    private func changed(_ s: Emulator.State) {
        switch s {
        case .stopped: break
        case .starting: resetting = false; screen.show(nil); screen.backlight = true; notice = .starting
        case .running: if !paused { notice = .none }
        case .failed(let text): notice = .failed(text)
        }
        updateTitle()
    }

    private func show(_ n: Notice) {
        overlay.rootView = NoticeView(notice: n, download: { [weak self] in self?.download() },
                                      choose: { [weak self] in self?.install(nil) }, retry: { [weak self] in self?.start() })
        overlay.isHidden = n == .none
        screen.dimmed = n == .paused
        let spoken: String
        switch n {
        case .none: spoken = "Running"
        case .starting: spoken = "Starting"
        case .paused: spoken = "Paused"
        case .downloading: spoken = "Downloading iPod software"
        case .missing: spoken = "iPod software needed"
        case .failed: spoken = "Could not start"
        }
        screen.setAccessibilityValue(spoken)
    }

    private func updateTitle() {
        holdItem.state = hold ? .on : .off
        muteItem.state = emulator.muted ? .on : .off
        pauseItem.title = paused ? "Resume" : "Pause"
        window.subtitle = resetting ? "Resetting" : [hold ? "Hold" : nil, emulator.muted ? "Muted" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Input

    private var controllable: Bool { emulator.state == .running && !paused }
    private var accepting: Bool { controllable && window.isKeyWindow && window.attachedSheet == nil }

    /// Keys come through here rather than as menu shortcuts so that a held key
    /// is a held button.
    private func watchInput() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .scrollWheel, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            switch event.type {
            case .scrollWheel: return self.scroll(event) ? nil : event
            case .flagsChanged:
                if !event.modifierFlags.isDisjoint(with: [.command, .control, .option]) { self.releaseAll() }
                return event
            default: return self.key(event) ? nil : event
            }
        }
    }

    private func key(_ e: NSEvent) -> Bool {
        let down = e.type == .keyDown
        guard accepting, !down || e.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        let repeating = down && e.isARepeat
        if down { NSCursor.setHiddenUntilMouseMoves(true) }
        switch e.keyCode {
        case 125, 126:
            let d: WheelInput.Direction = e.keyCode == 125 ? .down : .up
            if !repeating { emulator.input { i, now in down ? i.startTurning(d, at: now) : i.stopTurning(d) } }
        default:
            guard let b = Self.buttons[e.keyCode] else { return false }
            if !repeating { button(b, down) }
        }
        return true
    }
    private static let buttons: [UInt16: WheelButtons] = [36: .select, 76: .select, 53: .menu, 51: .menu, 49: .play, 123: .previous, 124: .next]

    private func button(_ b: WheelButtons, _ down: Bool) {
        emulator.input { i, now in down ? i.press(b, at: now) : i.release(b, at: now) }
    }
    private func tap(_ b: WheelButtons) {
        guard controllable else { return }
        button(b, true); button(b, false)
    }

    private func click(_ down: Bool) {
        if down {
            guard accepting else { return }
            mouseHeld = true
            button(.select, true)
        } else if mouseHeld { mouseHeld = false; button(.select, false) }
    }

    private func scroll(_ e: NSEvent) -> Bool {
        guard accepting else { return false }
        let dx = Double(e.scrollingDeltaX), dy = Double(e.scrollingDeltaY)
        guard e.hasPreciseScrollingDeltas else {
            emulator.input { i, _ in i.scroll(notches: dy) }
            return true
        }
        let phase: WheelInput.ScrollPhase
        if !e.momentumPhase.isEmpty { phase = .coasting }
        else if e.phase.contains(.mayBegin) || e.phase.contains(.began) { phase = .began }
        else if !e.phase.isDisjoint(with: [.ended, .cancelled]) { phase = .ended }
        else { phase = .moved }
        // A swipe reads the same way round whichever way scrolling is set.
        let across = e.isDirectionInvertedFromDevice ? dx : -dx
        let bare = e.phase.isEmpty && e.momentumPhase.isEmpty // a smooth mouse wheel has no gesture
        emulator.input { i, now in
            if bare { i.scroll(points: dy, momentum: false); return }
            guard let swipe = i.trackpad(dx: across, dy: dy, phase: phase) else { return }
            let b: WheelButtons = swipe == .back ? .menu : .select
            i.press(b, at: now); i.release(b, at: now)
        }
        return true
    }

    @objc private func releaseAll() {
        mouseHeld = false
        emulator.input { i, _ in i.releaseAll() }
    }
    func windowDidResignKey(_ note: Notification) { if !resetting { releaseAll() } }
    func windowDidEnterFullScreen(_ note: Notification) { screen.needsLayout = true }
    func windowDidExitFullScreen(_ note: Notification) { screen.needsLayout = true }

    // MARK: Commands

    @objc private func pressSelect() { tap(.select) }
    @objc private func pressMenu() { tap(.menu) }
    @objc private func pressPlay() { tap(.play) }
    @objc private func pressNext() { tap(.next) }
    @objc private func pressPrevious() { tap(.previous) }
    @objc private func scrollUp() { step(.up) }
    @objc private func scrollDown() { step(.down) }
    private func step(_ d: WheelInput.Direction) {
        guard controllable else { return }
        emulator.input { i, now in i.startTurning(d, at: now); i.stopTurning(d) }
    }

    @objc private func toggleHold() {
        guard controllable else { return }
        hold.toggle(); emulator.setHold(hold); updateTitle()
    }

    /// Holds Menu and Select until the iPod restarts, as on the real one.
    @objc private func reset() {
        guard controllable, !resetting else { return }
        releaseAll()
        resetting = true
        button(.menu, true); button(.select, true)
        updateTitle()
    }

    @objc private func togglePause() {
        guard emulator.state == .running, !resetting else { return }
        paused.toggle()
        releaseAll()
        emulator.setPaused(paused)
        notice = paused ? .paused : .none
        updateTitle()
    }
    @objc private func toggleMute() {
        emulator.muted.toggle()
        UserDefaults.standard.set(emulator.muted, forKey: "muted")
        updateTitle()
    }

    @objc private func copyScreen() {
        guard let image = screen.image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: NSSize(width: BCM2722.width, height: BCM2722.height))])
    }
    @objc private func saveScreen() {
        guard let image = screen.image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "iPod Screen"
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let url = panel.url else { return }
            do { try png.write(to: url) } catch { if let w = self?.window { NSAlert(error: error).beginSheetModal(for: w) } }
        }
    }

    @objc private func install(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.message = "Choose Apple\u{2019}s iPod software (iPod_25.1.3.ipsw) or the firmware file inside it."
        panel.prompt = "Install"
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard let self, answer == .OK, let url = panel.url else { return }
            do { try self.library.install(url); self.start() }
            catch {
                if case .missing = self.notice { self.notice = .missing(error.localizedDescription) }
                else { NSAlert(error: error).beginSheetModal(for: self.window) }
            }
        }
    }

    private func download() {
        notice = .downloading
        Task { @MainActor in
            do { try await library.download(); start() }
            catch { notice = .missing(error.localizedDescription) }
        }
    }

    @objc private func eraseDisk() {
        let alert = NSAlert()
        alert.messageText = "Erase the iPod\u{2019}s disk?"
        alert.informativeText = "The iPod restarts with a new, empty disk. The old disk image moves to the Trash."
        alert.addButton(withTitle: "Erase").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard let self, answer == .alertFirstButtonReturn else { return }
            self.emulator.stop()
            do { try self.library.eraseDisk(); self.start() } catch { self.notice = .failed(error.localizedDescription) }
        }
    }

    private func size(_ k: CGFloat) -> NSSize {
        NSSize(width: ScreenView.native.width * k + 2 * ScreenView.margin, height: ScreenView.native.height * k + 2 * ScreenView.margin)
    }
    @objc private func resize(_ sender: NSMenuItem) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size(CGFloat(sender.tag))))
        frame.origin = NSPoint(x: window.frame.midX - frame.width / 2, y: window.frame.maxY - frame.height)
        if let room = window.screen?.visibleFrame {
            frame.origin.x = max(room.minX, min(frame.origin.x, room.maxX - frame.width))
            frame.origin.y = max(room.minY, min(frame.origin.y, room.maxY - frame.height))
        }
        window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    @objc private func showShortcuts() {
        if shortcuts == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ShortcutsView()))
            w.title = "iPod Shortcuts"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            shortcuts = w
        }
        shortcuts?.makeKeyAndOrderFront(nil)
    }

    // MARK: Menus

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(togglePause): return emulator.state == .running && !resetting
        case #selector(toggleHold), #selector(pressSelect), #selector(pressMenu), #selector(pressPlay), #selector(pressNext), #selector(pressPrevious),
             #selector(scrollUp), #selector(scrollDown): return controllable
        case #selector(reset): return controllable && !resetting
        case #selector(copyScreen), #selector(saveScreen): return screen.image != nil && window.attachedSheet == nil
        case #selector(install), #selector(eraseDisk): return window.attachedSheet == nil && notice != .downloading
        case #selector(resize): return !window.styleMask.contains(.fullScreen)
        default: return true
        }
    }

    private func makeMenu() -> NSMenu {
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = key.isEmpty ? [] : flags
            i.target = target
            i.tag = tag
            return i
        }
        func character(_ c: Int) -> String { String(UnicodeScalar(UInt32(c))!) }
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = m
            bar.addItem(holder)
            return m
        }
        let line = NSMenuItem.separator
        let name = "iPod Simulator"
        _ = menu(name, [
            item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), line(),
            item("Hide \(name)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), line(),
            item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = menu("File", [
            item("Install iPod Software\u{2026}", #selector(install), "o", target: self),
            item("Save Screen Image\u{2026}", #selector(saveScreen), "s", target: self), line(),
            item("Erase iPod Disk\u{2026}", #selector(eraseDisk), target: self), line(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        _ = menu("Edit", [item("Copy Screen", #selector(copyScreen), "c", target: self)])
        holdItem = item("Hold", #selector(toggleHold), "l", target: self)
        pauseItem = item("Pause", #selector(togglePause), "p", [.command, .control], target: self)
        muteItem = item("Mute", #selector(toggleMute), "m", [.command, .shift], target: self)
        _ = menu("Controls", [
            item("Scroll Up", #selector(scrollUp), character(NSUpArrowFunctionKey), [], target: self),
            item("Scroll Down", #selector(scrollDown), character(NSDownArrowFunctionKey), [], target: self),
            item("Select", #selector(pressSelect), "\r", [], target: self),
            item("Menu", #selector(pressMenu), "\u{1b}", [], target: self), line(),
            item("Play/Pause", #selector(pressPlay), " ", [], target: self),
            item("Previous", #selector(pressPrevious), character(NSLeftArrowFunctionKey), [], target: self),
            item("Next", #selector(pressNext), character(NSRightArrowFunctionKey), [], target: self), line(),
            holdItem,
            item("Reset (Hold Menu and Select)", #selector(reset), "r", [.command, .control], target: self), line(),
            pauseItem, muteItem,
        ])
        _ = menu("View", [
            item("Actual Size", #selector(resize), "1", target: self, tag: 1),
            item("Double Size", #selector(resize), "2", target: self, tag: 2),
            item("Triple Size", #selector(resize), "3", target: self, tag: 3), line(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        NSApp.windowsMenu = menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:))),
        ])
        NSApp.helpMenu = menu("Help", [item("iPod Shortcuts", #selector(showShortcuts), "/", target: self)])
        return bar
    }
}
