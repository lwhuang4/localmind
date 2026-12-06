package pro.momin.localmind

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.Locale

/**
 * Read-aloud with WebRTC AEC3 talk-over (PerfTrack Speak.startAec3 + Aec3Playback, #663): the phone voice renders
 * each piece to a WAV privately, it is played with AudioTrack, and the same PCM goes to AEC3 as the far-end
 * reference, so the microphone (MicPcm, mode "aec3") hears the user without the reading.
 * Dart: MethodChannel "localmind/aec3_speaker" (available, speak {pieces, lang?, rate}, stop; lang null = the engine's own) and EventChannel
 * "localmind/aec3_speaker/events": {"type":"done"} or {"type":"error","error":..,"at":piece index}.
 */
class Aec3Speaker(private val context: Context) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    companion object {
        private const val TAG = "LocalMindAec3"

        /** The reading's AEC3 session while one plays (MicPcm cleans the microphone with it). */
        @Volatile var session: Aec3Session? = null
            private set
    }

    private val main = Handler(Looper.getMainLooper())
    private val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val attrs = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    private var tts: TextToSpeech? = null
    private var ready = false
    private var events: EventChannel.EventSink? = null
    private var playback: Playback? = null
    private var focus: AudioFocusRequest? = null

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) { events = sink }
    override fun onCancel(arguments: Any?) { events = null }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(Aec3.available())
            "speak" -> {
                val pieces = call.argument<List<String>>("pieces") ?: emptyList()
                val lang = call.argument<String>("lang")
                val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                withTts { ok -> result.success(ok && start(pieces, lang, rate)) }
            }
            "stop" -> { stop(); result.success(null) }
            else -> result.notImplemented()
        }
    }

    private fun withTts(then: (Boolean) -> Unit) {
        tts?.let { if (ready) { then(true); return } }
        tts = TextToSpeech(context) { status ->
            main.post {
                ready = status == TextToSpeech.SUCCESS
                if (ready) {
                    tts?.setAudioAttributes(attrs)
                    tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                        override fun onStart(id: String) {}
                        override fun onDone(id: String) { playback?.synthesisEvent(id, false) }
                        @Deprecated("Deprecated in Java")
                        override fun onError(id: String) { playback?.synthesisEvent(id, true) }
                        override fun onStop(id: String, interrupted: Boolean) { playback?.synthesisEvent(id, true) }
                    })
                }
                then(ready)
            }
        }
    }

    private fun start(pieces: List<String>, lang: String?, rate: Float): Boolean {
        if (pieces.isEmpty() || !Aec3.available()) return false
        stop()
        val t = tts ?: return false
        if (lang != null) t.language = Locale.forLanguageTag(lang)
        t.setSpeechRate(rate)
        val s = try { Aec3Session() } catch (e: Throwable) { Log.w(TAG, "AEC3 init failed", e); return false }
        val p = Playback(t, pieces, s)
        session = s
        playback = p
        requestFocus()
        Thread(p, "aec3-playback").start()
        return true
    }

    fun stop() {
        playback?.cancel()
        playback = null
        endSession()
        dropFocus()
    }

    private fun endSession() {
        val s = session ?: return
        session = null
        try { Log.i(TAG, s.metrics()) } catch (_: Throwable) {}
        s.close()
    }

    private fun ended(p: Playback, error: String?, at: Int) = main.post {
        if (playback !== p) return@post
        playback = null
        endSession()
        dropFocus()
        events?.success(if (error == null) mapOf("type" to "done") else mapOf("type" to "error", "error" to error, "at" to at))
    }

    private fun requestFocus() {
        val f = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(attrs).build()
        focus = f
        am.requestAudioFocus(f)
    }

    private fun dropFocus() {
        focus?.let { am.abandonAudioFocusRequest(it) }
        focus = null
    }

    fun dispose() {
        stop()
        tts?.shutdown()
        tts = null
    }

    /** One reading: synthesize each piece to a WAV, play it, feed the same PCM to AEC3 (PerfTrack Aec3Playback). */
    private inner class Playback(
        private val tts: TextToSpeech,
        private val pieces: List<String>,
        private val aec: Aec3Session,
    ) : Runnable {
        private val lock = Object()
        @Volatile private var cancelled = false
        @Volatile private var track: AudioTrack? = null
        private var waiting: String? = null
        private var synthDone = false
        private var synthError = false
        private val prefix = "lm-aec3-${SystemClock.elapsedRealtime()}-"

        fun synthesisEvent(id: String, error: Boolean) = synchronized(lock) {
            if (id != waiting) return@synchronized
            synthError = error
            synthDone = true
            lock.notifyAll()
        }

        fun cancel() = synchronized(lock) {
            cancelled = true
            lock.notifyAll()
            track?.let { try { it.pause(); it.flush() } catch (_: IllegalStateException) {} }
        }

        private fun synthesize(text: String, out: File, id: String) {
            synchronized(lock) {
                waiting = id; synthDone = false; synthError = false
                if (tts.synthesizeToFile(text, Bundle(), out, id) != TextToSpeech.SUCCESS) {
                    waiting = null
                    throw IOException("TTS could not synthesize audio")
                }
                val end = SystemClock.elapsedRealtime() + 30000
                while (!cancelled && !synthDone && SystemClock.elapsedRealtime() < end) {
                    lock.wait(maxOf(1L, end - SystemClock.elapsedRealtime()))
                }
                waiting = null
                if (cancelled) return
                if (!synthDone) throw IOException("TTS synthesis timed out")
                if (synthError) throw IOException("TTS synthesis failed")
            }
        }

        override fun run() {
            var i = 0
            var error: String? = null
            try {
                context.cacheDir.listFiles { _, n -> n.startsWith("lm-aec3-tts-") && n.endsWith(".wav") }?.forEach {
                    if (it.lastModified() < System.currentTimeMillis() - 1800000) it.delete()
                }
                while (i < pieces.size && !cancelled) {
                    val f = File.createTempFile("lm-aec3-tts-", ".wav", context.cacheDir)
                    try {
                        synthesize(pieces[i], f, prefix + i)
                        if (!cancelled) play(f)
                    } finally {
                        f.delete()
                    }
                    if (!cancelled) i++
                }
            } catch (e: Exception) {
                if (e is InterruptedException) Thread.currentThread().interrupt()
                if (!cancelled) error = e.toString()
            } finally {
                if (!cancelled) ended(this, error, i)
            }
        }

        private fun play(path: File) {
            PcmWave(path).use { wave ->
                val rate = wave.rate
                val frameSize = (rate + 99) / 100
                val minimum = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
                if (minimum <= 0) throw IOException("audio output does not support TTS sample rate")
                val t = AudioTrack.Builder().setAudioAttributes(attrs)
                    .setAudioFormat(
                        AudioFormat.Builder().setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()
                    )
                    .setBufferSizeInBytes(maxOf(minimum, frameSize * 4))
                    .setTransferMode(AudioTrack.MODE_STREAM).build()
                try {
                    if (t.state != AudioTrack.STATE_INITIALIZED) throw IOException("audio output did not initialize")
                    synchronized(lock) {
                        if (cancelled) return
                        track = t
                        t.play()
                    }
                    val frame = ShortArray(frameSize)
                    val reference = if (rate % 100 == 0) null else RenderReference(rate) { f -> aec.render(f, 16000) }
                    var written = 0L
                    var route = 0
                    var checks = 0
                    while (!cancelled) {
                        val count = wave.read(frame)
                        if (count <= 0) break
                        var off = 0
                        while (!cancelled && off < count) {
                            val n = t.write(frame, off, count - off, AudioTrack.WRITE_BLOCKING)
                            if (n <= 0) throw IOException("audio output write failed: $n")
                            off += n
                        }
                        if (cancelled) break
                        if (reference == null) aec.render(frame, rate) else reference.push(frame, count)
                        written += count
                        if (++checks % 25 == 0) {
                            val d: AudioDeviceInfo? = t.routedDevice
                            if (d != null && route == 0) route = d.id
                            else if (route != 0 && (d == null || d.id != route)) throw IOException("audio output route changed")
                        }
                    }
                    val deadline = SystemClock.elapsedRealtime() + maxOf(2000L, written * 1000 / rate + 2000)
                    while (!cancelled && Integer.toUnsignedLong(t.playbackHeadPosition) < written) {
                        if (SystemClock.elapsedRealtime() >= deadline) throw IOException("audio playback did not finish")
                        Thread.sleep(10)
                    }
                } finally {
                    synchronized(lock) { track = null; t.release() }
                }
            }
        }
    }
}
