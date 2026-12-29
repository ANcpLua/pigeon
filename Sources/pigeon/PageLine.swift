import AppKit
import SwiftUI

/// Scroll bars that stay, as Windows has them (Alexander, 2026-12-29): with a trackpad macOS shows none until something scrolls, and
/// a list of eight agents looked like five. This is macOS' own setting **Show scroll bars: Always**, for this program alone and
/// only while it runs. A bar is there where there is more than fits.
@MainActor
enum ScrollBars {
    static func stay() {
        var words = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        words["AppleShowScrollBars"] = "Always"
        UserDefaults.standard.setVolatileDomain(words, forName: UserDefaults.argumentDomain)
    }
}

/// The line between the message with its agents and the mail below. It is dragged with the mouse, or moved with the arrow keys
/// once Tab has reached it, and it stays where it was left.
struct PageLine: View {
    static let height: CGFloat = 11
    static let space = "page"
    private static let step: CGFloat = 0.03

    let total: CGFloat
    /// The upper part's share as it is now, and as it was left, or 0 before anybody moved it.
    let now: CGFloat
    @Binding var share: Double

    var body: some View {
        ZStack {
            Divider()
            Capsule().fill(Color(nsColor: .tertiaryLabelColor)).frame(width: 44, height: 5)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .pointerStyle(.rowResize)
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space)).onChanged { move(to: $0.location.y / total) })
        .focusable(interactions: .edit)
        .onMoveCommand { direction in
            if direction == .up { move(to: now - Self.step) }
            if direction == .down { move(to: now + Self.step) }
        }
        .help("Drag this line to give the agents or the mail more room")
        .accessibilityElement()
        .accessibilityLabel("Line between the message and the mail")
        .accessibilityValue("\(Int((now * 100).rounded())) percent for the message")
        .accessibilityAdjustableAction { move(to: now + ($0 == .increment ? Self.step : -Self.step)) }
    }

    private func move(to new: CGFloat) {
        guard total > 0 else { return }
        share = Double(Self.upper(of: total, share: new) / total)
    }

    /// The upper part's height: its share, with room for two agents above and for the mail's list below.
    static func upper(of total: CGFloat, share: CGFloat) -> CGFloat {
        guard share > 0 else { return max((total * 0.42).rounded(), 340) }
        return min(max((total * share).rounded(), 250), max(total - 300, 250))
    }
}
