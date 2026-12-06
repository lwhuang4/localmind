#pragma once

#include <cstdint>
#include <memory>

#include "api/echo_canceller3_factory.h"
#include "api/environment.h"
#include "audio_processing/audio_buffer.h"
#include "audio_processing/resampler/push_sinc_resampler.h"

class Aec3Engine {
 public:
  static constexpr int kSamples = 160;
  Aec3Engine();
  void Render(const int16_t* samples, int count = kSamples);
  void Capture(int16_t* samples);
  webrtc::EchoControl::Metrics Metrics() const;

 private:
  webrtc::Environment env_;
  webrtc::EchoCanceller3Factory factory_;
  std::unique_ptr<webrtc::EchoControl> control_;
  webrtc::AudioBuffer render_;
  webrtc::AudioBuffer capture_;
  std::unique_ptr<webrtc::PushSincResampler> resampler_;
  int render_count_ = 0;
};
