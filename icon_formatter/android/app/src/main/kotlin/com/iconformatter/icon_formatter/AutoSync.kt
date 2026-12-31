package com.iconformatter.icon_formatter

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import java.util.zip.CRC32

/**
 * Light change detection for the icon pack (no root, no foreground service,
 * no frequent polling):
 *  - a persisted periodic JobScheduler job (6 h, flex 1 h, battery not low)
 *    that survives reboots and is deferred by Doze like any job;
 *  - an immediate one-shot job when the phone is unlocked (USER_PRESENT),
 *    registered while the app process is alive (Android 8+ does not deliver
 *    USER_PRESENT to manifest receivers);
 *  - PackageManager.getChangedPackages(sequence) to skip all work when no
 *    package changed; only changed launcher apps get their icon hashed.
 * Results (installed / removed / updated / icon changed) are stored as
 * "pending" and shown in the app; a silent notification is posted when
 * something changed.
 */
object AutoSync {
    private const val PREFS = "auto_sync"
    private const val JOB_PERIODIC = 5101
    private const val JOB_NOW = 5102
    const val JOB_THEME_URI = 4402
    private const val CHANNEL = "auto_sync"
    private const val NOTIF_ID = 5103
    private val themeSyncBusy = java.util.concurrent.atomic.AtomicBoolean(false)
    private val themeSyncPending = java.util.concurrent.atomic.AtomicBoolean(false)

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun isEnabled(c: Context) = prefs(c).getBoolean("enabled", false)

    /** Refresh of the calendar day in the pack (DevicePack.refreshCalendar): on unless turned off. */
    fun calendarDaily(c: Context) = prefs(c).getBoolean("calendarDaily", true)

    /** The job is wanted for the change check, or for the calendar day of a pack that has calendars. */
    fun wanted(c: Context) = isEnabled(c) || followTheme(c) || (calendarDaily(c) && prefs(c).getBoolean("calendarPack", false))

    /** Off by default: the pack swaps its day and night icons with the phone theme (DevicePack.refreshTheme). */
    fun followTheme(c: Context) = prefs(c).getBoolean("followTheme", false)

    fun setFollowTheme(c: Context, on: Boolean) {
        prefs(c).edit().putBoolean("followTheme", on).apply()
        if (wanted(c)) schedule(c) else cancelIfUnwanted(c)
        scheduleThemeTrigger(c)
    }

    /**
     * Watches Settings.Secure.ui_night_mode via AOSP JobInfo.TriggerContentUri
     * so theme swaps fire in the background shortly after a system dark/light
     * toggle without polling or keeping a foreground service alive.
     * Note: TriggerContentUri jobs are one-shot and re-armed inside AutoSyncJob.
     */
    fun scheduleThemeTrigger(c: Context) {
        val js = c.getSystemService(JobScheduler::class.java)
        if (!followTheme(c)) {
            js.cancel(JOB_THEME_URI)
            return
        }
        val uri = android.provider.Settings.Secure.getUriFor("ui_night_mode") ?: return
        val info = JobInfo.Builder(JOB_THEME_URI, ComponentName(c, AutoSyncJob::class.java))
            .addTriggerContentUri(JobInfo.TriggerContentUri(uri, JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS))
            .setTriggerContentUpdateDelay(0)
            .setTriggerContentMaxDelay(0)
            .build()
        runCatching { js.schedule(info) }
    }

    private fun cancelIfUnwanted(c: Context) {
        if (wanted(c)) return
        val js = c.getSystemService(JobScheduler::class.java)
        js.cancel(JOB_PERIODIC)
        js.cancel(JOB_NOW)
        js.cancel(JOB_THEME_URI)
    }

    fun setEnabled(c: Context, on: Boolean) {
        prefs(c).edit().putBoolean("enabled", on).apply()
        if (on) {
            schedule(c)
            if (!prefs(c).contains("snapshot")) check(c, notify = false, baseline = true)
        } else {
            cancelIfUnwanted(c)
        }
    }

