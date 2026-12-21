import AppKit
import SwiftUI

@MainActor
final class DeckDelegate: NSObject, NSApplicationDelegate {
  let session = DeckSession(presetDefaults: .standard)
  private var quitting = false

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !quitting else { return .terminateLater }
    quitting = true
    session.browsers.stop()
    let deadline = Task {
      try? await Task.sleep(for: .seconds(5))
      if !Task.isCancelled, quitting {
        quitting = false
        sender.reply(toApplicationShouldTerminate: true)
      }
    }
    Task {
      await session.stop()
      deadline.cancel()
      if quitting {
        quitting = false
        sender.reply(toApplicationShouldTerminate: true)
      }
    }
    return .terminateLater
  }
}

struct DeckApp: App {
  @NSApplicationDelegateAdaptor(DeckDelegate.self) private var delegate

  var body: some Scene {
    Window("Decks", id: "local-mixer") {
      DeckWorkspace(session: delegate.session)
        .preferredColorScheme(.dark)
        .frame(minWidth: 830, minHeight: 610)
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1040, height: 740)
    .windowResizability(.contentMinSize)
    .commands { CommandGroup(replacing: .newItem) {} }
  }
}
