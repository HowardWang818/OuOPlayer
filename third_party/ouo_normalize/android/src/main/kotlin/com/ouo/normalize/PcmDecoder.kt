package com.ouo.normalize

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteOrder

/**
 * 1.29.0 MV 對齊: a sound file (a song, or an MV's sound) decoded into mono
 * 16-bit PCM at [RATE] Hz (little-endian, no header), for lining the MV up
 * with the song (mv_align.dart). Each output sample is the average of the
 * input samples it covers, which is enough for finding where the beats are.
 */
object PcmDecoder {
    const val RATE = 8000

    /** False when the file can't be decoded. */
    fun decode(path: String, outPath: String): Boolean {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        val out = BufferedOutputStream(FileOutputStream(File(outPath)))
        try {
            extractor.setDataSource(path)
            val trackIndex = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return false
            extractor.selectTrack(trackIndex)
            val format = extractor.getTrackFormat(trackIndex)
            val dec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = dec
            dec.configure(format, null, null, 0)
            dec.start()

            var channels = 0
            var step = 1.0 // input frames per output sample
            var encoding = AudioFormat.ENCODING_PCM_16BIT
            var pos = 0.0
            var sum = 0.0
            var count = 0
            var wrote = 0L
            fun frame(v: Double) {
                sum += v
                count++
                pos += 1.0
                if (pos >= step) {
                    pos -= step
                    val s = (sum / count * 32767).toInt().coerceIn(-32768, 32767)
                    out.write(s and 0xff)
                    out.write((s shr 8) and 0xff)
                    wrote++
                    sum = 0.0
                    count = 0
                }
            }
            fun setFormat(f: MediaFormat) {
                if (f.containsKey(MediaFormat.KEY_PCM_ENCODING)) encoding = f.getInteger(MediaFormat.KEY_PCM_ENCODING)
                channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                step = f.getInteger(MediaFormat.KEY_SAMPLE_RATE) / RATE.toDouble()
            }

            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            while (!outputDone) {
                if (!inputDone) {
                    val inIndex = dec.dequeueInputBuffer(10_000)
                    if (inIndex >= 0) {
                        val buf = dec.getInputBuffer(inIndex)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            dec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            dec.queueInputBuffer(inIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val outIndex = dec.dequeueOutputBuffer(info, 10_000)
                when {
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> setFormat(dec.outputFormat)
                    outIndex >= 0 -> {
                        if (channels == 0) setFormat(dec.outputFormat)
                        val buf = dec.getOutputBuffer(outIndex)!!.order(ByteOrder.nativeOrder())
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        if (encoding == AudioFormat.ENCODING_PCM_FLOAT) {
                            val fb = buf.asFloatBuffer()
                            while (fb.remaining() >= channels) {
                                var v = 0.0
                                repeat(channels) { v += fb.get() }
                                frame(v / channels)
                            }
                        } else {
                            val sb = buf.asShortBuffer()
                            while (sb.remaining() >= channels) {
                                var v = 0.0
                                repeat(channels) { v += sb.get() / 32768.0 }
                                frame(v / channels)
                            }
                        }
                        dec.releaseOutputBuffer(outIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
            return wrote > 0
        } catch (_: Exception) {
            return false
        } finally {
            try {
                out.close()
            } catch (_: Exception) {
            }
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            codec?.release()
            extractor.release()
        }
    }
}
