package com.aninext.tv

import com.aninext.tv.link.Chapter
import com.aninext.tv.link.ChapterReader
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random

/** The files are parts of ones that ffmpeg made: everything but the video itself (make-chapter-files.sh). */
class ChapterReaderTest {
    private val expected = listOf(Chapter("Prologue", 0.0), Chapter("Opening", 2.0), Chapter("Épisode 話", 4.0), Chapter("Ending", 8.5))
    private var asked = 0L

    private fun reader(name: String): ChapterReader {
        val data = file(name)
        return ChapterReader { position, size ->
            asked += size
            if (position >= data.size) null else data.copyOfRange(position.toInt(), minOf(data.size.toLong(), position + size).toInt())
        }
    }
    /** The list of `front.mkv` behind 300 KB of video, with an index in front that says where. */
    private fun behind(): ByteArray {
        val front = file("front.mkv")
        val id = byteArrayOf(0x10, 0x43, 0xA7.toByte(), 0x70)
        // The second time: the index in front has the ID too.
        val places = (0..front.size - 4).filter { at -> id.indices.all { front[at + it] == id[it] } }
        val list = front.copyOfRange(places.last(), front.size)
        val video = byteArrayOf(0x1F, 0x43, 0xB6.toByte(), 0x75, 0x08, 0x04, 0x93.toByte(), 0xE0.toByte()).also { it[4] = 0x10 } + ByteArray(300_000)
        // Seek: the ID of what it points to, and its place as four bytes.
        val place = 5 + 17L + video.size
        val seek = byteArrayOf(0x4D, 0xBB.toByte(), 0x8E.toByte(), 0x53, 0xAB.toByte(), 0x84.toByte()) + id + byteArrayOf(0x53, 0xAC.toByte(), 0x84.toByte()) +
            ByteArray(4) { (place shr (24 - 8 * it)).toByte() }
        assertEquals(17, seek.size)
        val index = byteArrayOf(0x11, 0x4D, 0x9B.toByte(), 0x74, 0x91.toByte()) + seek
        val start = byteArrayOf(0x1A, 0x45, 0xDF.toByte(), 0xA3.toByte(), 0x80.toByte(), 0x18, 0x53, 0x80.toByte(), 0x67, 0x01) + ByteArray(7) { -1 }
        assertEquals(place, (index + video).size.toLong())
        return start + index + video + list
    }
    private fun file(name: String) = if (name == "behind.mkv") behind() else javaClass.getResourceAsStream("/$name")!!.readBytes()

    @Test fun matroskaInFrontOfTheVideo() = assertEquals(expected, reader("front.mkv").chapters())
    @Test fun matroskaBehindTheVideo() {
        assertEquals(expected, reader("behind.mkv").chapters())
        assertTrue("Only a little is asked for", asked < 200_000)
    }
    @Test fun mp4() = assertEquals(expected, reader("chapters.mp4").chapters())
    @Test fun aFileWithoutChapters() = assertTrue(reader("none.mkv").chapters().isEmpty())

    @Test fun brokenFilesGiveNothingOrLessButNeverFail() {
        val random = Random(1)
        for (name in listOf("front.mkv", "behind.mkv", "chapters.mp4")) {
            val whole = file(name)
            repeat(400) {
                val data = whole.copyOf(if (it % 4 == 0) random.nextInt(whole.size) else whole.size)
                if (data.isNotEmpty()) repeat(1 + random.nextInt(20)) { data[random.nextInt(minOf(data.size, 6000))] = random.nextInt(256).toByte() }
                ChapterReader { position, size -> if (position < 0 || position >= data.size) null else data.copyOfRange(position.toInt(), minOf(data.size.toLong(), position + size).toInt()) }.chapters()
            }
        }
    }
}
