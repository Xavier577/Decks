import AppKit
import os
import AudioToolbox
import SwiftUI
import Testing
import WavesAudioCore
@testable import Waves

private func player(_ id: String, _ pid: Int32, start: UInt64 = 1, bundleID: String? = nil) -> AudioApp {
  let signed = routeTestIdentity(id)
  let identity = AppRuntimeIdentity(
    lifetime: AppProcessLifetimeIdentity(pid: pid, startTimeSeconds: start, startTimeMicroseconds: 0),
    executablePath: signed.executablePath, outerBundlePath: signed.outerBundlePath,
    signingIdentity: signed.signingIdentity
  )
  return AudioApp(
    id: id, pid: pid, bundleID: bundleID ?? "test.\(id)", displayName: id,
    category: .media, isActive: true, routingState: .live, compatibility: .supported,
    runtimeIdentity: identity, isProducingOutput: true
  )
}

private func pair() throws -> DeckMix {
  let a = try #require(DeckSource(player("a", 10)))
  let b = try #require(DeckSource(player("b", 11)))
  return try #require(DeckMix(a, b, output: "speaker"))
}

private func testEngine(
  failB: Bool = false,
  players: [AudioApp]? = nil,
  inventory: @escaping @Sendable () -> [AudioObjectID: String] = { [1: "speaker", 2: "usb"] },
  isAlive: @escaping @Sendable (String) -> Bool = { _ in true },
  refuse: @escaping @Sendable (AudioApp) -> Bool = { _ in false }
) -> WorkspaceAudioControlBackend {
  var snapshot = AudioSessionSnapshot.empty
  snapshot.currentDevice = AudioDevice(id: "speaker", name: "Speaker", kind: .builtInOutput, isCurrent: true)
  snapshot.apps = players ?? [player("a", 10), player("b", 11), player("other", 12)]
  return WorkspaceAudioControlBackend(
    testingSnapshot: snapshot, captureAuthorization: .authorized,
    controllerFactory: { app, objects, _, _, _ in
      if refuse(app) { throw DeckError("Output refused") }
      if failB && app.id == "b" { throw DeckError("B refused") }
      return try PerAppTapController.testingController(
        appID: app.id, targetProcessObjectIDs: objects, volume: app.desiredVolume,
        muted: app.isMuted,
        teardownNativeCalls: PerAppTapControllerTeardownNativeCalls(
          makeOriginalAudioAudible: { noErr }, stopIOProc: { noErr },
          destroyAggregateDevice: { _ in noErr }, destroyProcessTap: { _ in noErr }
        )
      )
    },
    processObjectIDResolver: { app in [app.id == "a" ? 101 : 102] },
    controllerRetryPause: { _ in }, handoffSilencePause: {},
    outputDeviceUIDProvider: { $0.targetDeviceUID }, deviceInventoryProvider: inventory,
    deviceFormatObservationProvider: { uid in
      isAlive(uid) ? .alive(DeviceFormatSignature(sampleRate: 48_000, outputChannelCount: 2)) : .notAlive
    }
  )
}

private func samples(_ controller: PerAppTapController, level: Float = 0.5) -> [Float] {
  var input = Array(repeating: level, count: 1024)
  var output = Array(repeating: Float.nan, count: input.count)
  input.withUnsafeMutableBytes { source in
    output.withUnsafeMutableBytes { destination in
      var inList = AudioBufferList(
        mNumberBuffers: 1,
        mBuffers: AudioBuffer(
          mNumberChannels: 2, mDataByteSize: UInt32(source.count), mData: source.baseAddress))
      var outList = AudioBufferList(
        mNumberBuffers: 1,
        mBuffers: AudioBuffer(
          mNumberChannels: 2, mDataByteSize: UInt32(destination.count), mData: destination.baseAddress))
      controller.renderForTesting(input: &inList, output: &outList)
    }
  }
  return output
}

@Suite struct DeckMixTests {
  @Test func curveIsLinearBoundedAndNonDestructive() throws {
    var mix = try pair()
    mix[.a].volume = 0.8
    mix[.b].volume = 0.4
    for step in 0...1000 {
      let x = Float(step) / 1000
      mix.move(to: x)
      #expect(mix.factor(.a) == 1 - x)
      #expect(mix.factor(.b) == x)
      #expect(mix.factor(.a) + mix.factor(.b) == 1)
    }
    mix.move(to: -2)
    #expect(mix.position == 0)
    mix.move(to: 2)
    mix.move(to: .nan)
    mix.move(to: -.infinity)
    #expect(mix.position == 1)
    #expect(mix[.a].volume == 0.8 && mix[.b].volume == 0.4)
  }

