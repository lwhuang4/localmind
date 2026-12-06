package pro.momin.localmind

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/**
 * 16 kHz mono PCM16 microphone frames (20 ms, 320 samples) for talk-over and the wake word.
 * Arguments {"mode": "plain" | "built-in" | "aec3"} (PerfTrack WhisperRec's talk-over engines, #663):
 * - "plain": the speech-recognition source, nothing else (the wake word);
 * - "built-in": the voice-call source with Android's AcousticEchoCanceler;
 * - "aec3": the speech-recognition source, each read cleaned by the reading's Aec3Session (Aec3Speaker.session).
 * The first event is {"aec": Boolean (echo cancelling really on), "bt": Boolean (output on Bluetooth)}; then ByteArray
 * frames (little-endian PCM16).
 */
class MicPcm(private val context: Context) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var running = false
    private var thread: Thread? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        val mode = ((arguments as? Map<*, *>)?.get("mode") as? String) ?: "plain"
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            events.error("no_permission", "Microphone permission is not granted", null)
            return
        }
        val rate = 16000
        val frame = 320
        val minBuf = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val source = if (mode == "built-in") MediaRecorder.AudioSource.VOICE_COMMUNICATION
                     else MediaRecorder.AudioSource.VOICE_RECOGNITION
        val record = try {
            AudioRecord(source, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minBuf, frame * 2 * 4))
        } catch (e: Exception) {
            events.error("mic_failed", e.message, null); return
        }
        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release(); events.error("mic_failed", "AudioRecord did not initialize", null); return
        }
        var aec: AcousticEchoCanceler? = null
        if (mode == "built-in" && AcousticEchoCanceler.isAvailable()) {
            aec = AcousticEchoCanceler.create(record.audioSessionId)?.also { it.enabled = true }
        }
        val aecOn = when (mode) {
            "built-in" -> aec?.enabled == true
            "aec3" -> Aec3Speaker.session != null
            else -> false
        }
        events.success(mapOf("aec" to aecOn, "bt" to bluetoothOutput()))
        running = true
        record.startRecording()
        thread = Thread {
            val buf = ShortArray(frame)
            try {
                while (running) {
                    var read = 0
                    while (running && read < frame) {
                        val n = record.read(buf, read, frame - read)
                        if (n <= 0) break
                        read += n
                    }
                    if (!running || read < frame) break
                    if (mode == "aec3") {
                        val s = Aec3Speaker.session
                        if (s != null && s.active()) {
                            try { s.capture(buf, frame) } catch (_: Throwable) {}
                        }
                    }
                    val bytes = ByteArray(frame * 2)
                    for (i in 0 until frame) {
                        val v = buf[i].toInt()
                        bytes[2 * i] = (v and 255).toByte()
                        bytes[2 * i + 1] = ((v shr 8) and 255).toByte()
                    }
                    main.post { if (running) events.success(bytes) }
                }
            } finally {
                try { record.stop() } catch (_: Exception) {}
                aec?.release()
                record.release()
            }
        }.also { it.start() }
    }

    override fun onCancel(arguments: Any?) = stop()

    fun stop() {
        running = false
        thread?.join(500)
        thread = null
    }

    /** PerfTrack BargeIn uses a 12 dB bar on Bluetooth (a car's speakers), 6 dB otherwise. */
    private fun bluetoothOutput(): Boolean {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                it.type == AudioDeviceInfo.TYPE_BLE_HEADSET || it.type == AudioDeviceInfo.TYPE_BLE_SPEAKER
        }
    }
}
