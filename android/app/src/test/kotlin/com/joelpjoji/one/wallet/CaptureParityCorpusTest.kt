package com.joelpjoji.one.wallet

import java.io.File
import java.util.Locale
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Native half of the capture parser parity check. The Dart half is
 * test/capture_parity_corpus_test.dart; both read the same corpus so a
 * message can never be accepted, valued or classified differently by the
 * native notification and the in-app review queue.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class CaptureParityCorpusTest {
    @Test
    fun nativeParserMatchesSharedCorpus() {
        val corpus = JSONObject(File("../../test/fixtures/capture_parity_corpus.json").readText())
        val rows = corpus.getJSONArray("rows")
        assertTrue(rows.length() > 30)
        val failures = mutableListOf<String>()
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            val id = row.getString("id")
            val text = "Dear customer, ".repeat(row.optInt("fillerRepeats")) + row.getString("text")
            val lower = text.lowercase(Locale.ROOT)

            val rawAmount = CaptureNotificationHelper.extractAmount(text)
            val amountMinor = CaptureNotificationTracker.normalizeAmount(rawAmount)
            val expectedMinor = if (row.isNull("amountMinor")) null else row.getLong("amountMinor")
            if (amountMinor != expectedMinor) {
                failures += "$id amountMinor: expected $expectedMinor, got $amountMinor (raw=$rawAmount)"
            }

            val accepted = rawAmount != null &&
                CaptureNotificationHelper.findMatchingTriggerWord(lower, CaptureNotificationHelper.DEFAULT_TRIGGER_WORDS) != null &&
                CaptureNotificationHelper.findMatchingIgnoreWord(lower, CaptureNotificationHelper.DEFAULT_IGNORE_WORDS) == null
            if (accepted != row.getBoolean("accept")) {
                failures += "$id accept: expected ${row.getBoolean("accept")}, got $accepted"
            }

            val direction = CaptureNotificationTracker.detectDirection(text)
            if (direction != row.getString("direction")) {
                failures += "$id direction: expected ${row.getString("direction")}, got $direction"
            }

            val last4 = CaptureNotificationHelper.extractLast4(text)
            val expectedLast4 = if (row.isNull("last4")) null else row.getString("last4")
            if (last4 != expectedLast4) {
                failures += "$id last4: expected $expectedLast4, got $last4"
            }

            val bill = CaptureNotificationHelper.findBillStatementMatch(lower)
            if (bill != null) failures += "$id isBill: expected false, got '$bill'"
        }
        val billRows = corpus.getJSONArray("billRows")
        assertTrue(billRows.length() > 5)
        for (i in 0 until billRows.length()) {
            val row = billRows.getJSONObject(i)
            val text = row.getString("text")
            val isBill = CaptureNotificationHelper.findBillStatementMatch(text.lowercase(Locale.ROOT)) != null
            if (isBill != row.getBoolean("isBill")) {
                failures += "${row.getString("id")} isBill: expected ${row.getBoolean("isBill")}, got $isBill"
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    @Test
    fun nativeWordMatchingMatchesSharedCorpus() {
        val rows = JSONObject(File("../../test/fixtures/capture_parity_corpus.json").readText()).getJSONArray("wordRows")
        assertTrue(rows.length() > 10)
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            val words = row.getJSONArray("words").let { list -> (0 until list.length()).map { list.getString(it) } }
            assertEquals(
                row.getString("id"),
                if (row.isNull("match")) null else row.getString("match"),
                CaptureNotificationHelper.findMatchingIgnoreWord(row.getString("text").lowercase(Locale.ROOT), words),
            )
        }
    }

    @Test
    fun everyReceiverChecksIgnoreAndTriggerWordsThroughTheSharedHelpers() {
        val kotlinDir = File("src/main/kotlin/com/joelpjoji/one/wallet")
        assertTrue(kotlinDir.isDirectory)
        val offenders = kotlinDir.walkTopDown()
            .filter { it.extension == "kt" }
            .flatMap { file ->
                file.readLines().mapIndexedNotNull { i, line ->
                    val bypass = Regex("findMatchingWord\\([^)]*(ignore|trigger)", RegexOption.IGNORE_CASE)
                    if (bypass.containsMatchIn(line) && !line.contains("IGNORE_WORD_EXCEPTION.replace") &&
                        !line.contains("BUILT_IN_")
                    ) {
                        "${file.name}:${i + 1}: ${line.trim()}"
                    } else null
                }
            }.toList()
        assertTrue("Use findMatchingIgnoreWord / findMatchingTriggerWord:\n${offenders.joinToString("\n")}", offenders.isEmpty())
    }
}
