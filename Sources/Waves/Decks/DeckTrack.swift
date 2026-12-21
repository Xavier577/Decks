import AppKit
import Foundation
import ImageIO

struct DeckTrack: Equatable, Sendable {
  let title: String
  let artist: String
  let artworkURL: URL?

  static func parse(_ reply: String, player: DeckPlayer) -> DeckTrack? {
    let lines = reply.components(separatedBy: "\n")
    guard lines.count >= 2 else { return nil }
    var title = String(lines[1].prefix(256)).trimmingCharacters(in: .whitespacesAndNewlines)
    var artist = lines.count > 2 ? String(lines[2].prefix(256)).trimmingCharacters(in: .whitespacesAndNewlines) : ""
    var url: URL?
    switch player {
    case .chrome, .safari:
      guard let components = URLComponents(string: lines[0]),
        components.scheme == "https", components.host == "music.youtube.com",
        components.user == nil, components.password == nil, components.port == nil
      else { return nil }
      // YouTube Music changes the title while the user stays on a search,
      // playlist or home page. Only a watch URL identifies a specific video.
      if let suffix = [" | YouTube Music", " - YouTube Music", " – YouTube Music", " — YouTube Music"].first(where: { title.hasSuffix($0) }) {
        title.removeLast(suffix.count)
      }
      if components.path == "/watch" {
        guard let id = components.queryItems?.first(where: { $0.name == "v" })?.value,
          id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
        else { return nil }
        url = URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
      }
      let parts = title.components(separatedBy: " • ")
      if parts.count == 2 { title = parts[0]; artist = parts[1] }
      title = title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !["YouTube Music", "Home", "Search", "Library", "Explore"].contains(title) else { return nil }
    case .spotify:
      if lines[0].range(of: "^https://i\\.scdn\\.co/image/[a-fA-F0-9]{32,64}$", options: .regularExpression) != nil {
        url = URL(string: lines[0])
      }
    case .music: break
    }
    guard !title.isEmpty else { return nil }
    return DeckTrack(title: title, artist: artist, artworkURL: url)
  }
}

enum DeckPlayer: String, Sendable {
  case chrome = "com.google.Chrome"
  case safari = "com.apple.Safari"
  case spotify = "com.spotify.client"
  case music = "com.apple.Music"

  var isBrowser: Bool { self == .chrome || self == .safari }

  // Only fixed script literals and bundle IDs from this enum. No page
  // scripting, playback control, arbitrary tab URLs or titles as code.
  var script: String {
    let body: String
    switch self {
    case .chrome, .safari:
      body = """
        set decksResult to ""
        repeat with w in windows
          repeat with t in (every tab of w whose URL starts with "https://music.youtube.com/")
            try
              set decksAddress to URL of t as text
              if decksAddress starts with "https://music.youtube.com/" then
                if decksResult is not "" then return "multiple-tabs"
                set decksTitle to \(self == .chrome ? "title" : "name") of t as text
                if (URL of t as text) is decksAddress then set decksResult to decksAddress & linefeed & decksTitle
              end if
            on error number n
              if n is not -1728 and n is not -1700 then error number n
            end try
          end repeat
        end repeat
        if decksResult is "" then return "no-tab"
        return decksResult
        """
    case .spotify, .music:
      let art = self == .spotify ? "set decksCover to artwork url of decksTrackRef" : ""
      body = """
        try
          set decksTrackRef to current track
        on error number -1728
          return ""
        end try
        set decksCover to ""
        try
          \(art)
        end try
        return decksCover & linefeed & (name of decksTrackRef as text) & linefeed & (artist of decksTrackRef as text)
        """
    }
    return """
      if application id "\(rawValue)" is not running then return ""
      with timeout of 3 seconds
        tell application id "\(rawValue)"
          try
            \(body)
          on error number n
            return "decks-error:" & (n as text)
          end try
        end tell
      end timeout
      """
  }
}

private final class CoverPolicy: NSObject, URLSessionTaskDelegate {
  // An artwork host cannot redirect to another destination.
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

enum DeckLookupIssue: Error, Equatable {
  case permission, multipleTabs, noTab, temporary, disconnected, reload

