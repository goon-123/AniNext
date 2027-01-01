package com.aninext.tv.link

/** A part of a video, such as "Opening". Times are in seconds. */
data class Chapter(val title: String?, val start: Double)

/**
 * Finds the chapters in a Matroska (.mkv, .webm) or MP4 file, which Media3 doesn't read.
 * [read] gives up to `size` bytes from a place in the file, or null when it can't; only the
 * few parts that matter are asked for, never the video.
 */
class ChapterReader(private val read: (position: Long, size: Int) -> ByteArray?) {
    fun chapters(): List<Chapter> {
        val head = read(0, HEAD) ?: return emptyList()
        val found = when {
            head.size > 8 && number(head, 0, 4) == 0x1A45DFA3L -> matroska(head)
            head.size > 12 && String(head, 4, 4, Charsets.ISO_8859_1) == "ftyp" -> mp4()
            else -> emptyList()
        }
        return found.filter { it.start.isFinite() && it.start >= 0 }.sortedBy { it.start }.distinctBy { it.start }.take(MOST)
            // One chapter from the start is only the video itself.
            .let { if (it.size == 1 && it[0].start < 1) emptyList() else it }
    }

    // Matroska: elements of an ID, a size and a body, one inside the other.

    private class Element(val id: Long, val start: Int, val end: Int, /** Null when the file doesn't say. */ val size: Long?)

    private fun element(data: ByteArray, at: Int, limit: Int = data.size): Element? {
        if (at >= limit) return null
        val idLength = Integer.numberOfLeadingZeros(data[at].toInt() and 0xff) - 23
        val sizeAt = at + idLength
        if (idLength > 4 || sizeAt >= limit) return null
        val first = data[sizeAt].toInt() and 0xff
        val length = Integer.numberOfLeadingZeros(first) - 23
        val start = sizeAt + length
        if (length > 8 || start > limit) return null
        var size = (first and ((1 shl (8 - length)) - 1)).toLong()
        var unknown = size == ((1 shl (8 - length)) - 1).toLong()
        for (index in sizeAt + 1 until start) {
            val byte = data[index].toLong() and 0xff
            if (byte != 0xffL) unknown = false
            size = size shl 8 or byte
        }
        return Element(number(data, at, idLength), start, if (unknown || size > limit - start) limit else start + size.toInt(), size.takeUnless { unknown })
    }

    private fun children(data: ByteArray, parent: Element): List<Element> {
        val found = mutableListOf<Element>()
        var at = parent.start
        while (found.size < 4096) {
            val next = element(data, at, parent.end) ?: break
            found += next
            at = next.end
        }
        return found
    }

    private fun matroska(head: ByteArray): List<Chapter> {
        val header = element(head, 0) ?: return emptyList()
        val segment = element(head, header.end)?.takeIf { it.id == 0x18538067L } ?: return emptyList()
        // The places in the index count from the start of the segment's body.
        val indexes = ArrayDeque<Long>()
        val seen = mutableSetOf<Long>()
        fun follow(data: ByteArray, index: Element): Long? {
            for (seek in children(data, index)) {
                if (seek.id != 0x4DBBL) continue
                val parts = children(data, seek)
                val id = parts.firstOrNull { it.id == 0x53ABL }?.let { number(data, it.start, it.end - it.start) }
                val place = parts.firstOrNull { it.id == 0x53ACL }?.let { number(data, it.start, it.end - it.start) } ?: continue
                if (place < 0) continue
                if (id == 0x1043A770L) return segment.start + place
                if (id == 0x114D9B74L && seen.add(place)) indexes += segment.start + place
            }
            return null
        }
        for (part in children(head, segment)) {
            when (part.id) {
                0x114D9B74L -> follow(head, part)?.let { return at(it) }
                0x1043A770L -> return if (part.size == (part.end - part.start).toLong()) editions(head, part) else at(part.start - 12L)
                0x1F43B675L -> break
            }
        }
        repeat(3) {
            val place = indexes.removeFirstOrNull() ?: return emptyList()
            val data = read(place, HEAD) ?: return emptyList()
            element(data, 0)?.takeIf { it.id == 0x114D9B74L }?.let { index -> follow(data, index)?.let { return at(it) } }
        }
        return emptyList()
    }

