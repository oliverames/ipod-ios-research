import IPodCore
import SwiftUI

/// How much of the iPod the window shows.
enum BodyShape: String, Codable, CaseIterable {
    /// With its wheel, or only the screen, which is then larger.
    case whole, large
}

/// What the iPod is made of: one of the colors it was sold in, or glass.
enum Finish: String, Codable, CaseIterable {
    case white, black, glass
    var title: String { switch self { case .glass: "Liquid Glass"; case .white: "White"; case .black: "Black" } }
}

/// The measurements of the window. The body grows with the screen; the controls keep their size.
struct Layout {
    let shape: BodyShape
    /// Points for each of the iPod's pixels.
    let k: CGFloat

    static let gap: CGFloat = 16, plate: CGFloat = 44, bar: CGFloat = 56, message: CGFloat = 34
    /// Room for the shadow, the name and the controls.
    static let sides: CGFloat = 48, top: CGFloat = 12, above = top + plate + gap, below = gap + bar + 10 + message + 14

    /// One millimeter of the real iPod, whose screen is 50.8 mm wide.
    var mm: CGFloat { ScreenView.native.width * k / 50.8 }
    var body: CGSize {
        shape == .whole ? CGSize(width: 61.8 * mm, height: 103.5 * mm)
            : CGSize(width: (ScreenView.native.width + 56) * k, height: (ScreenView.native.height + 56) * k)
    }
    var corner: CGFloat { shape == .whole ? 5.3 * mm : 32 * k }
    var screenTop: CGFloat { shape == .whole ? 5.6 * mm : 28 * k }
    var wheel: (center: CGFloat, size: CGFloat, button: CGFloat) { (72.5 * mm, 39 * mm, 14 * mm) }
    var window: CGSize { CGSize(width: body.width + 2 * Self.sides, height: body.height + Self.above + Self.below) }

    init(_ shape: BodyShape, _ k: CGFloat) { self.shape = shape; self.k = k }
    /// The largest iPod that fits a window of this size.
    init(_ shape: BodyShape, fitting size: CGSize) {
        let one = Layout(shape, 1).body
        self.init(shape, max(0.5, min((size.width - 2 * Self.sides) / one.width, (size.height - Self.above - Self.below) / one.height)))
    }
}

/// The colors of one finish, matched to photos of the real ones.
struct Paint {
    var face: [Color], wheel: [Color], ink: Color, button: [Color], line: Color
    /// How brightly the clear front reflects, or nothing for the metal one.
    var gloss: Double, edge: Color, metal = false

    static let white = Paint(face: [Color(red: 0.985, green: 0.985, blue: 0.98), Color(red: 0.955, green: 0.955, blue: 0.945), Color(red: 0.915, green: 0.915, blue: 0.905)],
                             wheel: [Color(red: 0.80, green: 0.80, blue: 0.79), Color(red: 0.835, green: 0.835, blue: 0.825)], ink: .white,
                             button: [Color(red: 0.97, green: 0.97, blue: 0.965), Color(red: 0.94, green: 0.94, blue: 0.93)], line: .black.opacity(0.16), gloss: 0.9, edge: .white)
    static let black = Paint(face: [Color(white: 0.075), Color(white: 0.035), Color(white: 0.02)], wheel: [Color(white: 0.33), Color(white: 0.29)], ink: Color(white: 0.95),
                             button: [Color(white: 0.03), Color(white: 0.09)], line: .black.opacity(0.6), gloss: 0.20, edge: Color(white: 0.5))
    static let silver = Paint(face: [Color(white: 0.87), Color(white: 0.82), Color(white: 0.76)], wheel: [Color(white: 0.965), Color(white: 0.94)], ink: Color(white: 0.52),
                              button: [Color(white: 0.76), Color(white: 0.86)], line: .black.opacity(0.18), gloss: 0, edge: Color(white: 0.97), metal: true)
}

