package dev.wasla.wasla

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.widget.Toast
import dev.wasla.wasla.core.*
import dev.wasla.wasla.features.PhotoConvert
import java.util.UUID

/** Keep the activity (and temporary URI grant) alive until staging has finished. */
class ShareActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state != null) { finish(); return }
        val paired = PairingStore(this).read()
        if (paired == null) { message("Pair Wasla with your Mac before sharing files."); finish(); return }
        val uris: List<Uri> = try { when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<android.os.Parcelable>(Intent.EXTRA_STREAM)).map { it as? Uri ?: error("Invalid stream") }
            Intent.ACTION_SEND_MULTIPLE -> intent.getParcelableArrayListExtra<android.os.Parcelable>(Intent.EXTRA_STREAM)?.map { it as? Uri ?: error("Invalid stream") } ?: emptyList()
            else -> emptyList()
        } } catch (_: Exception) { message("This share does not contain valid files."); finish(); return }
        if (uris.isEmpty()) {
            val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
            if (text.isBlank()) { message("There is nothing to send."); finish(); return }
            setContentView(android.widget.TextView(this).apply { this.text = "Sending to your Mac…"; setPadding(32, 32, 32, 32) })
            sharedText = text
            return
        }
        val own = packageManager.getPackageInfo(packageName, PackageManager.GET_PROVIDERS).providers
            ?.flatMap { it.authority.orEmpty().split(';') }?.toSet().orEmpty()
        if (uris.any { uri ->
                val authority = uri.authority?.substringAfterLast('@')
                uri.scheme != "content" || authority.isNullOrBlank() || authority in own ||
                    packageManager.resolveContentProvider(authority, 0)?.applicationInfo?.uid == applicationInfo.uid
            }) {
            message("Only files from other apps can be shared with Wasla."); finish(); return
        }
        // A resumed, user-visible Activity may start a foreground service on Android 12+.
        setContentView(android.widget.TextView(this).apply { text = "Preparing files for Wasla…"; setPadding(32, 32, 32, 32) })
        pendingUris = uris
        peerId = paired.id
    }
    private var pendingUris: List<Uri>? = null
    private var peerId: String? = null
    private var sharedText: String? = null
    override fun onPostResume() {
        super.onPostResume()
        sharedText?.let { text ->
            sharedText = null
            try { ConnectionService.start(this) } catch (_: Exception) { message("Could not start Wasla. Open Wasla and try again."); finish(); return }
            dev.wasla.wasla.features.sendSharedText(text) { result -> message(result); finish() }
            return
        }
        val uris = pendingUris ?: return
        pendingUris = null
        if (uris.none { isPhoto(it) }) { begin(uris); return }
        val sizes = arrayOf("original", "jpeg", "small")
        android.app.AlertDialog.Builder(this).setTitle("Send photos as")
            .setItems(arrayOf("Original", "JPEG, full size", "Smaller JPEG (2048 px)")) { _, which -> photoSize = sizes[which]; begin(uris) }
            .setOnCancelListener { finish() }.show()
    }
    private var photoSize = "original"
    private fun isPhoto(uri: Uri) = try { contentResolver.getType(uri).orEmpty().let { it.startsWith("image/") && it != "image/gif" } } catch (_: Exception) { false }
    private fun begin(uris: List<Uri>) {
        try { ConnectionService.start(this) } catch (_: Exception) { message("Could not start Wasla. Open Wasla and try again."); finish(); return }
        awaitService(uris, android.os.SystemClock.elapsedRealtime() + 10000)
    }
    private fun awaitService(uris: List<Uri>, deadline: Long) {
        if (isFinishing || isDestroyed) return
        if (ConnectionService.instance == null) {
            if (android.os.SystemClock.elapsedRealtime() >= deadline) { message("Wasla could not start. Try again."); finish(); return }
            android.os.Handler(mainLooper).postDelayed({ awaitService(uris, deadline) }, 50)
            return
        }
        Thread({
            val storage = TransferStorage(this)
            var queued = 0
            try {
                for (uri in uris) {
                    val id = UUID.randomUUID().toString()
                    val staging = storage.root.resolve("$id.staging")
                    val out = storage.root.resolve("$id.out")
                    try {
                        var name = "file"
                        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val ni = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                                if (ni >= 0 && !cursor.isNull(ni)) name = cursor.getString(ni)
                                val si = cursor.getColumnIndex(OpenableColumns.SIZE)
                                if (si >= 0 && !cursor.isNull(si) && cursor.getLong(si) > storage.root.usableSpace - 1024 * 1024) throw TransferFailure("no_space")
                            }
                        }
                        contentResolver.openInputStream(uri)?.use { input -> staging.outputStream().use { output ->
                            val buffer = ByteArray(65536); var size = 0L
                            while (true) {
                                if (PairingStore(this).read()?.id != peerId) throw TransferFailure("cancelled")
                                val n = input.read(buffer); if (n < 0) break
                                if (storage.root.usableSpace < n + 1024 * 1024 || size + n > (1L shl 50)) throw TransferFailure("no_space")
                                output.write(buffer, 0, n); size += n
                            }
                            output.fd.sync()
                        } } ?: throw TransferFailure("io")
                        // If a photo cannot be converted, the original goes as it is.
                        val converted = photoSize != "original" && isPhoto(uri) && try {
                            PhotoConvert.convert(staging, out, photoSize); name = PhotoConvert.jpegName(name); true
                        } catch (_: Exception) { out.delete(); false } catch (_: OutOfMemoryError) { out.delete(); false }
                        val content = if (converted) out else staging
                        val offer = FileOffer(id, FileNames.sanitize(name), content.length(), FileOffer.hash(content))
                        if (!converted) check(staging.renameTo(out))
                        // onCreate of the service is dispatched on main before this task is posted.
                        val accepted = java.util.concurrent.CountDownLatch(1)
                        var error: Exception? = null
                        runOnUiThread {
                            try {
                                check(PairingStore(this).read()?.id == peerId) { "Pairing changed" }
                                val service = ConnectionService.instance ?: error("Wasla service stopped")
                                service.queue(offer, accepted) { error = it }
                            } catch (e: Exception) { error = e; accepted.countDown() }
                        }
                        accepted.await()
                        error?.let { throw it }
                        queued++
                    } catch (e: Exception) { out.delete(); throw e }
                    finally { staging.delete() }
                }
                runOnUiThread { message("$queued file(s) queued in Wasla.") }
            } catch (e: Exception) { runOnUiThread { message(if (e is TransferFailure && e.reason == "no_space") "Not enough space to share this file." else "Could not queue files. $queued file(s) queued.") } }
            finally { runOnUiThread { finish() } }
        }, "Wasla share staging").start()
    }
    private fun message(text: String) { Toast.makeText(this, text, Toast.LENGTH_LONG).show() }
}
