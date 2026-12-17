#if os(macOS)
import AVFoundation
import Foundation
import Observation
@testable import NuMacShell
import Testing

@Suite("Playback registry")
@MainActor
struct PlaybackRegistryTests {
    @MainActor
    private final class Recording {
        var now = 0.0
        var played: [HapticTouch] = []
        var changes = 0
    }

    @Test func eachTokenCountsOnceAndEndsOnce() {
        let registry = PlaybackRegistry()
        #expect(!registry.isPlaying && registry.activeCount == 0)
        let first = registry.begin()
        let second = registry.begin()
        #expect(registry.isPlaying && registry.activeCount == 2)
        first.end()
        first.end()
        #expect(!first.isActive && second.isActive)
        #expect(registry.isPlaying && registry.activeCount == 1, "ending a token twice lets go only once")
        second.end()
        #expect(!registry.isPlaying && registry.activeCount == 0)
    }

    @Test func overlappingPlayersKeepItPlayingUntilTheLastStops() {
        let registry = PlaybackRegistry()
        let preview = registry.begin()
        let monitor = registry.begin()
        preview.end()
        #expect(registry.isPlaying, "the second player still plays")
        let nested = registry.begin()
        monitor.end()
        #expect(registry.isPlaying)
        nested.end()
        #expect(!registry.isPlaying)
    }

    @Test func aDroppedTokenEndsItself() {
        let registry = PlaybackRegistry()
        var tokens = [registry.begin(), registry.begin()]
        #expect(registry.activeCount == 2)
        tokens.removeLast()
        #expect(registry.activeCount == 1)
        tokens.removeAll()
        #expect(tokens.isEmpty && !registry.isPlaying)
    }

    @Test func tokensBeginAndEndOnAnyThread() async {
        let registry = PlaybackRegistry()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<64 {
                group.addTask {
                    let token = registry.begin()
                    try? await Task.sleep(for: .milliseconds(1))
                    token.end()
                }
            }
        }
        #expect(registry.activeCount == 0)
    }

    @Test func observersHearWhenPlaybackStartsAndStops() {
        let registry = PlaybackRegistry()
        let recording = Recording()
        func watch() {
            withObservationTracking { _ = registry.isPlaying } onChange: {
                MainActor.assumeIsolated { recording.changes += 1 }
            }
        }
        watch()
        let first = registry.begin()
        #expect(recording.changes == 1)
        watch()
        let second = registry.begin()
        first.end()
        #expect(recording.changes == 1, "a second player does not change whether anything plays")
        second.end()
        #expect(recording.changes == 2)
    }

    @Test func aFollowedPlayerHoldsOneTokenWhilePlaying() {
        let registry = PlaybackRegistry()
        var followers = [PlayerFollower(registry: registry)]
        followers[0].follow(isPlaying: true)
        followers[0].follow(isPlaying: true)
        #expect(registry.activeCount == 1)
        followers[0].follow(isPlaying: false)
        #expect(!registry.isPlaying)
        followers[0].follow(isPlaying: true)
        followers.removeAll()
        #expect(followers.isEmpty && !registry.isPlaying, "a player that goes away while playing lets go")
    }

    @Test func aTrackedPlayerThatHasNotStartedIsNotPlaying() {
        let registry = PlaybackRegistry()
        var players = [registry.tracked(AVPlayer())]
        #expect(players[0].timeControlStatus != .playing)
        #expect(!registry.isPlaying)
        players.removeAll()
        #expect(players.isEmpty && registry.activeCount == 0)
    }

    @Test func hapticsKeepTouchingWhileSomethingPlaysByDefault() {
        let registry = PlaybackRegistry()
        let recording = Recording()
        let player = HapticPlayer(minimumGap: 0.05, clock: { recording.now }, playback: registry) { recording.played.append($0) }
        #expect(!registry.quietWhilePlaying)
        let playing = registry.begin()
        let recorder = registry.begin()
        #expect(registry.isPlaying && !registry.keepsInterfaceQuiet)
        player.play([(0, .thud)])
        #expect(recording.played == [.thud], "playing or recording does not quiet the touch unless the person chose it")
        playing.end()
        recorder.end()
    }

    @Test func hapticsStayQuietWhileSomethingPlaysWhenChosen() {
        let registry = PlaybackRegistry()
        registry.quietWhilePlaying = true
        let recording = Recording()
        let player = HapticPlayer(minimumGap: 0.05, clock: { recording.now }, playback: registry) { recording.played.append($0) }
        #expect(!registry.keepsInterfaceQuiet, "nothing plays yet")
        let token = registry.begin()
        #expect(registry.keepsInterfaceQuiet)
        player.play([(0, .thud)])
        #expect(recording.played.isEmpty)
        token.end()
        recording.now = 0.01
        player.play([(0, .tick)])
        #expect(recording.played == [.tick], "a quiet touch does not count toward the gap")
    }

    @Test func theChoiceCanChangeWhilePlaying() {
        let registry = PlaybackRegistry()
        let recording = Recording()
        func watch() {
            withObservationTracking { _ = registry.keepsInterfaceQuiet } onChange: {
                MainActor.assumeIsolated { recording.changes += 1 }
            }
        }
        let token = registry.begin()
        watch()
        registry.quietWhilePlaying = true
        #expect(registry.keepsInterfaceQuiet && recording.changes == 1)
        watch()
        registry.quietWhilePlaying = true
        token.end()
        #expect(!registry.keepsInterfaceQuiet && recording.changes == 2, "setting the same value tells nobody")
        registry.quietWhilePlaying = false
    }

    @Test func withoutARegistryHapticsNeverStayQuiet() {
        let registry = PlaybackRegistry()
        registry.quietWhilePlaying = true
        let recording = Recording()
        let player = HapticPlayer(minimumGap: 0.05, clock: { recording.now }, playback: nil) { recording.played.append($0) }
        let token = registry.begin()
        player.play([(0, .notch)])
        token.end()
        #expect(recording.played == [.notch])
    }
}
#endif
