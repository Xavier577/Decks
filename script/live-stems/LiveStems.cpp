// Optional local research module. Only the worker runs the ONNX model.
// The callback owns dry history and playout. The worker owns all rate
// conversion and inference state. Never wait for a prediction in render().
#include "VocalFocus.h"
#include <atomic>
#include <chrono>
#include <memory>
#include <pthread/qos.h>
#include <thread>

namespace {
using namespace decks;
using Clock = std::chrono::steady_clock;
constexpr size_t capacity = 64;
struct Block {
  uint64_t generation = 0;
  uint64_t index = 0;
  Stereo samples{};
};

struct Prediction : Block {
  Stereo clean{};
};

static_assert(std::atomic<uint64_t>::is_always_lock_free);
static_assert(std::atomic<int>::is_always_lock_free);

// Exactly one producer and one consumer. Only the consumer advances read.
// A full queue drops new data rather than overwriting a block being read.
template<class T>
struct Queue {
  alignas(64) std::atomic<uint64_t> read{0};
  alignas(64) std::atomic<uint64_t> write{0};
  std::array<T, capacity> blocks{};

  bool push(const T& b) {
    auto index = write.load(std::memory_order_relaxed);
    if (index - read.load(std::memory_order_acquire) == capacity) return false;
    blocks[index % capacity] = b;
    write.store(index + 1, std::memory_order_release);
    return true;
  }

  const T* front() const {
    auto index = read.load(std::memory_order_relaxed);
    if (write.load(std::memory_order_acquire) == index) return nullptr;
    return &blocks[index % capacity];
  }

  void pop() { read.fetch_add(1, std::memory_order_release); }
};

// Worker-only rational resampler for 48 kHz taps. 32-tap windowed sinc,
// centered at the absolute source timestamp. Hold future samples until
// available, so the FIR lookahead never shifts the aligned vocal estimate.
template<int input, int output>
struct Converter {
  static constexpr int radius = 16;
  std::array<std::array<float, 2 * radius>, output> table{};
  std::array<std::array<float, 2 * radius>, 2> history{};
  int64_t received = 0, position = 0;

  Converter() {
    constexpr double pi = 3.141592653589793;
    constexpr double cutoff = 0.94 * std::min(1.0, double(output) / input);
    for (int phase = 0; phase < output; ++phase) {
      double sum = 0;
      for (int i = 0; i < 2 * radius; ++i) {
        double x = i - radius + 1 - double(phase) / output;
        double sinc = x == 0 ? cutoff : std::sin(pi * cutoff * x) / (pi * x);
        double weight = sinc * (0.5 + 0.5 * std::cos(pi * x / radius));
        table[phase][i] = float(weight);
        sum += weight;
      }
      for (auto& weight : table[phase]) weight /= sum;
    }
  }

  void reset() {
    received = position = 0;
    history = {};
  }

  template<class Emit>
  void feed(float left, float right, Emit emit) {
    history[0][received % (2 * radius)] = left;
    history[1][received % (2 * radius)] = right;
    ++received;
    while (position / output + radius < received) {
      auto start = position / output - radius + 1;
      const auto& weights = table[position % output];
      float a = 0, b = 0;
      for (int i = 0; i < 2 * radius; ++i) {
        const auto slot = (start + i + 2 * radius) % (2 * radius);
        a += history[0][slot] * weights[i];
        b += history[1][slot] * weights[i];
      }
      position += input;
      emit(a, b);
    }
  }
};

struct Inference {
  Ort::Env env{ORT_LOGGING_LEVEL_ERROR, "DecksLive"};
  StemStream stream;
  Converter<160, 147> down;
  Converter<147, 160> up;
  Stereo input{};
  Block estimate{};
  Prediction pending{};
  bool primed = false;
  VocalFocus focus;
  std::array<Stereo, capacity> originals{};
  uint64_t expected = 0;
  size_t inFrames = 0, outFrames = 0;
  bool convert;

  Inference(const char* path, int hz) : stream(env, path), convert(hz == 48000) {
    Stems warm;
    for (int i = 0; i < 3; ++i) stream.process(input, warm);
    stream.reset();
  }

