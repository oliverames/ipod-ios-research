import SwiftUI

/// What the window shows over the screen when the iPod itself is not on it.
enum Notice: Equatable {
    case none, starting, paused, downloading
    case missing(String?)
    case failed(String)
}

struct NoticeView: View {
    let notice: Notice
    var download: () -> Void = {}
    var choose: () -> Void = {}
    var retry: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            switch notice {
            case .none: EmptyView()
            case .starting: wait("Starting iPod")
            case .downloading: wait("Downloading from Apple")
            case .paused:
                Image(systemName: "pause.fill").font(.system(size: 34))
                Text("Paused").font(.headline)
            case .missing(let problem):
                Image(systemName: "externaldrive.badge.questionmark").font(.system(size: 38)).foregroundStyle(.secondary)
                Text("iPod Software Needed").font(.title3.weight(.semibold))
                Text(problem ?? "The simulator runs Apple's own software for the iPod with video, version 1.3. It is not included.")
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Choose File\u{2026}", action: choose)
                    Button("Download from Apple", action: download).keyboardShortcut(.defaultAction)
                }.padding(.top, 4)
            case .failed(let text):
                Image(systemName: "exclamationmark.triangle").font(.system(size: 34)).foregroundStyle(.yellow)
                Text("The iPod Could Not Start").font(.title3.weight(.semibold))
                Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Choose File\u{2026}", action: choose)
                    Button("Try Again", action: retry).keyboardShortcut(.defaultAction)
                }.padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: 360)
        .environment(\.colorScheme, .dark) // it always sits on the black screen
    }

    private func wait(_ text: String) -> some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }
}

struct ShortcutsView: View {
    private let groups: [(String, [(String, String)])] = [
        ("Keyboard", [
            ("Scroll", "\u{2191}  \u{2193}"), ("Select", "Return"), ("Menu", "Esc or Delete"), ("Play/Pause", "Space"),
            ("Previous, Next", "\u{2190}  \u{2192}"), ("Hold switch", "\u{2318}L"), ("Reset", "\u{2303}\u{2318}R"),
        ]),
        ("Trackpad and Mouse", [
            ("Scroll", "Two fingers or wheel"), ("Select", "Click the screen"), ("Menu", "Swipe right"), ("Select", "Swipe left"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 28, verticalSpacing: 7) {
                ForEach(groups, id: \.0) { title, rows in
                    Text(title).font(.headline).padding(.top, title == groups[0].0 ? 0 : 12)
                    ForEach(rows.indices, id: \.self) { i in
                        GridRow {
                            Text(rows[i].0).foregroundStyle(.secondary)
                            Text(rows[i].1)
                        }
                    }
                }
            }
            Text("Holding a key holds the button. Hold Menu to return to the main menu, and Next or Previous to move through a song.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 340, alignment: .leading)
    }
}
