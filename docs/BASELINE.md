# Waves baseline · 19 December 2026

**Result.** The upstream source builds on this Mac. All 990 Swift tests passed. The universal ad hoc package passed validation and a five-second pre-consent launch. No live media was captured. Spotify/Pear compatibility, normal playback after release and safe two-source mixing remain open. See [the next checks](TESTING.md) and [the proposed scope](../PLAN.md).

## Source and setup

| Item | Recorded value |
|---|---|
| Original | [JonathanRReed/Waves](https://github.com/JonathanRReed/Waves) · `upstream/main` |
| Public fork | [Xavier577/Decks](https://github.com/Xavier577/Decks) (originally Xavier577/Waves) · `origin/main` |
| Baseline | [a01fe3e4817323a8b700965572ca4e7b79294bd3](https://github.com/JonathanRReed/Waves/commit/a01fe3e4817323a8b700965572ca4e7b79294bd3) on both remotes at setup. Non-shallow clone with 501 reachable commits. |
| Local branch | `planning/weekend-mvp` created from that upstream commit without a tracking branch. No product changes, pushed commits, release or install. |
| Package metadata | 1.9.0, build 26, `com.jonathanreed.Waves`. Evidence is for the source SHA above, not a comparison against a downloaded vendor release. |
| Host | Apple Silicon arm64, macOS 26.5.1 (25F80), Git 2.50.1, Apple Swift 6.3.3, macOS SDK 26.5. Command Line Tools selected. Full Xcode was not selected. |
| Toolchain | `Package.swift` uses tools 6.0 and macOS 14.2. Use a modern Swift 6 toolchain with macOS 26 SDK for this UI. CI also names Xcode 26.3 for the macOS 15 job. No exact minimum Xcode version was established. |
| Credentials | GitHub CLI account verified via GitHub API. Local signing identity enumeration found zero valid identities, including zero Developer ID Application identities. `notarytool` and `stapler` resolved. No credentials were used to sign or submit. |
| Players | Google Chrome and Safari present under Applications. Spotify and Pear Desktop were not found under standard system or user Applications paths. No installation or account sign-in was attempted. |

To reproduce in a new directory after the fork exists, use the exact revision instead of a moving branch tip.

```sh
git clone https://github.com/Xavier577/Decks.git Decks
cd Decks
git remote add upstream https://github.com/JonathanRReed/Waves.git
git fetch upstream main
git switch --no-track -c planning/weekend-mvp a01fe3e4817323a8b700965572ca4e7b79294bd3
git remote -v
git status --short --branch
```

Reviewed `CONTRIBUTING.md`, `.github/PULL_REQUEST_TEMPLATE.md`, `docs/PRODUCT.md`, `docs/DESIGN.md`, release instructions, package manifest, lockfile and the repository's GUI verification notes. No tracked `AGENTS.md` was present. Preserve two-space Swift formatting, keyboard and accessibility behavior, truthful route state and real-hardware checks for audio changes.

## Executed evidence

The initial sandboxed compiler could not write its module cache. Rerunning with normal cache access resolved the error. Interrupted build attempts were restarted. The results below are from completed runs. Tests used temporary HOME and CFFIXED_USER_HOME values. Release checks used an isolated archive and no signing identity or notary profile.

| Command from repository root | Observed result |
|---|---|
| `swift build -j 4 --disable-automatic-resolution` | Passed. The debug build completed after the shared SwiftPM build lock was released. |
| `swift test -j 4 --disable-automatic-resolution --skip RenderedUISmokeTests` | Passed, 988 tests in 26.642 s of test execution. Compiler warning in `Tests/WavesTests/HostedView.swift:25` about an explicit Selector. |
| `swift test -j 4 --disable-automatic-resolution --filter RenderedUISmokeTests` | Passed, 2 tests in 1.861 s for workspace rendering and accessibility/keyboard contracts. |
| `./script/audit-realtime-callback.sh` | Passed the marker-based forbidden-token scan. This is a static check, not profiling. |
| `./script/build_and_run.sh --release-check` | Passed. Production slices built in 198.74 s and 80.03 s. Created and validated an ad hoc app, symbols and local 9,559,808-byte DMG from a clean archive. The script's artifact publication step copies to local `dist/` only. |
| `./script/build_and_run.sh --verify` | Passed existing universal package validation. `lipo -archs` showed x86_64 and arm64 for both main executable and CLI. `codesign -dvv` reported ad hoc signature with no team. |
| `./script/build_and_run.sh --package-smoke` | Passed. The mounted app stayed alive for 5 s, then the harness stopped its own PID. It checked CLI help, expected failure for an absent socket and no session file before consent. This was the launch test in place of a regular launch against the user's preferences. |

The package's source identity record reported the full baseline revision, `trackedDirty=false` and `untrackedBuildInputs=false`. The local image SHA-256 was `b2c8120861d9c6457dfe252654770df5e59a94e9fda5fcfa5d18b6da24259978`. The validation artifacts were moved out of the checkout after verification. The image is **upstream branded, ad hoc and for validation only**. Do not install it over Waves or distribute it. No feature work, user audio capture, notarization, publication, full quality gate, sanitizer run, live latency measurement or Intel runtime test occurred.

## What the evidence supports

**Executed** means a command or automated fixture ran here. **Inspected** means a code path exists. **Upstream only** means an upstream claim still needs local confirmation. **Unsupported** means the required facility is absent from this baseline. **Investigate** means a live condition or remaining ambiguity needs evidence. The [architecture](ARCHITECTURE.md) gives line references. Test IDs point to [manual and automated procedures](TESTING.md).

| Capability | Evidence and limit | Next check |
|---|---|---|
| Active applications and helper grouping | Executed Chromium and Electron parent-path tests. Inspected `getAudibleProcesses` and `discoverRunningApps`. Actual active list unverified. | B3 |
| Spotify desktop | Investigate. No app-specific execution or verified compatibility. | B2–B4 |
| Pear Desktop | Investigate. Electron fixtures do not prove this player's runtime identity or capture. | B2–B4 |
| Chrome, Safari and Apple Music | Upstream describes browser helpers. Chrome grouping tested with fixtures. Actual browser and music playback unverified. | B3 |
| Concurrent applications | Inspected independent controller map and per-app aggregates. Multi-app backend tests passed. No simultaneous live pair tested. | B4 |
| Independent gain, mute and boost | Executed `volumeChangeRampsAcrossTheBufferInsteadOfStepping` and `muteFadesOutOverAboutFiveMillisecondsThenGoesExactlySilent` on render fixtures. Speaker isolation untested. | A3/B4 |
| Independent and shared EQ | Executed `shelfFiltersFavorTheirNamedFrequencyRegion` and `bypassedManagedAndPerAppEqualizersAreBitForBitNeutral`. Confirm with tones and two sources. | A4/B4 |
| Output switching and loss | Executed `deviceChangePlanReconcilesPinnedRoutesInTheSamePassAsADefaultChange` and format-revalidation tests. No physical device change made. | C3 |
| Termination and relaunch | Executed `aTapHeldForAnEarlierProcessDoesNotClaimTheRelaunchedApp` and restoration fixtures. Real helper turnover remains open. | B5 |
| Disable processing and release | Inspected release, retry and opt-out paths. Unsupported as a single two-deck bypass. EQ bypass alone leaves routing active. | B6/C2 |
| Quit and crash recovery | Executed `appStoreShutdownHandsAppsBackBeforeWaitingForAnyWork` and a 100-cycle injected controller lifecycle test. No force-quit or active audio handback test. | C4 |
| Preferences, profiles, device state | Executed `soundProfileSendsOneCompleteIntentPerAppAndPersistsEqualizerAndOutput` plus session normalization and failed-write tests. Fresh install and live relaunch not verified. | C5 |
| Capture privacy | Executed pre-consent smoke and failed-consent-save tests. Inspected TCC fallback. System grant and denial untested. | B1/B2 |
| Intel and older macOS | Universal slices executed through build checks. Upstream only for runtime compatibility outside the host combination. | D4 |
| DJ workspace, crossfader, true high/low-pass, echo, summed limiter | Unsupported in current implementation. No media timeline or per-tab decks. | [Proposed work](../PLAN.md) |

## Constraints that change the plan

- A successful tap creation can coexist with denied capture. Private TCC preflight may change across OS versions. A live gain change is the decisive check.
- Silent routes can skip processing, and fail-open release can restore native app volume. A new fader must survive route replacement and distinguish muted, disappeared and released sources.
- Existing headroom protects individual EQ chains. There is no combined PCM bus, so a crossfader cannot promise limiting after the device sums the apps.
- The upstream app bundle contains an update feed, stable identifier and URL scheme. The support folder and socket also use fixed names. A separate bundle ID alone is insufficient. See [distribution](../PLAN.md#distribution).
- No new hardware defect was established. The automation results do not remove the need for the real-device tests above.

## License and dependency inventory

The [upstream MIT license](../LICENSE) carries © 2026 Jonathan Reed. Keep the complete copyright and permission text in substantial copies and the beta's notices. No notices or existing files were changed in this investigation.

| Dependency in `Package.resolved` | Reviewed terms and handling |
|---|---|
| [Sparkle 2.10.1](https://github.com/sparkle-project/Sparkle/blob/2.10.1/LICENSE) | Linked by the app. Preserve the complete license including the external bsdiff/bspatch, sais-lite and signature verifier notices if bundled. Disabling updates alone does not remove the framework. Verify notices in the shipped product. |
| [swift-testing at 18c42c1](https://github.com/swiftlang/swift-testing/blob/18c42c19cac3fafd61cab1156d4088664b7424ae/LICENSE.txt) | Test dependency. Apache 2.0 with Swift runtime library exception. Preserve applicable notices if redistributed. |
| [swift-syntax 600.0.1](https://github.com/swiftlang/swift-syntax/blob/600.0.1/LICENSE.txt) | Transitive build/test dependency. Same license family and exception. Keep out of the beta payload unless explicitly needed. |

The SwiftPM checkout license files were read locally. Inspect the final packaged contents again when dependencies or packaging change. Replace upstream artwork and identity in a tester candidate while retaining attribution.
