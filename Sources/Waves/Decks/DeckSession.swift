import AppKit
import Observation
import WavesAudioCore

@MainActor @Observable
final class DeckSession {
  enum Phase { case welcome, scanning, ready, starting, live, switching, lost, stopping, blocked }
  private(set) var phase: Phase = .welcome
  private(set) var apps: [AudioApp] = []
  private(set) var devices: [AudioDevice] = []
  private(set) var selections: [DeckSide: DeckSource] = [:]
  private(set) var mix: DeckMix?
  private(set) var peaks: [String: Float] = [:]
  var enableStems = false
  var showTrackInfo = false {
    didSet { if !showTrackInfo { searchAlbumCovers = false } }
  }
  var searchAlbumCovers = false
  var presets = DeckPresets()
  let library: DeckLibrary
  let browsers: DeckBrowserBridge
  private(set) var visuals: [DeckSide: DeckVisuals] = [:]
  @ObservationIgnored private var visualization: Task<Void, Never>?
  private(set) var stemStatuses: [DeckSide: DeckStemStatus] = [:]
  private(set) var message: String?
  private(set) var needsPermission = false
  private(set) var output = ""
  private(set) var connectingSide: DeckSide?
  private(set) var pendingOutput: String?

  @ObservationIgnored private var engine: WorkspaceAudioControlBackend?
  @ObservationIgnored private var monitor: Task<Void, Never>?
  @ObservationIgnored private var outputObserver: Task<Void, Never>?
  @ObservationIgnored private var waitingForOutput = false
  @ObservationIgnored private var lastAutomaticTarget: String?
  @ObservationIgnored private var sender: Task<Void, Never>?
  @ObservationIgnored private var cleanup: Task<BackendShutdownResult, Never>?

  init(presetDefaults: UserDefaults? = nil) {
    presets = DeckPresets(defaults: presetDefaults)
    library = DeckLibrary(defaults: presetDefaults)
    browsers = DeckBrowserBridge(defaults: presetDefaults)
  }

  // A prepared backend lets integration tests drive the same UI actions and
  // shutdown path with fixture controllers, without prompting for capture.
  init(readyBackend: WorkspaceAudioControlBackend, snapshot: AudioSessionSnapshot, output: AudioDevice, alternatives: [AudioDevice] = []) {
    library = DeckLibrary()
    browsers = DeckBrowserBridge()
    engine = readyBackend
    self.output = output.id
    devices = [output] + alternatives
    accept(snapshot)
    phase = .ready
  }

  var playing: [AudioApp] { apps.filter { $0.isProducingOutput } }

  func selection(_ side: DeckSide) -> AudioApp? {
    guard let source = selections[side] else { return nil }
    return apps.first { DeckSource($0) == source }
  }

  func select(_ app: AudioApp?, for side: DeckSide) {
    guard phase == .ready else { return }
    guard let app else { selections[side] = nil; return }
    guard let source = DeckSource(app), app.isProducingOutput,
      selections[side.other]?.id != source.id, selections[side.other]?.lifetime != source.lifetime
    else { return }
    selections[side] = source
    message = nil
  }

  var proposedMix: DeckMix? {
    guard phase == .ready, !needsPermission, !selections.isEmpty,
      selections.keys.allSatisfy({ selection($0)?.isProducingOutput == true }),
      devices.contains(where: { $0.id == output })
    else { return nil }
    return DeckMix(selections[.a], selections[.b], output: output, stemsEnabled: enableStems)
  }

  var soloSide: DeckSide? {
    selections.count == 1 ? selections.keys.first : nil
  }

  var canCrossfade: Bool { phase == .live && mix?.isPair == true }

  func isLive(_ side: DeckSide) -> Bool {
    phase == .live && mix?.source(side) != nil
  }

