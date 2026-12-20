#pragma once

#include <onnxruntime_cxx_api.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <stdexcept>
#include <string>
#include <vector>

namespace decks {
constexpr size_t hop = 128;
constexpr int rate = 44100;
using Stereo = std::array<float, 2 * hop>;  // planar left, then right
enum Stem { drums, bass, vocals, other, stemCount };
using Gains = std::array<float, stemCount>;

struct Stems {
  std::array<Stereo, stemCount> tracks{};

  // Run at playout, after the worker queue. A gain edit takes one hop.
  Stereo mix(const Gains& from, const Gains& to) const {
    Stereo out{};
    for (size_t s = 0; s < stemCount; ++s) {
      for (size_t i = 0; i < hop; ++i) {
        const float gain = from[s] + (to[s] - from[s]) * (float(i + 1) / hop);
        out[i] += gain * tracks[s][i];
        out[i + hop] += gain * tracks[s][i + hop];
      }
    }
    return out;
  }
};

// One persistent instance per deck. Only the inference worker may touch this
// object. Even with preallocated I/O, Session::Run is not real-time safe.
class StemStream {
  Ort::Session session;
  Ort::AllocatorWithDefaultOptions alloc;
  std::vector<std::string> inputNames, outputNames;
  std::vector<const char*> inputs, outputs;
  std::vector<Ort::Value> in, out;
  std::vector<size_t> stateSizes;
  bool primed = false;
  bool vocalModel = false;
  Stereo previous{};

  static Ort::SessionOptions settings() {
    Ort::SessionOptions opts;
    opts.SetIntraOpNumThreads(1);
    opts.SetInterOpNumThreads(1);
    opts.SetExecutionMode(ORT_SEQUENTIAL);
    opts.AddConfigEntry("session.intra_op.allow_spinning", "0");
    opts.AddConfigEntry("session.inter_op.allow_spinning", "0");
    opts.AddConfigEntry("mlas.disable_kleidiai", "1");
    return opts;
  }

  static std::vector<int64_t> shape(const Ort::TypeInfo& type) {
    auto info = type.GetTensorTypeAndShapeInfo();
    auto dims = info.GetShape();
    if (info.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT ||
        dims.empty() || *std::min_element(dims.begin(), dims.end()) < 1)
      throw std::runtime_error("Expected fixed FP32 tensors");
    return dims;
  }

 public:
  StemStream(Ort::Env& env, const char* path)
      : session(env, path, settings()), inputNames(session.GetInputNames()),
        outputNames(session.GetOutputNames()) {
    vocalModel = inputNames.size() == 5;
    if ((!vocalModel && inputNames.size() != 14) || outputNames.size() != inputNames.size() ||
        inputNames[0] != "audio_chunk" ||
        (vocalModel ? outputNames[0].find("/vocals/") != 0 : outputNames[0] != "separated_chunk"))
      throw std::runtime_error("Expected the v0.7 independent model");
    for (size_t i = 0; i < inputNames.size(); ++i) {
      const auto a = shape(session.GetInputTypeInfo(i));
      const auto b = shape(session.GetOutputTypeInfo(i));
      if (i == 0) {
        if (a != std::vector<int64_t>{1, 2, hop} ||
            b != std::vector<int64_t>{1, vocalModel ? 1 : int(stemCount), 2, hop})
          throw std::runtime_error("Unexpected audio geometry");
      } else if (a != b || outputNames[i] != "next_" + inputNames[i]) {
        throw std::runtime_error("Unpaired streaming state");
      }
      inputs.push_back(inputNames[i].c_str());
      outputs.push_back(outputNames[i].c_str());
      in.push_back(Ort::Value::CreateTensor<float>(alloc, a.data(), a.size()));
      out.push_back(Ort::Value::CreateTensor<float>(alloc, b.data(), b.size()));
      stateSizes.push_back(in.back().GetTensorTypeAndShapeInfo().GetElementCount());
    }
    reset();
  }

  StemStream(const StemStream&) = delete;
  StemStream& operator=(const StemStream&) = delete;

  // Discard history on a source change, gap, seek or route reconstruction.
  void reset() {
    for (size_t i = 1; i < in.size(); ++i)
      std::fill_n(in[i].GetTensorMutableData<float>(), stateSizes[i], 0.f);
    primed = false;
    previous = {};
  }

  // The first output is pre-roll. Each later result belongs to the previous
  // input block. For finite streams flush once with a silent block.
  bool process(const Stereo& audio, Stems& result) {
    std::copy(audio.begin(), audio.end(), in[0].GetTensorMutableData<float>());
    session.Run(Ort::RunOptions{nullptr}, inputs.data(), in.data(), in.size(),
                outputs.data(), out.data(), out.size());
    for (size_t i = 1; i < in.size(); ++i) std::swap(in[i], out[i]);
    if (!primed) {
      previous = audio;
      primed = true;
      result = {};
      return false;
    }
    const float* tensor = out[0].GetTensorData<float>();
    if (vocalModel) {
      // Two-stem mode only. Store the entire backing in the residual slot.
      // The delayed original must match the vocal estimate sample-for-sample.
      result = {};
      for (size_t i = 0; i < previous.size(); ++i) {
        result.tracks[vocals][i] = tensor[i];
        result.tracks[other][i] = previous[i] - tensor[i];
      }
      previous = audio;
      return true;
    }
    for (auto& track : result.tracks) {
      std::copy_n(tensor, track.size(), track.begin());
      tensor += track.size();
    }
    return true;
  }
};
}  // namespace decks
