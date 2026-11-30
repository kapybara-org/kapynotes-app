package com.kapybara.kapynotes

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.Presentation
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Backs the "kapynotes/video_shrink" channel: the smaller copy of a long
 * video that a Pro note keeps instead of the original
 * (lib/video/video_shrink.dart).
 *
 * Media3's Transformer decodes and encodes it again on the phone's hardware
 * codecs, scaled to the short side and capped in frame rate, at the bitrate
 * Dart chose to fit the plan's limit. Everything here runs on the main
 * thread, which is the looper the Transformer is built on.
 */
@OptIn(UnstableApi::class)
object VideoShrink {
    private const val CHANNEL = "kapynotes/video_shrink"
    private val CANNOT_CONVERT = setOf(
        ExportException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
        ExportException.ERROR_CODE_DECODER_INIT_FAILED,
        ExportException.ERROR_CODE_ENCODING_FORMAT_UNSUPPORTED,
        ExportException.ERROR_CODE_ENCODER_INIT_FAILED,
        ExportException.ERROR_CODE_FAILED_RUNTIME_CHECK,
    )
    private val jobs = mutableMapOf<String, Transformer>()
    private val cancelled = mutableSetOf<String>()
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()

    fun register(messenger: BinaryMessenger, context: Context) {
        val channel = MethodChannel(messenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "thumbnail" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.success(null)
                    } else {
                        io.execute {
                            val bytes = firstFrame(path)
                            main.post { result.success(bytes) }
                        }
                    }
                }
                "canShrink" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.success(true)
                    } else {
                        io.execute {
                            val can = canShrink(path)
                            main.post { result.success(can) }
                        }
                    }
                }
                "shrink" -> {
                    val id = call.argument<String>("id")
                    val source = call.argument<String>("source")
                    val output = call.argument<String>("output")
                    val videoBitrate = call.argument<Int>("videoBitrate")
                    val audioBitrate = call.argument<Int>("audioBitrate")
                    val shortSide = call.argument<Int>("shortSide")
                    val frameRate = call.argument<Int>("frameRate")
                    if (id == null || source == null || output == null || videoBitrate == null ||
                        audioBitrate == null || shortSide == null || frameRate == null
                    ) {
                        result.error("failed", "bad arguments", null)
                    } else {
                        start(
                            context.applicationContext, channel, id, source, output,
                            videoBitrate, audioBitrate, shortSide, frameRate, result,
                        )
                    }
                }
                "cancel" -> {
                    val id = call.argument<String>("id")
                    if (id != null && jobs.containsKey(id)) {
                        cancelled += id
                        jobs[id]?.cancel()
                        finish(id, null)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private val results = mutableMapOf<String, Pair<MethodChannel.Result, String>>()

    private fun finish(id: String, code: String?) {
        jobs.remove(id)
        val (result, output) = results.remove(id) ?: return
        val reason = if (cancelled.remove(id)) "cancelled" else code
        if (reason == null) {
            result.success(null)
        } else {
            File(output).delete()
            result.error(reason, null, null)
        }
    }

    private fun start(
        context: Context,
        channel: MethodChannel,
        id: String,
        source: String,
        output: String,
        videoBitrate: Int,
        audioBitrate: Int,
        shortSide: Int,
        frameRate: Int,
        result: MethodChannel.Result,
    ) {
        File(output).delete()
        val hdr = isHdr(source)
        if (hdr && Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported", null, null)
            return
        }
        val sourceShortSide = shortSideOf(source)
        val effects = buildList<Effect> {
            if (sourceShortSide == null || sourceShortSide > shortSide) {
                add(Presentation.createForShortSide(shortSide))
            }
            add(FrameDropEffect.createDefaultFrameDropEffect(frameRate.toFloat()))
        }
        val encoders = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder()
                    .setBitrate(videoBitrate)
                    .setBitrateMode(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR)
                    .build(),
            )
            .setRequestedAudioEncoderSettings(
                AudioEncoderSettings.Builder().setBitrate(audioBitrate).build(),
            )
            .setEnableFallback(true)
            .build()
        val transformer = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoders)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    channel.invokeMethod("progress", mapOf("id" to id, "fraction" to 1.0))
                    finish(id, null)
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    // A full phone surfaces as one of several IO codes, so the room
                    // left is what tells it apart.
                    val full = context.cacheDir.usableSpace < 16L * 1024 * 1024
                    // An HDR video this phone cannot decode, convert or encode
                    // will fail the same way again, so it is told apart.
                    val cannotConvert = hdr && exportException.errorCode in CANNOT_CONVERT
                    finish(id, if (full) "no-space" else if (cannotConvert) "unsupported" else "failed")
                }
            })
            .build()
        val item = EditedMediaItem.Builder(MediaItem.fromUri(File(source).toURI().toString()))
            .setEffects(Effects(listOf(), effects))
            .build()
        // Phones record HDR; the copy is 8-bit H.264, so its colours are
        // brought down to standard range rather than kept.
        val composition = Composition.Builder(EditedMediaItemSequence.withAudioAndVideoFrom(listOf(item)))
            .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
            .build()
        jobs[id] = transformer
        results[id] = result to output
        try {
            transformer.start(composition, output)
        } catch (error: Exception) {
            finish(id, "failed")
            return
        }
        val holder = ProgressHolder()
        var last = -1
        val poll = object : Runnable {
            override fun run() {
                val current = jobs[id] ?: return
                if (current.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE &&
                    holder.progress != last
                ) {
                    last = holder.progress
                    channel.invokeMethod(
                        "progress",
                        mapOf("id" to id, "fraction" to holder.progress / 100.0),
                    )
                }
                main.postDelayed(this, 250)
            }
        }
        main.post(poll)
    }

    /**
     * Media3 brings an HDR video's colours down to standard range only from
     * Android 10, so an older phone cannot make a copy of one.
     */
    private fun canShrink(path: String) = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q || !isHdr(path)

    private fun isHdr(path: String): Boolean {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(path)
            (0 until extractor.trackCount).any { index ->
                val format = extractor.getTrackFormat(index)
                val transfer = if (format.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
                    format.getInteger(MediaFormat.KEY_COLOR_TRANSFER)
                } else {
                    null
                }
                format.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true &&
                    (transfer == MediaFormat.COLOR_TRANSFER_ST2084 || transfer == MediaFormat.COLOR_TRANSFER_HLG)
            }
        } catch (error: Exception) {
            false
        } finally {
            extractor.release()
        }
    }

    private fun shortSideOf(path: String): Int? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val width = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
            val height = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
            if (width == null || height == null) null else minOf(width, height)
        } catch (error: Exception) {
            null
        } finally {
            retriever.release()
        }
    }

    private fun firstFrame(path: String): ByteArray? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val full = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: return null
            val scale = minOf(1f, 720f / maxOf(full.width, full.height))
            val frame = Bitmap.createScaledBitmap(
                full, (full.width * scale).toInt(), (full.height * scale).toInt(), true,
            )
            ByteArrayOutputStream().use { out ->
                frame.compress(Bitmap.CompressFormat.JPEG, 80, out)
                out.toByteArray()
            }
        } catch (error: Exception) {
            null
        } finally {
            retriever.release()
        }
    }
}
