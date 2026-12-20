import Foundation
import Observation

enum DeckService: String, Sendable {
  case spotify = "Spotify"
  case youtube = "YouTube Music"

  init?(_ player: DeckPlayer) {
    switch player {
    case .spotify: self = .spotify
    case .chrome, .safari: self = .youtube
    case .music: return nil
    }
  }
}

// Rebuild every destination from a validated ID. Never retain sharing tokens,
// search terms, redirect URLs or arbitrary script supplied by a page.
struct DeckLink: Identifiable, Equatable, Sendable {
  enum Kind: String { case track, playlist }
  let service: DeckService
  let kind: Kind
  let key: String

  var id: String {
    switch service {
    case .spotify: "spotify:\(kind.rawValue):\(key)"
    case .youtube: "https://music.youtube.com/" + (kind == .playlist ? "playlist?list=" : "watch?v=") + key
    }
  }

  init?(_ input: String) {
    guard input.utf8.count <= 2048 else { return nil }
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let fields: [String]
    if text.hasPrefix("spotify:") {
      fields = text.components(separatedBy: ":")
    } else {
      guard let parts = URLComponents(string: text), parts.scheme == "https",
        parts.port == nil, parts.user == nil, parts.password == nil
      else { return nil }
      switch parts.host {
      case "music.youtube.com", "www.youtube.com", "youtube.com":
        guard parts.path == "/playlist" || parts.path == "/watch" else { return nil }
        service = .youtube
        kind = parts.path == "/playlist" ? .playlist : .track
        let param = kind == .playlist ? "list" : "v"
        let items = parts.queryItems?.filter { $0.name == param }
        guard items?.count == 1, let value = items?.first?.value,
          Self.valid(value, length: kind == .playlist ? 2...128 : 11...11, punctuation: true)
        else { return nil }
        key = value
        return
      case "open.spotify.com":
        fields = parts.percentEncodedPath.components(separatedBy: "/")
      default: return nil
      }
    }
    guard fields.count == 3, let type = Kind(rawValue: fields[1]),
      Self.valid(fields[2], length: 22...22, punctuation: false)
    else { return nil }
    service = .spotify
    kind = type
    key = fields[2]
  }

  private static func valid(_ id: String, length: ClosedRange<Int>, punctuation: Bool) -> Bool {
    length.contains(id.utf8.count)
      && id.allSatisfy {
        $0.isASCII && ($0.isLetter || $0.isNumber || (punctuation && ($0 == "-" || $0 == "_")))
      }
  }
}

struct DeckBookmark: Identifiable, Equatable, Sendable {
  let name: String
  let link: DeckLink
  var id: String { link.id }

  init?(_ name: String, _ address: String, for service: DeckService) {
    let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !label.isEmpty, label.count <= 160, label.utf8.count <= 640,
      let link = DeckLink(address), link.service == service
    else { return nil }
    self.name = label
    self.link = link
  }
}

@MainActor @Observable
final class DeckLibrary {
  private let defaults: UserDefaults?
  private static let key = "decks.bookmarks.v1"
  private(set) var items: [DeckBookmark] = []

  init(defaults: UserDefaults? = nil) {
    self.defaults = defaults
    guard let rows = defaults?.array(forKey: Self.key) as? [[String]] else { return }
    var seen = Set<String>()
    for row in rows.prefix(500) where row.count == 2 {
      if let link = DeckLink(row[1]), let item = DeckBookmark(row[0], row[1], for: link.service),
        seen.insert(item.id).inserted
      {
        items.append(item)
      }
    }
  }

  func save(_ item: DeckBookmark) throws {
    if let i = items.firstIndex(where: { $0.id == item.id }) {
      items[i] = item
    } else {
      guard items.count < 500 else { throw DeckError("Remove a saved link to make room.") }
      items.insert(item, at: 0)
    }
    persist()
  }

  func remove(_ item: DeckBookmark) {
    items.removeAll { $0.id == item.id }
    persist()
  }

  private func persist() {
    defaults?.set(items.map { [$0.name, $0.id] }, forKey: Self.key)
  }
}
