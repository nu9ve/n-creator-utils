import Foundation
import Nu9veJSON

// «Poner al día» as one row of fixed height (2026-12-08, asked by the user): every pending thing is the same catch-up
// with another icon or flow, so Inicio groups the rows by kind into chips (SD, Stalker, finals, batches,
// conversations, closeouts…) with a count and a state color, and leaves the room below to the content. What runs or
// not is still decided inside the run; a chip only opens it at its kind. Pure, so the grouping and the summary are
// tested without a window.

public enum CatchupChips {
    /// A kind of pending row: one chip each, in this order.
    public enum Kind: String, CaseIterable, Sendable {
        case card, stalker, missions, finals, work, closure, music, conversations, workCopy, plan, job

        public var symbol: String {
            switch self {
            case .card: "sdcard"
            case .stalker: "record.circle"
            case .missions: "map"
            case .finals: "film"
            case .work: "externaldrive.badge.plus"
            case .closure: "checkmark.seal"
            case .music: "music.note.list"
            case .conversations: "bubble.left.and.text.bubble.right"
            case .workCopy: "arrow.triangle.2.circlepath"
            case .plan: "tray.full"
            case .job: "clock.arrow.circlepath"
            }
        }
    }

    /// How a row stands before the run: it prepares on its own (green), it needs the person (amber) or it cannot go
    /// yet (red). Ordered from the least to the most urgent: a chip takes the worst of its rows.
    public enum Status: Int, Comparable, Sendable {
        case auto, review, blocked
        public static func < (a: Status, b: Status) -> Bool { a.rawValue < b.rawValue }
    }

    /// One row of «Poner al día» as the chips see it.
    public struct Entry: Equatable, Sendable {
        public let id: String
        public let kind: Kind
        public let status: Status
        /// Checked in the batch (what «Poner al día · N» counts).
        public let checked: Bool
        public init(id: String, kind: Kind, status: Status, checked: Bool) {
            self.id = id; self.kind = kind; self.status = status; self.checked = checked
        }
    }

    public struct Chip: Equatable, Identifiable, Sendable {
        public let kind: Kind
        /// The rows of this kind, in the list's order.
        public let ids: [String]
        public let status: Status
        public let checked: Int
        public var id: String { kind.rawValue }
        public var count: Int { ids.count }
    }

    /// The chips of a list: one per kind present, in `Kind` order, each with the worst status of its rows.
    public static func chips(_ entries: [Entry]) -> [Chip] {
        Kind.allCases.compactMap { kind in
            let rows = entries.filter { $0.kind == kind }
            guard let worst = rows.map(\.status).max() else { return nil }
            return Chip(kind: kind, ids: rows.map(\.id), status: worst, checked: rows.filter(\.checked).count)
        }
    }

    /// Whether a mounted card is a pending row (U8, 2026-12-17): only when nüün knows what to do with it, by its
    /// family, its device or the project it last went to. A USB stick or a disk it does not recognize, or one read
    /// without hints (no destination online), stays in Ingreso → Entrada to inspect by hand and is not a chip.
    public static func cardActionable(_ hint: JSONValue) -> Bool {
        let family = hint["family"].string
        return (!family.isEmpty && family != "generic") || !hint["device"]["label"].string.isEmpty
            || !hint["device"]["model"].string.isEmpty || !hint["last_project"].string.isEmpty
    }

    public struct Summary: Equatable, Sendable {
        public var auto = 0
        public var review = 0
        public var blocked = 0
        public var isEmpty: Bool { auto + review + blocked == 0 }
    }

    /// «N se preparan solos · N por revisar · N bloqueados», by row.
    public static func summary(_ entries: [Entry]) -> Summary {
        var summary = Summary()
        for entry in entries {
            switch entry.status {
            case .auto: summary.auto += 1
            case .review: summary.review += 1
            case .blocked: summary.blocked += 1
            }
        }
        return summary
    }

    /// Where a chip opens the run: its first checked row that is not blocked, else its first row that is not
    /// blocked; nil when all of its rows are blocked (the chip then opens the fix, as the old row did).
    public static func target(_ chip: Chip, in entries: [Entry]) -> String? {
        let rows = chip.ids.compactMap { id in entries.first { $0.id == id } }.filter { $0.status != .blocked }
        return (rows.first(where: \.checked) ?? rows.first)?.id
    }
}