    fun setCalendarDaily(c: Context, on: Boolean) {
        prefs(c).edit().putBoolean("calendarDaily", on).apply()
        if (on) schedule(c) else cancelIfUnwanted(c)
    }

    /** A pack with calendar days was built: the daily refresh needs the periodic job. */
    fun calendarPackBuilt(c: Context) {
        prefs(c).edit().putBoolean("calendarPack", true).apply()
        if (calendarDaily(c)) schedule(c)
    }

    /** Hour of day (0..23) from which the calendar day is refreshed; -1 = at every check. */
    fun calendarHour(c: Context) = prefs(c).getInt("calendarHour", -1)

    fun setCalendarHour(c: Context, hour: Int) {
        prefs(c).edit().putInt("calendarHour", hour.coerceIn(-1, 23)).apply()
    }

    /**
     * From the job: today's day into the pack, when that is wanted. With an hour
     * set it runs once per local day at the first check on/after that hour; a
     * day missed while the phone was off is applied at the next check.
     */
    fun refreshCalendarIfDue(c: Context) {
        if (!calendarDaily(c)) return
        val p = prefs(c)
        val now = java.util.Calendar.getInstance()
        val today = "${now.get(java.util.Calendar.YEAR)}-${now.get(java.util.Calendar.DAY_OF_YEAR)}"
        val hour = calendarHour(c)
        if (hour >= 0 && (now.get(java.util.Calendar.HOUR_OF_DAY) < hour || p.getString("lastCalendarDay", null) == today)) return
        try {
            val state = DevicePack.refreshCalendar(c)["state"]
            // no_shizuku / error: not stored, so the next check retries
            if (state == "updated" || state == "current") p.edit().putString("lastCalendarDay", today).apply()
            // the pack changed in the background: the user applies it from the app
            if (state == "updated") Notifier.packReady(c, kind = "calendar", day = now.get(java.util.Calendar.DAY_OF_MONTH))
        } catch (_: Throwable) {
        }
    }

