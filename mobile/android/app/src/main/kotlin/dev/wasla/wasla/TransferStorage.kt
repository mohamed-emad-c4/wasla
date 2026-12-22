package dev.wasla.wasla

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import dev.wasla.wasla.core.*
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.TimeUnit

class TransferStorage(private val context: Context) {
    val root = File(context.filesDir, "transfers").apply { mkdirs() }
    private val resolver get() = context.contentResolver
    private val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
    private fun journal(file: File) = root.resolve("${file.nameWithoutExtension}.publish")
    private fun record(file: File, uri: Uri, name: String, ready: Boolean) {
        val target = journal(file); val temp = root.resolve("${target.name}.tmp")
        temp.outputStream().use {
            it.write(JSONObject().put("uri", uri.toString()).put("name", name).put("ready", ready).toString().toByteArray())
            it.fd.sync()
        }
        Files.move(temp.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    }
    private fun destination(file: File, uri: Uri, value: String, alreadyCommitted: Boolean) = object : FilePublication {
        override val name = value
        private var committed = alreadyCommitted
        override fun commit() {
            if (!committed) check(resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null) == 1)
            committed = true
        }
        override fun close() {
            if (!committed) { resolver.delete(uri, null, null); journal(file).delete() }
            // Keep the tiny receipt: a crash between MediaStore commit and queue commit must not duplicate a file.
        }
    }
    /** Called only with verified bytes. Copy outside the state lock, then commit the hidden destination. */
    fun publish(file: File, requested: String, cancelled: () -> Boolean): FilePublication {
        val journal = journal(file)
        if (journal.exists()) {
            val saved = JSONObject(journal.readText()); val uri = Uri.parse(saved.getString("uri"))
            val pending = resolver.query(uri, arrayOf(MediaStore.Downloads.IS_PENDING), null, null, null)?.use {
                if (it.moveToFirst()) it.getInt(0) else null
            }
            if (pending == 0 || pending == 1 && saved.getBoolean("ready"))
                return destination(file, uri, saved.getString("name"), pending == 0)
            if (pending != null) resolver.delete(uri, null, null)
            journal.delete()
        }
        val path = Environment.DIRECTORY_DOWNLOADS + "/"
        val name = FileNames.unique(requested) { candidate ->
            resolver.query(collection, arrayOf(MediaStore.Downloads._ID),
                "${MediaStore.Downloads.DISPLAY_NAME}=? AND ${MediaStore.Downloads.RELATIVE_PATH}=?", arrayOf(candidate, path), null)?.use { it.moveToFirst() } == true
        }
        if (Environment.getExternalStorageDirectory().usableSpace < file.length() + 1024 * 1024) throw TransferFailure("no_space")
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name); put(MediaStore.Downloads.MIME_TYPE, "application/octet-stream")
            put(MediaStore.Downloads.RELATIVE_PATH, path); put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values) ?: throw TransferFailure("io")
        try {
            record(file, uri, name, false)
            resolver.openOutputStream(uri, "w")!!.use { output -> file.inputStream().use { input ->
                val buffer = ByteArray(65536)
                while (true) {
                    if (cancelled()) throw TransferFailure("cancelled")
                    val n = input.read(buffer); if (n < 0) break
                    output.write(buffer, 0, n)
                }
            } }
            val actualName = resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else name
            } ?: name
            record(file, uri, actualName, true)
            return destination(file, uri, actualName, false)
        } catch (e: Exception) { resolver.delete(uri, null, null); journal.delete(); throw e }
    }
    fun publishFolder(file: File, requested: String, dir: String, cancelled: () -> Boolean): FilePublication =
        FolderUploads(root, Browse(Environment.getExternalStorageDirectory()), { FileAccess(context).reason() == null }) {
            android.media.MediaScannerConnection.scanFile(context, arrayOf(it.path), null, null)
        }.publish(file, requested, dir, cancelled)
    @Suppress("DEPRECATION")
    fun cleanupPending(all: Boolean = false) {
        root.listFiles()?.filter { it.extension == "folder" }?.forEach { receipt ->
            if (all || receipt.lastModified() < System.currentTimeMillis() - TimeUnit.DAYS.toMillis(7)) try {
                val saved = JSONObject(receipt.readText())
                val folder = Browse(Environment.getExternalStorageDirectory()).resolve(saved.getString("dir"))
                folder.resolve(".wasla-${receipt.nameWithoutExtension}").delete()
            } catch (_: Exception) { }
            if (all || receipt.lastModified() < System.currentTimeMillis() - TimeUnit.DAYS.toMillis(7)) receipt.delete()
        }
        val cutoff = if (all) Long.MAX_VALUE else (System.currentTimeMillis() - TimeUnit.DAYS.toMillis(7)) / 1000
        resolver.query(MediaStore.setIncludePending(collection), arrayOf(MediaStore.Downloads._ID),
            "${MediaStore.Downloads.OWNER_PACKAGE_NAME}=? AND ${MediaStore.Downloads.IS_PENDING}=1 AND ${MediaStore.Downloads.DATE_ADDED}<?",
            arrayOf(context.packageName, cutoff.toString()), null)?.use { cursor ->
            while (cursor.moveToNext()) resolver.delete(ContentUris.withAppendedId(collection, cursor.getLong(0)), null, null)
        }
    }
}
