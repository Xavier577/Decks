import AppKit
import ApplicationServices

struct DeckQueueItem: Identifiable, Hashable, Sendable {
  enum Action: Hashable, Sendable {
    case spotify(DeckSpotifyQueue.PlayButton)
    case youtube(UUID)
  }

  let id: Int
  let title: String
  let artists: String
  let action: Action?
}

enum DeckSpotifyQueue {
  // Immutable remote handle. No coordinates, simulated keystrokes or menu actions.
  struct PlayButton: Hashable, @unchecked Sendable {
    fileprivate let element: AXUIElement
    fileprivate let label: String

    static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.label == rhs.label && CFEqual(lhs.element, rhs.element)
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(label)
      hasher.combine(CFHash(element))
    }
  }

  static func matchesPlayButton(_ label: String, song: String) -> Bool {
    !song.isEmpty && (label == "Play \(song)" || label.hasPrefix("Play \(song) by "))
  }

  static func play(_ item: DeckQueueItem, pid: pid_t, validate: @MainActor @Sendable () throws -> Void) async throws {
    guard case .spotify(let button) = item.action, (1...50).contains(item.id) else {
      throw DeckError("No Play button for this song. Refresh Spotify’s Queue.")
    }
    // Spotify can reorder or recycle a row while the popover is open.
    let latest = try read(pid: pid, limit: item.id)
    guard latest.last == item else {
      throw DeckError("Spotify’s queue changed. Reopen Up next and choose the song again.")
    }
    try await validate()
    try Task.checkCancellation()
    var title: CFTypeRef?
    guard AXUIElementCopyAttributeValue(button.element, kAXTitleAttribute as CFString, &title) == .success,
      title as? String == button.label,
      AXUIElementPerformAction(button.element, kAXPressAction as CFString) == .success
    else { throw DeckError("Spotify couldn’t play that song. Check its Queue and try again.") }
  }

  // English Spotify Desktop exposes separate accessibility tables for the
  // current item, manual queue and playlist. Preserve duplicates and order.
  static func upcoming(_ name: String) -> Bool {
    ["next up", "next in queue", "next in your queue", "up next", "next from"].contains(name.lowercased())
  }

  static func readAsync(pid: pid_t) async throws -> [DeckQueueItem] {
    try read(pid: pid)
  }

  static func read(pid: pid_t, limit: Int = 50) throws -> [DeckQueueItem] {
    guard AXIsProcessTrusted() else { throw DeckError("Allow Decks in Privacy & Security → Accessibility to read Spotify’s Queue.") }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.35)
    let deadline = ContinuousClock.now + .seconds(4)
    var budget = 3500

    func value(_ node: AXUIElement, _ key: String) -> AnyObject? {
      var result: CFTypeRef?
      guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
      return result
    }

    func children(_ node: AXUIElement) -> [AXUIElement] {
      value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    func title(_ node: AXUIElement) -> String {
      (value(node, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func role(_ node: AXUIElement) -> String {
      value(node, kAXRoleAttribute) as? String ?? ""
    }

    func check() throws {
      try Task.checkCancellation()
      budget -= 1
      if budget < 0 || ContinuousClock.now > deadline { throw DeckError("Spotify took too long. Bring its Queue into view and try again.") }
    }

    func panel(_ node: AXUIElement, depth: Int) throws -> AXUIElement? {
      try check()
      guard depth < 42 else { return nil }
      switch role(node) {
      case "AXGroup":
        let kind = value(node, kAXSubroleAttribute) as? String
        if kind == "AXTabPanel", title(node) == "Queue" { return node }
        if kind == "AXLandmarkMain" || kind == "AXLandmarkNavigation" { return nil }
      case "AXWindow", "AXScrollArea", "AXWebArea", "AXSplitGroup": break
      default: return nil
      }
      for child in children(node) {
        if let match = try panel(child, depth: depth + 1) { return match }
      }
      return nil
    }

    var playButton: PlayButton?
    func artists(_ node: AXUIElement, song: String, depth: Int) throws -> [String] {
      try check()
      switch role(node) {
      case "AXButton":
        let label = title(node)
        if matchesPlayButton(label, song: song), value(node, kAXEnabledAttribute) as? Bool == true {
          playButton = PlayButton(element: node, label: label)
        }
      case "AXLink":
        if let url = value(node, kAXURLAttribute) as? URL, url.path.hasPrefix("/artist/") {
          return [String(title(node).prefix(120))]
        }
      case "AXGroup", "AXRow", "AXCell":
        if depth < 6 { return try children(node).flatMap { try artists($0, song: song, depth: depth + 1) } }
      default: break
      }
      return []
    }

    let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    var queue: AXUIElement?
    for window in windows {
      if let found = try panel(window, depth: 0) { queue = found; break }
    }
    guard let queue else {
      throw DeckError("Open Spotify, click Queue beside the play bar and select Queue. Keep it open, then retry.")
    }
    var items: [DeckQueueItem] = []
    var foundTable = false
    for table in children(queue) where role(table) == "AXTable" && upcoming(title(table)) {
      foundTable = true
      guard let rows = value(table, kAXRowsAttribute) as? [AXUIElement] else { throw DeckError("Couldn’t read Spotify’s queue. Retry in a moment.") }
      for row in rows.prefix(50 - items.count) {
        try check()
        let name = title(row)
        guard !name.isEmpty else { continue }
        playButton = nil
        let credits = try artists(row, song: name, depth: 0).joined(separator: ", ")
        items.append(
          DeckQueueItem(
            id: items.count + 1, title: String(name.prefix(200)), artists: credits,
            action: playButton.map(DeckQueueItem.Action.spotify)))
        if items.count == limit { return items }
      }
    }
    guard foundTable else { throw DeckError("No upcoming tracks found in Spotify’s Queue.") }
    return items
  }
}
