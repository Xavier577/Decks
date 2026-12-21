import AppKit
import SwiftUI
import WavesAudioCore

private let mint = Color(red: 0.36, green: 0.93, blue: 0.77)
private let amber = Color(red: 1.0, green: 0.66, blue: 0.40)
private let panel = Color(white: 0.115)

private extension DeckSide {
  var tint: Color { self == .a ? mint : amber }
}

struct DeckWorkspace: View {
  @Bindable var session: DeckSession
  @State private var confirmBypass = false
  @State private var confirmTrackInfo = false

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 7) {
        Image(systemName: "waveform").font(.system(size: 23, weight: .bold)).foregroundStyle(mint)
        Text("Decks").font(.system(size: 24, weight: .bold, design: .rounded))
        Text("LOCAL  0.5.5").font(.system(size: 10, weight: .bold)).tracking(1.2)
          .padding(.horizontal, 7).padding(.vertical, 4).background(.white.opacity(0.08), in: Capsule())
        Spacer()
        DeckBrowserSetup(bridge: session.browsers)
        Button {
          if session.showTrackInfo { session.showTrackInfo = false } else { confirmTrackInfo = true }
        } label: {
          Label("Track info", systemImage: session.showTrackInfo ? "music.note.list" : "music.note")
            .foregroundStyle(session.showTrackInfo ? mint : .secondary)
        }
        .controlSize(.small)
        .help("Show track titles and available artwork for supported players")
        .accessibilityValue(session.showTrackInfo ? "On" : "Off")
        .alert("Show track info while mixing?", isPresented: $confirmTrackInfo) {
          Button("Cancel", role: .cancel) {}
          Button("Enable with album search") {
            session.searchAlbumCovers = true
            session.showTrackInfo = true
          }
          Button("Enable without search") { session.showTrackInfo = true }
        } message: {
          Text("Decks reads the selected players using paired extensions or macOS Automation. Keep one YouTube Music tab per browser. Google and Spotify receive cover requests. Optional album search sends the song title to Deezer when a browser has no usable cover. Matches may be approximate. Audio stays on this Mac.")
        }
        if DeckStemModule.bundled != nil {
          Toggle("Live stems", isOn: $session.enableStems)
            .toggleStyle(.switch).controlSize(.small).tint(mint)
            .disabled(session.phase != .welcome && session.phase != .ready)
            .help("Enable before starting to separate vocals locally. Adds a short audio delay. Bypass to change.")
        }
        Image(systemName: "hifispeaker.2").foregroundStyle(.secondary)
        Picker(
          "Deck output",
          selection: Binding(
            get: { session.pendingOutput ?? session.output }, set: { session.selectOutput($0) }
          )
        ) {
          if !session.devices.contains(where: { $0.id == session.output }) {
            Text(session.output.isEmpty ? "System output" : "Output unavailable").tag(session.output)
          }
          ForEach(session.devices) { device in Text(device.name).tag(device.id) }
        }
        .labelsHidden().frame(minWidth: 120, idealWidth: 176, maxWidth: 202).disabled(session.phase != .ready && session.phase != .live && session.phase != .lost)
        .help("Move the active decks together. If this output disconnects, Decks uses the Mac default.")
        Button {
          Task { await session.discover() }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .keyboardShortcut("r").disabled(session.phase != .ready && session.phase != .lost)
        .help("Refresh sources and outputs").accessibilityLabel("Refresh sources and outputs")
      }
      HStack(spacing: 16) {
        ForEach(DeckSide.allCases) { side in DeckStrip(side: side, session: session) }
      }
      blend
      HStack(spacing: 15) {
        if session.canCrossfade, let mix = session.mix, mix.stemsEnabled {
          stemPairing(mix)
        } else {
          Image(systemName: session.message != nil ? "info.circle" : "music.note")
            .foregroundStyle(.secondary).font(.title3)
          Text(session.message ?? instruction)
            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        action
      }
      .frame(minHeight: 48)
    }
    .padding(.horizontal, 20).padding(.top, 23).padding(.bottom, 12)
    .background(LinearGradient(colors: [Color(red: 0.078, green: 0.086, blue: 0.11), Color(white: 0.045)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    .alert("Return to normal audio?", isPresented: $confirmBypass) {
      Button("Cancel", role: .cancel) {}
      Button("Bypass") { Task { await session.stop() } }
    } message: {
      Text("This restores the original player volume, even if muted here. Pause playback first if needed.")
    }
  }

  private func stemPairing(_ mix: DeckMix) -> some View {
    let available = DeckSide.allCases.allSatisfy { session.stemStatuses[$0]?.canSeparate == true }
    return HStack(spacing: 10) {
      ForEach([DeckSide.b, .a]) { side in
        let label = side == .b ? "A instrumental + B vocals" : "A vocals + B instrumental"
        let active = mix[side].stems == .solo && mix[side.other].stems == .instrumental
        stemButton(label, selected: active, tint: side.tint) {
          session.edit { $0.pairStems(vocalsOn: side) }
        }
        .disabled(!available)
        .help("Set both stems and center the crossfader. Keeps deck volumes, mutes, EQ and FX.")
      }
      Spacer()
      Text(session.message ?? pairingHint(mix))
        .font(.caption).foregroundStyle(.secondary).lineLimit(3)
    }
  }

  private func pairingHint(_ mix: DeckMix) -> String {
    if mix.master == 0 { return "Master is at zero." }
    for side in DeckSide.allCases {
      if mix[side].muted { return "Deck \(side.rawValue) is muted." }
      if mix[side].volume == 0 { return "Deck \(side.rawValue) volume is at zero." }
      if mix.factor(side) == 0 { return "Deck \(side.rawValue) is faded out." }
    }
    return "Pairing centers the crossfader."
  }

  private var instruction: String {
    switch session.phase {
    case .welcome: "Play a song in one app or mix two players. Allow system audio capture to get started. Audio stays on this Mac."
    case .scanning: "Checking system audio access and looking for players…"
    case .ready:
      if session.selections.keys.contains(where: { session.selection($0)?.isProducingOutput != true }) {
        "Resume the paused player or clear its selection."
      } else if session.playing.isEmpty {
        "Start playback in a music app or browser. Playing sources appear automatically."
      } else if let side = session.soloSide {
        "Click Start Deck \(side.rawValue) to unlock volume and EQ, or choose a second player to crossfade."
      } else if session.selections.isEmpty {
        "Choose a player on either deck to adjust its sound. Pick two different apps to mix."
      } else {
        "Click Start mix to unlock volume, EQ and the crossfader. Both decks start at 50%."
      }
    case .starting:
      if let side = session.connectingSide {
        "Connecting Deck \(side.rawValue) to \(session.selection(side)?.displayName ?? "the player")… Controls unlock when audio is live."
      } else {
        "Connecting audio…"
      }
    case .switching:
      "Switching to \(session.devices.first { $0.id == session.pendingOutput }?.name ?? "the new output")… Controls will return when routing is verified."
    case .live:
      if session.enableStems {
        "Select Stems and try Instrumental to reduce vocals. Original brings the whole song back."
      } else if let side = session.soloSide {
        "Deck \(side.rawValue) is live. Try EQ and FX here. Bypass to change players or add a second deck."
      } else {
        "Mixing live. Change output above or bypass to change players. Quitting restores the original levels."
      }
    case .lost: "Choose an available output or retry. Your mix settings are saved."
    case .stopping: "Returning audio to the players…"
    case .blocked: "Quit and check the players’ audio."
    }
  }

  @ViewBuilder private var action: some View {
    switch session.phase {
    case .welcome:
      primary("Find sources") { Task { await session.discover() } }
    case .ready:
      if session.needsPermission {
        Button("Check again") { Task { await session.discover() } }
      } else {
        primary(session.soloSide.map { "Start Deck \($0.rawValue)" } ?? "Start mix") { Task { await session.startMix() } }
          .disabled(session.proposedMix == nil).opacity(session.proposedMix == nil ? 0.45 : 1)
      }
    case .live, .lost:
      if session.phase == .lost, let uid = session.retryOutput {
        primary("Retry") { session.selectOutput(uid) }
      }
      Button("Bypass") { confirmBypass = true }
        .controlSize(.large).keyboardShortcut("b", modifiers: [.command, .shift])
    case .blocked:
      Button("Quit") { NSApp.terminate(nil) }
    default:
      ProgressView().controlSize(.small)
    }
  }

  private func primary(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).fontWeight(.semibold).foregroundStyle(.black)
        .padding(.horizontal, 21).frame(height: 38).background(mint, in: Capsule())
    }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
  }

  private var blend: some View {
    let position: Float = session.mix?.position ?? (session.soloSide.map { $0 == .a ? 0 : 1 } ?? 0.5)
    let a = session.mix?.factor(.a) ?? (1 - position)
    let b = session.mix?.factor(.b) ?? position
    let master = session.mix?.master ?? 1
    return VStack(spacing: 10) {
      HStack(spacing: 12) {
        Text("CROSSFADER").font(.system(size: 11, weight: .bold)).tracking(1.4)
        if session.soloSide != nil {
          Text("Available with two players").font(.caption).foregroundStyle(.secondary)
        } else {
          Picker(
            "Crossfader curve",
            selection: Binding(
              get: { session.mix?.curve ?? .linear },
              set: { curve in session.edit { $0.curve = curve } })
          ) {
            ForEach(DeckCurve.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          .labelsHidden().pickerStyle(.segmented).frame(width: 138)
          .disabled(!session.canCrossfade)
          .help("Sharp moves faster through the middle. Both curves split evenly at center.")
          Button("Center") { session.edit { $0.move(to: 0.5) } }
            .buttonStyle(.borderless).keyboardShortcut("0").disabled(!session.canCrossfade)
        }
        Spacer()
        Text("MASTER").font(.system(size: 11, weight: .bold)).tracking(1.4)
        Slider(
          value: Binding(
            get: { master }, set: { level in session.edit { $0.setMaster(level) } }),
          in: 0...1
        )
        .frame(width: 145).tint(mint).disabled(session.phase != .live)
        .accessibilityLabel("Master volume").accessibilityValue(percent(master))
        .help("Adjust both decks together. Your Mac volume stays the same.")
        Text(percent(master)).monospacedDigit().frame(width: 40, alignment: .trailing)
      }
      HStack(spacing: 18) {
        contribution(.a, value: a)
        Slider(value: Binding(get: { position }, set: { x in session.edit { $0.move(to: x) } }), in: 0...1)
          .controlSize(.large).tint(mint)
          .accessibilityLabel("Crossfader")
          .accessibilityValue("Deck A \(percent(a)), Deck B \(percent(b))")
          .disabled(!session.canCrossfade)
        contribution(.b, value: b)
      }
    }
    .padding(.horizontal, 18).padding(.vertical, 13).background(panel, in: RoundedRectangle(cornerRadius: 17))
  }

  private func contribution(_ side: DeckSide, value: Float) -> some View {
    Text("\(side.rawValue)  \(percent(value))").font(.system(size: 15, weight: .semibold, design: .monospaced))
      .foregroundStyle(side.tint).frame(width: 74)
  }
}

@MainActor private func stemButton(_ label: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
  Button(action: action) {
    HStack(spacing: 5) {
      if selected { Image(systemName: "checkmark") }
      Text(label)
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(selected ? tint : .white)
    .padding(.horizontal, 10).frame(height: 26)
    .background(selected ? tint.opacity(0.16) : .white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
  }
  .buttonStyle(.plain)
  .accessibilityLabel(label)
  .accessibilityAddTraits(selected ? .isSelected : [])
}

private func percent(_ value: Float) -> String {
  guard value.isFinite else { return "—" }
  return "\(Int((min(1, max(0, value)) * 100).rounded()))%"
}

private struct EQTip: View {
  let deck: String
  let title: String
  let tip: String
  @State private var isPresented = false
  @State private var hovering = false

  var body: some View {
    Button {
      isPresented.toggle()
    } label: {
      Image(systemName: "info.circle")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(hovering || isPresented ? 1 : 0.62))
        .frame(width: 20, height: 20).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(tip)
    .accessibilityLabel("\(deck) \(title) help")
    .onHover { hovering = $0 }
    .popover(isPresented: $isPresented) {
      VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.headline)
        Text(tip).fixedSize(horizontal: false, vertical: true)
      }
      .frame(width: 240, alignment: .leading).padding(14)
    }
  }
}

private extension EqualizerBandDefinition {
  var deckTip: String {
    switch filterKind {
    case .lowShelf:
      "Move right for fuller bass and kick drums. Move left to make room for the other song’s bass. 0 dB keeps the original sound."
    case .peaking:
      "Move right to bring vocals and guitars forward. Move left to soften them. 0 dB keeps the original sound."
    case .highShelf:
      "Move right for brighter hi-hats and shakers. Move left to soften sharp sounds. 0 dB keeps the original sound."
    }
  }
}

private struct DeckStrip: View {
  let side: DeckSide
  let session: DeckSession

  private enum Tab { case eq, fx, stems }
  @State private var tab: Tab = .eq
  private var controls: DeckControls { session.mix?[side] ?? DeckControls() }
  private var active: Bool { session.isLive(side) }
  private var name: String { "Deck " + side.rawValue }

  var body: some View {
    VStack(spacing: 7) {
      HStack {
        Text(name.uppercased()).tracking(1.5).font(.system(size: 12, weight: .bold)).foregroundStyle(side.tint)
        if active {
          Text(controls.muted ? "MUTED" : "LIVE").font(.system(size: 9, weight: .bold))
            .foregroundStyle(controls.muted ? .white : side.tint).padding(.horizontal, 6).padding(.vertical, 3)
            .background(side.tint.opacity(0.12), in: Capsule())
        }
        Spacer()
        if session.enableStems && active {
          stemStatus
        }
        DeckPresetMenu(session: session, side: side)
        Button("Reset") { session.edit { $0[side] = DeckControls() } }
          .buttonStyle(.borderless).disabled(!active).accessibilityLabel("Reset \(name)")
          .help("Restore full deck volume, unmute, flatten EQ, clear FX and restore both stems")
      }
      if active {
        DeckTrackLabel(session: session, side: side, tint: side.tint)
          .padding(.horizontal, 8).padding(.vertical, 2)
          .help("Estimated tempo from the incoming audio. A dash means no steady beat yet.")
        if let target = DeckTarget(session, side) {
          DeckTransport(session: session, side: side, target: target, tint: side.tint)
            .id(target.sessionID)
        }
      } else {
        sourceMenu
      }
      DeckDisplay(side: side, session: session, tint: side.tint)
      meter
      HStack(spacing: 10) {
        Text("Volume").frame(width: 54, alignment: .leading)
        Slider(value: binding(\.volume), in: 0...1).accessibilityLabel("\(name) volume")
        Text(percent(controls.volume)).monospacedDigit().frame(width: 40, alignment: .trailing)
        Button {
          session.edit { $0[side].muted.toggle() }
        } label: {
          Image(systemName: controls.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            .foregroundStyle(controls.muted ? amber : .white).frame(width: 22)
        }.accessibilityLabel("\(controls.muted ? "Unmute" : "Mute") \(name)")
      }.disabled(!active)
      Divider()
      HStack {
        Picker("\(name) controls", selection: $tab) {
          Text(controls.equalizer.isEnabled ? "EQ •" : "EQ").tag(Tab.eq)
          Text(controls.effects.echo > 0 || abs(controls.effects.filter) > 0.02 ? "FX •" : "FX").tag(Tab.fx)
          if session.enableStems { Text(controls.stems == .original ? "Stems" : "Stems •").tag(Tab.stems) }
        }
        .labelsHidden().pickerStyle(.segmented).frame(width: session.enableStems ? 184 : 142)
        Spacer()
        if tab == .stems {
          Button("Original") { session.edit { $0[side].stems = .original } }
            .controlSize(.small).disabled(!active || controls.stems == .original)
            .accessibilityLabel("Restore both stems on \(name)")
        } else if tab == .fx {
          Button("Clear FX") { session.edit { $0[side].effects = DeckEffectsSettings() } }
            .controlSize(.small).disabled(!active)
            .accessibilityLabel("Clear \(name) effects")
        } else {
          Toggle("Bass cut", isOn: binding(\.bassCut)).toggleStyle(.button).controlSize(.small)
            .accessibilityLabel("\(name) bass cut").disabled(!active)
          EQTip(
            deck: name, title: "Bass cut",
            tip: "Temporarily sets Low to −12 dB so two basslines don’t compete. Turn it off to restore your previous Low setting."
          )
        }
      }
      switch tab {
      case .eq: equalizer
      case .fx: effects
      case .stems: stems
      }
    }
    .onChange(of: session.enableStems, initial: true) { _, enabled in
      tab = enabled ? .stems : .eq
    }
    .tint(side.tint).padding(.horizontal, 15).padding(.vertical, 11).frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(LinearGradient(colors: [side.tint.opacity(0.09), .clear], startPoint: .topLeading, endPoint: .center))
    .background(panel).clipShape(RoundedRectangle(cornerRadius: 19))
    .overlay(RoundedRectangle(cornerRadius: 19).stroke(side.tint.opacity(active ? 0.32 : 0.09)))
  }

  private var canEditStems: Bool {
    guard active, let status = session.stemStatuses[side] else { return false }
    return status.canSeparate
  }

  @ViewBuilder private var stemStatus: some View {
    let status = session.stemStatuses[side] ?? DeckStemStatus(state: .priming)
    let message: String =
      switch status.state {
      case .unavailable: controls.stems == .original ? "Stems unavailable" : "No stems · Try Original"
      case .failed: "Stems failed · Try Original"
      case .priming: controls.muted ? "Stems paused" : "Preparing stems…"
      case .fallback: "Late · Stems fading"
      case .ready: status.misses == 0 ? "Stems ready" : "Ready · \(status.misses) late total"
      }
    Text(message).font(.caption).lineLimit(1)
      .foregroundStyle(status.state == .ready ? side.tint : amber)
      .help("Late counts missed blocks since this route started. Ready means the latest block arrived on time. Late blocks fade the isolated part out. Original restores the full song. Use a 44.1 or 48 kHz stereo output.")
  }

  @ViewBuilder private var stems: some View {
    stemSlider("Vocals", level: binding(\.stems.vocals), tip: "Turn down the singer. Some vocals or reverb may remain.")
    stemSlider("Backing", level: binding(\.stems.backing), tip: "Lower the backing to focus on vocals. Some instruments may remain.")
    HStack(spacing: 8) {
      stemButton("Instrumental", selected: controls.stems == .instrumental, tint: side.tint) { session.edit { $0[side].stems = .instrumental } }
        .accessibilityLabel("\(name) instrumental")
        .help("Remove the vocal estimate while keeping the backing")
      stemButton("Vocals only", selected: controls.stems == .solo, tint: side.tint) { session.edit { $0[side].stems = .solo } }
        .accessibilityLabel("\(name) vocals only")
        .help("Focus on the voice and reduce residual backing. Quiet vocals may also soften.")
      Spacer()
    }.disabled(!canEditStems)
  }

  private func stemSlider(_ label: String, level: Binding<Float>, tip: String) -> some View {
    HStack(spacing: 8) {
      Text(label).frame(width: 50, alignment: .leading)
      EQTip(deck: name, title: label, tip: tip)
      Slider(value: level, in: 0...1)
        .accessibilityLabel("\(name) \(label) level")
        .accessibilityValue(percent(level.wrappedValue)).disabled(!canEditStems)
      Text(percent(level.wrappedValue)).monospacedDigit().frame(width: 46, alignment: .trailing)
    }
  }

  private var equalizer: some View {
    ForEach(EqualizerBandCatalog.simple.indices, id: \.self) { index in
      let band = EqualizerBandCatalog.simple[index]
      let cut = controls.bassCut && index == 0
      let gain = cut ? -12 : controls.bands[index]
      HStack(spacing: 10) {
        HStack(spacing: 4) {
          Text(band.label).foregroundStyle(.secondary).frame(width: 33, alignment: .leading)
          EQTip(deck: name, title: band.label, tip: band.deckTip)
        }.frame(width: 62, alignment: .leading)
        Slider(
          value: Binding(
            get: { gain },
            set: { value in
              session.edit { $0[side].bands[index] = value }
            }), in: -12...12, step: 0.5
        )
        .accessibilityLabel("\(name) \(band.label) EQ")
        .accessibilityHint(band.deckTip)
        .accessibilityValue("\(gain) decibels")
        .disabled(!active || cut)
        Text(String(format: "%+.1f dB", gain)).font(.system(size: 12, design: .monospaced))
          .frame(width: 68, alignment: .trailing)
      }
    }
  }

  @ViewBuilder private var effects: some View {
    let fx = controls.effects
    let label = abs(fx.filter) <= 0.02 ? "Dry" : (fx.filter < 0 ? "LP " : "HP ") + percent(abs(fx.filter))
    HStack(spacing: 10) {
      Text("Filter").frame(width: 62, alignment: .leading)
      Slider(value: binding(\.effects.filter), in: -1...1)
        .accessibilityLabel("\(name) DJ filter").accessibilityValue(label)
        .help("Left cuts highs, right cuts lows. Click the reading to center.")
      Button(label) { session.edit { $0[side].effects.filter = 0 } }
        .buttonStyle(.borderless).monospacedDigit().frame(width: 68, alignment: .trailing)
        .accessibilityLabel("Center \(name) filter").help("Return just the filter to dry")
    }.disabled(!active)
    HStack(spacing: 10) {
      Text("Echo").frame(width: 62, alignment: .leading)
      Slider(value: binding(\.effects.echo), in: 0...1)
        .accessibilityLabel("\(name) echo amount").help("Add a 375 ms echo")
      Text(percent(fx.echo)).monospacedDigit().frame(width: 68, alignment: .trailing)
    }.disabled(!active)
    HStack(spacing: 10) {
      Text("Feedback").frame(width: 62, alignment: .leading)
      Slider(value: binding(\.effects.feedback), in: 0...0.75)
        .accessibilityLabel("\(name) echo feedback").accessibilityValue(percent(fx.feedback))
        .help("At zero you hear one repeat. Raise to extend the echo.")
      Text(percent(fx.feedback)).monospacedDigit().frame(width: 68, alignment: .trailing)
    }.disabled(!active || fx.echo == 0)
  }

  private func binding<T>(_ key: WritableKeyPath<DeckControls, T>) -> Binding<T> {
    Binding(
      get: { controls[keyPath: key] },
      set: { value in
        session.edit { $0[side][keyPath: key] = value }
      })
  }

  private var sourceMenu: some View {
    let current = session.selection(side)
    return Menu {
      if session.playing.isEmpty { Text("Start playback in an app first") }
      ForEach(session.playing, id: \.logicalID) { app in
        let taken = session.selections[side.other]?.id == app.logicalID
        let suffix = taken ? " · Already selected" : (DeckSource(app) == nil ? " · Unavailable" : "")
        Button(app.displayName + suffix) { session.select(app, for: side) }
          .disabled(taken || DeckSource(app) == nil)
      }
      if current != nil {
        Divider()
        Button("Clear selection") { session.select(nil, for: side) }
      }
    } label: {
      DeckTrackLabel(session: session, side: side, tint: side.tint)
        .padding(8).background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden)
    .disabled(session.phase != .ready || session.needsPermission)
    .accessibilityLabel("\(name) source, \(current?.displayName ?? "unassigned")")
  }

  private var meter: some View {
    let peak = session.selections[side].flatMap { session.peaks[$0.id] } ?? 0
    let amount = peak > 0 ? max(0, min(1, 1 + 20 * log10(peak) / 48)) : 0
    return GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule().fill(.white.opacity(0.09))
        Capsule().fill(peak >= 0.99 ? Color.red : side.tint)
          .frame(width: proxy.size.width * CGFloat(amount))
      }
    }.frame(height: 5).accessibilityLabel("\(name) signal").accessibilityValue(percent(peak))
  }
}
