package ai.flutterclaw.fc_native.sandbox

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.util.zip.GZIPOutputStream
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UnpackerTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val root by lazy { File(folder.root, "root") }

    private class Archive {
        private val bytes = ByteArrayOutputStream()

        fun add(name: String, type: Char, content: String = "", link: String = "", mode: Int = 0x1A4) = apply {
            val data = content.toByteArray()
            val header = ByteArray(512)
            fun put(offset: Int, text: String) = text.toByteArray().copyInto(header, offset)
            put(0, name)
            put(100, "%07o".format(mode))
            put(124, "%011o".format(data.size))
            put(148, "        ")
            header[156] = type.code.toByte()
            put(157, link)
            put(257, "ustar")
            put(148, "%06o\u0000 ".format(header.sumOf { it.toInt() and 0xFF }))
            bytes.write(header)
            bytes.write(data)
            bytes.write(ByteArray((512 - data.size % 512) % 512))
        }

        fun stream(): ByteArrayInputStream {
            val zipped = ByteArrayOutputStream()
            GZIPOutputStream(zipped).use {
                it.write(bytes.toByteArray())
                it.write(ByteArray(1024))
            }
            return ByteArrayInputStream(zipped.toByteArray())
        }
    }

    private fun unpack(archive: Archive) = Unpacker(root).unpack(archive.stream())

    @Test
    fun `files, directories, links and permissions`() {
        unpack(
            Archive()
                .add("./", '5', mode = 0x1ED)
                .add("bin/", '5', mode = 0x16D)
                .add("bin/busybox", '0', "program", mode = 0x1ED)
                .add("bin/sh", '2', link = "/bin/busybox")
                .add("bin/ash", '1', link = "bin/busybox"),
        )
        assertEquals("program", File(root, "bin/busybox").readText())
        assertEquals("/bin/busybox", Files.readSymbolicLink(File(root, "bin/sh").toPath()).toString())
        assertEquals("program", File(root, "bin/ash").readText())
        fun mode(name: String) = PosixFilePermissions.toString(Files.getPosixFilePermissions(File(root, name).toPath()))
        assertEquals("rwxr-xr-x", mode("bin/busybox"))
        // The archive says r-xr-xr-x, but apk has to write there.
        assertEquals("rwxr-xr-x", mode("bin"))
    }

    @Test
    fun `long names`() {
        val name = "a".repeat(90) + "/" + "b".repeat(120)
        val record = "path=$name\n"
        val length = generateSequence(record.toByteArray().size + 3) { it + 1 }
            .first { "$it $record".toByteArray().size == it }
        unpack(Archive().add("pax", 'x', "$length $record").add("short", '0', "x").add("last", '0', "y"))
        assertEquals("x", File(root, name).readText())
        assertEquals("y", File(root, "last").readText())
        assertFalse(File(root, "short").exists())
    }

    @Test
    fun `names that leave the directory are refused`() {
        for (name in listOf("../evil", "a/../../evil", "/etc/evil")) {
            assertFailsWith<IOException>(name) { unpack(Archive().add(name, '0', "x")) }
        }
        assertFalse(File(folder.root, "evil").exists())
    }

    @Test
    fun `nothing is written through a link`() {
        val outside = folder.newFolder("outside")
        assertFailsWith<IOException> {
            unpack(Archive().add("link", '2', link = outside.path).add("link/evil", '0', "x"))
        }
        assertTrue(outside.list()!!.isEmpty())
        root.deleteRecursively()
        // A file that takes the place of a link does not write to its target either.
        val target = File(outside, "target").apply { writeText("old") }
        unpack(Archive().add("file", '2', link = target.path).add("file", '0', "new"))
        assertEquals("old", target.readText())
        assertEquals("new", File(root, "file").readText())
    }

    @Test
    fun `hard links lead to files of the archive only`() {
        val secret = folder.newFile("secret").apply { writeText("s") }
        for (link in listOf("../secret", secret.path, "missing")) {
            assertFailsWith<IOException>(link) { unpack(Archive().add("a", '1', link = link)) }
        }
        assertFailsWith<IOException> {
            unpack(Archive().add("a", '2', link = secret.path).add("b", '1', link = "a"))
        }
    }

    @Test
    fun `devices, damaged headers and cut archives are refused`() {
        assertFailsWith<IOException> { unpack(Archive().add("null", '3')) }
        val whole = Archive().add("a", '0', "x".repeat(5000)).stream().readBytes()
        assertFailsWith<IOException> { Unpacker(root).unpack(ByteArrayInputStream(whole.copyOf(40))) }
    }

    @Test
    fun `a cancellation stops it`() {
        val cancel = CancelSignal().apply { cancel() }
        assertFailsWith<CancelledException> { Unpacker(root).unpack(Archive().add("a", '0', "x").stream(), cancel) }
        assertFalse(File(root, "a").exists())
    }
}