    private fun at(place: Long): List<Chapter> {
        var data = read(maxOf(0, place), HEAD) ?: return emptyList()
        // Asked for a little early when only its body's place was known.
        val from = (0..12).firstOrNull { element(data, it)?.id == 0x1043A770L } ?: return emptyList()
        var part = element(data, from) ?: return emptyList()
        val size = part.size ?: return emptyList()
        if (size > LARGEST) return emptyList()
        if (part.start + size > data.size) {
            data = read(maxOf(0, place), (part.start + size).toInt()) ?: return emptyList()
            part = element(data, from) ?: return emptyList()
        }
        return editions(data, part)
    }

    private fun editions(data: ByteArray, part: Element): List<Chapter> {
        val editions = children(data, part).filter { it.id == 0x45B9L }
        fun flag(edition: Element, id: Long) = children(data, edition).any { it.id == id && number(data, it.start, it.end - it.start) == 1L }
        val edition = editions.firstOrNull { flag(it, 0x45DBL) } ?: editions.firstOrNull { !flag(it, 0x45BDL) } ?: return emptyList()
        return children(data, edition).filter { it.id == 0xB6L }.mapNotNull { atom ->
            val fields = children(data, atom)
            fun value(id: Long) = fields.firstOrNull { it.id == id }?.let { number(data, it.start, it.end - it.start) }
            if (value(0x98) == 1L || value(0x4598) == 0L) return@mapNotNull null
            val start = value(0x91) ?: return@mapNotNull null
            Chapter(clean(fields.firstOrNull { it.id == 0x80L }?.let { display ->
                children(data, display).firstOrNull { it.id == 0x85L }?.let { String(data, it.start, it.end - it.start, Charsets.UTF_8) }
            }), start / 1e9)
        }
    }

    // MP4: boxes of a size and a name. The list is a "chpl" box, as most tools write it.

    private fun mp4(): List<Chapter> {
        val moov = box(0, Long.MAX_VALUE, "moov") ?: return emptyList()
        val udta = box(moov.first, moov.second, "udta") ?: return emptyList()
        val list = box(udta.first, udta.second, "chpl") ?: return emptyList()
        val data = read(list.first, minOf(LARGEST.toLong(), list.second - list.first).toInt()) ?: return emptyList()
        if (data.size < 9) return emptyList()
        var at = if (data[0].toInt() == 0) 5 else 9
        val found = mutableListOf<Chapter>()
        repeat(data[at - 1].toInt() and 0xff) {
            if (at + 9 > data.size) return found
            val end = at + 9 + (data[at + 8].toInt() and 0xff)
            if (end > data.size) return found
            found += Chapter(clean(String(data, at + 9, end - at - 9, Charsets.UTF_8)), number(data, at, 8) / 1e7)
            at = end
        }
        return found
    }

    /** Where the body of the first box with this name starts and ends. */
    private fun box(from: Long, to: Long, name: String): Pair<Long, Long>? {
        var at = from
        repeat(200) {
            if (at + 8 > to) return null
            val head = read(at, 16)?.takeIf { it.size >= 8 } ?: return null
            var size = number(head, 0, 4)
            var body = at + 8
            if (size == 1L && head.size == 16) { size = number(head, 8, 8); body += 8 }
            val end = if (size == 0L) to else at + size
            if (end < body || end > to) return null
            if (String(head, 4, 4, Charsets.ISO_8859_1) == name) return body to end
            at = end
        }
        return null
    }

    private fun number(data: ByteArray, at: Int, length: Int): Long {
        if (length !in 0..8) return -1
        var value = 0L
        for (index in at until at + length) value = value shl 8 or (data[index].toLong() and 0xff)
        return value
    }

    private fun clean(text: String?): String? = text?.trim { it <= ' ' || it == '\u0000' }?.filterNot { it.isISOControl() }?.take(120)?.takeIf { it.isNotBlank() }

    private companion object {
        const val HEAD = 64 * 1024
        const val LARGEST = 1024 * 1024
        const val MOST = 100
    }
}
