package com.kapybara.kapynotes

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.LinkedBlockingQueue

/**
 * A talk's sound (lib/ai/talk/channel_talk_audio.dart): the microphone at
 * 16 kHz and Kapy's voice at 24 kHz, both as a call has them, so Android's
 * echo canceller takes the voice back out of what the microphone hears.
 *
 * The phone is put in communication mode for the talk, with the sound on the
 * speaker unless headphones are in, and put back when it ends. Frames of
 * 20 ms go to Dart over [EVENTS] on the main thread; the voice is written to
 * one streaming [AudioTrack] on a thread of its own, and a cut-in flushes it.
 */
class TalkAudio private constructor(
    private val context: Context,
    private val channel: MethodChannel,
) : EventChannel.StreamHandler {
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null

    private var record: AudioRecord? = null
    private var echo: AcousticEchoCanceler? = null
    private var noise: NoiseSuppressor? = null
    private var hearing: Thread? = null

    private var track: AudioTrack? = null
    private var writer: Thread? = null
    private val queue = LinkedBlockingQueue<Pair<Int, ByteArray>>()
    /** The connecting ring, on its own track so a cut-in of the voice leaves it. */
    private var ring: AudioTrack? = null

    /** Frames written since the track last started, and where each turn began. */
    @Volatile private var written = 0L
    private val turnStarts = HashMap<Int, Long>()
    @Volatile private var stoppedTurn = -1
    private var modeBefore = AudioManager.MODE_NORMAL

    /**
     * The sound, held as a call holds it. Lost to a phone call (or anything
     * else that takes it for a while), the talk pauses for it; given back
     * once the call is over, the talk carries on by itself, and otherwise one
     * tap carries it on (V5). A moment's prompt that only lowers others'
     * sound is let be.
     */
    private var focus: AudioFocusRequest? = null
    private var lostForAWhile = false
    private val focusChanged = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                lostForAWhile = change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
                main.post { channel.invokeMethod("pressed", "call") }
            }
            AudioManager.AUDIOFOCUS_GAIN -> if (lostForAWhile) {
                lostForAWhile = false
                main.post { channel.invokeMethod("pressed", "carryOn") }
            }
        }
    }

    /** Headphones in or out mid-talk: Kapy's voice follows them. */
    private val devicesChanged = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
            if (record != null) route()
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
            if (record != null) route()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hear" -> result.success(hear())
            "play" -> {
                val turn = call.argument<Int>("turn") ?: return result.success(null)
                val pcm = call.argument<ByteArray>("pcm") ?: return result.success(null)
                play(turn, pcm)
                result.success(null)
            }
            "stop" -> result.success(stop(call.argument<Int>("turn") ?: -1))
            "ring" -> {
                ring(call.argument<ByteArray>("pcm"))
                result.success(null)
            }
            "playing" -> result.success(playing())
            "close" -> {
                close()
                result.success(null)
            }
            "showOutside" -> {
                TalkService.show(
                    context,
                    state = call.argument<String>("state") ?: "listening",
                    began = call.argument<Number>("began")?.toLong() ?: System.currentTimeMillis(),
                )
                result.success(null)
            }
            "hideOutside" -> {
                TalkService.hide(context)
                result.success(null)
            }
            "carryOn" -> result.success(carryOn())
            else -> result.notImplemented()
        }
    }

    @SuppressLint("MissingPermission")
    private fun hear(): Boolean {
        if (record != null) return true
        enterCall()
        val minimum = AudioRecord.getMinBufferSize(IN_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val made = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                IN_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minimum, FRAME_BYTES * 8),
            )
        } catch (_: Exception) {
            null
        }
        if (made == null || made.state != AudioRecord.STATE_INITIALIZED) {
            made?.release()
            return false
        }
        if (AcousticEchoCanceler.isAvailable()) echo = AcousticEchoCanceler.create(made.audioSessionId)?.apply { enabled = true }
        if (NoiseSuppressor.isAvailable()) noise = NoiseSuppressor.create(made.audioSessionId)?.apply { enabled = true }
        record = made
        made.startRecording()
        hearing = Thread({
            val frame = ByteArray(FRAME_BYTES)
            while (record === made) {
                var got = 0
                while (got < FRAME_BYTES && record === made) {
                    val read = made.read(frame, got, FRAME_BYTES - got)
                    if (read <= 0) break
                    got += read
                }
                if (got <= 0) break
                val copy = frame.copyOf(got)
                main.post { sink?.success(copy) }
            }
        }, "kapy-talk-hear").apply { start() }
        return true
    }

    /** A streaming track for Kapy's voice. Null when the phone will not open one. */
    private fun buildTrack(): AudioTrack? {
        val minimum = AudioTrack.getMinBufferSize(OUT_RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val made = try {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(OUT_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build(),
                )
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(maxOf(minimum, OUT_RATE * 2 / 5))
                .build()
        } catch (_: Exception) {
            return null
        }
        made.play()
        return made
    }

    private fun trackOrNull(): AudioTrack? {
        track?.let { return it }
        val made = buildTrack() ?: return null
        track = made
        written = 0
        writer = Thread({
            while (track != null) {
                val (turn, pcm) = try {
                    queue.take()
                } catch (_: InterruptedException) {
                    break
                }
                if (turn == stoppedTurn || track == null) continue
                synchronized(turnStarts) { turnStarts.putIfAbsent(turn, written) }
                var at = 0
                var rebuilt = false
                while (at < pcm.size && track != null && turn != stoppedTurn) {
                    val playing = track ?: break
                    val wrote = try {
                        playing.write(pcm, at, pcm.size - at)
                    } catch (_: Exception) {
                        -1
                    }
                    if (wrote > 0) {
                        at += wrote
                        written += wrote / 2
                        continue
                    }
                    // A dead track drops the rest of the sentence and the voice
                    // sticks. One new track, then the rest of this chunk. A
                    // stop or a close still ends it.
                    if (Thread.interrupted() || track == null || rebuilt) break
                    rebuilt = true
                    val again = buildTrack() ?: break
                    if (track == null) {
                        again.release()
                        break
                    }
                    val dead = track
                    track = again
                    try {
                        dead?.pause()
                        dead?.flush()
                        dead?.release()
                    } catch (_: Exception) {
                    }
                }
            }
        }, "kapy-talk-play").apply { start() }
        return made
    }

    /** The mute switch, or vibrate: the ring stays quiet. The words still show. */
    private fun silenced(): Boolean {
        val mode = audio.ringerMode
        return mode == AudioManager.RINGER_MODE_SILENT || mode == AudioManager.RINGER_MODE_VIBRATE
    }

    /**
     * Loops [pcm] on its own track, on the call's route, until the next call
     * with null. Never the voice track, so a cut-in leaves it. A silenced
     * phone plays nothing.
     */
    private fun ring(pcm: ByteArray?) {
        endRing()
        if (pcm == null || pcm.isEmpty() || silenced()) return
        val made = try {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(OUT_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build(),
                )
                .setTransferMode(AudioTrack.MODE_STATIC)
                .setBufferSizeInBytes(pcm.size)
                .build()
        } catch (_: Exception) {
            return
        }
        val wrote = try {
            made.write(pcm, 0, pcm.size)
        } catch (_: Exception) {
            -1
        }
        if (wrote != pcm.size) {
            made.release()
            return
        }
        made.setLoopPoints(0, pcm.size / 2, -1)
        made.play()
        ring = made
    }

    private fun endRing() {
        val old = ring ?: return
        ring = null
        try {
            old.pause()
            old.flush()
            old.release()
        } catch (_: Exception) {
        }
    }

    private fun play(turn: Int, pcm: ByteArray) {
        if (turn == stoppedTurn) return
        trackOrNull() ?: return
        queue.put(turn to pcm)
    }

    /** Stops [turn] at once and returns the milliseconds of it heard. */
    private fun stop(turn: Int): Int {
        stoppedTurn = turn
        queue.removeAll { it.first == turn }
        val playing = track ?: return 0
        val head = playing.playbackHeadPosition.toLong() and 0xffffffffL
        val start = synchronized(turnStarts) { turnStarts[turn] } ?: return 0
        val heard = ((head - start).coerceAtLeast(0) * 1000 / OUT_RATE).toInt()
        endTrack()
        return heard
    }

    private fun playing(): Boolean {
        val playing = track ?: return false
        val head = playing.playbackHeadPosition.toLong() and 0xffffffffL
        return queue.isNotEmpty() || head < written
    }

    private fun endTrack() {
        val old = track ?: return
        track = null
        writer?.interrupt()
        writer = null
        queue.clear()
        synchronized(turnStarts) { turnStarts.clear() }
        try {
            old.pause()
            old.flush()
            old.release()
        } catch (_: Exception) {
        }
    }

    private fun enterCall() {
        modeBefore = audio.mode
        // Opened while the phone is on a call: the talk opens paused for it.
        if (!holdFocus()) main.post { channel.invokeMethod("pressed", "call") }
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        route()
        audio.registerAudioDeviceCallback(devicesChanged, main)
    }

    /**
     * After a call paused the talk: the sound held as a call holds it again,
     * so the next call pauses it too and Kapy's voice is still taken out of
     * what the microphone hears. False while the phone still holds it.
     */
    private fun carryOn(): Boolean {
        if (record == null) return false
        if (!holdFocus()) return false
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        route()
        return true
    }

    /** Asks for the sound as a call has it; false when a call holds it. */
    private fun holdFocus(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        focus?.let { audio.abandonAudioFocusRequest(it) }
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setOnAudioFocusChangeListener(focusChanged, main)
            .build()
        focus = request
        return audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    /** Kapy's voice to headphones when there are some, else the speaker. */
    private fun route() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = audio.availableCommunicationDevices
            val headphones = devices.firstOrNull { it.type in HEADPHONES }
            val speaker = devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
            (headphones ?: speaker)?.let { audio.setCommunicationDevice(it) }
        } else {
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = !audio.isWiredHeadsetOn && !audio.isBluetoothScoOn
        }
    }

    private fun leaveCall() {
        audio.unregisterAudioDeviceCallback(devicesChanged)
        lostForAWhile = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focus?.let { audio.abandonAudioFocusRequest(it) }
        }
        focus = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            audio.clearCommunicationDevice()
        } else {
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = false
        }
        audio.mode = modeBefore
    }

    fun close() {
        TalkService.hide(context)
        val wasHearing = record
        record = null
        hearing = null
        echo?.release()
        noise?.release()
        echo = null
        noise = null
        try {
            wasHearing?.stop()
        } catch (_: Exception) {
        }
        wasHearing?.release()
        endTrack()
        endRing()
        stoppedTurn = -1
        if (wasHearing != null) leaveCall()
    }

    companion object {
        private const val CHANNEL = "kapynotes/talk_audio"
        private const val EVENTS = "kapynotes/talk_audio/sound"
        private const val IN_RATE = 16_000
        private const val OUT_RATE = 24_000

        /** 20 ms of 16-bit mono at [IN_RATE]. */
        private const val FRAME_BYTES = IN_RATE * 2 / 50

        private val HEADPHONES = setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_BLE_HEADSET,
        )

        /** The talk's sound the app last opened: the one presses go to. */
        private var current: TalkAudio? = null

        fun register(context: Context, messenger: BinaryMessenger): TalkAudio {
            val channel = MethodChannel(messenger, CHANNEL)
            val talk = TalkAudio(context.applicationContext, channel)
            channel.setMethodCallHandler(talk::handle)
            EventChannel(messenger, EVENTS).setStreamHandler(talk)
            current = talk
            return talk
        }

        /**
         * Mute, Unmute or End pressed on the talk's notification, for Dart's
         * presses. False when there is no app to take it.
         */
        fun press(command: String): Boolean {
            val talk = current ?: return false
            talk.main.post { talk.channel.invokeMethod("pressed", command) }
            return true
        }
    }
}