    private fun readSystemDark(c: Context): Boolean {
        val secureMode = runCatching {
            android.provider.Settings.Secure.getInt(c.contentResolver, "ui_night_mode", 0)
        }.getOrDefault(0)
        return when (secureMode) {
            2 -> true
            1 -> false
            else -> (c.resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
                android.content.res.Configuration.UI_MODE_NIGHT_YES
        }
    }

    /**
     * From the job: the night flag of the phone decides the day look of the
     * pack. DevicePack.refreshTheme compares it with the look the installed
     * pack records, so a check without a change only reads the pack's metadata.
     * Coalesces rapid dark/light toggles so the final state always wins without
     * dropping a flip that happened while [DevicePack.refreshTheme] was running.
     */
    fun refreshThemeIfDue(c: Context) {
        if (!followTheme(c)) return
        val tCall = android.os.SystemClock.elapsedRealtime()
        themeSyncPending.set(true)
        if (!themeSyncBusy.compareAndSet(false, true)) {
            android.util.Log.i("NStudioTheme", "coalesce_queued t=$tCall")
            return
        }
        try {
            var guard = 0
            while (guard < 4 && followTheme(c) && themeSyncPending.compareAndSet(true, false)) {
                guard++
                val dark = readSystemDark(c)
                val tStart = android.os.SystemClock.elapsedRealtime()
                val res = DevicePack.refreshTheme(c, dark)
                val tDone = android.os.SystemClock.elapsedRealtime()
                android.util.Log.i(
                    "NStudioTheme",
                    "refresh_done pass=$guard dark=$dark state=${res["state"]} mode=${res["mode"]} elapsed_ms=${tDone - tStart}",
                )
                if (res["state"] == "updated") {
                    Notifier.packReady(c, kind = "theme", dark = dark)
                }
                // Short settle check so a fast light<->dark toggle during reselect is applied immediately.
                if (!followTheme(c)) break
                Thread.sleep(40)
                if (readSystemDark(c) != dark) {
                    android.util.Log.i("NStudioTheme", "coalesce_recheck dark_changed_after=${dark}")
                    themeSyncPending.set(true)
                }
            }
        } catch (_: Throwable) {
        } finally {
            themeSyncBusy.set(false)
            if (followTheme(c) && themeSyncPending.get()) {
                scheduleThemeTrigger(c)
            }
        }
    }

    /** Hours between two checks: 6, 12 or 24 (the calendar day needs a daily check at least). */
    fun intervalHours(c: Context) = prefs(c).getInt("intervalHours", 6).coerceIn(6, 24)

    fun onlyCharging(c: Context) = prefs(c).getBoolean("onlyCharging", false)

    fun setSchedule(c: Context, hours: Int, charging: Boolean) {
        prefs(c).edit().putInt("intervalHours", if (hours in listOf(6, 12, 24)) hours else 6).putBoolean("onlyCharging", charging).apply()
        if (wanted(c)) schedule(c)
    }

    fun schedule(c: Context) {
        val js = c.getSystemService(JobScheduler::class.java)
        val info = JobInfo.Builder(JOB_PERIODIC, ComponentName(c, AutoSyncJob::class.java))
            .setPeriodic(TimeUnit.HOURS.toMillis(intervalHours(c).toLong()), TimeUnit.HOURS.toMillis(1))
            .setPersisted(true)
            .setRequiresBatteryNotLow(true)
            .setRequiresCharging(onlyCharging(c))
            .build()
        js.schedule(info)
        scheduleThemeTrigger(c)
    }

    /** One-shot check as soon as the system allows it (after unlock). */
    fun scheduleNow(c: Context) {
        if (!wanted(c)) return
        val js = c.getSystemService(JobScheduler::class.java)
        js.schedule(
            JobInfo.Builder(JOB_NOW, ComponentName(c, AutoSyncJob::class.java))
                .setMinimumLatency(2_000)
                .setOverrideDeadline(60_000)
                .build()
        )
    }

    private var unlockReceiver: BroadcastReceiver? = null

    /** Unlock trigger, valid while the process is alive. */
    fun registerUnlock(c: Context) {
        if (unlockReceiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context, intent: Intent) = scheduleNow(ctx.applicationContext)
        }
        val f = IntentFilter(Intent.ACTION_USER_PRESENT)
        if (Build.VERSION.SDK_INT >= 33) c.applicationContext.registerReceiver(r, f, Context.RECEIVER_NOT_EXPORTED)
        else c.applicationContext.registerReceiver(r, f)
        unlockReceiver = r
    }

    private fun launcherApps(c: Context): Map<String, String> {
        val pm = c.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val infos = if (Build.VERSION.SDK_INT >= 33) pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
        else @Suppress("DEPRECATION") pm.queryIntentActivities(intent, 0)
        val out = LinkedHashMap<String, String>()
        for (ri in infos) {
            val ai = ri.activityInfo ?: continue
            if (ai.packageName == c.packageName) continue
            out["${ai.packageName}/${ai.name}"] = ri.loadLabel(pm).toString()
        }
        return out
    }

    private fun iconHash(c: Context, component: String): Long {
        return try {
            val (pkg, act) = component.split('/', limit = 2)
            val d = c.packageManager.getActivityIcon(ComponentName(pkg, act))
            val b = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
            d.setBounds(0, 0, 48, 48)
            d.draw(Canvas(b))
            val px = IntArray(48 * 48)
            b.getPixels(px, 0, 48, 0, 0, 48, 48)
            b.recycle()
            val crc = CRC32()
            for (v in px) crc.update(byteArrayOf((v shr 24).toByte(), (v shr 16).toByte(), (v shr 8).toByte(), v.toByte()))
            crc.value
        } catch (e: Exception) {
            0L
        }
    }

