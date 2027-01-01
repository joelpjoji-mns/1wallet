package com.joelpjoji.one.wallet

import android.app.NotificationManager
import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import androidx.test.core.app.ApplicationProvider
import org.json.JSONException
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class CaptureQueueResilienceTest {
    private lateinit var context: Context
    private val body = "USD 12.34 debited from card XX1234 at Fixture Books"

    @Before
    fun setup() {
        context = ApplicationProvider.getApplicationContext()
        CaptureQueue.closeForTesting()
        context.deleteDatabase("capture_queue.db")
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit().clear().commit()
        CaptureNotificationTracker.resetForTesting(context)
        CaptureQueue.configure(context, "owner-a", """{"smsCaptureEnabled":true}""")
    }

    @After
    fun tearDown() {
        CaptureQueue.closeForTesting()
        CaptureNotificationTracker.resetForTesting(context)
    }

    private fun <T> rawDatabase(action: (SQLiteDatabase) -> T): T =
        SQLiteDatabase.openDatabase(
            context.getDatabasePath("capture_queue.db").path, null, SQLiteDatabase.OPEN_READWRITE,
        ).use(action)

    private fun seed(
        ids: Iterable<String>,
        owner: String = "owner-a",
        state: String = "pending",
        created: (String) -> Long,
    ) = rawDatabase { db ->
        db.beginTransaction()
        try {
            for (id in ids) {
                db.insertOrThrow("entries", null, ContentValues().apply {
                    put("id", id); put("source", "sms"); put("owner", owner)
                    put("payload", """{"body":"$id"}"""); put("state", state); put("created", created(id))
                })
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    private fun states(): Map<String, String> = rawDatabase { db ->
        db.rawQuery("SELECT id,state FROM entries", null).use { cursor ->
            buildMap { while (cursor.moveToNext()) put(cursor.getString(0), cursor.getString(1)) }
        }
    }

    private fun pendingIds(owner: String = "owner-a") =
        CaptureQueue.pending(context, "sms", owner).map { it.getValue("id") }

    private fun alerts() =
        shadowOf(context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).allNotifications

    private fun failWrites(table: String) = rawDatabase {
        it.execSQL(
            "CREATE TRIGGER injected_failure BEFORE INSERT ON $table BEGIN SELECT RAISE(ABORT,'disk full'); END",
        )
    }

    private fun repairWrites() = rawDatabase { it.execSQL("DROP TRIGGER injected_failure") }

    @Test
    fun aBurstDrainsOldestFirstWithoutLosingOrRepeatingEntries() {
        val now = System.currentTimeMillis()
        // Ids sort in the opposite direction to arrival, so only `created` can give this order.
        val arrival = (0 until 250).map { "burst-%03d".format(999 - it) }
        seed(arrival.shuffled(java.util.Random(7))) { now + arrival.indexOf(it) }

        val drained = mutableListOf<String>()
        while (true) {
            val batch = pendingIds()
            if (batch.isEmpty()) break
            assertTrue("a batch stays bounded", batch.size <= 100)
            CaptureQueue.acknowledge(context, "owner-a", batch)
            drained += batch
        }
        assertEquals(arrival, drained)
    }

    @Test
    fun acknowledgingRemovesOnlyThisOwnersPendingRows() {
        val now = System.currentTimeMillis()
        seed(listOf("mine", "mine-unacked")) { now }
        seed(listOf("theirs"), owner = "owner-b") { now }
        seed(listOf("handled"), state = "dismissed") { now }
        seed(listOf("bad"), state = "quarantine") { now }

        val all = listOf("mine", "theirs", "handled", "bad", "never-existed")
        CaptureQueue.acknowledge(context, "owner-a", all)
        CaptureQueue.acknowledge(context, "owner-a", all)

        assertEquals(
            mapOf("mine-unacked" to "pending", "theirs" to "pending", "handled" to "dismissed", "bad" to "quarantine"),
            states(),
        )
    }

    @Test
    fun aRunawayQueueDropsOnlyTheOldestRowsBeyondTheHardCeiling() {
        val now = System.currentTimeMillis()
        val ceiling = 10_000
        seed((0 until ceiling).map { "row-$it" }) { now - ceiling + it.removePrefix("row-").toLong() }

        val newest = CaptureQueue.appendReturningId(context, "sms", JSONObject("""{"body":"newest"}"""), "owner-a")

        val remaining = states().keys
        assertEquals(ceiling, remaining.size)
        assertTrue(newest in remaining)
        assertFalse("row-0" in remaining)
        assertTrue("row-1" in remaining)
    }

    @Test
    fun dismissingIsScopedToOneEntryAndSafeToRepeat() {
        seed(listOf("one", "two")) { System.currentTimeMillis() }

        assertFalse(CaptureQueue.dismiss(context, "owner-b", "one", "cap_one"))
        assertEquals(mapOf("one" to "pending", "two" to "pending"), states())

        repeat(2) { assertTrue(CaptureQueue.dismiss(context, "owner-a", "one", "cap_one")) }
        // Already drained into the app: nothing to update here, but the app must still hear about it.
        assertTrue(CaptureQueue.dismiss(context, "owner-a", "drained-earlier", "cap_drained-earlier"))

        assertEquals(mapOf("one" to "dismissed", "two" to "pending"), states())
        assertEquals(
            listOf("cap_drained-earlier", "cap_one"),
            CaptureQueue.pendingDismissals(context, "owner-a").sorted(),
        )
        assertTrue(CaptureQueue.pendingDismissals(context, "owner-b").isEmpty())
    }

    @Test
    fun handledRowsKeepNoMessageTextAndExpireWithinAWeek() {
        val now = System.currentTimeMillis()
        seed(listOf("one", "two", "three")) { now }
        seed(listOf("handled-before-scrubbing"), state = "dismissed") { now }
        seed(listOf("handled-last-month"), state = "dismissed") { now - 8L * 24 * 60 * 60 * 1000 }

        CaptureQueue.dismiss(context, "owner-a", "one", "cap_one")
        CaptureQueue.quarantine(context, "owner-a", "two", "invalid body")

        val payloads = rawDatabase { db ->
            db.rawQuery("SELECT id,payload FROM entries", null).use { cursor ->
                buildMap { while (cursor.moveToNext()) put(cursor.getString(0), cursor.getString(1)) }
            }
        }
        assertEquals(
            mapOf(
                "one" to "{}",
                "two" to "{}",
                "three" to """{"body":"three"}""",
                "handled-before-scrubbing" to "{}",
            ),
            payloads,
        )
    }

    @Test
    fun purgingOneOwnerKeepsTheOthersCapturesAndDismissals() {
        val now = System.currentTimeMillis()
        seed(listOf("a-1")) { now }
        CaptureQueue.dismiss(context, "owner-a", "a-1", "cap_a-1")
        CaptureQueue.configure(context, "owner-b")
        seed(listOf("b-1", "b-2"), owner = "owner-b") { now }
        CaptureQueue.dismiss(context, "owner-b", "b-2", "cap_b-2")

        CaptureQueue.purge(context, "owner-a")

        assertEquals(mapOf("b-1" to "pending", "b-2" to "dismissed"), states())
        assertTrue(CaptureQueue.pendingDismissals(context, "owner-a").isEmpty())
        assertEquals(listOf("cap_b-2"), CaptureQueue.pendingDismissals(context, "owner-b"))
    }

    @Test
    fun rejectedSettingsLeaveTheSavedConfigurationUntouched() {
        val before = CaptureQueue.configuration(context)!!
        assertThrows(JSONException::class.java) { CaptureQueue.configure(context, "owner-b", "{not json") }
        val after = CaptureQueue.configuration(context)!!
        assertEquals(before.owner, after.owner)
        assertEquals(before.revision, after.revision)
        assertTrue(after.settings.getBoolean("smsCaptureEnabled"))
    }

    @Test
    fun corruptSavedSettingsPauseCaptureAndKeepSpooledEntries() {
        val other = "USD 99.00 debited from card XX9999 at Elsewhere"
        SmsReceiver().captureSmsBody(context, "BANK", body, 1_700_000_000_000L)
        val spooled = pendingIds()
        assertEquals(1, spooled.size)
        rawDatabase { it.execSQL("UPDATE configuration SET settings='{broken'") }

        SmsReceiver().captureSmsBody(context, "BANK", other, 1_700_000_000_000L)
        assertEquals(spooled, pendingIds())

        CaptureQueue.configure(context, "owner-a", """{"smsCaptureEnabled":true}""")
        SmsReceiver().captureSmsBody(context, "BANK", other, 1_700_000_000_000L)
        assertEquals(2, pendingIds().size)
        assertTrue(pendingIds().containsAll(spooled))
    }

    @Test
    fun anUnreadableDatabaseFileIsReplacedInsteadOfCrashingTheReceivers() {
        CaptureQueue.closeForTesting()
        context.deleteDatabase("capture_queue.db")
        context.getDatabasePath("capture_queue.db").apply { parentFile!!.mkdirs() }
            .writeText("not a database ".repeat(400))

        SmsReceiver().captureSmsBody(context, "BANK", body, 1_700_000_000_000L)
        assertNull("no owner until the app configures the queue again", CaptureQueue.owner(context))

        CaptureQueue.configure(context, "owner-a", """{"smsCaptureEnabled":true}""")
        SmsReceiver().captureSmsBody(context, "BANK", body, 1_700_000_000_000L)
        assertEquals(1, pendingIds().size)
    }

    @Test
    fun aFailedSpoolWriteShowsNoAlertAndDoesNotSuppressTheRetry() {
        failWrites("entries")
        assertThrows(SQLiteException::class.java) {
            SmsReceiver().captureSmsBody(context, "BANK", body, 1_700_000_000_000L)
        }
        assertTrue("an alert without a saved capture would be a dead end", alerts().isEmpty())
        assertTrue(pendingIds().isEmpty())

        repairWrites()
        SmsReceiver().captureSmsBody(context, "BANK", body, 1_700_000_000_000L)
        val payload = JSONObject(CaptureQueue.pending(context, "sms", "owner-a").single().getValue("payload"))
        assertEquals(body, payload.getString("body"))
        assertTrue(payload.getBoolean("notificationShown"))
        assertEquals(1, alerts().size)
    }

    @Test
    fun aFailedDismissalRollsBackTheEntryState() {
        seed(listOf("one")) { System.currentTimeMillis() }
        failWrites("dismissed_candidates")
        assertThrows(SQLiteException::class.java) {
            CaptureQueue.dismiss(context, "owner-a", "one", "cap_one")
        }
        assertEquals(mapOf("one" to "pending"), states())

        repairWrites()
        assertTrue(CaptureQueue.dismiss(context, "owner-a", "one", "cap_one"))
        assertEquals(mapOf("one" to "dismissed"), states())
    }

    @Test
    fun loneSurrogatesAreReplacedAndValidEmojiSurviveReopening() {
        val id = CaptureQueue.appendReturningId(
            context, "sms", JSONObject().put("body", "Caf\u00E9 \uD83C\uDF70 cut \uD83C"), "owner-a",
        )!!
        CaptureQueue.closeForTesting()
        val payload = JSONObject(CaptureQueue.pending(context, "sms", "owner-a").single().getValue("payload"))
        assertEquals("Caf\u00E9 \uD83C\uDF70 cut \uFFFD", payload.getString("body"))
        assertEquals("cap_$id", payload.getString("candidateId"))
    }
}
