package com.joelpjoji.one.wallet

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class CaptureQueueTest {
    private lateinit var context: Context
    @Before fun setup() {
        context = ApplicationProvider.getApplicationContext()
        CaptureQueue.closeForTesting()
        context.deleteDatabase("capture_queue.db")
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit().clear().commit()
        CaptureQueue.configure(context, "owner-a", """{"smsCaptureEnabled":true}""")
    }
    @After fun close() { CaptureQueue.closeForTesting() }

    @Test fun appendingDuringAcknowledgmentRetainsNewEntries() {
        assertTrue(CaptureQueue.append(context, "sms", JSONObject("""{"body":"first"}"""), "owner-a"))
        val first = CaptureQueue.pending(context, "sms", "owner-a").single()["id"]!!
        assertTrue(CaptureQueue.append(context, "sms", JSONObject("""{"body":"second"}"""), "owner-a"))
        CaptureQueue.acknowledge(context, "owner-a", listOf(first))
        val remaining = CaptureQueue.pending(context, "sms", "owner-a")
        assertEquals(1, remaining.size)
        assertTrue(remaining.single()["payload"]!!.contains("second"))
    }
    @Test fun ownershipAndConfigurationVersionsFenceProducers() {
        val configuration = CaptureQueue.configuration(context)!!
        CaptureQueue.configure(context, "owner-a", """{"smsCaptureEnabled":false}""")
        assertFalse(CaptureQueue.append(context, "sms", JSONObject(), "owner-a", configuration.revision))
        CaptureQueue.configure(context, "owner-b")
        assertFalse(CaptureQueue.append(context, "sms", JSONObject(), "owner-a"))
    }
    @Test fun committedEntriesAndOwnersSurviveReopening() {
        CaptureQueue.append(context, "sms", JSONObject("""{"body":"persisted"}"""), "owner-a")
        CaptureQueue.closeForTesting()
        assertEquals("owner-a", CaptureQueue.owner(context))
        assertEquals(1, CaptureQueue.pending(context, "sms", "owner-a").size)
        assertTrue(CaptureQueue.pending(context, "sms", "owner-b").isEmpty())
    }
    @Test fun legacyMigrationIsIdempotentAndRequiresAssignment() {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val key = "flutter.one_wallet_flutter.sms_spool"
        val raw = """["{\"body\":\"legacy\"}"]"""
        prefs.edit().putString(key, raw).commit()
        assertEquals(1, CaptureQueue.unassigned(context))
        assertTrue(CaptureQueue.pending(context, "sms", "owner-a").isEmpty())
        prefs.edit().putString(key, raw).commit()
        assertEquals(1, CaptureQueue.unassigned(context))
        CaptureQueue.configure(context, "owner-b")
        try {
            CaptureQueue.assignLegacy(context, "owner-a")
            fail("A stale owner must not claim legacy entries")
        } catch (_: IllegalStateException) {
            assertEquals(1, CaptureQueue.unassigned(context))
        }
        CaptureQueue.configure(context, "owner-a")
        CaptureQueue.assignLegacy(context, "owner-a")
        val id = CaptureQueue.pending(context, "sms", "owner-a").single()["id"]!!
        CaptureQueue.acknowledge(context, "owner-b", listOf(id))
        assertEquals(1, CaptureQueue.pending(context, "sms", "owner-a").size)
        CaptureQueue.quarantine(context, "owner-a", id, "invalid body")
        assertTrue(CaptureQueue.pending(context, "sms", "owner-a").isEmpty())
        assertEquals(1, CaptureQueue.quarantined(context, "owner-a"))
    }

    @Test fun appendReturningIdAssignsCandidateIdAndDismissTracksAcrossQueueAndApp() {
        val entryId = CaptureQueue.appendReturningId(
            context,
            "notification",
            JSONObject("""{"body":"Paid USD 12.50 at Cafe"}"""),
            "owner-a",
        )!!
        val expectedCandidateId = "cap_$entryId"
        val pending = CaptureQueue.pending(context, "notification", "owner-a")
        assertEquals(1, pending.size)
        val payload = JSONObject(pending.single()["payload"]!!)
        assertEquals(expectedCandidateId, payload.getString("candidateId"))

        assertTrue(CaptureQueue.dismiss(context, "owner-a", entryId, expectedCandidateId))
        assertTrue(CaptureQueue.pending(context, "notification", "owner-a").isEmpty())
        assertEquals(listOf(expectedCandidateId), CaptureQueue.pendingDismissals(context, "owner-a"))

        // Wrong owner cannot acknowledge another owner's dismissal.
        CaptureQueue.acknowledgeDismissals(context, "owner-b", listOf(expectedCandidateId))
        assertEquals(listOf(expectedCandidateId), CaptureQueue.pendingDismissals(context, "owner-a"))

        CaptureQueue.acknowledgeDismissals(context, "owner-a", listOf(expectedCandidateId))
        assertTrue(CaptureQueue.pendingDismissals(context, "owner-a").isEmpty())
    }

    @Test fun nativeWordAndBlockPatternMatchingMatchesDartRules() {
        // All single words use word boundaries, matching Dart's _findMatchingWord and security invariant.
        assertNull(CaptureNotificationHelper.findMatchingWord("footprint", listOf("otp")))
        assertEquals("otp", CaptureNotificationHelper.findMatchingWord("your otp is 1234", listOf("otp")))
        assertNull(CaptureNotificationHelper.findMatchingWord("billion dollar fund", listOf("bill")))
        assertEquals("bill", CaptureNotificationHelper.findMatchingWord("monthly bill due", listOf("bill")))
        // Multi-word phrases use substring match.
        assertEquals(
            "bill generated",
            CaptureNotificationHelper.findMatchingWord("card bill generated for dec", listOf("bill generated")),
        )
        // Block patterns support case-insensitive regex and ignore invalid regexes.
        assertEquals(
            "promo|cashback",
            CaptureNotificationHelper.findMatchingBlockPattern("Exclusive CASHBACK offer", listOf("[invalid", "promo|cashback")),
        )
        assertNull(CaptureNotificationHelper.findMatchingBlockPattern("Debited USD 20 at Bakery", listOf("[invalid", "promo|cashback")))
    }

    @Test fun captureNotificationIncludesConfirmAndDismissActionsAndReceiverDismisses() {
        val entryId = CaptureQueue.appendReturningId(
            context,
            "sms",
            JSONObject("""{"body":"USD 45.00 debited at Grocery"}"""),
            "owner-a",
        )!!
        val candidateId = "cap_$entryId"
        val shown = CaptureNotificationHelper.showCaptureNotification(
            context = context,
            title = "Transaction detected: USD 45.00",
            text = "Account ••1234 · Tap to review and save.",
            amount = "USD 45.00",
            last4 = "1234",
            owner = "owner-a",
            entryId = entryId,
            candidateId = candidateId,
        )
        assertTrue(shown)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        val shadowNm = org.robolectric.Shadows.shadowOf(nm)
        assertEquals(1, shadowNm.allNotifications.size)
        val actions = shadowNm.allNotifications.single().actions
        assertEquals(2, actions.size)
        assertEquals("Confirm", actions[0].title.toString())
        assertEquals("Dismiss", actions[1].title.toString())

        val confirmIntent = org.robolectric.Shadows.shadowOf(actions[0].actionIntent).savedIntent
        assertEquals("/add?captureCandidateId=$candidateId", confirmIntent.getStringExtra("flutter_route"))

        val dismissIntent = org.robolectric.Shadows.shadowOf(actions[1].actionIntent).savedIntent
        assertEquals(CaptureNotificationHelper.ACTION_DISMISS_CAPTURE, dismissIntent.action)
        assertEquals(entryId, dismissIntent.getStringExtra(CaptureNotificationHelper.EXTRA_ENTRY_ID))
        assertEquals(candidateId, dismissIntent.getStringExtra(CaptureNotificationHelper.EXTRA_CANDIDATE_ID))
        assertEquals("owner-a", dismissIntent.getStringExtra(CaptureNotificationHelper.EXTRA_OWNER))
    }
}
