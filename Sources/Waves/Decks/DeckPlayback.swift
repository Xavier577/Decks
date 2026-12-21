import AppKit
import Foundation

enum DeckCommand: Equatable, Sendable {
  case previous, toggle, next
  case open(DeckLink)
  case browsePage
  case playQueued(DeckQueueItem)
  case position, seek(DeckPosition.Seek)

  // Scripts contain only fixed selectors and instructions. Never pass a
  // playlist label, URL from a page, or free-form input to osascript.
  var javascript: String? {
    let selector: String
    switch self {
    case .position: return DeckPosition.youtube(nil)
    case .seek(let seek): return DeckPosition.youtube(seek)
    case .previous: selector = ".previous-button"
    case .toggle: selector = "#play-pause-button"
    case .next: selector = ".next-button"
    case .open, .playQueued: return nil
    case .browsePage:
      return """
        (() => {
          if (location.origin !== 'https://music.youtube.com') return 'no-tab';
          const rows = [], seen = new Set();
          for (const a of document.querySelectorAll('a[href]')) {
            if (a.origin !== location.origin || !['/playlist','/watch'].includes(a.pathname)) continue;
            const name = Array.from((a.innerText || '').trim()).slice(0,160).join('');
            if (!name || a.href.length > 2048 || seen.has(a.href)) continue;
            rows.push([name,a.href]);
            seen.add(a.href);
            if (rows.length === 250) break;
          }
          return JSON.stringify(rows);
        })()
        """
    }
    return """
      (() => {
        if (location.origin !== 'https://music.youtube.com') return 'no-tab';
        const button = document.querySelector('ytmusic-player-bar \(selector)');
        if (!button || button.disabled || button.getAttribute('aria-disabled') === 'true') return 'unavailable';
        button.click();
        return 'ok';
      })()
      """
  }

  func script(for player: DeckPlayer) throws -> String {
    guard let service = DeckService(player) else { throw DeckError("Unsupported player.") }
    let body: String
    if case .open(let link) = self, link.service != service {
      throw DeckError("This link belongs to a different player.")
    }
    if player == .spotify {
      let instruction: String
      switch self {
      case .position: instruction = DeckPosition.spotify(nil)
      case .seek(let seek): instruction = DeckPosition.spotify(seek)
      case .previous: instruction = "previous track"
      case .toggle: instruction = "playpause"
      case .next: instruction = "next track"
      case .open(let link) where link.kind == .track: instruction = "play track \"\(link.id)\""
      default: throw DeckError("Open the playlist in Spotify.")
      }
      body = self == .position ? instruction : instruction + "\nreturn \"ok\""
    } else {
      let action: String
      if case .open(let link) = self {
        action = "set URL of decksTab to \"\(link.id)\"\nreturn \"ok\""
      } else if let javascript {
        let code = javascript.replacingOccurrences(of: "\n", with: " ")
        action =
          player == .chrome
          ? "return execute decksTab javascript \"\(code)\""
          : "return do JavaScript \"\(code)\" in decksTab"
      } else {
        throw DeckError("Unknown command.")
      }
      body = """
        set decksTab to missing value
        repeat with w in windows
          repeat with t in (every tab of w whose URL starts with "https://music.youtube.com/")
            if decksTab is not missing value then return "multiple-tabs"
            set decksTab to contents of t
          end repeat
        end repeat
        if decksTab is missing value then return "no-tab"
        if (URL of decksTab as text) does not start with "https://music.youtube.com/" then return "no-tab"
        \(action)
        """
    }
    return """
      if application id "\(player.rawValue)" is not running then return "closed"
      with timeout of 3 seconds
        tell application id "\(player.rawValue)"
          try
            \(body)
          on error number n
            return "decks-error:" & (n as text)
          end try
        end tell
      end timeout
      """
  }

  private func checked(_ output: String) throws -> String {
    let reply = output.trimmingCharacters(in: .whitespacesAndNewlines)
    switch reply {
    case "multiple-tabs": throw DeckError(DeckLookupIssue.multipleTabs.message + " in this browser.")
    case "no-tab": throw DeckError(DeckLookupIssue.noTab.message + " in this browser.")
    case "decks-error:-1743", "decks-error:-1744": throw DeckError(DeckLookupIssue.permission.message + ".")
    case "decks-error:8", "decks-error:12":
      throw DeckError("Open Extensions beside Track info and connect the recommended YouTube Music extension. Alternatively, enable Allow JavaScript from Apple Events in your browser.", offersBrowserSetup: true)
    case "reload": throw DeckError("Reload YouTube Music after enabling the extension.")
    case "expired": throw DeckError("Command expired. Try again.")
    case "queue-changed", "no-queue": throw DeckError("YouTube Music’s queue changed. Reopen Up next and choose the song again.")
    case "queue-unavailable": throw DeckError("Open Up next in YouTube Music and check that this song can play.")
    case "unavailable": throw DeckError("This control isn’t available. Start a song in YouTube Music first.")
    case "unseekable": throw DeckError("No seekable song. Check for a live stream or ad.")
    case "changed": throw DeckError("The song changed. Try seeking again.")
    default: return reply
    }
  }

