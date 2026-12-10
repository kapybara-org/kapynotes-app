package com.kapybara.kapynotes

import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * Backs the "kapynotes/ai_media" channel: what Kapy AI reads of a note's video
 * or PDF (lib/ai/media_native.dart).
 *
 * Stills come from MediaMetadataRetriever, the sound is the AAC track copied
 * as it is into an `.m4a` by MediaMuxer, and a PDF's text comes from
 * PdfRenderer, which reads text only from Android 15. Everything runs on a
 * worker thread, and a failure answers empty, false or null.
 */
object AiMedia {
    private const val CHANNEL = "kapynotes/ai_media"
    private val METHODS = setOf("videoFrames", "videoAudio", "pdfText")
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            val path = call.argument<String>("path")
            val fractions = call.argument<List<Double>>("fractions")
            val maxSide = call.argument<Int>("maxSide")
            val outPath = call.argument<String>("outPath")
            val maxChars = call.argument<Int>("maxChars")
            val work: () -> Any? = when {
                call.method == "videoFrames" && path != null && fractions != null && maxSide != null ->
                    ({ videoFrames(path, fractions, maxSide) })
                call.method == "videoAudio" && path != null && outPath != null ->
                    ({ videoAudio(path, outPath) })
                call.method == "pdfText" && path != null && maxChars != null ->
                    ({ pdfText(path, maxChars) })
                call.method in METHODS -> return@setMethodCallHandler result.error("arguments", null, null)
                else -> return@setMethodCallHandler result.notImplemented()
            }
            io.execute {
                val answer = work()
                main.post { result.success(answer) }
            }
        }
    }

    private fun videoFrames(path: String, fractions: List<Double>, maxSide: Int): List<ByteArray> {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: return emptyList()
            val lastUs = maxOf(0L, durationMs - 50) * 1000
            fractions.mapNotNull { fraction ->
                frameAt(retriever, minOf((fraction * durationMs * 1000).toLong(), lastUs), maxSide)
                    ?.let(::jpeg)
            }
        } catch (error: Exception) {
            emptyList()
        } finally {
            retriever.release()
        }
    }

    private fun frameAt(retriever: MediaMetadataRetriever, timeUs: Long, maxSide: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            return retriever.getScaledFrameAtTime(
                timeUs, MediaMetadataRetriever.OPTION_CLOSEST, maxSide, maxSide,
            )
        }
        val full = retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST) ?: return null
        val scale = minOf(1f, maxSide.toFloat() / maxOf(full.width, full.height))
        return Bitmap.createScaledBitmap(
            full, maxOf(1, (full.width * scale).toInt()), maxOf(1, (full.height * scale).toInt()), true,
        )
    }

    private fun jpeg(frame: Bitmap) = ByteArrayOutputStream().use { out ->
        frame.compress(Bitmap.CompressFormat.JPEG, 80, out)
        out.toByteArray()
    }

    private fun videoAudio(path: String, outPath: String): Boolean {
        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var copied = false
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME) == MediaFormat.MIMETYPE_AUDIO_AAC
            } ?: return false
            val format = extractor.getTrackFormat(track)
            extractor.selectTrack(track)
            val writer = MediaMuxer(outPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = writer
            val out = writer.addTrack(format)
            writer.start()
            val buffer = ByteBuffer.allocate(
                if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                    format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                } else {
                    1 shl 20
                },
            )
            val info = MediaCodec.BufferInfo()
            var samples = 0
            while (true) {
                val size = extractor.readSampleData(buffer, 0)
                if (size < 0) break
                val key = extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                info.set(0, size, extractor.sampleTime, if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                writer.writeSampleData(out, buffer, info)
                samples++
                extractor.advance()
            }
            writer.stop()
            copied = samples > 0
        } catch (error: Exception) {
            copied = false
        } finally {
            extractor.release()
            runCatching { muxer?.release() }
            if (!copied) File(outPath).delete()
        }
        return copied
    }

    private fun pdfText(path: String, maxChars: Int): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return null
        return try {
            ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
                PdfRenderer(descriptor).use { renderer ->
                    val text = StringBuilder()
                    for (index in 0 until renderer.pageCount) {
                        if (text.length >= maxChars) break
                        val page = renderer.openPage(index).use { page ->
                            page.textContents.joinToString("") { it.text }
                        }
                        if (page.isBlank()) continue
                        if (text.isNotEmpty()) text.append("\n\n")
                        text.append(page)
                    }
                    if (text.isEmpty()) null else text.substring(0, minOf(text.length, maxChars))
                }
            }
        } catch (error: Exception) {
            null
        }
    }
}
