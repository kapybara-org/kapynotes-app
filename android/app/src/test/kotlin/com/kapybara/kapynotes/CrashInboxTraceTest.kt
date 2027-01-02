package com.kapybara.kapynotes

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CrashInboxTraceTest {
    @Test
    fun protobufKeepsOnlyTheCrashingThreadsLibraries() {
        val parsed = CrashInbox.traceParts(tombstone(), native = true)
        val stored = parsed.lines.mapNotNull { CrashInbox.frameJson(it) }.joinToString()

        assertEquals("SIGSEGV", parsed.signal)
        assertTrue(stored.contains("\"module\":\"libc.so\""))
        assertTrue(stored.contains("\"offset\":\"dc627\""))
        assertTrue(stored.contains("\"module\":\"libapp.so\""))
        assertFalse(stored.contains("secret.so"))
        assertFalse(stored.contains("Welcome"))
        assertFalse(stored.contains("Coffee"))
        assertFalse(stored.contains("12.40"))
        assertFalse(stored.contains("Oats"))
        assertFalse(stored.contains("Pastries"))
        assertFalse(stored.contains("probe"))
        assertFalse(stored.contains("/data/"))
        assertFalse(stored.contains("/home/"))
        assertFalse(stored.contains("/apex/"))
        assertFalse(stored.contains("6.50"))
        assertFalse(stored.contains("3.99"))

        val withoutArch = tombstone().copyOfRange(2, tombstone().size)
        val fallback = CrashInbox.traceParts(withoutArch, native = true)
        assertEquals("SIGSEGV", fallback.signal)
        assertTrue(fallback.lines.any { it.contains("libc.so") })
    }

    @Test
    fun textTombstoneAndAnrKeepOnlyStackLines() {
        val text = """
            signal 11 (SIGSEGV), code 0 (SI_USER)
            #00 pc 00000000000dc627  /apex/com.android.runtime/lib64/bionic/libc.so (kill+7)
            Welcome to Kapy Notes
            Coffee: 12.40
            Pastries: 6.50
        """.trimIndent()
        val native = CrashInbox.traceParts(text.toByteArray(), native = true)
        val nativeStored = native.lines.mapNotNull { CrashInbox.frameJson(it) }.joinToString()
        assertEquals("SIGSEGV", native.signal)
        assertTrue(nativeStored.contains("\"module\":\"libc.so\""))
        assertTrue(nativeStored.contains("\"offset\":\"dc627\""))
        assertFalse(nativeStored.contains("Welcome"))
        assertFalse(nativeStored.contains("/apex/"))
        assertFalse(nativeStored.contains("Coffee"))

        val anr = """
            DALVIK THREADS (1):
            Welcome to Kapy Notes
            at android.app.ActivityThread.main(ActivityThread.java:8000)
            Coffee: 12.40
            Oats: 3.99
        """.trimIndent()
        val lines = CrashInbox.traceParts(anr.toByteArray(), native = false).lines
        val stored = lines.mapNotNull { CrashInbox.frameJson(it) }.joinToString()
        assertEquals(1, lines.size)
        assertTrue(stored.contains("\"module\":\"ActivityThread.java\""))
        assertTrue(stored.contains("\"offset\":\"1f40\""))
        assertFalse(stored.contains("Welcome"))
        assertFalse(stored.contains("Coffee"))
        assertFalse(stored.contains("Oats"))
    }

    private fun tombstone(): ByteArray {
        val crashing = thread(
            listOf(
                frame(0xdc627, "/apex/com.android.runtime/lib64/bionic/libc.so"),
                frame(2, "/home/sanjay/secret/libapp.so"),
                frame(3, "/data/data/com.kapybara.kapynotes/files/Welcome to Kapy Notes.txt"),
            ),
        )
        val other = thread(listOf(frame(9, "secret.so")))
        val signal = fieldVarint(1, 11) + fieldString(2, "SIGSEGV")
        return fieldVarint(1, 3) +
            fieldVarint(6, 42) +
            fieldBytes(10, signal) +
            fieldString(14, "Welcome to Kapy Notes Coffee: 12.40 Oats: 3.99 probe") +
            fieldBytes(16, mapEntry(99, other)) +
            fieldBytes(16, mapEntry(42, crashing)) +
            fieldString(18, "Pastries: 6.50")
    }

    private fun frame(rel: Long, file: String): ByteArray {
        return fieldVarint(1, rel) + fieldString(6, file)
    }

    private fun thread(frames: List<ByteArray>): ByteArray {
        var body = ByteArray(0)
        for (item in frames) body += fieldBytes(4, item)
        return body
    }

    private fun mapEntry(key: Long, value: ByteArray): ByteArray {
        return fieldVarint(1, key) + fieldBytes(2, value)
    }

    private fun fieldVarint(field: Int, n: Long): ByteArray = tag(field, 0) + varint(n)

    private fun fieldString(field: Int, text: String): ByteArray = fieldBytes(field, text.toByteArray())

    private fun fieldBytes(field: Int, data: ByteArray): ByteArray {
        return tag(field, 2) + varint(data.size.toLong()) + data
    }

    private fun tag(field: Int, wire: Int): ByteArray = varint(((field shl 3) or wire).toLong())

    private fun varint(n: Long): ByteArray {
        val out = ArrayList<Byte>()
        var value = n
        do {
            var b = (value and 0x7f).toInt()
            value = value ushr 7
            if (value != 0L) b = b or 0x80
            out.add(b.toByte())
        } while (value != 0L)
        return out.toByteArray()
    }
}
