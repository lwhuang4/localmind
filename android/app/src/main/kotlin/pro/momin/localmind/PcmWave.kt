package pro.momin.localmind

import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile

/** Reads a PCM WAV (Android TTS output) in mono 10 ms frames. Port of PerfTrack PcmWave.java. */
class PcmWave(path: File) : AutoCloseable {
    val rate: Int
    private val file: RandomAccessFile
    private val channels: Int
    private val raw: ByteArray
    private var remaining: Long
    private var frameNumber = 0L

    init {
        val input = RandomAccessFile(path, "r")
        try {
            if (tag(input) != "RIFF") throw IOException("TTS output is not RIFF")
            val riffEnd = u32(input) + 8
            if (tag(input) != "WAVE" || riffEnd > input.length()) throw IOException("invalid TTS WAV")
            var r = 0; var c = 0; var bits = 0; var format = 0
            var dataAt = -1L; var dataSize = 0L
            while (input.filePointer + 8 <= riffEnd) {
                val name = tag(input)
                val size = u32(input)
                val start = input.filePointer
                val end = start + size + (size and 1)
                if (end > riffEnd) throw IOException("truncated TTS WAV")
                if (name == "fmt ") {
                    if (size < 16) throw IOException("invalid TTS WAV format")
                    format = u16(input); c = u16(input); r = u32(input).toInt()
                    u32(input); u16(input); bits = u16(input)
                } else if (name == "data") {
                    dataAt = start; dataSize = size
                }
                input.seek(end)
            }
            if (format != 1 || bits != 16 || (c != 1 && c != 2) || r < 8000 || r > 48000 ||
                dataAt < 0 || dataSize == 0L || dataSize % (2 * c) != 0L
            ) throw IOException("unsupported TTS WAV format")
            rate = r; channels = c; remaining = dataSize
            raw = ByteArray(((r + 99) / 100) * c * 2)
            file = input
            input.seek(dataAt)
        } catch (e: Exception) {
            input.close()
            throw e
        }
    }

    /** Up to 10 ms of samples; fractional-rate frames alternate in length. */
    fun read(frame: ShortArray): Int {
        require(frame.size >= (rate + 99) / 100) { "short PCM frame" }
        val size = (((frameNumber + 1) * rate) / 100 - (frameNumber * rate) / 100).toInt()
        frameNumber++
        val n = minOf(size.toLong(), remaining / (channels * 2)).toInt()
        file.readFully(raw, 0, n * channels * 2)
        for (i in 0 until n) {
            val o = i * channels * 2
            val a = ((raw[o].toInt() and 255) or ((raw[o + 1].toInt() and 255) shl 8)).toShort().toInt()
            val b = if (channels == 2) ((raw[o + 2].toInt() and 255) or ((raw[o + 3].toInt() and 255) shl 8)).toShort().toInt() else a
            frame[i] = ((a + b) / 2).toShort()
        }
        java.util.Arrays.fill(frame, n, frame.size, 0.toShort())
        remaining -= n.toLong() * channels * 2
        return n
    }

    private fun u16(f: RandomAccessFile): Int {
        val a = f.read(); val b = f.read()
        if ((a or b) < 0) throw EOFException()
        return a or (b shl 8)
    }

    private fun u32(f: RandomAccessFile): Long = u16(f).toLong() or (u16(f).toLong() shl 16)

    private fun tag(f: RandomAccessFile): String {
        val b = ByteArray(4)
        f.readFully(b)
        return String(b, Charsets.US_ASCII)
    }

    override fun close() = file.close()
}

/** Streams playback samples into contiguous 16 kHz, 10 ms reference frames. Port of PerfTrack RenderReference.java. */
class RenderReference(private val inputRate: Int, private val sink: (ShortArray) -> Unit) {
    private val out = ShortArray(FRAME)
    private var index = -1L
    private var next = 0L
    private var used = 0
    private var previous: Short = 0

    init {
        require(inputRate in 8000..48000) { "unsupported playback rate" }
    }

    fun push(samples: ShortArray, count: Int) {
        require(count in 0..samples.size) { "invalid playback samples" }
        for (i in 0 until count) {
            val current = samples[i]
            index++
            val right = index * RATE
            if (index == 0L) previous = current
            while (next <= right) {
                val fraction = if (index == 0L) 0L else next - (index - 1) * RATE
                out[used++] = (previous + ((current - previous).toLong() * fraction / RATE).toInt()).toShort()
                if (used == FRAME) { sink(out); used = 0 }
                next += inputRate
            }
            previous = current
        }
    }

    companion object {
        private const val RATE = 16000
        private const val FRAME = RATE / 100
    }
}
