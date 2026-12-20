import Accelerate
import AudioToolbox
import Foundation
import WavesAudioCore
import WavesRealtimeSupport

struct DeckVisuals: Sendable, Equatable {
  var waveform: [Float] = []
  var spectrum: [Float] = []
  var bpm: Int?
}

// One producer on the tap queue and one DeckAnalyzer consumer. The native
// ring drops on overflow. Never wait for a view or schedule work from render.
final class DeckSampleBuffer: @unchecked Sendable {
  private let handle: OpaquePointer
  private let kind: UInt32
  private let format: AudioFormatPlan

  init?(_ format: AudioFormatPlan) {
    guard let handle = DeckSamplesCreate() else { return nil }
    self.handle = handle
    self.format = format
    kind = format.sampleFormat == .int16 ? 16 : (format.sampleFormat == .int32 ? 32 : 0)
  }

  deinit { DeckSamplesDestroy(handle) }

  func push(_ input: UnsafeMutableAudioBufferListPointer, offset: Int, frames: Int) {
    guard frames > 0, format.sampleFormat != .unknown, let left = input[offset].mData else { return }
    var right = left
    if format.channelCount > 1 {
      if format.isInterleaved {
        right = left.advanced(by: format.bytesPerSample)
      } else {
        guard let plane = input[offset + 1].mData else { return }
        right = plane
      }
    }
    DeckSamplesPush(handle, left, right, UInt32(format.isInterleaved ? format.channelCount : 1), UInt32(frames), kind)
  }

  fileprivate func take(into audio: inout [Float], gap: inout Bool) -> Int {
    let frames = UInt32(audio.count / 2)
    return Int(DeckSamplesTake(handle, &audio, frames, &gap))
  }
}

// The FFT and onset history belong to a separate actor per tap. A route
// replacement cannot reuse samples from the previous player or sample rate.
actor DeckAnalyzer {
  nonisolated let buffer: DeckSampleBuffer
  private let rate: Double
  private var input = [Float](repeating: 0, count: 65536)
  private var last = ContinuousClock.now
  private var tempo = DeckTempo()
  private var phase = 0.0
  private var energy: Float = 0
  private var peak: Float = 0
  private var bucket = 0
  private var bucketPeak: Float = 0
  private var visuals = DeckVisuals()
  private let size = 2048
  private var left = [Float](repeating: 0, count: 2048)
  private var right = [Float](repeating: 0, count: 2048)
  private var cursor = 0
  private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 2048, isHalfWindow: false)
  private let fft = vDSP.FFT<DSPSplitComplex>(log2n: 11, radix: .radix2, ofType: DSPSplitComplex.self)

  init?(_ format: AudioFormatPlan) {
    guard let buffer = DeckSampleBuffer(format) else { return nil }
    self.buffer = buffer
    rate = format.sampleRate
  }

  func reset() {
    tempo = DeckTempo()
    phase = 0
    energy = 0
    peak = 0
    bucket = 0
    bucketPeak = 0
    visuals = DeckVisuals()
    left = .init(repeating: 0, count: size)
    right = left
    cursor = 0
  }

  func read() -> DeckVisuals {
    var gap = false
    let count = buffer.take(into: &input, gap: &gap)
    let now = ContinuousClock.now
    if gap || now - last > .milliseconds(300) {
      reset()
      last = now
    }
    guard count > 0 else { return visuals }
    last = now
    for i in 0..<count {
      let a = input[2 * i]
      let b = input[2 * i + 1]
      left[cursor] = a
      right[cursor] = b
      cursor = (cursor + 1) % size
      peak = max(peak, abs(a), abs(b))
      energy += a * a + b * b
      phase += 100
      if phase >= rate {
        phase -= rate
        tempo.append(sqrt(energy * Float(50 / rate)))
        energy = 0
        bucketPeak = max(bucketPeak, peak)
        peak = 0
        bucket += 1
        if bucket == 2 {
          visuals.waveform.append(bucketPeak)
          bucketPeak = 0
          bucket = 0
        }
      }
    }
    if visuals.waveform.count > 160 { visuals.waveform.removeFirst(visuals.waveform.count - 160) }
    visuals.bpm = tempo.bpm
    visuals.spectrum = spectrum()
    return visuals
  }

  private func spectrum() -> [Float] {
    guard let fft else { return [] }
    var power = [Float](repeating: 0, count: size / 2)
    for samples in [left, right] {
      var real = [Float](repeating: 0, count: size / 2)
      var imaginary = real
      for i in 0..<size / 2 {
        real[i] = samples[(cursor + 2 * i) % size] * window[2 * i]
        imaginary[i] = samples[(cursor + 2 * i + 1) % size] * window[2 * i + 1]
      }
      var re = real, im = imaginary
      real.withUnsafeMutableBufferPointer { r in
        imaginary.withUnsafeMutableBufferPointer { j in
          re.withUnsafeMutableBufferPointer { outR in
            im.withUnsafeMutableBufferPointer { outJ in
              let source = DSPSplitComplex(realp: r.baseAddress!, imagp: j.baseAddress!)
              var result = DSPSplitComplex(realp: outR.baseAddress!, imagp: outJ.baseAddress!)
              fft.forward(input: source, output: &result)
            }
          }
        }
      }
      for i in 1..<power.count { power[i] += re[i] * re[i] + im[i] * im[i] }
    }
    let top = min(18_000, rate / 2)
    var levels = [Float](repeating: 0, count: 32)
    for i in 1..<power.count {
      let hz = Double(i) * rate / Double(size)
      if hz > top { break }
      let band = min(31, max(0, Int(log(hz / 40) / log(top / 40) * 32)))
      levels[band] = max(levels[band], power[i])
    }
    return levels.map { min(1, max(0, 1 + 10 * log10(max(1e-12, $0 / Float(size * size / 2))) / 66)) }
  }
}

