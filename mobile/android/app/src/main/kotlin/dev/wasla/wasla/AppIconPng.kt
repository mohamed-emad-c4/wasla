package dev.wasla.wasla

import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.util.Base64
import java.io.ByteArrayOutputStream

/** An app's launcher icon as a base64 PNG that fits one message. */
object AppIconPng {
    /** `sizes` from the preferred one down: a smaller one is the fallback for a detailed icon that would not fit. */
    fun of(packages: PackageManager, pkg: String, vararg sizes: Int): String? = try {
        val drawable = packages.getApplicationIcon(pkg)
        sizes.asSequence().map { size ->
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(Canvas(bitmap))
            val bytes = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
            bitmap.recycle()
            Base64.encodeToString(bytes, Base64.NO_WRAP)
        }.firstOrNull { it.length <= 48_000 }
    } catch (_: Exception) { null }
}
