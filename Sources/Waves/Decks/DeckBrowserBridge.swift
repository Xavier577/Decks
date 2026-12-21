import CryptoKit
import Foundation
import Network
import Observation

extension DeckPlayer {
  var extensionName: String? {
    switch self {
    case .chrome: "chrome"
    case .safari: "safari"
    default: nil
    }
  }
}

// Each browser has an independent random key. The extension and the mixer
// prove possession before exchanging commands. Never send the key over WS.
struct DeckBrowserAuth {
  let key: SymmetricKey
  let session: String

  func tag(_ purpose: String) -> String {
    Data(HMAC<SHA256>.authenticationCode(for: Data(purpose.utf8), using: key)).base64EncodedString()
  }

  func verified(_ tag: String, _ purpose: String) -> Bool {
    guard let data = Data(base64Encoded: tag) else { return false }
    return HMAC<SHA256>.isValidAuthenticationCode(data, authenticating: Data(purpose.utf8), using: key)
  }
}

struct DeckBrowserRequest: Encodable {
  let id: Int
  let expires: Int
  let action: String
  var url: String?
  var token: String?
  var duration: Int?
  var milliseconds: Int?
  var queueIndex: Int?
  var playable: Bool?

  init(_ action: String, id: Int) {
    self.id = id
    self.action = action
    if action == "queue" { playable = true }
    expires = Int(Date().timeIntervalSince1970 * 1000) + 2000
  }

  init(_ command: DeckCommand, id: Int) throws {
    switch command {
    case .next: self.init("next", id: id)
    case .previous: self.init("previous", id: id)
    case .toggle: self.init("toggle", id: id)
    case .position: self.init("position", id: id)
    case .browsePage: self.init("browsePage", id: id)
    case .playQueued(let item):
      guard case .youtube(let key) = item.action, (1...50).contains(item.id) else {
        throw DeckError("Reload the Decks extension and refresh YouTube Music before playing queued songs.")
      }
      self.init("playQueue", id: id)
      queueIndex = item.id - 1
      token = key.uuidString.lowercased()
    case .open(let link):
      guard link.service == .youtube else { throw DeckError("Choose a YouTube Music link.") }
      self.init("open", id: id)
      url = link.id
    case .seek(let seek):
      guard UInt32(seek.track.token) != nil else { throw DeckError("Choose a YouTube Music song.") }
      self.init("seek", id: id)
      token = seek.track.token
      duration = seek.track.duration
      milliseconds = seek.milliseconds
    }
  }
}

@MainActor @Observable
final class DeckBrowserBridge {
  private final class Peer {
    let socket: NWConnection
    var player: DeckPlayer?
    var auth: DeckBrowserAuth?
    var ready = false
    var seen = ContinuousClock.now
    var pending: [Int: CheckedContinuation<String, Error>] = [:]

    init(_ socket: NWConnection) { self.socket = socket }
  }

  private struct Packet: Codable {
    var browser: String?
    var nonce: String?
    var challenge: String?
    var tag: String?
    var body: String?
    var ready: Bool?
    var ping: Bool?
  }

  private struct Reply: Decodable {
    let id: Int
    let result: String
  }

  private static let browsers: [DeckPlayer] = [.chrome, .safari]
  private let defaults: UserDefaults?
  private var keys: [DeckPlayer: Data] = [:]
  private(set) var connected = Set<DeckPlayer>()
  private(set) var failure: String?
  @ObservationIgnored private var listener: NWListener?
  @ObservationIgnored private var peers: [UUID: Peer] = [:]
  @ObservationIgnored private var sequence = 0

  init(defaults: UserDefaults? = nil) {
    self.defaults = defaults
    for player in Self.browsers {
      if let key = defaults?.data(forKey: Self.settingsKey(player)), key.count == 32 {
        keys[player] = key
      }
    }
    if !keys.isEmpty { listen() }
  }

  private static func settingsKey(_ player: DeckPlayer) -> String { "decks.extension.v1." + player.rawValue }
  func enabled(_ player: DeckPlayer) -> Bool { keys[player] != nil }

