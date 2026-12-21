import Foundation
import WavesAudioCore

enum DeckSide: String, CaseIterable, Identifiable, Sendable {
  case a = "A", b = "B"
  var id: Self { self }
  var other: Self { self == .a ? .b : .a }
}

struct DeckSource: Equatable, Sendable {
  let id: String
  let lifetime: AppProcessLifetimeIdentity

  init?(_ app: AudioApp) {
    guard let lifetime = app.runtimeIdentity?.lifetime, !app.hasAmbiguousIdentity,
      app.compatibility != .unsupported, app.routeHealthContext == nil
    else { return nil }
    self.id = app.logicalID
    self.lifetime = lifetime
  }
}

struct DeckControls: Equatable, Sendable {
  var volume: Float = 1
  var muted = false
  var bands: [Float] = [0, 0, 0]
  var bassCut = false
  var effects = DeckEffectsSettings()
  var stems = DeckStemLevels.original

  var equalizer: EqualizerSettings {
    var curve = bands
    if bassCut { curve[0] = EqualizerSettings.minimumGainDB }
    return EqualizerSettings(isEnabled: curve.contains { $0 != 0 }, simpleGainsDB: curve)
  }
}

enum DeckCurve: String, CaseIterable, Sendable {
  case linear = "Linear"
  case sharp = "Sharp"

  func rightWeight(_ x: Float) -> Float {
    switch self {
    case .linear: x
    case .sharp: x * x / (x * x + (1 - x) * (1 - x))
    }
  }
}

struct DeckMix: Equatable, Sendable {
  var curve: DeckCurve = .linear
  private(set) var master: Float = 1

  mutating func setMaster(_ level: Float) {
    guard level.isFinite else { return }
    master = min(1, max(0, level))
  }

  let sessionID = UUID()
  let stemsEnabled: Bool
  let left: DeckSource?
  let right: DeckSource?
  var isPair: Bool { left != nil && right != nil }
  fileprivate(set) var output: String
  private(set) var position: Float = 0.5
  private var a = DeckControls()
  private var b = DeckControls()

  init?(_ left: DeckSource?, _ right: DeckSource?, output: String, stemsEnabled: Bool = false) {
    self.stemsEnabled = stemsEnabled
    guard left != nil || right != nil, !output.isEmpty else { return nil }
    if let left, let right {
      guard left.id != right.id, left.lifetime != right.lifetime else { return nil }
    } else {
      position = left == nil ? 1 : 0
    }
    self.left = left
    self.right = right
    self.output = output
  }

  mutating func move(to x: Float) {
    guard isPair, x.isFinite else { return }
    position = min(1, max(0, x))
  }

  mutating func pairStems(vocalsOn side: DeckSide) {
    guard stemsEnabled, isPair else { return }
    self[side].stems = .solo
    self[side.other].stems = .instrumental
    move(to: 0.5)
  }

  subscript(side: DeckSide) -> DeckControls {
    get { side == .a ? a : b }
    set { if side == .a { a = newValue } else { b = newValue } }
  }

  // Native taps start muted, but installation also reapplies the current
  // mix. Keep both paths quiet until every selected deck is verified.
  var mutedForAttachment: DeckMix {
    var copy = self
    for side in DeckSide.allCases where source(side) != nil {
      copy[side].muted = true
    }
    return copy
  }

  func source(_ side: DeckSide) -> DeckSource? { side == .a ? left : right }
  func factor(_ side: DeckSide) -> Float {
    let right = curve.rightWeight(position)
    return side == .a ? 1 - right : right
  }

  func gain(_ side: DeckSide) -> Float { master * factor(side) }

  func channel(for app: AudioApp) -> (side: DeckSide, gain: Float)? {
    guard let candidate = DeckSource(app) else { return nil }
    if candidate == left { return (.a, gain(.a)) }
    if candidate == right { return (.b, gain(.b)) }
    return nil
  }
}

struct DeckError: LocalizedError {
  let message: String
  let offersBrowserSetup: Bool
  init(_ message: String, offersBrowserSetup: Bool = false) {
    self.message = message
    self.offersBrowserSetup = offersBrowserSetup
  }
  var errorDescription: String? { message }
}

