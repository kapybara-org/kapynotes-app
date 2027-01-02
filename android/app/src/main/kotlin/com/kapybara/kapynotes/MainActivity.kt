package com.kapybara.kapynotes

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentManager
import com.google.android.play.core.splitcompat.SplitCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * The activity behind the Flutter app, and the one question Dart asks the
 * platform on the way up: why am I open?
 *
 * The widgets are the only things that answer anything but "normally", and
 * they do so by naming their own action on the intent that starts this
 * activity — see [QuickAction] — and so do a recording's notification and
 * Remove noise's: see [RecordingService] and [NoiseRemovalService]. The answer is handed over once and then
 * cleared, so that a later launch from the icon cannot inherit a tap on a
 * widget, and so that a Capture the app has already acted on does not open
 * the picker again the next time Dart asks.
 */
class MainActivity : FlutterFragmentActivity() {
    private var pendingLaunch: String? = null
    private var pendingToken: String? = null
    private var channel: MethodChannel? = null
    private var noteTitles: NoteTitles? = null
    private var contrastSetting: ContrastSetting? = null
    private var recordingControls: RecordingControls? = null
    private var liveTranslation: LiveTranslation? = null
    private var phoneCalendar: PhoneCalendar? = null
    private var talkAudio: TalkAudio? = null

