import Foundation
import Observation
import WavesAudioCore

struct DeckPreset: Identifiable, Equatable, Codable {
  let name: String
  let bands: [Float]
  let bassCut: Bool
  var id: String { name.lowercased() }

  var valid: Bool {
    !name.isEmpty && name.count <= 40 && bands.count == 3
      && bands.allSatisfy { $0.isFinite && (-12...12).contains($0) }
  }

  static let factory = EqualizerPreset.selectablePresets.map {
    DeckPreset(name: $0.displayName, bands: EqualizerSettings.curve(for: $0, mode: .simple), bassCut: false)
  }

  func apply(to controls: inout DeckControls) {
    guard valid else { return }
    controls.bands = bands
    controls.bassCut = bassCut
  }
}

@MainActor @Observable
final class DeckPresets {
  private static let key = "decks.eqPresets.v1"
  private let defaults: UserDefaults?
  private(set) var saved: [DeckPreset] = []

  init(defaults: UserDefaults? = nil) {
    self.defaults = defaults
    guard let data = defaults?.data(forKey: Self.key), data.count < 100_000,
      let items = try? JSONDecoder().decode([DeckPreset].self, from: data)
    else { return }
    var seen = Set(DeckPreset.factory.map(\.id))
    saved = items.prefix(64).filter { $0.valid && seen.insert($0.id).inserted }
  }

  func problem(_ name: String) -> String? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if saved.count >= 64 { return "Delete a saved preset to make room." }
    if trimmed.isEmpty || trimmed.count > 40 || trimmed.utf8.count > 160 { return "Enter a name of 1 to 40 characters." }
    if (DeckPreset.factory + saved).contains(where: { $0.id == trimmed.lowercased() }) {
      return "That name is already in use."
    }
    return nil
  }

  func save(_ name: String, controls: DeckControls) {
    guard problem(name) == nil else { return }
    let item = DeckPreset(name: name.trimmingCharacters(in: .whitespacesAndNewlines), bands: controls.bands, bassCut: controls.bassCut)
    guard item.valid else { return }
    saved.append(item)
    persist()
  }

  func remove(_ item: DeckPreset) {
    saved.removeAll { $0.id == item.id }
    persist()
  }

  private func persist() {
    if let data = try? JSONEncoder().encode(saved) { defaults?.set(data, forKey: Self.key) }
  }
}
