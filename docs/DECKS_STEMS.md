# Decks 0.4 • Low-latency stems

**Start with one vocal fader and an instrumental button per deck.** Keep the dry path at its existing latency when stems are disabled. Decks 0.5.5 includes a local opt-in live processor alongside the [offline inference probe](../script/bench/stems/README.md). Only the special research build includes the native module. Model weights, SDK binaries and player audio stay out of Git.

## Live listening test

1. Pause your players and quit the previous Decks build. Open `dist/0.5.5/Decks.app`. Check the **LOCAL 0.5.5** label.
2. Turn on **Live stems** before starting the mix. Start a YouTube Music song in Chrome or Safari, click **Find sources**, assign that browser to Deck A and click **Start Deck A**. All audible tabs in the same app share a deck. Leave Deck B empty for the first test.
3. Leave EQ and FX flat. In **Stems**, click **Instrumental** to reduce vocals. Try the Vocals slider to bring some of the singer back. Compare with **Vocals only** and **Original** at the same master level.
4. To combine two songs, pause and bypass the single deck. Play music in two separate apps such as Chrome and Safari. Assign one to each deck and start the mix. Click **A instrumental + B vocals** below the crossfader. The opposite preset swaps the roles. Both presets center the crossfader and keep existing deck volumes, mutes, EQ, FX and master level. Check for a muted deck, a zero level or a paused player if one side is missing. Timing and tempo remain under your control.
5. Listen for residual instruments, vocal reverb, softened quiet lyrics and stutters. Separation is approximate. **Ready** means the latest block arrived on time. **Late total** counts missed 128-frame blocks since this route started. Missing predictions fade the isolated sound toward silence. Select **Original** to hear the whole track if processing stalls.
6. To disable processing, pause the players, **Bypass**, switch off **Live stems** and start a new mix. **Original** leaves the delay in place so changing the level does not skip audio. Bypass or quit can restore native player volume.

### Running locally

Use the [benchmark setup](../script/bench/stems/README.md) for `ORT_ROOT`, `STEM_MODEL` and `PYTHON`. Place the publisher's `WEIGHTS-LICENSE.md` and `MODEL_CARD.md` beside the verified source graph. Those notices and ONNX Runtime credits are copied to the bundle. From the repo root run:

```sh
DECKS_STEMS=1 ./script/build_decks.sh --stage
DECKS_STEM_TEST_CONTENTS="$PWD/dist/0.5.5/Decks.app/Contents" swift test --filter Deck

# Exercise missing estimates and stereo alignment without an audio device.
test_dir="$(mktemp -d)"
xcrun clang++ -std=c++17 -O3 -isystem "$ORT_ROOT/include" -L"$ORT_ROOT/lib" \
  -Wl,-rpath,"$ORT_ROOT/lib" -framework Accelerate -lonnxruntime \
  script/live-stems/test.cpp -o "$test_dir/check"
"$test_dir/check" dist/0.5.5/Decks.app/Contents/Resources/vocals.onnx
```

Without the flag the build script builds the same visual mixer without the model or runtime. No playback audio is written or uploaded. The research build uses a private dynamic library loaded from its own Frameworks folder. The optional test loads the same library from the specified bundle into a fixture controller. Host tests do not verify physical device latency or permission.

### Live implementation

Only stereo Float32 taps at 44.1 or 48 kHz use the separator. Other layouts show an unavailable message. When a replacement lacks a separator, the lower of the two stem levels limits dry playback. Isolated tracks stay silent until you choose **Original** or move back to a supported output. Each enabled tap has a separate warmed worker. Preallocated single-producer/single-consumer queues connect it to the callback. The callback tags audio in 128-frame blocks and only consumes the matching generation and index. It keeps a delayed original, ramps stem changes and applies EQ, effects, the limiter, deck and master gains afterward. Crossing to a silent fader endpoint keeps the timeline moving. Explicit mute discards history. Output changes create fresh workers with the saved levels.