    /**
     * Lets code Play delivered after install — the speech runtime module —
     * be found by this activity's process without a restart. A no-op when
     * there is no such module, which is every debug build.
     */
    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        SplitCompat.installActivity(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        RichClipboard.register(flutterEngine, this)
        AudioDecode.register(flutterEngine.dartExecutor.binaryMessenger)
        SpeechRuntime.register(flutterEngine.dartExecutor.binaryMessenger, this) { this }
        SystemRegion.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
        CameraSupport.register(flutterEngine.dartExecutor.binaryMessenger, this)
        HapticsSupport.register(flutterEngine.dartExecutor.binaryMessenger, this)
        ScreenCapture.register(flutterEngine.dartExecutor.binaryMessenger, this)
        Permissions.register(flutterEngine.dartExecutor.binaryMessenger, this)
        phoneCalendar = PhoneCalendar.register(this, flutterEngine.dartExecutor.binaryMessenger)
        CalendarSignIn.register(flutterEngine.dartExecutor.binaryMessenger, this)
        VideoShrink.register(flutterEngine.dartExecutor.binaryMessenger, this)
        AiMedia.register(flutterEngine.dartExecutor.binaryMessenger)
        StoreUpdate.register(flutterEngine.dartExecutor.binaryMessenger, this)
        GoogleSignIn.register(flutterEngine.dartExecutor.binaryMessenger, this)
        contrastSetting = ContrastSetting.register(this, flutterEngine.dartExecutor.binaryMessenger)
        StatusBar.register(flutterEngine.dartExecutor.binaryMessenger, this)
        noteTitles = NoteTitles.register(flutterEngine.dartExecutor.binaryMessenger)
        FileExport.register(flutterEngine.dartExecutor.binaryMessenger) { this }
        SystemShare.register(flutterEngine.dartExecutor.binaryMessenger) { this }
        recordingControls = RecordingControls.register(this, flutterEngine.dartExecutor.binaryMessenger)
        liveTranslation = LiveTranslation.register(this, flutterEngine.dartExecutor.binaryMessenger)
        NoiseRemovalService.register(this, flutterEngine.dartExecutor.binaryMessenger)
        ShareInbox.register(flutterEngine.dartExecutor.binaryMessenger, this)
        talkAudio = TalkAudio.register(this, flutterEngine.dartExecutor.binaryMessenger)
        pendingLaunch = takeLaunchName(intent)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "launchIntent" -> result.success(take(call.arguments as? String))
                    else -> result.notImplemented()
                }
            }
        }
    }

    /**
     * A cold start's widget action, handed to Dart as it starts rather than
     * asked for over [CHANNEL]. At that moment this thread is bringing up the
     * window and the keyboard, and an answer that waits for it can miss Dart's
     * deadline, which drops the action. Taken off the same intent as
     * [pendingLaunch], and called before [configureFlutterEngine], so the
     * channel never answers it a second time. A share passed on by
     * [ShareActivity] is named too, for Dart to start without the caret,
     * but stays on the intent for [ShareInbox] to copy.
     */
    override fun getDartEntrypointArgs(): List<String> =
        listOfNotNull(
            takeLaunchName(intent)
                ?: SHARE_LAUNCH.takeIf { intent?.action == ShareInbox.ACTION_SHARED },
        )

    /**
     * A recreated activity (after process death, or with "Don't keep
     * activities") has already acted on the widget tap that started it, yet
     * it comes back with that tap's intent, and its restored Flutter fragment
     * comes back with the action from [getDartEntrypointArgs] in its
     * arguments. Dart would start again on either, so a Capture would reopen
     * the camera over the photo being returned and a Dictate would restart
     * without a tap. Both are cleared before `super.onCreate`, inside which
     * the restored fragment attaches, configures the engine and starts Dart.
     */
    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState != null) {
            intent?.action = null
            supportFragmentManager.registerFragmentLifecycleCallbacks(
                object : FragmentManager.FragmentLifecycleCallbacks() {
                    override fun onFragmentPreAttached(
                        fm: FragmentManager,
                        f: Fragment,
                        context: Context,
                    ) {
                        if (f.tag != FLUTTER_FRAGMENT_TAG) return
                        f.arguments?.remove(DART_ENTRYPOINT_ARGS)
                        fm.unregisterFragmentLifecycleCallbacks(this)
                    }
                },
                false,
            )
        }
        super.onCreate(savedInstanceState)
        ShareInbox.receive(this, intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        noteTitles?.close()
        noteTitles = null
        contrastSetting?.close()
        contrastSetting = null
        recordingControls?.close()
        recordingControls = null
        liveTranslation?.close()
        liveTranslation = null
        phoneCalendar?.close()
        phoneCalendar = null
        talkAudio?.close()
        talkAudio = null
        NoiseRemovalService.abandon(this)
        ShareInbox.unregister()
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Notifications, asked for by [RecordingControls] as somebody records,
     * the microphone, asked for by [LiveTranslation] as somebody turns it
     * on, and the calendars, asked for by [PhoneCalendar] as somebody uses
     * the phone's calendars.
     */
    @Deprecated("Deprecated in FragmentActivity")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        recordingControls?.onPermissionResult(requestCode)
        liveTranslation?.onPermissionResult(requestCode, grantResults)
        phoneCalendar?.onPermissionResult(requestCode, grantResults)
    }

    /**
     * The Storage Access Framework's picker answering, on its way past the
     * plugins that also watch for one. [FileExport] owns exactly one request
     * code and ignores everything else.
     */
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        FileExport.handleResult(requestCode, resultCode, data)
    }

    /**
     * A tap on a widget while the app is already running, or a share passed
     * on by [ShareActivity], which [ShareInbox] copies.
     *
     * Android delivers this before the activity resumes, and the Dart side
     * asks again on every resume — so a Dictate or a Capture that arrives at
     * an app already in the background still gets done. Write needs nothing
     * further: the app is on the note the widget would have opened, and
     * resuming is what puts the caret back at the end of it.
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val name = takeLaunchName(intent)
        if (name != null) park(name, push = true)
        ShareInbox.receive(this, intent)
    }

    /**
     * Parks [name] for Dart, and pushes it when the channel is already up.
     * A warm tap and a resume both ask; the push names a token, and only the
     * ask that repeats it collects this tap.
     */
    private fun park(name: String, push: Boolean) {
        val token = UUID.randomUUID().toString()
        pendingLaunch = name
        pendingToken = token
        if (push) channel?.invokeMethod("lateIntent", token)
    }

    /**
     * Answers once. A token collects only the tap it names. With none,
     * whatever is parked is taken, then forgotten.
     */
    private fun take(token: String?): String? {
        if (token != null && token != pendingToken) return null
        val name = pendingLaunch
        pendingLaunch = null
        pendingToken = null
        return name
    }

    /**
     * Consumes the widget action from the Activity intent itself as well as
     * from [pendingLaunch]. Android may recreate this Activity while its photo
     * picker is open; leaving the action on the base intent would make that
     * reconstruction look like a second Capture tap and reopen the camera over
     * the photo being returned.
     */
    private fun takeLaunchName(intent: Intent?): String? {
        val launchIntent = intent ?: return null
        val name =
            when (launchIntent.action) {
                RecordingService.ACTION_OPEN -> "recording"
                NoiseRemovalService.ACTION_OPEN -> NoiseRemovalService.launchName(launchIntent)
                else ->
                    QuickAction.ofIntentAction(launchIntent.action)?.launchName
                        ?: shortcutNames[launchIntent.action]
            } ?: return null
        launchIntent.action = null
        return name
    }

    companion object {
        private const val CHANNEL = "kapynotes/quick_capture"

        /** Dart's name for a launch that carries a share. */
        private const val SHARE_LAUNCH = "share"

        /**
         * Icon shortcuts and Quick Settings tiles that are not a
         * [QuickAction]. Call Kapy is one, so it is not listed here.
         * The strings are the actions in res/xml/shortcuts.xml.
         */
        const val NEW_NOTE = "com.kapybara.kapynotes.NEW_NOTE"
        const val NEW_VOICE_NOTE = "com.kapybara.kapynotes.NEW_VOICE_NOTE"
        const val NEW_TASK = "com.kapybara.kapynotes.NEW_TASK"
        const val TAKE_PHOTO = "com.kapybara.kapynotes.TAKE_PHOTO"

        private val shortcutNames = mapOf(
            NEW_NOTE to "newNote",
            NEW_VOICE_NOTE to "newVoiceNote",
            NEW_TASK to "newTask",
            TAKE_PHOTO to "takePhoto",
        )

        /** FlutterFragmentActivity's tag for its fragment, private there. */
        private const val FLUTTER_FRAGMENT_TAG = "flutter_fragment"

        /** FlutterFragment's argument key for Dart's arguments, protected there. */
        private const val DART_ENTRYPOINT_ARGS = "dart_entrypoint_args"
    }
}
