package dev.wasla.wasla

import android.content.Context
import android.os.Build
import android.os.Environment

class FileAccess(context: Context) {
    private val prefs = context.getSharedPreferences("files", Context.MODE_PRIVATE)
    val supported get() = Build.VERSION.SDK_INT >= 30
    val allowed get() = supported && Environment.isExternalStorageManager()
    var enabled: Boolean
        get() = prefs.getBoolean("enabled", true)
        set(value) { prefs.edit().putBoolean("enabled", value).commit() }
    fun reason(): String? = if (!enabled) "disabled" else if (!allowed) "not_allowed" else null
}
