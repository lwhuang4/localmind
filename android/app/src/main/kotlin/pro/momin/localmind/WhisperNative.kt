package pro.momin.localmind

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * "Whisper on phone" (PerfTrack WhisperLocal): whisper.cpp in liblmwhisper.so (tool/build_whisper.sh).
 * Dart: MethodChannel "localmind/whisper":
 * - available -> Boolean (the library loads);
 * - load {path} -> String (whisper.cpp's system info) or error "load_failed"; a model already loaded is freed first;
 * - transcribe {pcm: Float32List 16 kHz mono, threads, audioCtx, prompt, beam, fallback (0 partial, 1 final,
 *   2 sampled re-decode), lang} -> {text, noSpeech, lang, ms} or error "transcribe_failed";
 * - free;
 * - sha256 {path} -> the file's SHA-256 (hex), for the downloaded model.
 * Calls run one at a time on a background thread, in order.
 */
class WhisperNative : MethodChannel.MethodCallHandler {
    companion object {
        private var lib: Boolean? = null

        fun available(): Boolean = lib ?: try {
            System.loadLibrary("lmwhisper"); true
        } catch (_: Throwable) {
            false
        }.also { lib = it }

        @JvmStatic external fun nInit(path: String): Long
        @JvmStatic external fun nFree(ctx: Long)
        @JvmStatic external fun nTranscribe(
            ctx: Long, pcm: FloatArray, threads: Int, audioCtx: Int, prompt: String?, beam: Int,
            fallback: Int, lang: String?
        ): String?
        @JvmStatic external fun nNoSpeech(): Float
        @JvmStatic external fun nLang(): String
        @JvmStatic external fun nInfo(): String
    }

    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "whisper").apply { priority = Thread.MAX_PRIORITY } }
    private val main = Handler(Looper.getMainLooper())
    private var ctx = 0L

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(available())
            "load" -> {
                val path = call.argument<String>("path") ?: return result.error("bad_args", "path", null)
                worker.execute {
                    if (!available()) return@execute post { result.error("no_library", "liblmwhisper.so is missing", null) }
                    if (ctx != 0L) { nFree(ctx); ctx = 0L }
                    val c = nInit(path)
                    if (c == 0L) post { result.error("load_failed", "Whisper could not load $path", null) }
                    else { ctx = c; val info = nInfo(); post { result.success(info) } }
                }
            }
            "transcribe" -> {
                val pcm = call.argument<FloatArray>("pcm") ?: return result.error("bad_args", "pcm", null)
                val threads = call.argument<Int>("threads") ?: 4
                val audioCtx = call.argument<Int>("audioCtx") ?: 0
                val prompt = call.argument<String>("prompt")
                val beam = call.argument<Int>("beam") ?: 1
                val fallback = call.argument<Int>("fallback") ?: 0
                val lang = call.argument<String>("lang")
                worker.execute {
                    if (ctx == 0L) return@execute post { result.error("not_loaded", "No Whisper model is loaded", null) }
                    val t0 = System.currentTimeMillis()
                    val text = nTranscribe(ctx, pcm, threads, audioCtx, prompt, beam, fallback, lang)
                    val ms = System.currentTimeMillis() - t0
                    if (text == null) post { result.error("transcribe_failed", "whisper.cpp failed", null) }
                    else {
                        val out = mapOf("text" to text, "noSpeech" to nNoSpeech().toDouble(), "lang" to nLang(), "ms" to ms)
                        post { result.success(out) }
                    }
                }
            }
            "sha256" -> {
                val path = call.argument<String>("path") ?: return result.error("bad_args", "path", null)
                Thread {
                    try {
                        val md = java.security.MessageDigest.getInstance("SHA-256")
                        java.io.FileInputStream(path).use { input ->
                            val buf = ByteArray(1 shl 16)
                            while (true) { val n = input.read(buf); if (n < 0) break; md.update(buf, 0, n) }
                        }
                        val hex = md.digest().joinToString("") { "%02x".format(it) }
                        post { result.success(hex) }
                    } catch (e: Exception) {
                        post { result.error("sha256_failed", e.message, null) }
                    }
                }.start()
            }
            "free" -> worker.execute { if (ctx != 0L) { nFree(ctx); ctx = 0L }; post { result.success(null) } }
            else -> result.notImplemented()
        }
    }

    private fun post(block: () -> Unit) { main.post(block) }

    fun dispose() {
        worker.execute { if (ctx != 0L) { nFree(ctx); ctx = 0L } }
        worker.shutdown()
    }
}
