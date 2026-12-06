/* LocalMind's "Whisper on phone": PerfTrack's ptwhisper.c (phone/android/jni, the same ptw_* core and filters) with
 * the JNI layer for pro.momin.localmind.WhisperNative and without the ggml Silero VAD (LocalMind runs Silero through
 * ONNX Runtime). */
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "whisper.h"

static long long now_ms(void) {
    struct timespec t;
#ifdef _WIN32
    timespec_get(&t, TIME_UTC);
#else
    clock_gettime(CLOCK_MONOTONIC, &t);
#endif
    return (long long) t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void quiet_log(enum ggml_log_level level, const char * text, void * user) { (void) level; (void) text; (void) user; }

/* Loads a ggml model file; NULL when it can't (missing, corrupt). */
void * ptw_init(const char * path) {
    whisper_log_set(quiet_log, NULL);
    struct whisper_context_params cp = whisper_context_default_params();
    cp.use_gpu = false;
    cp.flash_attn = false;
    return whisper_init_from_file_with_params(path, cp);
}

void ptw_free(void * ctx) {
    if (ctx) whisper_free((struct whisper_context *) ctx);
}

/* 16 kHz mono float PCM -> text (malloc'd, the caller frees), or NULL on an error. Greedy, English, no context from
 * earlier clips, one segment, no timestamps, non-speech tokens suppressed. audio_ctx > 0 shortens the encoder for short
 * clips (0 = the full 30 s window). *ms = time taken. */
float ptw_last_nsp = 0;     /* the highest no-speech probability of the last call (for the log) */
const char * ptw_last_lang = "";   /* 2.9: the language of the last call (detected with "auto"), e.g. "zh" */

/* A segment Whisper rates as probably not speech AND that is one of its known inventions on noise ("you", "Thank you.")
 * is dropped. Real words are kept whatever the rating (2.3.1: near-field phone audio can rate high). */
#define PTW_NO_SPEECH 0.6f
#include <ctype.h>
/* 1 = a known invention that is also a real reply ("you", "Thank you."): dropped only when rated not speech; 2 = one
 * nobody dictates (t164, the user in the car: "Thanks for watching." after the words): dropped whatever the rating.
 * t164: text with non-ASCII letters (Chinese) is never "" (before, a Chinese segment rated not speech was dropped);
 * non-ASCII punctuation ("Thanks for watching…", curly quotes) is skipped like ASCII punctuation. */
static int ptw_hallucination(const char * t) {
    char b[64]; int n = 0, wide = 0;
    for (; *t; t++) {
        const unsigned char * u = (const unsigned char *) t;
        if (u[0] >= 0x80) {
            // #334 review nit: punctuation (… “ ” ’ — U+2000-203F; 、。 U+3001-3002; ！，？ U+FF01/0C/1F) isn't a letter
            if ((u[0] == 0xE2 && u[1] == 0x80 && u[2] >= 0x80 && u[2] <= 0xBF) || (u[0] == 0xE3 && u[1] == 0x80 && (u[2] == 0x81 || u[2] == 0x82))
                    || (u[0] == 0xEF && u[1] == 0xBC && (u[2] == 0x81 || u[2] == 0x8C || u[2] == 0x9F))) { t += 2; continue; }
            wide = 1;
        }
        else if (n < 63 && (isalpha(u[0]) || u[0] == ' ')) b[n++] = (char) tolower(u[0]);
    }
    b[n] = 0;
    if (wide) return 0;
    char * s = b; while (*s == ' ') s++;
    for (int e = (int) strlen(s) - 1; e >= 0 && s[e] == ' '; e--) s[e] = 0;
    static const char * always[] = { "thanks for watching", "thank you for watching", "thanks for watching and see you next time",
        "please subscribe", "subscribe to my channel", "like and subscribe" };
    for (unsigned i = 0; i < sizeof always / sizeof *always; i++) if (!strcmp(s, always[i])) return 2;
    static const char * known[] = { "", "you", "thank you", "bye", "so", "okay" };
    for (unsigned i = 0; i < sizeof known / sizeof *known; i++) if (!strcmp(s, known[i])) return 1;
    return 0;
}
static int ptw_drop(struct whisper_context * c, int i) {
    int h = ptw_hallucination(whisper_full_get_segment_text(c, i));
    return h == 2 || (h == 1 && whisper_full_get_segment_no_speech_prob(c, i) > PTW_NO_SPEECH);
}
#define PTW_DROP(c, i) ptw_drop(c, i)

/* 2.6 (the user's 21:29 / 21:30 finals: "Sand it." ~75 times): Whisper's repetition loop. fallback = finals: a decode
 * that fails the entropy (2.4) / log-probability (-1.0) checks is redone at temperature 0.4, then 0.8. Partials keep one
 * greedy pass. The tokens are capped by the clip's length (5 a second + 8): 2 s gave 656 characters before. lang: "en", or
 * "auto" for the multilingual models (large-v3-turbo). */
char * ptw_transcribe(void * ctx, const float * pcm, int n, int threads, int audio_ctx, const char * prompt, int beam,
                      int fallback, const char * lang, int * ms) {
    long long t0 = now_ms();
    /* 2.5: beam > 1 = beam search (finals, when fast enough); the user's vocabulary as the initial prompt */
    struct whisper_full_params p = whisper_full_default_params(beam > 1 ? WHISPER_SAMPLING_BEAM_SEARCH : WHISPER_SAMPLING_GREEDY);
    if (beam > 1) p.beam_search.beam_size = beam;
    if (prompt && *prompt) p.initial_prompt = prompt;
    p.n_threads = threads > 0 ? threads : 4;
    p.language = lang && *lang ? lang : "en";
    p.detect_language = false;
    p.translate = false;
    p.no_context = true;
    p.single_segment = true;
    p.no_timestamps = false;          /* with <|notimestamps|> in the prompt the no-speech probability is always ~0 */
    p.print_progress = p.print_realtime = p.print_timestamps = p.print_special = false;
    p.suppress_blank = true;
    p.suppress_nst = true;
    p.audio_ctx = audio_ctx;
    p.entropy_thold = 2.4f;
    p.logprob_thold = -1.0f;
    p.temperature_inc = fallback ? 0.4f : 0.0f;
    if (fallback == 2) p.temperature = 0.4f;    /* 2.9: a final that came back as a loop is decoded again, sampled */
    p.greedy.best_of = 2;               /* the sampled re-decodes (temperature > 0): two tries, not five */
    /* Chinese: about a token a character, spoken faster than English words (2.9: "改成自动模式" x3 from 2.8 s) */
    p.max_tokens = (int) ((long long) n * (p.language && strcmp(p.language, "en") ? 8 : 5) / 16000) + 8;
    if (whisper_full((struct whisper_context *) ctx, p, pcm, n) != 0) return NULL;
    struct whisper_context * c = (struct whisper_context *) ctx;
    ptw_last_lang = whisper_lang_str(whisper_full_lang_id(c));
    if (!ptw_last_lang) ptw_last_lang = "";
    size_t len = 0;
    int segs = whisper_full_n_segments(c);
    ptw_last_nsp = 0;
    for (int i = 0; i < segs; i++) {
        float nsp = whisper_full_get_segment_no_speech_prob(c, i);
        if (nsp > ptw_last_nsp) ptw_last_nsp = nsp;
        if (!PTW_DROP(c, i)) len += strlen(whisper_full_get_segment_text(c, i));
    }
    char * out = (char *) malloc(len + 1);
    if (!out) return NULL;
    out[0] = 0;
    for (int i = 0; i < segs; i++)
        if (!PTW_DROP(c, i)) strcat(out, whisper_full_get_segment_text(c, i));
    if (ms) *ms = (int) (now_ms() - t0);
    return out;
}

const char * ptw_info(void) { return whisper_print_system_info(); }

#ifdef __ANDROID__
#include <jni.h>

JNIEXPORT jlong JNICALL Java_pro_momin_localmind_WhisperNative_nInit(JNIEnv * env, jclass c, jstring path) {
    const char * p = (*env)->GetStringUTFChars(env, path, NULL);
    void * ctx = ptw_init(p);
    (*env)->ReleaseStringUTFChars(env, path, p);
    return (jlong) (intptr_t) ctx;
}

JNIEXPORT void JNICALL Java_pro_momin_localmind_WhisperNative_nFree(JNIEnv * env, jclass c, jlong ctx) {
    ptw_free((void *) (intptr_t) ctx);
}

JNIEXPORT jstring JNICALL Java_pro_momin_localmind_WhisperNative_nTranscribe(JNIEnv * env, jclass c, jlong ctx, jfloatArray pcm,
                                                                               jint threads, jint audioCtx, jstring prompt, jint beam,
                                                                               jint fallback, jstring lang) {
    jsize n = (*env)->GetArrayLength(env, pcm);
    jfloat * a = (*env)->GetFloatArrayElements(env, pcm, NULL);
    const char * pr = prompt ? (*env)->GetStringUTFChars(env, prompt, NULL) : NULL;
    const char * lg = lang ? (*env)->GetStringUTFChars(env, lang, NULL) : NULL;
    int ms = 0;
    char * text = ptw_transcribe((void *) (intptr_t) ctx, a, n, threads, audioCtx, pr, beam, fallback, lg, &ms);
    if (pr) (*env)->ReleaseStringUTFChars(env, prompt, pr);
    if (lg) (*env)->ReleaseStringUTFChars(env, lang, lg);
    (*env)->ReleaseFloatArrayElements(env, pcm, a, JNI_ABORT);
    if (!text) return NULL;
    jstring s = (*env)->NewStringUTF(env, text);
    free(text);
    return s;
}

JNIEXPORT jfloat JNICALL Java_pro_momin_localmind_WhisperNative_nNoSpeech(JNIEnv * env, jclass c) {
    return ptw_last_nsp;
}

JNIEXPORT jstring JNICALL Java_pro_momin_localmind_WhisperNative_nLang(JNIEnv * env, jclass c) {
    return (*env)->NewStringUTF(env, ptw_last_lang ? ptw_last_lang : "");
}

JNIEXPORT jstring JNICALL Java_pro_momin_localmind_WhisperNative_nInfo(JNIEnv * env, jclass c) {
    return (*env)->NewStringUTF(env, ptw_info());
}
#endif
