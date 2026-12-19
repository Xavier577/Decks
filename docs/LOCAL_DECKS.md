# Decks · Local listening test

This is an ad hoc development build for the current Mac. The temporary name is Decks. It runs without the upstream mixer, updater, login item, socket, URL scheme or saved mix. Do not run two mixers against the same apps.

## Start

Open `dist/Decks.app` from this checkout. To rebuild after source changes, quit the app and run the following in the repository root.

```sh
./script/build_decks.sh --run
```

Use `./script/build_decks.sh --stage` to prepare a separate versioned bundle in `dist/0.2.1/Decks.app` without interrupting an older live session. Quit the previous build before opening the new one.

The local script builds the SwiftPM Waves executable for this Mac, assembles a separate bundle with identifier `local.xavier577.decks` and verifies its ad hoc signature. The ordinary upstream script launches a different application. A rebuild may require macOS to ask for audio permission again.

1. Play a song in YouTube Music, Spotify or another player. For a browser, pick its app name, such as Safari or Google Chrome. All playing tabs in the same browser share a deck.
2. Click **Find sources**. Review the macOS audio request. If denied, check System Settings → Privacy & Security → Screen & System Audio Recording and relaunch Decks after changing access. Refresh with ⌘R if the source is missing.
3. Pick an output and assign your player to either deck. Leave the other deck empty. Click **Start Deck A** or **Start Deck B** to control one player at its original volume. The unused strip and crossfader stay disabled. Try changing volume, mute and EQ. **Bass cut** temporarily sets the low shelf to −12 dB. **Reset** restores full volume, unmutes and flattens EQ.
4. To crossfade, select two different playing apps before starting and click **Start mix**. Center (⌘0) gives each deck half its base amplitude. Move left for A and right for B. Verify both endpoints and meters.
5. With one or two decks live, turn down both outputs and choose another device in the top right. Controls pause while the new routes connect. The picker should update once all selected players have moved. Check the fader, EQ, mute and volume settings and confirm the Mac default has stayed put. If a manual switch fails, check the previous output. If recovery fails, retry or choose a working output.
6. Disconnect the selected output during a mix. Decks follows the current macOS default once it is available. Check the output name, both volumes, EQ, mute, bass cut and crossfader position. Reconnecting the previous output should leave the mix on the working device. If the default is slow to appear, the app keeps checking. If reconnection fails, use **Retry** or choose another output. These actions keep the current mix in memory. **Bypass** and quitting end the session.
7. Pause playback or turn the players down before **Bypass** (⇧⌘B) or quit. Either can restore native levels even if muted here. To add a second deck or change players, bypass and find sources again.

## What to check

- At each endpoint, listen for a residual second copy and check that the two volume sliders stay put. Sweep quickly and slowly. Note any clicks or distortion. Avoid high levels. The app has no combined master limiter.
- Quit one player. Its replacement should require reselection. Confirm the surviving deck never jumps up. Pause both and bypass before reconnecting.
- Check that bypass and quit restore the original sound. If audio is stuck, pause playback, quit the test copy, confirm the Mac output and reopen the affected player. Capture the exact player version, OS, output and reproduction steps with your report.

## Engineering notes

The local app chooses `DeckApp` through the bundle's `LocalDeckMixer` flag. `DeckSession` owns one disposable production backend, one or two confirmed process lifetimes and a coalesced control sender. `DeckMix` validates every selected route and supplies a transient multiplier to `PerAppTapController`. A replacement uses the current mix before its mute ramp opens. Startup failure and bypass use the backend's checked shutdown. Changing sources requires bypass. The backend reuses per-app output intents for live changes and verifies each route binding before committing. On a failed manual switch it attempts to restore the original routes in reverse order. When the original device disappears, the session listens for device changes and polls while waiting for the default. Recovery verifies source lifetimes and rebuilds the selected routes muted, then restores the mix after all bindings pass validation. The Mac’s own volume and default output are never written.

Run `swift test --filter DeckMixTests` and `./script/audit-realtime-callback.sh` before a listening session. Synthetic tests use fixture hardware calls and the production renderer. They do not verify macOS capture permission, DRM compatibility, hardware latency, physical output switching, force-quit recovery or actual Spotify/Pear playback. Record those results using [the test card](TESTING.md).

Safari sends audio through a shared system WebKit executable. The local build checks the signed WebKit process and its responsible Safari process at discovery and before tap creation. It uses an optional private macOS ownership function. If unavailable, external WebKit helpers are omitted. Run `DECKS_CHECK_SAFARI=1 swift test --filter SafariAudioTests` during Safari playback for a read-only discovery and process-resolution check. This does not create a tap.
