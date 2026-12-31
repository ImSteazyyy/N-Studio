package com.iconformatter.icon_formatter

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import rikka.shizuku.Shizuku
import java.io.InputStream

/**
 * Isolated wrapper around Shizuku binder state, permission requests and
 * one-shot shell commands. Keeps all callers decoupled from the v12+
 * `newProcess` reflection hook so manual-install fallback remains unchanged.
 */
object ShizukuShell {
    const val PACKAGE_NAME = "moe.shizuku.privileged.api"
    private const val REQ_SHIZUKU = 4713

    private var askedThisRun = false

    /** missing | stopped | denied | granted | old */
    fun state(context: Context): String {
        val installed = try {
            context.packageManager.getPackageInfo(PACKAGE_NAME, 0); true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
        if (!Shizuku.pingBinder()) return if (installed) "stopped" else "missing"
        if (Shizuku.isPreV11()) return "old"
        return if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) "granted" else "denied"
    }

    /** Asks for Shizuku permission once per app run when Shizuku is running. */
    fun requestIfNeeded(force: Boolean = false): Boolean {
        if (!Shizuku.pingBinder() || Shizuku.isPreV11()) return false
        if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) return true
        if (!force && (askedThisRun || Shizuku.shouldShowRequestPermissionRationale())) return false
        askedThisRun = true
        Shizuku.requestPermission(REQ_SHIZUKU)
        return false
    }

    fun open(context: Context): Boolean {
        val i = context.packageManager.getLaunchIntentForPackage(PACKAGE_NAME) ?: return false
        context.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return true
    }

    /** Runs a shell command as Shizuku's user (shell/adb). */
    fun exec(context: Context, cmd: String, stdin: InputStream? = null): Pair<Int, String> {
        check(Shizuku.pingBinder()) { AppText.get(context, R.string.err_shizuku_off) }
        check(Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) {
            AppText.get(context, R.string.err_shizuku_perm)
        }
        // newProcess is hidden in the public API since v12; reflection is the
        // documented-by-practice way for one-shot shell commands.
        val m = Shizuku::class.java.getDeclaredMethod(
            "newProcess", Array<String>::class.java, Array<String>::class.java, String::class.java,
        )
        m.isAccessible = true
        val p = m.invoke(null, arrayOf("sh", "-c", cmd), null, null) as Process
        if (stdin != null) {
            p.outputStream.use { out -> stdin.copyTo(out) }
        } else {
            p.outputStream.close()
        }
        val out = p.inputStream.bufferedReader().readText() + p.errorStream.bufferedReader().readText()
        val code = p.waitFor()
        return code to out.trim()
    }
}
