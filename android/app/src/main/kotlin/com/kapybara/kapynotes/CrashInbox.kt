package com.kapybara.kapynotes

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.util.UUID
import java.util.zip.GZIPInputStream

/**
 * A crash file Dart reads on the next open. Only a kind, a signal or an
 * exception class, and stack lines. An exception's own words, an ANR's view
 * tree, a tombstone's memory and logs, and [ApplicationExitInfo.getDescription]
 * never get written. From Android 12 a native trace is a protobuf; only the
 * crashing thread's library frames are kept.
 *
 * The card cannot wait on MetricKit: that report can arrive a day later, and
 * a crash at start still has to be on the opening after it.
 */
internal class TraceParts(val signal: String?, val lines: List<String>)

object CrashInbox {
    private const val channelName = "kapynotes/crashes"
    private val typePattern = Regex("^[A-Za-z0-9][A-Za-z0-9._]{0,79}$")
    private val idPattern =
        Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
    private val javaLine =
        Regex("""^\s*at\s+[\w.$<>]+\(([^():\s]+\.(?:kt|java|kts)):(\d+)\)""")
    private val nativeLine = Regex("""\bpc\s+([0-9a-fA-F]{1,16})\s+(\S+)""")
    private val signalLine = Regex("""\bsignal\s+\d+\s+\((SIG[A-Z]{3,8})\)""")
    private val signalName = Regex("""^SIG[A-Z]{3,8}$""")
    private val library = Regex("""\.(so|dylib|dll|exe)$""", RegexOption.IGNORE_CASE)

    private var inbox: File? = null
    private var installed = false
    private var debuggable = false

    fun install(context: Context) {
        val files = context.applicationContext.filesDir
        val crashes = File(files, "crashes")
        val incoming = File(crashes, "inbox")
        crashes.mkdirs()
        incoming.mkdirs()
        inbox = incoming
        debuggable =
            (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (!installed) {
            installed = true
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, error ->
                writeJava(error)
                previous?.uncaughtException(thread, error)
            }
        }
        readExitInfo(context.applicationContext)
        if (debuggable && System.getenv("KAPYNOTES_CRASH") == "segv") {
            android.os.Process.sendSignal(android.os.Process.myPid(), 11)
        }
    }

    /**
     * Debug builds only. A launch extra names the crash to raise so a proof
     * can open the card on the next start. Release builds ignore it.
     */
    fun probe(mode: String?) {
        if (!debuggable) return
        when (mode) {
            "java" -> throw RuntimeException("probe")
            "segv" -> android.os.Process.sendSignal(android.os.Process.myPid(), 11)
            "anr" -> Thread.sleep(30_000)
        }
    }

