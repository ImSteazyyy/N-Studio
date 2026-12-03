package com.iconformatter.icon_formatter

import android.app.WallpaperManager
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Build

/// Sets the wallpaper from PNG bytes made by the Wallpaper Generator. Target is
/// "home", "lock" or "both". Lock and both need API 24; older phones only have home.
object WallpaperSetter {
    fun set(context: Context, png: ByteArray?, target: String): Boolean {
        if (png == null || png.isEmpty()) throw IllegalArgumentException("no image")
        val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
            ?: throw IllegalArgumentException("not an image")
        val manager = WallpaperManager.getInstance(context)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val which = when (target) {
                    "lock" -> WallpaperManager.FLAG_LOCK
                    "both" -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
                    else -> WallpaperManager.FLAG_SYSTEM
                }
                manager.setBitmap(bitmap, null, true, which)
            } else {
                manager.setBitmap(bitmap)
            }
        } finally {
            bitmap.recycle()
        }
        return true
    }
}