/// The front of the iPod, with its screen and, on the whole iPod, its wheel.
struct IPodFront<Screen: View>: View {
    let layout: Layout
    /// Nothing means glass.
    let paint: Paint?
    var press: ((Action, Bool?) -> Void)?
    /// Wheel positions, clockwise when positive.
    var turn: ((Double) -> Void)?
    @ViewBuilder let screen: Screen
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private static var steel: CGFloat { 2.5 }

    var body: some View {
        let l = layout, shape = RoundedRectangle(cornerRadius: l.corner, style: .continuous)
        ZStack(alignment: .top) {
            shadow(shape)
            if let m = paint { solid(m, shape) } else { glass(shape) }
            if contrast == .increased { shape.strokeBorder(paint == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.gray), lineWidth: 2) }
            screen
                .frame(width: ScreenView.native.width * l.k + 2 * ScreenView.bezelWidth, height: ScreenView.native.height * l.k + 2 * ScreenView.bezelWidth)
                .background { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black) }
                // The screen lies under the same clear sheet as the rest of the front.
                .overlay {
                    ZStack {
                        LinearGradient(stops: [.init(color: .white.opacity(0.07), location: 0), .init(color: .clear, location: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .clipShape(.rect(cornerRadius: 8, style: .continuous))
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous).inset(by: -0.5).stroke(edge, lineWidth: 1)
                    }.allowsHitTesting(false)
                }
                .padding(.top, l.screenTop - ScreenView.bezelWidth)
            if l.shape == .whole {
                Color.clear.overlay(alignment: .top) {
                    Wheel(size: l.wheel.size, center: l.wheel.button, paint: paint, press: press, turn: turn)
                        .padding(.top, l.wheel.center - l.wheel.size / 2)
                }
                .clipShape(shape).transition(.opacity)
            }
        }
        .frame(width: l.body.width, height: l.body.height, alignment: .top)
        .contentShape(shape)
        .gesture(WindowDragGesture())
    }

    private var edge: Color { paint == nil || paint!.ink == .white ? .black.opacity(0.22) : .white.opacity(paint!.metal ? 0.5 : 0.22) }

