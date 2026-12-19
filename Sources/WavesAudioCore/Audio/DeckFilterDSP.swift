import Foundation

/// Control values are converted to stable coefficients away from the render queue.
public struct DeckEffectsSettings: Equatable, Sendable {
  public var filter: Float
  public var echo: Float
  public var feedback: Float

  public init(filter: Float = 0, echo: Float = 0, feedback: Float = 0.4) {
    self.filter = filter
    self.echo = echo
    self.feedback = feedback
  }
}

public struct DeckEffectsTarget: Sendable {
  var lowPole: Double
  var highPole: Double
  var lowMix: Double
  var highMix: Double
  var echo: Double
  var feedback: Double

  public init(_ settings: DeckEffectsSettings, format: AudioFormatPlan) {
    let rate = format.sampleRate
    let x = settings.filter.isFinite ? Double(max(-1, min(1, settings.filter))) : 0
    // Prewarped one-pole sections. Keep both poles strictly inside the unit circle.
    func pole(_ hz: Double) -> Double {
      let g = tan(.pi * min(hz / rate, 0.45))
      return g / (1 + g)
    }
    let top = min(18_000, rate * 0.45)
    lowPole = pole(top * pow(120 / top, max(0, -x)))
    highPole = pole(25 * pow(min(8000, top) / 25, max(0, x)))
    // A small dry zone makes the center easy to find. Fade into the sweep.
    lowMix = min(1, max(0, (-x - 0.02) / 0.1))
    highMix = min(1, max(0, (x - 0.02) / 0.1))
    echo = settings.echo.isFinite ? Double(max(0, min(1, settings.echo))) : 0
    feedback = settings.feedback.isFinite ? Double(max(0, min(0.75, settings.feedback))) : 0
  }

  mutating func advance(to target: Self, remaining: Int) {
    guard remaining > 1 else {
      self = target
      return
    }
    let step = 1 / Double(remaining)
    lowPole += (target.lowPole - lowPole) * step
    highPole += (target.highPole - highPole) * step
    lowMix += (target.lowMix - lowMix) * step
    highMix += (target.highMix - highMix) * step
    echo += (target.echo - echo) * step
    feedback += (target.feedback - feedback) * step
  }
}

struct DeckFilterDSP {
  private var low1 = 0.0
  private var low2 = 0.0
  private var high1 = 0.0
  private var high2 = 0.0

  private static func lowPass(_ x: Double, _ coefficient: Double, _ state: inout Double) -> Double {
    let step = coefficient * (x - state)
    let output = state + step
    state = output + step
    return output
  }

  // Two cascaded sections per direction. Independent histories let a fast
  // reversal blend the two responses without reinterpreting a pole's state.
  mutating func process(_ x: Double, _ p: DeckEffectsTarget) -> Double {
    var result = x
    if p.lowMix > 0 {
      let first = Self.lowPass(x, p.lowPole, &low1)
      result += p.lowMix * (Self.lowPass(first, p.lowPole, &low2) - x)
    } else {
      low1 = 0
      low2 = 0
    }
    if p.highMix > 0 {
      let first = x - Self.lowPass(x, p.highPole, &high1)
      result += p.highMix * (first - Self.lowPass(first, p.highPole, &high2) - x)
    } else {
      high1 = 0
      high2 = 0
    }
    return result
  }
}
