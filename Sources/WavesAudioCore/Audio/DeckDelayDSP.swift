/// One fixed 375 ms delay per channel. Storage is allocated once during
/// route installation. Reset invalidates history without clearing the ring.
struct DeckDelayDSP {
  private var ring: [Float]
  private var index = 0
  private var primed = false

  init(rate: Double) {
    ring = Array(repeating: 0, count: Int((rate * 0.375).rounded()))
  }

  mutating func reset() {
    index = 0
    primed = false
  }

  mutating func process(_ input: Double, _ p: DeckEffectsTarget) -> Double {
    guard p.echo > 0 else {
      reset()
      return input
    }
    let delayed = primed ? Double(ring[index]) : 0
    ring[index] = Float(input + p.feedback * delayed)
    index += 1
    if index == ring.count {
      index = 0
      primed = true
    }
    return input + 0.65 * p.echo * delayed
  }
}
