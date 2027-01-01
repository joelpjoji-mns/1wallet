package com.joelpjoji.one.wallet

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import android.net.Uri
import android.os.Bundle
import android.os.Looper
import android.os.Process
import android.service.notification.StatusBarNotification
import androidx.test.core.app.ApplicationProvider
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class CaptureAlertContractTest {
    private lateinit var context: Context
    private lateinit var manager: NotificationManager
    private val body = "USD 12.34 debited from card XX1234 at Fixture Books"

    @Before
    fun setup() {
        context = ApplicationProvider.getApplicationContext()
        manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        CaptureQueue.closeForTesting()
        context.deleteDatabase("capture_queue.db")
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit().clear().commit()
        CaptureNotificationTracker.resetForTesting(context)
        CaptureQueue.configure(
            context, "owner-a",
            """{"smsCaptureEnabled":true,"notificationCaptureEnabled":true,"notificationTargetPackages":["test.bank"]}""",
        )
    }

    @After
    fun tearDown() {
        CaptureQueue.closeForTesting()
        CaptureNotificationTracker.resetForTesting(context)
    }

    private fun show(entryId: String, candidateId: String = "cap_$entryId"): Notification {
        assertTrue(
            CaptureNotificationHelper.showCaptureNotification(
                context = context,
                kind = CaptureNotificationHelper.CaptureAlertKind.TRANSACTION,
                amount = "USD 12.34",
                last4 = "1234",
                privacyMode = false,
                owner = "owner-a",
                entryId = entryId,
                candidateId = candidateId,
            ),
        )
        return alert(entryId)!!
    }

    private fun alert(entryId: String): Notification? =
        CaptureQueue.existingNotificationIdForEntry(context, entryId)?.let { shadowOf(manager).getNotification(it) }

    private fun append(text: String): String =
        CaptureQueue.appendReturningId(context, "sms", JSONObject().put("body", text), "owner-a")!!

    private fun pendingBodies(source: String = "sms") = CaptureQueue.pending(context, source, "owner-a")
        .map { JSONObject(it.getValue("payload")).getString("body") }

    private fun failWrites(table: String) = execute(
        "CREATE TRIGGER injected_failure BEFORE INSERT ON $table BEGIN SELECT RAISE(ABORT,'disk full'); END",
    )

    private fun repairWrites() = execute("DROP TRIGGER injected_failure")

    private fun execute(sql: String) = SQLiteDatabase.openDatabase(
        context.getDatabasePath("capture_queue.db").path, null, SQLiteDatabase.OPEN_READWRITE,
    ).use { it.execSQL(sql) }

    /** Delivers through the manifest-registered receiver, so goAsync() and the queue thread run as on a device. */
    private fun deliver(intent: Intent) {
        context.sendBroadcast(intent)
        shadowOf(Looper.getMainLooper()).idle()
        CaptureQueue.executor.submit {}.get(10, TimeUnit.SECONDS)
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun post(text: String) {
        @Suppress("DEPRECATION")
        val sbn = StatusBarNotification(
            "test.bank", "test.bank", 1, null, 12345, 1, 0,
            Notification().apply { extras = Bundle().apply { putCharSequence(Notification.EXTRA_TEXT, text) } },
            Process.myUserHandle(), 1_700_000_000_000L,
        )
        NotificationReceiver().captureNotification(sbn, context)
    }

    @Test
    fun alertIntentsAreImmutableTrustedAndNameExactlyThisCapture() {
        val candidateId = "cap_a&b=c d/\u00E9"
        val notification = show("entry-1", candidateId)
        val alertId = CaptureQueue.notificationIdForEntry(context, "entry-1")
        val (confirm, dismiss) = notification.actions.map { it.actionIntent }

        for ((name, pending) in mapOf("body" to notification.contentIntent, "confirm" to confirm, "dismiss" to dismiss)) {
            assertTrue("$name must be immutable", shadowOf(pending).flags and PendingIntent.FLAG_IMMUTABLE != 0)
            assertNotNull("$name must be explicit", shadowOf(pending).savedIntent.component)
        }

        val activity = Robolectric.buildActivity(MainActivity::class.java).get()
        for ((pending, route) in listOf(
            notification.contentIntent to "/review",
            confirm to "/add?captureCandidateId=${Uri.encode(candidateId)}",
        )) {
            val intent = shadowOf(pending).savedIntent
            assertTrue(shadowOf(pending).isActivityIntent)
            assertEquals(MainActivity::class.java.name, intent.component!!.className)
            assertEquals(alertId, intent.getIntExtra(CaptureNotificationHelper.EXTRA_CANCEL_NOTIFICATION_ID, -1))
            assertEquals(route, activity.extractRoute(intent))
        }
        assertEquals(
            candidateId,
            Uri.parse(activity.extractRoute(shadowOf(confirm).savedIntent)).getQueryParameter("captureCandidateId"),
        )
        assertTrue(shadowOf(dismiss).isBroadcastIntent)
        assertEquals(
            CaptureNotificationActionReceiver::class.java.name,
            shadowOf(dismiss).savedIntent.component!!.className,
        )
    }

    @Test
    fun everyLiveAlertActionHasItsOwnRequestCode() {
        val pending = (1..40).flatMap { index ->
            val notification = show("entry-$index")
            listOf(notification.contentIntent) + notification.actions.map { it.actionIntent }
        }
        assertEquals(120, pending.map { shadowOf(it).requestCode }.toSet().size)
        assertEquals(
            (1..40).map { "cap_entry-$it" }.toSet(),
            pending.mapNotNull {
                shadowOf(it).savedIntent.getStringExtra(CaptureNotificationHelper.EXTRA_CANDIDATE_ID)
            }.toSet(),
        )
    }

    @Test
    fun captureChannelIsPrivateOnTheLockScreen() {
        val alert = show("entry-1")
        val channel = manager.getNotificationChannel(CaptureNotificationHelper.CHANNEL_ID)
        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)
        assertEquals(Notification.VISIBILITY_PRIVATE, channel.lockscreenVisibility)
        assertEquals("the private alert shows details once unlocked", "Transaction detected: USD 12.34", alert.extras.getCharSequence(Notification.EXTRA_TITLE).toString())

        assertNotNull("a locked screen gets a redacted copy", alert.publicVersion)
        val public = alert.publicVersion!!
        val shown = listOf(
            public.extras.getCharSequence(Notification.EXTRA_TITLE),
            public.extras.getCharSequence(Notification.EXTRA_TEXT),
        ).joinToString(" ")
        assertEquals("Transaction detected Tap to review and save.", shown)
        assertFalse(shown.contains("12.34"))
        assertFalse(shown.contains("1234"))
    }

    @Test
    fun blockedAlertsStillSpoolTheCaptureAndDoNotCountAsShown() {
        val blocks = mapOf<String, () -> Unit>(
            "app notifications off" to { shadowOf(manager).setNotificationsEnabled(false) },
            "capture channel blocked" to {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CaptureNotificationHelper.CHANNEL_ID, "Transaction Capture", NotificationManager.IMPORTANCE_NONE,
                    ),
                )
            },
        )
        for ((name, block) in blocks) {
            setup()
            block()
            SmsReceiver().captureSmsBody(context, "BANK", body, 1_700_000_000_000L)
            val payload = JSONObject(CaptureQueue.pending(context, "sms", "owner-a").single().getValue("payload"))
            assertFalse(name, payload.getBoolean("notificationShown"))
            assertTrue(name, shadowOf(manager).allNotifications.isEmpty())
            manager.deleteNotificationChannel(CaptureNotificationHelper.CHANNEL_ID)
            shadowOf(manager).setNotificationsEnabled(true)
        }
    }

    @Test
    fun dismissActionClearsOnlyItsOwnAlertAndCapture() {
        val first = append("first")
        val second = append("second")
        val dismiss = show(first).actions[1].actionIntent
        show(second)

        deliver(shadowOf(dismiss).savedIntent)

        assertNull(alert(first))
        assertNotNull(alert(second))
        assertEquals(listOf("second"), pendingBodies())
        assertEquals(listOf("cap_$first"), CaptureQueue.pendingDismissals(context, "owner-a"))
    }

    @Test
    fun dismissingACaptureTheAppAlreadyDrainedStillReachesTheApp() {
        val drained = append("drained")
        append("open")
        val dismiss = show(drained).actions[1].actionIntent
        CaptureQueue.acknowledge(context, "owner-a", listOf(drained))

        deliver(shadowOf(dismiss).savedIntent)

        assertNull(alert(drained))
        assertEquals(listOf("open"), pendingBodies())
        assertEquals(listOf("cap_$drained"), CaptureQueue.pendingDismissals(context, "owner-a"))
    }

    @Test
    fun malformedDismissIntentsNeverTouchTheQueue() {
        class Case(val name: String, val clearsAlert: Boolean, val change: (Intent) -> Unit)
        for (case in listOf(
            Case("missing owner", true) { it.removeExtra(CaptureNotificationHelper.EXTRA_OWNER) },
            Case("blank entry", true) { it.putExtra(CaptureNotificationHelper.EXTRA_ENTRY_ID, " ") },
            Case("numeric candidate", true) { it.putExtra(CaptureNotificationHelper.EXTRA_CANDIDATE_ID, 7) },
            Case("signed-out owner", true) { it.putExtra(CaptureNotificationHelper.EXTRA_OWNER, "owner-b") },
            Case("unknown action", false) { it.action = "other" },
        )) {
            setup()
            manager.cancelAll()
            val entry = append(case.name)
            val bystander = append("bystander")
            show(bystander)
            val intent = Intent(shadowOf(show(entry).actions[1].actionIntent).savedIntent).also(case.change)

            deliver(intent)

            assertEquals(case.name, case.clearsAlert, alert(entry) == null)
            assertNotNull(case.name, alert(bystander))
            assertEquals(case.name, setOf(case.name, "bystander"), pendingBodies().toSet())
            assertTrue(case.name, CaptureQueue.pendingDismissals(context, "owner-a").isEmpty())
        }
    }

    @Test
    fun aFailedDismissalKeepsTheAlertForAnotherTry() {
        val entry = append("one")
        val dismiss = shadowOf(show(entry).actions[1].actionIntent).savedIntent
        failWrites("dismissed_candidates")

        deliver(dismiss)
        assertNotNull(alert(entry))
        assertEquals(listOf("one"), pendingBodies())

        repairWrites()
        deliver(dismiss)
        assertNull(alert(entry))
        assertTrue(pendingBodies().isEmpty())
    }

    @Test
    fun openingAnAlertClearsItOnlyForTrustedIntents() {
        val kept = show("kept")
        val opened = show("opened")
        fun launch(intent: Intent) = ReflectionHelpers.callInstanceMethod<Unit>(
            Robolectric.buildActivity(MainActivity::class.java).get(),
            "cancelRequestedNotification",
            ClassParameter.from(Intent::class.java, intent),
        )
        launch(Intent(shadowOf(kept.contentIntent).savedIntent).apply { removeExtra(InternalRouteToken.EXTRA_TOKEN) })
        assertNotNull(alert("kept"))
        launch(shadowOf(opened.contentIntent).savedIntent)
        assertNull(alert("opened"))
        assertNotNull(alert("kept"))
    }

    @Test
    fun bankNotificationsAreIgnoredUntilTheUserTurnsCaptureOn() {
        for (settings in listOf(
            "{}",
            """{"notificationCaptureEnabled":false,"notificationTargetPackages":["test.bank"]}""",
        )) {
            CaptureQueue.configure(context, "owner-a", settings)
            post(body)
            assertTrue(settings, pendingBodies("notification").isEmpty())
            assertTrue(settings, shadowOf(manager).allNotifications.isEmpty())
        }
    }

    @Test
    fun aNotificationWhoseSaveFailedIsCapturedWhenItIsPostedAgain() {
        failWrites("entries")
        assertThrows(SQLiteException::class.java) { post(body) }
        repairWrites()

        post(body)
        assertEquals(listOf(body), pendingBodies("notification"))
        assertEquals(1, shadowOf(manager).allNotifications.size)

        post(body)
        assertEquals("a repost after a successful save is still one capture", listOf(body), pendingBodies("notification"))
    }
}
