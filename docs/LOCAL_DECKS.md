# Decks · Local listening test

This is an ad hoc development build for the current Mac. The temporary name is Decks. It runs without the upstream mixer, updater, login item, socket, URL scheme or saved mix. Do not run two mixers against the same apps.

For the optional live vocal separator, use the [Decks 0.5.5 listening test and build instructions](DECKS_STEMS.md#live-listening-test).

## Start

Open `dist/Decks.app` from this checkout. To rebuild after source changes, quit the app and run the following in the repository root.

```sh
./script/build_decks.sh --run
```

Use `./script/build_decks.sh --stage` to prepare a separate versioned bundle in `dist/0.5.5/Decks.app` without interrupting an older live session. Quit the previous build before opening the new one.

The local script builds the SwiftPM Waves executable for this Mac, assembles a separate bundle with identifier `local.xavier577.decks` and verifies its ad hoc signature. The ordinary upstream script launches a different application. A rebuild may require macOS to ask for audio permission again.

1. Play a song in YouTube Music, Spotify or another player. For a browser, pick its app name, such as Safari or Google Chrome. All playing tabs in the same browser share a deck.
2. Click **Find sources**. Review the macOS audio request. If denied, check System Settings → Privacy & Security → Screen & System Audio Recording and relaunch Decks after changing access. Refresh with ⌘R if the source is missing.
3. Pick an output and assign your player to either deck. Leave the other deck empty. Click **Start Deck A** or **Start Deck B** to control one player at its original volume. The unused strip and crossfader stay disabled. Try changing volume, mute and EQ. **Bass cut** temporarily sets the low shelf to −12 dB. **Reset** restores full deck volume, unmutes, flattens EQ and clears effects.
4. To crossfade, select two different playing apps before starting and click **Start mix**. Center (⌘0) gives each deck half its base amplitude. Move left for A and right for B. Verify both endpoints and meters.
5. With one or two decks live, turn down both outputs and choose another device in the top right. Controls pause while the new routes connect. The picker should update once all selected players have moved. Check the fader, EQ, mute and volume settings and confirm the Mac default has stayed put. If a manual switch fails, check the previous output. If recovery fails, retry or choose a working output.
6. Disconnect the selected output during a mix. Decks follows the current macOS default once it is available. Check the output name, both volumes, EQ, mute, bass cut and crossfader position. Reconnecting the previous output should leave the mix on the working device. If the default is slow to appear, the app keeps checking. If reconnection fails, use **Retry** or choose another output. These actions keep the current mix in memory. **Bypass** and quitting end the session.
7. Pause playback or turn the players down before **Bypass** (⇧⌘B) or quit. Either can restore native levels even if muted here. To add a second deck or change players, bypass and find sources again.

## Connect YouTube Music in 0.5.5

Pause your players, quit the previous build and open `dist/0.5.5/Decks.app`. Keep the Extensions folder next to the app. Choose **Extensions** immediately left of **Track info**. The setup link on an unavailable timeline opens the same options for that deck. Connect Chrome first, then repeat for Safari. Only enable the extension on **music.youtube.com**. The extension path works with **Allow JavaScript from Apple Events** switched off.

### Chrome

If you already paired the unpacked Chrome extension, keep its existing folder path. Copy the five files from the new Chrome folder into that folder, then click **Reload** on **Decks for YouTube Music** in `chrome://extensions` and refresh the music tab. Check for version **0.5.5** and **Connected**. Installing a second copy in a different folder can create a second extension ID.

1. In Decks choose **Chrome → Show Chrome folder**. In Chrome go to `chrome://extensions`, enable **Developer mode**, choose **Load unpacked** and select `dist/0.5.5/Extensions/Chrome`. Leave the folder in place. Chrome may disable an unpacked extension if you switch Developer mode off. Keep Developer mode enabled only if you’re comfortable allowing local extensions.
2. Click **Copy pairing code** in Decks. In Chrome’s Extensions menu open **Decks for YouTube Music**, paste the code and click **Connect**. Keep this code private.
3. Look for **Connected** in Decks. Reload your YouTube Music tab once after installation. Use one music tab in one profile per browser.

### Safari

1. In **Safari → Settings → Advanced** enable **Show features for web developers** if needed. In **Settings → Developer** choose **Add Temporary Extension**. Authenticate if prompted and choose `dist/0.5.5/Extensions/Safari`. Enable the extension and grant access to YouTube Music.
2. Choose **Extensions → Safari** in Decks. Copy its separate code, paste it in the Decks toolbar popup in Safari and click **Connect**. Reload the YouTube Music tab.
3. Safari removes [temporary extensions](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension) on quit or after 24 hours. Add the folder again and pair again if necessary. This local build does not include a permanent Safari installer.

### Check both decks

Start a song in each browser, assign the two sources, and fade out the deck under test. Check **Track info**, previous, play/pause, next, **Timeline** and **Playlists → Read tab**. Open the **Up next** panel in YouTube Music before checking **Playlists → Up next** in Decks. Check duplicates, the current song, paused seeking and song changes. Opening a second music tab in the same browser should block commands to that browser.

Let one song run into the next with **Timeline** on. Compare elapsed time and duration to the YouTube Music player bar. Check that the artist and cover follow the song. With the deck faded out, seek to the middle of the second song. A drag across a song change should be rejected. Check that **Up next** skips the current row and hidden alternate versions but preserves separately queued repeats. Try **Read tab** on a long playlist with emoji in its titles.

The extension reads the loaded page on demand. Queue order and artwork depend on the player exposing them. The queue shows up to 50 loaded items after the selected song. **Read tab** returns up to 250 unique track or playlist links. Neither feature synchronizes the full account library. No Google credentials are entered into Decks.

Copying a code starts a listener on `127.0.0.1:49382` and selects the extension for that browser. The key is stored in local preferences and extension storage. Treat clipboard copies like a password. The app and extension authenticate using fresh challenges and signed messages. Audio stays in the mixer. If a paired extension disconnects, commands fail until it reconnects. Choose **Forget** in Decks to revoke the key and return to Apple Events for that browser. Choose **Forget pairing** in the toolbar popup to erase its local copy. Forgetting all browsers stops the listener.

## Playback and playlists in 0.5.5

1. Start a mix with Spotify Desktop and YouTube Music in Chrome or Safari. Keep one YouTube Music tab per browser. Fade out the deck you’re testing. Leave **Track info** off to check that the playback controls work independently.
2. Test previous, play/pause and next on each live deck. Confirm only the intended player responds and the crossfader, volume, EQ and stems stay put. Pausing a source can make its audio stream disappear. If macOS drops the route, follow the recovery message.
3. Choose **Playlists → Add link**. Name a playlist or track and paste a Spotify share URL, Spotify URI, or YouTube Music playlist or watch URL. Search by name. Spotify opens a playlist in its desktop app or plays a selected track. Opening a YouTube Music link replaces the page on that deck and can interrupt playback. Start the song in the browser if autoplay is blocked.
4. On a YouTube Music deck, choose **Read tab** to list playlist and track links already loaded on that page. Scroll in the browser and refresh to pick up more. Use the bookmark icon to keep or remove a link. Open a second YouTube Music tab in the same browser and verify that commands are refused.
5. Restart Decks and check your saved links. Only names and canonical IDs for explicitly saved items persist on this Mac. Chrome and Safari share the YouTube Music list. Spotify has a separate list. This build does not synchronize account libraries or enumerate tracks inside a Spotify playlist.

### Cueing a transition

1. Fade out the incoming deck and click **Timeline** on that deck. The left side shows elapsed and total time. The right side counts down to the end. Each deck reads its own player independently while its timeline is shown.
2. Click the bar to jump or drag to preview the destination and release to seek. The focused bar accepts left and right arrows for one-second adjustments. A seek keeps the current play or pause state. If the song changes during a drag, Decks rejects the stale seek.
3. Line up the incoming song and move the crossfader when ready. The timeline describes the source player. Headphones, live stems and wireless output can add audible delay. Live streams, ads and unseekable tracks may have no timeline.

### Playing from Up next

Use **Playlists → Up next** on the deck you want to change. Click a song anywhere on its row to play it immediately. This interrupts the current song on that deck. Fade that deck out first if you want to cue the track silently. The crossfader, volume, EQ, FX and stems stay in place. The player decides what follows the selected song.

Test both directions with two players running. Choose the third song and verify its title in the source player. Check that the other deck keeps playing. Try a repeated track, then change the queue in the player while the popover is open. If a selection has moved, reopen Up next and choose again.

For YouTube Music, keep the player’s **Up next** panel open in one tab. Use the paired 0.5.5 extension in Chrome or Safari. Older extensions can display rows without play controls. Reload the updated extension and refresh the tab before testing.

### Spotify Up next

Open **Queue** beside Spotify Desktop’s play bar and leave the **Queue** tab selected. In Decks, choose **Playlists → Up next** on the Spotify deck. If you choose to grant Accessibility access, use **System Settings → Privacy & Security → Accessibility**, enable the new Decks build and click **Refresh**. This macOS permission is broader than Spotify alone. A new ad hoc build can require fresh approval. If Decks is already enabled but still reports a permission error, remove the old Decks entry and add the current `dist/0.5.5/Decks.app` before refreshing.

While this view is open, Decks reads the English Spotify Queue panel locally. It displays up to 50 loaded rows in playback order, including duplicates, and refreshes every five seconds. After an error, use **Refresh**. Decks uses the selected row’s Play button. A disabled row means Spotify has no matching Play control available. Edit the order in Spotify. The cover picker below a YouTube Music title controls artwork only.

### Browser permissions

**Extensions** offers two setup methods. The recommended extension limits page access to YouTube Music. Choose **Apple Events** for browser-specific JavaScript instructions. This alternative allows other apps with Automation access to run scripts on other sites. Decks leaves the browser-wide setting unchanged.

Paired browsers use the extension. For unpaired browsers, Decks uses macOS Automation. In that mode **Timeline**, transport buttons and **Read tab** require the browser-wide JavaScript from Apple Events setting. Opening saved links and reading tab titles work with Automation alone. Both methods depend on the YouTube Music interface and may need updates if the site changes.

## Visual listening pass

1. Play different songs in Chrome and Safari, assign one browser per deck and start the mix. The upper displays show 3.2 seconds of input peaks and a 32-band log-frequency spectrum. The thin meters underneath show output levels. Fading one side out keeps its input display active. Muting, pausing, switching output and bypassing should clear stale data. Reduce Motion lowers the chart update rate.
2. Give each song at least four seconds of steady rhythm. BPM is estimated from up to twelve seconds of recent onsets. Check a known tempo, a quiet passage and a song change. Sparse or syncopated music can produce no reading, half tempo or double tempo. Decks never adjusts the speed or sync of a player.
3. **Track info** starts off. Open one YouTube Music tab in each browser and turn it on in Decks. You can play from search, home, an album, a playlist or a watch page. Allow Decks access to the selected browsers if prompted by macOS. Track info reads the player bar through paired extensions and uses tab titles for unpaired browsers. If a browser has more than one YouTube Music tab, close the extras. The title lookup retries automatically. The tab title may omit the artist or remain generic until playback starts.
4. Choose **Enable with album search** for covers when a browser lacks a usable YouTube thumbnail. Decks sends just the displayed song title to `api.deezer.com` and loads a cover from Deezer's image service. The first exact title match is an estimate. Open the artist and cover count below the track title to choose a different cover for the same song. A version such as a remix or a slowed edit must match the full title. **Enable without search** keeps the title and any provider thumbnail without using the catalog.
5. Change songs while leaving the same search results page open. The track header should refresh in about three seconds even if an image is still loading. Turn **Track info** off to clear both headers and reset the album search option. If macOS denies access, check System Settings → Privacy & Security → Automation → Decks for the browser. Decks does not change permission settings.
6. YouTube video IDs go to `i.ytimg.com` for thumbnails. Spotify supplies track and artist when available and sends cover IDs to `i.scdn.co`. Music supplies text only. Artwork requests use an ephemeral session. Audio and browser history stay on the Mac. Decks does not persist song titles or covers.
7. Adjust Low, Mid and High. Open the sliders menu beside **Reset**, choose **Save EQ as…** and name the preset. Apply it on the opposite side and confirm that volume, mute, filter, echo, stem levels and fader stay unchanged. Bass cut and its underlying Low value both travel with the preset. Relaunch and confirm the name remains, then use **Delete saved preset**. Only saved presets persist in the Decks preferences domain.

The visual feed copies up to two input channels into a fixed 32,768-frame ring per deck. It discards samples on overflow. Separate analyzer actors compute the waveform, stereo FFT and tempo away from the render queue. Audio never waits for either visual display.

## Filter, echo and master listening pass

Start with the Mac and players turned down. Look for **LOCAL 0.5.5** in the title bar. In **EQ**, hover over ⓘ beside Low, Mid, High or Bass cut for a listening tip. Click the icon or focus it and press Space to keep the tip open. Press Escape to dismiss it. You can read these tips before starting a mix.

1. On a single playing deck, select **FX**. Sweep **Filter** left to cut the highs (LP) and right to cut the lows (HP). Click its reading to return to **Dry**. Listen for clicks as you cross the center.
2. Raise **Echo** on a vocal or short drum hit. At zero **Feedback**, listen for one repeat after 375 ms. Increase feedback for a longer decay. Mute, wait, then unmute. An old repeat should never return. Try **Clear FX** with EQ and volume adjusted. Both should stay put. A dot on a tab indicates active processing.
3. Adjust **Master**. Both deck volume settings and the Mac volume should stay put. With two players, try **Linear** and **Sharp** at the same position. A quarter of the way from the left, B contributes 25% in Linear and 10% in Sharp. Center still gives 50% each. Check that either endpoint fully silences the other deck, including echo.
4. Change output or disconnect the selected TV. Check the new output name and all settings, including master, curve, filter and echo. A replacement route starts with an empty delay line.
5. Pause the players before bypassing or quitting, even if Master is at zero.

## What to check

- At each endpoint, listen for a residual second copy and check that the two volume sliders stay put. Sweep quickly and slowly. Note any clicks or distortion. Avoid high levels. Each channel has a sample peak limiter ahead of the fader. macOS sums the independently timed decks afterward, so their combined output can still clip.
- Quit one player. Its replacement should require reselection. Confirm the surviving deck never jumps up. Pause both and bypass before reconnecting.
- Check that bypass and quit restore the original sound. If audio is stuck, pause playback, quit the test copy, confirm the Mac output and reopen the affected player. Capture the exact player version, OS, output and reproduction steps with your report.

## Engineering notes

The local app chooses `DeckApp` through the bundle's `LocalDeckMixer` flag. `DeckSession` owns one disposable production backend, one or two confirmed process lifetimes and a coalesced control sender. `DeckMix` validates every selected route and supplies a transient multiplier to `PerAppTapController`. A replacement uses the current mix before its mute ramp opens. Startup failure and bypass use the backend's checked shutdown. Changing sources requires bypass. The backend reuses per-app output intents for live changes and verifies each route binding before committing. On a failed manual switch it attempts to restore the original routes in reverse order. When the original device disappears, the session listens for device changes and polls while waiting for the default. Recovery verifies source lifetimes and rebuilds the selected routes muted, then restores the mix after all bindings pass validation. The Mac’s own volume and default output are never written.

Only Decks installs the effects processor. It runs after EQ and before the final gain ramp. Control changes ramp over 15 ms. The echo uses a preallocated ring per channel at the tap rate and caps feedback at 75%. Muting, reaching zero gain or losing the route discards the old tail. The peak limiter has immediate attack and an 80 ms release. Both crossfader curves use complementary weights, with Master applied separately to each weight.

Run `swift test --filter Deck` and `./script/audit-realtime-callback.sh` before a listening session. Synthetic tests use fixture hardware calls and the production renderer. They do not verify macOS capture permission, DRM compatibility, hardware latency, physical output switching, force-quit recovery or actual Spotify/Pear playback. Record those results using [the test card](TESTING.md).

Safari sends audio through a shared system WebKit executable. The local build checks the signed WebKit process and its responsible Safari process at discovery and before tap creation. It uses an optional private macOS ownership function. If unavailable, external WebKit helpers are omitted. Run `DECKS_CHECK_SAFARI=1 swift test --filter SafariAudioTests` during Safari playback for a read-only discovery and process-resolution check. This does not create a tap.
