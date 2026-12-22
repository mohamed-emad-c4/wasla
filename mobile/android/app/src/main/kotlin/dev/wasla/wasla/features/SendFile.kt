package dev.wasla.wasla.features

import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.TransferStorage
import dev.wasla.wasla.core.FileNames
import dev.wasla.wasla.core.FileOffer
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.CountDownLatch

/**
 * Copies a file into Wasla's queue and sends it to the Mac with the normal file transfer, so it
 * survives a dropped connection. Blocks while copying: call it off the main thread.
 */
fun ConnectionService.sendFile(name: String, dir: String? = null, open: () -> InputStream) {
    val storage = TransferStorage(this)
    val id = UUID.randomUUID().toString()
    val staging = storage.root.resolve("$id.staging")
    val out = storage.root.resolve("$id.out")
    var queued = false
    try {
        open().use { input -> staging.outputStream().use { output -> input.copyTo(output, 65536); output.fd.sync() } }
        check(staging.renameTo(out))
        val accepted = CountDownLatch(1)
        var error: Exception? = null
        queue(FileOffer(id, FileNames.sanitize(name), out.length(), FileOffer.hash(out), dir), accepted) { error = it }
        accepted.await()
        error?.let { throw it }
        queued = true
    } finally {
        staging.delete()
        if (!queued) out.delete()
    }
}
