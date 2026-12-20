import AudioToolbox
import Foundation
import WavesAudioCore

struct DeckStemLevels: Equatable, Sendable {
  var vocals: Float = 1
  var backing: Float = 1
  static let original = DeckStemLevels()
  static let instrumental = DeckStemLevels(vocals: 0)
  static let solo = DeckStemLevels(backing: 0)
}

struct DeckStemStatus: Equatable, Sendable {
  enum State { case unavailable, priming, ready, fallback, failed }
  let state: State
  var misses: UInt64 = 0
  var canSeparate: Bool { state != .failed && state != .unavailable }
}

// The optional module lives only in local research bundles. Resolve every
// symbol before arming the tap and keep the library resident for the workers.
final class DeckStemModule: Sendable {
  typealias Create = @convention(c) (UnsafePointer<CChar>, Int32) -> OpaquePointer?
  typealias Action = @convention(c) (OpaquePointer) -> Void
  typealias Status = @convention(c) (OpaquePointer) -> Int32
  typealias Misses = @convention(c) (OpaquePointer) -> UInt64
  typealias Render =
    @convention(c) (
      OpaquePointer, UnsafePointer<Float>, UnsafePointer<Float>, UnsafeMutablePointer<Float>,
      UnsafeMutablePointer<Float>, Int32, Int32, Float, Float
    ) -> Void

  static let bundled: DeckStemModule? = {
    guard Bundle.main.object(forInfoDictionaryKey: "LocalDeckMixer") as? Bool == true else { return nil }
    return DeckStemModule(contents: Bundle.main.bundleURL.appendingPathComponent("Contents"))
  }()

  let create: Create
  let close: Action
  let reset: Action
  let status: Status
  let misses: Misses
  let render: Render
  let model: String

  init?(contents: URL) {
    model = contents.appendingPathComponent("Resources/vocals.onnx").path
    let path = contents.appendingPathComponent("Frameworks/DecksStems.dylib").path
    guard FileManager.default.isReadableFile(atPath: model), let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
    guard let make = dlsym(library, "decksCreate"), let stop = dlsym(library, "decksClose"),
      let clear = dlsym(library, "decksReset"), let read = dlsym(library, "decksStatus"),
      let count = dlsym(library, "decksMisses"), let process = dlsym(library, "decksRender")
    else {
      dlclose(library)
      return nil
    }
    create = unsafeBitCast(make, to: Create.self)
    close = unsafeBitCast(stop, to: Action.self)
    reset = unsafeBitCast(clear, to: Action.self)
    status = unsafeBitCast(read, to: Status.self)
    misses = unsafeBitCast(count, to: Misses.self)
    render = unsafeBitCast(process, to: Render.self)
  }
}

// Only the callback queue may render/reset. Monitoring reads native atomics.
final class DeckStemProcessor: @unchecked Sendable {
  private let module: DeckStemModule
  private let handle: OpaquePointer
  private let interleaved: Bool

  init?(module: DeckStemModule, format: AudioFormatPlan) {
    guard format.sampleFormat == .float32, format.channelCount == 2,
      format.sampleRate == 44_100 || format.sampleRate == 48_000,
      let handle = module.model.withCString({ module.create($0, Int32(format.sampleRate)) })
    else { return nil }
    self.module = module
    self.handle = handle
    self.interleaved = format.isInterleaved
  }

  deinit { module.close(handle) }

  var status: DeckStemStatus {
    let state: DeckStemStatus.State =
      switch module.status(handle) {
      case 0: .priming
      case 1: .ready
      case 2: .fallback
      default: .failed
      }
    return DeckStemStatus(state: state, misses: module.misses(handle))
  }

  func reset() { module.reset(handle) }

  // Geometry has already been checked against the tap layout, including the
  // aggregate's input offset. Process stereo together even for planar buffers.
  func render(
    input: UnsafeMutableAudioBufferListPointer, offset: Int, output: UnsafeMutableAudioBufferListPointer,
    frames: Int, levels: DeckStemLevels
  ) -> Bool {
    guard frames > 0,
      let left = input[offset].mData?.assumingMemoryBound(to: Float.self),
      let outLeft = output[0].mData?.assumingMemoryBound(to: Float.self)
    else { return false }
    let right = interleaved ? left + 1 : input[offset + 1].mData?.assumingMemoryBound(to: Float.self)
    let outRight = interleaved ? outLeft + 1 : output[1].mData?.assumingMemoryBound(to: Float.self)
    guard let right, let outRight else { return false }
    module.render(handle, left, right, outLeft, outRight, interleaved ? 2 : 1, Int32(frames), levels.vocals, levels.backing)
    return true
  }
}

extension WorkspaceAudioControlBackend {
  func deckStemStatuses(_ mix: DeckMix) -> [DeckSide: DeckStemStatus] {
    var result: [DeckSide: DeckStemStatus] = [:]
    for side in DeckSide.allCases {
      guard let source = mix.source(side),
        let app = snapshot.apps.first(where: { $0.logicalID == source.id })
      else { continue }
      result[side] = controllers[app.id]?.stemStatus ?? DeckStemStatus(state: .unavailable)
    }
    return result
  }
}
