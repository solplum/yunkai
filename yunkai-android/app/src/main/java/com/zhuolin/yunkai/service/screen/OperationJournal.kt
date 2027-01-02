package com.zhuolin.yunkai.service.screen

import java.io.File
import java.io.FileOutputStream
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption

data class PendingOperation(val planId: String, val index: Int, val targetPkg: String = "", val action: String = "")

interface OperationJournal {
    fun read(): PendingOperation?
    fun arm(operation: PendingOperation)
    fun clear()
}

internal class MemoryOperationJournal : OperationJournal {
    private var current: PendingOperation? = null
    override fun read(): PendingOperation? = current
    override fun arm(operation: PendingOperation) { current = operation }
    override fun clear() { current = null }
}

private fun syncDirectory(dir: File) {
    try {
        FileChannel.open(dir.toPath(), StandardOpenOption.READ).use { it.force(true) }
    } catch (e: java.nio.file.AccessDeniedException) {
        if (!System.getProperty("os.name").orEmpty().startsWith("Windows", ignoreCase = true)) throw e
    }
}

/** Stores only plan id, step number, package and action type, never input or page content. */
internal class FileOperationJournal(
    private val file: File,
    private val syncDir: (File) -> Unit = ::syncDirectory,
) : OperationJournal {
    override fun read(): PendingOperation? {
        if (!file.exists()) return null
        val parts = file.readText(Charsets.UTF_8).split('\n')
        val operation = when {
            parts.size == 4 && parts[0] == "yunkai-operation-v1" && parts[3].isEmpty() ->
                PendingOperation(parts[1], parts[2].toInt())
            parts.size == 6 && parts[0] == "yunkai-operation-v2" && parts[5].isEmpty() ->
                PendingOperation(parts[1], parts[2].toInt(), parts[3], parts[4])
            else -> throw IllegalArgumentException("invalid operation journal")
        }
        validate(operation)
        return operation
    }

    override fun arm(operation: PendingOperation) {
        validate(operation)
        writeAndSync(file, "yunkai-operation-v2\n${operation.planId}\n${operation.index}\n${operation.targetPkg}\n${operation.action}\n")
    }

    override fun clear() {
        val dir = requireNotNull(file.parentFile)
        // The pending marker remains until the resolution is durable. If the final
        // directory sync fails, a crash may resurrect the pending marker, which is safe.
        writeAndSync(File(dir, file.name + ".resolved"), "yunkai-operation-resolved-v1\n")
        Files.deleteIfExists(file.toPath())
        try { syncDir(dir) } catch (_: Exception) { /* resolution was already synced */ }
    }

    private fun writeAndSync(destination: File, contents: String) {
        val dir = requireNotNull(destination.parentFile)
        require(dir.isDirectory || dir.mkdirs())
        val tmp = File(dir, destination.name + ".tmp")
        FileOutputStream(tmp).use { stream ->
            stream.write(contents.toByteArray(Charsets.UTF_8))
            stream.fd.sync()
        }
        Files.move(tmp.toPath(), destination.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        syncDir(dir)
    }

    private fun validate(operation: PendingOperation) {
        require(operation.planId.matches(Regex("[a-zA-Z0-9-]{1,80}")) && operation.index >= 0)
        require(operation.targetPkg.isEmpty() || operation.targetPkg.matches(Regex("[a-zA-Z0-9_.]{1,255}")))
        require(operation.action in setOf("", "tap", "long_press", "swipe", "input", "ime_action", "wait", "open_app", "back", "home", "finished"))
    }
}
