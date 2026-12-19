# How Waves routes an app to a speaker

**Baseline** [a01fe3e](https://github.com/JonathanRReed/Waves/tree/a01fe3e4817323a8b700965572ca4e7b79294bd3) · [Evidence](BASELINE.md) · [Proposed changes](../PLAN.md)

Each managed app has a private Core Audio process tap, aggregate device and render callback. Two apps can target the same physical output. The system combines their independently rendered streams downstream. Waves never sees that sum. This makes a two-deck fader a relatively small extension and makes a true master limiter a separate engine project.

Line references use this commit. Unless otherwise specified, paths start at `Sources/Waves/`. Below, **Backend** means `Services/Audio/WorkspaceAudioControlBackend.swift`, **Controller** means `Services/Audio/PerAppTapController.swift`, and **+Name** on the backend means its sibling `WorkspaceAudioControlBackend+Name.swift`.

## Ownership and lifetime

`Package.swift:1–74` defines a Swift 6 SwiftPM package targeting macOS 14.2. The SwiftUI/AppKit executable links the Swift audio core, a small C target for callback primitives, and Sparkle. `Sources/WavesControlClient` and `Sources/wavesctl` form a separate socket client. The app and its UI tests use injectable dependencies. No external audio driver, browser extension or streaming SDK is in this path.

```mermaid
flowchart TD
  Entry[WavesApp and AppDelegate] --> Compose[WavesComposition]
  Compose --> Store[MainActor AppStore]
  Entry --> Window[Main mixer and Sound workspace]
  Entry --> Quick[MenuBarExtra and Settings]
  Window <--> Store
  Quick <--> Store
  Other[Hotkeys, URL and local socket] --> Store
  Store --> Intent[AppIntentCoordinator]
  Intent --> Contract[AudioControlBackend protocol]
  Contract --> Preview[Preview backend]
  Contract --> Live[WorkspaceAudioControlBackend actor]
  Store --> Save[Persistence coordinator and JSON stores]
  Live --> Discovery[Workspace, HAL and device listeners]
  Live --> Routes[PerAppTapController per managed app]
  Routes --> DSP[WavesAudioCore and WavesRealtimeSupport]
  Routes -. levels and health .-> Live
  Live -. snapshots .-> Store
```

1. `App/WavesApp.swift:16–176` wires one mixer window, About, Settings and a menu bar window to shared state. The delegate handles launch, optional shortcuts, socket and URL events (324–450, 507–561). Closing the mixer window need not quit the app. `App/WavesComposition.swift:15–86` selects the live actor or an isolated preview and constructs stores. A fixed home redirects JSON files. The bundle identifier still matters for defaults.
2. `Stores/AppStore.swift:7–9` is the observable main-actor model. `Stores/AppStore+ExternalControl.swift:136–181,252–369` performs safe bootstrap, waits for in-app privacy consent, saves it before starting audio, then starts the backend and restores state. A failed consent save keeps setup gated. The app's consent and macOS capture permission are distinct.
3. `Backend:336–350,579–598` starts observation and provides capability and snapshot APIs. **+Diagnostics:214–276,337–352** first tries a dynamically loaded private TCC preflight. The fallback creates and destroys an unmuted private global probe, tracks failed destroys, and caches success. Real tap creation can succeed even if audio is denied (Backend:1641–1644). Treat unconfirmed access or silence as inconclusive. Private TCC is a compatibility and distribution risk. [Apple’s tap example](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) describes the public API and usage string.
4. `Features/Mixer/MainWindowView.swift:221,759–760` hosts the Sound workspace and mixer rows. `MixerRowView.swift:374–402,802–836` provides volume, mute, boost and routing. `SoundWorkspaceView.swift:102–172,253–285` selects scope, bands, mode and preset. `Features/Mixer/MenuBar/` reuses app state in a smaller surface. `Settings/` binds preferences. `Services/UpdaterService.swift:15–105` wraps Sparkle and update checks.
5. `Stores/Coordinators/AppStorePersistenceCoordinator.swift:141–237` schedules and drains writes. `Services/Persistence/{PreferencesStore,ProfileStore,SessionStore,DeviceVolumePresetsStore}.swift` separate user settings, named mixes, cached session and device memory. `SessionStore.swift:54–72` projects a save payload. `PersistedSchema.swift:16–68` handles versioning and permissions. `JSONPersistenceEngine.swift:166` fixes the support folder to Waves. `AppStore.swift:1421–1440,1710–1833` queues, migrates and merges durable state. Keep transient mix position out of this path.
6. `App/WavesApp.swift:216–323,450–505` coordinates asynchronous termination with a deadline. `Stores/AppStore+SessionLifecycle.swift:270–432` cancels work, settles tasks and coordinates shutdown. `Backend:381–571` blocks new work and prioritizes handing audio back. `Controller:830–902,933–1094` handles release of tap mute, stopping and destroying I/O, then aggregate and tap destruction. Failed cleanup can be retained for retry. Force termination skips these Swift handlers. Only live testing can establish system behavior after a crash.

## How a source becomes controllable

| Step | Implementation and consequence |
|---|---|
| Find candidates | `Backend:1932–1986` takes an audible index and a workspace capture, groups candidates off the actor, then re-reads current state after suspension. `Services/Audio/AppRuntimeDiscovery.swift:177–235,269–384` uses NSWorkspace, bundle paths, representative selection and logical identity. A frontmost app can be active without producing output. Filter on `isProducingOutput` and check route status separately. |
| Find actual output | **+ProcessResolution:267–405** enumerates Core Audio process objects, reads PIDs and running-output status, and associates parent paths. `Backend:2166–2212` handles output activity. `Stores/AppStore+ExternalControl.swift:514–601` refreshes the session. An output flag is insufficient evidence that the app is audible at the speakers. |
| Resolve helpers | **+ProcessResolution:13–151,190–266** starts from the live PID, includes same-outer-bundle processes and audible helpers absent from NSWorkspace, checks lifetime and `AppDiscoveryPolicy.runtimeFamilyMatches`, translates to Core Audio IDs and deduplicates. Revalidation immediately precedes tap creation. Ambiguous identities are refused (Backend:695–710). This is an app-family unit, with no independent browser-tab IDs. |
| Establish ownership | `Backend:599–730,1508–1653` stages generation-tagged requests, checks route ownership, reuses matching active controllers or hands off to a replacement. `Controller:303–318,362–427` checks coverage and attempts silence before handoff. Avoid duplicate output when handoff is uncertain. Competing-router policy can leave an app monitored or controlled externally. Never label that as local DSP. |
| Bind hardware | **+OutputDevices:8–194** enumerates devices and distinguishes a system default change from a per-app target UID. `Backend:1804–1824` uses the pin or current default. A missing explicit target raises an error. A device picker for decks should leave the Mac default untouched. |
| Build route | `Backend:1817–1925` creates a private stereo mixdown of the resolved process objects with `.mutedWhenTapped` so ordinary output is suppressed during capture. It reads tap UID and format and creates a private aggregate with the selected device as clock, drift compensation on the tap, and cleanup on partial failure. The replacement starts silent. `Controller:577–637` installs an IOProc block, selects only tap input streams and maps output before starting I/O. This excludes hardware microphone inputs on mixed devices. |

## One control gesture, end to end

The volume slider calls `setDesiredVolume` as it moves and `commitDesiredVolume` when editing ends (`Shared/UI/AppVolumeSlider.swift:24–26`). `Stores/AppStore+AppIntents.swift:695–857` projects the value, starts an unmanaged route on first change and schedules in-flight updates. The intent transaction (115–262) assigns a generation, submits through the backend protocol and reconciles accepted results (401–509). The drag path avoids a durable save for each event. A commit can update durable state. Mute and boost use the same intent boundary (867–910). Per-app EQ has its own coalescing path (`AppStore+Equalizer.swift:199–242`).

A managed drag with the same target takes the backend fast path (711–730). `Controller.apply` sanitizes values and enqueues a write on the serial callback queue (319–335). A later buffer reads the parameters and ramps toward the new level. The IOProc writes frames to the aggregate's output buffers. Hardware buffering and any transport latency follow. UI confirmation indicates a control was accepted. It cannot establish exactly when a listener heard it.

```mermaid
flowchart LR
  Source[App and verified helpers] --> Tap[Private stereo tap]
  Tap --> In[Aggregate tap streams only]
  In --> Check{Geometry valid and active?}
  Check -->|No| Silence[Zero output and report mismatch when applicable]
  Check -->|Yes| Copy[Bounded copy and zero tail]
  Copy --> H[EQ headroom]
  H --> EQ[App EQ then shared curve]
  EQ --> Analysis[Pre-fader levels and voice analysis]
  Analysis --> G[Level, boost, adaptive gain and mute ramp]
  G --> Meter[Post-fader peak and RMS]
  Meter --> Map[Output channel map]
  Map --> Device[Selected output]
  Other[Other independent app routes] --> Device
  Meter -. atomic values .-> UI[Backend poll and UI]
```

## Inside the callback

- **Layout.** **+ProcessResolution:406 onward** reads the tap format. `Sources/WavesAudioCore/Audio/AudioFormatPlan.swift:78–193,226 onward` validates packed PCM geometry, finite 8–384 kHz sample rates and 1–64 channels. Supported sample types are Float32, Int16 and Int32, interleaved or planar. These are validation bounds, not a promise for every device. `Controller:654–766,1114–1191` prepares channel mapping and checks buffers. A mismatch flags recovery and zeros output. The aggregate handles clock alignment. No app-level resampler appears in the callback.
- **Signal.** `Controller:1199–1262,1292–1379` reads state, zeros inactive or settled-silent routes, bounds each copy, clears the tail and attenuates before both EQs. Analysis precedes the fader. The requested level is volume × boost × adaptive gain. Mute fades across 5 ms (192), other level changes ramp over the buffer. `Sources/WavesAudioCore/Audio/TapDSP.swift:12–114` sanitizes nonfinite float input, conditionally clamps floats and saturates integers. Flat unity can pass finite floats above nominal full scale. Per-route clipping protection cannot guarantee an unclipped sum.
- **EQ.** `Sources/WavesAudioCore/Models/EqualizerSettings.swift:107–185,194–231` estimates boost on a nominal 48 kHz grid with a margin. Simple mode has a 120 Hz low shelf, 1.5 kHz peak and 6 kHz high shelf. Advanced has eight peaks from 60 Hz to 8 kHz. Both allow ±12 dB. `Audio/EqualizerDSP.swift` in that module (38–99,140–205,256–345) computes biquads, preallocates per-channel history and smooths coefficients. `Controller:508–546` adds headroom immediately and holds release for 60 ms while coefficients settle. The shared curve runs inside every controller. A −12 dB shelf attenuates bass and cannot fully remove it.
- **Concurrency.** `Services/Audio/TapRenderState.swift:15–98` wraps C11 atomics in `Sources/WavesRealtimeSupport/WavesRealtimeSupport.c:25–117`. Control loads are per field. Peak reads exchange and clear values. Only the backend should consume them. Queue-confined EQ state and gain history stay with each controller. `AppStore+LevelMetering.swift:9–76` polls cached levels at 300 ms or 1 s. Reuse these for activity, not sample-accurate metering or FFT.
- **Timing hazards.** No explicit locks, actor hops or heap allocation are apparent in the marked callback. The grep audit cannot see all callees or runtime allocations. The control queue also services I/O. EQ configuration and the locked response cache (`EqualizerSettings.swift:130–152`) can compete with rendering even outside the marked block. Coalesce control writes, prepare coefficients and memory outside render, and measure under load. A 256-frame block at 48 kHz lasts 5.33 ms. This is a deadline example, not measured end-to-end latency. Ticks prove callbacks arrived, not that every deadline was met.

## Recovery and extension points

Device listeners and inventory reconciliation live in **+OutputDevices:238–419,445 onward**. **+FormatRevalidation:32–108** checks bindings, formats and wake events. **+RouteMaintenance:447–479,682–918** polls health, compares ticks, revisits process coverage and coordinates repair. `GeometryRecoveryCoordinator.swift:64–137` backs off and `RouteRebuildBudget.swift:31–130` caps churn. `Backend:1166–1252` exposes user recovery. **+RouteMaintenance:221–262,324–387** handles unrepaired routes and release retries. A released source may become audible at its original volume even when its deck had been faded out.

`Stores/AppStore+SessionLifecycle.swift:139–251,446–523` restores configured apps by identity and observes termination. A relaunch may reuse a logical ID but has a different process lifetime. Never carry a stale controller or pending fader command across that boundary.

For the proposed fader, extend the requested level calculation at **Controller:1224** and initialize the temporary factor before the first audible replacement buffer. For a later filter, the boundary after **1324** and before **1326** allows analysis to follow the filtered signal. The existing zero-gain shortcut skips filter and delay history. Specify tail and reset behavior before adding time effects. See the [implementation tracker](../PLAN.md) for the trade-offs and [test checklist](TESTING.md) for live gates.

## Build and test surfaces

`Tests/WavesTests` covers pure DSP, fake backend and controller lifecycle, store transactions, persistence, hosted views and rendered UI. `.github/workflows/ci.yml` runs `script/quality-gate.sh full` on macOS 26 and an advisory macOS 15 job. `script/build_and_run.sh:355–418,824–875,980–1007,1034–1107,1630–1681` separates local builds, isolated universal packaging, entitlements, signing and notarization. `release/metadata.json` binds upstream identity and policy. `.github/workflows/release.yml` and `docs/RELEASE.md` describe upstream release automation. Fork distribution needs its own identity and checks.
