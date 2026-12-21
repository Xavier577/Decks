import Foundation

// Both adapters use whole milliseconds at the process boundary. A seek
// always carries the identity sampled at the start of the gesture.
struct DeckPosition: Equatable, Sendable {
  let token: String
  let position: Int
  let duration: Int
  let playing: Bool

  init?(_ reply: String, player: DeckPlayer) {
    let parts = reply.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|")
    guard parts.count == 4, let elapsed = Int(parts[1]), let length = Int(parts[2]),
      (1...Int(Int32.max)).contains(length), (0...length + 1000).contains(elapsed),
      ["0", "1"].contains(parts[3])
    else { return nil }
    let id = parts[0]
    if player == .spotify {
      guard id.range(of: #"\Aspotify:(track|episode):[a-zA-Z0-9]{22}\z"#, options: .regularExpression) != nil else { return nil }
    } else {
      guard player.isBrowser, let key = UInt32(id), String(key) == id else { return nil }
    }
    token = id
    position = min(elapsed, length)
    duration = length
    playing = parts[3] == "1"
  }

  static func clock(_ milliseconds: Int) -> String {
    let seconds = max(0, milliseconds) / 1000
    if seconds >= 3600 {
      return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
  }

  func elapsed(after seconds: Double) -> Int {
    guard playing, seconds.isFinite else { return position }
    return min(duration, position + Int(min(2, max(0, seconds)) * 1000))
  }

  func seek(fraction: Double) -> Seek {
    let bounded = min(1, max(0, fraction))
    return Seek(self, to: Int((bounded * Double(duration)).rounded()))
  }

  struct Seek: Equatable, Sendable {
    let track: DeckPosition
    let milliseconds: Int
    init(_ track: DeckPosition, to milliseconds: Int) {
      self.track = track
      self.milliseconds = min(track.duration - 1, max(0, milliseconds))
    }
  }

  static func spotify(_ seek: Seek?) -> String {
    let action: String
    if let seek {
      guard seek.track.token.hasPrefix("spotify:") else { return "return \"changed\"" }
      action = """
        considering case
          if decksID is not "\(seek.track.token)" then return "changed"
        end considering
        if decksLength is not \(seek.track.duration) then return "changed"
        set player position to (\(seek.milliseconds) / 1000)
        return "ok"
        """
    } else {
      action = """
        set decksElapsed to round (player position * 1000)
        set decksRunning to "0"
        if player state is playing then set decksRunning to "1"
        return decksID & "|" & (decksElapsed as text) & "|" & (decksLength as text) & "|" & decksRunning
        """
    }
    return """
      set decksTrack to current track
      set decksID to id of decksTrack as text
      set decksLength to duration of decksTrack
      \(action)
      """
  }

  static func youtube(_ seek: Seek?) -> String {
    let action: String
    if let seek {
      guard let key = UInt32(seek.track.token) else { return "('changed')" }
      action = """
        if (key !== \(key) || length !== \(seek.track.duration)) return 'changed';
        if (m.currentTime + 1 < elapsed) return 'unseekable';
        const time = offset + \(seek.milliseconds) / 1000;
        if (time >= m.duration) return 'unseekable';
        for (let i = 0; i < m.seekable.length; i++) {
          if (time >= m.seekable.start(i) && time <= m.seekable.end(i)) {
            m.currentTime = time;
            return 'ok';
          }
        }
        return 'unseekable';
        """
    } else {
      action = """
        const running = !m.paused && !m.ended && m.readyState >= 3;
        return [key, Math.round(elapsed * 1000), length, running ? 1 : 0].join('|');
        """
    }
    // The page returns an opaque number, never the media URL or title.
    return """
      (() => {
        if (location.origin !== 'https://music.youtube.com') return 'no-tab';
        const m = document.querySelector('video.html5-main-video') || document.querySelector('video, audio');
        if (!m || !m.currentSrc || !Number.isFinite(m.duration) || m.duration <= 0 ||
            !m.seekable.length || document.querySelector('.ad-showing')) return 'unseekable';
        /* A gapless media element can span several songs. Use the track clock. */
        const bar = document.querySelector('ytmusic-player-bar');
        const label = bar?.querySelector('.time-info')?.textContent || '';
        const stamps = label.match(/[0-9]+(?::[0-5][0-9]){1,2}/g);
        const slider = bar?.querySelector('#progress-bar');
        const seconds = stamp => stamp.split(':').reduce((s, n) => s * 60 + Number(n), 0);
        const now = Number(slider?.getAttribute('aria-valuenow') ?? NaN);
        const max = Number(slider?.getAttribute('aria-valuemax') ?? NaN);
        let elapsed = m.currentTime, total = m.duration, offset = 0;
        if (stamps?.length === 2) {
          elapsed = seconds(stamps[0]);
          total = seconds(stamps[1]);
          if (Math.abs(now - elapsed) < 1 && Math.abs(max - total) < 1) elapsed = now;
        } else if (max > 0 && now >= 0 && now <= max) {
          elapsed = now;
          total = max;
        }
        if (!(total > 0 && elapsed >= 0 && elapsed <= total)) return 'unseekable';
        if (Math.abs(m.duration - total) < 1 && Math.abs(m.currentTime - elapsed) < 1) {
          elapsed = m.currentTime;
        } else {
          offset = Math.max(0, m.currentTime - elapsed);
        }
        const length = Math.round(total * 1000);
        const field = name => bar?.querySelector(name)?.textContent?.trim() || '';
        const identity = m.currentSrc + '|' + field('.title') + '|' + field('.byline');
        let key = 0;
        for (let i = 0; i < identity.length; i++) key = (31 * key + identity.charCodeAt(i)) >>> 0;
        \(action)
      })()
      """
  }
}
