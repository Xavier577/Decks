import SwiftUI

struct DeckTransport: View {
  let session: DeckSession
  let side: DeckSide
  let target: DeckTarget
  let tint: Color
  @State private var showingLibrary = false
  @State private var busy = false
  @State private var issue: String?
  @State private var page: [DeckBookmark]?
  @State private var query = ""
  @State private var adding = false
  @State private var title = ""
  @State private var address = ""

  var body: some View {
    HStack(spacing: 8) {
      control(.previous, "backward.end.fill", "Previous track")
      control(.toggle, "playpause.fill", "Play or pause")
      control(.next, "forward.end.fill", "Next track")
      if busy { ProgressView().controlSize(.small) }
      Spacer()
      Button {
        showingLibrary = true
      } label: {
        Label("Playlists", systemImage: "music.note.list")
      }
      .controlSize(.small)
      .accessibilityLabel("Deck \(side.rawValue) playlists")
      .popover(isPresented: $showingLibrary) { library }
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
        Button(adding ? "Cancel" : "Add link") { adding.toggle() }
      }
      if adding {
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
            ? "Open replaces the YouTube Music page on this deck and can interrupt playback. Read tab and playback controls need JavaScript from Apple Events."
            : "Playlists open in Spotify Desktop. Selecting a track starts playback on this deck."
        )
        .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(width: 350).padding(16).disabled(busy)
    .onDisappear {
      page = nil; query = ""; adding = false; address = ""; title = ""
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
