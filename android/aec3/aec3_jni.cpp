#include "aec3_engine.h"

#include <jni.h>
#include <exception>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <unordered_map>

namespace {
std::mutex engines_mutex;
std::unordered_map<jlong, std::unique_ptr<Aec3Engine>> engines;
jlong next_handle = 1;

void Error(JNIEnv* env, const char* message, const char* type = "java/lang/IllegalStateException") {
  jclass error = env->FindClass(type);
  if (error) env->ThrowNew(error, message);
}

bool Frame(JNIEnv* env, jshortArray input, jint offset, jint count) {
  if (!input || offset < 0 || count < 0) {
    Error(env, "invalid audio buffer", "java/lang/IllegalArgumentException");
    return false;
  }
  const jsize length = env->GetArrayLength(input);
  if (offset > length || count > length - offset) {
    Error(env, "audio frame outside buffer", "java/lang/IllegalArgumentException");
    return false;
  }
  return true;
}

Aec3Engine* Engine(JNIEnv* env, jlong handle) {
  auto found = engines.find(handle);
  if (found != engines.end()) return found->second.get();
  Error(env, "AEC3 session is not active");
  return nullptr;
}
}

extern "C" JNIEXPORT jlong JNICALL
Java_pro_momin_localmind_Aec3_create(JNIEnv* env, jclass) {
  try {
    auto engine = std::make_unique<Aec3Engine>();
    std::lock_guard<std::mutex> guard(engines_mutex);
    if (next_handle == std::numeric_limits<jlong>::max()) {
      Error(env, "AEC3 session identifiers exhausted");
      return 0;
    }
    const jlong handle = next_handle++;
    engines.emplace(handle, std::move(engine));
    return handle;
  } catch (const std::bad_alloc&) {
    jclass error = env->FindClass("java/lang/OutOfMemoryError");
    if (error) env->ThrowNew(error, "AEC3 allocation failed");
    return 0;
  } catch (const std::exception& e) {
    Error(env, e.what());
    return 0;
  }
}

extern "C" JNIEXPORT void JNICALL
Java_pro_momin_localmind_Aec3_destroy(JNIEnv* env, jclass, jlong handle) {
  std::lock_guard<std::mutex> guard(engines_mutex);
  if (!engines.erase(handle)) Error(env, "AEC3 session is not active");
}

extern "C" JNIEXPORT void JNICALL
Java_pro_momin_localmind_Aec3_renderFrame(JNIEnv* env, jclass, jlong handle, jshortArray input, jint offset, jint count) {
  int16_t frame[480];
  if (count < 80 || count > 480) {
    Error(env, "invalid render frame size", "java/lang/IllegalArgumentException");
    return;
  }
  if (!Frame(env, input, offset, count)) return;
  env->GetShortArrayRegion(input, offset, count, frame);
  if (env->ExceptionCheck()) return;
  std::lock_guard<std::mutex> guard(engines_mutex);
  Aec3Engine* engine = Engine(env, handle);
  if (!engine) return;
  try { engine->Render(frame, count); }
  catch (const std::exception& e) { Error(env, e.what()); }
}

extern "C" JNIEXPORT void JNICALL
Java_pro_momin_localmind_Aec3_captureFrame(JNIEnv* env, jclass, jlong handle, jshortArray input, jint offset) {
  int16_t frame[Aec3Engine::kSamples];
  if (!Frame(env, input, offset, Aec3Engine::kSamples)) return;
  env->GetShortArrayRegion(input, offset, Aec3Engine::kSamples, frame);
  if (env->ExceptionCheck()) return;
  std::lock_guard<std::mutex> guard(engines_mutex);
  Aec3Engine* engine = Engine(env, handle);
  if (!engine) return;
  try { engine->Capture(frame); }
  catch (const std::exception& e) { Error(env, e.what()); return; }
  env->SetShortArrayRegion(input, offset, Aec3Engine::kSamples, frame);
}

extern "C" JNIEXPORT jdoubleArray JNICALL
Java_pro_momin_localmind_Aec3_readMetrics(JNIEnv* env, jclass, jlong handle) {
  webrtc::EchoControl::Metrics m;
  {
    std::lock_guard<std::mutex> guard(engines_mutex);
    Aec3Engine* engine = Engine(env, handle);
    if (!engine) return nullptr;
    try { m = engine->Metrics(); }
    catch (const std::exception& e) { Error(env, e.what()); return nullptr; }
  }
  jdouble data[] = {m.echo_return_loss, m.echo_return_loss_enhancement, static_cast<double>(m.delay_ms)};
  jdoubleArray result = env->NewDoubleArray(3);
  if (result) env->SetDoubleArrayRegion(result, 0, 3, data);
  return result;
}
