# Decks roadmap

**Current build · v0.5.5** — [Playback and playlists](https://github.com/Xavier577/Decks/pull/4) shipped to the local test Mac. We confirmed that selecting a song in **Up next** starts playback on the intended Spotify Desktop or YouTube Music deck. See the [local setup and listening guide](docs/LOCAL_DECKS.md).

**Next up · [v0.6 DJ workspace · issue #5](https://github.com/Xavier577/Decks/issues/5)**

The goal is to play a set from one window. Keep A on the speakers, choose the next song for B, listen to B in headphones, bring it into the mix and prepare A again. Keep the existing ability to mix two different streaming players throughout the roadmap.

## v0.6 · DJ workflow and interface

**Start with the music browser.** Reuse the saved links in `DeckLibrary` and the queue actions in `DeckTransport` and `DeckPlayback`. Show both players in one searchable view. Try Spotify on A and YouTube Music on B, then swap the assignments. This first step should work on the current single-output setup.

| Work | Acceptance check |
|---|---|
| Performance layout | Put the two deck transports around a central mixer with EQ, FX, stems, channel faders, crossfader and master level. Keep the library below and clearly mark which deck the audience can hear. |
| Music selection | Combine saved tracks, playlists, loaded page links and Up next rows. Show the source on each row. Offer **Load A** or **Load B** where the player can prepare a track. Label actions that immediately **Play** or **Open** a song. Guard against replacing an audible track and reject a selection that changed under the pointer. |
| Headphone cueing | Route the selected deck to headphones before its channel fader and crossfader. Give the DJ independent cue level and master monitoring. Test a separate cue destination, including a multichannel interface. Keep the main mix usable when no separate output exists. |
| Waveforms and timing | Stack live waveforms on a common time scale. Show elapsed and remaining time and estimated BPM. Leave uncertain estimates blank and distinguish played audio from upcoming audio. |
| Hot cues and shortcuts | Set, jump to and clear cue points for the current song. Invalidate them when the song changes. Measure seek delay for each player. Support deck selection, cueing, play/pause and crossfading from the keyboard without intercepting text entry. Include VoiceOver labels and Reduce Motion behavior. |

**Listening test** — Complete an A → B → A transition without leaving Decks after player setup. Confirm the incoming deck is audible only in headphones until faded in. Repeat with the players reversed. Disconnect the headphones during preview and verify that the preview stays off the speakers. Test master output loss separately and check that levels, EQ, effects and stem settings survive recovery.

**Playback boundary** — Each streaming deck still needs its own controllable player. A shared browser can offer only the songs and actions that player exposes. Keep unavailable targets visibly disabled. Verify headphone isolation, timing drift and recovery on hardware before marking cueing complete.

## v0.7 · Native playback engine

- [ ] Load local MP3, WAV, FLAC and AAC files into two independent players. Load either deck from one library and allow a local track to mix with an external player.
- [ ] Analyze full tracks off the audio thread. Display overview waveforms, beat grids and cue positions before playback.
- [ ] Add tempo adjustment, pitch control, beat alignment and sync. Verify alignment over sustained playback at different tempos.
- [ ] Implement beat-accurate loop in/out, hot cues, jog, pitch bend and scratching. Test repeated jumps and loop boundaries for clicks and drift.

**Listening test** — Prepare two songs from the same local library, align them, loop one deck and cue the next transition without a second music app. Retest the v0.6 streaming workflow.

## v0.8 · Hardware and streaming integrations

- [ ] Map Core MIDI controller knobs, faders, jog wheels and performance pads to the same actions as the UI and keyboard. Test disconnect, reconnect and control pickup without sudden level jumps.
- [ ] Investigate official streaming integrations, starting with Spotify and YouTube Music. Record available authorization, catalog access, concurrent playback, transport controls and provider restrictions before promising support.
- [ ] Expand effects and performance pads. Check effect tails, gain, latency and CPU load with both decks and live stems active.

**Performance test** — Run a set using a physical controller, recover from a controller disconnect using the keyboard, and document which features each tested source supports.

---

## Earlier milestones and engineering history

The original two-day scope, estimates and release gates below describe how Decks started. The roadmap above sets current priorities. Unfinished listening and distribution checks remain open.

### Weekend MVP · Mix two Mac apps

**Recommendation for review, 19 December 2026.** Build a local two-deck demo first. Give the listener one clear win within a minute of setup — start two players, put one on each side and slide smoothly from one song to the other. Keep the current SwiftUI app, routing engine and EQ. Use a linear crossfader for the first test. Defer a true DJ filter and public distribution until the audio and signing gates below pass.

**Local implementation update · 19 December 2026.** [Build and test Decks](docs/LOCAL_DECKS.md) on the feature branch. The initial two-deck slice uses a dedicated session and the existing backend, with no durable controls. Source changes require bypass. The local build supports changing the shared output during playback. Live Spotify and Pear verification is pending. The original milestones below remain open until their full acceptance checks pass.

- [x] Isolate the local app identity and keep upstream updates and persistence out of the test run.
- [x] Implement two source selectors, shared output selection, independent volume, mute, three-band EQ, bass cut, meters, reset and a linear crossfader.
- [x] Allow either deck to run alone at unity gain, with only its own controls enabled. Check the signed WebKit helper and its owner for Safari audio.
- [x] Exercise both renderers, route replacement, source loss, rollback, rapid changes and bypass with deterministic fixtures.
- [x] Confirm single-deck use and crossfading in a browser listening session. See the [test log](docs/TESTING.md#result-log).
- [x] Switch the live output for one or both decks and test recovery from a failed change with simulated devices.
- [x] Recover the current mix on the available Mac default when the selected output disconnects. Exercise delayed defaults, muted routes and manual retry with simulated hardware.
- [ ] Retest a physical TV disconnect during playback with the 0.2.1 fallback.
- [ ] Verify real Spotify and Pear playback, physical output and normal audio restoration on the test Mac.

The [baseline](docs/BASELINE.md) records what ran. The [architecture walkthrough](docs/ARCHITECTURE.md) follows the existing signal. The [testing card](docs/TESTING.md) defines acceptance checks.

## v0.4 · Visual experience

The local 0.4.3 build combines the visual milestone with the optional [live stems experiment](docs/DECKS_STEMS.md). The following implementation checks are separate from hands-on device and release acceptance. See the [listening guide](docs/LOCAL_DECKS.md) for a two-player walkthrough.

- [x] Scroll the last 3.2 seconds of incoming audio independently on A and B.
- [x] Show a 32-band spectrum per source using off-thread Accelerate FFT analysis.
- [x] Offer opt-in track metadata and provider artwork where available, falling back to the player icon.
- [x] Estimate BPM from onsets on each input and leave uncertain readings blank.
- [x] Redesign the two-deck workspace around track headers, visual monitors and a shared crossfader.
- [x] Apply built-in EQ curves and save, recall or delete named three-band presets across both decks.
- [x] Include optional vocal separation, role pairing and spectral cleanup in the same local build.

## v0.5 · Player controls and playlists

- [x] Add previous, play/pause and next to a live Spotify Desktop or YouTube Music deck. Require a unique YouTube Music tab in the selected browser.
- [x] Save, search and open named playlist and track links locally. Keep Spotify and YouTube Music entries separate.
- [x] Offer an explicit scan of links on the current YouTube Music page when browser scripting is available.
- [x] Add independent per-deck timelines with drag previews, guarded seeks, total duration and a remaining-time countdown.
- [x] Display upcoming songs from Spotify Desktop’s open Queue panel on demand. Keep cover selection separate.
- [x] Package a YouTube Music extension for Chrome and temporary Safari testing. Support playback, metadata, artwork, seeking and loaded queue and playlist rows through a paired local connection.
- [x] Play a selected Up next row on its own deck using Spotify Desktop’s Play button or the paired YouTube Music extension.
- [x] Confirm live Up next playback on Spotify Desktop and YouTube Music with v0.5.5.
- [ ] Verify browser permission errors and paused source recovery on the listening Mac.
- [ ] Browse signed-in libraries and playlist contents directly in Decks. Investigate provider authorization, pagination and revocation before storing account data.

See the [local playback checklist](docs/LOCAL_DECKS.md#connect-youtube-music-in-055).

## Product and scope

Everyday listeners who use Spotify, Pear Desktop, Music or a browser cannot easily blend two apps or change one app's tone without affecting the rest of the Mac. This companion lets them keep their existing accounts, queues and playback controls. The longer-term design has three uses — enhance a familiar track, experiment with effects, and mix two independent players. The weekend experience should prove the third, with a small part of the first.

A listener can put two distinct playing apps on A and B, route both to one output, lower the bass on the outgoing song, move the fader and get back to ordinary playback. A single-source listener can still use per-app level and EQ. The player owns playback throughout. No login, catalog, streaming client, audio recording, playback timeline, permanent branding or new runtime is in scope.

**Engineering rules.** Keep changes small and reversible. Use the existing Swift 6, SwiftUI and Core Audio boundaries. Require a verified process identity and managed route before showing control. Keep disk writes, actor calls, allocation and blocking work outside render. Preserve cleanup even when a feature fails. Count a hardware capability only after a recorded live test.

### What fits in two days

| Area | Existing capability | Weekend decision and gap |
|---|---|---|
| Discovery and selection | Running-output index, helper families, app icons, route diagnostics | P0. Add two unique slots with clear pending, managed, unavailable and released states. Verify actual app pairs first. |
| Level, mute and output | Independent route intents, ramps, per-app device UIDs | P0. Keep base controls separate from the blend. Coordinate a single deck output without changing the Mac default. |
| Blend and recovery | Independent controllers and checked shutdown | P0. Add transient paired gain, safe detach, reset and a session-wide return to normal playback. These are new behaviors. |
| Sound shaping | 3/8-band EQ, presets, per-route activity | P0. Reuse simple EQ and its low shelf. Label the minimum setting **Bass cut**. Keep advanced editing in Sound. Surface existing activity when cheap. |
| Interface | Native mixer, menu, preferences, keyboard, VoiceOver | P0. Add one deck workspace. Defer a full visual rewrite. |
| Creative filter | Shelves and peaks only | Move true low-pass/high-pass from P0 to the next build. It needs new coefficient math, bypass smoothing and stability tests. |
| Delivery | Upstream universal build and release gates | P0 for external testing. A verified local demo is practical without credentials. A signed download depends on separate packaging and a valid Developer ID. |
| Extra effects | No delay line or shared mix bus | P1 after stabilization. Echo first, then reverb, spectrum, deck recall and dedicated shortcut bindings. Keep existing presets and shortcuts where safe. |

**Capacity assumption.** One engineer, two eight-hour days. The local track below budgets 15 hours plus one hour of contingency. This is an optimistic estimate for a developer already familiar with Swift concurrency and Core Audio. The full original P0 adds at least 4–6 hours of filter work, 4–8 hours of packaging and clean-machine testing, and more time for a complete redesign. Signing enrollment, notarization queues and unavailable hardware are outside those estimates. If the first live pairing fails, spend the remaining time on capture and restoration. Show single-source EQ only as a fallback experiment. Do not describe it as a working DJ mixer.

## Proposed architecture

```mermaid
flowchart TD
  View[Deck workspace] --> Store[AppStore and transient DeckSession]
  Store -->|Select, volume, mute, EQ, output| Intent[Existing app intent coordinator]
  Store -->|Latest blend and assignment generation| Pair[One coalesced mix update]
  Intent --> Backend[WorkspaceAudioControlBackend actor]
  Pair --> Backend
  Backend -->|Validate ownership and apply factor| A[Existing app controller A]
  Backend -->|Validate ownership and apply factor| B[Existing app controller B]
  Backend -. route health and cached levels .-> Store
  Intent -->|Accepted base edits only| Disk[Existing persistence]
  Store -->|Bypass or exit| Release[Stop new deck work and release owned routes]
  Release --> Backend
```

**State contract.** Add one small session value owned by the main-actor store. Each slot holds a logical app ID, its confirmed lifetime, route status and a reference to the original settings needed for reset. Keep one normalized position, one shared output choice, a session generation and a bypass state. Resolve rows from the live snapshot. Avoid copying the entire `AudioApp` model into a second store. Keep assignment and fader position in memory. The backend owns controller references and effective factors. UI code never touches taps.

**Activation.** Offer running-output candidates, with disabled reasons for conflicts, ambiguous ownership or monitoring-only routes. Never select the mixer itself. Reject a second instance of the same logical family, including two browser tabs. Use ordinary app intents to establish local routes at their base settings. Preserve a snapshot of the pre-session route and base controls. One source alone stays at its base gain and the fader is disabled. Arm blending explicitly once both local routes and a common output are confirmed. Initialize at center and ramp in. If a second attach fails, leave the first unchanged and offer retry.

**Ownership.** For v0.1 use a clean, separately identified beta session. Keep automatic profile application, adaptive gain, boosts above 1× and competing external controllers out of deck mode. Reject existing incompatible configurations with a clear action to resolve them. Never silently change stored preferences. Only the two selected apps may be managed in that session. Prevent ordinary rows, hotkeys, profiles, device-memory restores and the menu from creating unrelated routes while active. Use the existing menu to open the workspace and show route health. A pre-existing unrelated managed route blocks entry until the user resolves it.

### Signal and gain

```mermaid
flowchart LR
  A[Tap A] --> EQA[Headroom and existing EQ A]
  EQA --> GA[Base A × mute ramp × factor A]
  GA --> MA[Meter A and output map]
  B[Tap B] --> EQB[Headroom and existing EQ B]
  EQB --> GB[Base B × mute ramp × factor B]
  GB --> MB[Meter B and output map]
  X[Crossfader x] -->|1 minus x| GA
  X -->|x| GB
  MA --> HW[Same output via macOS]
  MB --> HW
```

1. **Blend law.** For finite x clamped to [0,1], use A = 1 − x and B = x. Ignore invalid values. At center each side is −6.02 dB. Two unrelated equal-level songs may sound about 3 dB quieter together there. Equal power, A = cos(πx/2), B = sin(πx/2), better maintains unrelated energy but coherent peaks can sum to +3.01 dB at center. Defer it until measured headroom or a real bus exists. Use exact zero at endpoints.
2. **Keep the level independent.** Multiply the existing requested level by a temporary per-controller factor before the current ramp in `PerAppTapController.swift:1224`. Leave `desiredVolume`, boost, mute, adaptive policy and the EQ headroom algorithm intact. Base .8 on A and .4 on B becomes .4 and .2 at center. Repeated sweeps must never compound or persist the result. Do not issue two volume edits per drag sample or reuse adaptive gain, which is bounded in dB and cannot express exact silence.
3. **Update safely.** Send one versioned pair to the backend, following the nonpersistent pattern of `WorkspaceAudioControlBackend.swift:1012–1028`. Keep at most one update in flight and the latest pending value. Flush the last drag value. Validate both IDs, lifetimes, local controllers and generation before submission. Update queue-confined scalars on each controller's existing serial queue. Seed replacements before making them audible. Reset stale factors on detach. No new render-thread tasks, locks, timers or logging.
4. **Allow for independent clocks.** Pair validation is not sample synchronization. During a fast sweep one controller may run ahead. Linear weights bound the steady sum only for bounded inputs, unity-or-lower base gain and aligned factors. Existing final clamps operate before the system sum. Test skew and correlated peaks, disable boosts, and hold back release if output clips. Prefer a measured safety trim or staggered attenuation before gain increases if needed. No claim of global peak protection. A true limiter requires aligned per-source buffers, one summing render owner, clock/drift handling and limiting after the sum.
5. **Reset and loss.** A deck reset restores its entry volume, mute and EQ, preserving its source and the other deck. Center resets only the fader. If a selected app disappears, freeze the surviving factor, mark the missing side unavailable and offer explicit solo or reassignment. Never promote the survivor to full volume automatically. Require revalidation on relaunch. A released player may resume native output independently. Warn immediately.
6. **Bypass.** Label the action “Return to normal audio” and warn that original app levels may be louder. Invalidate pending updates, suppress automatic reattachment, hand back both owned routes through checked release, and verify no silent holds remain before reporting success. A partial failure stays visible with retry and quit options. Setting the fader to unity leaves EQ, mute and tap ownership in place. Do not use persistent app exclusion for temporary bypass. Explicit resume revalidates both sources. Quit must keep upstream's bounded shutdown path.

### Interface

Use the existing dark materials, system typography and native focus behavior. Lead with two equally sized source strips and a wide horizontal A–B fader. Reserve the accent for active signal and interaction. Keep advanced settings out of the main gesture area.

- **MainWindowView → DeckWorkspaceView.** Header with temporary text identifier, shared output selector, return-to-normal action and Settings. Show setup or permission repair instead of enabled controls while gated.
- **DeckStripView × 2.** Source picker, icon, parent name, route status and cached activity. Reuse `AppVolumeSlider`, mute and three EQ controls. Expose the low shelf minimum as Bass cut and restore its previous setting on a second press. If advanced EQ is active, open the existing editor instead of silently replacing that curve. Include per-deck reset.
- **CrossfaderView.** Large native slider, keyboard steps, a center button and explicit A/B contribution text. Disable until armed. Announce loss of control through VoiceOver. Do not display a fabricated master meter. Preserve Reduce Motion and non-color status cues.
- **Sound and menu bar.** Reuse `SoundWorkspaceView` for presets and eight bands. Reuse the popover for reopening, quick status and bypass. Existing per-app controls must agree with the same base state. Leave room for a later filter only when functional.

## Implementation tracker

Times are engineering estimates, excluding approvals, external services and unattended build time. Paths use `Sources/Waves/` unless a module is named. Check IDs refer to the [test card](docs/TESTING.md). The local two-deck slice is approved. Keep external delivery separate.

### Day 1 · Prove control and blending (8 h)

- [x] **M0 · Establish upstream evidence.** See [baseline](docs/BASELINE.md) for the build, suites, package and remaining hardware checks. The next item is the live proof.
- [ ] **M1 · P0 · Isolate the local candidate (2 h).** Depends on M0. Reuse SwiftPM and bundle assembly. Create a local-only packaging entry point `script/build_beta.sh` and a shared beta storage identifier. Adjust `App/WavesComposition.swift`, `Services/Persistence/JSONPersistenceEngine.swift`, `Services/Control/ControlServer.swift`, `Services/UpdaterService.swift` and `App/WavesApp.swift`. Use a separate temporary ID, app name and support path. Omit upstream update and URL registration and disable optional automation. No upstream defaults or migrated consent. Verify two copies coexist and the beta has no update feed, using B1 and D4's identity checks.
- [ ] **M2 · P0 · Prove two real sources (1 h).** Depends on M1 and tester consent. Reuse existing rows, diagnostics and EQ with no new product files. Log results in `docs/BASELINE.md` for B2–B4 and normal quit in C4. Require simultaneous independent mute and restoration. If the preferred apps are absent, test two distinct browser apps with local tones and explicitly limit the claim. If no pair works, stop deck development and investigate process resolution.
- [ ] **M3 · P0 · Bind unique decks (2 h).** Depends on M2. Add `Stores/DeckSession.swift`, `Stores/AppStore+Decks.swift` and `DeckSessionTests.swift`. Change `Stores/AppStore.swift` and reuse `AppStore+AppIntents.swift` for ownership. Define assignment, loss, reset snapshots and the versioned pair contract in `WavesAudioCore/Backend/AudioBackendContracts.swift`. Reject duplicate, stale, ambiguous or non-local assignments. Check A6/B5 with a delayed fake backend. No automatic assignment on relaunch.
- [ ] **M4 · P0 · Render the blend (3 h).** Depends on M3's contract. Add pure `WavesAudioCore/Audio/Crossfade.swift` and `CrossfadeTests.swift`. Extend `AudioControlBackend.swift`, preview and test conformers, `Services/Audio/WorkspaceAudioControlBackend.swift`, `PerAppTapController.swift` and `TapRenderChainTests.swift`. Publish a coalesced pair, validate ownership and seed replacements. Reuse the level ramp. Pass A2, A3, A5 and C1. Verify no fader-induced JSON changes, controller rebuilds or stale gain on replacement.

### Day 2 · Make it safe to use (7 h plus 1 h reserve)

- [ ] **M5 · P0 · Release, reset and output changes (2.5 h).** Depends on M3–M4. Extend `AppStore+Decks.swift`, `AppStore+SessionLifecycle.swift` and backend route maintenance and controller cleanup extensions. Reuse per-app target intents and checked release. Add `DeckLifecycleTests.swift`. Move both apps to a prevalidated UID, check each result and roll back the first if the second fails. Show partial failure if rollback fails. Reject new work during bypass. Verify A6/C2–C5 including refresh while bypassed, force quit and no survivor gain jump.
- [ ] **M6 · P0 · Give the mix one surface (2 h).** Depends on M3's interface. Reuse `MainWindowView.swift`, `AppVolumeSlider.swift`, `MenuBarMixerView.swift` and `SoundWorkspaceView.swift`. Add `Features/Mixer/DeckWorkspaceView.swift` with two reusable strips and native fader. Bind the existing shelf, preset, meter and mute APIs. Hide incompatible actions. Add hosted cases in `RenderedUISmokeTests.swift`. Verify A4, C1, C2 and C6, including keyboard-only operation. Cut custom styling and new menu controls before cutting safety.
- [ ] **M7 · P0 · Decide whether to demo (2.5 h).** Depends on M4–M6. Reuse test suites and quality scripts. Record results in `docs/TESTING.md`, no new source files planned. Rerun A1–A6 and live B/C cases on the declared pair and wired output. Soak and compare D1, measure D2 if equipped. Require no new regressions, duplicate audio, clipping on fixtures, lost control without warning or failed handback. Spend reserve on defects. If any critical case remains open, present a non-audio UI walkthrough only.

### Separate delivery and effects tracks

- [ ] **M8 · P0 for external testers · Package a distinct beta (4–8 h plus credential lead time).** Depends on M1 and a valid signing identity, with M7 required before delivery. Extend `script/build_beta.sh` and add `release/beta-metadata.json`, a notices resource and `script/verify_beta.sh`. Reuse architecture checks, resource copying, inside-out signing and DMG validation from `script/build_and_run.sh`. Follow [distribution](#distribution). Require D3–D4 equivalents on the candidate, plus B–C on a second Mac. Keep local if any gate fails.
- [ ] **M9 · P1 · Add a DJ filter (4–6 h).** After M7, add `WavesAudioCore/Audio/DeckFilterDSP.swift`, `DeckFilterTests.swift` and a native slider in the deck strip. Reuse controller setup and per-channel history patterns from `EqualizerDSP.swift`. Left sweeps low-pass, center is dry, right sweeps high-pass. Clamp cutoff below Nyquist, smooth changes and crossfade bypass. Test impulse response, sweeps at A3 rates, rapid center crossings, reset after silence and independent decks. Require stable, finite output and transparent settled center.
- [ ] **M10 · P1 · Try one echo (4–8 h).** After M9 and fresh profiling, add `WavesAudioCore/Audio/DeckDelayDSP.swift` and impulse tests. Allocate a bounded per-channel ring at setup, limit feedback below unity, ramp wet gain and clear on route loss. Insert before final gain so deck mute silences tails. Verify repeat spacing, decay, dry null, mute, sample-rate rebuild and D1. Keep it out if it degrades the callback budget.

**Critical path.** Isolated identity → two live sources → ownership contract → render gains → checked release and UI integration → sustained real playback → signed package and clean-machine test. Begin checking credentials immediately. If day 1 slips, cut output changes during a mix and support a single confirmed wired default for the demo. Document this reduction and do not claim output switching passed.

### Parallel work after approval

| Owner | Exclusive edits | Shared boundary and dependency | Merge and verify |
|---|---|---|---|
| State and integration | `Stores/`, backend protocol and contracts, preview and common doubles | Freeze deck snapshot, versioned pair and release result first | Merge M3 first. Run A6 against fakes. Integrate store side of M5 last. |
| Audio | `Services/Audio/`, `WavesAudioCore/Audio/`, render and route tests | Consume M3's contract. Own the backend half of M5. | Merge M4 then M5 backend. Run A2–A5 and callback audit. |
| Interface | `Features/Mixer/`, hosted and accessibility tests | Use snapshots and actions from M3. Work with preview data while audio lands. | Merge M6 after contract. Run C1/C6 and rendered tests. |
| Packaging and QA | `script/`, `release/`, resources, app entry point, updater and persistence paths, evidence docs | Start M1 first. Leave `Stores/` integration to state owner. | Verify isolated identity before M2. Package the exact integrated revision after M7 and repeat D4. |

One owner merges and runs all live audio tests sequentially. No two builds should own the same player simultaneously.

## Distribution

**Current decision — local testing only.** This machine produced a working ad hoc universal upstream package. It has no valid Developer ID Application identity. The installed notary tools do not establish account access. Keep the upstream package out of tester hands. Use supervised testing on the development Mac, or a developer's own local build of an approved candidate, until external delivery passes the following checks.

1. **Choose a temporary beta identity.** Use a unique app filename, provisional reverse-DNS bundle and helper IDs controlled by the team, independent version/build, icon, visible name, diagnostics, tap labels, aggregate prefix, login item, defaults, support folder and socket. Omit the `waves` URL scheme, upstream menu/update links, cask and Stream Deck integration. Keep the MIT attribution and applicable third-party notices in Resources and About. Ensure no stale Sparkle keys, feed URL, check actions or automatic startup. Smoke-test with upstream installed and network observation.
2. **Preserve packaging safeguards.** `release/metadata.json` pins upstream bundle, team, designated requirement, release authority and Sparkle key. `script/build_and_run.sh:174–195,980–1007,1156,1698–1742` enforces them or writes upstream values. A shell-variable rename cannot deliver a safe fork. Use a separately verified beta recipe with owned metadata and no upstream credentials. Retain the audio usage description, audio-input entitlement, privacy manifest and SwiftPM resource bundle. Review the private TCC preflight and its public fallback on denial and grant. Never depend on it to grant access.
3. **Target compatible machines.** The package floor is macOS 14.2. Use Swift 6 with a macOS 26 SDK, e.g. the verified CLT environment in [the baseline](docs/BASELINE.md) or CI's Xcode 26.3 configuration. Build and merge arm64 and x86_64 slices if distributing universally. Begin with the actually tested Apple Silicon OS/device combination. Add Intel and other OS versions only after live results.
4. **Sign and test a separate candidate.** Once authorized credentials exist, sign nested components and then the app with the team's Developer ID Application, hardened runtime, correct entitlements and secure timestamps. Assemble a DMG containing the beta and Applications link, sign it and follow [Apple’s notarization procedure](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Submit the exact image with `xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait`. Require Accepted, staple and validate the DMG, then verify the mounted app and Gatekeeper assessments below. This phase performs no submission or distribution.

```sh
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
codesign --verify --strict "$DMG"
codesign --verify --deep --strict "$APP"
spctl --assess --type execute --verbose "$APP"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
```

5. **Install like a tester.** Use a clean Mac and a normally downloaded, quarantined copy. Drag the unique app to Applications, open it, read the explanation, approve system audio capture only if desired, start both players, and check bypass and quit. Keep Gatekeeper enabled. Record an exact build hash, known-good combinations, feedback path and uninstall steps. No auto-update in v0.1. Use manual signed replacements once distribution is authorized.

## Risk and acceptance decision

| Failure | Mitigation and evidence required |
|---|---|
| A player appears yet its audio is silent or doubled | Test the real family and helpers in B3/B4, including playback changes. Distinguish protected content, conflict, denial and routing error. Do not promise provider compatibility based on discovery. |
| Device churn revives a silent deck or loses the user's output | Seed new controllers before activation, verify common target, invalidate stale commands and show a recovery message. Run A6/C3, including USB and Bluetooth separately. |
| Dragging floods the render queue, clicks or clips | Coalesce pairs, avoid on-queue coefficient churn, forbid boosts in deck mode and run A3–A5/D1. Fall back to a wired demo only if measured safe. |
| Bypass, crash or quit leaves altered playback | Keep checked release and test C2/C4. An abrupt kill bypasses cleanup code. Pause sources if unsafe. Any persistent routing damage blocks release. |
| Packaging collides with Waves or the Mac rejects it | Keep identities and updater separate. Require independent metadata inspection, Gatekeeper and a fresh-machine install. A local validation pass cannot waive this gate. |

**Accept a live demo** only when one documented pair can play for 15 minutes on a declared output, blend through 30 sweeps with preserved base levels, independently mute and shape EQ, recover from source loss, bypass and quit without stuck audio. Require automated regressions and the accessibility checks. **Accept a downloadable test build** only after the same checks on a second Mac, identity isolation, valid signatures, notarization and installation. Until then keep the tester offer to a supervised session.

## What follows the first mix

| Capability | Best next step and trade-off | Estimate and proof |
|---|---|---|
| Enhance and Playground | Reuse EQ presets for genre starting points, then add M9 and M10. A custom bounded delay fits the current callback. For reverb, prototype a preconfigured native Audio Unit off the render path before considering a larger AVAudioEngine graph. Compare CPU, tail handling and format conversion. | Presets 2–4 h, reverb spike 1–2 days. Test sweeps, decay, dry null and route replacement. |
| Visualization and deck recall | Activity can reuse cached levels. Spectrum needs a bounded preallocated sample transfer, drop-on-full policy and off-thread Accelerate FFT. Persist logical selections only by explicit opt-in, always revalidate lifetimes. | 1–2 days. Use known tones, compare D1 and verify cold launch with absent apps. |
| Master gain, limiting and cues | A common trim is possible by multiplying both factors. True master metering and limiting require a shared clocked bus. Headphone preview alongside the live mix needs a second synchronized destination, not merely changing a deck pin. | Trim 2–4 h. Bus and cueing require a separate multi-day prototype with phase, drift, overload and reconnect tests. |
| Tempo and transport | Estimate BPM from live history off-thread. A short loop or stutter can repeat buffered past audio while the player advances. Arbitrary seek, reliable beat sync, scratching and exact track loops require transport access or controlled local media. Pitch/time DSP adds buffering and latency. | BPM or rolling loop spike 2–4 days each. Evaluate against known tempos and discontinuities before promising sync. |
| Controls and expansion | Map Core MIDI and shortcuts to the same session actions. Consider routing chains, more effects, stems, authorized recording or other platforms separately after reliability work. | MIDI prototype 1–2 days. Test disconnect, burst coalescing and keyboard parity. Other ideas need separate scoping. |

**Original first step.** Test the two-app local track, linear blend and bass cut. Treat the preferred Spotify/Pear pairing, hands-on recovery and signing as evidence gates. A true filter or a publicly installable build expands the schedule.