  static func readPosition(_ output: String, player: DeckPlayer) throws -> DeckPosition {
    let reply = try DeckCommand.position.checked(output)
    guard let time = DeckPosition(reply, player: player) else { throw DeckError("No song timing available.") }
    return time
  }

  func interpret(_ output: String, player: DeckPlayer) throws -> [DeckBookmark] {
    let reply = try checked(output)
    if reply == "ok", self != .browsePage { return [] }
    guard self == .browsePage, player.isBrowser else {
      throw DeckError("The player didn’t complete the request. Check the selected player and try again.")
    }
    guard reply.utf8.count <= 1_000_000,
      let rows = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [Any]
    else { throw DeckError("Can’t read playlist links. Refresh YouTube Music and choose Read tab again.") }
    var seen = Set<String>()
    return rows.prefix(250).compactMap { row in
      guard let row = row as? [String], row.count == 2, let item = DeckBookmark(row[0], row[1], for: .youtube), seen.insert(item.id).inserted else { return nil }
      return item
    }
  }
}

struct DeckTarget: Equatable {
  let player: DeckPlayer
  let service: DeckService
  let source: DeckSource
  let sessionID: UUID

  @MainActor
  init?(_ session: DeckSession, _ side: DeckSide) {
    guard session.isLive(side), let mix = session.mix, let source = mix.source(side),
      let app = session.selection(side), DeckSource(app) == source, let id = app.bundleID,
      let player = DeckPlayer(rawValue: id), let service = DeckService(player)
    else { return nil }
    self.player = player
    self.service = service
    self.source = source
    sessionID = mix.sessionID
  }

  @MainActor
  func perform(_ command: DeckCommand, session: DeckSession, side: DeckSide) async throws -> [DeckBookmark] {
    let result = try await run(command, session: session, side: side)
    return try command.interpret(result, player: player)
  }

  @MainActor
  func position(session: DeckSession, side: DeckSide) async throws -> DeckPosition {
    let result = try await run(.position, session: session, side: side)
    return try DeckCommand.readPosition(result, player: player)
  }

  @MainActor
  func queue(session: DeckSession, side: DeckSide) async throws -> [DeckQueueItem] {
    if player.isBrowser, session.browsers.enabled(player) {
      _ = try application(session: session, side: side)
      let result = try await session.browsers.request(player) { DeckBrowserRequest("queue", id: $0) }
      guard DeckTarget(session, side) == self else { throw CancellationError() }
      return try DeckBrowserData.queue(result)
    }
    guard player == .spotify else { throw DeckError("Pair the YouTube Music extension to view its queue.") }
    let pid = try application(session: session, side: side).processIdentifier
    let items = try await DeckSpotifyQueue.readAsync(pid: pid)
    _ = try application(session: session, side: side)
    return items
  }

  @MainActor
  private func application(session: DeckSession, side: DeckSide) throws -> NSRunningApplication {
    try Task.checkCancellation()
    guard DeckTarget(session, side) == self,
      RuntimeProcessIdentity.processLifetime(pid: source.lifetime.pid) == source.lifetime,
      let app = NSRunningApplication(processIdentifier: source.lifetime.pid), app.bundleIdentifier == player.rawValue,
      NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).count == 1
    else { throw DeckError("The selected player changed. Check the deck before trying again.") }
    return app
  }

  @MainActor
  private func run(_ command: DeckCommand, session: DeckSession, side: DeckSide) async throws -> String {
    let app = try application(session: session, side: side)
    if case .playQueued(let item) = command {
      if player == .spotify {
        try await DeckSpotifyQueue.play(item, pid: app.processIdentifier) {
          _ = try application(session: session, side: side)
        }
        return "ok"
      }
      guard player.isBrowser, session.browsers.enabled(player) else {
        throw DeckError("Pair the YouTube Music extension to play queued songs.")
      }
    }
    if case .open(let link) = command, link.service == .spotify, service == .spotify, link.kind == .playlist,
      let destination = URL(string: link.id), let bundle = app.bundleURL
    {
      _ = try await NSWorkspace.shared.open([destination], withApplicationAt: bundle, configuration: .init())
      return "ok"
    }
    let result: String
    if session.browsers.enabled(player) {
      result = try await session.browsers.request(player) { try DeckBrowserRequest(command, id: $0) }
    } else {
      result = try await DeckMetadata.run(command.script(for: player))
    }
    guard DeckTarget(session, side) == self else { throw CancellationError() }
    return result
  }
}
