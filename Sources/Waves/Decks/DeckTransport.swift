import SwiftUI

struct DeckTransport: View {
  let session: DeckSession
  let side: DeckSide
  let target: DeckTarget
  let tint: Color
  @State private var showingLibrary = false
  @State private var showTimeline = false
  @State private var busy = false
  @State private var issue: String?
  @State private var page: [DeckBookmark]?
  @State private var query = ""
  @State private var adding = false
  @State private var showQueue = false
  @State private var title = ""
  @State private var address = ""

  var body: some View {
    VStack(spacing: 3) {
      HStack(spacing: 8) {
        control(.previous, "backward.end.fill", "Previous track")
        control(.toggle, "playpause.fill", "Play or pause")
        control(.next, "forward.end.fill", "Next track")
        if busy { ProgressView().controlSize(.small) }
        Spacer()
        Button {
          showTimeline.toggle()
        } label: {
          Label("Timeline", systemImage: showTimeline ? "clock.fill" : "clock")
            .foregroundStyle(showTimeline ? tint : .secondary)
        }
        .controlSize(.small)
        .accessibilityValue(showTimeline ? "On" : "Off")
        .accessibilityLabel("Deck \(side.rawValue) timeline")
        .help("Read this player’s song position and duration. Click or drag the timeline to seek.")
        Button {
          showingLibrary = true
        } label: {
          Label("Playlists", systemImage: "music.note.list")
        }
        .controlSize(.small)
        .accessibilityLabel("Deck \(side.rawValue) playlists")
        .popover(isPresented: $showingLibrary) { library }
      }
      if showTimeline {
        DeckTimeline(session: session, side: side, target: target, tint: tint, busy: busy, send: send)
      }
    }
    .alert(
      "Deck \(side.rawValue) · \(target.service.rawValue)",
      isPresented: Binding(
        get: { issue != nil }, set: { if !$0 { issue = nil } }
      )
    ) {
      Button("OK") { issue = nil }
    } message: {
      Text(issue ?? "")
    }
  }

  private func control(_ command: DeckCommand, _ icon: String, _ label: String) -> some View {
    Button {
      send(command)
    } label: {
      Image(systemName: icon)
        .frame(width: command == .toggle ? 42 : 30, height: 22)
        .foregroundStyle(command == .toggle ? .black : tint)
        .background(command == .toggle ? tint : tint.opacity(0.12), in: Capsule())
        .contentShape(Capsule())
    }
    .buttonStyle(.plain).disabled(busy)
    .accessibilityLabel("Deck \(side.rawValue) \(label.lowercased())")
    .help("\(label) in \(target.service.rawValue)")
  }

