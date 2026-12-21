import SwiftUI

struct DeckBrowserSetup: View {
  let bridge: DeckBrowserBridge
  var browser: DeckPlayer? = nil
  @State private var presenting = false
  @State private var appleEvents = false
  @State private var selected = DeckPlayer.chrome
  @State private var copied: DeckPlayer?

  var body: some View {
    Group {
      if let browser {
        Button("Extension (recommended) or Apple Events…") {
          selected = browser
          appleEvents = false
          presenting = true
        }.buttonStyle(.link).font(.caption)
      } else {
        Button {
          appleEvents = false
          presenting = true
        } label: {
          Label("Extensions", systemImage: "puzzlepiece.extension.fill")
            .labelStyle(.titleAndIcon).fixedSize()
            .foregroundStyle(bridge.connected.isEmpty ? Color.primary : Color.mint)
        }
        .controlSize(.small).accessibilityLabel("Extensions")
      }
    }
    .help("Use the recommended YouTube Music extension or enable JavaScript from Apple Events in your browser.")
    .popover(isPresented: $presenting) { panel }
  }

  private var panel: some View {
    let chrome = selected == .chrome
    let connected = bridge.connected.contains(selected)
    let enabled = bridge.enabled(selected)
    let name = chrome ? "Chrome" : "Safari"
    return VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("YouTube Music").font(.headline)
        Spacer()
        Label(connected ? "Connected" : enabled ? "Waiting" : "Not paired", systemImage: connected ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(connected ? Color.mint : .secondary).font(.caption)
      }
      Picker("Browser", selection: $selected) {
        Text("Chrome").tag(DeckPlayer.chrome)
        Text("Safari").tag(DeckPlayer.safari)
      }.pickerStyle(.segmented).labelsHidden()
      Picker("Connection instructions", selection: $appleEvents) {
        Text("Extension (recommended)").tag(false)
        Text("Apple Events").tag(true)
      }.pickerStyle(.segmented).labelsHidden()
      if appleEvents {
        Text("Allow JavaScript from Apple Events").font(.headline)
        Text(
          chrome
            ? "In Chrome, open View → Developer → Allow JavaScript from Apple Events in the Mac menu bar."
            : "Open Safari → Settings → Advanced and select Show features for web developers. Then open Settings → Developer → Automation and select Allow JavaScript from Apple Events.")
        Text("Allow Decks to control the browser in System Settings → Privacy & Security → Automation if prompted.")
        if enabled {
          Text("This browser is set to use the extension. To switch to Apple Events, choose Forget on the Extension tab.")
        }
        Divider()
        Text("This setting applies to the whole browser. Other apps with Automation access can run scripts on other sites. The recommended extension limits website access to YouTube Music and supports Up next.")
          .font(.caption).foregroundStyle(.secondary)
      } else {
        Text("Access is limited to music.youtube.com. Leave JavaScript from Apple Events off.").font(.caption).foregroundStyle(.secondary)
        Text(
          chrome
            ? "1. Go to chrome://extensions, turn on Developer mode and click Load unpacked. Select the Chrome folder."
            : "1. In Safari → Settings → Developer, choose Add Temporary Extension and select the Safari folder. Enable web developer features in Advanced if needed.")
        Button("Show \(name) folder", systemImage: "folder") {
          let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Extensions/\(name)")
          NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
        Text("2. Allow access to music.youtube.com. Open the Decks extension in the browser toolbar, paste the private code and click Connect.")
        HStack {
          Button(copied == selected ? "Code copied" : "Copy pairing code") {
            guard let text = bridge.code(selected) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            NSPasteboard.general.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            copied = selected
          }
          if enabled {
            Button("Forget", role: .destructive) {
              bridge.forget(selected); copied = nil
            }
          }
        }
        Text("3. Reload one YouTube Music tab. Use Timeline, Track info or Playlists → Up next on its live deck.")
        if let failure = bridge.failure { Text(failure).foregroundStyle(.orange) }
        Divider()
        Text("Copying a code enables the local connection for \(name). Forget revokes it and restores Apple Events. " + (chrome ? "Keep the extension folder in place." : "Safari removes temporary extensions on quit or after 24 hours."))
          .font(.caption).foregroundStyle(.secondary)
      }
    }
    .frame(width: 360).padding(18).fixedSize(horizontal: false, vertical: true)
    .onDisappear { copied = nil }
    .onChange(of: selected) { copied = nil }
  }
}
