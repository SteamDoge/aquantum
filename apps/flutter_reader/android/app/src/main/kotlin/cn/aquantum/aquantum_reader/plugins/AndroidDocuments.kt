// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
package cn.aquantum.aquantum_reader.plugins

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import android.provider.DocumentsContract as Docs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.Locale
import java.util.UUID
import org.json.JSONObject

/** Platform I/O only. Selection grants never become broad storage permissions.
 * Every imported file, whether picked here or sent by another app, is read
 * once into a private copy by [copyIn] (a folder by [copyTree]); the original
 * is never written. */
class AndroidDocuments(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "cn.aquantum/documents")
    private val root = File(activity.noBackupFilesDir, "document-io").apply { mkdirs() }.canonicalFile
    private val inputs = File(root, "inputs")
    private var pending: MethodChannel.Result? = null
    /** What the open system picker is for: "output", "file", "folder" or "images". */
    private var picking = ""
    private val request = 5005
    private val images = setOf("jpg", "jpeg", "png", "gif", "webp")
    /** What the import screen reads; the manifest's VIEW filter leaves images out. */
    private val importable = setOf("txt", "md", "markdown", "pdf", "epub", "mobi", "azw3", "fb2", "zip", "cbz") + images
    private val trees = java.util.concurrent.ConcurrentHashMap<String, Uri>()
    /** Copies (`path`) or refusals (`code`, `detail`) of files other apps sent
     * with "Import to AQ". Dart takes them in order, so none is lost before the
     * UI is ready, and words each code in the interface language. */
    private val incoming = mutableListOf<Map<String, String>>()
    private class Refused(val code: String, val detail: String = "") : Exception(code)
    init { channel.setMethodCallHandler(::handle) }

    /** "Import to AQ" from another app. Its URI grant is temporary, so the
     * file is copied right away. */
    fun receive(intent: Intent?) {
        val uri = intent?.data
        if (intent?.action != Intent.ACTION_VIEW || uri == null) return
        val type = intent.type
        Thread {
            val item = try { mapOf("path" to copyIn(uri, type, importable)) }
                catch (e: Refused) { mapOf("code" to e.code, "detail" to e.detail) }
                catch (e: Exception) { mapOf("code" to "io", "detail" to (e.message ?: e.javaClass.simpleName)) }
            synchronized(incoming) { incoming.add(item) }
            activity.runOnUiThread { channel.invokeMethod("incoming", null) }
        }.start()
    }

    private fun copyIn(uri: Uri, type: String?, allowed: Set<String>): String {
        // file: URIs could point into this app's own storage; senders use content:.
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) throw Refused("scheme")
        val resolver = activity.contentResolver
        val shown = runCatching {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        }.getOrNull() ?: uri.lastPathSegment ?: ""
        var name = shown.substringAfterLast('/')
            .map { if (it == '\\' || it == ':' || it.code < 32) '_' else it }.joinToString("").trim()
        if (name.isEmpty() || name == "." || name == "..") name = "document"
        if (name.substringAfterLast('.', "").lowercase(Locale.ROOT) !in allowed) {
            MimeTypeMap.getSingleton().getExtensionFromMimeType(type ?: resolver.getType(uri))
                ?.takeIf { it in allowed }?.let { name = "$name.$it" }
        }
        val extension = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        if (extension !in allowed) throw Refused("type", extension)
        // Long names exceed the 255-byte file name limit once UTF-8 encoded.
        if (name.length > 80) name = name.take(79 - extension.length) + "." + extension
        val directory = File(inputs, UUID.randomUUID().toString()).apply { check(mkdirs()) }
        // A failed copy stays as .part and is counted by "retained".
        val partial = File(directory, "$name.part")
        (resolver.openInputStream(uri) ?: throw Refused("read")).use { input ->
            partial.outputStream().use { output ->
                val buffer = ByteArray(65536)
                var bytes = 0L
                while (true) {
                    val n = input.read(buffer); if (n < 0) break
                    bytes += n; if (bytes > 512L * 1024 * 1024) throw Refused("size")
                    output.write(buffer, 0, n)
                }
            }
        }
        val copy = File(directory, name)
        if (!partial.renameTo(copy)) throw Refused("copy")
        return copy.canonicalPath
    }

    /** Copies a picked folder with its subfolders, within the limits Rust
     * applies to an import: 32 levels, 10000 entries and 512 MiB. */
    private fun copyTree(tree: Uri): String {
        val resolver = activity.contentResolver
        val top = Docs.buildDocumentUriUsingTree(tree, Docs.getTreeDocumentId(tree))
        val title = resolver.query(top, arrayOf(Docs.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }?.let(::entryName) ?: throw Refused("read")
        val directory = File(inputs, UUID.randomUUID().toString()).apply { check(mkdirs()) }
        // A failed copy stays as .part and is counted by "retained".
        val partial = File(directory, "$title.part").apply { check(mkdir()) }
        var count = 0
        var bytes = 0L
        val visited = mutableSetOf<String>()
        fun copy(document: Uri, target: File, depth: Int) {
            if (depth > 32 || !visited.add(Docs.getDocumentId(document))) throw Refused("deep")
            val children = Docs.buildChildDocumentsUriUsingTree(tree, Docs.getDocumentId(document))
            val names = mutableSetOf<String>()
            val columns = arrayOf(Docs.Document.COLUMN_DOCUMENT_ID, Docs.Document.COLUMN_DISPLAY_NAME, Docs.Document.COLUMN_MIME_TYPE)
            (resolver.query(children, columns, null, null, null) ?: throw Refused("read")).use { cursor ->
                while (cursor.moveToNext()) {
                    if (++count > 10000) throw Refused("many")
                    val shown = cursor.getString(1) ?: ""
                    val name = entryName(shown) ?: throw Refused("name", shown)
                    if (!names.add(name.lowercase(Locale.ROOT))) throw Refused("name", shown)
                    val child = Docs.buildDocumentUriUsingTree(tree, cursor.getString(0))
                    val output = File(target, name)
                    if (cursor.getString(2) == Docs.Document.MIME_TYPE_DIR) {
                        check(output.mkdir()); copy(child, output, depth + 1); continue
                    }
                    check(output.createNewFile())
                    (resolver.openInputStream(child) ?: throw Refused("read", shown)).use { input ->
                        output.outputStream().use { stream ->
                            val buffer = ByteArray(65536)
                            while (true) {
                                val n = input.read(buffer); if (n < 0) break
                                bytes += n; if (bytes > 512L * 1024 * 1024) throw Refused("folder-size")
                                stream.write(buffer, 0, n)
                            }
                        }
                    }
                }
            }
        }
        copy(top, partial, 0)
        val copy = File(directory, title)
        if (!partial.renameTo(copy)) throw Refused("copy")
        return copy.canonicalPath
    }

    /** A provider's name as one safe path segment, or null. The byte limit
     * leaves room for ".part" within the 255-byte file name limit. */
    private fun entryName(shown: String): String? {
        val name = shown.trim()
        if (name.isEmpty() || name == "." || name == ".." ||
            name.any { it == '/' || it == '\\' || it == ':' || it.code < 32 } ||
            name.toByteArray().size > 250) return null
        return name
    }

    /** Ends copies whose import was confirmed or cancelled. Only what
     * [copyIn] and [copyTree] made is accepted; anything else is refused. */
    private fun release(paths: List<String>) {
        val base = inputs.canonicalPath
        for (path in paths) {
            val file = File(path).canonicalFile
            val directory = file.parentFile
            require(directory != null && directory.parentFile?.path == base) { "导入副本路径无效" }
            if (file.exists()) erase(file)
            // Its folder held only this copy; a leftover .part keeps it.
            directory.delete()
        }
    }

    /** Deletes one copy; a link inside it would be removed, never followed. */
    private fun erase(file: File) {
        if (file.isDirectory && file.canonicalFile == file.absoluteFile) file.listFiles()?.forEach(::erase)
        check(file.delete()) { "无法结束导入副本" }
    }

    private fun work(result: MethodChannel.Result, action: () -> Any?) {
        Thread {
            try {
                // An action with no result replies null; the codec cannot encode Unit.
                val value = action().takeUnless { it is Unit }
                activity.runOnUiThread { result.success(value) }
            } catch (e: Refused) {
                activity.runOnUiThread { result.error("refused", e.code, e.detail) }
            } catch (e: Exception) {
                activity.runOnUiThread { result.error("document_io", "${e.message}；暂存保留。可重新选择来源，或从存储维护继续保存已生成文件。", null) }
            }
        }.start()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "outputTree", "pickImport" -> {
                if (pending != null) { result.error("busy", "文件选择正在进行", null); return }
                picking = if (call.method == "outputTree") "output" else call.argument<String>("kind") ?: "file"
                val picker = when (picking) {
                    "output" -> Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    }
                    "folder" -> Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    "file", "images" -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        // Every type is listed: ebook MIME types vary between providers,
                        // so the extension is checked after the pick instead.
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = if (picking == "images") "image/*" else "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, picking == "images")
                    }
                    else -> { result.error("picker", "未知的导入方式", null); return }
                }
                pending = result
                try {
                    activity.startActivityForResult(picker, request)
                } catch (e: Exception) { pending = null; result.error("picker", e.message, null) }
            }
            "publish" -> work(result) {
                val job = call.argument<String>("job") ?: error("缺少保存任务")
                require(runCatching { UUID.fromString(job).toString() == job }.getOrDefault(false)) { "保存任务无效" }
                val name = safeName(call.argument<String>("name") ?: "")
                val tree = trees[job] ?: error("目录授权已失效，请重新选择保存目录")
                val source = File(File(root, "outputs/$job"), name)
                require(source.isFile && source.canonicalFile == source.absoluteFile) { "保存暂存不存在或路径无效" }
                publish(source, tree)
            }
            "pending" -> work(result) {
                File(root, "outputs").listFiles().orEmpty().flatMap { job ->
                    job.listFiles().orEmpty().filter {
                        it.isFile && !it.name.endsWith(".json") && !it.name.endsWith(".part") &&
                            !File(job, "${it.name}.published.json").exists()
                    }.map { mapOf("path" to it.canonicalPath, "name" to it.name, "bytes" to it.length()) }
                }
            }
            "retained" -> work(result) {
                var bytes = 0L
                var files = 0L
                val base = root.path + File.separator
                root.walkTopDown().onEnter { it == root || it.canonicalPath.startsWith(base) }
                    .onFail { _, error -> throw error }
                    .filter { it.isFile && it.canonicalPath.startsWith(base) }
                    .forEach { bytes += it.length(); files++ }
                mapOf("bytes" to bytes, "files" to files)
            }
            "retry" -> work(result) {
                val job = call.argument<String>("job") ?: error("缺少保存任务")
                require(runCatching { UUID.fromString(job).toString() == job }.getOrDefault(false)) { "保存任务无效" }
                val source = File(call.argument<String>("source") ?: "").canonicalFile
                val base = File(root, "outputs").canonicalPath + File.separator
                require(source.path.startsWith(base) && source.isFile && !source.name.endsWith(".json") && !source.name.endsWith(".part")) { "保存来源无效" }
                val tree = trees[job] ?: error("请重新选择保存目录")
                val destination = File(File(root, "outputs/$job"), "重试-${System.currentTimeMillis()}-${source.name}")
                val partial = File(destination.parentFile, "${destination.name}.part")
                source.copyTo(partial, overwrite = false)
                require(partial.renameTo(destination)) { "无法发布完整的保存暂存" }
                val uri = publish(destination, tree)
                // The old bytes remain. A receipt stops offering the same retry.
                File(source.parentFile, "${source.name}.published.json").writeText(JSONObject().put("reissued", uri).toString())
                uri
            }
            "takeIncoming" -> result.success(synchronized(incoming) { incoming.toList().also { incoming.clear() } })
            "release" -> work(result) { release(call.argument<List<String>>("paths") ?: emptyList()) }
            else -> result.notImplemented()
        }
    }

    fun onResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != request) return false
        val result = pending ?: return true
        pending = null
        if (resultCode != Activity.RESULT_OK || data == null) { result.success(null); return true }
        val mode = picking
        if (mode == "output" || mode == "folder") {
            val tree = data.data ?: run { result.success(null); return true }
            work(result) {
                if (mode == "folder") return@work listOf(copyTree(tree))
                val id = UUID.randomUUID().toString()
                val directory = File(root, "outputs/$id").apply { check(mkdirs()) }
                trees[id] = tree
                mapOf("job" to id, "path" to directory.canonicalPath)
            }
            return true
        }
        val picked = data.clipData?.let { clip -> (0 until clip.itemCount).map { clip.getItemAt(it).uri } }
            ?: listOfNotNull(data.data)
        if (picked.isEmpty()) { result.success(null); return true }
        work(result) { picked.map { copyIn(it, null, if (mode == "images") images else importable) } }
        return true
    }

    private fun safeName(value: String): String {
        require(value.isNotBlank() && value != "." && value != ".." &&
            value.none { it == '/' || it == '\\' || it == ':' || it.code < 32 }) { "文件名不安全" }
        return value
    }

    private fun digest(input: java.io.InputStream): String = input.use { stream ->
        val hash = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(65536)
        while (true) { val n = stream.read(buffer); if (n < 0) break; hash.update(buffer, 0, n) }
        hash.digest().joinToString("") { "%02x".format(it) }
    }

    private fun publish(source: File, tree: Uri): String {
        val resolver = activity.contentResolver
        val parent = Docs.buildDocumentUriUsingTree(tree, Docs.getTreeDocumentId(tree))
        val children = Docs.buildChildDocumentsUriUsingTree(tree, Docs.getTreeDocumentId(tree))
        resolver.query(children, arrayOf(Docs.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) require(!cursor.getString(0).equals(source.name, ignoreCase = true)) { "目标已存在，不会覆盖；请另选目录或文件名" }
        } ?: error("无法检查保存目录")
        val sha = digest(source.inputStream())
        val mime = when (source.extension.lowercase(Locale.ROOT)) {
            "cbz" -> "application/vnd.comicbook+zip"
            "zip" -> "application/zip"
            "aqb" -> "application/x-aquantum-backup"
            else -> error("不支持的保存类型")
        }
        val uri = Docs.createDocument(resolver, parent, mime, safeName(source.name)) ?: error("无法创建新文件")
        resolver.query(uri, arrayOf(Docs.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { cursor ->
            require(cursor.moveToFirst() && cursor.getString(0) == source.name) { "保存服务更改了文件名；新建文件和本地副本已保留，请另选目录" }
        } ?: error("无法核对新文件名")
        // Record the exact new URI before writing. Failures and partial targets stay.
        File(source.parentFile, "${source.name}.intent.json").writeText(JSONObject().put("uri", uri.toString()).put("sha256", sha).toString())
        resolver.openOutputStream(uri, "w")?.use { output -> source.inputStream().use { it.copyTo(output, 65536) } } ?: error("无法写入新文件")
        val actual = resolver.openInputStream(uri)?.let { digest(it) } ?: error("无法重新读取保存文件")
        require(actual == sha && digest(source.inputStream()) == sha) { "保存后校验不一致，源页保留" }
        File(source.parentFile, "${source.name}.published.json").writeText(JSONObject().put("uri", uri.toString()).put("sha256", sha).put("bytes", source.length()).toString())
        return uri.toString()
    }
}
