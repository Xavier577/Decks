import AppKit
import Testing
import WavesAudioCore
@testable import Waves

@Suite struct SafariAudioTests {
  @Test func recognizesSystemWebKitImages() {
    let bundle = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc"
    for root in ["", "/System/Volumes/Preboot/Cryptexes/OS", "/System/Volumes/Preboot/Cryptexes/Incoming/OS"] {
      let expected = URL(fileURLWithPath: root + bundle).resolvingSymlinksInPath().path
      #expect(SafariAudioHelper.bundlePath(for: root + bundle + "/Contents/MacOS/com.apple.WebKit.GPU") == expected)
    }
  }

  @Test func rejectsLookalikeWebKitExecutables() {
    let suffix = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU"
    #expect(SafariAudioHelper.bundlePath(for: "/tmp/impostor" + suffix) == nil)
    #expect(SafariAudioHelper.bundlePath(for: "/tmp/com.apple.WebKit.GPU") == nil)
    #expect(SafariAudioHelper.owner(of: routeTestIdentity("com.apple.WebKit.GPU")) == nil)
  }

  // Read-only integration check. Run while Safari is playing audio. No process
  // tap or permission request is needed to resolve HAL object ownership.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["DECKS_CHECK_SAFARI"] == "1"))
  @MainActor func resolvesLiveSafariWithoutCapturing() async throws {
    let backend = WorkspaceAudioControlBackend()
    let audible = await backend.getAudibleProcesses()
    let capture = await AppRuntimeDiscovery.captureRunningApplications(currentBundleID: nil)
    let apps = AppRuntimeDiscovery.discoverRunningApps(
      from: capture, currentBundleID: nil, audiblePIDs: audible.pids,
      audibleParentBundlePaths: audible.parentBundlePaths)
    let safari = try #require(apps.first { $0.bundleID == "com.apple.Safari" })
    let identity = try #require(safari.runtimeIdentity)
    let helpers = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WebKit.GPU")
    for helper in helpers {
      guard let info = RuntimeProcessIdentity.captureLive(pid: helper.processIdentifier) else { continue }
      if helper.localizedName?.hasPrefix("Mail ") == true {
        #expect(!SafariAudioHelper.matches(target: identity, helper: info))
      }
    }
    let ids = try #require(audible.safariHelpers[identity.lifetime])
    #expect(!ids.isEmpty)
    #expect(safari.isProducingOutput)
    let target = try await backend.resolveProcessTarget(for: safari)
    let resolved = Set(target.processes.compactMap { $0.runtimeIdentity?.lifetime.pid })
    #expect(ids.isSubset(of: resolved))
    try await backend.revalidateProcessTarget(target, for: safari)
  }
}
