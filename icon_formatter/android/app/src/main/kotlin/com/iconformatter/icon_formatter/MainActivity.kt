package com.iconformatter.icon_formatter

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.drawable.AdaptiveIconDrawable
import android.graphics.drawable.AnimatedVectorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.VectorDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.DisplayMetrics
import android.util.LruCache
import android.widget.Toast
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "icon_formatter/native"
    private val executor = Executors.newFixedThreadPool(2)
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val iconMemCache = object : LruCache<String, ByteArray>(24 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }
    private val main = Handler(Looper.getMainLooper())
    private var pendingTree: MethodChannel.Result? = null
    private val reqTree = 4711
    private var pendingSharedTree: MethodChannel.Result? = null
    private val reqSharedTree = 4714
    private var pendingCreate: MethodChannel.Result? = null
    private var pendingCreateBytes: ByteArray? = null
    private val reqCreate = 4713
    // the .nip file of the last ACTION_VIEW intent, until Dart takes it
    private var pendingOpenUri: Uri? = null
    private var channelRef: MethodChannel? = null
    private val extraShortcut = "shortcutAction"

    /** Display mode last written to the window (0 = no preference). */
    private var requestedMode = 0

    // phones that pick the refresh rate per app keeps an app
    // that asks for nothing at its middle rate: 90 Hz on the test phone,
    // while the panel can do 120. A frame rate voted from a view is clamped
    // the same way; a window naming the display mode it wants is honoured.
    // Asked while the app is on screen and released when it leaves. With no
    // frames to draw the phone still lowers the rate where its panel can.
    override fun onStart() {
        super.onStart()
        isForeground = true
        requestDisplayMode(fastestMode())
        // a key event (hardware keyboard, adb) leaves touch mode and Android
        // then rings the focused FlutterView with its default focus highlight:
        // a green frame around the whole app. Flutter draws its own focus.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            findViewById<android.view.View>(FLUTTER_VIEW_ID)?.defaultFocusHighlightEnabled = false
        }
    }

    override fun onStop() {
        isForeground = false
        requestDisplayMode(0)
        super.onStop()
    }

    companion object {
        @Volatile
        var isForeground: Boolean = false
    }

    /** The fastest mode at the current resolution (a different resolution would be a resolution change). */
    @Suppress("DEPRECATION")
    private fun fastestMode(): Int {
        val display = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else windowManager.defaultDisplay) ?: return 0
        val current = display.mode
        return display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxByOrNull { it.refreshRate }?.modeId ?: 0
    }

    private fun requestDisplayMode(modeId: Int) {
        if (modeId == requestedMode) return
        requestedMode = modeId
        runCatching {
            val attrs = window.attributes
            attrs.preferredDisplayModeId = modeId
            window.attributes = attrs
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        DevicePack.appCtx = applicationContext
        super.configureFlutterEngine(flutterEngine)
        AutoSync.registerUnlock(applicationContext)
        if (AutoSync.followTheme(applicationContext)) {
            AutoSync.scheduleThemeTrigger(applicationContext)
        }
        handleShortcut(intent, finishWhenDone = true)
        captureOpened(intent)
        // ask Shizuku permission once when Shizuku is running and it is missing
        rikka.shizuku.Shizuku.addBinderReceivedListenerSticky(shizukuBinder)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channelRef = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "listApps" -> background(result) { listApps(call.argument<Boolean>("includeSystem") ?: true) }
                "getIcons" -> ioScope.launch {
                    try {
                        val v = getIconsAsync(call)
                        withContext(Dispatchers.Main) { result.success(v) }
                    } catch (e: Exception) {
                        withContext(Dispatchers.Main) { result.error("native_error", e.message ?: e.toString(), null) }
                    }
                }
                "setLanguage" -> {
                    AppText.setLanguage(applicationContext, call.argument<String>("code") ?: "")
                    result.success(true)
                }
                "appCatalog" -> ioScope.launch {
                    try {
                        val dir = call.argument<String>("dir")
                        if (dir.isNullOrEmpty()) {
                            withContext(Dispatchers.Main) { result.error("INVALID_ARG", "Missing dir", null) }
                            return@launch
                        }
                        val size = (call.argument<Int>("size") ?: 512).coerceIn(48, 1024)
                        val v = appCatalogAsync(dir, size)
                        withContext(Dispatchers.Main) { result.success(v) }
                    } catch (e: Exception) {
                        withContext(Dispatchers.Main) { result.error("native_error", e.message ?: e.toString(), null) }
                    }
                }
                "pickTree" -> pickTree(result)
                "writeDirToTree" -> background(result) {
                    val treeUri = call.argument<String>("treeUri")
                        ?: throw IllegalArgumentException("Missing treeUri")
                    val srcDir = call.argument<String>("srcDir")
                        ?: throw IllegalArgumentException("Missing srcDir")
                    SafTreeIo.writeDirToTree(this, treeUri, srcDir, call.argument<String>("subfolder"))
                }
                "copyTreeToDir" -> background(result) {
                    val treeUri = call.argument<String>("treeUri")
                        ?: throw IllegalArgumentException("Missing treeUri")
                    val destDir = call.argument<String>("destDir")
                        ?: throw IllegalArgumentException("Missing destDir")
                    SafTreeIo.copyTreeToDir(this, treeUri, destDir)
                }
                "autoSyncStatus" -> background(result) { AutoSync.status(applicationContext) }
                "autoSyncSetEnabled" -> {
                    val on = call.argument<Boolean>("enabled") ?: false
                    if (on && Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                    ) {
                        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 4712)
                    }
                    background(result) { AutoSync.setEnabled(applicationContext, on); AutoSync.status(applicationContext) }
                }
                "autoSyncCheckNow" -> background(result) {
                    AutoSync.check(applicationContext, notify = false)
                    WidgetStudio.updateAll(applicationContext)
                    AutoSync.status(applicationContext)
                }
                "followThemeSet" -> background(result) {
                    AutoSync.setFollowTheme(applicationContext, call.argument<Boolean>("enabled") ?: false)
                    AutoSync.status(applicationContext)
                }
                "calendarDailySet" -> background(result) {
                    AutoSync.setCalendarDaily(applicationContext, call.argument<Boolean>("enabled") ?: true)
                    AutoSync.status(applicationContext)
                }
                "calendarHourSet" -> background(result) {
                    AutoSync.setCalendarHour(applicationContext, call.argument<Int>("hour") ?: -1)
                    AutoSync.status(applicationContext)
                }
                "autoSyncScheduleSet" -> background(result) {
                    AutoSync.setSchedule(applicationContext, call.argument<Int>("hours") ?: 6, call.argument<Boolean>("charging") ?: false)
                    AutoSync.status(applicationContext)
                }
                "calendarRefreshNow" -> background(result) { DevicePack.refreshCalendar(applicationContext) }
                "autoSyncClear" -> background(result) {
                    AutoSync.clearPending(applicationContext, call.argument<List<String>>("components"))
                    WidgetStudio.updateAll(applicationContext)
                    true
                }
                "autoSyncClearNotification" -> {
                    AutoSync.cancelNotification(applicationContext)
                    result.success(true)
                }
                "notifyConsistency" -> {
                    val count = call.argument<Int>("count") ?: 0
                    if (!isForeground && count > 0) {
                        Notifier.consistencyReady(applicationContext, count)
                        result.success(true)
                    } else {
                        if (count <= 0) Notifier.clearConsistency(applicationContext)
                        result.success(false)
                    }
                }
                "clearConsistencyNotification" -> {
                    Notifier.clearConsistency(applicationContext)
                    result.success(true)
                }
                "devicePackRefreshTheme" -> background(result) {
                    val dark = call.argument<Boolean>("dark") ?: true
                    DevicePack.refreshTheme(applicationContext, dark)
                }
                "requestNotificationPermission" -> {
                    val granted = Build.VERSION.SDK_INT < 33 ||
                        checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                    if (!granted && Build.VERSION.SDK_INT >= 33) {
                        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 4713)
                    }
                    result.success(granted)
                }
                "widgetState" -> background(result) { WidgetStudio.state(applicationContext) }
                "widgetSaveConfig" -> background(result) {
                    WidgetStudio.saveConfig(
                        applicationContext,
                        call.argument<List<Map<String, String>>>("apps") ?: emptyList(),
                        call.argument<List<ByteArray?>>("icons") ?: emptyList(),
                        call.argument<Int>("matched") ?: 0,
                        call.argument<Int>("total") ?: 0,
                    )
                    WidgetStudio.state(applicationContext)
                }
                "widgetPinSupported" -> result.success(WidgetStudio.supported(applicationContext))
                "widgetPin" -> background(result) { WidgetStudio.pin(applicationContext, call.argument<String>("kind") ?: "status") }
                "cwSave" -> background(result) {
                    CustomWidget.save(
                        applicationContext,
                        call.argument<String>("json") ?: "",
                        call.argument<Map<String, ByteArray>>("assets") ?: emptyMap(),
                    )
                    null
                }
                "cwDelete" -> background(result) {
                    CustomWidget.delete(applicationContext, call.argument<String>("id") ?: "")
                    null
                }
                "cwPin" -> background(result) { CustomWidget.pin(applicationContext, call.argument<String>("id") ?: "") }
                "takeLaunchAction" -> {
                    val action = intent?.getStringExtra("launchAction")
                        ?: if (intent?.getBooleanExtra("openBuilder", false) == true) "builder" else null
                    intent?.removeExtra("launchAction")
                    intent?.removeExtra("openBuilder")
                    result.success(action)
                }
                "openHomeSettings" -> {
                    // launcher settings (icon pack choice lives there on most launchers)
                    val i = Intent(android.provider.Settings.ACTION_HOME_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    result.success(try { startActivity(i); true } catch (e: Exception) { false })
                }
                "getDefaultLauncher" -> background(result) {
                    val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                    val ri = packageManager.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)
                    val pkg = ri?.activityInfo?.packageName
                    val label = ri?.loadLabel(packageManager)?.toString()
                    if (pkg == null) null else mapOf("package" to pkg, "label" to (label ?: pkg))
                }
                "savePngToPictures" -> background(result) {
                    val name = call.argument<String>("name") ?: "nstudio_icon.png"
                    val bytes = call.argument<ByteArray>("bytes") ?: return@background null
                    savePngToPictures(name, bytes)
                }
                "loadImageDownscaled" -> background(result) {
                    val path = call.argument<String>("path") ?: return@background null
                    val maxDim = (call.argument<Int>("maxDim") ?: 1024).coerceIn(128, 2048)
                    loadImageDownscaled(path, maxDim)
                }
                "shizukuState" -> result.success(DevicePack.shizukuState(applicationContext))
                "shizukuRequest" -> result.success(DevicePack.requestShizukuIfNeeded(force = true))
                "openShizuku" -> result.success(DevicePack.openShizuku(this))
                "devicePackInfo" -> background(result) {
                    // state first: it may reset the launcher selection when the
                    // pack was removed, and the selector below must show that
                    val state = DevicePack.state(applicationContext)
                    state + mapOf(
                        "shizuku" to DevicePack.shizukuState(applicationContext),
                        "launcher" to DevicePack.launcherInstalled(applicationContext),
                        "installed" to (DevicePack.installedVersion(applicationContext) != null),
                        "version" to DevicePack.installedVersionName(applicationContext),
                        "package" to DevicePack.PACKAGE,
                        "selector" to try { DevicePack.currentSelector() } catch (_: Exception) { null },
                        "sharedKeyActive" to (SharedPackStore.getTreeUri(applicationContext) != null),
                        "signerMismatch" to DevicePack.signerMismatch(applicationContext),
                    )
                }
                "activeIconPack" -> background(result) {
                    ActivePack.invalidate()
                    ActivePack.current(applicationContext)?.let { mapOf("package" to it, "label" to ActivePack.label(applicationContext, it)) }
                }
                "buildFlavor" -> result.success(
                    mapOf(
                        "isGithubEdition" to BuildConfig.IS_GITHUB_EDITION,
                        "isGithubBuild" to BuildConfig.IS_GITHUB_BUILD,
                        "isProUnlockedByDefault" to BuildConfig.IS_PRO_UNLOCKED_BY_DEFAULT,
                        "isBetaBuild" to BuildConfig.IS_BETA_BUILD,
                        "flavor" to BuildConfig.FLAVOR,
                    )
                )
                "devicePackCleanup" -> background(result) { DevicePack.cleanupResidual(applicationContext) }
                "devicePackBuild" -> background(result) {
                    val packDir = call.argument<String>("packDir")
                        ?: throw IllegalArgumentException("Missing packDir")
                    val built = DevicePack.build(
                        applicationContext,
                        packDir,
                        call.argument<String>("name") ?: "N-Studio Pack",
                        call.argument<String>("accent") ?: "#BA4CD4",
                        call.argument<Map<String, Any?>>("meta") ?: emptyMap(),
                        lightDark = call.argument<Boolean>("lightDark") ?: false,
                    )
                    mapOf("apk" to built.apk.absolutePath, "count" to built.count, "version" to built.versionName)
                }
                "devicePackInstall" -> background(result) {
                    val apkPath = call.argument<String>("apk")
                        ?: throw IllegalArgumentException("Missing apk")
                    val apk = File(apkPath)
                    if (call.argument<Boolean>("shizuku") == true) {
                        DevicePack.installShizuku(applicationContext, apk)
                    } else {
                        DevicePack.installSession(this, apk); "pending"
                    }
                }
                "devicePackApply" -> background(result) { DevicePack.apply(this) }
                "devicePackSource" -> background(result) { DevicePack.installedSource(applicationContext) }
                "devicePackArchiveInfo" -> background(result) {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("Missing path")
                    DevicePack.archiveInfo(applicationContext, path)
                }
                "devicePackUninstall" -> background(result) { DevicePack.uninstallShizuku(applicationContext); true }
                "devicePackRestore" -> background(result) { DevicePack.restore(applicationContext) }
                "sharedPackFolderGet" -> background(result) { SharedPackStore.info(applicationContext) }
                "sharedPackFolderPick" -> pickSharedTree(result)
                "sharedPackFolderClear" -> background(result) { SharedPackStore.clearTreeUri(applicationContext); true }
                "sharedPackWrite" -> background(result) {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("Missing path")
                    SharedPackStore.writePack(applicationContext, path)
                }
                "sharedPackRead" -> background(result) { SharedPackStore.readPackToTemp(applicationContext) }
                "takeSharedImages" -> {
                    val uris = sharedUris(intent)
                    // handled once: a later call, or a recreated activity, gets nothing
                    if (uris.isNotEmpty()) intent?.action = Intent.ACTION_MAIN
                    background(result) { ShareIntake.copyToCache(applicationContext, uris) }
                }
                "autoSyncIgnoredSet" -> background(result) {
                    AutoSync.setIgnored(applicationContext, call.argument<List<String>>("packages") ?: emptyList())
                    AutoSync.status(applicationContext)
                }
                "autoSyncCustomSet" -> background(result) {
                    AutoSync.setCustomPackages(applicationContext, call.argument<List<String>>("packages") ?: emptyList())
                    AutoSync.status(applicationContext)
                }
                "processingStart" -> result.success(
                    ProcessingService.start(
                        applicationContext,
                        call.argument<Int>("total") ?: 0,
                        call.argument<String>("source") ?: "studio",
                    ),
                )
                "processingProgress" -> {
                    ProcessingService.update(
                        applicationContext,
                        call.argument<Int>("done") ?: 0,
                        call.argument<Int>("total") ?: 0,
                        call.argument<String>("source") ?: "studio",
                    )
                    // true when the user tapped Cancel on the notification
                    result.success(ProcessingService.takeCancelRequested())
                }
                "processingStop" -> {
                    ProcessingService.stop(applicationContext)
                    result.success(null)
                }
                "processingDone" -> {
                    ProcessingService.stop(applicationContext)
                    Notifier.batchDone(
                        applicationContext,
                        call.argument<Boolean>("ok") ?: true,
                        call.argument<Boolean>("cancelled") ?: false,
                        call.argument<Int>("done") ?: 0,
                        call.argument<Int>("total") ?: 0,
                        call.argument<String>("source") ?: "studio",
                        call.argument<Int>("reviewCount") ?: 0,
                        call.argument<Int>("protectedCount") ?: 0,
                        call.argument<String>("errorHint"),
                    )
                    result.success(true)
                }
                "takeOpenedFile" -> {
                    val uri = pendingOpenUri
                    pendingOpenUri = null
                    background(result) {
                        // a file that cannot be read is an error, not "nothing opened"
                        uri?.let { ShareIntake.copyFileToCache(applicationContext, it, "nip") ?: error("unreadable project") }
                    }
                }
                "createDocument" -> createDocument(
                    result,
                    call.argument<String>("name") ?: "project.nip",
                    call.argument<String>("mime") ?: "application/octet-stream",
                    call.argument<ByteArray>("bytes") ?: ByteArray(0),
                )
                "openLauncherPicker" -> result.success(DevicePack.openPicker(this))
                "geminiKeyStatus" -> result.success(GeminiKeyStore.hasKey(applicationContext))
                "geminiKeySave" -> background(result) { GeminiKeyStore.save(applicationContext, call.argument<String>("key") ?: "") }
                "geminiKeyLoad" -> background(result) { GeminiKeyStore.load(applicationContext) }
                "geminiKeyRemove" -> background(result) { GeminiKeyStore.remove(applicationContext); true }
                "setWallpaper" -> background(result) { WallpaperSetter.set(applicationContext, call.argument<ByteArray>("bytes"), call.argument<String>("target") ?: "home") }
                else -> result.notImplemented()
            }
        }
    }

    private val shizukuBinder = rikka.shizuku.Shizuku.OnBinderReceivedListener {
        main.post { DevicePack.requestShizukuIfNeeded() }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShortcut(intent, finishWhenDone = false)
        if (captureOpened(intent)) {
            // the app is already running: Dart takes the file now, not only on the next resume
            channelRef?.invokeMethod("openedFile", null)
        }
        val action = intent.getStringExtra("launchAction")
            ?: if (intent.getBooleanExtra("openBuilder", false)) "builder" else null
        if (action != null) {
            intent.removeExtra("launchAction")
            intent.removeExtra("openBuilder")
            channelRef?.invokeMethod("launchAction", action)
        }
    }

    /**
     * Keeps the file of an ACTION_VIEW intent (a .nip project opened from another app) for
     * [takeOpenedFile] and turns the intent into a plain launch, so it is taken once.
     * Returns true when a file was captured.
     */
    private fun captureOpened(i: Intent?): Boolean {
        if (i == null || i.action != Intent.ACTION_VIEW) return false
        val uri = i.data ?: return false
        pendingOpenUri = uri
        i.action = Intent.ACTION_MAIN
        return true
    }

    /** Saves [bytes] to a document the user picks (SAF create). Result: the chosen uri, or null when cancelled. */
    private fun createDocument(result: MethodChannel.Result, name: String, mime: String, bytes: ByteArray) {
        if (pendingCreate != null) {
            result.error("busy", "save dialog already open", null)
            return
        }
        pendingCreate = result
        pendingCreateBytes = bytes
        // no sniffing of the bytes (a zip signature would add .zip to the name)
        val i = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mime)
            .putExtra(Intent.EXTRA_TITLE, name)
        startActivityForResult(i, reqCreate)
    }

    /** Image URIs of an ACTION_SEND or ACTION_SEND_MULTIPLE intent. */
    @Suppress("DEPRECATION")
    private fun sharedUris(i: Intent?): List<Uri> {
        if (i == null) return emptyList()
        val uris: List<Uri> = when (i.action) {
            Intent.ACTION_SEND -> listOfNotNull(
                if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else i.getParcelableExtra<Uri>(Intent.EXTRA_STREAM),
            )
            Intent.ACTION_SEND_MULTIPLE -> (
                if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            )?.toList() ?: emptyList()
            else -> emptyList()
        }
        return uris.take(ShareIntake.MAX_FILES)
    }

    /**
     * Static shortcut (res/xml/shortcuts.xml): runs its action on the executor
     * and shows a toast. A cold start made only for the action finishes again.
     */
    private fun handleShortcut(i: Intent?, finishWhenDone: Boolean) {
        if (i == null) return
        val kind = i.getStringExtra(extraShortcut) ?: return
        i.removeExtra(extraShortcut)
        executor.execute {
            val text = try {
                if (kind == "check") checkNow() else refreshDay()
            } catch (_: Exception) {
                AppText.get(applicationContext, R.string.toast_failed)
            }
            main.post {
                Toast.makeText(applicationContext, text, Toast.LENGTH_LONG).show()
                if (finishWhenDone) finish()
            }
        }
    }

    private fun checkNow(): String {
        AutoSync.check(applicationContext, notify = false)
        val n = AutoSync.pendingCount(applicationContext)
        return if (n == 0) AppText.get(applicationContext, R.string.toast_check_none)
        else AppText.get(applicationContext, R.string.toast_check_some, n)
    }

    private fun refreshDay(): String {
        val res = when (DevicePack.refreshCalendar(applicationContext)["state"] as? String) {
            "updated" -> R.string.toast_refresh_done
            "current" -> R.string.toast_refresh_current
            "no_calendar" -> R.string.toast_refresh_no_calendar
            "no_shizuku" -> R.string.err_shizuku_off
            "not_installed" -> R.string.err_not_installed
            else -> R.string.toast_failed
        }
        return AppText.get(applicationContext, res)
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        executor.execute {
            try {
                val v = work()
                main.post { result.success(v) }
            } catch (e: Exception) {
                main.post { result.error("native_error", e.message ?: e.toString(), null) }
            }
        }
    }

    // ------------------------------------------------------------- installed apps

    /** Launcher activities visible through the <queries> MAIN/LAUNCHER intent (no QUERY_ALL_PACKAGES). */
    private fun listApps(includeSystem: Boolean, iconInfo: Boolean = true): List<Map<String, Any?>> {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val infos = if (Build.VERSION.SDK_INT >= 33) {
            pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.queryIntentActivities(intent, 0)
        }
        val out = ArrayList<Map<String, Any?>>()
        for (ri in infos) {
            val ai = ri.activityInfo ?: continue
            val appInfo = ai.applicationInfo
            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0 &&
                (appInfo.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) == 0
            if (!includeSystem && isSystem) continue
            var adaptive = false
            var mono = false
            // loading every icon only to read its type cost seconds on each
            // Pack open; the catalogue does not need it
            if (iconInfo) try {
                val d = ri.loadIcon(pm)
                if (Build.VERSION.SDK_INT >= 26 && d is AdaptiveIconDrawable) {
                    adaptive = true
                    if (Build.VERSION.SDK_INT >= 33) mono = d.monochrome != null
                }
            } catch (_: Exception) {
            }
            out.add(
                mapOf(
                    "label" to (ri.loadLabel(pm)?.toString() ?: ai.packageName),
                    "package" to ai.packageName,
                    "activity" to ai.name,
                    "isSystem" to isSystem,
                    "isAdaptive" to adaptive,
                    "hasMonochrome" to mono,
                )
            )
        }
        out.sortBy { (it["label"] as String).lowercase() }
        return out
    }

    /**
     * Pack catalogue: every launcher activity (system apps, N-Studio and
     * its packs included) with its full icon cached as a PNG file in [dir]
     * and in [iconMemCache] (two-level LruCache + disk). Runs in parallel
     * on [Dispatchers.Default] via async/awaitAll.
     */
    private suspend fun appCatalogAsync(dir: String, size: Int): Map<String, Any?> = withContext(Dispatchers.Default) {
        val t0 = System.currentTimeMillis()
        val apps = listApps(true, iconInfo = false)
        val d = File(dir).apply { mkdirs() }
        val pm = packageManager
        val keep = java.util.Collections.synchronizedSet(HashSet<String>())
        val out = coroutineScope {
            apps.map { a ->
                async(Dispatchers.Default) {
                    val pkg = a["package"] as String
                    val act = a["activity"] as String
                    val updated = try { pm.getPackageInfo(pkg, 0).lastUpdateTime } catch (_: Exception) { 0L }
                    // _v11_perim: invalidates old appCatalog PNGs (strict perimeter cutout)
                    val name = "${pkg}__${Integer.toHexString(act.hashCode())}_${updated}_${size}_v11_perim.png"
                    val marker = File(d, "$name.glyph")
                    keep.add(name)
                    keep.add(marker.name)
                    val f = File(d, name)
                    var ok = f.exists() && f.length() > 0
                    var glyph = ok && marker.exists()
                    if (!ok) {
                        try {
                            val bytes = iconMemCache.get(name) ?: run {
                                val icon = loadMaxDpiDrawable(pm, pkg, act)
                                val (rawBmp, isAdaptiveGlyph) = renderIconFlag(icon, size, true)
                                val bmp = if (isAdaptiveGlyph) rawBmp else MasterSymbolCutout.extractMasterSymbol(rawBmp)
                                glyph = isAdaptiveGlyph
                                png(bmp).also { iconMemCache.put(name, it) }
                            }
                            val tmp = File(d, "$name.tmp")
                            tmp.writeBytes(bytes)
                            ok = tmp.renameTo(f)
                            if (glyph) marker.writeText("") else marker.delete()
                        } catch (_: Exception) {
                        }
                    }
                    a + mapOf("icon" to (if (ok) f.absolutePath else null), "glyph" to glyph)
                }
            }.awaitAll()
        }
        // icons of uninstalled / updated apps are removed from the cache
        d.listFiles()?.forEach { if (it.name !in keep) it.delete() }
        android.util.Log.i("NStudio", "appCatalog ${apps.size} apps in ${System.currentTimeMillis() - t0} ms")
        mapOf("apps" to out, "visible" to apps.size)
    }

    private suspend fun getIconsAsync(call: MethodCall): List<ByteArray?> = withContext(Dispatchers.Default) {
        val items = call.argument<List<Map<String, String>>>("items") ?: emptyList()
        val size = (call.argument<Int>("size") ?: 512).coerceIn(48, 1024)
        val glyphOnly = call.argument<Boolean>("glyphOnly") ?: true
        val unmasked = call.argument<Boolean>("unmasked") ?: false
        val preferMonochrome = call.argument<Boolean>("monochrome") ?: false
        // display only: the icon the launcher shows, from its active pack
        val pack = if (call.argument<Boolean>("activePack") == true) ActivePack.current(applicationContext) else null
        val pm = packageManager
        coroutineScope {
            items.map { m ->
                async(Dispatchers.Default) {
                    try {
                        val pkg = m["package"] ?: return@async null
                        val act = m["activity"] ?: ""
                        val cacheKey = "icon:${pack ?: "sys"}:$pkg:$act:$size:$glyphOnly:$unmasked:$preferMonochrome"
                        iconMemCache.get(cacheKey)?.let { return@async it }
                        pack?.let { ActivePack.drawable(applicationContext, it, pkg, act) }?.let {
                            val drawn = draw(it, size)
                            val clean = if (glyphOnly) MasterSymbolCutout.extractMasterSymbol(drawn) else drawn
                            return@async png(clean).also { bytes -> iconMemCache.put(cacheKey, bytes) }
                        }
                        val d: Drawable = loadMaxDpiDrawable(pm, pkg, act)
                        if (preferMonochrome && Build.VERSION.SDK_INT >= 33 && d is AdaptiveIconDrawable) {
                            d.monochrome?.let { mono ->
                                val mask = maskBitmap(d, size)
                                return@async png(drawLayerMasked(d, mono, mask, size)).also { bytes ->
                                    iconMemCache.put(cacheKey, bytes)
                                }
                            }
                        }
                        if (!glyphOnly && unmasked && Build.VERSION.SDK_INT >= 26 && d is AdaptiveIconDrawable) {
                            // Full-bleed AdaptiveIconDrawable (background + foreground across the
                            // 72dp viewport inside 108dp bounds) WITHOUT the Android system mask,
                            // so N-Studio can apply the pack's own 100% shape mask cleanly.
                            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                            val c = Canvas(bmp)
                            val inset = size / 4
                            d.background?.let { bg ->
                                val old = bg.copyBounds()
                                bg.setBounds(-inset, -inset, size + inset, size + inset)
                                bg.draw(c)
                                bg.bounds = old
                            }
                            d.foreground?.let { fg ->
                                val old = fg.copyBounds()
                                fg.setBounds(-inset, -inset, size + inset, size + inset)
                                fg.draw(c)
                                fg.bounds = old
                            }
                            return@async png(bmp).also { bytes -> iconMemCache.put(cacheKey, bytes) }
                        }
                        val (bmp, isAdaptiveGlyph) = renderIconFlag(d, size, glyphOnly)
                        val outBmp = if (glyphOnly && !isAdaptiveGlyph) MasterSymbolCutout.extractMasterSymbol(bmp) else bmp
                        png(outBmp).also { bytes -> iconMemCache.put(cacheKey, bytes) }
                    } catch (_: Exception) {
                        null
                    }
                }
            }.awaitAll()
        }
    }

    /**
     * Loads the highest-resolution icon drawable available (`xxxhdpi` 640 DPI, `nodpi`,
     * or `VectorDrawable`) instead of the launcher grid's downscaled density bucket.
     */
    private fun loadMaxDpiDrawable(pm: PackageManager, pkg: String, act: String): Drawable {
        try {
            val res = pm.getResourcesForApplication(pkg)
            val iconRes = if (act.isNotEmpty()) {
                val ai = pm.getActivityInfo(ComponentName(pkg, act), 0)
                if (ai.iconResource != 0) ai.iconResource else ai.applicationInfo.icon
            } else {
                pm.getApplicationInfo(pkg, 0).icon
            }
            if (iconRes != 0) {
                res.getDrawableForDensity(iconRes, DisplayMetrics.DENSITY_XXXHIGH, null)?.let { return it }
            }
        } catch (_: Exception) {
        }
        return if (act.isNotEmpty()) pm.getActivityIcon(ComponentName(pkg, act)) else pm.getApplicationIcon(pkg)
    }

    /**
     * Adaptive icons: the foreground layer alone is the glyph when it has real
     * transparency; it is drawn over the full 108dp canvas. Otherwise the
     * complete icon (with the system mask) is drawn and segmented in Rust.
     */
    private fun renderIcon(d: Drawable, size: Int, glyphOnly: Boolean): Bitmap = renderIconFlag(d, size, glyphOnly).first

    /** Same as [renderIcon]; the flag is true when the bitmap is the adaptive foreground alone (already a glyph, no cut-out needed). */
    private fun renderIconFlag(d: Drawable, size: Int, glyphOnly: Boolean): Pair<Bitmap, Boolean> {
        if (glyphOnly && Build.VERSION.SDK_INT >= 26 && d is AdaptiveIconDrawable) {
            val fg = d.foreground
            // Use exclusively AdaptiveIconDrawable.foreground and always discard background
            if (fg != null) {
                val mask = maskBitmap(d, size)
                val bmp = drawLayerMasked(d, fg, mask, size)
                val (cover, _) = maskStats(bmp, mask)
                if (cover > 0.01) return Pair(bmp, true)
            }
        }
        if (glyphOnly && d is android.graphics.drawable.LayerDrawable &&
            (Build.VERSION.SDK_INT < 26 || d !is AdaptiveIconDrawable) &&
            d.numberOfLayers > 1
        ) {
            // Multi-layer LayerDrawable: pick the topmost detailed layer if base is plain
            val base = d.getDrawable(0)
            val top = d.getDrawable(d.numberOfLayers - 1)
            if (base != null && top != null && isPlainLayer(base) && !isPlainLayer(top)) {
                return Pair(draw(top, size), true)
            }
        }
        return Pair(draw(d, size), false)
    }

    /** Alpha mask (0..255) of the adaptive icon's system shape at `size`. */
    private fun maskBitmap(d: AdaptiveIconDrawable, size: Int): Bitmap {
        d.setBounds(0, 0, size, size)
        val m = Bitmap.createBitmap(size, size, Bitmap.Config.ALPHA_8)
        Canvas(m).drawPath(d.iconMask, Paint(Paint.ANTI_ALIAS_FLAG))
        return m
    }

    /** `layer` drawn like AdaptiveIconDrawable does (layer bounds 1.5x the icon), anti-aliased mask applied. */
    private fun drawLayerMasked(d: AdaptiveIconDrawable, layer: Drawable, mask: Bitmap, size: Int): Bitmap {
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val old = layer.copyBounds()
        val inset = size / 4
        layer.setBounds(-inset, -inset, size + inset, size + inset)
        layer.draw(c)
        layer.bounds = old
        c.drawBitmap(mask, 0f, 0f, Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN) })
        return bmp
    }

    /**
     * Share of the mask covered by the layer, and share of the mask's edge band
     * (pixels within 3% of the outline) where the layer is opaque.
     */
    private fun maskStats(b: Bitmap, mask: Bitmap): Pair<Double, Double> {
        val s = b.width
        val px = IntArray(s * s).also { b.getPixels(it, 0, s, 0, 0, s, s) }
        val buf = java.nio.ByteBuffer.allocate(mask.rowBytes * mask.height)
        mask.copyPixelsToBuffer(buf)
        val mb = buf.array()
        val rb = mask.rowBytes
        fun m(x: Int, y: Int): Int = if (x < 0 || y < 0 || x >= s || y >= s) 0 else mb[y * rb + x].toInt() and 0xff
        val e = maxOf(2, (s * 0.03).toInt())
        var inMask = 0
        var covered = 0
        var band = 0
        var bandHit = 0
        for (y in 0 until s step 2) {
            for (x in 0 until s step 2) {
                if (m(x, y) < 200) continue
                inMask++
                val opaque = (px[y * s + x] ushr 24) > 128
                if (opaque) covered++
                if (m(x - e, y) < 128 || m(x + e, y) < 128 || m(x, y - e) < 128 || m(x, y + e) < 128) {
                    band++
                    if (opaque) bandHit++
                }
            }
        }
        return Pair(if (inMask == 0) 0.0 else covered.toDouble() / inMask, if (band == 0) 0.0 else bandHit.toDouble() / band)
    }

    /** True when a layer is a flat colour or smooth gradient (low local detail). */
    private fun isPlainLayer(layer: Drawable): Boolean {
        val s = 48
        val b = draw(layer, s)
        var detail = 0.0
        var n = 0
        for (y in 1 until s) {
            for (x in 1 until s) {
                val p = b.getPixel(x, y)
                val l = b.getPixel(x - 1, y)
                val u = b.getPixel(x, y - 1)
                fun ch(c: Int, sh: Int) = (c shr sh) and 0xff
                var dmax = 0
                for (sh in intArrayOf(16, 8, 0)) {
                    dmax = maxOf(dmax, kotlin.math.abs(ch(p, sh) - ch(l, sh)), kotlin.math.abs(ch(p, sh) - ch(u, sh)))
                }
                if (dmax > 24) detail++
                n++
            }
        }
        return detail / n < 0.02
    }

    private fun draw(d: Drawable, size: Int): Bitmap {
        val isVector = Build.VERSION.SDK_INT >= 21 && (d is VectorDrawable || d is AnimatedVectorDrawable)
        val renderSize = if (isVector && size < 512) 512 else size
        val bmp = Bitmap.createBitmap(renderSize, renderSize, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        d.setBounds(0, 0, renderSize, renderSize)
        d.draw(c)
        if (renderSize == size) return bmp
        return Bitmap.createScaledBitmap(bmp, size, size, true)
    }

    private fun transparentFraction(b: Bitmap): Double {
        val step = 4
        var t = 0
        var n = 0
        var y = 0
        while (y < b.height) {
            var x = 0
            while (x < b.width) {
                if ((b.getPixel(x, y) ushr 24) < 16) t++
                n++
                x += step
            }
            y += step
        }
        return if (n == 0) 0.0 else t.toDouble() / n
    }

    private fun png(b: Bitmap): ByteArray {
        val s = ByteArrayOutputStream()
        b.compress(Bitmap.CompressFormat.PNG, 100, s)
        return s.toByteArray()
    }

    /** Saves a PNG into `Pictures/N-Studio/` for shortcuts and widget tools. */
    private fun savePngToPictures(fileName: String, bytes: ByteArray): String? {
        val safeName = fileName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = android.content.ContentValues().apply {
                put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, safeName)
                put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(
                    android.provider.MediaStore.Images.Media.RELATIVE_PATH,
                    android.os.Environment.DIRECTORY_PICTURES + "/N-Studio",
                )
            }
            val resolver = applicationContext.contentResolver
            val uri = resolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: return null
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
            return uri.toString()
        }
        @Suppress("DEPRECATION")
        val dir = File(
            android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_PICTURES),
            "N-Studio",
        ).apply { mkdirs() }
        val out = File(dir, safeName)
        out.writeBytes(bytes)
        return out.absolutePath
    }

    /** Loads a gallery image safely with `inSampleSize <= maxDim` and EXIF orientation fix. */
    private fun loadImageDownscaled(path: String, maxDim: Int): ByteArray? {
        val opts = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(path, opts)
        var sample = 1
        while (opts.outWidth / sample > maxDim || opts.outHeight / sample > maxDim) {
            sample *= 2
        }
        val decOpts = android.graphics.BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        var bmp = android.graphics.BitmapFactory.decodeFile(path, decOpts) ?: return null
        val exif = runCatching { android.media.ExifInterface(path) }.getOrNull()
        val orient = exif?.getAttributeInt(
            android.media.ExifInterface.TAG_ORIENTATION,
            android.media.ExifInterface.ORIENTATION_NORMAL,
        ) ?: android.media.ExifInterface.ORIENTATION_NORMAL
        val m = android.graphics.Matrix()
        when (orient) {
            android.media.ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
            android.media.ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
            android.media.ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
            android.media.ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.preScale(-1f, 1f)
            android.media.ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.preScale(1f, -1f)
        }
        if (!m.isIdentity) {
            val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
            if (rotated != bmp) bmp.recycle()
            bmp = rotated
        }
        return png(bmp)
    }

    // ------------------------------------------------------------- Storage Access Framework

    private fun pickTree(result: MethodChannel.Result) {
        if (pendingTree != null) {
            result.error("busy", "folder picker already open", null)
            return
        }
        pendingTree = result
        startTreePicker(reqTree)
    }

    private fun pickSharedTree(result: MethodChannel.Result) {
        if (pendingSharedTree != null) {
            result.error("busy", "folder picker already open", null)
            return
        }
        pendingSharedTree = result
        startTreePicker(reqSharedTree)
    }

    private fun startTreePicker(reqCode: Int) {
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
        )
        startActivityForResult(i, reqCode)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == reqTree || requestCode == reqSharedTree) {
            val isShared = requestCode == reqSharedTree
            val r = if (isShared) pendingSharedTree else pendingTree
            if (isShared) pendingSharedTree = null else pendingTree = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (_: Exception) {
                }
                if (isShared) {
                    executor.execute {
                        try {
                            SharedPackStore.saveTreeUri(applicationContext, uri)
                            SharedPackStore.getOrCreateSigningKey(applicationContext, uri)
                            val info = SharedPackStore.info(applicationContext)
                            main.post { r?.success(info) }
                        } catch (e: Exception) {
                            main.post { r?.error("shared", e.message, null) }
                        }
                    }
                } else {
                    r?.success(uri.toString())
                }
            } else {
                r?.success(null)
            }
            return
        }
        if (requestCode == reqCreate) {
            val r = pendingCreate
            val bytes = pendingCreateBytes
            pendingCreate = null
            pendingCreateBytes = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || bytes == null) {
                r?.success(null)
                return
            }
            executor.execute {
                val written = try {
                    contentResolver.openOutputStream(uri, "wt")?.use { it.write(bytes) } != null
                } catch (_: Exception) {
                    false
                }
                main.post {
                    if (written) r?.success(uri.toString()) else r?.error("io", "could not write the file", null)
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        rikka.shizuku.Shizuku.removeBinderReceivedListener(shizukuBinder)
        ioScope.cancel()
        executor.shutdown()
        super.onDestroy()
    }
}
