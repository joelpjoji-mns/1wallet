package com.joelpjoji.one.wallet

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class CaptureNotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        if (context == null || intent == null) return
        if (intent.action != CaptureNotificationHelper.ACTION_DISMISS_CAPTURE) return

        val notificationId = intent.getIntExtra(CaptureNotificationHelper.EXTRA_NOTIFICATION_ID, -1)
        fun cancelAlert() {
            if (notificationId < 0) return
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.cancel(notificationId)
            } catch (error: Exception) {
                android.util.Log.w("1WalletCapture", "Failed to cancel capture notification: ${error.javaClass.simpleName}")
            }
        }

        val owner = intent.getStringExtra(CaptureNotificationHelper.EXTRA_OWNER)
        val entryId = intent.getStringExtra(CaptureNotificationHelper.EXTRA_ENTRY_ID)
        val candidateId = intent.getStringExtra(CaptureNotificationHelper.EXTRA_CANDIDATE_ID)
        if (owner.isNullOrBlank() || entryId.isNullOrBlank() || candidateId.isNullOrBlank()) {
            cancelAlert()
            return
        }

        val pending = goAsync()
        CaptureQueue.executor.execute {
            try {
                val dismissed = CaptureQueue.dismiss(context, owner, entryId, candidateId)
                // Only clear the alert once the dismissal is durable, so a failed
                // write leaves the button there to retry.
                cancelAlert()
                if (dismissed) {
                    MainActivity.notifyCaptureDismissed(owner, candidateId)
                }
            } catch (error: Exception) {
                android.util.Log.e("1WalletCapture", "Dismiss capture action failed", error)
            } finally {
                pending.finish()
            }
        }
    }
}
