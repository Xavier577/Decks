// Standalone deterministic playout tests. No device and no worker thread.
#include "LiveStems.cpp"
#include <cassert>

int main(int argc, char** argv) {
  assert(argc == 2);
  for (int hz : {44100, 48000}) {
    VocalFocus focus;
    Stereo first{}, second{}, output{};
    first[11] = 0.5f;
    first[23 + hop] = -0.7f;
    second[36] = 0.35f;
    focus.process(first, first, output);
    focus.process(second, second, output);
    for (size_t i = 0; i < output.size(); ++i)
      assert(std::abs(output[i] - first[i]) < 1e-5f);
    focus.reset();
    focus.process({}, {}, output);
    for (float x : output) assert(x == 0);
    Stereo faint{};
    for (size_t i = 0; i < first.size(); ++i) faint[i] = first[i] * 0.1f;
    focus.process(first, faint, output);
    focus.process({}, {}, output);
    assert(std::abs(output[11]) < 0.002f);

    auto pipe = std::make_unique<Pipeline>(argv[1], hz);
    Stereo input{};
    input.fill(0.75f);
    auto render = [&](float v, float b) {
      pipe->render(input.data(), input.data() + hop, output.data(), output.data() + hop,
                   1, hop, v, b);
    };
    auto predict = [&] {
      Prediction p{};
      p.index = pipe->sequence - pipe->delay;
      p.generation = pipe->generation.load();
      p.samples.fill(0.25f);
      p.clean.fill(0.2f);
      assert(pipe->predictions.push(p));
    };
    for (float voice : {0.f, 1.f}) {
      pipe->reset();
      do { render(voice, 1 - voice); } while (pipe->sequence < pipe->delay);
      assert(pipe->delay == (hz == 48000 ? 9 : 7));
      const auto prior = pipe->misses.load();
      predict();
      render(voice, 1 - voice);
      const float expected = voice ? 0.2f : 0.5f;
      assert(output.back() == expected);
      render(voice, 1 - voice); // drop a result
      for (float x : output) assert(x >= 0 && x <= expected);
      assert(output.back() == 0);
      render(voice, 1 - voice);
      for (float x : output) assert(x == 0);
      predict();
      render(voice, 1 - voice);
      assert(output.back() == expected);
      assert(pipe->misses.load() == prior + 2 && pipe->status.load() == 1);
      render(0, 0);
      assert(output.back() == 0);
      render(1, 1);
      render(1, 1);
      assert(output == input);
      render(0.5f, 0.25f);
      assert(output.back() == 0.1875f);
    }
  }
}