  func code(_ player: DeckPlayer) -> String? {
    guard let name = player.extensionName else { return nil }
    if keys[player] == nil {
      let raw = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      keys[player] = raw
      defaults?.set(raw, forKey: Self.settingsKey(player))
    }
    listen()
    return keys[player].map { name + "." + $0.base64EncodedString() }
  }

  func forget(_ player: DeckPlayer) {
    keys[player] = nil
    defaults?.removeObject(forKey: Self.settingsKey(player))
    for id in peers.keys.filter({ peers[$0]?.player == player }) { drop(id) }
    if keys.isEmpty { stop() }
  }

  func stop() {
    listener?.cancel()
    listener = nil
    for id in Array(peers.keys) { drop(id) }
    failure = nil
  }

  private func listen() {
    guard listener == nil else { return }
    failure = nil
    let options = NWProtocolWebSocket.Options()
    options.maximumMessageSize = 500_000
    options.autoReplyPing = true
    options.setClientRequestHandler(.main) { _, headers in
      let origin = headers.first { $0.name.lowercased() == "origin" }?.value ?? ""
      let scheme = URL(string: origin)?.scheme
      let allowed = scheme == "chrome-extension" || scheme == "safari-web-extension"
      return .init(status: allowed ? .accept : .reject, subprotocol: nil)
    }
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 49382)
    parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
    do {
      let server = try NWListener(using: parameters)
      listener = server
      server.newConnectionHandler = { [weak self, weak server] socket in
        Task { @MainActor in
          guard let self, let server, self.listener === server, self.peers.count < 8 else { socket.cancel(); return }
          self.accept(socket)
        }
      }
      server.stateUpdateHandler = { [weak self, weak server] state in
        if case .failed = state {
          Task { @MainActor in
            guard let self, let server, self.listener === server else { return }
            self.stop()
            self.failure = "Can’t open the local connection. Close other Decks copies and copy the code again."
          }
        }
      }
      server.start(queue: .main)
    } catch { failure = error.localizedDescription }
  }

  private func accept(_ socket: NWConnection) {
    let id = UUID()
    peers[id] = Peer(socket)
    socket.start(queue: .main)
    receive(id)
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(6))
      while let peer = self?.peers[id] {
        if !peer.ready || peer.seen.duration(to: .now) > .seconds(50) { self?.drop(id); return }
        try? await Task.sleep(for: .seconds(15))
      }
    }
  }

  private func receive(_ id: UUID) {
    peers[id]?.socket.receiveMessage { [weak self] data, context, _, error in
      let frame = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
      let valid = error == nil && frame?.opcode == .text
      Task { @MainActor in
        guard let self, let peer = self.peers[id] else { return }
        guard valid, let data, data.count <= (peer.ready ? 500_000 : 1024),
          let packet = try? JSONDecoder().decode(Packet.self, from: data),
          self.handle(packet, peer, id)
        else { self.drop(id); return }
        peer.seen = .now
        self.receive(id)
      }
    }
  }

  private func handle(_ packet: Packet, _ peer: Peer, _ id: UUID) -> Bool {
    guard let auth = peer.auth, let player = peer.player else {
      guard let player = Self.browsers.first(where: { $0.extensionName == packet.browser }),
        let key = keys[player], let nonce = packet.nonce, Data(base64Encoded: nonce)?.count == 24,
        let name = player.extensionName
      else { return false }
      let challenge = UUID().uuidString
      let session = name + "|" + nonce + "|" + challenge
      let auth = DeckBrowserAuth(key: SymmetricKey(data: key), session: session)
      peer.player = player
      peer.auth = auth
      send(Packet(challenge: challenge, tag: auth.tag("server|" + session)), id)
      return true
    }
    if !peer.ready {
      guard let tag = packet.tag, auth.verified(tag, "client|" + auth.session), !connected.contains(player) else { return false }
      peer.ready = true
      connected.insert(player)
      send(Packet(ready: true), id)
      return true
    }
    if packet.ping == true { return true }
    guard let tag = packet.tag, let body = packet.body, auth.verified(tag, "reply|" + auth.session + "|" + body),
      let reply = try? JSONDecoder().decode(Reply.self, from: Data(body.utf8))
    else { return false }
    peer.pending.removeValue(forKey: reply.id)?.resume(returning: reply.result)
    return true
  }

  private func send(_ packet: Packet, _ id: UUID) {
    guard let data = try? JSONEncoder().encode(packet) else { drop(id); return }
    let context = NWConnection.ContentContext(identifier: "decks", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
    peers[id]?.socket.send(
      content: data, contentContext: context, isComplete: true,
      completion: .contentProcessed { [weak self] error in
        if error != nil { Task { @MainActor in self?.drop(id) } }
      })
  }

  private func drop(_ id: UUID) {
    guard let peer = peers.removeValue(forKey: id) else { return }
    if peer.ready, let player = peer.player { connected.remove(player) }
    peer.socket.cancel()
    for pending in peer.pending.values { pending.resume(throwing: DeckError("The browser extension disconnected.")) }
    peer.pending.removeAll()
  }

  func request(_ player: DeckPlayer, build: (Int) throws -> DeckBrowserRequest) async throws -> String {
    try Task.checkCancellation()
    guard let (id, peer) = peers.first(where: { $0.value.player == player && $0.value.ready }), let auth = peer.auth
    else { throw DeckError("Open Extensions beside Track info and reconnect the browser. To use JavaScript from Apple Events instead, choose Forget first.", offersBrowserSetup: true) }
    guard peer.pending.count < 8 else { throw DeckError("Waiting for the browser. Try again.") }
    sequence += 1
    let number = sequence
    let body = String(decoding: try JSONEncoder().encode(build(number)), as: UTF8.self)
    return try await withCheckedThrowingContinuation { continuation in
      peer.pending[number] = continuation
      send(Packet(tag: auth.tag("command|" + auth.session + "|" + body), body: body), id)
      Task { [weak self] in
        try? await Task.sleep(for: .seconds(3))
        self?.peers[id]?.pending.removeValue(forKey: number)?.resume(throwing: DeckError("The browser didn’t respond. Refresh YouTube Music."))
      }
    }
  }
}
enum DeckBrowserData {
  private struct Song: Decodable {
    let title: String
    let artist: String
    let artwork: String
  }