extension WorkspaceAudioControlBackend {
  // A beta session has its own backend. If either attachment fails the caller
  // shuts that backend down, including any partially installed first route.
  func startDecks(
    _ mix: DeckMix, connecting: @Sendable (DeckSide) async -> Void = { _ in }
  ) async throws {
    try ensureAcceptingOperations()
    guard deckMix == nil, controllers.isEmpty, captureAuthorization == .authorized else {
      throw DeckError("Allow system audio capture before starting the mix.")
    }
    guard hasDeckOutput(mix.output) else {
      throw DeckError("The selected output disconnected. Choose another output.")
    }
    let quiet = mix.mutedForAttachment
    deckMix = quiet
    for side in DeckSide.allCases {
      guard let source = mix.source(side) else { continue }
      await connecting(side)
      guard deckMix?.sessionID == mix.sessionID, !isShuttingDown,
        snapshot.apps.contains(where: {
          DeckSource($0) == source && $0.isProducingOutput
        })
      else { throw DeckError("Start playback in the selected player and refresh the sources.") }
      let controls = quiet[side]
      let result = await applyAppIntent(
        AppRouteIntent(
          appID: source.id, desiredVolume: controls.volume, isMuted: controls.muted,
          volumeBoost: 1, equalizerSettings: controls.equalizer, targetDeviceUID: mix.output,
          generation: nextLegacyGeneration(), reason: .userEdit
        ))
      guard result.outcome == .applied || result.outcome == .noChange else {
        throw DeckError(result.detail ?? "Could not connect deck \(side.rawValue).")
      }
    }
    guard hasDeckOutput(mix.output) else {
      throw DeckError("The output disconnected while connecting. Choose another output.")
    }
    try updateDecks(mix)
  }

  private func hasDeckOutput(_ uid: String) -> Bool {
    !uid.isEmpty && deckOutputDevices().contains { $0.id == uid }
  }

  private func controllerIndex(_ source: DeckSource, output: String) throws -> Int {
    guard let index = snapshot.apps.firstIndex(where: { $0.logicalID == source.id }),
      DeckSource(snapshot.apps[index]) == source,
      snapshot.apps[index].routingState == .managed,
      snapshot.apps[index].targetDeviceUID == output,
      let controller = controllers[snapshot.apps[index].id], controller.isActive,
      controller.ownerProcessLifetime == source.lifetime,
      routeOutputBindingByRuntimeID[snapshot.apps[index].id]?.deviceUID == output
    else {
      throw DeckError("Connection lost. Check playback and retry or choose another output. Your mix is saved.")
    }
    return index
  }

  func validateDecks(_ mix: DeckMix) throws {
    guard !isShuttingDown, deckMix?.sessionID == mix.sessionID, captureAuthorization == .authorized else {
      throw DeckError("This mix is no longer active. Check audio permission and reconnect.")
    }
    for side in DeckSide.allCases {
      guard let source = mix.source(side) else { continue }
      _ = try controllerIndex(source, output: mix.output)
    }
  }

  // Validate all assigned endpoints before changing any of them. Never
  // put the crossfader into the user's volume or the adaptive gain table.
  func updateDecks(_ next: DeckMix) throws {
    try validateDecks(next)
    guard !changingDeckOutput, let old = deckMix, old.output == next.output else {
      throw DeckError("The output changed. Wait for the switch to finish.")
    }
    deckMix = next
    // Queue attenuation ahead of increases. The two IOProcs do not share a clock.
    let first: DeckSide = next.gain(.a) <= old.gain(.a) ? .a : .b
    for side in [first, first.other] {
      let controls = next[side]
      guard let source = next.source(side),
        let index = snapshot.apps.firstIndex(where: { $0.logicalID == source.id }),
        let controller = controllers[snapshot.apps[index].id]
      else { continue }
      if old.gain(side) != next.gain(side) {
        controller.setDeckGain(next.gain(side))
      }
      if next.stemsEnabled, controls.stems != old[side].stems {
        controller.setStemLevels(controls.stems)
      }
      if controls.effects != old[side].effects {
        controller.setDeckEffects(controls.effects)
      }
      if controls.volume != old[side].volume || controls.muted != old[side].muted {
        controller.apply(volume: controls.volume, volumeBoost: 1, muted: controls.muted)
        snapshot.apps[index].desiredVolume = controls.volume
        snapshot.apps[index].appliedVolume = controls.muted ? 0 : controls.volume
        snapshot.apps[index].isMuted = controls.muted
      }
      if controls.bands != old[side].bands || controls.bassCut != old[side].bassCut {
        let eq = controls.equalizer
        equalizerSettingsByAppID[source.id] = eq
        controller.setEqualizer(eq)
      }
    }
  }
}

