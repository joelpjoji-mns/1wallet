package com.joelpjoji.one.wallet

import android.app.Notification
import android.content.Context
import android.os.Bundle
import android.os.Process
import android.service.notification.StatusBarNotification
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

    @Test fun notificationDeliverySpoolsOnlyTheStandaloneBankAlert() {
        val bank = "test.wallet.fixturebank"
        CaptureQueue.configure(
            context,
            "owner-a",
            """{"notificationCaptureEnabled":true,"notificationTargetPackages":["$bank","${context.packageName}"]}""",
        )
        val receiver = NotificationReceiver()
        val body = "USD 12.34 debited at Fixture Books"
        fun deliver(id: Int, pkg: String = bank, attributes: Int = 0, text: String? = body) {
            val notification = Notification().apply {
                flags = attributes
                extras = Bundle().apply {
                    if (text != null) putCharSequence(Notification.EXTRA_TEXT, text)
                }
            }
            @Suppress("DEPRECATION")
            val posted = StatusBarNotification(
                pkg, pkg, id, null, 12345, 1, 0, notification, Process.myUserHandle(), 1700000000000L,
            )
            receiver.captureNotification(posted, context)
        }

        for ((label, send) in listOf<Pair<String, () -> Unit>>(
            "group summary" to { deliver(1, attributes = Notification.FLAG_GROUP_SUMMARY) },
            "ongoing" to { deliver(2, attributes = Notification.FLAG_ONGOING_EVENT) },
            "self-posted" to { deliver(3, pkg = context.packageName) },
            "unlisted app" to { deliver(4, pkg = "test.wallet.unlisted") },
            "missing text" to { deliver(5, text = null) },
        )) {
            send()
            assertTrue("$label must not be spooled", CaptureQueue.pending(context, "notification", "owner-a").isEmpty())
        }

        deliver(6)
        deliver(6)
        CaptureQueue.closeForTesting()
        val saved = CaptureQueue.pending(context, "notification", "owner-a").single()
        val payload = JSONObject(saved.getValue("payload"))
        assertEquals(body, payload.getString("body"))
        assertEquals(bank, payload.getString("packageName"))
        assertTrue(CaptureQueue.pending(context, "notification", "owner-b").isEmpty())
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
            kind = CaptureNotificationHelper.CaptureAlertKind.TRANSACTION,
            amount = "USD 45.00",
            last4 = "1234",
            privacyMode = false,
            owner = "owner-a",
            entryId = entryId,
            candidateId = candidateId,
        )
        assertTrue(shown)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        val shadowNm = org.robolectric.Shadows.shadowOf(nm)
        assertEquals(1, shadowNm.allNotifications.size)
        val posted = shadowNm.allNotifications.single()
        assertEquals("Transaction detected: USD 45.00", posted.extras.getCharSequence(android.app.Notification.EXTRA_TITLE).toString())
        assertEquals("Account ••1234 · Tap to review and save.", posted.extras.getCharSequence(android.app.Notification.EXTRA_TEXT).toString())
        val actions = posted.actions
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

    @Test fun normalizeAmountHandlesRsDotEuropeanMinorUnitsAndOverflow() {
        assertEquals(50000L, CaptureNotificationTracker.normalizeAmount("Rs. 500.00"))
        assertEquals(50000L, CaptureNotificationTracker.normalizeAmount("Debited Rs. 500.00"))
        assertEquals(10000L, CaptureNotificationTracker.normalizeAmount("Rs. 100"))
        assertEquals(10000L, CaptureNotificationTracker.normalizeAmount("₹100"))
        assertEquals(
            CaptureNotificationTracker.normalizeAmount("Rs. 100"),
            CaptureNotificationTracker.normalizeAmount("₹100"),
        )
        assertNotEquals(
            CaptureNotificationTracker.normalizeAmount("Rs. 100"),
            CaptureNotificationTracker.normalizeAmount("Rs. 1,000"),
        )
        assertEquals(100000L, CaptureNotificationTracker.normalizeAmount("Rs. 1,000"))
        assertEquals(1050000L, CaptureNotificationTracker.normalizeAmount("Rs. 10,500"))
        assertEquals(12345678L, CaptureNotificationTracker.normalizeAmount("Rs. 1,23,456.78"))
        assertEquals(1250L, CaptureNotificationTracker.normalizeAmount("Rs. 12.5"))
        // European comma decimal
        assertEquals(123456L, CaptureNotificationTracker.normalizeAmount("EUR 1.234,56"))
        assertEquals(1250L, CaptureNotificationTracker.normalizeAmount("€12,50"))
        // Zero-decimal currencies
        assertEquals(1000L, CaptureNotificationTracker.normalizeAmount("JPY 1000"))
        assertEquals(50000L, CaptureNotificationTracker.normalizeAmount("PYG 50,000"))
        assertEquals(50000L, CaptureNotificationTracker.normalizeAmount("VND 50.000"))
        assertEquals(10050L, CaptureNotificationTracker.normalizeAmount("CNY ¥100.50"))
        // Three-decimal currencies
        assertEquals(1234L, CaptureNotificationTracker.normalizeAmount("KWD 1.234"))
        assertEquals(1239L, CaptureNotificationTracker.normalizeAmount("KWD 1.239"))
        assertNotEquals(
            CaptureNotificationTracker.normalizeAmount("KWD 1.234"),
            CaptureNotificationTracker.normalizeAmount("KWD 1.239"),
        )
        // Missing digits or overflow must return null (never 0L)
        assertNull(CaptureNotificationTracker.normalizeAmount("Rs."))
        assertNull(CaptureNotificationTracker.normalizeAmount("99999999999999999999.00"))
    }

    @Test fun blockPatternsPreserveRegexEscapeCasingAcrossReceivers() {
        val settings = JSONObject("""{"smsBlockPatterns":["\\D{5,}","\\S+@promo","ref\\d+\\B"]}""")
        // Default words() continues lowercasing literal trigger/ignore lists.
        val literal = CaptureQueue.words(settings, "smsBlockPatterns", emptyList())
        assertEquals(listOf("\\d{5,}", "\\s+@promo", "ref\\d+\\b"), literal)
        // Passing lowercase = false preserves uppercase regex escapes.
        val preserved = CaptureQueue.words(settings, "smsBlockPatterns", emptyList(), lowercase = false)
        assertEquals(listOf("\\D{5,}", "\\S+@promo", "ref\\d+\\B"), preserved)
        // \D{5,} must NOT match a real numeric bank SMS, and must match 5+ non-digits.
        assertNull(CaptureNotificationHelper.findMatchingBlockPattern("123456", preserved))
        assertEquals("\\D{5,}", CaptureNotificationHelper.findMatchingBlockPattern("hello", preserved))
        assertNotNull(CaptureNotificationHelper.findMatchingBlockPattern("123456", literal))

        // Repo-wide check: every receiver reading smsBlockPatterns must pass lowercase = false.
        val kotlinDir = java.io.File("src/main/kotlin/com/joelpjoji/one/wallet")
        assertTrue("Expected Kotlin source dir at ${kotlinDir.absolutePath}", kotlinDir.isDirectory)
        val offenders = mutableListOf<String>()
        kotlinDir.walkTopDown().filter { it.extension == "kt" }.forEach { file ->
            file.readLines().forEachIndexed { idx, line ->
                if (line.contains("smsBlockPatterns") && line.contains("CaptureQueue.words") && !line.contains("lowercase = false")) {
                    offenders.add("${file.name}:${idx + 1}: ${line.trim()}")
                }
            }
        }
        assertTrue("smsBlockPatterns read without lowercase = false:\n${offenders.joinToString("\n")}", offenders.isEmpty())
    }

    @Test fun detectDirectionUsesWordBoundariesAndIncomingP2PPriority() {
        assertEquals("unknown", CaptureNotificationTracker.detectDirection("I give my consent for this"))
        assertEquals("credit", CaptureNotificationTracker.detectDirection("Alice sent you £25"))
        assertEquals("credit", CaptureNotificationTracker.detectDirection("Bob paid you \$10"))
        assertEquals("credit", CaptureNotificationTracker.detectDirection("Your purchase refund of \$10 was credited"))
        assertEquals("debit", CaptureNotificationTracker.detectDirection("INR 500 debited at Coffee Shop"))
        assertEquals("unknown", CaptureNotificationTracker.detectDirection("Your order is unpaid"))
    }

    @Test fun notificationIdsAndDismissIntentsAreUniquePerEntry() {
        val first = CaptureQueue.notificationIdForEntry(context, "entry-alpha")
        val second = CaptureQueue.notificationIdForEntry(context, "entry-beta")
        assertNotEquals(first, second)
        assertTrue(first >= 4000)
        assertTrue(second >= 4000)

        CaptureNotificationHelper.showCaptureNotification(
            context = context,
            kind = CaptureNotificationHelper.CaptureAlertKind.TRANSACTION,
            amount = "\$10.00",
            last4 = "1234",
            privacyMode = false,
            owner = "owner-a",
            entryId = "entry-alpha",
            candidateId = "cap_entry-alpha",
        )
        CaptureNotificationHelper.showCaptureNotification(
            context = context,
            kind = CaptureNotificationHelper.CaptureAlertKind.TRANSACTION,
            amount = "\$10.00",
            last4 = "1234",
            privacyMode = false,
            owner = "owner-a",
            entryId = "entry-beta",
            candidateId = "cap_entry-beta",
        )
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        val shadowNm = org.robolectric.Shadows.shadowOf(nm)
        assertEquals(2, shadowNm.allNotifications.size)
        val dismissUris = shadowNm.allNotifications.map {
            org.robolectric.Shadows.shadowOf(it.actions[1].actionIntent).savedIntent.data?.toString()
        }.toSet()
        assertEquals(2, dismissUris.size)
    }

    @Test fun captureAlertsHideAmountAndCardDigitsWhenAppLockOrPrivacyIsOn() {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        val shadowNm = org.robolectric.Shadows.shadowOf(nm)
        data class Case(val name: String, val appLock: Boolean, val devicePrivacy: Boolean, val settingsPrivacy: Boolean)
        val hidden = listOf(
            Case("app lock", appLock = true, devicePrivacy = false, settingsPrivacy = false),
            Case("device privacy", appLock = false, devicePrivacy = true, settingsPrivacy = false),
            Case("capture settings privacy", appLock = false, devicePrivacy = false, settingsPrivacy = true),
        )
        var index = 0
        for (case in hidden) {
            for (kind in CaptureNotificationHelper.CaptureAlertKind.values()) {
                prefs.edit()
                    .putBoolean(CaptureNotificationHelper.DEVICE_APP_LOCK_PREF, case.appLock)
                    .putBoolean(CaptureNotificationHelper.DEVICE_PRIVACY_PREF, case.devicePrivacy)
                    .commit()
                val entryId = "entry-hidden-${index++}"
                assertTrue(CaptureNotificationHelper.showCaptureNotification(
                    context, kind, "INR 4,321.00", "9876", case.settingsPrivacy,
                    owner = "owner-a", entryId = entryId, candidateId = "cap_$entryId",
                ))
                val posted = shadowNm.getNotification(CaptureQueue.notificationIdForEntry(context, entryId))
                val visible = listOf(
                    Notification.EXTRA_TITLE, Notification.EXTRA_TEXT,
                    Notification.EXTRA_BIG_TEXT, Notification.EXTRA_SUB_TEXT,
                ).joinToString(" | ") { posted.extras.getCharSequence(it)?.toString() ?: "" } +
                    " | " + (posted.tickerText ?: "")
                assertFalse("${case.name} $kind leaked the amount: $visible", visible.contains("4,321"))
                assertFalse("${case.name} $kind leaked card digits: $visible", visible.contains("9876"))
                assertNull("${case.name} $kind exposed a public version", posted.publicVersion)
                assertEquals(Notification.VISIBILITY_PRIVATE, posted.visibility)
            }
        }

        prefs.edit()
            .putBoolean(CaptureNotificationHelper.DEVICE_APP_LOCK_PREF, false)
            .putBoolean(CaptureNotificationHelper.DEVICE_PRIVACY_PREF, false)
            .commit()
        assertTrue(CaptureNotificationHelper.showCaptureNotification(
            context, CaptureNotificationHelper.CaptureAlertKind.BILL_STATEMENT, "INR 4,321.00", "9876", false,
            owner = "owner-a", entryId = "entry-open", candidateId = "cap_entry-open",
        ))
        val open = shadowNm.getNotification(CaptureQueue.notificationIdForEntry(context, "entry-open"))
        assertEquals("Statement notice: INR 4,321.00", open.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        assertEquals("Card ••9876 · Tap to view upcoming statement.", open.extras.getCharSequence(Notification.EXTRA_TEXT).toString())

        // Every capture alert must be worded by the helper, so no receiver can
        // bypass the app lock / privacy check with its own title or text.
        val kotlinDir = java.io.File("src/main/kotlin/com/joelpjoji/one/wallet")
        assertTrue(kotlinDir.isDirectory)
        val offenders = kotlinDir.walkTopDown()
            .filter { it.extension == "kt" && it.name != "CaptureNotificationHelper.kt" }
            .flatMap { file ->
                file.readLines().mapIndexedNotNull { i, line ->
                    if (line.contains("Transaction detected") || line.contains("Statement notice") ||
                        line.contains("Bill statement detected") || line.contains("Card ••") || line.contains("Account ••")
                    ) "${file.name}:${i + 1}: ${line.trim()}" else null
                }
            }.toList()
        assertTrue("Capture alert text built outside CaptureNotificationHelper:\n${offenders.joinToString("\n")}", offenders.isEmpty())
    }

    // CAP-7: the bank SMS and app push for one payment can arrive minutes
    // apart; the same amount on the same card stays one alert for 15 minutes,
    // like the in-app review-queue dedupe.
    @Test fun sameCardAlertsAreDedupedForFifteenMinutesEvenAcrossRestarts() {
        CaptureNotificationTracker.resetForTesting(context)
        var now = 1_700_000_000_000L
        CaptureNotificationTracker.clock = { now }
        try {
            val sms = "Rs 500.00 debited from A/c XX1234 at Cafe"
            val push = "You paid Rs 500.00 with card ending 1234"
            assertTrue(CaptureNotificationTracker.shouldShowNotification(context, "Rs 500.00", sms, "1234"))

            now += 4 * 60_000L
            assertFalse("same card, 4 min", CaptureNotificationTracker.canShowNotification(context, "Rs 500.00", push, "1234"))
            assertTrue("other card", CaptureNotificationTracker.canShowNotification(context, "Rs 500.00", push, "9999"))
            assertTrue("no card after 2 min", CaptureNotificationTracker.canShowNotification(context, "Rs 500.00", "Rs 500.00 debited", null))
            assertTrue("other amount", CaptureNotificationTracker.canShowNotification(context, "Rs 501.00", push, "1234"))
            assertTrue("refund", CaptureNotificationTracker.canShowNotification(context, "Rs 500.00", "Rs 500.00 credited to A/c XX1234", "1234"))

            now += 6 * 60_000L
            CaptureNotificationTracker.dropMemoryForTesting()
            assertFalse("same card, 10 min, after restart", CaptureNotificationTracker.canShowNotification(context, "Rs 500.00", push, "1234"))

            now += 6 * 60_000L
            assertTrue("16 min later", CaptureNotificationTracker.canShowNotification(context, "Rs 500.00", push, "1234"))
        } finally {
            CaptureNotificationTracker.clock = System::currentTimeMillis
            CaptureNotificationTracker.resetForTesting(context)
        }
    }

    // CAP-8: captures handled in the app clear their alert.
    @Test fun cancelCaptureAlertsClearsOnlyTheHandledNativeCaptures() {
        for (entryId in listOf("entry-handled", "entry-open")) {
            assertTrue(CaptureNotificationHelper.showCaptureNotification(
                context, CaptureNotificationHelper.CaptureAlertKind.TRANSACTION, "USD 12.00", "1234", false,
                owner = "owner-a", entryId = entryId, candidateId = "cap_$entryId",
            ))
        }
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        val shadowNm = org.robolectric.Shadows.shadowOf(nm)
        assertEquals(2, shadowNm.allNotifications.size)

        val cancelled = CaptureNotificationHelper.cancelCaptureAlerts(
            context, listOf("cap_entry-handled", "cap-dart-only", "cap_"),
        )
        assertEquals(1, cancelled)
        assertNull(shadowNm.getNotification(CaptureQueue.notificationIdForEntry(context, "entry-handled")))
        assertNotNull(shadowNm.getNotification(CaptureQueue.notificationIdForEntry(context, "entry-open")))
    }
}