  static func track(_ result: String) throws -> DeckTrack? {
    switch result {
    case "multiple-tabs": throw DeckLookupIssue.multipleTabs
    case "no-tab": throw DeckLookupIssue.noTab
    case "reload": throw DeckLookupIssue.reload
    default: break
    }
    guard result.utf8.count <= 8192, let song = try? JSONDecoder().decode(Song.self, from: Data(result.utf8))
    else { throw DeckLookupIssue.temporary }
    let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return nil }
    var cover: URL?
    if song.artwork.utf8.count <= 1024, let parts = URLComponents(string: song.artwork),
      parts.scheme == "https", parts.user == nil, parts.password == nil, parts.port == nil,
      let host = parts.host, ["lh3.googleusercontent.com", "yt3.googleusercontent.com", "i.ytimg.com", "lh3.ggpht.com", "yt3.ggpht.com"].contains(host)
    {
      cover = parts.url
    }
    return DeckTrack(title: String(title.prefix(160)), artist: String(song.artist.prefix(160)), artworkURL: cover)
  }

  static func queue(_ result: String) throws -> [DeckQueueItem] {
    switch result {
    case "multiple-tabs": throw DeckError(DeckLookupIssue.multipleTabs.message)
    case "no-tab": throw DeckError(DeckLookupIssue.noTab.message)
    case "reload": throw DeckError(DeckLookupIssue.reload.message)
    default: break
    }
    guard result.utf8.count <= 150_000, let rows = try? JSONDecoder().decode([[String]].self, from: Data(result.utf8)) else {
      throw DeckError("Open Up next in YouTube Music, then refresh.")
    }
    return rows.prefix(50).enumerated().compactMap { index, row in
      guard (2...3).contains(row.count), !row[0].isEmpty else { return nil }
      // Older extensions return two strings. Keep their rows readable.
      let action = row.count == 3 ? UUID(uuidString: row[2]).map(DeckQueueItem.Action.youtube) : nil
      return DeckQueueItem(id: index + 1, title: String(row[0].prefix(160)), artists: String(row[1].prefix(160)), action: action)
    }
  }
}