enum DeckOutputResult: Sendable {
  case changed(DeckMix)
  case unchanged(String)
}

extension WorkspaceAudioControlBackend {
  /// The controls are frozen during handoff. Each replacement is seeded from
  /// the same mix, including silent endpoints. Only publish a verified pair.
  func switchDeckOutput(_ mix: DeckMix, to uid: String) async throws -> DeckOutputResult {
    try updateDecks(mix)
    guard uid != mix.output else { return .changed(mix) }
    guard hasDeckOutput(uid) else {
      return .unchanged("That output is unavailable. The mix is still on the previous output.")
    }

    changingDeckOutput = true
    defer { changingDeckOutput = false }
    let sources = [mix.left, mix.right].compactMap { $0 }
    var attempted: [DeckSource] = []
    var moved = mix
    moved.output = uid
    do {
      for source in sources {
        _ = try controllerIndex(source, output: mix.output)
        attempted.append(source)
        try await setOutputDevice(uid: uid, forAppID: source.id)
        _ = try controllerIndex(source, output: uid)
      }
      guard hasDeckOutput(uid) else {
        throw DeckError("The new output disconnected.")
      }
      try validateDecks(moved)
      deckMix = moved
      return .changed(moved)
    } catch {
      // The failed intent can leave its old renderer intact but mark the
      // row as errored. Reapply it too, then check every actual binding.
      for source in attempted.reversed() {
        guard !isShuttingDown, deckMix?.sessionID == mix.sessionID,
          hasDeckOutput(mix.output),
          snapshot.apps.contains(where: { DeckSource($0) == source })
        else { continue }
        try? await setOutputDevice(uid: mix.output, forAppID: source.id)
      }
      guard hasDeckOutput(mix.output),
        (try? validateDecks(mix)) != nil
      else {
        throw DeckError("Couldn’t restore every deck. Audio may be on different outputs. Pause playback, then bypass.")
      }
      return .unchanged("Couldn’t switch outputs. The mix is back on the previous output.")
    }
  }
}

extension WorkspaceAudioControlBackend {
  /// A lost device can leave no controller, a stale one, or half a pair.
  /// Rebuild from the latest UI mix, even when the same UID came back.
  func recoverDeckOutput(_ saved: DeckMix, to uid: String) async throws -> DeckMix {
    try ensureAcceptingOperations()
    guard !changingDeckOutput, deckMix?.sessionID == saved.sessionID,
      captureAuthorization == .authorized,
      hasDeckOutput(uid)
    else { throw DeckError("Output unavailable. Choose another output or retry.") }

    let sides = DeckSide.allCases.filter { saved.source($0) != nil }
    for side in sides {
      guard let source = saved.source(side), snapshot.apps.contains(where: { DeckSource($0) == source }) else {
        throw DeckError("Deck \(side.rawValue) changed. Bypass and select the player again.")
      }
    }

    changingDeckOutput = true
    defer { changingDeckOutput = false }
    var restored = saved
    restored.output = uid
    // Both the replacement renderer and the route intent start muted. A
    // failed second attachment must not bring the first deck up on its own.
    deckMix = restored.mutedForAttachment
    for side in sides {
      guard let source = saved.source(side), !isShuttingDown,
        deckMix?.sessionID == saved.sessionID,
        snapshot.apps.contains(where: { DeckSource($0) == source })
      else { throw DeckError("The player changed during recovery. Check your sources.") }
      let controls = saved[side]
      let result = await rebuildDeckRoute(
        AppRouteIntent(
          appID: source.id, desiredVolume: controls.volume, isMuted: true, volumeBoost: 1,
          equalizerSettings: controls.equalizer, targetDeviceUID: uid,
          generation: nextLegacyGeneration(), reason: .userEdit
        ))
      guard result.outcome == .applied else {
        throw DeckError("Couldn’t reconnect Deck \(side.rawValue). Check playback, then retry or choose another output.")
      }
    }
    guard hasDeckOutput(uid) else {
      throw DeckError("The output disconnected during recovery. Choose another output or retry.")
    }
    changingDeckOutput = false
    try updateDecks(restored)
    return restored
  }
}
