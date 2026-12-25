package app.tn.tn

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Voice messages of earlier versions are m4a; speech recognition reads WAV. */
object TnAudio {
    private const val HEADER = 44
    private const val WAIT_US = 10_000L

    /** Decodes the first audio track of [source] to 16-bit PCM in [target]. */
    fun toWav(source: String, target: String) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(source)
            val track = (0 until extractor.trackCount).first {
                mime(extractor.getTrackFormat(it)).startsWith("audio/")
            }
            extractor.selectTrack(track)
            val input = extractor.getTrackFormat(track)
            val decoder = MediaCodec.createDecoderByType(mime(input))
            codec = decoder
            decoder.configure(input, null, null, 0)
            decoder.start()
            RandomAccessFile(File(target), "rw").use { out ->
                out.setLength(0)
                out.write(ByteArray(HEADER))
                val format = decode(extractor, decoder, out) ?: input
                writeHeader(
                    out,
                    format.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                    format.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
                )
            }
        } finally {
            codec?.release()
            extractor.release()
        }
    }

    private fun mime(f: MediaFormat) = f.getString(MediaFormat.KEY_MIME).orEmpty()

    /** Returns the format of the decoded sound: it may differ from the file's. */
    private fun decode(
        extractor: MediaExtractor,
        decoder: MediaCodec,
        out: RandomAccessFile,
    ): MediaFormat? {
        val info = MediaCodec.BufferInfo()
        var format: MediaFormat? = null
        var fed = false
        while (true) {
            if (!fed) {
                val i = decoder.dequeueInputBuffer(WAIT_US)
                if (i >= 0) {
                    val size = extractor.readSampleData(decoder.getInputBuffer(i)!!, 0)
                    if (size < 0) {
                        decoder.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        fed = true
                    } else {
                        decoder.queueInputBuffer(i, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val o = decoder.dequeueOutputBuffer(info, WAIT_US)
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                format = decoder.outputFormat
            } else if (o >= 0) {
                val chunk = ByteArray(info.size)
                decoder.getOutputBuffer(o)!!.apply { position(info.offset) }.get(chunk)
                out.write(chunk)
                decoder.releaseOutputBuffer(o, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return format
            }
        }
    }

    private fun writeHeader(out: RandomAccessFile, rate: Int, channels: Int) {
        val size = (out.length() - HEADER).toInt()
        val header = ByteBuffer.allocate(HEADER).order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(size + HEADER - 8)
            .put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(channels.toShort())
            .putInt(rate).putInt(rate * channels * 2)
            .putShort((channels * 2).toShort()).putShort(16)
            .put("data".toByteArray()).putInt(size)
        out.seek(0)
        out.write(header.array())
    }
}
