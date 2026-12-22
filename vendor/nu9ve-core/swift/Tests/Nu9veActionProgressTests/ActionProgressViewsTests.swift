#if os(macOS)
import AppKit
import Foundation
import Nu9veAction
import Nu9veActionProgress
import Nu9veTheme
import SwiftUI
import Testing

// The views build and lay out in every skin, running and in each closing. What they look like is checked
// by hand in the app that adopts them; here, that nothing traps and that the monitor stops at the end.

private func record(_ state: String, extra: String = "") -> Data {
    let running = state == "running"
    return Data("""
    {"contract":"nu9ve-action/1","progress_id":"a","action":"copy","label":"Copiando finales","state":"\(state)",\
    "stage":"copying","overall_done":\(running ? 40 : 100),"overall_total":100,"unit":"bytes","files_done":4,"files_total":10,\
    \(running ? "\"current\":{\"name\":\"C0001.MP4\",\"from\":\"A\",\"to\":\"B\",\"action\":\"copy\",\"file_done\":5,\"file_total\":10}," : "")\
    "log":[{"at":"2026-11-26T18:00:01Z","kind":"copied","name":"C0000.MP4","target":"B"}],"cancellable":\(running),\
    "started_at":"2026-11-26T18:00:00Z","progressed_at":"2026-11-26T18:00:02Z","updated_at":"2026-11-26T18:00:02Z"\(extra)}
    """.utf8)
}

private let finished: [(String, String)] = [
    ("complete", ",\"outcome\":{\"summary\":\"10 archivos\",\"warnings\":[]}"),
    ("complete", ",\"outcome\":{\"summary\":\"9 archivos\",\"warnings\":[{\"code\":\"changed\",\"message\":\"1 cambió\"}]}"),
    ("failed", ",\"error\":{\"code\":\"disk_full\",\"message\":\"Lleno\"},\"resumable\":true"),
    ("cancelled", ",\"resumable\":false"),
]

private func snapshots() throws -> [ActionSnapshot] {
    let now = try #require(actionInstant("2026-11-26T18:00:03Z"))
    var shown: [ActionSnapshot] = []
    var running = ActionWatch(progressID: "a")
    shown.append(running.read(record("running"), at: now))
    for (state, extra) in finished {
        var watch = ActionWatch(progressID: "a")
        shown.append(watch.read(record(state, extra: extra), at: now))
    }
    return shown
}

@MainActor
@Test func everyViewLaysOutInEverySkin() throws {
    let all = try snapshots()
    #expect(all.map(\.display) == [.running, .complete, .completeWithWarnings, .failed, .cancelled])
    for skin in ThemeSkin.allCases {
        let style = ActionProgressStyle(skin: skin, roles: ThemeRoles(skin: skin, dark: false, base: ThemeColor(hex: "#2F78D6")!))
        for snapshot in all {
            let views: [AnyView] = [
                AnyView(ActionProgressScreen(snapshot, note: "Si cancelas, nada se borra.")),
                AnyView(ActionProgressCompact([snapshot]) { _ in }),
                AnyView(ActionProgressIndicator([snapshot]) {}),
            ]
            for view in views {
                let host = NSHostingView(rootView: view.environment(\.actionProgressStyle, style))
                host.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width > 0, "\(skin) \(snapshot.display)")
            }
        }
    }
}

/// A bar a third full must not read as full or empty: its done part and the rest differ, whatever the skin, era, mode
/// and height. In the tinted era a dark Macintosh has light ink, and a fixed white track hid it.
@MainActor
@Test func aBarShowsHowFarItIs() throws {
    let base = try #require(ThemeColor(hex: "#FFBB5C"))
    for skin in ThemeSkin.allCases where skin != .terminal {
        for (era, dark) in [(ThemeEra.original, false), (.original, true), (.tinted, false), (.tinted, true)] {
            let style = ActionProgressStyle(skin: skin, roles: ThemeRoles(skin: skin, dark: dark, base: base, era: era))
            for height in [4.0, 6, 10, 18] {
                let renderer = ImageRenderer(content: ActionProgressBar(fraction: 0.34, height: height)
                    .environment(\.actionProgressStyle, style).frame(width: 200, height: height))
                renderer.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                // The middle row over a stretch, not a point: Windows 9x leaves gaps between its blocks.
                func light(_ columns: Range<Int>) throws -> Double {
                    try columns.map { x in
                        let color = try #require(bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
                        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
                    }.reduce(0, +) / Double(columns.count)
                }
                let done = try light(20..<120), rest = try light(200..<380)
                #expect(abs(done - rest) > 0.15, "\(skin) \(era) dark=\(dark) \(height) pt: \(done) and \(rest)")
            }
        }
    }
}

