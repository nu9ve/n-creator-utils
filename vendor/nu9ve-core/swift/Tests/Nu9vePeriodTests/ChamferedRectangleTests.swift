import CoreGraphics
import Nu9vePeriod
import SwiftUI
import Testing

@Suite("Chamfered rectangle")
struct ChamferedRectangleTests {
    @Test func cutsTheTopLeftAndBottomRightCorners() {
        let points = ChamferedRectangle.points(in: CGRect(x: 0, y: 0, width: 40, height: 20), cut: 5)
        #expect(points == [
            CGPoint(x: 5, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 40, y: 15),
            CGPoint(x: 35, y: 20), CGPoint(x: 0, y: 20), CGPoint(x: 0, y: 5)
        ])
    }

    @Test func theCutStopsAtHalfTheShorterSide() {
        let points = ChamferedRectangle.points(in: CGRect(x: 10, y: 10, width: 30, height: 8), cut: 20)
        #expect(points[0] == CGPoint(x: 14, y: 10))
        #expect(points[2] == CGPoint(x: 40, y: 14))
        #expect(ChamferedRectangle.points(in: CGRect(x: 0, y: 0, width: 10, height: 10), cut: -3)[0] == .zero)
    }

    @Test func insetShrinksTheOutline() {
        let shape = ChamferedRectangle(cut: 3).inset(by: 2)
        let bounds = shape.path(in: CGRect(x: 0, y: 0, width: 20, height: 20)).boundingRect
        #expect(bounds == CGRect(x: 2, y: 2, width: 16, height: 16))
        #expect(ChamferedRectangle(cut: 3).inset(by: 30).path(in: CGRect(x: 0, y: 0, width: 20, height: 20)).isEmpty)
    }

    @Test func theCutCornersAreOutside() {
        let path = ChamferedRectangle(cut: 6).path(in: CGRect(x: 0, y: 0, width: 30, height: 30))
        #expect(!path.contains(CGPoint(x: 1, y: 1)))
        #expect(!path.contains(CGPoint(x: 29, y: 29)))
        #expect(path.contains(CGPoint(x: 29, y: 1)))
        #expect(path.contains(CGPoint(x: 1, y: 29)))
    }

    @MainActor
    @Test func rendersOffscreen() {
        let renderer = ImageRenderer(content: ChamferedRectangle(cut: 4).strokeBorder(.pink, lineWidth: 1).frame(width: 60, height: 24))
        #expect(renderer.cgImage?.width == Int(60 * renderer.scale))
        #expect(renderer.cgImage?.height == Int(24 * renderer.scale))
    }
}
