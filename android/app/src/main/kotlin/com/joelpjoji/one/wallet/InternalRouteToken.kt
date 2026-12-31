package com.joelpjoji.one.wallet

import android.content.Context
import android.content.Intent
import java.security.MessageDigest
import java.security.SecureRandom

/**
 * Per-install secret that our own notification and widget PendingIntents carry.
 * MainActivity only honours `flutter_route` extras and `onewallet://` data from
 * intents that present it, so other apps cannot launch an exported alias with
 * a prefilled route such as `/add`.
 */
object InternalRouteToken {
    const val EXTRA_TOKEN = "com.joelpjoji.one.wallet.extra.ROUTE_TOKEN"
    private const val PREFS = "one_wallet_internal_route"
    private const val KEY = "token"

    @Volatile
    private var cached: String? = null

    fun get(context: Context): String {
        cached?.let { return it }
        synchronized(this) {
            cached?.let { return it }
            val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val stored = prefs.getString(KEY, null)
            val token = if (stored != null && stored.length >= 32) {
                stored
            } else {
                val bytes = ByteArray(32).also { SecureRandom().nextBytes(it) }
                val generated = bytes.joinToString("") { "%02x".format(it) }
                prefs.edit().putString(KEY, generated).commit()
                generated
            }
            cached = token
            return token
        }
    }

    fun attach(context: Context, intent: Intent): Intent = intent.putExtra(EXTRA_TOKEN, get(context))

    fun isTrusted(context: Context, intent: Intent?): Boolean {
        val presented = try {
            intent?.getStringExtra(EXTRA_TOKEN)
        } catch (error: Exception) {
            android.util.Log.w("1Wallet", "Unreadable route token: ${error.javaClass.simpleName}")
            null
        } ?: return false
        return MessageDigest.isEqual(presented.toByteArray(), get(context).toByteArray())
    }

    internal fun resetForTesting(context: Context) {
        synchronized(this) {
            cached = null
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().commit()
        }
    }
}
