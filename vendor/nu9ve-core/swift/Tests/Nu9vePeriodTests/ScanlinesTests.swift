import CoreGraphics
import Nu9vePeriod
import SwiftUI
import Testing

@Suite("Scanlines")
struct ScanlinesTests {
    @Test func oneLineEveryThreePointsByDefault() {
        let lines = Scanlines.lines(in: CGSize(width: 40, height: 9))
        #expect(lines == [
            CGRect(x: 0, y: 0, width: 40, height: 1),
            CGRect(x: 0, y: 3, width: 40, height: 1),
            CGRect(x: 0, y: 6, width: 40, height: 1)
        ])
    }

    @Test func theLastLineIsCutAtTheBottom() {
        let lines = Scanlines.lines(in: CGSize(width: 10, height: 7), spacing: 3, thickness: 2)
        #expect(lines.map(\.minY) == [0, 3, 6])
        #expect(lines.last?.height == 1)
    }

    @Test func spacingAndThicknessChangeTheRows() {
        let lines = Scanlines.lines(in: CGSize(width: 10, height: 100), spacing: 4, thickness: 2)
        #expect(lines.count == 25)
        #expect(lines.allSatisfy { $0.height == 2 && $0.width == 10 })
        #expect(lines[1].minY == 4)
    }

    @Test func nothingToDrawWithoutRoom() {
        #expect(Scanlines.lines(in: .zero).isEmpty)
        #expect(Scanlines.lines(in: CGSize(width: 10, height: 10), spacing: 0).isEmpty)
        #expect(Scanlines.lines(in: CGSize(width: 10, height: 10), thickness: 0).isEmpty)
        #expect(Scanlines.lines(in: CGSize(width: 0, height: 10)).isEmpty)
    }

    @MainActor
    @Test func rendersOffscreen() {
        let renderer = ImageRenderer(content: Scanlines().frame(width: 120, height: 30))
        #expect(renderer.cgImage?.width == Int(120 * renderer.scale))
    }
}
