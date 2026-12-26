import Foundation
@testable import Nu9vePeriod
import Nu9veTheme
import SwiftUI
import Testing

@Suite("Level meter")
struct LevelMeterTests {
    private let base = ThemeColor(0.2, 0.4, 0.9)

    @Test func theScalePlacesALevel() {
        let scale = LevelScale()
        #expect(scale.position(-60) == 0)
        #expect(scale.position(-30) == 0.5)
        #expect(scale.position(0) == 1)
        #expect(scale.position(12) == 1)
        #expect(scale.position(-.infinity) == 0)
        #expect(scale.position(.nan) == 0)
        #expect(LevelScale(floor: 0, ceiling: -10).ceiling == 1)
    }

    @Test func zonesStartOverTheirLimit() {
        let scale = LevelScale(warm: -12, hot: -3)
        #expect(scale.zone(-12) == .normal)
        #expect(scale.zone(-11.9) == .warm)
        #expect(scale.zone(-3) == .warm)
        #expect(scale.zone(-2.9) == .hot)
    }

    @Test func aLinearPeakInDecibels() {
        #expect(LevelScale.decibels(1) == 0)
        #expect(abs(LevelScale.decibels(0.5) + 6.0206) < 0.001)
        #expect(LevelScale.decibels(0) == -.infinity)
        #expect(LevelScale.decibels(-1) == -.infinity)
    }

    @Test func thePeakRisesAtOnceAndLasts() {
        var hold = LevelHold()
        let start = Date(timeIntervalSince1970: 1000)
        hold.feed(-20, at: start)
        #expect(hold.peak == -20)
        hold.feed(-30, at: start + 1)
        #expect(hold.peak == -20)
        hold.feed(-10, at: start + 1.2)
        #expect(hold.peak == -10)
        hold.feed(-30, at: start + 2.6)
        #expect(hold.peak == -10)
        hold.feed(-30, at: start + 2.7)
        #expect(hold.peak == -30)
        hold.feed(.nan, at: start + 9)
        #expect(hold.peak == -30)
        hold.clear()
        #expect(hold == LevelHold())
    }

