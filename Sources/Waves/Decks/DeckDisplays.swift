import SwiftUI
import WavesAudioCore

struct DeckDisplay: View {
  let side: DeckSide
  let session: DeckSession
  let tint: Color
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var held = DeckVisuals()

  var body: some View {
    let frame = reduceMotion ? held : (session.visuals[side] ?? DeckVisuals())
    return HStack(spacing: 1) {
      scope("WAVEFORM", note: "3.2 s", values: frame.waveform, waveform: true)
      scope("SPECTRUM", note: "LO → HI", values: frame.spectrum, waveform: false)
        .frame(maxWidth: 146)
    }
    .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    .frame(minHeight: 64, maxHeight: 112)
    .task(id: reduceMotion) {
      guard reduceMotion else { return }
      while !Task.isCancelled {
        held = session.visuals[side] ?? DeckVisuals()
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }

  private func scope(_ label: String, note: String, values: [Float], waveform: Bool) -> some View {
    VStack(spacing: 4) {
      HStack {
        Text(label).tracking(1)
        Spacer()
        Text(note)
      }.font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.58))
      Canvas { context, size in
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        var grid = Path()
        for line in 0...4 {
          let x = w * CGFloat(line) / 4
          grid.move(to: CGPoint(x: x, y: 0))
          grid.addLine(to: CGPoint(x: x, y: h))
        }
        for part in [0.25, 0.5, 0.75] {
          grid.move(to: CGPoint(x: 0, y: h * part))
          grid.addLine(to: CGPoint(x: w, y: h * part))
        }
        context.stroke(grid, with: .color(.white.opacity(0.09)), lineWidth: 0.6)
        let count = waveform ? 160 : 32
        let width = w / CGFloat(count)
        var bars = Path()
        for i in 0..<count {
          let index = i + values.count - count
          let level = index < 0 ? 0 : CGFloat(values[index])
          let height = max(1, h * min(1, waveform ? sqrt(level) : level))
          let y = waveform ? (h - height) / 2 : h - height
          bars.addRect(CGRect(x: width * CGFloat(i), y: y, width: width * (waveform ? 0.88 : 0.72), height: height))
        }
        let color = values.isEmpty ? tint.opacity(0.3) : tint
        context.fill(bars, with: .linearGradient(Gradient(colors: [color, color.opacity(0.58)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 8)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Deck \(side.rawValue) \(label.lowercased())")
    .accessibilityValue(values.contains(where: { $0 > 0.001 }) ? "Signal present" : "No signal")
  }
}

private struct DeckTempoLabel: View {
  let session: DeckSession
  let side: DeckSide

  var body: some View {
    let bpm = session.visuals[side]?.bpm
    VStack(alignment: .trailing, spacing: 1) {
      Text(bpm.map(String.init) ?? "—")
        .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
      Text("BPM").font(.system(size: 9, weight: .bold)).tracking(1.5)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Deck \(side.rawValue) estimated tempo")
    .accessibilityValue(bpm.map { "\($0) beats per minute" } ?? "No steady beat")
  }
}

struct DeckTrackLabel: View {
  let session: DeckSession
  let side: DeckSide
  let tint: Color
  @State private var track: DeckTrack?
  @State private var art: NSImage?
  @State private var unavailable = false

  private struct Lookup: Equatable {
    let source: DeckSource
    let player: DeckPlayer
    let pid: Int32
  }

  private var lookup: Lookup? {
    guard session.showTrackInfo, session.isLive(side), let app = session.selection(side),
      let source = session.selections[side], let pid = app.pid, let id = app.bundleID,
      let player = DeckPlayer(rawValue: id)
    else { return nil }
    return Lookup(source: source, player: player, pid: pid)
  }

  var body: some View {
    let app = session.selection(side)
    let active = session.isLive(side)
    let info = lookup == nil ? nil : track
    HStack(spacing: 12) {
      Group {
        if info != nil, let art {
          Image(nsImage: art).resizable().scaledToFill()
        } else if let data = app?.iconTIFFData, let icon = NSImage(data: data) {
          Image(nsImage: icon).resizable().scaledToFit()
        } else {
          Image(systemName: "opticaldisc.fill").font(.system(size: 32)).foregroundStyle(tint)
        }
      }.frame(width: 46, height: 46).background(tint.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 4) {
        Text(info?.title ?? app?.displayName ?? (session.phase == .live ? "Unused deck" : "Choose a player"))
          .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
        Text(subtitle(app, info)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.66))
      }.lineLimit(1).truncationMode(.tail)
      Spacer(minLength: 4)
      if active {
        DeckTempoLabel(session: session, side: side).foregroundStyle(tint)
      } else {
        Image(systemName: "chevron.down").foregroundStyle(.secondary)
      }
    }
    .task(id: lookup) {
      track = nil
      art = nil
      unavailable = false
      guard let key = lookup else { return }
      while !Task.isCancelled, NSRunningApplication(processIdentifier: key.pid)?.bundleIdentifier == key.player.rawValue {
        do {
          let next = try await DeckMetadata.read(key.player)
          guard !Task.isCancelled, key == lookup else { return }
          if next != track {
            track = next
            art = nil
            if let url = next?.artworkURL, let data = try? await DeckMetadata.cover(url),
              !Task.isCancelled, key == lookup
            {
              art = NSImage(data: data)
            }
          }
        } catch {
          guard !Task.isCancelled else { return }
          track = nil
          art = nil
          unavailable = true
          return
        }
        try? await Task.sleep(for: .seconds(3))
      }
    }
  }

  private func subtitle(_ app: AudioApp?, _ info: DeckTrack?) -> String {
    guard let app else { return session.phase == .live ? "Bypass to add a player" : "Select a playing app" }
    if let info { return info.artist.isEmpty ? app.displayName : info.artist + "  ·  " + app.displayName }
    if !session.isLive(side) { return app.isProducingOutput ? "Ready to mix" : "Paused" }
    if session.showTrackInfo {
      if unavailable || lookup == nil { return "Track info unavailable" }
      return "Waiting for track info"
    }
    return "Live input"
  }
}

struct DeckPresetMenu: View {
  let session: DeckSession
  let side: DeckSide
  @State private var saving = false
  @State private var deleting: DeckPreset?
  @State private var name = ""

  var body: some View {
    let library = session.presets
    let current = session.mix?[side] ?? DeckControls()
    Menu {
      Button("Save EQ as…") {
        name = ""; saving = true
      }
      Divider()
      choices(DeckPreset.factory, current)
      if !library.saved.isEmpty {
        Section("Saved") { choices(library.saved, current) }
        Menu("Delete saved preset") {
          ForEach(library.saved) { item in Button(item.name) { deleting = item } }
        }
      }
    } label: {
      Label("Presets", systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
    }
    .menuStyle(.borderlessButton).fixedSize()
    .accessibilityLabel("Deck \(side.rawValue) EQ presets")
    .help("Apply an EQ preset, or save these bands and Bass cut for either deck")
    .disabled(!session.isLive(side))
    .popover(isPresented: $saving) {
      VStack(alignment: .leading, spacing: 12) {
        Text("Save EQ preset").font(.headline)
        TextField("Preset name", text: $name)
        Text(library.problem(name) ?? "Available on both decks, including after relaunch.").font(.caption)
        HStack {
          Spacer()
          Button("Cancel") { saving = false }.keyboardShortcut(.cancelAction)
          Button("Save") {
            library.save(name, controls: current)
            saving = false
          }.disabled(library.problem(name) != nil || !session.isLive(side)).keyboardShortcut(.defaultAction)
        }
      }.frame(width: 280).padding(16)
    }
    .alert("Delete \(deleting?.name ?? "preset")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
      Button("Cancel", role: .cancel) {}
      Button("Delete", role: .destructive) { if let deleting { library.remove(deleting) } }
    }
  }

  @ViewBuilder private func choices(_ items: [DeckPreset], _ current: DeckControls) -> some View {
    ForEach(items) { preset in
      Button {
        session.edit { preset.apply(to: &$0[side]) }
      } label: {
        if preset.bands == current.bands && preset.bassCut == current.bassCut {
          Label(preset.name, systemImage: "checkmark")
        } else {
          Text(preset.name)
        }
      }
    }
  }
}
