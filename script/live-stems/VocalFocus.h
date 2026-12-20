#pragma once
#include "StemStream.h"
#include <Accelerate/Accelerate.h>

namespace decks {
// Worker only. Two overlapping 128-frame hops form a sine-windowed FFT.
// Pack left and right as the real and imaginary components. Summing power
// at mirrored bins gives a shared stereo mask, preserving the stereo image.
class VocalFocus {
  static constexpr int logSize = 8;
  static constexpr size_t size = 1 << logSize;
  static_assert(size == 2 * hop);
  struct Spectrum {
    Stereo real{}, imag{};
    DSPSplitComplex split() { return {real.data(), imag.data()}; }
    float power(size_t k) const { return real[k] * real[k] + imag[k] * imag[k]; }
    void scale(size_t k, float gain) {
      real[k] *= gain;
      imag[k] *= gain;
    }
  };
  FFTSetup setup;
  Stereo previousV{}, previousB{}, tail{}, window{};

 public:
  VocalFocus() : setup(vDSP_create_fftsetup(logSize, kFFTRadix2)) {
    if (!setup) throw std::runtime_error("Could not create vocal FFT");
    for (size_t i = 0; i < size; ++i)
      window[i] = std::sin(3.141592653589793 * (i + 0.5) / size);
  }
  ~VocalFocus() { vDSP_destroy_fftsetup(setup); }
  VocalFocus(const VocalFocus&) = delete;
  VocalFocus& operator=(const VocalFocus&) = delete;

  void reset() { previousV = previousB = tail = {}; }

  // The output belongs to the preceding hop. The first call primes the tail.
  void process(const Stereo& original, const Stereo& estimate, Stereo& clean) {
    Spectrum voice, bed;
    for (size_t i = 0; i < hop; ++i) {
      auto fill = [&](size_t j, float* v, float* b) {
        v[i] = previousV[j] * window[i];
        b[i] = previousB[j] * window[i];
        previousV[j] = estimate[j];
        previousB[j] = original[j] - estimate[j];
        v[i + hop] = previousV[j] * window[i + hop];
        b[i + hop] = previousB[j] * window[i + hop];
      };
      fill(i, voice.real.data(), bed.real.data());
      fill(i + hop, voice.imag.data(), bed.imag.data());
    }
    auto v = voice.split(), b = bed.split();
    vDSP_fft_zip(setup, &v, 1, logSize, FFT_FORWARD);
    vDSP_fft_zip(setup, &b, 1, logSize, FFT_FORWARD);
    for (size_t k = 0; k <= hop; ++k) {
      const auto mirror = (size - k) % size;
      const float signal = voice.power(k) + voice.power(mirror);
      const float rest = bed.power(k) + bed.power(mirror);
      const float gain = signal / (signal + 0.6f * rest + 1e-10f);
      voice.scale(k, gain);
      if (mirror != k) voice.scale(mirror, gain);
    }
    vDSP_fft_zip(setup, &v, 1, logSize, FFT_INVERSE);
    for (size_t i = 0; i < hop; ++i) {
      auto overlap = [&](size_t j, const float* samples) {
        clean[j] = tail[j] + samples[i] * window[i] / size;
        tail[j] = samples[i + hop] * window[i + hop] / size;
      };
      overlap(i, v.realp);
      overlap(i + hop, v.imagp);
    }
  }
};
}  // namespace decks
