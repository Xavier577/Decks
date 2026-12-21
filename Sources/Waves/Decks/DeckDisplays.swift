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
    .frame(minHeight: 54, maxHeight: 112)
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
  @State private var issue: DeckLookupIssue?
  @State private var matches: [DeckAlbum] = []
  @State private var chosen: DeckAlbum?
  @State private var noCover = false

  private struct Lookup: Equatable {
    let source: DeckSource
    let player: DeckPlayer
    let pid: Int32
    let useExtension: Bool
    let connected: Bool
  }

  private var lookup: Lookup? {
    guard session.showTrackInfo, session.isLive(side), let app = session.selection(side),
      let source = session.selections[side], let pid = app.pid, let id = app.bundleID,
      let player = DeckPlayer(rawValue: id)
    else { return nil }
    return Lookup(source: source, player: player, pid: pid, useExtension: session.browsers.enabled(player), connected: session.browsers.connected.contains(player))
  }

  private struct ArtworkRequest: Equatable {
    let lookup: Lookup
    let track: DeckTrack
    let search: Bool
    let selected: DeckAlbum?
  }

  private var artworkRequest: ArtworkRequest? {
    guard let lookup, let track else { return nil }
    let search = session.searchAlbumCovers && lookup.player.isBrowser
    return ArtworkRequest(lookup: lookup, track: track, search: search, selected: search ? chosen : nil)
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
        if let info, let match = chosen ?? matches.first, !matches.isEmpty {
          Menu {
            Text("Album artwork for \(info.title)")
            ForEach(matches) { item in
              Button {
                chosen = item
              } label: {
                let label = item.artist + "  ·  " + item.album
                if item.id == match.id { Label(label, systemImage: "checkmark") } else { Text(label) }
              }
            }
          } label: {
            Text(match.artist + "  ·  " + (matches.count == 1 ? "Album cover" : "\(matches.count) covers"))
          }
          .font(.system(size: 11)).menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
          .accessibilityLabel("Deck \(side.rawValue) artwork matches, \(match.artist)")
          .help("Choose album artwork from Deezer. This only changes the cover and artist shown in Decks.")
        } else {
          Text(subtitle(app, info)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.66))
        }
      }.lineLimit(1).truncationMode(.tail)
      Spacer(minLength: 4)
      if active {
        DeckTempoLabel(session: session, side: side).foregroundStyle(tint)
      } else {
        Image(systemName: "chevron.down").foregroundStyle(.secondary)
      }
    }
    .task(id: lookup) {
      updateTrack(nil)
      issue = nil
      guard let key = lookup else { return }
      while !Task.isCancelled, NSRunningApplication(processIdentifier: key.pid)?.bundleIdentifier == key.player.rawValue {
        do {
          let next: DeckTrack?
          if key.useExtension {
            guard key.connected else { throw DeckLookupIssue.disconnected }
            let result = try await session.browsers.request(key.player) { DeckBrowserRequest("track", id: $0) }
            next = try DeckBrowserData.track(result)
          } else {
            next = try await DeckMetadata.read(key.player)
          }
          guard !Task.isCancelled, key == lookup else { return }
          issue = nil
          updateTrack(next)
        } catch {
          guard !Task.isCancelled, key == lookup else { return }
          issue = error as? DeckLookupIssue ?? .temporary
          updateTrack(nil)
        }
        try? await Task.sleep(for: .seconds(issue == .permission ? 12 : 3))
      }
    }
    .task(id: artworkRequest) {
      guard let request = artworkRequest else { return }
      art = nil
      noCover = false
      await loadArtwork(request)
    }
  }

  private func updateTrack(_ next: DeckTrack?) {
    guard track != next else { return }
    art = nil
    matches = []
    chosen = nil
    noCover = false
    track = next
  }

  // Artwork may load slowly. Poll titles independently, cancel on song
  // changes and never let a previous response paint the new deck.
  private func loadArtwork(_ request: ArtworkRequest) async {
    var url = request.selected?.cover ?? request.track.artworkURL
    for attempt in 0..<3 {
      guard !Task.isCancelled, request == artworkRequest else { return }
      if let url, let data = try? await DeckMetadata.cover(url), let image = NSImage(data: data) {
        guard !Task.isCancelled, request == artworkRequest else { return }
        art = image
        return
      }
      if request.search, request.selected == nil, matches.isEmpty {
        guard !Task.isCancelled, request == artworkRequest else { return }
        if let results = try? await DeckMetadata.matches(for: request.track) {
          guard !Task.isCancelled, request == artworkRequest else { return }
          matches = results
          if let first = results.first {
            url = first.cover
            if let data = try? await DeckMetadata.cover(first.cover), let image = NSImage(data: data) {
              guard !Task.isCancelled, request == artworkRequest else { return }
              art = image
              return
            }
          }
          if url == nil { break }
        }
      }
      if attempt < 2 { try? await Task.sleep(for: .seconds(4 * (attempt + 1))) }
    }
    guard !Task.isCancelled, request == artworkRequest else { return }
    noCover = true
  }

  private func subtitle(_ app: AudioApp?, _ info: DeckTrack?) -> String {
    guard let app else { return session.phase == .live ? "Bypass to add a player" : "Select a playing app" }
    if let info {
      if noCover, info.artist.isEmpty, lookup?.player.isBrowser == true {
        return session.searchAlbumCovers ? "No matching cover  ·  " + app.displayName : "Title only  ·  " + app.displayName
      }
      return info.artist.isEmpty ? app.displayName : info.artist + "  ·  " + app.displayName
    }
    if !session.isLive(side) { return app.isProducingOutput ? "Ready to mix" : "Paused" }
    if session.showTrackInfo {
      if lookup == nil { return "Track info unavailable" }
      if let issue { return issue.message }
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
