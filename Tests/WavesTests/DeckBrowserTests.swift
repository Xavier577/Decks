import CryptoKit
import Foundation
import Testing
@testable import Waves

@Suite struct DeckBrowserTests {
  @Test func blockedBrowserCommandsOfferBothSetupOptions() {
    for (player, reply) in [(DeckPlayer.chrome, "decks-error:12"), (.safari, "decks-error:8")] {
      do {
        _ = try DeckCommand.readPosition(reply, player: player)
        Issue.record("Expected a setup message")
      } catch let issue as DeckError {
        #expect(issue.offersBrowserSetup)
        #expect(issue.message.contains("recommended"))
        #expect(issue.message.contains("JavaScript from Apple Events"))
        #expect(!issue.message.contains("puzzle"))
      } catch { Issue.record(error) }
    }
  }

  @Test func differentKeysAndSessionsStayIndependent() {
    let key = SymmetricKey(size: .bits256)
    let a = DeckBrowserAuth(key: key, session: "chrome|one|two")
    let proof = a.tag("client|" + a.session)
    #expect(a.verified(proof, "client|" + a.session))
    #expect(!a.verified(proof, "server|" + a.session))
    #expect(!a.verified(proof, "client|safari|one|two"))
    #expect(!a.verified(proof, "client|chrome|three|four"))
    let b = DeckBrowserAuth(key: SymmetricKey(size: .bits256), session: a.session)
    #expect(!b.verified(proof, "client|" + b.session))
  }

  @Test func structuredRequestsOnlyTargetYouTubeMusic() throws {
    let song = try #require(DeckPosition("33|23000|120000|0", player: .safari))
    let request = try DeckBrowserRequest(.seek(song.seek(fraction: 0.3)), id: 27)
    #expect(request.action == "seek")
    #expect(request.token == "33")
    #expect(request.id == 27)
    #expect(request.milliseconds == 36000)
    #expect(request.duration == 120000)
    let spotify = try #require(DeckLink("spotify:track:0123456789abcdefghijAB"))
    #expect(throws: DeckError.self) { try DeckBrowserRequest(.open(spotify), id: 1) }
    let link = try #require(DeckLink("https://music.youtube.com/watch?v=abcdefghijk&si=sensitive"))
    #expect(try DeckBrowserRequest(.open(link), id: 3).url == "https://music.youtube.com/watch?v=abcdefghijk")
    #expect(DeckPlayer.spotify.extensionName == nil)
  }

  @Test func onlyAcceptsExpectedCoverHosts() throws {
    let data = #"{"title":"Song","artist":"Artist","artwork":"https://lh3.googleusercontent.com/cover"}"#
    let song = try #require(try DeckBrowserData.track(data))
    #expect(song.artist == "Artist")
    #expect(song.artworkURL?.host == "lh3.googleusercontent.com")
    for invalid in ["localhost", "lh3.googleusercontent.com.example.com", "user@i.ytimg.com", "i.ytimg.com:8888"] {
      let value = data.replacingOccurrences(of: "lh3.googleusercontent.com", with: invalid)
      #expect(try DeckBrowserData.track(value)?.artworkURL == nil)
    }
    #expect(throws: DeckLookupIssue.multipleTabs) { try DeckBrowserData.track("multiple-tabs") }
    #expect(throws: DeckLookupIssue.noTab) { try DeckBrowserData.track("no-tab") }
  }

  @Test func queuePlaybackUsesOnlyAnOpaqueHandleAndOriginalSlot() throws {
    let key = UUID().uuidString.lowercased()
    let result = try DeckBrowserData.queue(#"[["Repeat","A"],["Repeat","A","\#(key)"],["Bad","B","invalid"]]"#)
    #expect(result.count == 3)
    #expect(DeckBrowserRequest("queue", id: 1).playable == true)
    #expect(result[0].action == nil)
    #expect(result[2].action == nil)
    #expect(throws: DeckError.self) { try DeckBrowserRequest(.playQueued(result[0]), id: 2) }
    let command = DeckCommand.playQueued(result[1])
    let request = try DeckBrowserRequest(command, id: 3)
    #expect(request.action == "playQueue")
    #expect(request.token == key)
    #expect(request.queueIndex == 1)
    #expect(request.url == nil)
    #expect(command.javascript == nil)
    #expect(throws: DeckError.self) { try command.script(for: .spotify) }
    #expect(throws: DeckError.self) { try command.script(for: .chrome) }
    #expect(throws: DeckError.self) { try command.interpret("queue-changed", player: .chrome) }
    #expect(try command.interpret("ok", player: .safari).isEmpty)
  }

  @Test func spotifyMatchesOnlyTheNamedPlayControl() {
    #expect(DeckSpotifyQueue.matchesPlayButton("Play Song by Artist", song: "Song"))
    #expect(DeckSpotifyQueue.matchesPlayButton("Play Song", song: "Song"))
    for label in ["Play Song 2 by Artist", "More options for Song", "Pause Song", "Play", "Song"] {
      #expect(!DeckSpotifyQueue.matchesPlayButton(label, song: "Song"))
    }
  }

  @Test func preservesQueueOrderAndBoundsRows() throws {
    let pairs = Array(repeating: ["Song", "Artist"], count: 55)
    let rows = try DeckBrowserData.queue(String(decoding: JSONEncoder().encode(pairs), as: UTF8.self))
    #expect(rows.count == 50)
    #expect(rows.map(\.id) == Array(1...50))
    #expect(throws: DeckError.self) { try DeckBrowserData.queue("no-queue") }
  }

  @Test @MainActor func disconnectedExtensionDoesNotIssueAnAppleEvent() async throws {
    let bridge = DeckBrowserBridge()
    #expect(bridge.code(.music) == nil)
    #expect(!bridge.enabled(.chrome))
    await #expect(throws: DeckError.self) {
      try await bridge.request(.safari) { DeckBrowserRequest("position", id: $0) }
    }
  }
}
