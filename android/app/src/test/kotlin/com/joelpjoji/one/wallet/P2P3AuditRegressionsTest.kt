package com.joelpjoji.one.wallet

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import androidx.test.core.app.ApplicationProvider
import java.io.File
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class P2P3AuditRegressionsTest {
    @After
    fun tearDown() {
        CaptureQueue.closeForTesting()
    }

    @Test
    fun captureQueueCapsEntriesAndPrunesNonPendingFirst() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        CaptureQueue.closeForTesting()
        context.deleteDatabase("capture_queue.db")
        CaptureQueue.configure(context, "owner-a", """{"smsCaptureEnabled":true}""")

        val dbPath = context.getDatabasePath("capture_queue.db")
        SQLiteDatabase.openDatabase(dbPath.path, null, SQLiteDatabase.OPEN_READWRITE).use { db ->
            db.beginTransaction()
            try {
                for (i in 0 until CaptureQueue.MAX_ENTRIES) {
                    db.insertOrThrow(
                        "entries",
                        null,
                        ContentValues().apply {
                            put("id", "old-$i")
                            put("source", "sms")
                            put("owner", "owner-a")
                            put("payload", """{"body":"old-$i"}""")
                            put("state", "dismissed")
                            put("created", 1000L + i)
                        },
                    )
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }

        val added1 = CaptureQueue.appendReturningId(
            context,
            "sms",
            JSONObject("""{"body":"fresh-1"}"""),
            "owner-a",
        )
        val added2 = CaptureQueue.appendReturningId(
            context,
            "sms",
            JSONObject("""{"body":"fresh-2"}"""),
            "owner-a",
        )
        assertNotNull(added1)
        assertNotNull(added2)

        SQLiteDatabase.openDatabase(dbPath.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery("SELECT COUNT(*) FROM entries", null).use { cursor ->
                assertTrue(cursor.moveToFirst())
                assertEquals(CaptureQueue.MAX_ENTRIES, cursor.getInt(0))
            }
            db.rawQuery("SELECT COUNT(*) FROM entries WHERE state='pending'", null).use { cursor ->
                assertTrue(cursor.moveToFirst())
                assertEquals(2, cursor.getInt(0))
            }
        }
    }

    @Test
    fun staticP2P3AndroidGuardsHold() {
        val root = File("src/main/kotlin/com/joelpjoji/one/wallet")
        val mainActivity = File(root, "MainActivity.kt").readText()
        val notifReceiver = File(root, "NotificationReceiver.kt").readText()
        val widgetProvider = File(root, "WalletWidgetProvider.kt").readText()
        val widgetConfig = File(root, "WalletWidgetConfigActivity.kt").readText()
        val actionReceiver = File(root, "CaptureNotificationActionReceiver.kt").readText()
        val tracker = File(root, "CaptureNotificationTracker.kt").readText()

        // F-24: extractRoute gates host/fallback routing inside onewallet scheme check.
        assertTrue(mainActivity.contains("dataUri != null && dataUri.scheme == \"onewallet\""))

        // F-25: update notification ID moved outside capture range [4000, 103999].
        assertFalse(notifReceiver.contains("99999"))
        assertTrue(notifReceiver.contains("200001"))

        // F-30a: getAppIcon downscales to max 96px before PNG encoding.
        assertTrue(mainActivity.contains("96"))

        // F-28a & F-28c: synced appearance palette read from HomeWidgetPlugin native_widgets_v2.
        assertTrue(widgetProvider.contains("outlineThickness"))
        assertTrue(widgetConfig.contains("native_widgets_v2"))
        assertFalse(widgetConfig.contains("flutter.wallet_widget_appearance"))
        assertTrue(widgetConfig.contains("findViewById<RadioButton>(checked) ?: return@setOnCheckedChangeListener"))
        assertTrue(widgetConfig.contains("selectedButton.tag as? String ?: return@setOnCheckedChangeListener"))

        // F-35: no silent empty catches in receivers, tracker, or widget provider.
        assertFalse(Regex("""catch\s*\([^)]*\)\s*\{\s*\}""").containsMatchIn(notifReceiver))
        assertFalse(Regex("""catch\s*\([^)]*\)\s*\{\s*\}""").containsMatchIn(widgetProvider))
        assertFalse(Regex("""catch\s*\([^)]*\)\s*\{\s*\}""").containsMatchIn(actionReceiver))
        assertFalse(Regex("""catch\s*\([^)]*\)\s*\{\s*\}""").containsMatchIn(tracker))
    }
}