// Compare positive changes in loudness at 10 ms intervals. Reject sustained
// tones, silence and weak periodicity rather than displaying a default BPM.
struct DeckTempo {
  private var onsets: [Float] = []
  private var last: Float = 0
  private var silent = 0
  private var tick = 0
  private(set) var bpm: Int?

  mutating func append(_ rms: Float) {
    silent = rms < 0.0001 ? silent + 1 : 0
    if silent >= 100 {
      if silent == 100 { onsets.removeAll(keepingCapacity: true); bpm = nil }
      last = 0
      return
    }
    let level = log1p(100 * rms)
    onsets.append(max(0, level - last))
    last = level
    tick += 1
    guard tick % 50 == 0, onsets.count >= 400 else { return }
    if onsets.count > 1200 { onsets.removeFirst(onsets.count - 1200) }
    bpm = estimate()
  }

  private func estimate() -> Int? {
    let n = onsets.count
    let maximum = onsets.max() ?? 0
    guard maximum > 0.08, onsets.filter({ $0 > maximum * 0.25 }).count >= 4 else { return nil }
    var smooth = [Float](repeating: 0, count: n)
    for i in 1..<(n - 1) { smooth[i] = onsets[i - 1] + 2 * onsets[i] + onsets[i + 1] }
    let mean = smooth.reduce(0, +) / Float(n)
    for i in smooth.indices { smooth[i] -= mean }
    var scores = [Float](repeating: 0, count: 95)
    for lag in 30...94 {
      var xy: Float = 0, xx: Float = 0, yy: Float = 0
      for i in lag..<n {
        let x = smooth[i], y = smooth[i - lag]
        xy += x * y
        xx += x * x
        yy += y * y
      }
      scores[lag] = xy / max(1e-8, sqrt(xx * yy))
    }
    guard let best = scores.max(), best > 0.32,
      let k = (31...93).first(where: {
        scores[$0] >= best * 0.88 && scores[$0] >= scores[$0 - 1] && scores[$0] > scores[$0 + 1]
      })
    else { return nil }
    let delta = (scores[k + 1] - scores[k - 1]) / max(1e-6, 2 * (2 * scores[k] - scores[k - 1] - scores[k + 1]))
    return Int((6000 / (Float(k) + delta)).rounded())
  }
}

extension WorkspaceAudioControlBackend {
  func deckAnalyzers(_ mix: DeckMix) -> [DeckSide: DeckAnalyzer] {
    guard deckMix?.sessionID == mix.sessionID else { return [:] }
    var result: [DeckSide: DeckAnalyzer] = [:]
    for side in DeckSide.allCases {
      guard let source = mix.source(side), let app = snapshot.apps.first(where: { DeckSource($0) == source }) else { continue }
      result[side] = controllers[app.id]?.deckAnalyzer
    }
    return result
  }
}
