# Decks 0.4 • Low-latency stems

**Start with one vocal fader and an instrumental button per deck.** Keep the dry path at its existing latency when stems are disabled. This branch contains an [offline inference probe](../script/bench/stems/README.md). It does not change the running mixer. Model weights, SDK binaries and player audio stay out of Git.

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

**Start at 4 reserve hops (14.51 ms added) for the first wired trial.** In the paired run 9 of 20,672 blocks missed that deadline. Test 3 and 6 as alternatives. Even 8 would have missed 26 solo blocks in one run. The probe processes all input to expose backlog. Live playback needs bounded queues, deadline handling and a visible warning when reverting to the aligned original. Group misses into audible incidents and measure actual device output before choosing a default.

## Integration order

1. **Start off by default.** Prepare and warm one worker per selected deck off the audio queue before arming a session. Expose Original, Instrumental, Vocal solo and a continuous vocal level. Do not show drums and bass unless their estimators are active. Treat model load failure as unavailable. No download or install during playback.
2. **Feed the model before EQ.** In `PerAppTapController.renderTappedAudio`, after input geometry validation and before headroom, enqueue stereo PCM into a fixed-capacity single-producer/single-consumer ring. Use a second ring for results. Preallocate both outside the callback using `WavesRealtimeSupport`. Never wait, run inference, log, allocate, or call UI code from the callback. Keep the original dry path for unsupported formats. First enable only 44.1 kHz stereo Float32 in tests.
3. **Preserve timing.** Use one stream generation and a monotonic frame index per tap. The result from call n belongs to input n−1. Consume only results matching both generation and expected frame. Use the same target delay for both decks, including a dry partner. Keep an aligned dry copy for every block. A control change applies to already separated samples at playout, before EQ, effects, peak protection, deck volume, master and crossfade. At unity use the aligned original directly.
4. **Bound failure.** Never let backlog slide the output clock. If a result is late, ignore it and ramp toward aligned dry under the existing final gains. Show the loss of vocal suppression. Keep mute and silent endpoints authoritative. On input loss, an observable seek, overflow, a replaced route or bypass, retire the old generation and clear worker history before priming again. Never reuse another player's audio.
5. **Handle real devices.** Accumulate 64, 128, 256 and 512 frame callbacks without padding each callback. For 48 kHz, use a persistent stereo rate converter in the worker both ways. Track its group delay and fractional phase, compensate the dry path and measure drift. Verify on wired output before TV and Bluetooth. Never promise a device-independent latency.

## Before enabling the UI

- Exercise both mono-compatible and wide stereo mixes from authorized multitracks. Compare against known vocal and backing stems. Listen for residual lyrics, missing snares, bass damage, buzzing and discontinuities. A reconstruction null alone cannot tell whether a vocal was isolated.
- Measure wired loopback with the same device and buffer size, first on the unmodified path and then with the separator. Report added delay separately from end-to-end latency. Check CPU, thermals, p99 and maximum lateness, underruns, audible glitches and drift during a sustained two-deck mix.
- Test slider ramps, EQ/echo, mute, endpoints, a blocked worker and stale replays on disconnect, fallback and bypass. Keep the timing and device tests separate from the existing synthetic audio suite.