  @Test func rejectsDuplicateAmbiguousAndRecycledSources() throws {
    let mix = try pair()
    #expect(DeckMix(mix.left, mix.left, output: "speaker") == nil)
    #expect(mix.channel(for: player("a", 10, start: 2)) == nil)
    #expect(mix.channel(for: player("other", 12)) == nil)
    var app = player("a", 10)
    app.hasAmbiguousIdentity = true
    #expect(DeckSource(app) == nil)
  }

  @Test func bassCutPreservesThePreviousShelf() throws {
    var mix = try pair()
    mix[.a].bands = [3, -2, 1]
    mix[.a].bassCut = true
    #expect(mix[.a].equalizer.activeGainsDB == [-12, -2, 1])
    #expect(!mix[.b].equalizer.isEnabled)
    mix[.a].bassCut = false
    #expect(mix[.a].equalizer.activeGainsDB == [3, -2, 1])
  }

  @Test func drivesTwoRenderersWithoutChangingBaseLevels() async throws {
    let engine = testEngine()
    var mix = try pair()
    try await engine.startDecks(mix)
    let installed = await engine.controllers
    #expect(installed.count == 2)
    let a = try #require(installed["a"])
    let b = try #require(installed["b"])
    #expect(samples(a).last == 0.25)
    #expect(samples(b).last == 0.25)
    mix[.a].volume = 0.8
    mix[.b].volume = 0.4
    try await engine.updateDecks(mix)
    #expect(samples(a).last == 0.2)
    #expect(samples(b).last == 0.1)
    for step in [0, 25, 50, 75, 100, 0] {
      mix.move(to: Float(step) / 100)
      try await engine.updateDecks(mix)
      let left = samples(a)
      let right = samples(b)
      #expect(abs((left.last ?? 1) - 0.4 * mix.factor(.a)) < 0.00001)
      #expect(abs((right.last ?? 1) - 0.2 * mix.factor(.b)) < 0.00001)
      #expect(zip(left, right).allSatisfy { $0 + $1 <= 0.40001 })
    }
    #expect(samples(b).allSatisfy { $0 == 0 })
    #expect(a.settledGainsForTesting().volume == 0.8)
    #expect(b.settledGainsForTesting().volume == 0.4)
    mix.move(to: 0.5)
    mix[.a].muted = true
    try await engine.updateDecks(mix)
    #expect(samples(a).last == 0)
    #expect(samples(b).last == 0.1)
    #expect(await engine.controllers["a"] === a)
    #expect(await engine.controllers["b"] === b)
    let stale = try pair()
    await #expect(throws: DeckError.self) { try await engine.updateDecks(stale) }
    _ = await engine.shutdownWithResult()
    #expect(await engine.controllers.isEmpty)
    await #expect(throws: DeckError.self) { try await engine.updateDecks(mix) }
  }

  @Test func replacementStartsAtTheSilentEndpoint() async throws {
    let engine = testEngine()
    var mix = try pair()
    try await engine.startDecks(mix)
    mix.move(to: 1)
    try await engine.updateDecks(mix)
    let original = try #require(await engine.controllers["a"])
    _ = samples(original)
    await engine.reattachRoutes(forLogicalIDs: ["a"], origin: .userInitiated, mode: .rehome)
    let replacement = try #require(await engine.controllers["a"])
    #expect(replacement !== original)
    #expect(samples(replacement).allSatisfy { $0 == 0 })
    _ = await engine.shutdownWithResult()
  }

  @Test func failedSecondDeckCanReleaseFirst() async throws {
    let engine = testEngine(failB: true)
    let mix = try pair()
    await #expect(throws: DeckError.self) { try await engine.startDecks(mix) }
    #expect(await engine.controllers.count == 1)
    let a = try #require(await engine.controllers["a"])
    #expect(samples(a).allSatisfy { $0 == 0 })
    _ = await engine.shutdownWithResult()
    #expect(await engine.controllers.isEmpty)
    #expect(await engine.deckMix == nil)
  }

  @Test func offlineDestinationCannotReplaceALiveMix() async throws {
    let engine = testEngine(isAlive: { $0 != "usb" })
    let mix = try pair()
    try await engine.startDecks(mix)
    let original = await engine.controllers
    if case .changed = try await engine.switchDeckOutput(mix, to: "usb") {
      Issue.record("Switched to a listed device that is no longer alive")
    }
    #expect(await engine.controllers["a"] === original["a"])
    #expect(await engine.controllers["b"] === original["b"])
    try await engine.validateDecks(mix)
    _ = await engine.shutdownWithResult()
  }