For **Vocals only**, the worker uses overlapping 256-frame sine windows. It reduces frequencies where the estimated backing dominates, with a shared gain for both channels. The extra hop of lookahead comes from the existing worker reserve. **Instrumental** still subtracts the raw vocal estimate. The smaller slider value scales the aligned original. The difference adds either focused vocals or instrumental audio. At equal levels the separator has no effect. Only the difference fades out when a prediction is late.

The playout delay is the largest observed callback rounded up to a 128-frame block plus six blocks, plus two more blocks at 48 kHz for conversion. This is roughly 20.3 ms for 128 frames at 44.1 kHz, 29.0 ms for 512 frames at 44.1 kHz, or 32.0 ms for 512 frames at 48 kHz, before device latency. Larger bursts re-prime the pipeline. An input gap over 250 ms or invalid geometry resets the stream. The browser does not expose every seek or song change to this tap.

## Why a streaming estimator

[Prism](https://github.com/mattfalconer/prism) shows how to separate app audio with a process tap, a worker and a mixer. Its [Responsive preset](https://github.com/mattfalconer/prism/blob/41f0e00f683a0111921d8163dccd2656060ecccf/Prism/Sources/Engine/PrismModel.swift#L55-L80) uses 9.3 seconds of context. Its [streaming plan](https://github.com/mattfalconer/prism/blob/41f0e00f683a0111921d8163dccd2656060ecccf/Packages/StemSeparation/Sources/StemSeparation/StreamingSeparator.swift#L124-L154) needs a 1 s step, 0.5 s lookahead and 0.05 s overlap before the first inference. Past context can be zero-padded. Its [engine](https://github.com/mattfalconer/prism/blob/41f0e00f683a0111921d8163dccd2656060ecccf/Prism/Sources/Engine/LiveEngine.swift#L420-L431) adds a startup reserve. Prism reports about 3 seconds in Responsive mode. Making a big model faster cannot remove that input wait. No Prism code is included.

[StemgenRT](https://github.com/sweetspotsoundsystem/StemgenRT-5.8/blob/main/MODEL_CARD.md) processes 128 stereo frames at a time. A hop lasts 2.9025 ms at 44.1 kHz. Instead of recomputing a long window it carries recurrent state forward. The prototype compares the full four-stem graph with just the vocal estimator. Subtracting its output from the time-aligned original yields the backing. The two-stem path uses four state pairs and an 11 MB model, down from thirteen pairs and 32 MB. Keep these [research weights](https://github.com/sweetspotsoundsystem/StemgenRT-5.8/blob/main/WEIGHTS-LICENSE.md) out of the app and obtain an appropriate license or replacement before distribution.

## Measurements on the local M5

19 December 2026, Apple M5, arm64, ONNX Runtime 1.26.0 CPU, one thread per session, interactive worker priority. Run `FULL_HOPS=1500 VOCAL_HOPS=10336 bash script/bench/stems/run.sh` after [setting the local paths](../script/bench/stems/README.md). Output is synthetic. Times are milliseconds. “Ready” includes scheduler delays and accumulated backlog.

| Graph | Deck | Hops | Median compute | p99 compute | p99 ready | Worst ready |
|---|---|---:|---:|---:|---:|---:|
| Four stems | Solo | 1,500 | 2.405 | 4.589 | 249.663 | 250.785 |
| Four stems | Pair A | 1,500 | 3.680 | 6.276 | 1,392.476 | 1,414.342 |
| Four stems | Pair B | 1,500 | 3.677 | 6.438 | 1,394.472 | 1,418.022 |
| Vocals + backing | Solo | 10,336 | 1.499 | 2.483 | 3.205 | 66.934 |
| Vocals + backing | Pair A | 10,336 | 1.538 | 2.669 | 3.160 | 13.798 |
| Vocals + backing | Pair B | 10,336 | 1.539 | 2.666 | 3.299 | 17.081 |

The full graph accumulated over 1.4 seconds of backlog on both workers in 4.35 seconds of input. A larger buffer cannot repair sustained overload. The compact graph matched the full graph’s vocal and backing output on the comparison signal within 3 × 10⁻⁸ peak absolute error. This confirms the extraction preserved the model's behavior on that signal. It does not measure how much real singing leaks into the backing.

### Choosing the first delay to test

The 30-second vocal runs produced these simulated late blocks per 10,336. Each column is a separate stream. Estimates assume 128-frame callbacks. Add one hop of graph alignment to the worker reserve for the delay from the input callback to the corresponding output callback. Device I/O, callback phase, rate conversion and hardware buffering are outside these numbers.

| Worker reserve | Predicted added delay | Solo late | Pair A late | Pair B late |
|---|---:|---:|---:|---:|
| 1 hop | 5.80 ms | 136 | 163 | 176 |
| 2 hops | 8.71 ms | 46 | 35 | 37 |
| 3 hops | 11.61 ms | 34 | 11 | 15 |
| 4 hops | 14.51 ms | 31 | 3 | 6 |
| 6 hops | 20.32 ms | 29 | 0 | 0 |
| 8 hops | 26.12 ms | 26 | 0 | 0 |

**0.5.5 uses six reserve hops.** The previous four-hop setting missed 9 of 20,672 blocks in the paired simulation. The new setting adds 5.8 ms at 44.1 kHz or 5.3 ms at 48 kHz. Check both decks under sustained load. Even 8 would have missed 26 solo blocks in one run. The probe processes all input to expose backlog. Live playback needs bounded queues, deadline handling and a visible warning when predictions are late. Group misses into audible incidents and measure actual device output before choosing a default.

## Original integration plan

1. **Start off by default.** Prepare and warm one worker per selected deck off the audio queue before arming a session. Expose Original, Instrumental, Vocal solo and a continuous vocal level. Do not show drums and bass unless their estimators are active. Treat model load failure as unavailable. No download or install during playback.
2. **Feed the model before EQ.** In `PerAppTapController.renderTappedAudio`, after input geometry validation and before headroom, enqueue stereo PCM into a fixed-capacity single-producer/single-consumer ring. Use a second ring for results. Preallocate both outside the callback using `WavesRealtimeSupport`. Never wait, run inference, log, allocate, or call UI code from the callback. Keep the original dry path for unsupported formats. First enable only 44.1 kHz stereo Float32 in tests.
3. **Preserve timing.** Use one stream generation and a monotonic frame index per tap. The result from call n belongs to input n−1. Consume only results matching both generation and expected frame. Use the same target delay for both decks, including a dry partner. Keep an aligned dry copy for every block. A control change applies to already separated samples at playout, before EQ, effects, peak protection, deck volume, master and crossfade. At unity use the aligned original directly.
4. **Bound failure.** Never let backlog slide the output clock. If a result is late, ignore it and fade out the isolated component under the existing final gains. Show the missed predictions. Keep mute and silent endpoints authoritative. On input loss, an observable seek, overflow, a replaced route or bypass, retire the old generation and clear worker history before priming again. Never reuse another player's audio.
5. **Handle real devices.** Accumulate 64, 128, 256 and 512 frame callbacks without padding each callback. For 48 kHz, use a persistent stereo rate converter in the worker both ways. Track its group delay and fractional phase, compensate the dry path and measure drift. Verify on wired output before TV and Bluetooth. Never promise a device-independent latency.

## Remaining hardware and quality checks

- Exercise both mono-compatible and wide stereo mixes from authorized multitracks. Compare against known vocal and backing stems. Listen for residual lyrics, missing snares, bass damage, buzzing and discontinuities. A reconstruction null alone cannot tell whether a vocal was isolated.
- Measure wired loopback with the same device and buffer size, first on the unmodified path and then with the separator. Report added delay separately from end-to-end latency. Check CPU, thermals, p99 and maximum lateness, underruns, audible glitches and drift during a sustained two-deck mix.
- Test slider ramps, EQ/echo, mute, endpoints, a blocked worker and stale replays on disconnect, fallback and bypass. Keep the timing and device tests separate from the existing synthetic audio suite.