    @MainActor
    private func image(_ level: Double?, skin: ThemeSkin, peak: Nu9veLevelMeter.Peak = .none, scale: LevelScale = LevelScale(),
                       axis: Axis = .horizontal) throws -> NSBitmapImageRep {
        let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: true, base: base))
        let meter = Nu9veLevelMeter(level: level, peak: peak, scale: scale, axis: axis, thickness: 12)
            .frame(width: axis == .horizontal ? 200 : nil, height: axis == .vertical ? 200 : nil)
            .environment(\.skinControls, colors)
        return NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: meter).cgImage))
    }

    /// How many pixels along the middle differ from the empty meter.
    @MainActor
    private func lit(_ level: Double, skin: ThemeSkin, axis: Axis = .horizontal) throws -> [Int] {
        let empty = try image(nil, skin: skin, axis: axis), full = try image(level, skin: skin, axis: axis)
        let horizontal = axis == .horizontal
        return (0..<200).filter { step in
            let x = horizontal ? step : 6, y = horizontal ? 6 : step
            return full.colorAt(x: x, y: y) != empty.colorAt(x: x, y: y)
        }
    }

    /// Exact in every skin, also in the ones cut in blocks: the last lit pixel is the level.
    @MainActor
    @Test func theBarEndsAtTheLevelInEverySkin() throws {
        for skin in ThemeSkin.allCases {
            let end = try #require(try lit(-30, skin: skin).last)
            #expect((94...101).contains(end), "\(skin): \(end)")
            #expect(try lit(-60, skin: skin).isEmpty, "\(skin)")
        }
    }

    @MainActor
    @Test func aVerticalMeterFillsFromTheBottom() throws {
        let pixels = try lit(-45, skin: .glass, axis: .vertical)
        #expect(try #require(pixels.first) >= 148)
        #expect(try #require(pixels.last) >= 195)
    }

    @MainActor
    @Test func theZonesAreDrawnInTheirRoles() throws {
        let colors = SkinControlColors(skin: .glass, roles: ThemeRoles(skin: .glass, dark: true, base: base))
        let bar = try image(0, skin: .glass)
        // Against the same color drawn the same way: the renderer's color space is not the roles'.
        func near(_ x: Int, _ role: Color) throws -> Bool {
            let plain = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: role.frame(width: 4, height: 4)).cgImage))
            return bar.colorAt(x: x, y: 6) == plain.colorAt(x: 2, y: 2)
        }
        #expect(try near(60, colors.accent))
        #expect(try near(190, colors.warning))
        #expect(try near(198, colors.danger))
    }

    @MainActor
    @Test func aPeakIsMarkedPastTheBar() throws {
        let without = try image(-40, skin: .glass), with = try image(-40, skin: .glass, peak: .at(-15))
        #expect(without.colorAt(x: 149, y: 6) != with.colorAt(x: 149, y: 6))
        #expect(without.colorAt(x: 120, y: 6) == with.colorAt(x: 120, y: 6))
    }

    @Test func voiceOverReadsTheLevel() {
        #expect(Nu9veLevelMeter.spoken(nil, scale: LevelScale()) == Text("Inactivo"))
        #expect(Nu9veLevelMeter.spoken(-80, scale: LevelScale()) == Text("En silencio"))
        #expect(Nu9veLevelMeter.spoken(-12.4, scale: LevelScale()) == Text(verbatim: "-12 dBFS"))
    }

    @MainActor
    @Test func keycapsRenderInEverySkinAndKeepTheirSize() throws {
        for skin in ThemeSkin.allCases {
            let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: false, base: base))
            func size(_ cap: Nu9veKeycap) throws -> CGSize {
                let image = try #require(ImageRenderer(content: cap.environment(\.skinControls, colors)).cgImage)
                return CGSize(width: image.width, height: image.height)
            }
            #expect(try size(Nu9veKeycap("K")) == size(Nu9veKeycap("K", dimmed: true)), "\(skin)")
            #expect(try size(Nu9veKeycap("⇧⌘E")).width > size(Nu9veKeycap("E")).width, "\(skin)")
            #expect(try size(Nu9veKeycap("K", size: .row)).height > size(Nu9veKeycap("K")).height, "\(skin)")
        }
    }

    /// `NU9VE_CONTROL_SHOTS=<folder>` saves the meter and the keycap in every skin, light and dark.
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_CONTROL_SHOTS"] != nil))
    func shots() throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["NU9VE_CONTROL_SHOTS"]))
        let sheet = HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { dark in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ThemeSkin.allCases, id: \.self) { skin in
                        let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: dark, base: base))
                        HStack(spacing: 14) {
                            VStack(spacing: 5) {
                                Nu9veLevelMeter(level: -22, peak: .at(-14))
                                Nu9veLevelMeter(level: -3, peak: .at(-0.5), thickness: 10)
                                Nu9veLevelMeter(level: 1.5, scale: LevelScale(floor: -48, ceiling: 3), thickness: 14)
                                Nu9veLevelMeter(level: nil, thickness: 10)
                            }.frame(width: 190)
                            Nu9veLevelMeter(level: -8, peak: .at(-4), axis: .vertical, thickness: 10).frame(height: 56)
                            Nu9veKeycap("K")
                            Nu9veKeycap("⇧⌘E", dimmed: true)
                            Nu9veKeycap("⇧⌘E", size: .row)
                        }
                        .padding(12).frame(width: 370, height: 84, alignment: .leading)
                        .background(colors.surface).environment(\.skinControls, colors)
                    }
                }
            }
        }
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        let data = NSBitmapImageRep(cgImage: try #require(renderer.cgImage)).representation(using: .png, properties: [:])
        try #require(data).write(to: folder.appendingPathComponent("controls.png"))
    }
}
