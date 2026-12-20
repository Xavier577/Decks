#include "../../live-stems/StemStream.h"

#include <chrono>
#include <future>
#include <iomanip>
#include <iostream>
#include <thread>
#ifdef __APPLE__
#include <pthread/qos.h>
#endif

using namespace decks;
using Clock = std::chrono::steady_clock;
using Seconds = std::chrono::duration<double>;

constexpr Gains unity{1, 1, 1, 1};
constexpr Gains instrumental{1, 1, 0, 1};
constexpr Gains vocalOnly{0, 0, 1, 0};

Stereo signal(int block, int deck) {
  Stereo x;
  for (size_t i = 0; i < hop; ++i) {
    double t = (block * hop + i) / double(rate);
    double phase = (190 + 43 * deck) * t + .12 * std::sin(31 * t);
    double center = .18 * std::sin(6.283185 * phase) + .1 * std::sin(12.56637 * phase);
    x[i] = float(center + .1 * std::sin(400 * t));
    x[i + hop] = float(center - .08 * std::cos(530 * t));
  }
  return x;
}

void require(bool ok, const char* what) {
  if (!ok) throw std::runtime_error(what);
}

float difference(const Stereo& a, const Stereo& b) {
  float error = 0;
  for (size_t i = 0; i < a.size(); ++i) {
    require(std::isfinite(a[i]) && std::isfinite(b[i]), "Non-finite samples");
    error = std::max(error, std::abs(a[i] - b[i]));
  }
  return error;
}

void compare(StemStream& full, StemStream& compact) {
  float error = 0;
  Stems four, two;
  for (int i = 0; i < 256; ++i) {
    auto x = signal(i, 0);
    bool ready = full.process(x, four);
    require(ready == compact.process(x, two), "Vocal alignment differs");
    if (!ready) continue;
    error = std::max(error, difference(four.tracks[vocals], two.tracks[vocals]));
    error = std::max(error, difference(four.mix(instrumental, instrumental),
                                       two.mix(instrumental, instrumental)));
  }
  require(error < 1e-5, "Pruning changed vocal or backing samples");
  std::cout << "PASS four vs two, peak error " << error << std::endl;
}

void check(StemStream& stream) {
  Stems stems;
  Stereo silence{};
  stream.reset();
  require(!stream.process(signal(0, 0), stems), "Invalid first output");
  float error = 0;
  double voiceEnergy = 0;
  for (int i = 1; i <= 256; ++i) {
    require(stream.process(i == 256 ? silence : signal(i, 0), stems), "Missing hop");
    auto original = signal(i - 1, 0);
    error = std::max(error, difference(stems.mix(unity, unity), original));
    auto backing = stems.mix(instrumental, instrumental);
    auto voice = stems.mix(vocalOnly, vocalOnly);
    for (size_t j = 0; j < voice.size(); ++j) {
      voiceEnergy += voice[j] * voice[j];
      backing[j] += voice[j];
    }
    error = std::max(error, difference(backing, original));
  }
  require(voiceEnergy > 0 && error < 1e-5, "Failed vocal split or alignment");
  stream.reset();
  require(!stream.process(silence, stems), "Stale pre-roll after reset");
  require(stream.process(silence, stems), "Reset failed");
  for (const auto& track : stems.tracks)
    require(difference(track, silence) < 1e-5, "Stale audio after reset");
  std::cout << std::defaultfloat << "PASS alignment, vocal mute + solo, flush and reset. Peak error " << error << '\n';
}

struct Timing {
  std::vector<double> service, completion;
  double error = 0;
  double power = 0;
};

Timing run(StemStream& stream, int deck, Clock::time_point start, int count) {
#ifdef __APPLE__
  // Match interactive worker priority, without asking for real-time scheduling.
  require(pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0) == 0, "Cannot set worker QoS");
#endif
  Timing result;
  result.service.reserve(count);
  result.completion.reserve(count);
  Stereo prev = signal(0, deck);
  Stems separated;
  stream.reset();
  stream.process(prev, separated);
  for (int i = 0; i < count; ++i) {
    Stereo next = signal(i + 1, deck);
    auto due = start + std::chrono::duration_cast<Clock::duration>(Seconds(i * double(hop) / rate));
    std::this_thread::sleep_until(due);
    auto begin = Clock::now();
    require(stream.process(next, separated), "Dropped hop");
    auto end = Clock::now();
    result.service.push_back(Seconds(end - begin).count() * 1000);
    result.completion.push_back(Seconds(end - due).count() * 1000);
    result.error = std::max(result.error, double(difference(prev, separated.mix(unity, unity))));
    for (float v : separated.tracks[vocals]) result.power += v * v;
    prev = next;
  }
  require(result.error < 1e-5 && result.power > 0, "Stream lost alignment");
  return result;
}

void report(Timing result) {
  std::sort(result.service.begin(), result.service.end());
  std::sort(result.completion.begin(), result.completion.end());
  size_t n = result.service.size();
  std::cout << std::fixed << std::setprecision(3) << n << " hops, service ms p50/p99/max "
            << result.service[n / 2] << "/" << result.service[n * 99 / 100] << "/" << result.service.back()
            << ", scheduled-to-ready ms p99/max " << result.completion[n * 99 / 100]
            << "/" << result.completion.back() << ", late at 1/2/3/4/6/8 hop reserves";
  for (int budget : {1, 2, 3, 4, 6, 8}) {
    auto limit = budget * double(hop) * 1000 / rate;
    std::cout << " " << std::count_if(result.completion.begin(), result.completion.end(),
                                      [=](double ms) { return ms > limit; });
  }
  std::cout << std::endl;
}

int main(int argc, char** argv) try {
  require(argc == 3 || argc == 4, "usage: probe model.onnx hop_count [reference.onnx]");
  int count = std::stoi(argv[2]);
  require(count >= 100 && count <= 1000000, "Invalid hop count");
  Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "DecksProbe");
  StemStream a(env, argv[1]);
  if (argc == 4) {
    StemStream full(env, argv[3]);
    compare(full, a);
  }
  check(a);
  std::cout << "Solo A " << std::flush;
  report(run(a, 0, Clock::now() + std::chrono::milliseconds(100), count));
  StemStream b(env, argv[1]);
  check(b);
  auto start = Clock::now() + std::chrono::milliseconds(150);
  auto second = std::async(std::launch::async, [&] { return run(b, 1, start, count); });
  auto first = run(a, 0, start, count);
  std::cout << "Pair A ";
  report(std::move(first));
  std::cout << "Pair B ";
  report(second.get());
  return 0;
} catch (const std::exception& e) {
  std::cerr << e.what() << std::endl;
  return 1;
}
