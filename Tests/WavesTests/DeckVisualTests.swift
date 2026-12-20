import AppKit
import AudioToolbox
import Foundation
import Testing
import WavesAudioCore
@testable import Waves

@Suite struct DeckVisualTests {
  private func analyzer(_ rate: Double, planar: Bool = false) throws -> DeckAnalyzer {
    let format = try #require(
      AudioFormatPlan(
        sampleFormat: .float32, sampleRate: rate, channelCount: 2,
        isInterleaved: !planar, bytesPerSample: 4, bytesPerFrame: planar ? 4 : 8))
    return try #require(DeckAnalyzer(format))
  }

  private func push(_ samples: [Float], to analyzer: DeckAnalyzer, planar: Bool = false) {
    let list = AudioBufferList.allocate(maximumBuffers: planar ? 2 : 1)
    defer { free(list.unsafeMutablePointer) }
    samples.withUnsafeBytes { data in
      for i in 0..<list.count {
        let bytes = data.count / list.count
        list[i] = AudioBuffer(
          mNumberChannels: planar ? 1 : 2, mDataByteSize: UInt32(bytes),
          mData: UnsafeMutableRawPointer(mutating: data.baseAddress!.advanced(by: i * bytes)))
      }
      analyzer.buffer.push(list, offset: 0, frames: samples.count / 2)
    }
  }

  @Test func stereoSpectrumMatchesKnownTonesAndDropsStaleData() async throws {
    for planar in [false, true] {
      let rate = planar ? 44100.0 : 48000.0
      let engine = try analyzer(rate, planar: planar)
      for hz in [120.0, 1000, 8000] {
        let wave = (0..<4096).map { Float(0.8 * sin(2 * .pi * hz * Double($0) / rate)) }
        let audio = planar ? wave + wave.map { -$0 } : wave.flatMap { [$0, -$0] }
        push(audio, to: engine, planar: planar)
        let read = await engine.read()
        let maxBand = try #require(read.spectrum.max())
        let index = try #require(read.spectrum.firstIndex(of: maxBand))
        #expect(maxBand > 0.85)
        #expect(abs(index - Int(log(hz / 40) / log(450.0) * 32)) <= 1)
        #expect(abs((read.waveform.last ?? 0) - (wave.map(abs).max() ?? 0)) < 0.01)
        #expect(read.bpm == nil)
      }
      push([Float](repeating: 1, count: 70000), to: engine, planar: planar)
      #expect(await engine.read() == DeckVisuals())
      push([Float](repeating: .nan, count: 8192), to: engine, planar: planar)
      let silent = await engine.read()
      #expect(silent.spectrum.allSatisfy { $0 == 0 })
      #expect(silent.waveform.allSatisfy { $0 == 0 })
    }
  }

  @Test func twoIndependentAudioClocksProduceDistinctTempoReadings() async throws {
    for (rate, bpm) in [(44100, 120), (48000, 100)] {
      let engine = try analyzer(Double(rate))
      let beatFrames = 60 * rate / bpm
      var beat = [Float](repeating: 0, count: 2 * beatFrames)
      for i in 0..<(rate / 10) {
        beat[2 * i] = Float(0.6 * sin(2 * .pi * 200 * Double(i) / Double(rate)))
      }
      var frame = DeckVisuals()
      for _ in 0..<12 {
        push(beat, to: engine)
        frame = await engine.read()
      }
      #expect(frame.bpm == bpm)
      #expect(frame.waveform.count == 160)
      await engine.reset()
      #expect(await engine.read() == DeckVisuals())
    }
  }

  @Test func tempoTracksPulseTrainsAndRejectsSilenceAndSteadyTones() {
    for expected in [75, 90, 100, 120, 128, 150, 172] {
      var tempo = DeckTempo()
      for i in 0..<1000 {
        tempo.append((i * expected) % 6000 < expected ? 0.7 : 0.01)
      }
      #expect(abs((tempo.bpm ?? 0) - expected) <= 2)
      for _ in 0..<110 { tempo.append(0) }
      #expect(tempo.bpm == nil)
      for _ in 0..<800 { tempo.append(0.3) }
      #expect(tempo.bpm == nil)
    }
  }

  @Test @MainActor func presetRecallOnlyAffectsEQ() throws {
    let id = "DeckPresetsTests." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: id))
    defer { store.removePersistentDomain(forName: id) }
    let first = DeckPresets(defaults: store)
    var a = DeckControls()
    a.bands = [4, -3, 1]
    a.bassCut = true
    first.save("  Club  ", controls: a)
    first.save("club", controls: a)
    first.save("Flat", controls: a)
    first.save("", controls: a)
    a.bands = [.nan, 0, 0]
    first.save("Bad", controls: a)
    let second = DeckPresets(defaults: store)
    #expect(second.saved.count == 1)
    let item = try #require(second.saved.first)
    #expect(item.name == "Club")
    var b = DeckControls(volume: 0.48, muted: true, effects: .init(echo: 0.4), stems: .solo)
    var expected = b
    expected.bands = [4, -3, 1]
    expected.bassCut = true
    item.apply(to: &b)
    #expect(b == expected)
    second.remove(item)
    #expect(DeckPresets(defaults: store).saved.isEmpty)
  }

  @Test func trackMetadataIsScopedToThePlayer() throws {
    let reply = "https://music.youtube.com/watch?v=abCde_fg-19&list=mix\nMy Song • My Artist - YouTube Music\n"
    for player in [DeckPlayer.chrome, .safari] {
      let song = try #require(DeckTrack.parse(reply, player: player))
      #expect(song.title == "My Song")
      #expect(song.artist == "My Artist")
      #expect(song.artworkURL?.absoluteString == "https://i.ytimg.com/vi/abCde_fg-19/hqdefault.jpg")
      #expect(DeckTrack.parse(reply.replacingOccurrences(of: ".com/", with: ".com.invalid/"), player: player) == nil)
      #expect(DeckTrack.parse(reply.replacingOccurrences(of: "abC", with: "../"), player: player) == nil)
    }
    let spotify = try #require(DeckTrack.parse("https://example.org/image\nTrack\nArtist", player: .spotify))
    #expect(spotify.artworkURL == nil)
    #expect(spotify.artist == "Artist")
    #expect(DeckTrack.parse("\nSong\nArtist", player: .music)?.title == "Song")
  }
}