  func discover() async {
    if phase == .lost {
      await refreshOutputs()
      return
    }
    guard phase == .welcome || phase == .ready else { return }
    monitor?.cancel()
    phase = .scanning
    message = nil
    let backend = engine ?? WavesComposition.makeLiveBackend()
    engine = backend
    do {
      try await backend.start()
      let snapshot = try await backend.refresh()
      let outputs = await backend.deckOutputDevices()
      let permission = await backend.captureAuthorizationResult()
      guard engine === backend, phase == .scanning else { return }
      needsPermission = permission != .authorized
      devices = outputs
      if !devices.contains(where: { $0.id == output }) {
        output = devices.first(where: \.isCurrent)?.id ?? devices.first?.id ?? ""
      }
      accept(snapshot)
      phase = .ready
      if needsPermission {
        message = "Audio access is unavailable. Check System Settings → Privacy & Security → Screen & System Audio Recording. Relaunch after granting access."
      } else if devices.isEmpty {
        message = "Connect an audio output, then refresh."
      }
      startMonitoring(backend)
    } catch {
      guard engine === backend, phase == .scanning else { return }
      await stop(reason: error.localizedDescription)
    }
  }

  private func accept(_ snapshot: AudioSessionSnapshot) {
    apps = snapshot.apps.filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
      .sorted { $0.displayNameSortKey < $1.displayNameSortKey }
    if mix == nil {
      for side in DeckSide.allCases where selection(side) == nil { selections[side] = nil }
    }
  }

  func startMix() async {
    guard let backend = engine, let proposed = proposedMix else { return }
    phase = .starting
    message = nil
    monitor?.cancel()
    do {
      defer { connectingSide = nil }
      try await backend.startDecks(proposed) { [weak self] side in
        await self?.reportConnection(side)
      }
      guard engine === backend, phase == .starting else { return }
      mix = proposed
      phase = .live
      startMonitoring(backend)
    } catch {
      guard engine === backend, phase == .starting else { return }
      await stop(reason: error.localizedDescription)
    }
  }

  private func reportConnection(_ side: DeckSide) {
    if phase == .starting { connectingSide = side }
  }

  var retryOutput: String? {
    guard phase == .lost else { return nil }
    if devices.contains(where: { $0.id == output }) { return output }
    return devices.first(where: \.isCurrent)?.id
  }

  // The default can change a few events after the old device disappears.
  // Leave manually selected outputs alone as long as they're still alive.
  func refreshOutputs() async {
    guard let backend = engine else { return }
    let outputs = await backend.deckOutputDevices()
    guard engine === backend, !Task.isCancelled,
      phase == .live || phase == .ready || phase == .lost
    else { return }
    devices = outputs
    let available = outputs.contains { $0.id == output }
    let current = outputs.first(where: \.isCurrent)?.id
    if phase == .ready {
      if !available { output = current ?? outputs.first?.id ?? "" }
      return
    }
    if available && phase == .live { return }
    if !available { waitingForOutput = true }
    if !available && phase == .live {
      interrupt(DeckError("Output disconnected. Waiting for the Mac’s default output. Your mix is saved."))
    }
    guard phase == .lost else { return }
    if let previous = lastAutomaticTarget, !outputs.contains(where: { $0.id == previous }) {
      lastAutomaticTarget = nil
    }
    guard let current, !available || waitingForOutput,
      current != lastAutomaticTarget
    else { return }
    lastAutomaticTarget = current
    selectOutput(current)
  }

  func selectOutput(_ uid: String) {
    guard (uid != output || phase == .lost), devices.contains(where: { $0.id == uid }) else { return }
    if phase == .ready {
      output = uid
      if !needsPermission { message = nil }
      return
    }
    guard phase == .live || phase == .lost, let backend = engine, let current = mix else { return }
    let recovering = phase == .lost
    phase = .switching
    stopVisuals()
    stemStatuses = [:]
    pendingOutput = uid
    message = nil
    peaks = [:]
    monitor?.cancel()
    let pendingEdits = sender
    Task {
      // Flush the latest UI value after any in-flight drag and before routing.
      await pendingEdits?.value
      guard engine === backend, phase == .switching else { return }
      do {
        let result: DeckOutputResult
        if recovering {
          result = .changed(try await backend.recoverDeckOutput(current, to: uid))
        } else {
          result = try await backend.switchDeckOutput(current, to: uid)
        }
        guard engine === backend, phase == .switching else { return }
        pendingOutput = nil
        switch result {
        case .changed(let moved):
          mix = moved
          output = moved.output
          if recovering {
            let name = devices.first(where: { $0.id == uid })?.name ?? "the new output"
            message = "Reconnected to \(name). Your mix settings are restored."
          }
          waitingForOutput = false
          lastAutomaticTarget = nil
        case .unchanged(let reason):
          message = reason
        }
        phase = .live
        startMonitoring(backend)
      } catch {
        guard engine === backend, phase == .switching else { return }
        pendingOutput = nil
        interrupt(error)
      }
    }
  }

