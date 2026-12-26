import SwiftUI

/// The keys, trackpad and mouse for each control, from the table that defines them.
struct ControlsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 9) {
                GridRow {
                    Text("")
                    Label("Keyboard", systemImage: "keyboard"); Label("Trackpad", systemImage: "hand.draw"); Label("Mouse", systemImage: "computermouse")
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                ForEach(Control.Group.allCases, id: \.self) { g in
                    Divider()
                    Text(g.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(Control.all.filter { $0.group == g }) { c in
                        GridRow {
                            VStack(alignment: .leading, spacing: 1) {
                                Label(c.title, systemImage: c.symbol).labelStyle(Aligned())
                                if let n = c.note { Text(n).font(.caption).foregroundStyle(.secondary).padding(.leading, 28).fixedSize(horizontal: false, vertical: true) }
                            }.frame(width: 270, alignment: .leading)
                            Keys(control: c)
                            Text(c.trackpad ?? "").foregroundStyle(.secondary)
                            Text(c.mouse ?? "").foregroundStyle(.secondary)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            Divider()
            Text("A plain mouse does everything a trackpad does. Holding a key or a mouse button holds the iPod\u{2019}s button. The iPod only listens while its window is in front.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 800)
    }
    private struct Aligned: LabelStyle {
        func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 8) { c.icon.frame(width: 20).foregroundStyle(.tint); c.title } }
    }
}

struct Keys: View {
    let control: Control
    var body: some View {
        HStack(spacing: 5) {
            ForEach(control.keys.indices, id: \.self) { i in
                Text(control.keys[i].label).font(.callout.monospaced()).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 5))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.separator) }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel(control.keyText)
    }
}

/// Shown the first time an iPod starts, and again from the Help menu.
struct Introduction: View {
    private struct Page { let title: String, text: String, actions: [Action] }
    private let pages = [
        Page(title: "Getting around", text: "Your trackpad, mouse or keyboard takes the place of the click wheel.", actions: [.scrollDown, .select, .menu]),
        Page(title: "Playing music", text: "Scrolling changes the volume whenever Now Playing is on the screen.", actions: [.play, .next, .volume]),
        Page(title: "Good to know", text: "Close the window and the iPod is put away. It continues from the same spot next time.", actions: [.mainMenu, .hold, .controls]),
    ]
    @State private var page = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let p = pages[page]
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text(p.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(p.text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(.top, 28).padding(.horizontal, 40)
            Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 0) {
                GridRow {
                    Text("")
                    Label("Keyboard", systemImage: "keyboard"); Label("Trackpad", systemImage: "hand.draw"); Label("Mouse", systemImage: "computermouse")
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.bottom, 10)
                ForEach(p.actions) { a in
                    Divider()
                    row(Control.of(a))
                }
            }.padding(.horizontal, 32).padding(.top, 26)
            Spacer(minLength: 0)
            HStack {
                Button("Skip") { dismiss() }.keyboardShortcut(.cancelAction).opacity(page == pages.count - 1 ? 0 : 1).disabled(page == pages.count - 1)
                Spacer()
                HStack(spacing: 6) { ForEach(pages.indices, id: \.self) { i in Circle().fill(i == page ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 7) } }
                    .accessibilityElement().accessibilityLabel("Page \(page + 1) of \(pages.count)")
                Spacer()
                if page > 0 { Button("Back") { page -= 1 } }
                Button(page == pages.count - 1 ? "Start" : "Continue") { if page == pages.count - 1 { dismiss() } else { page += 1 } }.keyboardShortcut(.defaultAction)
            }.padding(20)
        }
        .frame(width: 620, height: 400)
    }

    private func row(_ c: Control) -> some View {
        let pair: Control? = c.action == .scrollDown ? .of(.scrollUp) : c.action == .next ? .of(.previous) : nil
        return GridRow {
            HStack(spacing: 10) {
                Image(systemName: c.action == .scrollDown ? "arrow.up.arrow.down" : c.symbol).font(.title3).foregroundStyle(.tint).frame(width: 26).accessibilityHidden(true)
                Text(c.action == .scrollDown ? "Scroll" : c.action == .next ? "Skip" : c.title).font(.headline)
            }
            HStack(spacing: 5) { if let pair { Keys(control: pair) }; Keys(control: c) }
            Text(c.trackpad ?? "").frame(maxWidth: 130, alignment: .leading)
            Text(pair != nil && c.action == .next ? "Side buttons" : c.mouse ?? "").frame(maxWidth: 110, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}
