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
    var artist = lines.count > 2 ? String(lines[2].prefix(256)) : ""
    var url: URL?
    switch player {
    case .chrome, .safari:
      guard let components = URLComponents(string: lines[0]),
        components.scheme == "https", components.host == "music.youtube.com",
        components.path == "/watch",
        let id = components.queryItems?.first(where: { $0.name == "v" })?.value,
        id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
      else { return nil }
      for suffix in [" - YouTube Music", " – YouTube Music"] where title.hasSuffix(suffix) {
        title.removeLast(suffix.count)
      }
      let parts = title.components(separatedBy: " • ")
      if parts.count == 2 { title = parts[0]; artist = parts[1] }
      guard title != "YouTube Music" else { return nil }
      url = URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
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

  // Only fixed script literals and bundle IDs from this enum. No page
  // scripting, playback control, arbitrary tab URLs or titles as code.
  var script: String {
    let body: String
    switch self {
    case .chrome, .safari:
      body = """
        set matchesFound to {}
        repeat with w in windows
          set hits to (every tab of w whose URL starts with "https://music.youtube.com/watch?")
          repeat with t in hits
            set end of matchesFound to (URL of t as text) & linefeed & (\(self == .chrome ? "title" : "name") of t as text)
          end repeat
        end repeat
        if (count of matchesFound) is 1 then return item 1 of matchesFound
        return ""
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
          \(body)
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

enum DeckMetadata {
  static func read(_ player: DeckPlayer) async throws -> DeckTrack? {
    let script = player.script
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
      guard process.terminationStatus == 0 else { throw DeckError("Player metadata unavailable") }
      return String(decoding: data, as: UTF8.self)
    }.value
    return DeckTrack.parse(output, player: player)
  }

  static func cover(_ url: URL) async throws -> Data? {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 5
    config.httpShouldSetCookies = false
    config.urlCache = nil
    let session = URLSession(configuration: config, delegate: CoverPolicy(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(from: url)
    let limit = 2_000_000
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit,
      response.mimeType == "image/jpeg" || response.mimeType == "image/png"
    else { return nil }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { return nil }
      data.append(byte)
    }
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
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