  var message: String {
    switch self {
    case .permission: "Allow Decks in Privacy → Automation"
    case .multipleTabs: "Keep one YouTube Music tab open"
    case .noTab: "Open a YouTube Music tab"
    case .temporary: "Retrying track info…"
    case .disconnected: "Connect the browser extension"
    case .reload: "Reload YouTube Music"
    }
  }
}

enum DeckMetadata {
  static func interpret(_ output: String, player: DeckPlayer) throws -> DeckTrack? {
    switch output.trimmingCharacters(in: .whitespacesAndNewlines) {
    case "multiple-tabs": throw DeckLookupIssue.multipleTabs
    case "no-tab": throw DeckLookupIssue.noTab
    case "decks-error:-1743", "decks-error:-1744": throw DeckLookupIssue.permission
    case let error where error.hasPrefix("decks-error:"): throw DeckLookupIssue.temporary
    default: return DeckTrack.parse(output, player: player)
    }
  }

  static func read(_ player: DeckPlayer) async throws -> DeckTrack? {
    try interpret(await run(player.script), player: player)
  }

  static func run(_ script: String) async throws -> String {
    let output = try await Task.detached(priority: .utility) {
      let process = Process()
      let pipe = Pipe()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      process.arguments = ["-e", script]
      process.standardOutput = pipe
      process.standardError = FileHandle.nullDevice
      try process.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else { throw DeckError("Couldn’t reach the player.") }
      return String(decoding: data, as: UTF8.self)
    }.value
    try Task.checkCancellation()
    return output
  }

  private static func fetch(_ url: URL, limit: Int, types: Set<String>) async throws -> Data? {
    try Task.checkCancellation()
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 5
    config.httpShouldSetCookies = false
    config.urlCache = nil
    let session = URLSession(configuration: config, delegate: CoverPolicy(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(from: url)
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit,
      types.contains(response.mimeType ?? "")
    else { return nil }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { return nil }
      data.append(byte)
    }
    return data
  }

  static func matches(for track: DeckTrack) async throws -> [DeckAlbum] {
    guard let url = DeckAlbum.query(for: track) else { return [] }
    guard let data = try await fetch(url, limit: 512_000, types: ["application/json", "text/json"]) else {
      throw DeckLookupIssue.temporary
    }
    return try DeckAlbum.decode(data, for: track)
  }

  static func cover(_ url: URL) async throws -> Data? {
    guard let data = try await fetch(url, limit: 2_000_000, types: ["image/jpeg", "image/png", "image/webp"]),
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 192,
        ] as CFDictionary)
    else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }
}
// Search is an explicit opt-in. Only the normalized title is submitted.
// Never include the browser URL, search parameters, cookies or playback data.
struct DeckAlbum: Identifiable, Equatable, Sendable {
  let artist: String
  let album: String
  let cover: URL
  var id: URL { cover }

  static func query(for track: DeckTrack) -> URL? {
    guard !track.title.isEmpty, track.title.count <= 256 else { return nil }
    var url = URLComponents(string: "https://api.deezer.com/search")
    var characters = CharacterSet.alphanumerics
    characters.insert(charactersIn: "-._~")
    guard let term = track.title.addingPercentEncoding(withAllowedCharacters: characters) else { return nil }
    url?.percentEncodedQuery = "q=\(term)&limit=15"
    return url?.url
  }

  private struct Results: Decodable {
    struct Song: Decodable {
      struct Artist: Decodable { let name: String? }
      struct Album: Decodable { let title: String?; let cover_medium: String? }
      let title: String?
      let artist: Artist?
      let album: Album?
    }
    let data: [Song]
  }

  static func decode(_ data: Data, for track: DeckTrack) throws -> [DeckAlbum] {
    let songs = try JSONDecoder().decode(Results.self, from: data).data
    var seen = Set<String>()
    var covers = Set<URL>()
    func clean(_ value: String) -> String {
      value.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
    return songs.prefix(15).compactMap { song in
      guard let title = song.title, clean(title) == clean(track.title),
        let artist = song.artist?.name, !artist.isEmpty, track.artist.isEmpty || clean(track.artist) == clean(artist),
        let album = song.album?.title,
        let link = song.album?.cover_medium,
        link.range(of: #"^https://(?:cdn-images|e-cdns-images)\.dzcdn\.net/images/cover/[0-9a-fA-F]{32}/250x250-[0-9-]+\.jpg$"#, options: .regularExpression) != nil,
        let cover = URL(string: link), !covers.contains(cover), seen.insert(clean(artist) + "\n" + clean(album)).inserted
      else { return nil }
      covers.insert(cover)
      return DeckAlbum(artist: String(artist.prefix(128)), album: String(album.prefix(128)), cover: cover)
    }
  }
}
