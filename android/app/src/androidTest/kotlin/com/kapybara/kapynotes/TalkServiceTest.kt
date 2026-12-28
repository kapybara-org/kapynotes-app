package com.kapybara.kapynotes

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.SystemClock
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

/**
 * The talk's ongoing notification (TalkService) is updated only while its
 * service is in the foreground. Android refuses a call's notification posted
 * by anything else, and that refusal must never reach the app: Phones
 * 52310089077 failed phone_talk on it, when the talk's state changed again
 * before the service had come to the front.
 */
class TalkServiceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app: Context = instrumentation.targetContext
    private val notifications = app.getSystemService(NotificationManager::class.java)

    @Before
    fun allow() {
        for (permission in listOf(Manifest.permission.POST_NOTIFICATIONS, Manifest.permission.RECORD_AUDIO)) {
            instrumentation.uiAutomation.grantRuntimePermission(app.packageName, permission)
        }
    }

    @After
    fun hide() {
        instrumentation.runOnMainSync { TalkService.hide(app) }
        waitFor { shown() == null }
    }

    @Test
    fun aChangeBeforeTheServiceIsInFrontIsKeptAndShownOnceItIs() {
        val began = System.currentTimeMillis()
        var refused: Throwable? = null
        instrumentation.runOnMainSync {
            try {
                TalkService.show(app, "listening", began)
                // Before the service has run: nothing may be posted yet.
                TalkService.show(app, "thinking", began)
                TalkService.show(app, "muted", began)
            } catch (error: RuntimeException) {
                refused = error
            }
        }
        assertNull("a change before the service was in front reached the app", refused)
        waitFor { shown() != null }
        assertEquals(app.getString(R.string.talk_muted), text(shown()))
    }

    @Test
    fun aChangeInFrontIsShown() {
        val began = System.currentTimeMillis()
        instrumentation.runOnMainSync { TalkService.show(app, "listening", began) }
        waitFor { shown() != null }
        instrumentation.runOnMainSync { TalkService.show(app, "speaking", began) }
        waitFor { text(shown()) == app.getString(R.string.talk_speaking) }
        assertEquals(app.getString(R.string.talk_speaking), text(shown()))
    }

    private fun shown(): Notification? =
        notifications.activeNotifications.firstOrNull { it.id == 0x54414C }?.notification

    private fun text(notification: Notification?): String? =
        notification?.extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()

    private fun waitFor(condition: () -> Boolean) {
        val until = SystemClock.uptimeMillis() + 5_000
        while (!condition() && SystemClock.uptimeMillis() < until) SystemClock.sleep(50)
    }
}
