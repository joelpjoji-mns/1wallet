package com.joelpjoji.one.wallet

import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Looper
import android.provider.Telephony
import androidx.test.core.app.ApplicationProvider
import java.io.ByteArrayOutputStream
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class SmsReceiverTest {
    private lateinit var context: Context
    private val body = "USD 12.34 debited from card XX1234 at Caf\u00E9 \uD83C\uDF70"

    @Before
    fun setup() {
        context = ApplicationProvider.getApplicationContext()
        CaptureQueue.closeForTesting()
        context.deleteDatabase("capture_queue.db")
        prefs().edit().clear().commit()
        CaptureNotificationTracker.resetForTesting(context)
        configure("""{"smsCaptureEnabled":true}""")
    }

    @After
    fun tearDown() {
        CaptureQueue.closeForTesting()
        CaptureNotificationTracker.resetForTesting(context)
    }

    private fun prefs() = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

    private fun savedPreferences() = prefs().all.toString()

    private fun entries() = CaptureQueue.pending(context, "sms", "owner-a").map { JSONObject(it.getValue("payload")) }

    private fun alerts() =
        shadowOf(context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).allNotifications

    private fun configure(settings: String, owner: String? = "owner-a") =
        CaptureQueue.configure(context, owner, settings)

    /** A UCS-2 SMS-DELIVER PDU from +15551234567 stamped 2026-03-01 10:00:[second] UTC. */
    private fun pdu(text: String, part: Int = 1, parts: Int = 1, second: Int = 0): ByteArray {
        val header = if (parts > 1) byteArrayOf(5, 0, 3, 42, parts.toByte(), part.toByte()) else byteArrayOf()
        val userData = header + text.toByteArray(Charsets.UTF_16BE)
        return ByteArrayOutputStream().apply {
            write(0)
            write(if (parts > 1) 0x44 else 0x04)
            write(byteArrayOf(11, 0x91.toByte(), 0x51, 0x55, 0x21, 0x43, 0x65, 0xF7.toByte()))
            write(byteArrayOf(0, 8))
            write(byteArrayOf(0x62, 0x30, 0x10, 0x01, 0x00, (((second % 10) shl 4) or (second / 10)).toByte(), 0))
            write(userData.size)
            write(userData)
        }.toByteArray()
    }

    private fun receive(vararg pdus: ByteArray, action: String = Telephony.Sms.Intents.SMS_RECEIVED_ACTION) =
        receive(Intent(action).putExtra("pdus", arrayOf<Any>(*pdus)))

    private fun receive(intent: Intent) {
        context.sendBroadcast(
            intent.setComponent(ComponentName(context, SmsReceiver::class.java)).putExtra("format", "3gpp"),
        )
        shadowOf(Looper.getMainLooper()).idle()
        CaptureQueue.executor.submit {}.get(10, TimeUnit.SECONDS)
        shadowOf(Looper.getMainLooper()).idle()
    }

    @Test
    fun multipartMessagesAreJoinedInOrderIntoOneCapture() {
        val parts = body.chunked(17)
        assertTrue(parts.size > 2)
        receive(*Array(parts.size) { pdu(parts[it], it + 1, parts.size, second = it) })

        val payload = entries().single()
        assertEquals(body, payload.getString("body"))
        assertEquals("+15551234567", payload.getString("sender"))
        assertEquals("2026-03-01T10:00:00Z", java.time.Instant.parse(payload.getString("timestamp")).toString())
        assertFalse("the app parses the amount itself", payload.has("nativeMatchedAmount"))
        assertEquals(1, alerts().size)
    }

    @Test
    fun malformedOrEmptyDeliveriesAreIgnoredAndTheNextMessageIsStillCaptured() {
        val received = Telephony.Sms.Intents.SMS_RECEIVED_ACTION
        for ((name, send) in listOf<Pair<String, () -> Unit>>(
            "no pdus extra" to { receive(Intent(received)) },
            "wrong pdus type" to { receive(Intent(received).putExtra("pdus", "text")) },
            "no parts" to { receive() },
            "zero-length part" to { receive(byteArrayOf()) },
            "garbage part" to { receive(ByteArray(6) { 0x7F }) },
            "truncated part" to { receive(pdu(body).copyOf(12)) },
            "empty body" to { receive(pdu("")) },
            "other broadcast" to { receive(pdu(body), action = "com.example.NOT_SMS") },
        )) {
            send()
            assertTrue(name, entries().isEmpty())
            assertTrue(name, alerts().isEmpty())
        }

        receive(pdu(body))
        assertEquals(body, entries().single().getString("body"))
    }

    @Test
    fun nothingIsStoredWhileCaptureIsOffOrNobodyIsSignedIn() {
        for ((settings, owner) in listOf(
            "{}" to "owner-a",
            """{"smsCaptureEnabled":false}""" to "owner-a",
            """{"smsCaptureEnabled":true}""" to null,
        )) {
            configure(settings, owner)
            receive(pdu(body))
            assertTrue(entries().isEmpty())
            assertTrue(alerts().isEmpty())
            assertFalse(savedPreferences().contains("12.34"))
        }
    }

    @Test
    fun oneTimePasswordsAreNeverWrittenToDiagnostics() {
        receive(pdu("Your OTP for txn of Rs 500 is 938271. Do not share"))
        assertTrue(entries().isEmpty())
        assertTrue(alerts().isEmpty())
        assertTrue("the decision itself is logged", savedPreferences().contains("capture_diagnostics"))
        assertFalse(savedPreferences().contains("938271"))
    }

    @Test
    fun aMessageMatchingABlockPatternIsDroppedWithoutStoringItsText() {
        configure("""{"smsCaptureEnabled":true,"smsBlockPatterns":["fixture|caf\u00e9"]}""")
        receive(pdu(body))
        assertTrue(entries().isEmpty())
        assertTrue(alerts().isEmpty())
        assertFalse(savedPreferences().contains("Caf\u00E9"))
    }

    @Test
    fun diagnosticsKeepOnlyAMaskedExcerptOfACapturedMessage() {
        receive(pdu("INR 4,250.00 debited from A/c XX987654 at Fixture Mart. Ref 123456789012"))
        assertEquals(1, entries().size)
        val saved = savedPreferences()
        assertTrue(saved.contains("Fixture Mart"))
        assertFalse(saved.contains("987654"))
        assertFalse(saved.contains("123456789012"))
    }

    @Test
    fun privacyModeKeepsTheMessageOutOfDiagnosticsButStillCapturesIt() {
        receive(pdu(body))
        assertTrue("without privacy mode the text helps troubleshooting", savedPreferences().contains("Caf\u00E9"))

        setup()
        configure("""{"smsCaptureEnabled":true,"privacyModeEnabled":true}""")
        receive(pdu(body))
        assertEquals(body, entries().single().getString("body"))
        assertFalse(savedPreferences().contains("Caf\u00E9"))
    }
}
