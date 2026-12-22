package dev.wasla.wasla.core

import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.net.Socket
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * What the Mac's Finder may do to shared storage. Nothing that had content is destroyed: deleted and
 * replaced files move to the trash folder. Only what is already in the trash is really deleted.
 */
class Disk(private val root: File) {
    private val browse = Browse(root)
    private val trash get() = File(root.canonicalFile, TRASH)

    fun existing(path: String): File {
        if (path.isEmpty()) throw BrowseFailure("invalid_path")
        return browse.resolve(path)
    }

    /** A path whose parent folder exists; the file itself may not. */
    fun target(path: String): File {
        if (path.isEmpty()) throw BrowseFailure("invalid_path")
        val name = path.substringAfterLast('/')
        if (name.isEmpty() || name == "." || name == ".." || '\u0000' in name) throw BrowseFailure("invalid_path")
        val parent = browse.resolve(path.substringBeforeLast('/', ""))
        if (!parent.isDirectory) throw BrowseFailure("not_found")
        return File(parent, name)
    }

    fun mkdir(path: String) {
        val folder = target(path)
        if (folder.exists()) throw BrowseFailure("exists")
        if (!folder.mkdir()) throw BrowseFailure("io")
    }

    fun delete(path: String) {
        val file = existing(path)
        if (file.isDirectory && file.list().isNullOrEmpty()) { if (!file.delete()) throw BrowseFailure("io") }
        else if (file == trash || file.toPath().startsWith(trash.toPath())) { if (!file.deleteRecursively()) throw BrowseFailure("io") }
        else discard(file)
    }

    /** Moves to the trash, keeping the folders it was in and never writing over what is there. */
    private fun discard(file: File) {
        val folder = File(trash, file.parentFile!!.relativeTo(root.canonicalFile).path)
        if (!folder.isDirectory && !folder.mkdirs()) throw BrowseFailure("io")
        val name = FileNames.unique(file.name) { File(folder, it).exists() }
        move(file, File(folder, name))
    }

    private fun move(from: File, to: File) {
        try { Files.move(from.toPath(), to.toPath(), StandardCopyOption.ATOMIC_MOVE) }
        catch (_: java.io.IOException) { throw BrowseFailure("io") }
    }

    fun rename(path: String, to: String) {
        val from = existing(path)
        val destination = target(to)
        if (destination == from) return
        if (destination.path.startsWith(from.path + File.separator)) throw BrowseFailure("invalid_path")
        // Changing only the case is one file on Android's storage, not a file in the way.
        if (destination.exists() && !destination.path.equals(from.path, ignoreCase = true)) discard(destination)
        move(from, destination)
    }

    /** Writes `size` bytes beside the target first, so a broken copy leaves the old file alone. */
    fun write(path: String, size: Long, receive: (java.io.OutputStream) -> Unit) {
        val file = target(path)
        if (file.isDirectory) throw BrowseFailure("exists")
        if (size > file.parentFile!!.usableSpace) throw BrowseFailure("no_space")
        val partial = File(file.parentFile, ".wasla-put-" + java.util.UUID.randomUUID())
        try {
            FileOutputStream(partial).use { receive(it); it.fd.sync() }
            if (partial.length() != size) throw BrowseFailure("io")
            // Finder creates a file empty and fills it next; an empty one is not worth keeping.
            if (file.exists() && file.length() > 0) discard(file)
            Files.move(partial.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
        } finally { partial.delete() }
    }

    companion object { const val TRASH = "Wasla Trash" }
}

/** One disk request from the Mac. File bytes travel on a data connection of their own. */
object DiskRequest {
    val types = setOf("fs_read", "fs_write", "fs_mkdir", "fs_delete", "fs_move")

    fun run(message: JSONObject, disk: Disk, connect: () -> Socket, reply: (JSONObject) -> Unit) {
        val req = message.optString("req")
        fun answer(type: String) = Messages.message(type).put("req", req)
        fun error(e: Exception) = answer("fs_error").put("reason", if (e is BrowseFailure) e.reason else "io")
        try {
            val path = message.getString("path")
            when (message.getString("type")) {
                "fs_mkdir" -> { disk.mkdir(path); reply(answer("fs_ok")) }
                "fs_delete" -> { disk.delete(path); reply(answer("fs_ok")) }
                "fs_move" -> { disk.rename(path, message.getString("to")); reply(answer("fs_ok")) }
                "fs_read" -> {
                    val file = disk.existing(path)
                    if (!file.isFile) throw BrowseFailure("not_found")
                    val offset = message.getLong("offset")
                    val length = minOf(message.getLong("length"), file.length() - offset)
                    if (offset < 0 || length < 0) throw BrowseFailure("io")
                    RandomAccessFile(file, "r").use { source ->
                        source.seek(offset)
                        connect().use { socket ->
                            val output = socket.getOutputStream()
                            Frames.write(output, answer("fs_data").put("length", length))
                            val buffer = ByteArray(65536)
                            var left = length
                            while (left > 0) {
                                val n = source.read(buffer, 0, minOf(buffer.size.toLong(), left).toInt())
                                if (n < 0) throw java.io.EOFException()
                                output.write(buffer, 0, n)
                                left -= n
                            }
                            output.flush()
                            // The Mac closes once it has everything.
                            socket.soTimeout = 30_000
                            try { socket.getInputStream().read() } catch (_: java.io.IOException) { }
                        }
                    }
                }
                "fs_write" -> {
                    val size = message.getLong("size")
                    if (size < 0) throw BrowseFailure("io")
                    disk.target(path)
                    connect().use { socket ->
                        socket.soTimeout = 30_000
                        val output = socket.getOutputStream()
                        val done = try {
                            disk.write(path, size) { file ->
                                Frames.write(output, answer("fs_take"))
                                FileData.copy(socket.getInputStream(), file, size, 0, { false }, { })
                            }
                            answer("fs_ok")
                        } catch (e: BrowseFailure) { error(e) }
                        Frames.write(output, done)
                        socket.soTimeout = 30_000
                        try { socket.getInputStream().read() } catch (_: java.io.IOException) { }
                    }
                }
            }
        } catch (e: Exception) {
            try { reply(error(e)) } catch (_: Exception) { }
        }
    }
}