  @Test func offlineDuringAttachmentDoesNotUnmutePartialMix() async throws {
    let online = OSAllocatedUnfairLock(initialState: true)
    let engine = testEngine(isAlive: { _ in online.withLock { $0 } })
    let mix = try pair()
    await #expect(throws: DeckError.self) {
      try await engine.startDecks(mix) { side in
        if side == .b { online.withLock { $0 = false } }
      }
    }
    let a = try #require(await engine.controllers["a"])
    #expect(samples(a).allSatisfy { $0 == 0 })
    _ = await engine.shutdownWithResult()
  }

  @Test @MainActor func workspaceStartsBeforeConsent() throws {
    HostedView.setAssistiveClient(true)
    defer { HostedView.setAssistiveClient(false) }
    let session = DeckSession()
    let view = HostedView(DeckWorkspace(session: session).preferredColorScheme(.dark), width: 830, height: 610)
    defer { view.window.close() }
    #expect(view.height() <= 610)
    let names = view.controlNames()
    for side in ["A", "B"] {
      for setting in ["Low", "Mid", "High", "Bass cut"] {
        #expect(names.contains("Deck \(side) \(setting) help"))
      }
    }
    #expect(session.phase == .welcome)
    #expect(session.proposedMix == nil)
  }
}

extension DeckMixTests {
  @Test @MainActor func pickerToFaderToBypass() async throws {
    let backend = testEngine()
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "speaker", name: "Test", kind: .builtInOutput)
    )
    session.select(snapshot.apps[0], for: .a)
    session.select(snapshot.apps[0], for: .b)
    #expect(session.selections[.b] == nil)
    #expect(session.proposedMix?.isPair == false)
    session.select(snapshot.apps[1], for: .b)
    #expect(session.proposedMix != nil)
    await session.startMix()
    #expect(session.phase == .live)
    let a = try #require(await backend.controllers["a"])
    let b = try #require(await backend.controllers["b"])
    for index in 0...200 {
      session.edit { $0.move(to: Float(index) / 200) }
    }
    session.edit { $0[.b].volume = 0.6 }
    for _ in 0..<100 {
      if await backend.deckMix == session.mix { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await backend.deckMix == session.mix)
    #expect(samples(a).last == 0)
    #expect(samples(b).last == 0.3)
    session.edit { $0.move(to: 0.2) }
    await session.stop()
    #expect(session.phase == .welcome)
    #expect(session.mix == nil && session.selections.isEmpty)
    #expect(await backend.controllers.isEmpty)
    #expect(await backend.deckMix == nil)
  }

  @Test @MainActor func partialAttachmentRollsBackAutomatically() async throws {
    let backend = testEngine(failB: true)
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "speaker", name: "Test", kind: .builtInOutput)
    )
    session.select(snapshot.apps[0], for: .a)
    session.select(snapshot.apps[1], for: .b)
    await session.startMix()
    #expect(session.phase == .welcome)
    #expect(session.message != nil)
    #expect(await backend.controllers.isEmpty)
    #expect(await backend.deckMix == nil)
  }

  @Test func lossOfOneRouteRejectsFurtherEditsOnBoth() async throws {
    let engine = testEngine()
    var mix = try pair()
    try await engine.startDecks(mix)
    let b = try #require(await engine.controllers["b"])
    let identity = try #require(player("a", 10).runtimeIdentity)
    await engine.releaseControllers(forRuntimeIdentity: identity)
    mix.move(to: 1)
    await #expect(throws: DeckError.self) { try await engine.updateDecks(mix) }
    #expect(samples(b).last == 0.25)
    _ = await engine.shutdownWithResult()
  }
}

extension DeckMixTests {
  @Test @MainActor func eitherSideCanPlayAloneAtUnity() async throws {
    for side in DeckSide.allCases {
      let backend = testEngine()
      let snapshot = await backend.currentSnapshot()
      let session = DeckSession(
        readyBackend: backend, snapshot: snapshot,
        output: AudioDevice(id: "speaker", name: "Test", kind: .builtInOutput)
      )
      let app = snapshot.apps[side == .a ? 0 : 1]
      session.select(app, for: side)
      #expect(session.soloSide == side)
      var single = try #require(session.proposedMix)
      #expect(single.factor(side) == 1)
      #expect(single.factor(side.other) == 0)
      single.move(to: 0.5)
      #expect(single.factor(side) == 1)
      session.select(nil, for: side)
      #expect(session.proposedMix == nil)
      session.select(app, for: side)
      await session.startMix()
      #expect(session.isLive(side))
      #expect(!session.isLive(side.other))
      #expect(!session.canCrossfade)
      let controllers = await backend.controllers
      #expect(controllers.count == 1)
      let tap = try #require(controllers[app.id])
      #expect(samples(tap).last == 0.5)
      session.edit { $0[side].volume = 0.5 }
      for _ in 0..<100 {
        if await backend.deckMix == session.mix { break }
        try await Task.sleep(for: .milliseconds(5))
      }
      #expect(samples(tap).last == 0.25)
      session.edit {
        $0[side].muted = true; $0[side].bassCut = true
      }
      for _ in 0..<100 {
        if await backend.deckMix == session.mix { break }
        try await Task.sleep(for: .milliseconds(5))
      }
      #expect(samples(tap).last == 0)
      #expect(await backend.equalizerSettingsByAppID[app.id]?.activeGainsDB.first == -12)
      await session.stop()
      #expect(session.phase == .welcome)
      #expect(await backend.controllers.isEmpty)
    }
  }

