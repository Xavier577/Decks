import Foundation
import JavaScriptCore
import Testing
@testable import Waves

@Suite struct DeckPlaybackTests {
  private let spotify = "https://open.spotify.com/playlist/0123456789abcdefghijAB?si=secret"
  private let youtube = "https://music.youtube.com/playlist?list=PL_123-xyz&si=secret"

  @Test func canonicalLinks() throws {
    let a = try #require(DeckLink(spotify))
    let b = try #require(DeckLink(youtube))
    #expect(a.id == "spotify:playlist:0123456789abcdefghijAB")
    #expect(b.id == "https://music.youtube.com/playlist?list=PL_123-xyz")
    #expect(DeckLink(a.id) == a)
    #expect(DeckLink(b.id) == b)
    #expect(DeckLink("https://www.youtube.com/watch?v=12345_-8901&list=PL34")?.kind == .track)
    #expect(DeckLink("spotify:track:0123456789abcdefghijAB")?.kind == .track)
    #expect(DeckBookmark("Other player", spotify, for: .youtube) == nil)
    #expect(DeckBookmark("   ", spotify, for: .spotify) == nil)
  }

  @Test func rejectsUnsafeDestinations() {
    for value in [
      "spotify:playlist:123", "spotify:artist:0123456789abcdefghijAB",
      "http://music.youtube.com/playlist?list=PL123",
      "https://music.youtube.com.invalid/playlist?list=PL123",
      "https://a@music.youtube.com/playlist?list=PL123",
      "https://music.youtube.com:443/playlist?list=PL123",
      "https://music.youtube.com/playlist?list=PL123&list=PL456",
      "https://music.youtube.com/playlist?list=PL%0Aend%20tell",
      "https://music.youtube.com/playlist?list=PL%22",
      "https://music.youtube.com/watch?v=123",
      "https://open.spotify.com/playlist/0123456789abcdefghijAB/extra",
    ] { #expect(DeckLink(value) == nil) }
  }

  @Test @MainActor func savedLibraryRoundTrip() throws {
    let suite = "decks.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let library = DeckLibrary(defaults: defaults)
    let a = try #require(DeckBookmark("One", spotify, for: .spotify))
    let b = try #require(DeckBookmark("Two", youtube, for: .youtube))
    let renamed = try #require(DeckBookmark("New", a.id, for: .spotify))
    try library.save(a)
    try library.save(b)
    try library.save(renamed)
    #expect(DeckLibrary(defaults: defaults).items == [b, renamed])
    library.remove(a)
    #expect(DeckLibrary(defaults: defaults).items == [b])
  }

  @Test func scriptsArePlayerSpecific() throws {
    let a = try #require(DeckLink(spotify))
    let b = try #require(DeckLink(youtube))
    #expect(throws: DeckError.self) { try DeckCommand.open(a).script(for: .chrome) }
    #expect(throws: DeckError.self) { try DeckCommand.open(b).script(for: .spotify) }
    #expect(throws: DeckError.self) { try DeckCommand.browsePage.script(for: .spotify) }
    #expect(throws: DeckError.self) { try DeckCommand.next.script(for: .music) }
    #expect(try DeckCommand.toggle.script(for: .spotify).contains("playpause"))
    for player in [DeckPlayer.chrome, .safari] {
      let script = try DeckCommand.open(b).script(for: player)
      #expect(script.contains("multiple-tabs"))
      #expect(script.contains(b.id))
      #expect(!script.contains("secret"))
      #expect(!script.contains("JavaScript"))
      for reply in ["multiple-tabs", "no-tab", "decks-error:-1743", "decks-error:8", "decks-error:12", "closed", "unavailable", ""] {
        #expect(throws: DeckError.self) { try DeckCommand.toggle.interpret(reply, player: player) }
      }
    }
  }

  @Test func browserCommandsOnlyClickTheRequestedPlayerButton() throws {
    for (command, selector) in [(DeckCommand.toggle, "#play-pause-button"), (.previous, ".previous-button"), (.next, ".next-button")] {
      let context = try #require(JSContext())
      context.evaluateScript(
        """
        var location = { origin: 'https://music.youtube.com' }, clicks = 0;
        var button = { click: () => clicks++, getAttribute: () => null };
        var document = { querySelector: s => s === 'ytmusic-player-bar \(selector)' ? button : null };
        """)
      let code = try #require(command.javascript)
      #expect(context.evaluateScript(code)?.toString() == "ok")
      context.evaluateScript("button.disabled = true")
      #expect(context.evaluateScript(code)?.toString() == "unavailable")
      context.evaluateScript("location.origin = 'https://example.org'")
      #expect(context.evaluateScript(code)?.toString() == "no-tab")
      #expect(context.evaluateScript("clicks")?.toInt32() == 1)
    }
  }

  @Test func pageReadsAreBoundedAndRevalidated() throws {
    let context = try #require(JSContext())
    context.evaluateScript(
      """
      var location = {origin:'https://music.youtube.com'};
      var link = {origin:location.origin, pathname:'/playlist', innerText:'Mix', href:'\(youtube)'};
      var document = {querySelectorAll:() => [
        link, {...link, href:link.href + '&foo=1'}, {...link, href:'https://example.org/'},
        {...link, innerText:'Song', pathname:'/watch', href:location.origin+'/watch?v=12345678901'}
      ]};
      """)
    let code = try #require(DeckCommand.browsePage.javascript)
    let result = try #require(context.evaluateScript(code)?.toString())
    let rows = try DeckCommand.browsePage.interpret(result, player: .safari)
    #expect(rows.map(\.name) == ["Mix", "Song"])
    #expect(throws: DeckError.self) { try DeckCommand.browsePage.interpret(result, player: .spotify) }
  }
}
