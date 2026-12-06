package pro.momin.localmind

/** WebRTC AEC3 (liblmaec3.so); frames are 10 ms of mono 16-bit PCM. Port of PerfTrack Aec3.java (#663). */
class Aec3 : AutoCloseable {
    companion object {
        const val FRAME = 160

        @Volatile private var loaded: Boolean? = null

        /** True when the native library loads on this phone (arm64 only). */
        @Synchronized
        fun available(): Boolean {
            loaded?.let { return it }
            val ok = try { System.loadLibrary("lmaec3"); true } catch (e: Throwable) { false }
            loaded = ok
            return ok
        }

        @JvmStatic private external fun create(): Long
        @JvmStatic private external fun destroy(handle: Long)
        @JvmStatic private external fun renderFrame(handle: Long, samples: ShortArray, offset: Int, count: Int)
        @JvmStatic private external fun captureFrame(handle: Long, samples: ShortArray, offset: Int)
        @JvmStatic private external fun readMetrics(handle: Long): DoubleArray?
    }

    private var handle: Long

    init {
        if (!available()) throw IllegalStateException("AEC3 library unavailable")
        handle = create()
        if (handle == 0L) throw IllegalStateException("AEC3 initialization failed")
    }

    @Synchronized
    fun render(samples: ShortArray, offset: Int, sampleRate: Int) {
        require(sampleRate in 8000..48000 && sampleRate % 100 == 0) { "unsupported playback sample rate" }
        check(samples, offset, sampleRate / 100)
        renderFrame(handle, samples, offset, sampleRate / 100)
    }

    @Synchronized
    fun capture(samples: ShortArray, offset: Int) {
        check(samples, offset, FRAME)
        captureFrame(handle, samples, offset)
    }

    /** "ERL x dB, ERLE y dB, delay z ms", for the log. */
    @Synchronized
    fun metrics(): String {
        if (handle == 0L) return "AEC3 closed"
        val m = readMetrics(handle) ?: return "AEC3 metrics unavailable"
        return String.format(java.util.Locale.ROOT, "AEC3 ERL %.1f dB, ERLE %.1f dB, delay %.0f ms", m[0], m[1], m[2])
    }

    private fun check(samples: ShortArray, offset: Int, count: Int) {
        check(handle != 0L) { "AEC3 closed" }
        require(offset >= 0 && offset <= samples.size - count) { "AEC3 needs a complete 10 ms frame" }
    }

    @Synchronized
    override fun close() {
        if (handle != 0L) { destroy(handle); handle = 0L }
    }
}

/** One reading's render and capture stream (port of PerfTrack Aec3Session.java). */
class Aec3Session : AutoCloseable {
    private val aec = Aec3()
    private val input = ShortArray(Aec3.FRAME)
    private val output = ShortArray(Aec3.FRAME)
    private var pos = 0
    @Volatile private var closed = false

    @Synchronized
    fun render(frame: ShortArray, rate: Int) {
        if (!closed) aec.render(frame, 0, rate)
    }

    /** Cleans [count] microphone samples in place; the output is one 10 ms frame late. */
    @Synchronized
    fun capture(samples: ShortArray, count: Int) {
        if (closed) return
        for (i in 0 until count) {
            input[pos] = samples[i]
            samples[i] = output[pos]
            if (++pos == Aec3.FRAME) {
                System.arraycopy(input, 0, output, 0, input.size)
                aec.capture(output, 0)
                pos = 0
            }
        }
    }

    @Synchronized fun metrics(): String = aec.metrics()
    fun active(): Boolean = !closed

    @Synchronized
    override fun close() {
        if (!closed) { closed = true; aec.close() }
    }
}
