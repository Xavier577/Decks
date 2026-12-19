import Foundation
import Testing
import WavesAudioCore

@Suite struct DeckFilterTests {
  private func plan(_ rate: Double = 48_000, planar: Bool = false) throws -> AudioFormatPlan {
    try #require(
      AudioFormatPlan(
        sampleFormat: .float32, sampleRate: rate, channelCount: 2,
        isInterleaved: !planar, bytesPerSample: 4, bytesPerFrame: planar ? 4 : 8
      ))
  }

  private func render(
    _ processor: DeckEffectsDSP, _ input: [Float], block: Int = 256,
    width: Int = 1, offset: Int = 0
  ) -> [Float] {
    var result = input
    result.withUnsafeMutableBytes { data in
      let bytes = block * width * MemoryLayout<Float>.stride
      for start in stride(from: 0, to: data.count, by: bytes) {
        processor.process(
          data.baseAddress!.advanced(by: start), byteCount: min(bytes, data.count - start),
          format: .float32, bufferChannelCount: width, channelOffset: offset
        )
      }
    }
    return result
  }

  @Test func sweepRejectsTheCorrectBandAndReturnsToDry() throws {
    for rate in [44_100.0, 48_000, 96_000] {
      let format = try plan(rate, planar: true)
      let dsp = DeckEffectsDSP(format: format, settings: .init())
      func tone(_ hz: Double) -> [Float] {
        (0..<4096).map { Float(0.5 * sin(2 * .pi * hz * Double($0) / rate)) }
      }
      let low = tone(40)
      let high = tone(14_000)
      #expect(render(dsp, low) == low)
      dsp.setTarget(.init(.init(filter: -1), format: format))
      let bass = render(dsp, low, block: 64)
      let treble = render(dsp, high, block: 64, offset: 1)
      #expect(bass.suffix(2048).map(abs).max()! > 0.4)
      #expect(treble.suffix(2048).map(abs).max()! < 0.001)
      dsp.setTarget(.init(.init(filter: 1), format: format))
      let cut = render(dsp, low, block: 1024)
      let pass = render(dsp, high, block: 1024, offset: 1)
      #expect(cut.suffix(2048).map(abs).max()! < 0.001)
      #expect(pass.suffix(2048).map(abs).max()! > 0.35)
      dsp.setTarget(.init(.init(), format: format))
      #expect(render(dsp, low).suffix(2048) == low.suffix(2048))
    }
  }

  @Test func rapidCrossingsStayFiniteAndResetClearsHistory() throws {
    for rate in [8000.0, 44_100, 48_000, 96_000, 384_000] {
      let format = try plan(rate)
      let dsp = DeckEffectsDSP(format: format, settings: .init())
      var impulse = [Float](repeating: 0, count: 128)
      impulse[0] = 1
      impulse[2] = .nan
      impulse[4] = .infinity
      impulse[6] = -.greatestFiniteMagnitude
      for step in 0..<120 {
        let position: Float = [-1, 0, 1, 0, -1, 1][step % 6]
        let settings = DeckEffectsSettings(filter: position, echo: 1, feedback: 1)
        dsp.setTarget(.init(settings, format: format))
        let output = render(dsp, impulse, width: 2)
        #expect(output.allSatisfy { $0.isFinite && abs($0) <= 1 })
        #expect(stride(from: 1, to: 128, by: 2).allSatisfy { output[$0] == 0 })
      }
      dsp.reset()
      let silence = [Float](repeating: 0, count: 2048)
      #expect(render(dsp, silence, width: 2) == silence)
    }
  }

  @Test func echoSpacingDecayChannelIsolationAndReset() throws {
    for rate in [44_100.0, 48_000, 96_000] {
      let format = try plan(rate)
      let settings = DeckEffectsSettings(echo: 1, feedback: 0.5)
      let dsp = DeckEffectsDSP(format: format, settings: settings)
      let period = 2 * Int((0.375 * rate).rounded())
      var input = [Float](repeating: 0, count: 3 * period + 2)
      input[0] = 1
      let output = render(dsp, input, width: 2)
      #expect(output[0] == 1)
      #expect(output[period] == 0.65)
      #expect(output[2 * period] == 0.325)
      #expect(output[3 * period] == 0.1625)
      #expect(output.filter { $0 != 0 }.count == 4)
      dsp.reset()
      let silence = [Float](repeating: 0, count: period + 2)
      #expect(render(dsp, silence, width: 2) == silence)
      _ = render(dsp, input, width: 2)
      dsp.setTarget(.init(.init(), format: format))
      _ = render(dsp, silence, width: 2)
      dsp.setTarget(.init(settings, format: format))
      #expect(render(dsp, silence, width: 2) == silence)
    }
  }

  @Test func peakGainAttacksImmediatelyThenReleases() throws {
    let dsp = DeckEffectsDSP(format: try plan(planar: true), settings: .init())
    let output = render(dsp, [2] + [Float](repeating: 0.5, count: 4800))
    #expect(output.first == 1)
    #expect(output[1] < 0.251)
    #expect(output.last! > 0.4 && output.last! < 0.5)
    #expect(zip(output.dropFirst(), output.dropFirst(2)).allSatisfy { $0 <= $1 })
    dsp.reset()
    #expect(render(dsp, [0.5, -1, .nan, .infinity]) == [0.5, -1, 0, 0])
  }

  @Test func flatIntegerPathPreservesBothRailsAndLowBits() throws {
    let dsp = DeckEffectsDSP(format: try plan(), settings: .init())
    func check<T: FixedWidthInteger>(_ type: T.Type, _ format: TapSampleFormat) {
      let samples: [T] = [.min, .max, .max - 1, .min + 1, 1, 0]
      var output = samples
      output.withUnsafeMutableBytes { data in
        dsp.process(data.baseAddress!, byteCount: data.count, format: format, bufferChannelCount: 2)
      }
      #expect(samples == output)
    }
    check(Int16.self, .int16)
    check(Int32.self, .int32)
  }
}