    fun register(messenger: BinaryMessenger) {
        if (inbox == null) return
        MethodChannel(messenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> result.success(readInbox())
                "ack" -> {
                    deleteAcked(call.arguments)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun writeJava(error: Throwable) {
        val type = typeOf(error.javaClass.name) ?: return
        val lines = error.stackTrace.take(32).mapNotNull { frame ->
            val file = frame.fileName ?: return@mapNotNull null
            if (!file.endsWith(".java") && !file.endsWith(".kt") && !file.endsWith(".kts")) {
                return@mapNotNull null
            }
            "at ${frame.className}.${frame.methodName}($file:${frame.lineNumber})"
        }
        write(
            id = UUID.randomUUID().toString(),
            kind = "closed",
            signal = null,
            type = type,
            lines = lines,
        )
    }

    private fun readExitInfo(context: Context) {
        if (Build.VERSION.SDK_INT < 30) return
        val manager = context.getSystemService(ActivityManager::class.java) ?: return
        val exits = try {
            manager.getHistoricalProcessExitReasons(context.packageName, 0, 16)
        } catch (_: Throwable) {
            return
        }
        val seen = readSeen()
        var newest = seen
        var allWrote = true
        for (exit in exits) {
            if (exit.timestamp <= seen) continue
            val kind = when (exit.reason) {
                ApplicationExitInfo.REASON_CRASH -> "closed"
                ApplicationExitInfo.REASON_CRASH_NATIVE -> "native"
                ApplicationExitInfo.REASON_ANR -> "unresponsive"
                else -> null
            } ?: continue
            val bytes = readTraceBytes(exit)
            val parsed = traceParts(bytes, kind == "native")
            val signal = if (kind == "native") {
                parsed.signal ?: signalFromStatus(exit)
            } else {
                null
            }
            if (kind == "native" && signal == null) continue
            val type = if (kind == "closed") {
                javaType(String(bytes, Charsets.UTF_8).take(256 * 1024)) ?: "Error"
            } else {
                null
            }
            val wrote = write(
                id = idFor(exit.timestamp, exit.reason),
                kind = kind,
                signal = signal,
                type = type,
                lines = parsed.lines,
            )
            if (!wrote) {
                allWrote = false
                continue
            }
            if (exit.timestamp > newest) newest = exit.timestamp
        }
        if (allWrote && newest > seen) writeSeen(newest)
    }

    private fun signalFromStatus(exit: ApplicationExitInfo): String? {
        if (Build.VERSION.SDK_INT < 30) return null
        return when (exit.status) {
            4 -> "SIGILL"
            5 -> "SIGTRAP"
            6 -> "SIGABRT"
            7 -> "SIGBUS"
            8 -> "SIGFPE"
            11 -> "SIGSEGV"
            else -> null
        }
    }

    private fun readTraceBytes(exit: ApplicationExitInfo): ByteArray {
        if (Build.VERSION.SDK_INT < 30) return ByteArray(0)
        return try {
            exit.traceInputStream?.use { readCapped(it, 1024 * 1024) } ?: ByteArray(0)
        } catch (_: Throwable) {
            ByteArray(0)
        }
    }

    private fun readCapped(input: InputStream, cap: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(8192)
        var left = cap
        while (left > 0) {
            val n = input.read(buf, 0, minOf(buf.size, left))
            if (n < 0) break
            out.write(buf, 0, n)
            left -= n
        }
        return out.toByteArray()
    }

    /**
     * Stack lines a report may keep. A native tombstone from Android 12 is a
     * protobuf: memory, logs, abort text and paths stay in the bytes and are
     * not copied into the lines. Older text tombstones and ANR dumps fall
     * through to the line filter.
     */
    internal fun traceParts(bytes: ByteArray, native: Boolean): TraceParts {
        val raw = gunzip(bytes)
        if (!native) {
            return TraceParts(null, stackLines(String(raw, Charsets.UTF_8).take(256 * 1024)))
        }
        // A protobuf tag can itself be a printable byte, so a text-looking
        // head with no stack lines is still tried as a tombstone.
        if (looksLikeText(raw)) {
            val text = String(raw, Charsets.UTF_8).take(256 * 1024)
            val signal = signalLine.find(text)?.groupValues?.getOrNull(1)
            val lines = stackLines(text)
            if (signal != null || lines.isNotEmpty()) return TraceParts(signal, lines)
        }
        protoParts(raw)?.let { return it }
        val text = String(raw, Charsets.UTF_8).take(256 * 1024)
        return TraceParts(signalLine.find(text)?.groupValues?.getOrNull(1), stackLines(text))
    }

    internal fun frameJson(line: String): String? = frameOf(line)

    private fun gunzip(bytes: ByteArray): ByteArray {
        if (bytes.size < 2 || bytes[0] != 0x1f.toByte() || bytes[1] != 0x8b.toByte()) {
            return bytes
        }
        return try {
            GZIPInputStream(ByteArrayInputStream(bytes)).use { readCapped(it, 1024 * 1024) }
        } catch (_: Throwable) {
            bytes
        }
    }

    private fun looksLikeText(bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        val b = bytes[0].toInt() and 0xff
        return b == 9 || b == 10 || b == 13 || b in 32..126
    }

    private fun protoParts(bytes: ByteArray): TraceParts? {
        val top = parseFields(bytes) ?: return null
        var tid = -1L
        var signal: String? = null
        val threads = ArrayList<Pair<Long, ByteArray>>()
        var sawThread = false
        for (field in top) {
            when (field.number) {
                6 -> if (field.wire == 0) tid = field.value
                10 -> if (field.wire == 2) signal = signalOf(field.payload)
                16 -> if (field.wire == 2) {
                    sawThread = true
                    val value = mapValue(field.payload) ?: continue
                    threads.add(mapKey(field.payload) to value)
                }
            }
        }
        if (signal == null && !sawThread) return null
        val thread = threads.firstOrNull { it.first == tid }?.second
            ?: threads.firstOrNull { libraryLines(it.second).isNotEmpty() }?.second
        return TraceParts(signal, if (thread == null) emptyList() else libraryLines(thread))
    }

    private fun signalOf(payload: ByteArray): String? {
        for (field in parseFields(payload) ?: return null) {
            if (field.number != 2 || field.wire != 2) continue
            val name = field.payload.toString(Charsets.UTF_8)
            if (signalName.matches(name)) return name
        }
        return null
    }

    private fun mapKey(entry: ByteArray): Long {
        for (field in parseFields(entry) ?: return -1) {
            if (field.number == 1 && field.wire == 0) return field.value
        }
        return -1
    }

    private fun mapValue(entry: ByteArray): ByteArray? {
        for (field in parseFields(entry) ?: return null) {
            if (field.number == 2 && field.wire == 2) return field.payload
        }
        return null
    }

    private fun libraryLines(thread: ByteArray): List<String> {
        val lines = ArrayList<String>()
        for (field in parseFields(thread) ?: return lines) {
            if (field.number != 4 || field.wire != 2) continue
            val line = libraryLine(field.payload) ?: continue
            lines.add(line)
            if (lines.size == 32) break
        }
        return lines
    }

    private fun libraryLine(frame: ByteArray): String? {
        var rel: Long? = null
        var file: String? = null
        for (field in parseFields(frame) ?: return null) {
            if (field.number == 1 && field.wire == 0) rel = field.value
            else if (field.number == 6 && field.wire == 2) file = field.payload.toString(Charsets.UTF_8)
        }
        if (rel == null || file == null) return null
        val base = file.substringAfterLast('/').substringAfterLast('\\')
        if (!library.containsMatchIn(base) || !moduleOk(base)) return null
        return "pc ${hexOffset(rel)} $base"
    }

    private fun hexOffset(value: Long): String {
        return value.toULong().toString(16).trimStart('0').ifEmpty { "0" }
    }

    private fun parseFields(buf: ByteArray, start: Int = 0, end: Int = buf.size): List<ProtoField>? {
        if (start < 0 || end > buf.size || start > end) return null
        val out = ArrayList<ProtoField>()
        var i = start
        while (i < end) {
            val tag = readVarint(buf, i, end) ?: return out
            i = tag.next
            val number = (tag.value ushr 3).toInt()
            val wire = (tag.value and 7).toInt()
            if (number <= 0) return out
            when (wire) {
                0 -> {
                    val v = readVarint(buf, i, end) ?: return out
                    i = v.next
                    out.add(ProtoField(number, 0, v.value, ByteArray(0)))
                }
                1 -> {
                    if (i + 8 > end) return out
                    i += 8
                }
                2 -> {
                    val len = readVarint(buf, i, end) ?: return out
                    i = len.next
                    val n = len.value
                    if (n < 0 || n > (end - i).toLong()) return out
                    val size = n.toInt()
                    out.add(ProtoField(number, 2, 0, buf.copyOfRange(i, i + size)))
                    i += size
                }
                5 -> {
                    if (i + 4 > end) return out
                    i += 4
                }
                else -> return out
            }
        }
        return out
    }

    private fun readVarint(buf: ByteArray, at: Int, limit: Int): Varint? {
        var value = 0L
        var shift = 0
        var i = at
        while (i < limit && shift < 64) {
            val b = buf[i].toInt() and 0xff
            i++
            value = value or ((b and 0x7f).toLong() shl shift)
            if (b and 0x80 == 0) return Varint(value, i)
            shift += 7
        }
        return null
    }

    private class ProtoField(
        val number: Int,
        val wire: Int,
        val value: Long,
        val payload: ByteArray,
    )

    private class Varint(val value: Long, val next: Int)

    private fun javaType(trace: String): String? {
        for (line in trace.lineSequence()) {
            val trimmed = line.trim()
            if (trimmed.startsWith("at ") || trimmed.isEmpty()) continue
            val head = trimmed.substringBefore(':').substringBefore(' ').replace('$', '.')
            val type = typeOf(head)
            if (type != null && (type.endsWith("Exception") || type.endsWith("Error"))) {
                return type
            }
        }
        return null
    }

    private fun stackLines(trace: String): List<String> {
        val lines = mutableListOf<String>()
        for (line in trace.lineSequence()) {
            if (lines.size >= 32) break
            if (javaLine.containsMatchIn(line) || nativeLine.containsMatchIn(line)) {
                lines.add(line.trim())
            }
        }
        return lines
    }

    private fun write(
        id: String,
        kind: String,
        signal: String?,
        type: String?,
        lines: List<String>,
    ): Boolean {
        val dir = inbox ?: return false
        if (!idPattern.matches(id)) return false
        val frames = StringBuilder()
        var count = 0
        for (line in lines) {
            val frame = frameOf(line) ?: continue
            if (count > 0) frames.append(',')
            frames.append(frame)
            if (++count == 32) break
        }
        val body = StringBuilder()
        body.append("{\"id\":\"").append(id).append("\",\"kind\":\"").append(kind).append('"')
        if (signal != null) body.append(",\"signal\":\"").append(signal).append('"')
        if (type != null) body.append(",\"type\":\"").append(type).append("\",\"code\":\"unknown\"")
        body.append(",\"frames\":[").append(frames).append("]}")
        return try {
            File(dir, "$id.json").writeText(body.toString())
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun frameOf(line: String): String? {
        val java = javaLine.find(line)
        if (java != null) {
            val name = java.groupValues[1]
            val number = java.groupValues[2].toIntOrNull() ?: return null
            if (!moduleOk(name) || number < 0) return null
            return "{\"module\":\"$name\",\"offset\":\"${number.toString(16)}\"}"
        }
        val native = nativeLine.find(line) ?: return null
        val base = native.groupValues[2].substringAfterLast('/').substringAfterLast('\\')
        if (!library.containsMatchIn(base) || !moduleOk(base)) return null
        val offset = native.groupValues[1].trimStart('0').ifEmpty { "0" }.lowercase()
        return "{\"module\":\"$base\",\"offset\":\"$offset\"}"
    }

    private fun typeOf(raw: String): String? {
        val name = raw.replace('$', '.')
        return if (typePattern.matches(name)) name else null
    }

    private fun moduleOk(name: String): Boolean {
        if (name.isEmpty() || name.length > 64) return false
        if (!name[0].isLetterOrDigit()) return false
        return name.all { it.isLetterOrDigit() || it == '.' || it == '_' || it == '+' || it == '-' }
    }

    private fun idFor(stamp: Long, reason: Int): String {
        val hex = "%016x%08x".format(stamp, reason) + "c0ffee00"
        val chars = hex.take(32).toCharArray()
        chars[12] = '4'
        chars[16] = '8'
        val body = String(chars)
        return body.substring(0, 8) + "-" + body.substring(8, 12) + "-" +
            body.substring(12, 16) + "-" + body.substring(16, 20) + "-" +
            body.substring(20)
    }

    private fun seenFile(): File? {
        val dir = inbox?.parentFile ?: return null
        return File(dir, "exits.txt")
    }

    private fun readSeen(): Long {
        return try {
            seenFile()?.readText()?.trim()?.toLongOrNull() ?: 0L
        } catch (_: Throwable) {
            0L
        }
    }

    private fun writeSeen(stamp: Long) {
        try {
            seenFile()?.writeText(stamp.toString())
        } catch (_: Throwable) {
        }
    }

    private fun readInbox(): List<String> {
        val dir = inbox ?: return emptyList()
        return dir.listFiles()?.mapNotNull { file ->
            if (!file.name.endsWith(".json") || file.length() <= 0L || file.length() >= 65536) {
                return@mapNotNull null
            }
            try {
                val text = file.readText()
                if (text.contains('\u0000')) null else text
            } catch (_: Throwable) {
                null
            }
        } ?: emptyList()
    }

    private fun deleteAcked(arguments: Any?) {
        val dir = inbox ?: return
        val ids = arguments as? List<*> ?: return
        for (item in ids) {
            val id = item as? String ?: continue
            if (!idPattern.matches(id)) continue
            File(dir, "$id.json").delete()
        }
    }
}