  @Test func emptyMixCannotBeArmed() {
    #expect(DeckMix(nil, nil, output: "speaker") == nil)
  }
}

extension DeckMixTests {
  @Test @MainActor func switchingFlushesDragAndPreservesSilentEndpoint() async throws {
    let backend = testEngine()
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "speaker", name: "Speaker", kind: .builtInOutput),
      alternatives: [AudioDevice(id: "usb", name: "Interface", kind: .unknown)]
    )
    session.select(snapshot.apps[0], for: .a)
    session.select(snapshot.apps[1], for: .b)
    await session.startMix()
    session.edit {
      $0.move(to: 1)
      $0[.a].bassCut = true
      $0[.b].volume = 0.4
    }
    session.selectOutput("usb")
    #expect(session.phase == .switching)
    #expect(!session.canCrossfade)
    #expect(session.output == "speaker")
    session.edit { $0.move(to: 0) }
    for _ in 0..<200 {
      if session.phase != .switching { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(session.phase == .live)
    #expect(session.output == "usb")
    #expect(session.mix?.position == 1)
    #expect(await backend.deckMix == session.mix)
    #expect(await backend.routeOutputBindingForTesting(runtimeID: "a")?.deviceUID == "usb")
    #expect(await backend.routeOutputBindingForTesting(runtimeID: "b")?.deviceUID == "usb")
    let a = try #require(await backend.controllers["a"])
    let b = try #require(await backend.controllers["b"])
    #expect(samples(a).allSatisfy { $0 == 0 })
    #expect(samples(b).last == 0.2)
    #expect(await backend.equalizerSettingsByAppID["a"]?.activeGainsDB.first == -12)
    await session.stop()
    #expect(await backend.controllers.isEmpty)
  }

  @Test func soloSwitchRejectsMissingOutputAndKeepsMute() async throws {
    let backend = testEngine()
    var mix = try #require(DeckMix(nil, try pair().right, output: "speaker"))
    try await backend.startDecks(mix)
    let original = try #require(await backend.controllers["b"])
    if case .changed = try await backend.switchDeckOutput(mix, to: "missing") {
      Issue.record("Accepted a missing device")
    }
    #expect(await backend.controllers["b"] === original)
    mix[.b].muted = true
    guard case .changed(let moved) = try await backend.switchDeckOutput(mix, to: "usb") else {
      Issue.record("Solo switch failed")
      return
    }
    #expect(moved.sessionID == mix.sessionID)
    #expect(moved.output == "usb" && moved[.b].muted)
    let b = try #require(await backend.controllers["b"])
    #expect(samples(b).allSatisfy { $0 == 0 })
    await #expect(throws: DeckError.self) { try await backend.updateDecks(mix) }
    _ = await backend.shutdownWithResult()
  }

  @Test func failedSecondSwitchRestoresBothRoutes() async throws {
    let backend = testEngine(refuse: { $0.id == "b" && $0.targetDeviceUID == "usb" })
    var mix = try pair()
    mix.move(to: 0.75)
    try await backend.startDecks(mix)
    if case .changed = try await backend.switchDeckOutput(mix, to: "usb") {
      Issue.record("Published a partial switch")
    }
    try await backend.validateDecks(mix)
    #expect(await backend.deckMix == mix)
    let a = try #require(await backend.controllers["a"])
    let b = try #require(await backend.controllers["b"])
    #expect(samples(a).last == 0.125)
    #expect(samples(b).last == 0.375)
    _ = await backend.shutdownWithResult()
  }

  @Test func failedRollbackBlocksControlAndAllowsCleanup() async throws {
    let movedA = OSAllocatedUnfairLock(initialState: false)
    let backend = testEngine(refuse: { app in
      if app.id == "a" && app.targetDeviceUID == "usb" { movedA.withLock { $0 = true } }
      if app.id == "a" && app.targetDeviceUID == "speaker" { return movedA.withLock { $0 } }
      return app.id == "b" && app.targetDeviceUID == "usb"
    })
    let mix = try pair()
    try await backend.startDecks(mix)
    await #expect(throws: DeckError.self) { try await backend.switchDeckOutput(mix, to: "usb") }
    await #expect(throws: DeckError.self) { try await backend.updateDecks(mix) }
    _ = await backend.shutdownWithResult()
    #expect(await backend.controllers.isEmpty)
  }

  @Test @MainActor func stopSupersedesQueuedOutputChange() async throws {
    let backend = testEngine()
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "speaker", name: "Speaker", kind: .builtInOutput),
      alternatives: [AudioDevice(id: "usb", name: "Interface", kind: .unknown)]
    )
    session.select(snapshot.apps[0], for: .a)
    await session.startMix()
    session.selectOutput("usb")
    #expect(session.phase == .switching)
    await session.stop()
    await Task.yield()
    #expect(session.phase == .welcome)
    #expect(session.pendingOutput == nil && session.mix == nil)
    #expect(await backend.controllers.isEmpty)
    #expect(await backend.deckMix == nil)
  }
}