@MainActor
@Test func theMonitorStopsWhenTheActionEnds() async throws {
    let replies = Replies([record("running"), record("complete", extra: finished[0].1)])
    let now = try #require(actionInstant("2026-11-26T18:00:03Z"))
    let monitor = ActionMonitor(progressID: "a", clock: { now }) { _ in await replies.next() }
    await monitor.readOnce()
    #expect(monitor.snapshot.display == .running)
    await monitor.readOnce()
    #expect(monitor.snapshot.display == .complete)
    #expect(monitor.lastFetchError == nil)
}

@MainActor
@Test func aFailedFetchKeepsTheLastSnapshot() async throws {
    struct Down: Error {}
    let monitor = ActionMonitor(progressID: "a") { _ in throw Down() }
    await monitor.readOnce()
    #expect(monitor.snapshot.display == .preparing)
    #expect(monitor.lastFetchError != nil)
}

private actor Replies {
    var queue: [Data]
    init(_ queue: [Data]) { self.queue = queue }
    func next() -> Data { queue.count > 1 ? queue.removeFirst() : queue[0] }
}
#endif

/// The bounding box of what is drawn over a white background, in points.
@MainActor
private func drawnBox(_ view: some View, width: Double, height: Double) throws -> CGRect {
    let host = NSHostingView(rootView: view.background(Color.white))
    host.frame = NSRect(x: 0, y: 0, width: width, height: height)
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    var box = CGRect.null
    let sx = Double(rep.pixelsWide) / width, sy = Double(rep.pixelsHigh) / height
    for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
            guard let c = rep.colorAt(x: x, y: y), c.brightnessComponent < 0.9 else { continue }
            box = box.union(CGRect(x: Double(x) / sx, y: Double(y) / sy, width: 1, height: 1))
        }
    }
    return box
}

@MainActor
@Test func theScreenIsCenteredAndNoWiderThanItsMaximum() throws {
    let running = try #require(try snapshots().first)
    let style = ActionProgressStyle(skin: .glass, roles: ThemeRoles(skin: .glass, dark: false, base: ThemeColor(hex: "#2F78D6")!))
    let screen = ActionProgressScreen(running, title: "Copiando", run: ActionRun(position: 2, count: 6))
        .environment(\.actionProgressStyle, style)
    let box = try drawnBox(screen, width: 1400, height: 900)
    #expect(!box.isNull)
    // Everything inside the centered column, and the column's content reaching both halves of it.
    let column = ActionProgressScreen<EmptyView>.maxContentWidth
    #expect(box.minX >= 700 - column / 2 - 1 && box.maxX <= 700 + column / 2 + 1, "\(box)")
    #expect(box.minX < 700 - column / 4 && box.maxX > 700 + column / 4, "\(box)")
    #expect(abs(box.midY - 450) < 40, "\(box)")
}

@Test func aRunOfSeveralStepsSaysTheStepAndTheTotal() throws {
    let snapshot = ActionSnapshot(display: .running, percent: 25, fraction: 0.25, eta: .none)
    let run = ActionRun(position: 2, count: 6)
    #expect(ActionProgressScreen<EmptyView>.runLine(run, snapshot) == "Paso 2 de 6 · este paso 25\u{00A0}% · total 20\u{00A0}%")
    let noTotal = ActionSnapshot(display: .running, percent: nil, fraction: nil, eta: .none)
    #expect(ActionProgressScreen<EmptyView>.runLine(ActionRun(position: 3, count: 2), noTotal) == "Paso 3 de 3 · total 66\u{00A0}%")
}
