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
 * Notifications that outlive a batch: finished, cancelled or failed batch,
 * background consistency findings, and a pack updated in the background
 * (calendar day or theme swap). Flat Nothing OS presentation: monochrome AMOLED
 * large icon, single red accent (#D71921), editorial subtext and group summary.
 */
object Notifier {
    private const val CHANNEL = "results"
    private const val NOTIF_SUMMARY = 5100
    private const val NOTIF_BATCH = 5105
    private const val NOTIF_PACK = 5106
    private const val NOTIF_CONSISTENCY = 5107
    const val GROUP_KEY = "com.n_studio.notif_group"

    /** Final notification of a batch. [ok] is false when the batch stopped with an error. */
    fun batchDone(
        c: Context,
        ok: Boolean,
        cancelled: Boolean,
        done: Int,
        total: Int,
        source: String = "studio",
        reviewCount: Int = 0,
        protectedCount: Int = 0,
        errorHint: String? = null,
    ) {
        val isBuilder = source == "builder"
        val title: String
        val body: String
        val artKind: NothingNotificationArt.Kind
        val subTag: String
        when {
            !ok -> {
                artKind = NothingNotificationArt.Kind.ERROR
                subTag = AppText.get(c, R.string.notif_sub_error)
                title = AppText.get(c, R.string.notif_batch_failed_title, done, total)
                val shortCause = errorHint
                    ?.replace('\n', ' ')
                    ?.trim()
                    ?.take(72)
                    .orEmpty()
                body = if (shortCause.isNotEmpty()) {
                    AppText.get(c, R.string.notif_batch_failed_body_cause, shortCause)
                } else {
                    AppText.get(c, R.string.notif_batch_failed_body)
                }
            }
            cancelled -> {
                artKind = NothingNotificationArt.Kind.PACK
                subTag = AppText.get(c, if (isBuilder) R.string.notif_sub_pack else R.string.notif_sub_studio)
                title = AppText.get(c, R.string.notif_batch_cancelled_title, done, total)
                body = AppText.get(c, R.string.notif_batch_cancelled_body)
            }
            else -> {
                artKind = if (isBuilder && reviewCount > 0) {
                    NothingNotificationArt.Kind.REVIEW
                } else {
                    NothingNotificationArt.Kind.PACK
                }
                subTag = AppText.get(
                    c,
                    when {
                        isBuilder && reviewCount > 0 -> R.string.notif_sub_review
                        isBuilder -> R.string.notif_sub_pack
                        else -> R.string.notif_sub_studio
                    },
                )
                title = if (isBuilder) {
                    AppText.get(c, R.string.notif_pack_updated_title, done)
                } else {
                    AppText.get(c, R.string.notif_studio_done_title, done)
                }
                body = when {
                    reviewCount > 0 && protectedCount > 0 ->
                        AppText.get(c, R.string.notif_batch_review_and_protected, reviewCount, protectedCount)
                    reviewCount > 0 ->
                        AppText.get(c, R.string.notif_batch_review_only, reviewCount)
                    protectedCount > 0 ->
                        AppText.get(c, R.string.notif_batch_protected_only, protectedCount)
                    else ->
                        AppText.get(c, R.string.notif_batch_ready_body)
                }
            }
        }
        val targetAction = when {
            isBuilder && ok && !cancelled && reviewCount > 0 -> "builder:review"
            isBuilder -> "builder"
            else -> "studio"
        }
        val actionLabel = AppText.get(
            c,
            when {
                targetAction == "builder:review" -> R.string.notif_action_review
                isBuilder -> R.string.notif_action_open_pack
                else -> R.string.notif_action_open_studio
            },
        )
        post(
            c = c,
            id = NOTIF_BATCH,
            title = title,
            text = body,
            subText = subTag,
            artKind = artKind,
            launchAction = targetAction,
            actionLabel = actionLabel,
        )
    }

    /** Background consistency scan completed with anomalies (> 0). Never posted for periodic checks or 0 findings. */
    fun consistencyReady(c: Context, count: Int) {
        if (count <= 0) {
            clearConsistency(c)
            return
        }
        val title = if (count == 1) {
            AppText.get(c, R.string.notif_consistency_title_one)
        } else {
            AppText.get(c, R.string.notif_consistency_title_many, count)
        }
        val body = AppText.get(c, R.string.notif_consistency_body)
        post(
            c = c,
            id = NOTIF_CONSISTENCY,
            title = title,
            text = body,
            subText = AppText.get(c, R.string.notif_sub_consistency),
            artKind = NothingNotificationArt.Kind.CONSISTENCY,
            launchAction = "builder:consistency",
            actionLabel = AppText.get(c, R.string.notif_action_review),
        )
    }

    fun clearConsistency(c: Context) {
        c.getSystemService(NotificationManager::class.java).cancel(NOTIF_CONSISTENCY)
        syncGroupSummary(c)
    }

    /** A pack was updated in the background (calendar day or theme swap); the user applies it from the app. */
    fun packReady(
        c: Context,
        kind: String = "generic",
        day: Int = 0,
        dark: Boolean = true,
    ) {
        val title = when {
            kind == "calendar" && day in 1..31 -> AppText.get(c, R.string.notif_pack_calendar_title, day)
            kind == "theme" -> AppText.get(
                c,
                if (dark) R.string.notif_pack_theme_dark_title else R.string.notif_pack_theme_light_title,
            )
            else -> AppText.get(c, R.string.notif_pack_ready_title)
        }
        val body = AppText.get(c, R.string.notif_pack_ready_body)
        post(
            c = c,
            id = NOTIF_PACK,
            title = title,
            text = body,
            subText = AppText.get(c, R.string.notif_sub_pack),
            artKind = NothingNotificationArt.Kind.PACK,
            launchAction = "builder",
            actionLabel = AppText.get(c, R.string.notif_action_open_pack),
        )
    }

    /** Keeps a clean group summary only when 2+ N-Studio notifications are active at once. */
    @Suppress("DEPRECATION")
    fun syncGroupSummary(c: Context) {
        if (Build.VERSION.SDK_INT < 23) return
        val nm = c.getSystemService(NotificationManager::class.java)
        val children = nm.activeNotifications.filter {
            it.id != NOTIF_SUMMARY && it.notification.group == GROUP_KEY
        }
        if (children.size < 2) {
            nm.cancel(NOTIF_SUMMARY)
            return
        }
        if (Build.VERSION.SDK_INT >= 33 && c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, AppText.get(c, R.string.notif_results_channel), NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        val open = PendingIntent.getActivity(
            c,
            NOTIF_SUMMARY,
            Intent(c, MainActivity::class.java)
                .putExtra("openBuilder", true)
                .putExtra("launchAction", "builder")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val inbox = Notification.InboxStyle()
        for (n in children.take(4)) {
            val t = n.notification.extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString()
            if (!t.isNullOrBlank()) inbox.addLine("· $t")
        }
        val summary = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL) else Notification.Builder(c)
        summary.setSmallIcon(R.drawable.ic_stat_n)
            .setColor(NothingNotificationArt.ACCENT_RED)
            .setContentTitle(AppText.get(c, R.string.notif_group_summary_title, children.size))
            .setContentText(AppText.get(c, R.string.notif_group_summary_body))
            .setSubText("N-STUDIO")
            .setStyle(inbox)
            .setContentIntent(open)
            .setGroup(GROUP_KEY)
            .setGroupSummary(true)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
        nm.notify(NOTIF_SUMMARY, summary.build())
    }

    @Suppress("DEPRECATION")
    private fun post(
        c: Context,
        id: Int,
        title: String,
        text: String?,
        subText: String,
        artKind: NothingNotificationArt.Kind,
        launchAction: String,
        actionLabel: String,
    ) {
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
                .putExtra("openBuilder", launchAction.startsWith("builder"))
                .putExtra("launchAction", launchAction)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL) else Notification.Builder(c)
        b.setSmallIcon(R.drawable.ic_stat_n)
            .setLargeIcon(NothingNotificationArt.largeIcon(artKind))
            .setColor(NothingNotificationArt.ACCENT_RED)
            .setSubText(subText)
            .setContentTitle(title)
            .setContentIntent(open)
            .setGroup(GROUP_KEY)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
        if (text != null) {
            b.setContentText(text)
            b.setStyle(Notification.BigTextStyle().bigText(text))
        }
        b.addAction(Notification.Action.Builder(0, actionLabel, open).build())
        nm.notify(id, b.build())
        syncGroupSummary(c)
    }
}
