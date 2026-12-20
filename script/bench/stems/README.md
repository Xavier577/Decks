# Decks 0.4 streaming experiment

This probe runs real inference on synthetic stereo audio. It does not open Core Audio, read players, change the mixer or require an app dependency. Run it on Apple silicon with the command-line tools and Python 3. The pinned graph runs at 44.1 kHz. The production app must also handle 48 kHz and arbitrary callback sizes before enabling this feature.

## Reproduce locally

Use a research directory outside the repository. Download the [Apple Silicon SDK](https://github.com/microsoft/onnxruntime/releases/tag/v1.26.0) and the [independent research graph](https://github.com/sweetspotsoundsystem/StemgenRT-5.8/releases/tag/v0.7.0) there. Review the weights notice below before using the graph. Verify the SDK archive against the release digest before unpacking. The extractor checks the original graph digest before reading it. Never commit the runtime, weights or the generated subgraph.

```sh
# From the local research directory with both downloads
echo '7a1280bbb1701ea514f71828765237e7896e0f2e1cd332f1f70dbd5c3e33aca3  onnxruntime-osx-arm64-1.26.0.tgz' | shasum -a 256 -c - && tar -xzf onnxruntime-osx-arm64-1.26.0.tgz
python3 -m venv onnx-env
onnx-env/bin/python -m pip install --only-binary=:all: onnx==1.24.0
export ORT_ROOT="$PWD/onnxruntime-osx-arm64-1.26.0"
export STEM_MODEL="$PWD/independent.onnx"
export PYTHON="$PWD/onnx-env/bin/python"
# From the Waves checkout in the same shell
bash script/bench/stems/run.sh
```

The test checks the first invalid hop, reassembly against the previous stereo input, vocal mute plus solo, a final flush, state reset, and vocal/backing equivalence between the full and reduced models. It checks finite output and a peak reconstruction error below 0.00001. This tests sample alignment and control logic. Assess perceived separation on authorized music with known isolated vocals.

The clock supplies a stereo hop every 128 frames (2.9025 ms). Service measures inference plus tensor transfer. Scheduled-to-ready includes worker wake-up jitter, accumulated backlog and service. A late count records blocks that would be unavailable at each candidate playout time. It is a simulated deadline, not a count of audible glitches. FULL_HOPS and VOCAL_HOPS control the number of timed calls per stream. A pair has separate concurrent workers and independent recurrent states.

## Credits and scope

The original [StemgenRT model card](https://github.com/sweetspotsoundsystem/StemgenRT-5.8/blob/main/MODEL_CARD.md) credits Axel Delafosse / StemgenRT, Z. Rafii et al. ([MUSDB18-HQ](https://zenodo.org/records/3338373)) and I. Pereira, F. Araújo, F. Korzeniowski and R. Vogl ([MoisesDB](https://arxiv.org/abs/2307.15913)). The local derivative retains the vocal branch and four state pairs. It removes the drums and bass estimators and computes backing by subtracting vocals from the aligned original. No retraining.

The publisher's [weights notice](https://github.com/sweetspotsoundsystem/StemgenRT-5.8/blob/main/WEIGHTS-LICENSE.md) specifies [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/) for its rights in the independent v0.7 weights and describes unresolved third-party permissions. Keep this experiment local and noncommercial. Distribution needs a separately cleared model. No model is included here.
