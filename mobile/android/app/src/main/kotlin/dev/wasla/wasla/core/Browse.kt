package dev.wasla.wasla.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files

class BrowseFailure(val reason: String) : Exception(reason)
class Browse(private val root: File) {
    fun resolve(path: String): File {
        if (path.toByteArray(Charsets.UTF_8).size > 4096 || '\u0000' in path || path.isNotEmpty() && path.split('/').any { it.isEmpty() || it == "." || it == ".." }) throw BrowseFailure("invalid_path")
        val base = root.canonicalFile
        val file = File(base, path).canonicalFile
        if (file != base && !file.toPath().startsWith(base.toPath())) throw BrowseFailure("invalid_path")
        if (!file.exists()) throw BrowseFailure("not_found")
        return file
    }
    private fun children(file: File): List<File> = (file.listFiles() ?: throw BrowseFailure("io")).filter {
        !it.name.startsWith('.') && !Files.isSymbolicLink(it.toPath())
    }
    fun listing(req: String, path: String): List<JSONObject> {
        val folder = resolve(path)
        if (!folder.isDirectory) throw BrowseFailure("not_found")
        val all = children(folder); val truncated = all.size > 5000
        val frames = mutableListOf<JSONObject>(); var entries = JSONArray()
        fun frame(more: Boolean) = Messages.message("fs_entries").put("req", req).put("entries", entries).put("more", more).put("truncated", truncated)
            .put("free", folder.usableSpace).put("total", folder.totalSpace)
        for (file in all.take(5000)) {
            val entry = JSONObject().put("name", file.name).put("dir", file.isDirectory).put("size", if (file.isDirectory) 0 else file.length()).put("time", file.lastModified())
            entries.put(entry)
            if (frame(false).toString().toByteArray(Charsets.UTF_8).size > 65536) {
                entries.remove(entries.length() - 1); frames.add(frame(true)); entries = JSONArray().put(entry)
            }
        }
        frames.add(frame(false)); return frames
    }
    data class Source(val path: String, val dir: String)
    fun expand(paths: List<String>): List<Source> {
        if (paths.isEmpty()) throw BrowseFailure("invalid_path")
        val result = linkedMapOf<String, Source>()
        fun walk(file: File, dir: String) {
            val relative = file.relativeTo(root.canonicalFile).invariantSeparatorsPath
            resolve(relative)
            if (file.isDirectory) children(file).forEach { walk(it, if (dir.isEmpty()) file.name else "$dir/${file.name}") }
            else if (file.isFile) {
                result.putIfAbsent(relative, Source(relative, dir))
                if (result.size > 1000) throw BrowseFailure("too_many")
            }
        }
        paths.forEach { walk(resolve(it), "") }; return result.values.toList()
    }
}
