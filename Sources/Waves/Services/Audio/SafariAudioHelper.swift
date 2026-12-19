import Darwin
import Foundation
import WavesAudioCore

/// Safari delegates media playback to a system WebKit XPC process. Mail
/// and other apps use the same executable, each with a different owner.
/// Never identify the client by a display name or an executable alone.
enum SafariAudioHelper {
  private static let bundle = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc"
  private static let executable = bundle + "/Contents/MacOS/com.apple.WebKit.GPU"
  // A running WebKit process may still map the incoming OS image while
  // /System/Library already resolves to a different image.
  private static let systemBundles = Set(
    [
      "", "/System/Volumes/Preboot/Cryptexes/OS", "/System/Volumes/Preboot/Cryptexes/Incoming/OS",
    ].map { URL(fileURLWithPath: $0 + bundle).resolvingSymlinksInPath().path })

  // This optional macOS SPI is looked up on the control path only. If absent,
  // skip external helpers rather than claiming another application's audio.
  private static let responsiblePID = dlsym(
    UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"
  ).map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }

  static func bundlePath(for path: String) -> String? {
    guard path.hasSuffix(executable) else { return nil }
    let actual = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    return systemBundles.first { actual == $0 + "/Contents/MacOS/com.apple.WebKit.GPU" }
  }

  static func owner(of helper: AppRuntimeIdentity) -> pid_t? {
    guard helper.signingIdentity.identifier == "com.apple.WebKit.GPU",
      helper.signingIdentity.designatedRequirement == #"identifier "com.apple.WebKit.GPU" and anchor apple"#,
      bundlePath(for: helper.executablePath) == helper.outerBundlePath,
      let owner = responsiblePID?(helper.lifetime.pid), owner > 0,
      owner != helper.lifetime.pid
    else { return nil }
    return owner
  }

  static func matches(target: AppRuntimeIdentity, helper: AppRuntimeIdentity) -> Bool {
    guard target.signingIdentity.identifier == "com.apple.Safari",
      target.signingIdentity.designatedRequirement == #"identifier "com.apple.Safari" and anchor apple"#,
      target.executablePath == target.outerBundlePath + "/Contents/MacOS/Safari",
      target.outerBundlePath.hasSuffix("/Safari.app")
    else { return false }
    return owner(of: helper) == target.lifetime.pid
  }
}
