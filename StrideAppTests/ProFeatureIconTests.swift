import XCTest
import SwiftUI
@testable import Stride

/// The paywall's feature icon at the accessibility sizes (RELEASE-1.5.1.md D8.1), hosted: the
/// tile `ProFeatureRow` draws (`ProFeatureRow.icon`), measured at its ideal size under each text
/// size. 1.5.0's tile was a fixed 36 × 36 around a glyph that kept growing, so at AX5
/// `calendar.badge.clock` (the Weekly Review row) spilled out and touched the text.
@MainActor
final class ProFeatureIconTests: XCTestCase {

    private static let icons = ["folder.fill", "chart.line.uptrend.xyaxis", "calendar.badge.clock"]

    /// The tile `ProFeatureRow` draws for `icon`, under `size` set from outside, as a screen's
    /// environment would.
    private func tile(_ icon: String, at size: DynamicTypeSize) -> CGSize {
        let host = UIHostingController(rootView: ProFeatureRow.icon(icon, color: .orange)
            .environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    /// The bare glyph at `size` (capped as the row caps it), at its ideal size.
    private func glyph(_ icon: String, at size: DynamicTypeSize) -> CGSize {
        let host = UIHostingController(rootView: Image(systemName: icon).font(.title3).fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    /// 36 × 36 at the default size (the store screenshots do not move), larger at AX2, no larger
    /// at AX5 than at AX2 (the cap), and always square.
    func testTheTileScalesWithTheTextAndStopsAtAX2() {
        for icon in Self.icons {
            XCTAssertEqual(tile(icon, at: .large), CGSize(width: 36, height: 36), icon)
            let ax2 = tile(icon, at: .accessibility2)
            XCTAssertGreaterThan(ax2.width, 36, icon)
            XCTAssertEqual(ax2.width, ax2.height, accuracy: 0.5, icon)
            XCTAssertEqual(tile(icon, at: .accessibility5), ax2, "\(icon): capped at AX2")
            XCTAssertGreaterThanOrEqual(tile(icon, at: .xxxLarge).width, 36, icon)
        }
    }

    /// The glyph stays inside its tile at every size, so the row's 14-pt gap to the text is
    /// always there: at AX5 the clock badge no longer reaches the title.
    func testTheGlyphStaysInsideTheTileAtEverySize() {
        for icon in Self.icons {
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
                let tile = tile(icon, at: size), glyph = glyph(icon, at: size)
                XCTAssertLessThanOrEqual(glyph.width, tile.width, "\(icon) at \(size)")
                XCTAssertLessThanOrEqual(glyph.height, tile.height, "\(icon) at \(size)")
            }
        }
    }
}