  void process(const Block& block, Queue<Prediction>& predictions) {
    if (block.generation != estimate.generation || block.index != expected) {
      stream.reset();
      focus.reset();
      primed = false;
      down.reset();
      up.reset();
      inFrames = outFrames = 0;
      estimate.generation = block.generation;
      estimate.index = block.index;
    }
    expected = block.index + 1;
    originals[block.index % capacity] = block.samples;
    auto publish = [&](float left, float right) {
      estimate.samples[outFrames] = left;
      estimate.samples[outFrames + hop] = right;
      if (++outFrames == hop) {
        // Use one hop of the worker reserve for spectral cleanup. Keep the
        // unmodified model estimate aligned for instrumental subtraction.
        focus.process(originals[estimate.index % capacity], estimate.samples, pending.clean);
        if (primed) predictions.push(pending);
        static_cast<Block&>(pending) = estimate;
        primed = true;
        ++estimate.index;
        outFrames = 0;
      }
    };
    auto infer = [&](float left, float right) {
      input[inFrames] = left;
      input[inFrames + hop] = right;
      if (++inFrames != hop) return;
      inFrames = 0;
      Stems split;
      if (!stream.process(input, split)) return;
      const auto& v = split.tracks[vocals];
      for (size_t i = 0; i < hop; ++i) {
        if (!std::isfinite(v[i]) || !std::isfinite(v[i + hop]))
          throw std::runtime_error("Non-finite estimate");
        if (convert) up.feed(v[i], v[i + hop], publish);
        else publish(v[i], v[i + hop]);
      }
    };
    for (size_t i = 0; i < hop; ++i) {
      if (convert) down.feed(block.samples[i], block.samples[i + hop], infer);
      else infer(block.samples[i], block.samples[i + hop]);
    }
  }
};

struct Pipeline {
  Queue<Block> incoming;
  Queue<Prediction> predictions;
  std::atomic<uint64_t> generation{1}, expired{0}, misses{0};
  std::atomic<int> failed{0}, stop{0}, status{0};
  Inference worker;
  const int rateHz;
  std::array<Stereo, capacity> dry{};
  Stereo voice{}, clean{};
  uint64_t sequence = 0, delay = 0;
  size_t cursor = 0;
  bool haveVoice = false;
  float vocal = 1, backing = 1;
  float residual[2]{}, fadeStart[2]{};
  bool previousValid = false;
  Clock::time_point last{};

  Pipeline(const char* path, int hz) : worker(path, hz), rateHz(hz) {}

