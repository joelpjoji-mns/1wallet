package com.joelpjoji.one.wallet

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class P0P1AuditRegressionsTest {
    @Test
    fun billStatementMatchCoversParityPhrasesAndStatementBalance() {
        assertNotNull(CaptureNotificationHelper.findBillStatementMatch("your total amt due is 500"))
        assertNotNull(CaptureNotificationHelper.findBillStatementMatch("min amount due 50"))
        assertNotNull(CaptureNotificationHelper.findBillStatementMatch("payment due date 12/12"))
        assertNotNull(CaptureNotificationHelper.findBillStatementMatch("monthly statement balance 1200"))
    }

    @Test
    fun extractAmountSupportsKwdCnyAndBoundsActionKeywordGap() {
        val kwd = CaptureNotificationHelper.extractAmount("Debited KWD 5.500 at Cafe")
        assertNotNull(kwd)
        assertEquals(5500L, CaptureNotificationTracker.normalizeAmount(kwd))

        val cny = CaptureNotificationHelper.extractAmount("Paid CNY ¥100.50 at Shop")
        assertNotNull(cny)
        assertEquals(10050L, CaptureNotificationTracker.normalizeAmount(cny))

        // The old unbounded gap read the masked account digits as the amount.
        val maskedAccount = CaptureNotificationHelper.extractAmount(
            "received in your account XX4455 via NEFT",
        )
        assertNull(maskedAccount)
        val longGap = CaptureNotificationHelper.extractAmount(
            "debited from your savings account on Jan twelfth ref 98765",
        )
        assertNull(longGap)
    }

    @Test
    fun staticAndroidGuardsHold() {
        val root = File("src/main/kotlin/com/joelpjoji/one/wallet")
        val mainActivity = File(root, "MainActivity.kt").readText()
        val notifReceiver = File(root, "NotificationReceiver.kt").readText()

        val batteryBlock = Regex(
            """"checkBatteryOptimizationExemption"\s*->\s*\{[\s\S]*?result\.success\(ignoring\)""",
        ).find(mainActivity)?.value
        assertNotNull(batteryBlock)
        assertFalse(batteryBlock!!.contains("startActivity"))
        assertTrue(mainActivity.contains("EXTRA_TEXT_LINES"))
        assertFalse(notifReceiver.contains("smsBlockPatterns"))
    }
}
