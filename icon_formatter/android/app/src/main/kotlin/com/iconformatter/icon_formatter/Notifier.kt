package com.iconformatter.icon_formatter

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

/**
 * Notifications that outlive a batch: a finished, cancelled or failed batch, and a
 * pack that was updated in the background. The ongoing progress notification belongs
 * to ProcessingService (its own id and its own channel "processing").
 */
object Notifier {
    private const val CHANNEL = "results"
    private const val NOTIF_BATCH = 5105
    private const val NOTIF_PACK = 5106

    /** Final notification of a batch. [ok] is false when the batch stopped with an error. */
    fun batchDone(c: Context, ok: Boolean, cancelled: Boolean, done: Int, total: Int) {
        // short: the app name as the title, the result as the line under it
        val text = when {
            !ok -> AppText.get(c, R.string.notif_batch_failed)
            cancelled -> AppText.get(c, R.string.notif_batch_cancelled, done, total)
            else -> AppText.get(c, R.string.notif_batch_done, done)
        }
        post(c, NOTIF_BATCH, AppText.get(c, R.string.notif_app_title), text, builder = false)
    }

    /** A pack was updated in the background; the user applies it from the app. */
    fun packReady(c: Context) {
        post(c, NOTIF_PACK, AppText.get(c, R.string.notif_pack_ready_title), AppText.get(c, R.string.notif_pack_ready_text), builder = true)
    }

    @Suppress("DEPRECATION")
    private fun post(c: Context, id: Int, title: String, text: String?, builder: Boolean) {
        // Android 13+: without the permission the system drops the notification anyway
        if (Build.VERSION.SDK_INT >= 33 && c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val nm = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, AppText.get(c, R.string.notif_results_channel), NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        val open = PendingIntent.getActivity(
            c,
            id,
            Intent(c, MainActivity::class.java)
                .putExtra("openBuilder", builder)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL) else Notification.Builder(c)
        b.setSmallIcon(R.drawable.ic_stat_n)
            .setContentTitle(title)
            .setContentIntent(open)
            .setAutoCancel(true)
        if (text != null) b.setContentText(text)
        b.addAction(Notification.Action.Builder(0, AppText.get(c, R.string.notif_action_open), open).build())
        nm.notify(id, b.build())
    }
}