    /**
     * Compares the launcher apps with the stored snapshot. Returns the number
     * of new pending changes. [baseline] only stores the snapshot.
     */
    @Synchronized
    fun check(c: Context, notify: Boolean = true, baseline: Boolean = false): Int {
        val p = prefs(c)
        val pm = c.packageManager
        val lastSeq = p.getInt("sequence", 0)
        val changed: Set<String>? = if (Build.VERSION.SDK_INT >= 26 && p.contains("snapshot") && !baseline) {
            pm.getChangedPackages(lastSeq)?.let { ch ->
                p.edit().putInt("sequence", ch.sequenceNumber).apply()
                ch.packageNames.toSet()
            } ?: emptySet()
        } else null
        val now = System.currentTimeMillis()
        p.edit().putLong("lastCheck", now).apply()
        // nothing changed since the last check: no work at all
        if (changed != null && changed.isEmpty()) return 0

        val old = p.getString("snapshot", null)?.let { JSONObject(it) } ?: JSONObject()
        val apps = launcherApps(c)
        val snap = JSONObject()
        var pending = p.getString("pending", null)?.let { JSONArray(it) } ?: JSONArray()
        var added = 0
        val skip = ignored(c)
        val protectedPkgs = customPackages(c)
        fun push(component: String, label: String, kind: String) {
            if (baseline || component.substringBefore('/') in skip) return
            val pkg = component.substringBefore('/')
            val isProtected = pkg in protectedPkgs
            // latest change wins (e.g. uninstalled, then installed again)
            val keep = JSONArray()
            for (i in 0 until pending.length()) {
                val o = pending.getJSONObject(i)
                if (o.getString("component") == component && o.optString("change") == kind) return
                if (o.getString("component") != component) keep.put(o)
            }
            keep.put(
                JSONObject()
                    .put("component", component)
                    .put("label", label)
                    .put("change", kind)
                    .put("protected", isProtected)
                    .put("time", now),
            )
            pending = keep
            added++
        }
        for ((comp, label) in apps) {
            val pkg = comp.substringBefore('/')
            val prev = old.optJSONObject(comp)
            val needHash = prev == null || changed == null || pkg in changed
            val hash = if (needHash) iconHash(c, comp) else prev!!.optLong("hash")
            val version = try {
                val pi = pm.getPackageInfo(pkg, 0)
                if (Build.VERSION.SDK_INT >= 28) pi.longVersionCode else @Suppress("DEPRECATION") pi.versionCode.toLong()
            } catch (e: Exception) { 0L }
            snap.put(comp, JSONObject().put("hash", hash).put("version", version).put("label", label))
            when {
                prev == null -> push(comp, label, "installata")
                prev.optLong("hash") != hash -> push(comp, label, "icona modificata")
                prev.optLong("version") != version -> push(comp, label, "aggiornata")
            }
        }
        val it = old.keys()
        while (it.hasNext()) {
            val comp = it.next()
            if (!apps.containsKey(comp)) push(comp, old.getJSONObject(comp).optString("label"), "disinstallata")
        }
        if (Build.VERSION.SDK_INT >= 26 && changed == null) {
            pm.getChangedPackages(0)?.let { p.edit().putInt("sequence", it.sequenceNumber).apply() }
        }
        p.edit().putString("snapshot", snap.toString()).putString("pending", pending.toString()).apply()
        if (notify && added > 0) notifyChanges(c)
        return added
    }

    fun status(c: Context): Map<String, Any?> {
        val p = prefs(c)
        val pending = p.getString("pending", null)?.let { JSONArray(it) } ?: JSONArray()
        val protectedPkgs = customPackages(c)
        val list = ArrayList<Map<String, Any?>>()
        for (i in 0 until pending.length()) {
            val o = pending.getJSONObject(i)
            val comp = o.getString("component")
            val pkg = comp.substringBefore('/')
            list.add(
                mapOf(
                    "component" to comp,
                    "label" to o.optString("label"),
                    "change" to o.optString("change"),
                    "protected" to (o.optBoolean("protected", false) || pkg in protectedPkgs),
                    "time" to o.optLong("time"),
                ),
            )
        }
        val js = c.getSystemService(JobScheduler::class.java)
        return mapOf(
            "enabled" to isEnabled(c),
            // the notification permission itself (the onboarding row shows it)
            "notifications" to (Build.VERSION.SDK_INT < 24 || c.getSystemService(NotificationManager::class.java).areNotificationsEnabled()),
            "scheduled" to (js.getPendingJob(JOB_PERIODIC) != null),
            "lastCheck" to p.getLong("lastCheck", 0L),
            "pending" to list,
            "calendarDaily" to calendarDaily(c),
            "calendarHour" to calendarHour(c),
            "intervalHours" to intervalHours(c),
            "onlyCharging" to onlyCharging(c),
            "followTheme" to followTheme(c),
            "calendar" to DevicePack.calendarInfo(c),
            "ignored" to ignored(c).sorted(),
            "customPackages" to protectedPkgs.sorted(),
        )
    }