    /// Falls only around the body, so that it never darkens the glass.
    private func shadow(_ shape: RoundedRectangle) -> some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(0.34), radius: 20, y: 14)
            .shadow(color: .black.opacity(0.42), radius: 5, y: 5)
            .mask { Rectangle().padding(-60).overlay { shape.blendMode(.destinationOut) }.compositingGroup() }
            .allowsHitTesting(false)
    }

    private func glass(_ shape: RoundedRectangle) -> some View {
        let dark = scheme == .dark
        return Color.clear
            .glassEffect(.regular.tint(dark ? .black.opacity(0.28) : .white.opacity(0.16)), in: shape)
            // The polished edge, bright where the light comes from, and the thickness inside it.
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.65 : 0.95), .white.opacity(0.25), .white.opacity(0.12), .white.opacity(dark ? 0.35 : 0.75)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                shape.strokeBorder(.white.opacity(dark ? 0.12 : 0.30), lineWidth: 9).blur(radius: 5).clipShape(shape)
            }
    }

    private func solid(_ m: Paint, _ shape: RoundedRectangle) -> some View {
        let size = layout.body
        return ZStack {
            // The polished steel back, seen as a bright line around the front.
            let steel = LinearGradient(stops: [.init(color: Color(white: 0.45), location: 0), .init(color: Color(white: 0.97), location: 0.05), .init(color: Color(white: 0.62), location: 0.2),
                                               .init(color: Color(white: 0.9), location: 0.5), .init(color: Color(white: 0.58), location: 0.78), .init(color: Color(white: 0.98), location: 0.95), .init(color: Color(white: 0.5), location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
            shape.fill(steel).offset(y: Self.steel)
            shape.fill(steel)
            let front = shape.inset(by: 1.25)
            front.fill(LinearGradient(colors: m.face, startPoint: .top, endPoint: .bottom))
            if m.metal {
                // Anodized aluminum: matte, and darker where the edge turns away.
                front.strokeBorder(.black.opacity(0.20), lineWidth: 4).blur(radius: 3).clipShape(front)
                front.strokeBorder(LinearGradient(colors: [m.edge, m.edge.opacity(0.2)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            } else {
                // Clear plastic over the color: a window high on the left, and a low glow by the bottom edge.
                RadialGradient(colors: [.white.opacity(m.gloss), .white.opacity(m.gloss * 0.35), .clear], center: UnitPoint(x: 0.08, y: 0), startRadius: 0, endRadius: size.height * 0.62).clipShape(front)
                RadialGradient(colors: [.white.opacity(m.gloss * 0.8), .clear], center: UnitPoint(x: 0.3, y: 1.06), startRadius: 0, endRadius: size.width * 0.55).clipShape(front)
                front.strokeBorder(.black.opacity(0.16), lineWidth: 4).blur(radius: 3).clipShape(front)
                front.strokeBorder(LinearGradient(colors: [m.edge.opacity(0.95), m.edge.opacity(0.25), m.edge.opacity(0.6)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
    }
}

/// The click wheel. It is one more way in: the keys and the trackpad do all of this too.
private struct Wheel: View {
    let size: CGFloat, center: CGFloat, paint: Paint?
    let press: ((Action, Bool?) -> Void)?, turn: ((Double) -> Void)?
    @State private var touch: Touch?
    @State private var lit: Action?
    @State private var spot = UnitPoint.center
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private struct Touch { let id = UUID(), action: Action; var angle: Double, turned = 0.0, turning = false, held = false }

    private var dark: Bool { scheme == .dark }
    private var ink: Color {
        // White on light gray, as on the real one, is too faint for some.
        if contrast == .increased, let paint, paint.ink != Paint.black.ink { return .black }
        return paint?.ink ?? (dark ? .white : Color(white: 0.08))
    }
    /// Frosted enough for the markings to read over any desktop.
    private var face: AnyShapeStyle {
        if let paint { return AnyShapeStyle(LinearGradient(colors: paint.wheel, startPoint: .top, endPoint: .bottom)) }
        let solid = opaque || contrast == .increased
        return AnyShapeStyle(dark ? Color(white: 0.10).opacity(solid ? 1 : 0.58) : Color(white: 1).opacity(solid ? 1 : 0.62))
    }

    var body: some View {
        ZStack {
            Circle().fill(face)
            // The wheel gives a little where it is pressed.
            Circle().fill(RadialGradient(colors: [.black.opacity(lit == nil || lit == .select ? 0 : 0.22), .clear], center: spot, startRadius: 0, endRadius: size * 0.34))
            rim
            Text("MENU").font(.system(size: max(10, size * 0.066), weight: .semibold)).modifier(Lit(on: lit == .menu)).offset(y: -size * 0.42)
            symbol("backward.end.alt.fill", .previous).offset(x: -size * 0.397)
            symbol("forward.end.alt.fill", .next).offset(x: size * 0.397)
            HStack(spacing: size * 0.014) { symbol("play.fill", .play); symbol("pause.fill", .play) }.offset(y: size * 0.415)
            Circle().fill(paint.map { AnyShapeStyle(LinearGradient(colors: $0.button, startPoint: .top, endPoint: .bottom)) } ?? AnyShapeStyle(dark ? Color(white: 1).opacity(0.14) : Color(white: 1).opacity(0.70)))
                .overlay { Circle().strokeBorder(paint?.line ?? (dark ? .white.opacity(0.25) : .black.opacity(0.08)), lineWidth: contrast == .increased ? 2 : 1) }
                .overlay { Circle().fill(.black.opacity(lit == .select ? 0.16 : 0)) }
                .frame(width: center, height: center)
        }
        .foregroundStyle(ink)
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(moved).onEnded { _ in ended() })
        .help("Click Menu, Previous, Next, Play/Pause or the center button, or drag around the wheel to scroll")
        .accessibilityRepresentation {
            // Each button where it is on the wheel.
            ZStack {
                ForEach([(Action.menu, 0.0, -1.0), (.previous, -1, 0), (.select, 0, 0), (.next, 1, 0), (.play, 0, 1)], id: \.0) { a, x, y in
                    Button { press?(a, nil) } label: { Text(Control.of(a).title).frame(width: size * 0.28, height: size * 0.28) }
                        .buttonStyle(.plain).offset(x: x * size * 0.36, y: y * size * 0.36)
                }
            }.frame(width: size, height: size)
        }
        .disabled(press == nil).allowsHitTesting(press != nil).accessibilityHidden(press == nil)
    }

    @ViewBuilder private var rim: some View {
        let width: CGFloat = contrast == .increased ? 2 : 1
        if let paint { Circle().strokeBorder(paint.line, lineWidth: width) }
        else if contrast == .increased { Circle().strokeBorder(.primary, lineWidth: width) }
        else { Circle().strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.45 : 0.95), .white.opacity(dark ? 0.12 : 0.45)], startPoint: .top, endPoint: .bottom), lineWidth: width) }
    }
    private func symbol(_ n: String, _ a: Action) -> some View {
        Image(systemName: n).font(.system(size: max(9, size * 0.061), weight: .regular)).modifier(Lit(on: lit == a))
    }
    private struct Lit: ViewModifier { let on: Bool; func body(content: Content) -> some View { content.opacity(on ? 0.45 : 1).scaleEffect(on ? 0.94 : 1) } }

    // A click presses, a longer one holds, and a drag around the ring turns.
    private func moved(_ v: DragGesture.Value) {
        func offset(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - size / 2, y: p.y - size / 2) }
        let p = offset(v.location), angle = atan2(p.y, p.x) * 180 / .pi
        guard var t = touch else {
            let a: Action = hypot(p.x, p.y) < center / 2 ? .select : abs(p.x) > abs(p.y) ? (p.x < 0 ? .previous : .next) : (p.y < 0 ? .menu : .play)
            touch = Touch(action: a, angle: angle, held: a == .select); lit = a
            spot = UnitPoint(x: v.location.x / size, y: v.location.y / size)
            // The center button cannot turn, so it presses at once. On the ring, wait to see whether this is a turn.
            if a == .select { press?(a, true); return }
            let id = touch?.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard touch?.id == id, touch?.turning == false, touch?.held == false, lit == a else { return }
                touch?.held = true; press?(a, true)
            }
            return
        }
        guard t.action != .select, !t.held else { return }
        var d = angle - t.angle
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        t.angle = angle; t.turned += d
        if !t.turning, abs(t.turned) > 6 { t.turning = true; lit = nil }
        // As on the iPod, a full turn is 96 positions, and the iPod itself decides how fast that scrolls.
        if t.turning { turn?(t.turned / 3.75); t.turned = 0 }
        touch = t
    }
    private func ended() {
        if let t = touch { if t.held { press?(t.action, false) } else if !t.turning { press?(t.action, nil) } }
        touch = nil; lit = nil
    }
}

/// Dragging a corner of the iPod makes it larger or smaller.
struct Corners: View {
    let session: Session, shape: BodyShape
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
        let one = Layout(shape, 1).body
        let dx = (right ? 1 : -1) * (m.x - s.mouse.x) / one.width, dy = (bottom ? -1 : 1) * (m.y - s.mouse.y) / one.height
        let k = Layout(shape, fitting: s.frame.size).k + (abs(dx) > abs(dy) ? dx : dy)
        let size = Layout(shape, max(Session.smallest(shape), k)).window
        w.setFrame(NSRect(x: right ? s.frame.minX : s.frame.maxX - size.width, y: bottom ? s.frame.maxY - size.height : s.frame.minY, width: size.width, height: size.height), display: true)
    }
}
