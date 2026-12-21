# Decks

**Mix music from two Mac apps in real time.** Play Spotify Desktop on Deck A and YouTube Music on Deck B, pick the next song from either queue, and crossfade between them without leaving the mixer.

[Build locally](#build-locally) · [Connect your players](#connect-your-players) · [Roadmap](PLAN.md) · [Report a problem](https://github.com/Xavier577/Decks/issues/new/choose)

## What you can do in v0.5.5

| Task | Controls |
| --- | --- |
| **Mix** | Adjust each deck’s volume and mute, switch between linear and sharp crossfader curves, and set the master level. |
| **Shape the sound** | Use three-band EQ, bass cut, saved EQ presets, filter and echo on each deck. |
| **Choose a song** | Play a track from **Up next**, save playlist and track links, or browse links loaded in a YouTube Music tab. |
| **Time a transition** | Play, pause, skip or seek. Follow elapsed and remaining time, live waveforms, spectrum displays and estimated BPM. Turn on **Track info** for titles, artists and artwork. |
| **Separate vocals** | The [optional live stems build](docs/DECKS_STEMS.md) lets you blend one song’s vocals with another’s backing. Separation runs locally, adds a short delay and may leave some bleed. |

Decks mixes audio from running apps. Each player still owns its library and playback. You can use one deck on its own or mix two distinct apps through one shared output. All audible tabs in a browser share a deck.

## Build locally

Decks is a local development build for **macOS 14.2 or later**. Use a Swift 6 toolchain with the macOS 26 SDK. The build script creates an ad hoc signed app and packages the Chrome and Safari extensions alongside it.

```sh
git clone https://github.com/Xavier577/Decks.git
cd Decks
./script/build_decks.sh --stage
open dist/0.5.5/Decks.app
```

The standard build includes the mixer, effects and player controls. For vocal separation, follow the [live stems setup](docs/DECKS_STEMS.md#running-locally) before building. The model and runtime are separate downloads.

## Connect your players

1. Turn your speakers down and start a song in each player. In Decks, click **Find sources** and allow macOS system audio capture when prompted.
2. Choose an output, assign each app to a deck and click **Start mix**. For a single player, leave the other deck empty.
3. Open **Playlists → Up next** on the deck you want to change. **Clicking a song starts it immediately.** Fade that deck out first to keep the current song on the speakers while you prepare the next one.

### Spotify Desktop

Keep Spotify’s **Queue** panel open with the Queue tab selected. Allow Automation when prompted for playback control. To browse and play queue entries, enable Decks in **System Settings → Privacy & Security → Accessibility**. This grants system-wide access. The queue reader currently expects Spotify’s English interface.

If the switch is already on after a rebuild but Decks still asks for access, remove the old entry, add the exact `Decks.app` you just opened and click **Refresh** in Up next.

### YouTube Music

Open **Extensions** in Decks and pair the included Chrome or Safari extension. Keep one YouTube Music tab open in that browser, refresh it after pairing and open **Up next** in the player. The extension is scoped to `music.youtube.com` and works with JavaScript from Apple Events turned off. Safari currently uses a temporary extension.

See the [browser setup guide](docs/LOCAL_DECKS.md#connect-youtube-music-in-055) for installation, pairing and troubleshooting.

## Try your first transition

Move the crossfader fully to A. Choose a song on B, open **Timeline** and jump to the section you want. Watch B’s live waveform, bring B in gradually and use **Bass cut** on A to make room for B’s bass. Once B is playing on its own, prepare the next track on A.

BPM is an estimate. You control the timing. Both decks share the main output, so a fully faded deck is silent until you bring it in.

> **Before you quit or click Bypass**, pause both players or lower their own volumes. They can return to their original playback levels even if muted in Decks.

## Privacy

Decks processes audio locally. The paired browser extension communicates with the mixer over a local connection. **Track info** is optional and may fetch artwork from the provider. If you enable **Album search**, Decks sends the displayed song title to Deezer to look for a matching cover. Saved links stay on your Mac. Keep pairing codes private.

## What's next

[v0.6 · DJ workspace](https://github.com/Xavier577/Decks/issues/5) tracks the shared music browser, headphone preview, hot cues and keyboard controls. The [roadmap](PLAN.md) covers native playback and MIDI support in later milestones.

## License

Decks builds on code by Jonathan Reed. The original copyright notice and [MIT license](LICENSE) are preserved.
