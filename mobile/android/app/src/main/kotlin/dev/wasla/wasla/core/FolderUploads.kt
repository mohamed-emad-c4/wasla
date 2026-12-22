package dev.wasla.wasla.core

import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption

class FolderUploads(private val receipts: File, private val browse: Browse,
                    private val allowed: () -> Boolean, private val scanned: (File) -> Unit) {
    /** Every failure ends the transfer: anything else would be retried forever. */
    private fun <T> guarded(work: () -> T): T = try { work() }
        catch (e: TransferFailure) { throw e }
        catch (e: BrowseFailure) { throw TransferFailure(if (e.reason == "not_found") "not_found" else "io") }
        catch (_: Exception) { throw TransferFailure("io") }
    fun publish(file: File, requested: String, dir: String, cancelled: () -> Boolean): FilePublication {
        // Android's shared storage refuses these characters in names.
        val safe = requested.replace(Regex("[\"*<>?|]"), "_")
        val publication = guarded { prepare(file, safe, dir, cancelled) }
        return object : FilePublication {
            override val name get() = publication.name
            override fun commit() = guarded { publication.commit() }
            override fun close() = publication.close()
        }
    }
    private fun prepare(file: File, requested: String, dir: String, cancelled: () -> Boolean): FilePublication {
        if (!allowed()) throw TransferFailure("io")
        val folder = browse.resolve(dir)
        if (!folder.isDirectory) throw TransferFailure("not_found")
        val receipt = receipts.resolve("${file.nameWithoutExtension}.folder")
        val temp = folder.resolve(".wasla-${file.nameWithoutExtension}")
        val saved = if (receipt.exists()) JSONObject(receipt.readText()) else null
        fun record(name: String) {
            val next = receipts.resolve("${receipt.name}.tmp")
            next.outputStream().use { it.write(JSONObject().put("dir", dir).put("name", name).toString().toByteArray()); it.fd.sync() }
            Files.move(next.toPath(), receipt.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        }
        val recovered = saved?.takeIf { it.getString("dir") == dir }?.getString("name")
        if (recovered == null) record(FileNames.unique(requested) { folder.resolve(it).exists() })
        val completed = recovered != null && !temp.exists() && folder.resolve(recovered).isFile &&
            folder.resolve(recovered).length() == file.length() && FileOffer.hash(folder.resolve(recovered)) == FileOffer.hash(file)
        if (Files.isSymbolicLink(temp.toPath())) throw TransferFailure("io")
        if (!completed) try {
            temp.outputStream().use { output -> file.inputStream().use { input -> FileData.copy(input, output, file.length(), 0, cancelled, {}) }; output.fd.sync() }
        } catch (e: Exception) { temp.delete(); receipt.delete(); throw e }
        return object : FilePublication {
            override var name = recovered ?: FileNames.unique(requested) { folder.resolve(it).exists() }
                private set
            private var committed = completed
            override fun commit() {
                if (committed) return
                if (cancelled() || !allowed() || browse.resolve(dir) != folder) throw TransferFailure("cancelled")
                while (true) {
                    name = FileNames.unique(requested) { folder.resolve(it).exists() }
                    record(name)
                    try { Files.move(temp.toPath(), folder.resolve(name).toPath()); break }
                    catch (_: java.nio.file.FileAlreadyExistsException) { }
                }
                committed = true
                scanned(folder.resolve(name))
            }
            override fun close() { if (!committed) { temp.delete(); receipt.delete() } }
        }
    }
}
