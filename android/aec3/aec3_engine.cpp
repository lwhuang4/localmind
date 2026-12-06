#include "aec3_engine.h"

#include <algorithm>
#include <stdexcept>
#include "rtc_base/checks.h"

#if defined(__ANDROID__) && RTC_DCHECK_IS_ON
#error "Android AEC3 must be built with RTC_DCHECK disabled"
#endif

namespace {
constexpr int kRate = 16000;

void Fill(webrtc::AudioBuffer& buffer, const int16_t* samples) {
  float* out = buffer.channels()[0];
  for (int i = 0; i < Aec3Engine::kSamples; ++i) out[i] = samples[i];
}
}

Aec3Engine::Aec3Engine()
    : control_(factory_.Create(env_, kRate, 1, 1)),
      render_(kRate, 1, kRate, 1, kRate, 1),
      capture_(kRate, 1, kRate, 1, kRate, 1) {
  if (!control_) throw std::runtime_error("AEC3 initialization failed");
}

void Aec3Engine::Render(const int16_t* samples, int count) {
  int16_t resampled[kSamples];
  if (count != kSamples) {
    if (render_count_ != count) {
      resampler_ = std::make_unique<webrtc::PushSincResampler>(count, kSamples);
      render_count_ = count;
    }
    resampler_->Resample(samples, count, resampled, kSamples);
    samples = resampled;
  } else {
    resampler_.reset();
    render_count_ = 0;
  }
  Fill(render_, samples);
  control_->AnalyzeRender(&render_);
}

void Aec3Engine::Capture(int16_t* samples) {
  Fill(capture_, samples);
  control_->AnalyzeCapture(&capture_);
  control_->ProcessCapture(&capture_, false);
  const float* in = capture_.channels_const()[0];
  for (int i = 0; i < kSamples; ++i)
    samples[i] = static_cast<int16_t>(std::clamp(in[i], -32768.0f, 32767.0f));
}

webrtc::EchoControl::Metrics Aec3Engine::Metrics() const {
  return control_->GetMetrics();
}