    fun clearPending(c: Context, components: List<String>?) {
        val p = prefs(c)
        if (components == null) {
            p.edit().remove("pending").apply()
        } else {
            val pending = p.getString("pending", null)?.let { JSONArray(it) } ?: JSONArray()
            val keep = JSONArray()
            for (i in 0 until pending.length()) if (pending.getJSONObject(i).getString("component") !in components) keep.put(pending.get(i))
            p.edit().putString("pending", keep.toString()).apply()
        }
        c.getSystemService(NotificationManager::class.java).cancel(NOTIF_ID)
    }

    /** Packages with user-customized icons: kept separate from ignored apps so updates can still be reported as protected without overwriting them. */
    fun customPackages(c: Context): Set<String> = prefs(c).getStringSet("customPackages", null)?.toSet() ?: emptySet()

    /** Replaces the local list of user-customized packages and updates pending tags. */
    fun setCustomPackages(c: Context, packages: List<String>) {
        val protectedPkgs = packages.filter { it.isNotBlank() }.toSet()
        val p = prefs(c)
        val pending = p.getString("pending", null)?.let { JSONArray(it) }
        val edit = p.edit().putStringSet("customPackages", protectedPkgs)
        if (pending != null) {
            for (i in 0 until pending.length()) {
                val o = pending.getJSONObject(i)
                val pkg = o.getString("component").substringBefore('/')
                o.put("protected", pkg in protectedPkgs)
            }
            edit.putString("pending", pending.toString())
        }
        edit.apply()
    }

    /** Packages left out of the change check: no pending entries and no notification for them. */
    fun ignored(c: Context): Set<String> = prefs(c).getStringSet("ignored", null)?.toSet() ?: emptySet()

    /** Replaces the ignored packages and drops their pending entries. */
    fun setIgnored(c: Context, packages: List<String>) {
        val skip = packages.toSet()
        prefs(c).edit().putStringSet("ignored", skip).apply()
        val pending = prefs(c).getString("pending", null)?.let { JSONArray(it) } ?: return
        val keep = JSONArray()
        for (i in 0 until pending.length()) {
            val o = pending.getJSONObject(i)
            if (o.getString("component").substringBefore('/') !in skip) keep.put(o)
        }
        prefs(c).edit().putString("pending", keep.toString()).apply()
    }

    fun pendingCount(c: Context): Int = prefs(c).getString("pending", null)?.let { JSONArray(it).length() } ?: 0

    fun cancelNotification(c: Context) {
        c.getSystemService(NotificationManager::class.java).cancel(NOTIF_ID)
        Notifier.syncGroupSummary(c)
    }

    const val ACTION_IGNORE_PENDING = "com.iconformatter.icon_formatter.AUTOSYNC_IGNORE_PENDING"

