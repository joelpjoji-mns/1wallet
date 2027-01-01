package com.joelpjoji.one.wallet

import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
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
import org.robolectric.Robolectric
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
        // Recent timestamps keep the rows inside the retention window, so only the cap prunes.
        val now = System.currentTimeMillis()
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
                            put("created", now - CaptureQueue.MAX_ENTRIES + i)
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
    fun blockPatternEscapesMatchDartSemantics() {
        val match = { text: String, pattern: String ->
            CaptureNotificationHelper.findMatchingBlockPattern(text, listOf(pattern)) != null
        }
        // Dart reads \Q as the letter Q; Java would start a quoted block.
        assertTrue(match("QaXbE", """\Qa.b\E"""))
        assertTrue(!match("a.b", """\Qa.b\E"""))
        assertTrue(match("ref 123", """ref\s\d+"""))
    }

    @Test
    fun captureQueueKeepsUnreadCapturesAtTheSoftCap() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        CaptureQueue.closeForTesting()
        context.deleteDatabase("capture_queue.db")
        CaptureQueue.configure(context, "owner-a", """{"smsCaptureEnabled":true}""")

        val dbPath = context.getDatabasePath("capture_queue.db")
        val now = System.currentTimeMillis()
        SQLiteDatabase.openDatabase(dbPath.path, null, SQLiteDatabase.OPEN_READWRITE).use { db ->
            db.beginTransaction()
            try {
                for (i in 0 until CaptureQueue.MAX_ENTRIES) {
                    db.insertOrThrow(
                        "entries",
                        null,
                        ContentValues().apply {
                            put("id", "unread-$i")
                            put("source", "sms")
                            put("owner", "owner-a")
                            put("payload", "{}")
                            put("state", "pending")
                            put("created", now - CaptureQueue.MAX_ENTRIES + i)
                        },
                    )
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }

        assertNotNull(CaptureQueue.appendReturningId(context, "sms", JSONObject("""{"body":"x"}"""), "owner-a"))

        SQLiteDatabase.openDatabase(dbPath.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery("SELECT COUNT(*) FROM entries WHERE state='pending'", null).use { cursor ->
                assertTrue(cursor.moveToFirst())
                assertEquals(CaptureQueue.MAX_ENTRIES + 1, cursor.getInt(0))
            }
        }
    }

    @Test
    fun mainActivityAndEveryLauncherAliasDisableDeepLinkingAndUseNormalTheme() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val packageManager = context.packageManager
        val manifest = File("src/main/AndroidManifest.xml").readText()
        val aliasNames = Regex("""<activity-alias\s+android:name="\.([A-Za-z0-9_]+)"""")
            .findAll(manifest)
            .map { "${context.packageName}.${it.groupValues[1]}" }
            .toList()
        assertTrue("expected launcher aliases, found ${aliasNames.size}", aliasNames.size > 1)

        // FlutterActivity reads meta-data from the launching component, and an
        // alias does not inherit its target's meta-data, so every exported
        // entry point must opt out or Flutter pushes intent.data to GoRouter
        // without MainActivity.sanitizeInternalRoute.
        val components = listOf(MainActivity::class.java.name) + aliasNames
        val infos = components.associateWith { name ->
            packageManager.getActivityInfo(
                ComponentName(context.packageName, name),
                PackageManager.GET_META_DATA or PackageManager.MATCH_DISABLED_COMPONENTS,
            )
        }
        val deepLinkingEnabled = infos.filterValues { info ->
            info.metaData?.getBoolean("flutter_deeplinking_enabled", true) ?: true
        }.keys
        assertTrue("Flutter deep linking enabled on $deepLinkingEnabled", deepLinkingEnabled.isEmpty())

        // Same inheritance gap: without NormalTheme the window keeps the
        // launch drawable as its background after the splash.
        val normalTheme = "io.flutter.embedding.android.NormalTheme"
        val mainTheme = infos.getValue(MainActivity::class.java.name).metaData?.getInt(normalTheme, 0) ?: 0
        assertTrue("MainActivity must declare $normalTheme", mainTheme != 0)
        val wrongTheme = infos.filterValues { (it.metaData?.getInt(normalTheme, 0) ?: 0) != mainTheme }.keys
        assertTrue("launch theme kept on $wrongTheme", wrongTheme.isEmpty())

        val activity = Robolectric.buildActivity(MainActivity::class.java).get()
        val shouldHandleDeeplinking = io.flutter.embedding.android.FlutterFragmentActivity::class.java
            .getDeclaredMethod("shouldHandleDeeplinking")
            .apply { isAccessible = true }
        assertFalse(shouldHandleDeeplinking.invoke(activity) as Boolean)
    }

    @Test
    fun staticP2P3AndroidGuardsHold() {
        val root = File("src/main/kotlin/com/joelpjoji/one/wallet")
        val mainActivity = File(root, "MainActivity.kt").readText()
        val notifReceiver = File(root, "NotificationReceiver.kt").readText()
        val widgetProvider = File(root, "WalletWidgetProvider.kt").readText()
        val widgetConfig = File(root, "WalletWidgetConfigActivity.kt").readText()

        // F-24: extractRoute gates host/fallback routing inside onewallet scheme check.
        assertTrue(mainActivity.contains("dataUri != null && dataUri.scheme == \"onewallet\""))

        // F-25: update notification ID moved outside capture range [4000, 103999].
        assertFalse(notifReceiver.contains("99999"))
        assertTrue(notifReceiver.contains("200001"))

        // F-30a: getAppIcon downscales to max 96px before PNG encoding.
        assertTrue(Regex("""val maxDim = 96\b""").containsMatchIn(mainActivity))

        // F-28a & F-28c: synced appearance palette read from HomeWidgetPlugin native_widgets_v2.
        assertTrue(widgetProvider.contains("outlineThickness"))
        assertTrue(widgetConfig.contains("native_widgets_v2"))
        assertFalse(widgetConfig.contains("flutter.wallet_widget_appearance"))
        assertTrue(widgetConfig.contains("findViewById<RadioButton>(checked) ?: return@setOnCheckedChangeListener"))
        assertTrue(widgetConfig.contains("selectedButton.tag as? String ?: return@setOnCheckedChangeListener"))

        // F-35 / TST-3: no catch in any main source may be empty or comment-only.
        val comments = Regex("""/\*[\s\S]*?\*/|//[^\n]*""")
        val silentCatches = File("src/main").walkTopDown()
            .filter { it.isFile && it.extension == "kt" }
            .flatMap { file ->
                val text = file.readText()
                Regex("""catch\s*\([^)]*\)\s*\{""").findAll(text).mapNotNull { match ->
                    val open = match.range.last + 1
                    val body = text.substring(open, text.indexOf('}', open))
                    if (comments.replace(body, "").isBlank()) {
                        "${file.name}:${text.substring(0, match.range.first).count { it == '\n' } + 1}"
                    } else {
                        null
                    }
                }
            }
            .toList()
        assertTrue("silent catches: $silentCatches", silentCatches.isEmpty())
    }
}