extension DeckMixTests {
  @MainActor private func tvSession(_ backend: WorkspaceAudioControlBackend, solo: Bool = false) async -> DeckSession {
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "tv", name: "Living Room TV", kind: .display)
    )
    if !solo { session.select(snapshot.apps[0], for: .a) }
    session.select(snapshot.apps[1], for: .b)
    await session.startMix()
    return session
  }

  @MainActor private func settle(_ session: DeckSession) async throws {
    for _ in 0..<250 {
      if session.phase != .switching { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Output switch did not settle")
  }

  @Test @MainActor func unpluggedTVFollowsDefaultAndKeepsLastDrag() async throws {
    let devices = OSAllocatedUnfairLock<[AudioObjectID: String]>(initialState: [1: "tv", 2: "speaker", 3: "another"])
    let backend = testEngine(inventory: { devices.withLock { $0 } })
    let session = await tvSession(backend)
    await session.refreshOutputs()
    #expect(session.output == "tv")
    session.edit {
      $0[.a].volume = 0.99
      $0[.a].effects = .init(filter: -0.7, echo: 0.6)
      $0.curve = .sharp
      $0.setMaster(0.5)
      $0[.a].bands = [-0.5, -0.5, -0.5]
      $0[.b].volume = 0.39
      $0.move(to: 0)
    }
    let before = try #require(session.mix)
    devices.withLock { $0[1] = nil }
    await backend.applyDeviceChangePlanForTesting(
      DeviceChangePassPlan(defaultOutputChanged: false, inventoryChanged: true),
      availableDeviceUIDs: ["another", "speaker"])
    for _ in 0..<250 {
      if session.output == "speaker" { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.phase == .live)
    #expect(session.output == "speaker")
    #expect(session.mix?.sessionID == before.sessionID)
    #expect(session.mix?.curve == .sharp)
    #expect(session.mix?.master == 0.5)
    #expect(session.mix?[.a] == before[.a])
    #expect(session.mix?[.b] == before[.b])
    #expect(session.mix?.position == 0)
    #expect(await backend.deckMix == session.mix)
    let b = try #require(await backend.controllers["b"])
    #expect(samples(b).allSatisfy { $0 == 0 })
    #expect(await backend.equalizerSettingsByAppID["a"]?.activeGainsDB == [-0.5, -0.5, -0.5])
    session.edit { $0.move(to: 1) }
    for _ in 0..<100 {
      if await backend.deckMix == session.mix { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(abs((samples(b).last ?? 1) - 0.0975) < 0.00001)
    devices.withLock { $0[1] = "tv" }
    await session.refreshOutputs()
    #expect(session.output == "speaker")
    await session.stop()
  }

  @Test @MainActor func delayedDefaultRestoresSoloMuteAfterRelease() async throws {
    let devices = OSAllocatedUnfairLock<[AudioObjectID: String]>(initialState: [1: "tv"])
    let backend = testEngine(inventory: { devices.withLock { $0 } })
    let session = await tvSession(backend, solo: true)
    session.edit {
      $0[.b].volume = 0.39; $0[.b].muted = true; $0[.b].bassCut = true
    }
    let before = try #require(session.mix)
    devices.withLock { $0 = [:] }
    await backend.releaseControllers(forRuntimeIdentity: try #require(player("b", 11).runtimeIdentity))
    await session.refreshOutputs()
    #expect(session.phase == .lost)
    #expect(session.mix == before)
    #expect(session.devices.isEmpty)
    devices.withLock { $0 = [2: "speaker"] }
    await session.refreshOutputs()
    try await settle(session)
    #expect(session.isLive(.b))
    #expect(session.output == "speaker")
    #expect(session.mix?[.b] == before[.b])
    #expect(session.mix?.position == 1)
    let b = try #require(await backend.controllers["b"])
    #expect(samples(b).allSatisfy { $0 == 0 })
    #expect(await backend.equalizerSettingsByAppID["b"]?.activeGainsDB.first == -12)
    await session.stop()
  }

  @Test @MainActor func failedFallbackKeepsSettingsAndAllowsManualChoice() async throws {
    let devices = OSAllocatedUnfairLock<[AudioObjectID: String]>(initialState: [1: "tv", 2: "speaker", 3: "usb"])
    let backend = testEngine(
      inventory: { devices.withLock { $0 } },
      refuse: {
        $0.id == "b" && $0.targetDeviceUID == "speaker"
      })
    let session = await tvSession(backend)
    session.edit {
      $0[.a].volume = 0.34; $0[.b].bassCut = true; $0.move(to: 0.25)
    }
    let before = try #require(session.mix)
    devices.withLock { $0[1] = nil }
    await session.refreshOutputs()
    try await settle(session)
    #expect(session.phase == .lost)
    #expect(session.retryOutput == "speaker")
    #expect(session.mix == before)
    let first = try #require(await backend.controllers["a"])
    #expect(samples(first).allSatisfy { $0 == 0 })
    await session.refreshOutputs()
    #expect(session.phase == .lost)
    session.selectOutput("usb")
    try await settle(session)
    #expect(session.phase == .live)
    #expect(session.output == "usb")
    #expect(session.mix?[.a] == before[.a])
    #expect(session.mix?[.b] == before[.b])
    #expect(session.mix?.position == 0.25)
    await session.stop()
  }
}
extension DeckMixTests {
  @Test func sharpCurveAndMasterPreserveDeckLevels() async throws {
    let engine = testEngine()
    var mix = try pair()
    mix[.a].volume = 0.8
    mix.move(to: 0.25)
    try await engine.startDecks(mix)
    let a = try #require(await engine.controllers["a"])
    let b = try #require(await engine.controllers["b"])
    #expect(samples(a).last == 0.3)
    #expect(samples(b).last == 0.125)
    mix.curve = .sharp
    mix.setMaster(0.5)
    mix.setMaster(.nan)
    try await engine.updateDecks(mix)
    #expect(abs((samples(a).last ?? 0) - 0.18) < 0.00001)
    #expect(samples(b).last == 0.025)
    #expect(a.settledGainsForTesting().volume == 0.8)
    #expect(b.settledGainsForTesting().volume == 1)
    for step in 0...100 {
      mix.move(to: Float(step) / 100)
      #expect(mix.gain(.a) + mix.gain(.b) == 0.5)
    }
    mix.setMaster(-1)
    try await engine.updateDecks(mix)
    #expect(samples(a).last == 0)
    #expect(samples(b).last == 0)
    _ = await engine.shutdownWithResult()
  }

  @Test func soloEchoFollowsMasterAndMuteClearsTails() async throws {
    let engine = testEngine()
    var mix = try #require(DeckMix(nil, DeckSource(player("b", 11)), output: "speaker"))
    try await engine.startDecks(mix)
    let b = try #require(await engine.controllers["b"])
    mix.setMaster(0.5)
    mix[.b].effects = .init(echo: 1, feedback: 0.75)
    try await engine.updateDecks(mix)
    for _ in 0..<38 { _ = samples(b) }
    #expect(abs((samples(b).last ?? 0) - 0.4125) < 0.00001)
    mix[.b].muted = true
    try await engine.updateDecks(mix)
    #expect(samples(b).last == 0)
    mix[.b].muted = false
    try await engine.updateDecks(mix)
    for _ in 0..<40 {
      #expect(samples(b, level: 0).allSatisfy { $0 == 0 })
    }
    _ = await engine.shutdownWithResult()
  }

  @Test func replacementRestoresFilterAndMasterBeforeOpening() async throws {
    let engine = testEngine()
    var mix = try pair()
    mix.setMaster(0.5)
    mix[.a].effects = .init(filter: 1)
    try await engine.startDecks(mix)
    let oldA = try #require(await engine.controllers["a"])
    #expect(abs(samples(oldA).last ?? 1) < 0.00001)
    guard case .changed(let moved) = try await engine.switchDeckOutput(mix, to: "usb") else {
      Issue.record("Expected a new output")
      return
    }
    let a = try #require(await engine.controllers["a"])
    let b = try #require(await engine.controllers["b"])
    #expect(oldA !== a)
    #expect(abs(samples(a).last ?? 1) < 0.00001)
    #expect(samples(b).last == 0.125)
    var dry = moved
    dry[.a].effects = .init()
    try await engine.updateDecks(dry)
    _ = samples(a)
    #expect(samples(a).last == 0.125)
    _ = await engine.shutdownWithResult()
  }
}
extension DeckMixTests {
  @Test @MainActor func stemsAreOptInAndCarryAcrossReplacement() async throws {
    let backend = testEngine()
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "speaker", name: "Test", kind: .builtInOutput),
      alternatives: [AudioDevice(id: "usb", name: "USB", kind: .unknown)]
    )
    session.select(snapshot.apps[0], for: .a)
    #expect(session.proposedMix?.stemsEnabled == false)
    session.enableStems = true
    await session.startMix()
    let mix = try #require(session.mix)
    #expect(mix.stemsEnabled)
    #expect(mix[.a].stems == .original)
    // No optional library in the ordinary SwiftPM test executable.
    #expect(await backend.deckStemStatuses(mix)[.a]?.state == .unavailable)
    session.edit { $0[.a].stems = .instrumental }
    session.selectOutput("usb")
    try await settle(session)
    #expect(session.output == "usb")
    #expect(session.mix?[.a].stems == .instrumental)
    #expect(await backend.deckMix == session.mix)
    let a = try #require(await backend.controllers["a"])
    #expect(samples(a).allSatisfy { $0 == 0 })
    a.setStemLevels(.solo)
    #expect(samples(a).allSatisfy { $0 == 0 })
    a.setStemLevels(.init(vocals: 0.25, backing: 0.8))
    #expect(samples(a).last == 0.125)
    a.setStemLevels(.original)
    #expect(samples(a).last == 0.5)
    await session.stop()
  }

  @Test func stemPairingCentersBothWaysAndPreservesControls() throws {
    let a = DeckSource(player("a", 10))
    let b = DeckSource(player("b", 11))
    var mix = try #require(DeckMix(a, b, output: "speaker", stemsEnabled: true))
    mix.curve = .sharp
    mix.setMaster(0.65)
    mix[.a].volume = 0.39
    mix[.a].bands[0] = -6
    mix[.b].effects.echo = 0.2
    mix[.b].muted = true
    for side in [DeckSide.b, .a] {
      mix.move(to: side == .b ? 1 : 0)
      var expected = mix
      expected.move(to: 0.5)
      expected[side].stems = .solo
      expected[side.other].stems = .instrumental
      mix.pairStems(vocalsOn: side)
      #expect(mix == expected)
      #expect(mix.factor(.a) == 0.5 && mix.factor(.b) == 0.5)
    }
    for original in [try pair(), try #require(DeckMix(a, nil, output: "speaker", stemsEnabled: true))] {
      var unchanged = original
      unchanged.pairStems(vocalsOn: .b)
      #expect(unchanged == original)
    }
  }

  @Test @MainActor func liveStemPairFitsSmallWindow() async throws {
    let backend = testEngine(players: [
      player("a", 10, bundleID: DeckPlayer.spotify.rawValue),
      player("b", 11, bundleID: DeckPlayer.safari.rawValue),
    ])
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "speaker", name: "Test", kind: .builtInOutput)
    )
    session.select(snapshot.apps[0], for: .a)
    session.select(snapshot.apps[1], for: .b)
    session.enableStems = true
    await session.startMix()
    session.edit { $0.pairStems(vocalsOn: .b) }
    HostedView.setAssistiveClient(true)
    defer { HostedView.setAssistiveClient(false) }
    let view = HostedView(DeckWorkspace(session: session).preferredColorScheme(.dark), width: 830, height: 610)
    defer { view.close() }
    #expect(view.height() <= 610)
    let names = view.controlNames()
    #expect(names.contains("A instrumental + B vocals"))
    #expect(names.contains("A vocals + B instrumental"))
    #expect(names.contains("Deck A EQ presets"))
    #expect(names.contains("Track info"))
    #expect(names.contains("Deck A play or pause"))
    #expect(names.contains("Deck B playlists"))
    #expect(names.contains("Extensions"))
    try view.perform("accessibilityPerformPress", on: "Deck A timeline")
    try view.perform("accessibilityPerformPress", on: "Deck B timeline")
    #expect(view.height() <= 610)
    let target = try #require(DeckTarget(session, .a))
    #expect(target.service == .spotify)
    await #expect(throws: DeckError.self) {
      try await target.position(session: session, side: .b)
    }
    let browser = try #require(DeckTarget(session, .b))
    #expect(browser.service == .youtube)
    await #expect(throws: DeckError.self) {
      try await browser.queue(session: session, side: .b)
    }
    let sample = try #require(DeckPosition("spotify:track:0123456789abcdefghijAB|500|30000|1", player: .spotify))
    await #expect(throws: DeckError.self) {
      try await target.perform(.seek(sample.seek(fraction: 0.5)), session: session, side: .b)
    }
    if let path = ProcessInfo.processInfo.environment["DECKS_QA_OUTPUT"] {
      let content = try #require(view.window.contentView)
      let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
      content.cacheDisplay(in: content.bounds, to: bitmap)
      let data = try #require(bitmap.representation(using: .png, properties: [:]))
      try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("paired.png"))
    }
    await session.stop()
    #expect(DeckTarget(session, .a) == nil)
    await #expect(throws: DeckError.self) {
      try await target.perform(.toggle, session: session, side: .a)
    }
  }

  @Test @MainActor func stemViewFitsSmallWindow() throws {
    HostedView.setAssistiveClient(true)
    defer { HostedView.setAssistiveClient(false) }
    let session = DeckSession()
    session.enableStems = true
    let view = HostedView(DeckWorkspace(session: session).preferredColorScheme(.dark), width: 830, height: 610)
    defer { view.close() }
    #expect(view.height() <= 610)
    let names = view.controlNames()
    for side in ["A", "B"] {
      #expect(names.contains("Deck \(side) instrumental"))
      #expect(names.contains("Deck \(side) vocals only"))
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["DECKS_STEM_TEST_CONTENTS"] != nil))
  func liveStemPairSwapsIndependentTapOutputs() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DECKS_STEM_TEST_CONTENTS"])
    let module = try #require(DeckStemModule(contents: URL(fileURLWithPath: path)))
    let backend = testEngine()
    var mix = try #require(DeckMix(DeckSource(player("a", 10)), DeckSource(player("b", 11)), output: "speaker", stemsEnabled: true))
    mix.move(to: 1)
    try await backend.startDecks(mix)
    let a = try #require(await backend.controllers["a"])
    let b = try #require(await backend.controllers["b"])
    a.installDeckStems(.original, module: module)
    b.installDeckStems(.original, module: module)
    // DC is backing, so it must pass only on the instrumental deck.
    for side in [DeckSide.b, .a] {
      mix.pairStems(vocalsOn: side)
      try await backend.updateDecks(mix)
      var matched = 0
      for _ in 0..<20 {
        let left = try #require(samples(a, level: 0.25).last)
        let right = try #require(samples(b, level: 0.4).last)
        let vocal = side == .b ? right : left
        let bed = side == .b ? left : right
        if abs(vocal) < 0.01 && abs(bed - (side == .b ? 0.125 : 0.2)) < 0.01 { matched += 1 }
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(matched >= 10)
    }
    mix[.a].stems = .original
    try await backend.updateDecks(mix)
    #expect(samples(a, level: 0.25).last == 0.125)
    #expect(mix[.b].stems == .instrumental)
    _ = await backend.shutdownWithResult()
  }

  // Run with DECKS_STEM_TEST_CONTENTS pointing to a local research bundle's
  // Contents directory. No audio device, running player or capture required.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["DECKS_STEM_TEST_CONTENTS"] != nil))
  func localStemModuleDrivesTheProductionTap() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DECKS_STEM_TEST_CONTENTS"])
    let module = try #require(DeckStemModule(contents: URL(fileURLWithPath: path)))
    let backend = testEngine()
    var mix = try #require(DeckMix(DeckSource(player("a", 10)), nil, output: "speaker", stemsEnabled: true))
    try await backend.startDecks(mix)
    let a = try #require(await backend.controllers["a"])
    a.installDeckStems(.original, module: module)
    #expect(samples(a).allSatisfy { $0 == 0 })
    for _ in 0..<12 {
      try await Task.sleep(for: .milliseconds(20))
      _ = samples(a)
    }
    #expect(samples(a).last == 0.5)
    mix[.a].stems = DeckStemLevels(vocals: 0, backing: 0)
    try await backend.updateDecks(mix)
    var suppressed = 0
    for _ in 0..<20 {
      try await Task.sleep(for: .milliseconds(20))
      let output = samples(a)
      #expect(output.allSatisfy { $0.isFinite })
      if abs(output.last ?? 1) < 0.0001 { suppressed += 1 }
    }
    #expect(suppressed > 10)
    mix[.a].stems = .instrumental
    mix[.a].muted = true
    try await backend.updateDecks(mix)
    #expect(samples(a).last == 0)
    #expect(samples(a).allSatisfy { $0 == 0 })
    mix[.a].muted = false
    mix[.a].stems = .original
    try await backend.updateDecks(mix)
    for _ in 0..<6 {
      try await Task.sleep(for: .milliseconds(20))
      #expect(samples(a, level: 0).allSatisfy { $0 == 0 })
    }
    _ = await backend.shutdownWithResult()
  }
}
extension DeckMixTests {
  @Test @MainActor func deckVisualsFollowBothLiveTapsAndStopOnBypass() async throws {
    let backend = testEngine()
    let snapshot = await backend.currentSnapshot()
    let session = DeckSession(
      readyBackend: backend, snapshot: snapshot,
      output: AudioDevice(id: "speaker", name: "Test", kind: .builtInOutput))
    session.select(snapshot.apps[0], for: .a)
    session.select(snapshot.apps[1], for: .b)
    await session.startMix()
    session.edit { $0.move(to: 0) }
    let a = try #require(await backend.controllers["a"])
    let b = try #require(await backend.controllers["b"])
    for _ in 0..<60 {
      _ = samples(a, level: 0.2)
      _ = samples(b, level: 0.8)
      try await Task.sleep(for: .milliseconds(10))
      if session.visuals[.a]?.waveform.last == 0.2 && session.visuals[.b]?.waveform.last == 0.8 { break }
    }
    #expect(session.visuals[.a]?.waveform.last == 0.2)
    #expect(session.visuals[.b]?.waveform.last == 0.8)
    #expect(samples(b).last == 0)
    await session.stop()
    #expect(session.visuals.isEmpty)
    #expect(!session.showTrackInfo)
  }
}
