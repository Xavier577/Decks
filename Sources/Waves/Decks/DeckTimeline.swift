import SwiftUI

struct DeckTimeline: View {
  let session: DeckSession
  let side: DeckSide
  let target: DeckTarget
  let tint: Color
  let busy: Bool
  let send: (DeckCommand) -> Void
  @State private var sample: DeckPosition?
  @State private var updated = Date()
  @State private var unavailable: String?
  @State private var offersSetup = false
  @GestureState private var drag: DeckPosition.Seek?
  @FocusState private var focused: Bool

  var body: some View {
    Group {
      if let track = drag?.track ?? sample {
        TimelineView(.periodic(from: .now, by: 0.25)) { clock in
          let elapsed = drag?.milliseconds ?? track.elapsed(after: clock.date.timeIntervalSince(updated))
          HStack(spacing: 6) {
            Text(DeckPosition.clock(elapsed)).foregroundStyle(tint)
            Text("/ " + DeckPosition.clock(track.duration)).foregroundStyle(.secondary)
            bar(track, elapsed)
            Text("−" + DeckPosition.clock(track.duration - elapsed)).foregroundStyle(.secondary)
              .help("Time remaining")
          }
          .font(.system(size: 11, weight: .medium, design: .monospaced))
        }
      } else if offersSetup {
        HStack(spacing: 5) {
          Image(systemName: "clock")
          Text("Set up").font(.caption)
          DeckBrowserSetup(bridge: session.browsers, browser: target.player)
          Spacer(minLength: 0)
        }
      } else {
        HStack(spacing: 5) {
          Image(systemName: "clock")
          Text(unavailable ?? "Reading song position…").lineLimit(1)
          Spacer()
        }
        .font(.caption).foregroundStyle(.secondary)
        .help(unavailable ?? "Waiting for the player")
      }
    }
    .frame(height: 18)
    .task(id: busy) {
      guard !busy else { return }
      while !Task.isCancelled {
        if drag == nil {
          do {
            let next = try await target.position(session: session, side: side)
            try Task.checkCancellation()
            if drag == nil {
              sample = next
              updated = Date()
              unavailable = nil
              offersSetup = false
            }
          } catch is CancellationError {
            return
          } catch {
            guard !Task.isCancelled else { return }
            if drag == nil {
              sample = nil
              unavailable = error.localizedDescription
              offersSetup = target.player.isBrowser && (error as? DeckError)?.offersBrowserSetup == true
            }
          }
        }
        do {
          try await Task.sleep(for: .seconds(unavailable == nil ? 1.25 : 6))
        } catch { return }
      }
    }
  }

  private func bar(_ track: DeckPosition, _ elapsed: Int) -> some View {
    GeometryReader { layout in
      let span = max(1, layout.size.width - 10)
      let x = 5 + span * CGFloat(elapsed) / CGFloat(track.duration)
      ZStack(alignment: .leading) {
        Capsule().fill(.white.opacity(0.16)).frame(height: 4)
        Capsule().fill(tint).frame(width: x, height: 4)
        Circle().fill(tint).frame(width: 10, height: 10).offset(x: x - 5)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .updating($drag) { value, state, _ in
            state = (state?.track ?? track).seek(fraction: (value.location.x - 5) / span)
          }
          .onEnded { value in
            focused = true
            let start = drag?.track ?? track
            send(.seek(start.seek(fraction: (value.location.x - 5) / span)))
          }
      )
    }
    .focusable().focused($focused)
    .onKeyPress(.leftArrow) {
      adjust(track, elapsed, -1); return .handled
    }
    .onKeyPress(.rightArrow) {
      adjust(track, elapsed, 1); return .handled
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Deck \(side.rawValue) song position")
    .accessibilityValue("\(DeckPosition.clock(elapsed)) of \(DeckPosition.clock(track.duration))")
    .accessibilityAdjustableAction { direction in
      adjust(track, elapsed, direction == .increment ? 1 : -1)
    }
    .help("Click or drag to seek. Use the arrow keys to move one second.")
    .disabled(busy)
  }

  private func adjust(_ track: DeckPosition, _ elapsed: Int, _ seconds: Int) {
    send(.seek(.init(track, to: elapsed + seconds * 1000)))
  }
}
