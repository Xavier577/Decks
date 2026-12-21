import AppKit
import ApplicationServices

struct DeckQueueItem: Identifiable, Equatable, Sendable {
  let id: Int
  let title: String
  let artists: String
}

enum DeckSpotifyQueue {
  // English Spotify Desktop exposes separate accessibility tables for the
  // current item, manual queue and playlist. Preserve duplicates and order.
  static func upcoming(_ name: String) -> Bool {
    ["next up", "next in queue", "next in your queue", "up next", "next from"].contains(name.lowercased())
  }

  static func readAsync(pid: pid_t) async throws -> [DeckQueueItem] {
    try read(pid: pid)
  }

  static func read(pid: pid_t) throws -> [DeckQueueItem] {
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

    func artists(_ node: AXUIElement, depth: Int) throws -> [String] {
      try check()
      switch role(node) {
      case "AXLink":
        if let url = value(node, kAXURLAttribute) as? URL, url.path.hasPrefix("/artist/") {
          return [String(title(node).prefix(120))]
        }
      case "AXGroup", "AXRow", "AXCell":
        if depth < 6 { return try children(node).flatMap { try artists($0, depth: depth + 1) } }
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
        let credits = try artists(row, depth: 0).joined(separator: ", ")
        items.append(DeckQueueItem(id: items.count + 1, title: String(name.prefix(200)), artists: credits))
      }
    }
    guard foundTable else { throw DeckError("No upcoming tracks found in Spotify’s Queue.") }
    return items
  }
}