    private fun notifyChanges(c: Context) {
        if (Build.VERSION.SDK_INT >= 33 && c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val pending = prefs(c).getString("pending", null)?.let { JSONArray(it) } ?: JSONArray()
        val protectedPkgs = customPackages(c)
        val actionableLabels = ArrayList<String>()
        var protectedCount = 0
        for (i in 0 until pending.length()) {
            val o = pending.getJSONObject(i)
            if (o.optString("change") == "disinstallata") continue
            val pkg = o.optString("component").substringBefore('/')
            val isProt = o.optBoolean("protected", false) || pkg in protectedPkgs
            if (isProt) {
                protectedCount++
            } else {
                val label = o.optString("label").ifBlank { pkg }
                if (label.isNotBlank()) actionableLabels.add(label)
            }
        }
        // User decision: suppress notification when only protected custom apps changed.
        if (actionableLabels.isEmpty()) {
            cancelNotification(c)
            return
        }
        val nm = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, AppText.get(c, R.string.notif_channel), NotificationManager.IMPORTANCE_LOW))
        }
        val n = actionableLabels.size
        val title = if (n == 1) {
            AppText.get(c, R.string.notif_autosync_title_one)
        } else {
            AppText.get(c, R.string.notif_autosync_title_many, n)
        }
        val body = when {
            protectedCount == 0 -> AppText.get(c, R.string.notif_autosync_body_plain)
            protectedCount == 1 -> AppText.get(c, R.string.notif_autosync_body_protected_one)
            else -> AppText.get(c, R.string.notif_autosync_body_protected_many, protectedCount)
        }
        val open = PendingIntent.getActivity(
            c,
            NOTIF_ID,
            Intent(c, MainActivity::class.java)
                .putExtra("openBuilder", true)
                .putExtra("launchAction", "builder:autosync")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val ignore = PendingIntent.getBroadcast(
            c,
            NOTIF_ID + 1,
            Intent(c, AutoSyncActionReceiver::class.java).setAction(ACTION_IGNORE_PENDING),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) android.app.Notification.Builder(c, CHANNEL) else android.app.Notification.Builder(c)
        b.setSmallIcon(R.drawable.ic_stat_n)
            .setLargeIcon(NothingNotificationArt.largeIcon(NothingNotificationArt.Kind.AUTOSYNC))
            .setColor(NothingNotificationArt.ACCENT_RED)
            .setSubText(AppText.get(c, R.string.notif_sub_autosync))
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(open)
            .setGroup(Notifier.GROUP_KEY)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .addAction(android.app.Notification.Action.Builder(0, AppText.get(c, R.string.notif_action_review), open).build())
            .addAction(android.app.Notification.Action.Builder(0, AppText.get(c, R.string.notif_action_ignore), ignore).build())
        if (protectedCount == 0) {
            val inbox = android.app.Notification.InboxStyle()
            for (name in actionableLabels.take(4)) inbox.addLine("· $name")
            if (actionableLabels.size > 4) {
                inbox.setSummaryText(AppText.get(c, R.string.notif_autosync_more, actionableLabels.size - 4))
            }
            b.setStyle(inbox)
        } else {
            val previewNames = actionableLabels.take(4).joinToString(" · ")
            val more = if (actionableLabels.size > 4) {
                " (${AppText.get(c, R.string.notif_autosync_more, actionableLabels.size - 4)})"
            } else {
                ""
            }
            b.setStyle(android.app.Notification.BigTextStyle().bigText("$body\n$previewNames$more"))
        }
        nm.notify(NOTIF_ID, b.build())
        Notifier.syncGroupSummary(c)
    }
}

class AutoSyncActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == AutoSync.ACTION_IGNORE_PENDING) {
            AutoSync.clearPending(context, null)
            runCatching { WidgetStudio.updateAll(context) }
        }
    }
}

class AutoSyncJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val isThemeTrigger = params.jobId == AutoSync.JOB_THEME_URI
        Thread {
            try {
                if (isThemeTrigger) {
                    AutoSync.refreshThemeIfDue(applicationContext)
                    WidgetStudio.updateAll(applicationContext)
                } else {
                    if (AutoSync.isEnabled(applicationContext)) AutoSync.check(applicationContext)
                    AutoSync.refreshCalendarIfDue(applicationContext)
                    AutoSync.refreshThemeIfDue(applicationContext)
                    WidgetStudio.updateAll(applicationContext)
                }
            } finally {
                val shouldRearm = isThemeTrigger || AutoSync.followTheme(applicationContext)
                if (shouldRearm) {
                    AutoSync.scheduleThemeTrigger(applicationContext)
                }
                jobFinished(params, false)
            }
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters) = true
}

/** Reboot / app update: restore the schedule if automation is on. */
class AutoSyncBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (AutoSync.wanted(context)) AutoSync.schedule(context)
    }
}
