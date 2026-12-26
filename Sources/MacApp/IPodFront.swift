import SwiftUI

/// What the iPod's front is made of.
enum Finish: String, Codable, CaseIterable {
    case glass, white, black
    var title: String { switch self { case .glass: "Glass"; case .white: "White"; case .black: "Black" } }
    var tint: Color? {
        switch self {
        case .glass: nil
        case .white: Color(white: 0.97).opacity(0.82)
        case .black: Color(white: 0.06).opacity(0.80)
        }
    }
    var scheme: ColorScheme? { switch self { case .glass: nil; case .white: .light; case .black: .dark } }
}

/// The iPod: a thick piece of glass with the screen set into it.
struct IPodFront<Screen: View>: View {
    let finish: Finish, scale: CGFloat
    @ViewBuilder let screen: Screen
    @Environment(\.colorScheme) private var system
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18 + 7 * scale, style: .continuous)
        let dark = (finish.scheme ?? system) == .dark
        ZStack {
            Color.clear
                .glassEffect(finish.tint.map { .regular.tint($0) } ?? .regular, in: shape)
                .environment(\.colorScheme, dark ? .dark : .light)
            // The polished edge, bright where the light comes from.
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.55 : 0.95), .white.opacity(0.10), .black.opacity(dark ? 0.35 : 0.10), .white.opacity(dark ? 0.25 : 0.6)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
            if contrast == .increased { shape.strokeBorder(.primary, lineWidth: 1.5) }
            screen
                .background { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black).shadow(color: .black.opacity(0.35), radius: 3, y: 1) }
                // The lip around the screen, lit from below as a recess is.
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).inset(by: -1.5)
                        .stroke(LinearGradient(colors: [.black.opacity(0.45), .white.opacity(dark ? 0.35 : 0.9)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
        }
        .contentShape(shape)
        .gesture(WindowDragGesture())
    }
}

/// Dragging a corner of the iPod makes it larger or smaller.
struct Corners: View {
    let session: Session
    @State private var start: (frame: NSRect, mouse: NSPoint)?

    var body: some View {
        ZStack {
            ForEach([Alignment.topLeading, .topTrailing, .bottomLeading, .bottomTrailing].indices, id: \.self) { i in
                let right = i % 2 == 1, bottom = i > 1
                Color.clear.contentShape(.rect).frame(width: 20, height: 20)
                    .pointerStyle(.frameResize(position: bottom ? (right ? .bottomTrailing : .bottomLeading) : (right ? .topTrailing : .topLeading)))
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { _ in drag(right, bottom) }.onEnded { _ in start = nil })
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing][i])
            }
        }.accessibilityHidden(true)
    }

    /// Measured on the display, because the window moves under the pointer.
    private func drag(_ right: Bool, _ bottom: Bool) {
        guard let w = session.screen.window else { return }
        let m = NSEvent.mouseLocation
        guard let s = start else { start = (w.frame, m); return }
        let k0 = IPodWindow.scale(for: s.frame.size)
        let dx = (right ? 1 : -1) * (m.x - s.mouse.x) / (ScreenView.native.width + 8), dy = (bottom ? -1 : 1) * (m.y - s.mouse.y) / (ScreenView.native.height + 8)
        let size = IPodWindow.content(max(1, k0 + (abs(dx) > abs(dy) ? dx : dy)))
        w.setFrame(NSRect(x: right ? s.frame.minX : s.frame.maxX - size.width, y: bottom ? s.frame.maxY - size.height : s.frame.minY, width: size.width, height: size.height), display: true)
    }
}