  private func send(_ command: DeckCommand) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        let results = try await target.perform(command, session: session, side: side)
        if command == .browsePage {
          page = results
          query = ""
        } else {
          showingLibrary = false
        }
      } catch is CancellationError {
        return
      } catch {
        showingLibrary = false
        issue = error.localizedDescription
      }
    }
  }

  private var library: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("\(target.service.rawValue) · Deck \(side.rawValue)").font(.headline)
        Spacer()
        if (target.player == .spotify || session.browsers.enabled(target.player)) && !adding {
          Button(showQueue ? "Saved" : "Up next") { showQueue.toggle() }
            .help("Read upcoming songs from the selected player")
        }
        if !showQueue {
          Button(adding ? "Cancel" : "Add link") { adding.toggle() }
        }
      }
      if showQueue {
        DeckQueueView(session: session, side: side, target: target, tint: tint) { send(.playQueued($0)) }
      } else if adding {
        TextField("Playlist or track name", text: $title)
        TextField("Paste a \(target.service.rawValue) share link", text: $address)
        HStack {
          Text("Saved on this Mac").foregroundStyle(.secondary)
          Spacer()
          let item = DeckBookmark(title, address, for: target.service)
          Button("Save") {
            if let item {
              do {
                try session.library.save(item)
                title = ""
                address = ""
                query = ""
                adding = false
                page = nil
              } catch { issue = error.localizedDescription }
            }
          }.disabled(item == nil)
        }
      } else {
        HStack {
          TextField("Search playlists and tracks", text: $query).textFieldStyle(.roundedBorder)
          if target.player.isBrowser {
            if page != nil {
              Button("Saved") {
                page = nil; query = ""
              }
            }
            Button(page == nil ? "Read tab" : "Refresh") { send(.browsePage) }
              .help("Read playlist and track links on the current YouTube Music page")
          }
        }
        Text(page == nil ? "SAVED ON THIS MAC" : "ON THIS PAGE")
          .font(.caption.bold()).tracking(1).foregroundStyle(tint)
        let items = (page ?? session.library.items).filter {
          $0.link.service == target.service && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
        ScrollView {
          LazyVStack(spacing: 5) {
            if items.isEmpty {
              Text(!query.isEmpty ? "No matches" : page == nil ? "Add a link to save your first playlist or track." : "No links found. Open a playlist in YouTube Music and refresh.")
                .foregroundStyle(.secondary).padding(.top, 22)
            }
            ForEach(items) { item in row(item) }
          }
        }.frame(height: 212)
        Divider()
        Text(
          target.player.isBrowser
            ? "Open replaces this deck’s YouTube Music page and can interrupt playback. Read tab lists links loaded on the page."
            : "Playlists open in Spotify Desktop. Selecting a track starts playback on this deck."
        )
        .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(width: 350).padding(16).disabled(busy)
    .onDisappear {
      showQueue = false; page = nil; query = ""; adding = false; address = ""; title = ""
    }
  }

  private func row(_ item: DeckBookmark) -> some View {
    HStack(spacing: 9) {
      let playlist = item.link.kind == .playlist
      Image(systemName: playlist ? "music.note.list" : "music.note").foregroundStyle(tint).frame(width: 18)
      Text(item.name).lineLimit(1).help(item.name)
      Spacer()
      Button(playlist || target.player.isBrowser ? "Open" : "Play") { send(.open(item.link)) }
      let saved = session.library.items.first { $0.id == item.id }
      Button {
        if let saved {
          session.library.remove(saved)
        } else {
          do { try session.library.save(item) } catch { issue = error.localizedDescription }
        }
      } label: {
        Image(systemName: saved == nil ? "bookmark" : "bookmark.fill").foregroundStyle(tint)
      }
      .buttonStyle(.plain)
      .help(saved == nil ? "Save on this Mac" : "Remove from saved links")
      .accessibilityLabel(saved == nil ? "Save \(item.name)" : "Remove \(item.name) from saved links")
    }.controlSize(.small).padding(.vertical, 4)
  }
}
private struct DeckQueueView: View {
  let session: DeckSession
  let side: DeckSide
  let target: DeckTarget
  let tint: Color
  let play: (DeckQueueItem) -> Void
  @State private var rows: [DeckQueueItem] = []
  @State private var problem: String?
  @State private var refresh = 0

  private var footer: String {
    if !rows.isEmpty, rows.allSatisfy({ $0.action == nil }) {
      return target.player.isBrowser
        ? "Update and reload the Decks extension, then refresh YouTube Music to play songs here."
        : "Spotify isn’t showing Play buttons. Keep its Queue open and refresh."
    }
    let panel = target.player.isBrowser ? "Up next in YouTube Music" : "Spotify’s Queue"
    return "Click a song to play it now on Deck \(side.rawValue). Keep \(panel) open."
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("UP NEXT").font(.caption.bold()).tracking(1).foregroundStyle(tint)
        Spacer()
        Button("Refresh", systemImage: "arrow.clockwise") { refresh += 1 }
          .controlSize(.small)
      }
      if let problem {
        Text(problem).fixedSize(horizontal: false, vertical: true)
        if target.player == .spotify, !AXIsProcessTrusted(),
          let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
          Button("Open Accessibility Settings") { NSWorkspace.shared.open(settings) }
        }
      } else if rows.isEmpty {
        Text("Reading upcoming songs…").foregroundStyle(.secondary)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(rows, id: \.self) { item in
              Button {
                play(item)
              } label: {
                HStack(spacing: 10) {
                  Text(String(item.id)).monospacedDigit().foregroundStyle(tint).frame(width: 22, alignment: .trailing)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).lineLimit(1).help(item.title)
                    if !item.artists.isEmpty {
                      Text(item.artists).lineLimit(1).foregroundStyle(.secondary).font(.caption)
                    }
                  }
                  Spacer(minLength: 4)
                  Image(systemName: item.action == nil ? "play.slash" : "play.fill")
                    .foregroundStyle(tint).accessibilityHidden(true)
                }
                .padding(.vertical, 6).padding(.horizontal, 4).contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .disabled(item.action == nil)
              .accessibilityLabel("Play \(item.title) \(item.artists) on Deck \(side.rawValue)")
              .help("Play \(item.title) now on Deck \(side.rawValue)")
            }
          }
        }.frame(height: 240)
      }
      Divider()
      Text(footer)
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .task(id: refresh) {
      while !Task.isCancelled {
        do {
          let result = try await target.queue(session: session, side: side)
          try Task.checkCancellation()
          rows = result
          problem = result.isEmpty ? "No upcoming tracks found." : nil
        } catch {
          guard !Task.isCancelled else { return }
          problem = error.localizedDescription
          rows = []
          return
        }
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
      }
    }
  }
}
