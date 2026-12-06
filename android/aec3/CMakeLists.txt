cmake_minimum_required(VERSION 3.16)
project(lmaec3 LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(ANDROID AND NOT CMAKE_BUILD_TYPE STREQUAL "Release")
    message(FATAL_ERROR "The Android AEC3 bridge requires a Release build")
endif()
file(TO_CMAKE_PATH "${AEC3_SRC}" AEC3_SRC)

if(NOT EXISTS "${AEC3_SRC}/src/api/echo_canceller3_factory.h")
    message(FATAL_ERROR "AEC3_SRC must name the pinned webrtc-aec3 checkout")
endif()

file(GLOB_RECURSE AEC3_FILES CONFIGURE_DEPENDS
    "${AEC3_SRC}/src/*.cc" "${AEC3_SRC}/src/*.c" "${AEC3_SRC}/src/*.cpp")
list(FILTER AEC3_FILES EXCLUDE REGEX "/base/jsoncpp/|/base/rtc_base/strings/json\\.cc$|/api/echo_canceller3_config_json\\.cc$")
if(NOT CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|AMD64|amd64")
    list(FILTER AEC3_FILES EXCLUDE REGEX ".*_(avx2|sse2|sse)\\.cc$")
endif()
if(NOT CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64|arm64|ARM64")
    list(FILTER AEC3_FILES EXCLUDE REGEX ".*_neon\\.cc$")
endif()

add_library(aec3_extract STATIC ${AEC3_FILES} aec3_engine.cpp)
set_target_properties(aec3_extract PROPERTIES POSITION_INDEPENDENT_CODE ON)
target_compile_options(aec3_extract PRIVATE -Wno-deprecated -fexceptions -ffunction-sections -fdata-sections)
target_include_directories(aec3_extract PUBLIC
    "${AEC3_SRC}/src" "${AEC3_SRC}/src/api" "${AEC3_SRC}/src/base/rtc_base"
    "${AEC3_SRC}/src/base" "${AEC3_SRC}/src/base/system_wrappers/include"
    "${AEC3_SRC}/src/audio_processing" "${AEC3_SRC}/src/absl"
    "${AEC3_SRC}/src/base/jsoncpp/include" "${AEC3_SRC}/src/audio_processing/aec3"
    "${AEC3_SRC}/src/audio_processing/resampler" "${AEC3_SRC}/src/audio_processing/logging"
    "${AEC3_SRC}/src/audio_processing/include" "${AEC3_SRC}/src/audio_processing/utility"
    "${AEC3_SRC}/src/rtc_base/experiments" "${AEC3_SRC}/src/common_audio"
    "${AEC3_SRC}/src/common_audio/third_party/ooura/fft_size_128")

if(WIN32)
    target_compile_definitions(aec3_extract PUBLIC WEBRTC_WIN)
    set_source_files_properties("${AEC3_SRC}/src/audio_processing/audio_buffer.cc" PROPERTIES COMPILE_OPTIONS "-include;array")
else()
    target_compile_definitions(aec3_extract PUBLIC WEBRTC_LINUX WEBRTC_POSIX)
endif()

if(ANDROID OR AEC3_JNI_TEST)
    add_library(lmaec3 SHARED aec3_jni.cpp)
    target_compile_options(lmaec3 PRIVATE -fexceptions)
    target_link_libraries(lmaec3 PRIVATE aec3_extract)
    if(ANDROID)
        target_link_options(lmaec3 PRIVATE -Wl,--gc-sections -Wl,--exclude-libs,ALL)
    endif()
    if(AEC3_JNI_TEST AND WIN32)
        if(NOT EXISTS "$ENV{JAVA_HOME}/include/jni.h")
            message(FATAL_ERROR "AEC3_JNI_TEST needs JAVA_HOME for JNI headers")
        endif()
        target_include_directories(lmaec3 PRIVATE "$ENV{JAVA_HOME}/include" "$ENV{JAVA_HOME}/include/win32")
        target_link_libraries(lmaec3 PRIVATE winmm)
    endif()
endif()
if(AEC3_SMOKE AND NOT ANDROID)
    file(TO_CMAKE_PATH "${AEC3_SMOKE}" AEC3_SMOKE)
    add_executable(aec3_smoke "${AEC3_SMOKE}")
    target_include_directories(aec3_smoke PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(aec3_smoke PRIVATE aec3_extract)
    if(WIN32)
        target_link_libraries(aec3_smoke PRIVATE winmm)
    endif()
endif()