  func edit(_ change: (inout DeckMix) -> Void) {
    guard phase == .live, let backend = engine, var next = mix else { return }
    change(&next)
    guard next != mix else { return }
    mix = next
    message = nil
    guard sender == nil else { return }
    // One outstanding command, with the latest UI position as the only pending value.
    sender = Task { [weak self] in
      guard let self else { return }
      while !Task.isCancelled, self.phase == .live, let value = self.mix {
        do { try await backend.updateDecks(value) } catch {
          if !Task.isCancelled, self.phase == .live { self.interrupt(error) }
          break
        }
        try? await Task.sleep(for: .milliseconds(8))
        if self.mix == value { break }
      }
      if self.engine === backend { self.sender = nil }
    }
  }

  private func stopVisuals() {
    visualization?.cancel()
    visualization = nil
    visuals = [:]
  }

  private func startMonitoring(_ backend: WorkspaceAudioControlBackend) {
    stopVisuals()
    if phase == .live, let mix {
      visualization = Task { [weak self] in
        while !Task.isCancelled {
          let analyzers = await backend.deckAnalyzers(mix)
          var frames: [DeckSide: DeckVisuals] = [:]
          for (side, analyzer) in analyzers { frames[side] = await analyzer.read() }
          guard !Task.isCancelled, self?.phase == .live, self?.engine === backend else { break }
          if self?.visuals != frames { self?.visuals = frames }
          try? await Task.sleep(for: .milliseconds(40))
        }
      }
    }
    if outputObserver == nil {
      let events = backend.deviceChangeEvents
      outputObserver = Task { [weak self] in
        for await _ in events {
          guard let self, !Task.isCancelled, self.engine === backend else { break }
          await self.refreshOutputs()
        }
      }
    }
    monitor?.cancel()
    monitor = Task { [weak self] in
      var tick = 0
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(100))
        guard let self, !Task.isCancelled, self.engine === backend else { break }
        tick += 1
        if self.phase == .lost {
          if tick == 1 || tick % 8 == 0 { await self.refreshOutputs() }
          continue
        }
        do {
          if self.phase == .live, let mix = self.mix {
            try await backend.validateDecks(mix)
            let levels = await backend.audioLevels()
            let statuses = mix.stemsEnabled ? await backend.deckStemStatuses(mix) : [:]
            guard !Task.isCancelled, self.phase == .live else { break }
            if statuses != self.stemStatuses { self.stemStatuses = statuses }
            self.peaks = levels.mapValues(\.peak)
          }
          if tick % 25 == 0 && (self.phase == .ready || self.phase == .live) {
            let snapshot = try await backend.refresh()
            guard !Task.isCancelled, self.engine === backend else { break }
            self.accept(snapshot)
            await self.refreshOutputs()
          }
        } catch {
          guard !Task.isCancelled else { break }
          if self.phase == .live { self.interrupt(error); break }
          if self.phase == .ready { self.message = error.localizedDescription }
        }
      }
    }
  }

  private func interrupt(_ error: Error) {
    guard phase == .live || phase == .switching else { return }
    phase = .lost
    peaks = [:]
    message = error.localizedDescription
    monitor?.cancel()
    sender?.cancel()
    if let engine { startMonitoring(engine) }
  }

  func stop(reason: String? = nil) async {
    if let cleanup { _ = await cleanup.value; return }
    guard let backend = engine else { return }
    phase = .stopping
    stopVisuals()
    outputObserver?.cancel()
    outputObserver = nil
    lastAutomaticTarget = nil
    waitingForOutput = false
    pendingOutput = nil
    connectingSide = nil
    monitor?.cancel()
    sender?.cancel()
    sender = nil
    let task = Task { await backend.shutdownWithResult() }
    cleanup = task
    let result = await task.value
    cleanup = nil
    engine = nil
    mix = nil
    stemStatuses = [:]
    peaks = [:]
    selections = [:]
    apps = []
    devices = []
    needsPermission = false
    if result.completion == .clean {
      phase = .welcome
      message = reason ?? "Bypassed. Playback is back on the original output."
    } else {
      phase = .blocked
      message =
        "Audio cleanup could not be confirmed. Pause the players and quit. "
        + (result.degradations.first?.detail ?? "")
    }
  }
}
