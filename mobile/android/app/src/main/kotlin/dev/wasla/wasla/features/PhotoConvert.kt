package dev.wasla.wasla.features

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.media.ExifInterface
import java.io.File

/** A smaller or more compatible copy of a photo, made before it is sent (F39). The original is never touched. */
object PhotoConvert {
    private val extensions = setOf("jpg", "jpeg", "png", "heic", "heif", "webp", "bmp")
    fun isPhoto(name: String) = name.substringAfterLast('.', "").lowercase() in extensions
    fun jpegName(name: String) = name.substringBeforeLast('.') + ".jpg"

    /** Writes a JPEG of `source` to `target`. `size` is "jpeg" (full size) or "small". */
    fun convert(source: File, target: File, size: String) {
        val limit = if (size == "small") 2048 else 8192
        val decoded = ImageDecoder.decodeBitmap(ImageDecoder.createSource(source)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val longest = maxOf(info.size.width, info.size.height)
            if (longest > limit) decoder.setTargetSize(info.size.width * limit / longest, info.size.height * limit / longest)
        }
        // JPEG has no transparency; a clear background would turn black.
        val bitmap = if (!decoded.hasAlpha()) decoded else Bitmap.createBitmap(decoded.width, decoded.height, Bitmap.Config.ARGB_8888).also {
            val canvas = Canvas(it); canvas.drawColor(Color.WHITE); canvas.drawBitmap(decoded, 0f, 0f, null)
            decoded.recycle()
        }
        try { target.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it)); it.fd.sync() } }
        finally { bitmap.recycle() }
        keepDetails(source, target)
    }

    /** When and where it was taken. The picture is already turned the right way up, so orientation is not copied. */
    private fun keepDetails(source: File, target: File) {
        try {
            val from = ExifInterface(source.path); val to = ExifInterface(target.path)
            listOf(ExifInterface.TAG_DATETIME, ExifInterface.TAG_DATETIME_ORIGINAL, ExifInterface.TAG_OFFSET_TIME_ORIGINAL,
                ExifInterface.TAG_MAKE, ExifInterface.TAG_MODEL, ExifInterface.TAG_GPS_LATITUDE, ExifInterface.TAG_GPS_LATITUDE_REF,
                ExifInterface.TAG_GPS_LONGITUDE, ExifInterface.TAG_GPS_LONGITUDE_REF, ExifInterface.TAG_GPS_ALTITUDE, ExifInterface.TAG_GPS_ALTITUDE_REF)
                .forEach { tag -> from.getAttribute(tag)?.let { to.setAttribute(tag, it) } }
            to.saveAttributes()
        } catch (_: Exception) { /* The picture matters more than its details. */ }
    }
}
