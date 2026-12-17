import Testing
import Nu9veJSON
@testable import NuunCore

@Suite struct CatchupChipsTests {
    typealias E = CatchupChips.Entry

    let entries: [E] = [
        E(id: "card:/Volumes/A", kind: .card, status: .review, checked: true),
        E(id: "stalker:/s", kind: .stalker, status: .auto, checked: true),
        E(id: "finals:x", kind: .finals, status: .blocked, checked: false),
        E(id: "card:/Volumes/B", kind: .card, status: .blocked, checked: false),
        E(id: "music:t", kind: .music, status: .auto, checked: false),
        E(id: "suite:c", kind: .conversations, status: .auto, checked: true),
    ]

    @Test func groupsByKindInFixedOrder() {
        let chips = CatchupChips.chips(entries)
        #expect(chips.map(\.kind) == [.card, .stalker, .finals, .music, .conversations])
        #expect(chips[0].ids == ["card:/Volumes/A", "card:/Volumes/B"])
        #expect(chips[0].count == 2 && chips[0].checked == 1)
    }

    @Test func chipTakesTheWorstStatus() {
        let chips = Dictionary(uniqueKeysWithValues: CatchupChips.chips(entries).map { ($0.kind, $0) })
        #expect(chips[.card]?.status == .blocked)
        #expect(chips[.stalker]?.status == .auto)
        #expect(chips[.finals]?.status == .blocked)
    }

    @Test func summaryCountsRows() {
        let summary = CatchupChips.summary(entries)
        #expect(summary == CatchupChips.Summary(auto: 3, review: 1, blocked: 2))
        #expect(CatchupChips.summary([]).isEmpty)
        #expect(CatchupChips.chips([]).isEmpty)
    }

    @Test func targetPrefersCheckedUnblockedRows() {
        let chips = Dictionary(uniqueKeysWithValues: CatchupChips.chips(entries).map { ($0.kind, $0) })
        #expect(CatchupChips.target(chips[.card]!, in: entries) == "card:/Volumes/A")
        #expect(CatchupChips.target(chips[.music]!, in: entries) == "music:t")
        #expect(CatchupChips.target(chips[.finals]!, in: entries) == nil)
    }

    @Test func onlyACardNuunKnowsWhatToDoWithIsAPendingRow() {
        #expect(CatchupChips.cardActionable(.object(["family": .string("sony")])))
        #expect(CatchupChips.cardActionable(.object(["family": .string("generic"), "device": .object(["label": .string("DJI Mavic Air 2")])])))
        #expect(CatchupChips.cardActionable(.object(["family": .string("generic"), "last_project": .string("e64")])))
        // A USB stick it does not recognize, or a card read without hints.
        #expect(!CatchupChips.cardActionable(.object(["family": .string("generic")])))
        #expect(!CatchupChips.cardActionable(.null))
    }
}