  void run() noexcept {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    try {
      int idle = 0;
      while (!stop.load()) {
        const Block* next = incoming.front();
        if (!next) {
          if (idle < 1000) ++idle;
          std::this_thread::sleep_for(std::chrono::microseconds(idle == 1000 ? 2000 : 250));
          continue;
        }
        idle = 0;
        Block b = *next;
        incoming.pop();
        if (b.generation == generation.load() && b.index >= expired.load())
          worker.process(b, predictions);
      }
    } catch (...) {
      failed.store(1);
      while (!stop.load()) std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
  }

  void reset() noexcept {
    if (delay == 0) return;
    expired.store(0);
    generation.fetch_add(1);
    sequence = delay = cursor = 0;
    previousValid = haveVoice = false;
    residual[0] = residual[1] = 0;
    status.store(0);
  }

  void beginHop() {
    if (sequence < delay) return;
    const auto wanted = sequence - delay;
    expired.store(wanted + 1);
    haveVoice = false;
    // Bounded even if the worker catches up while we drain old results.
    for (size_t i = 0; i < capacity; ++i) {
      const Prediction* next = predictions.front();
      if (!next) break;
      if (next->generation == generation.load()) {
        if (next->index > wanted) break;
        if (next->index == wanted) {
          voice = next->samples;
          clean = next->clean;
          haveVoice = true;
        }
      }
      predictions.pop();
      if (haveVoice) break;
    }
    if (!haveVoice) misses.fetch_add(1);
    status.store(haveVoice ? 1 : 2);
    fadeStart[0] = residual[0];
    fadeStart[1] = residual[1];
  }

  // src/dst channels may be adjacent interleaved samples or separate planes.
  void render(const float* l, const float* r, float* outL, float* outR, int stride,
              size_t frames, float vocalsGain, float bedGain) noexcept {
    const auto now = Clock::now();
    if (delay && now - last > std::chrono::milliseconds(250)) reset();
    last = now;
    // A callback is a burst, not a series of independently spaced hops.
    // Six hops cover model and cleanup lookahead plus scheduler jitter
    // on two active workers. Conversion needs two additional hops.
    const size_t needed = (frames + hop - 1) / hop + 6 + (rateHz == 48000 ? 2 : 0);
    if (delay && needed > delay) reset();
    if (!delay) {
      delay = std::min(capacity - 1, needed);
      vocal = vocalsGain;
      backing = bedGain;
    }
    const auto ramp = std::min(frames, hop);
    const float dv = (vocalsGain - vocal) / ramp;
    const float db = (bedGain - backing) / ramp;
    for (size_t frame = 0; frame < frames; ++frame) {
      if (cursor == 0) beginHop();
      if (frame < ramp) {
        vocal += dv;
        backing += db;
      }
      if (frame + 1 == ramp) {
        vocal = vocalsGain;
        backing = bedGain;
      }
      auto& write = dry[sequence % capacity];
      write[cursor] = std::isfinite(*l) ? std::clamp(*l, -16.f, 16.f) : 0.f;
      write[cursor + hop] = std::isfinite(*r) ? std::clamp(*r, -16.f, 16.f) : 0.f;
      if (sequence < delay) {
        *outL = *outR = 0;
      } else {
        const auto& original = dry[(sequence - delay) % capacity];
        const float fade = float(cursor + 1) / hop;
        auto sample = [&](int c) {
          const auto i = cursor + c * hop;
          // Only the gain shared by both stems can safely pass dry audio.
          // Fade the isolated part to silence on a miss, never to the song.
          const float common = std::min(vocal, backing);
          const float extra = haveVoice
              ? (vocal - common) * clean[i] + (backing - common) * (original[i] - voice[i])
              : 0.f;
          residual[c] = haveVoice && previousValid
              ? extra : fadeStart[c] * (1 - fade) + extra * fade;
          const float start = sequence == delay ? fade : 1.f;
          return start * (common * original[i] + residual[c]);
        };
        *outL = sample(0);
        *outR = sample(1);
      }
      if (++cursor == hop) {
        incoming.push({generation.load(), sequence, write});
        previousValid = haveVoice;
        ++sequence;
        cursor = 0;
      }
      if (frame + 1 < frames) {
        l += stride;
        r += stride;
        outL += stride;
        outR += stride;
      }
    }
  }
};
}  // namespace

// The detached thread owns destruction. Closing from a route teardown only
// sets a flag, so the audio callback never waits on model work or a join.
extern "C" void* decksCreate(const char* path, int hz) noexcept {
  if (hz != 44100 && hz != 48000) return nullptr;
  try {
    auto owner = std::make_unique<Pipeline>(path, hz);
    auto* ptr = owner.get();
    std::thread([object = std::move(owner)] { object->run(); }).detach();
    return ptr;
  } catch (...) {
    return nullptr;
  }
}
extern "C" void decksClose(Pipeline* p) noexcept { p->stop.store(1); }
extern "C" void decksReset(Pipeline* p) noexcept { p->reset(); }
extern "C" int decksStatus(Pipeline* p) noexcept { return p->failed.load() ? -1 : p->status.load(); }
extern "C" uint64_t decksMisses(Pipeline* p) noexcept { return p->misses.load(); }
extern "C" void decksRender(Pipeline* p, const float* l, const float* r, float* outL, float* outR,
                            int stride, int frames, float vocal, float backing) noexcept {
  if (frames > 0) p->render(l, r, outL, outR, stride, frames, vocal, backing);
}
