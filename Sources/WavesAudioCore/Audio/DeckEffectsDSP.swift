import Foundation

/// Construct once off the audio queue, then transfer exclusive ownership to
/// one controller's serial callback queue. No concurrent calls are supported.
public final class DeckEffectsDSP: @unchecked Sendable {
  private final class Channel {
    var filter = DeckFilterDSP()
    var delay: DeckDelayDSP
    var current: DeckEffectsTarget
    var remaining = 0
    var gain = 1.0
    let release: Double

    init(rate: Double, target: DeckEffectsTarget) {
      current = target
      delay = DeckDelayDSP(rate: rate)
      release = 1 - exp(-1 / (rate * 0.08))
    }

    func reset(to target: DeckEffectsTarget) {
      filter = DeckFilterDSP()
      delay.reset()
      current = target
      remaining = 0
      gain = 1
    }

    func process(_ sample: Double, target: DeckEffectsTarget) -> Double {
      if remaining > 0 {
        current.advance(to: target, remaining: remaining)
        remaining -= 1
      }
      // Bound even malformed float input before it can enter a feedback loop.
      let x = sample.isFinite ? max(-16, min(16, sample)) : 0
      let wet = delay.process(filter.process(x, current), current)
      // Instant attack, 80 ms release, before deck volume and crossfade.
      // Independent render clocks preclude a limiter on the macOS sum here.
      gain += (1 - gain) * release
      if gain > 0.999999 { gain = 1 }
      if abs(wet) * gain > 1 { gain = 1 / abs(wet) }
      return max(-1, min(1, wet * gain))
    }
  }

  private let channels: [Channel]
  private let rampFrames: Int
  private var target: DeckEffectsTarget

  public init(format: AudioFormatPlan, settings: DeckEffectsSettings) {
    let initial = DeckEffectsTarget(settings, format: format)
    target = initial
    rampFrames = Int((format.sampleRate * 0.015).rounded())
    channels = (0..<format.channelCount).map { _ in Channel(rate: format.sampleRate, target: initial) }
  }

  public func setTarget(_ next: DeckEffectsTarget) {
    target = next
    for channel in channels { channel.remaining = rampFrames }
  }

  public func reset() {
    for channel in channels { channel.reset(to: target) }
  }

  public func process(
    _ data: UnsafeMutableRawPointer, byteCount: Int, format: TapSampleFormat,
    bufferChannelCount: Int, channelOffset: Int = 0
  ) {
    guard byteCount > 0, bufferChannelCount > 0, channelOffset >= 0,
      channelOffset <= channels.count - bufferChannelCount
    else { return }

    switch format {
    case .float32:
      let samples = data.assumingMemoryBound(to: Float.self)
      render(byteCount / 4, bufferChannelCount, channelOffset) {
        Double(samples[$0])
      } write: {
        samples[$0] = Float($1)
      }
    case .int16:
      let samples = data.assumingMemoryBound(to: Int16.self)
      render(byteCount / 2, bufferChannelCount, channelOffset) {
        Double(samples[$0]) / 32768
      } write: {
        samples[$0] = Int16(clamping: Int(($1 * 32768).rounded()))
      }
    case .int32:
      let samples = data.assumingMemoryBound(to: Int32.self)
      render(byteCount / 4, bufferChannelCount, channelOffset) {
        Double(samples[$0]) / 2147483648
      } write: {
        samples[$0] = Int32(clamping: Int(($1 * 2147483648).rounded()))
      }
    case .unknown:
      return
    }
  }

  private func render(
    _ count: Int, _ width: Int, _ offset: Int,
    read: (Int) -> Double, write: (Int, Double) -> Void
  ) {
    for index in 0..<width {
      let channel = channels[offset + index]
      var i = index
      while i < count {
        write(i, channel.process(read(i), target: target))
        i += width
      }
    }
  }
}
