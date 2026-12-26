import AppKit
import IPodCore

/// Shows the LCD as large as the window allows, with crisp pixels at any size.
final class ScreenView: NSView {
    static let native = NSSize(width: BCM2722.width, height: BCM2722.height)
    static let margin: CGFloat = 20

    var onPress: ((Bool) -> Void)?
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
        setAccessibilityHelp("Use the arrow keys to scroll, Return to select, and Escape for Menu.")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var wantsUpdateLayer: Bool { true }

    var screenFrame: NSRect {
        let full = window?.styleMask.contains(.fullScreen) == true
        let inset = full ? 0 : Self.margin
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
            let full = window?.styleMask.contains(.fullScreen) == true
            layer?.backgroundColor = full ? NSColor.black.cgColor : NSColor.windowBackgroundColor.cgColor
            bezel.borderColor = NSColor.separatorColor.cgColor
            bezel.borderWidth = full ? 0 : 1
        }
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let full = window?.styleMask.contains(.fullScreen) == true
        bezel.frame = full ? screenFrame : screenFrame.insetBy(dx: -8, dy: -8)
        bezel.cornerRadius = full ? 0 : 10
        picture.frame = full ? bezel.bounds : bezel.bounds.insetBy(dx: 8, dy: 8)
        CATransaction.commit()
        needsDisplay = true
        let wanted = Int((picture.bounds.width * (window?.backingScaleFactor ?? 2) / Self.native.width).rounded(.up))
        if min(8, max(1, wanted)) != scale { scale = min(8, max(1, wanted)); render() }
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
        picture.opacity = dimmed ? 0.35 : backlight ? 1 : 0.3
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        if screenFrame.contains(convert(event.locationInWindow, from: nil)) { onPress?(true) } else { window?.performDrag(with: event) }
    }
    override func mouseUp(with event: NSEvent) { onPress?(false) }
}
