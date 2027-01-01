package com.joelpjoji.one.wallet

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

object CaptureQueue {
    internal const val MAX_ENTRIES = 2000
    internal const val PENDING_CEILING_FACTOR = 5
    internal const val HANDLED_RETENTION_MS = 30L * 24L * 60L * 60L * 1000L
    /** Handled rows keep no message text, only their state, for this long. */
    internal const val HANDLED_ENTRY_RETENTION_MS = 7L * 24L * 60L * 60L * 1000L
    /** What a handled row keeps instead of the raw message (PRIV-5). */
    internal const val SCRUBBED_PAYLOAD = "{}"
    internal const val NOTIFICATION_ID_BASE = 1_000_000
    private const val CREATE_NOTIFICATION_IDS =
        "CREATE TABLE IF NOT EXISTS capture_notifications (notification_id INTEGER PRIMARY KEY AUTOINCREMENT, entry_id TEXT NOT NULL UNIQUE, created INTEGER NOT NULL)"
    val executor = Executors.newSingleThreadExecutor()
    private var helper: Store? = null
    internal fun closeForTesting() {
        helper?.close()
        helper = null
    }
    @Synchronized private fun database(context: Context): SQLiteDatabase {
        if (helper == null) helper = Store(context.applicationContext)
        return helper!!.writableDatabase
    }
    private class Store(context: Context) : SQLiteOpenHelper(context, "capture_queue.db", null, 4) {
        override fun onConfigure(db: SQLiteDatabase) {
            super.onConfigure(db)
            db.enableWriteAheadLogging()
        }
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE configuration (singleton INTEGER PRIMARY KEY CHECK(singleton=1), owner TEXT, revision INTEGER NOT NULL DEFAULT 0, settings TEXT NOT NULL DEFAULT '{}')")
            db.execSQL("INSERT INTO configuration(singleton,owner) VALUES(1,NULL)")
            db.execSQL("CREATE TABLE entries (id TEXT PRIMARY KEY, source TEXT NOT NULL, owner TEXT, payload TEXT NOT NULL, state TEXT NOT NULL, error TEXT, created INTEGER NOT NULL)")
            db.execSQL("CREATE INDEX pending_owner ON entries(owner,source,state,created)")
            db.execSQL("CREATE TABLE dismissed_candidates (candidate_id TEXT PRIMARY KEY, owner TEXT NOT NULL, created INTEGER NOT NULL)")
            db.execSQL(CREATE_NOTIFICATION_IDS)
        }
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
            if (oldVersion == 1 && newVersion >= 2) {
                db.execSQL("ALTER TABLE configuration ADD COLUMN revision INTEGER NOT NULL DEFAULT 0")
                db.execSQL("ALTER TABLE configuration ADD COLUMN settings TEXT NOT NULL DEFAULT '{}'")
            } else if (oldVersion < 1) {
                throw IllegalStateException("Unsupported capture queue upgrade")
            }
            if (oldVersion < 3 && newVersion >= 3) {
                db.execSQL("CREATE TABLE IF NOT EXISTS dismissed_candidates (candidate_id TEXT PRIMARY KEY, owner TEXT NOT NULL, created INTEGER NOT NULL)")
            }
            if (oldVersion < 4 && newVersion >= 4) {
                db.execSQL(CREATE_NOTIFICATION_IDS)
            }
        }
    }
    fun owner(context: Context): String? =
        database(context).rawQuery("SELECT owner FROM configuration WHERE singleton=1", null).use {
            if (it.moveToFirst() && !it.isNull(0)) it.getString(0) else null
        }
    data class ProducerConfiguration(val owner: String, val revision: Long, val settings: JSONObject)
    fun configuration(context: Context): ProducerConfiguration? =
        database(context).rawQuery("SELECT owner,revision,settings FROM configuration WHERE singleton=1", null).use {
            if (!it.moveToFirst() || it.isNull(0)) null
            else {
                val parsedSettings = try {
                    JSONObject(it.getString(2))
                } catch (_: Exception) {
                    JSONObject()
                }
                ProducerConfiguration(it.getString(0), it.getLong(1), parsedSettings)
            }
        }
    fun words(
        settings: JSONObject,
        key: String,
        fallback: List<String>,
        lowercase: Boolean = true,
    ): List<String> {
        if (!settings.has(key)) return fallback
        return try {
            val values = settings.getJSONArray(key)
            val result = mutableListOf<String>()
            for (i in 0 until values.length()) {
                val value = values.get(i)
                if (value !is String) continue
                val trimmed = value.trim()
                if (trimmed.isEmpty()) continue
                result.add(if (lowercase) trimmed.lowercase(java.util.Locale.ROOT) else trimmed)
            }
            result
        } catch (error: Exception) {
            android.util.Log.w("1WalletCapture", "Invalid word list for $key: ${error.javaClass.simpleName}")
            fallback
        }
    }
    fun configure(context: Context, owner: String?, settings: String? = null) {
        val db = database(context)
        db.beginTransaction()
        try {
            db.rawQuery("SELECT owner,revision,settings FROM configuration WHERE singleton=1", null).use {
                check(it.moveToFirst())
                val oldOwner = if (it.isNull(0)) null else it.getString(0)
                val nextSettings = settings ?: it.getString(2)
                JSONObject(nextSettings)
                if (oldOwner == owner && nextSettings == it.getString(2)) {
                    db.setTransactionSuccessful()
                    return
                }
                db.update("configuration", ContentValues().apply {
                    put("owner", owner); put("settings", nextSettings)
                    put("revision", it.getLong(1) + 1)
                }, "singleton=1", null)
            }
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }
    fun append(context: Context, source: String, payload: JSONObject, expectedOwner: String, expectedRevision: Long? = null): Boolean =
        appendReturningId(context, source, payload, expectedOwner, expectedRevision) != null

    private fun sanitizeSurrogates(input: String): String {
        val out = StringBuilder(input.length)
        var i = 0
        while (i < input.length) {
            val ch = input[i]
            if (Character.isHighSurrogate(ch)) {
                if (i + 1 < input.length && Character.isLowSurrogate(input[i + 1])) {
                    out.append(ch).append(input[i + 1])
                    i += 2
                    continue
                }
                out.append('\uFFFD')
            } else if (Character.isLowSurrogate(ch)) {
                out.append('\uFFFD')
            } else {
                out.append(ch)
            }
            i++
        }
        return out.toString()
    }

    fun appendReturningId(context: Context, source: String, payload: JSONObject, expectedOwner: String, expectedRevision: Long? = null): String? {
        val db = database(context)
        db.beginTransaction()
        try {
            val configuration = configuration(context)
            if (configuration?.owner != expectedOwner ||
                (expectedRevision != null && configuration.revision != expectedRevision)) return null
            val id = UUID.randomUUID().toString()
            val storedPayload = JSONObject(sanitizeSurrogates(payload.toString()))
            if (!storedPayload.has("candidateId")) {
                storedPayload.put("candidateId", "cap_$id")
            }
            db.insertOrThrow("entries", null, ContentValues().apply {
                put("id", id); put("source", source)
                put("owner", expectedOwner); put("payload", storedPayload.toString())
                put("state", "pending"); put("created", System.currentTimeMillis())
            })
            pruneEntriesLocked(db)
            db.setTransactionSuccessful()
            return id
        } finally { db.endTransaction() }
    }

    /**
     * Collision-free alert id for a capture entry: a never-reused AUTOINCREMENT
     * row, so two live captures can never share (and overwrite) one alert.
     * The mapping outlives the entry so later cancels hit the same id.
     */
    fun notificationIdForEntry(context: Context, entryId: String): Int {
        val db = database(context)
        db.beginTransaction()
        try {
            val now = System.currentTimeMillis()
            db.delete("capture_notifications", "created < ?", arrayOf((now - HANDLED_RETENTION_MS).toString()))
            db.insertWithOnConflict("capture_notifications", null, ContentValues().apply {
                put("entry_id", entryId); put("created", now)
            }, SQLiteDatabase.CONFLICT_IGNORE)
            val id = checkNotNull(existingNotificationIdForEntry(context, entryId))
            db.setTransactionSuccessful()
            return id
        } finally { db.endTransaction() }
    }

    fun existingNotificationIdForEntry(context: Context, entryId: String): Int? =
        database(context).rawQuery(
            "SELECT notification_id FROM capture_notifications WHERE entry_id=?",
            arrayOf(entryId),
        ).use { if (it.moveToFirst()) NOTIFICATION_ID_BASE + it.getInt(0) else null }

    /** Drops dismissed/quarantined rows past retention; pending and unassigned rows are kept. */
    private fun pruneHandledLocked(db: SQLiteDatabase) {
        val cutoff = System.currentTimeMillis() - HANDLED_ENTRY_RETENTION_MS
        db.delete(
            "entries",
            "state NOT IN ('pending','unassigned') AND created < ?",
            arrayOf(cutoff.toString()),
        )
        // Rows written before raw bodies were scrubbed on dismissal.
        db.update(
            "entries",
            ContentValues().apply { put("payload", SCRUBBED_PAYLOAD) },
            "state NOT IN ('pending','unassigned') AND payload != ?",
            arrayOf(SCRUBBED_PAYLOAD),
        )
    }

    private fun pruneEntriesLocked(db: SQLiteDatabase) {
        pruneHandledLocked(db)
        val total = db.rawQuery("SELECT COUNT(*) FROM entries", null).use {
            if (it.moveToFirst()) it.getInt(0) else 0
        }
        var excess = total - MAX_ENTRIES
        if (excess <= 0) return
        val nonPendingIds = mutableListOf<String>()
        db.rawQuery(
            "SELECT id FROM entries WHERE state NOT IN ('pending','unassigned') ORDER BY created ASC, id ASC LIMIT ?",
            arrayOf(excess.toString()),
        ).use { cursor ->
            while (cursor.moveToNext()) nonPendingIds.add(cursor.getString(0))
        }
        for (oldId in nonPendingIds) {
            db.delete("entries", "id=?", arrayOf(oldId))
        }
        excess -= nonPendingIds.size
        // Unread captures are not evicted at the soft cap: dropping one loses
        // a transaction silently. Only a runaway queue is trimmed.
        excess -= MAX_ENTRIES * (PENDING_CEILING_FACTOR - 1)
        if (excess <= 0) return
        android.util.Log.w("1WalletCapture", "Capture queue full; dropping $excess oldest entries")
        val oldestIds = mutableListOf<String>()
        db.rawQuery(
            "SELECT id FROM entries ORDER BY created ASC, id ASC LIMIT ?",
            arrayOf(excess.toString()),
        ).use { cursor ->
            while (cursor.moveToNext()) oldestIds.add(cursor.getString(0))
        }
        for (oldId in oldestIds) {
            db.delete("entries", "id=?", arrayOf(oldId))
        }
    }

    fun dismiss(context: Context, owner: String, entryId: String, candidateId: String): Boolean {
        val db = database(context)
        db.beginTransaction()
        try {
            val currentOwner = this.owner(context)
            if (currentOwner != owner) return false
            db.update("entries", ContentValues().apply {
                put("state", "dismissed"); put("payload", SCRUBBED_PAYLOAD)
            }, "owner=? AND id=? AND state='pending'", arrayOf(owner, entryId))
            pruneHandledLocked(db)
            val cutoff = System.currentTimeMillis() - 30L * 24L * 60L * 60L * 1000L
            db.delete("dismissed_candidates", "created < ?", arrayOf(cutoff.toString()))
            db.insertWithOnConflict("dismissed_candidates", null, ContentValues().apply {
                put("candidate_id", candidateId)
                put("owner", owner)
                put("created", System.currentTimeMillis())
            }, SQLiteDatabase.CONFLICT_REPLACE)
            db.setTransactionSuccessful()
            return true
        } finally { db.endTransaction() }
    }

    fun pendingDismissals(context: Context, owner: String): List<String> =
        database(context).rawQuery(
            "SELECT candidate_id FROM dismissed_candidates WHERE owner=? ORDER BY created,candidate_id LIMIT 100",
            arrayOf(owner)
        ).use { cursor ->
            val result = mutableListOf<String>()
            while (cursor.moveToNext()) result.add(cursor.getString(0))
            result
        }

    fun acknowledgeDismissals(context: Context, owner: String, candidateIds: List<String>) {
        if (candidateIds.isEmpty()) return
        val db = database(context)
        db.beginTransaction()
        try {
            for (candidateId in candidateIds) {
                db.delete("dismissed_candidates", "owner=? AND candidate_id=?", arrayOf(owner, candidateId))
            }
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }
    fun migrate(context: Context) {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        for (source in listOf("sms", "notification")) {
            val key = "flutter.one_wallet_flutter.${source}_spool"
            val raw = prefs.getString(key, null) ?: continue
            val db = database(context)
            db.beginTransaction()
            try {
                val items = try { JSONArray(raw) } catch (_: org.json.JSONException) { JSONArray().put(raw) }
                for (i in 0 until items.length()) {
                    val payload = items.get(i).toString()
                    val id = MessageDigest.getInstance("SHA-256")
                        .digest("$source:$i:$payload".toByteArray()).joinToString("") { "%02x".format(it) }
                    db.insertWithOnConflict("entries", null, ContentValues().apply {
                        put("id", "legacy-$id"); put("source", source); putNull("owner")
                        put("payload", payload); put("state", "unassigned")
                        put("created", System.currentTimeMillis() + i)
                    }, SQLiteDatabase.CONFLICT_IGNORE)
                }
                db.setTransactionSuccessful()
            } finally { db.endTransaction() }
            if (!prefs.edit().remove(key).commit()) throw IllegalStateException("Legacy spool migration acknowledgment failed")
        }
    }
    fun pending(context: Context, source: String, owner: String): List<Map<String, String>> {
        migrate(context)
        return database(context).rawQuery(
            "SELECT id,payload FROM entries WHERE owner=? AND source=? AND state='pending' ORDER BY created,id LIMIT 100",
            arrayOf(owner, source)
        ).use { cursor ->
            val result = mutableListOf<Map<String, String>>()
            while (cursor.moveToNext()) result.add(mapOf("id" to cursor.getString(0), "payload" to cursor.getString(1)))
            result
        }
    }
    fun acknowledge(context: Context, owner: String, ids: List<String>) {
        val db = database(context)
        db.beginTransaction()
        try {
            for (id in ids) db.delete("entries", "owner=? AND id=? AND state='pending'", arrayOf(owner,id))
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }
    fun quarantine(context: Context, owner: String, id: String, reason: String) {
        database(context).update("entries", ContentValues().apply {
            put("state", "quarantine"); put("error", reason.take(512)); put("payload", SCRUBBED_PAYLOAD)
        }, "owner=? AND id=?", arrayOf(owner,id))
    }
    fun unassigned(context: Context): Int {
        migrate(context)
        return database(context).rawQuery("SELECT COUNT(*) FROM entries WHERE state='unassigned'", null)
            .use { it.moveToFirst(); it.getInt(0) }
    }
    fun quarantined(context: Context, owner: String): Int =
        database(context).rawQuery("SELECT COUNT(*) FROM entries WHERE owner=? AND state='quarantine'", arrayOf(owner))
            .use { it.moveToFirst(); it.getInt(0) }
    fun assignLegacy(context: Context, owner: String) {
        val db = database(context)
        db.beginTransaction()
        try {
            if (this.owner(context) != owner) throw IllegalStateException("Capture owner changed")
            db.update("entries", ContentValues().apply {
                put("owner", owner); put("state", "pending")
            }, "state='unassigned' AND owner IS NULL", null)
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }
    fun purge(context: Context, owner: String) {
        val db = database(context)
        db.beginTransaction()
        try {
            db.delete("entries", "owner=?", arrayOf(owner))
            db.delete("dismissed_candidates", "owner=?", arrayOf(owner))
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }
}
