package com.aninext.tv

import com.aninext.tv.link.TrackInfo
import java.util.Locale

/** Which sound and which subtitles fit what the person asked for in AniNext. */
object Picks {
    private val aside = Regex("\\b(commentary|comments?|description|descriptive|audio description|isolated)\\b", RegexOption.IGNORE_CASE)
    private val signs = Regex("\\b(signs?|songs?|forced|s ?& ?s)\\b", RegexOption.IGNORE_CASE)
    /** ISO 639-2 has two codes for some languages; files use either. */
    private val twins = mapOf("ger" to "deu", "fre" to "fra", "chi" to "zho", "dut" to "nld", "gre" to "ell", "rum" to "ron", "cze" to "ces", "may" to "msa", "per" to "fas", "slo" to "slk")

    /** The same code for "en", "eng" and "en-US". Null when a file doesn't say, or says something else. */
    fun language(code: String?): String? {
        val main = code?.trim()?.lowercase(Locale.ROOT)?.substringBefore('-')?.substringBefore('_')?.takeIf { it.length in 2..3 && it != "und" && it != "mul" && it != "zxx" } ?: return null
        return twins[main] ?: runCatching { Locale(main).isO3Language }.getOrNull()?.takeIf { it.isNotEmpty() } ?: main
    }

    /** By its code, or by its name when it has none: "English 5.1", "Eng Dub". */
    fun speaks(track: TrackInfo, wish: String?): Boolean {
        val wished = language(wish) ?: return false
        language(track.language)?.let { return it == wished }
        val name = track.name ?: return false
        val words = Regex("[\\p{L}]+").findAll(name.lowercase(Locale.ROOT)).map { it.value }.toSet()
        return Locale(wished.takeIf { it != "eng" } ?: "en").getDisplayLanguage(Locale.ENGLISH).lowercase(Locale.ROOT) in words ||
            wished in words || wished == "eng" && "dub" in words
    }

    fun isAside(track: TrackInfo) = track.aside || track.name?.let(aside::containsMatchIn) == true
    /** Only what is written in the picture, and songs: for people who understand the sound. */
    fun isSigns(track: TrackInfo) = track.forced || track.name?.let(signs::containsMatchIn) == true

    /** The sound in the wished language, or null when the video hasn't got it. Never a commentary while there is another. */
    fun audio(tracks: List<TrackInfo>, wish: String?): TrackInfo? {
        val fitting = tracks.filter { speaks(it, wish) && !isAside(it) }.ifEmpty { return null }
        val playable = fitting.filter { it.playable }.ifEmpty { fitting }
        return playable.firstOrNull { it.selected } ?: playable.first()
    }

    /** Subtitles for somebody who doesn't understand the sound. */
    fun dialogue(tracks: List<TrackInfo>, language: String?): TrackInfo? {
        val fitting = tracks.filter { it.playable && speaks(it, language) }
        val full = fitting.filterNot(::isSigns)
        return full.firstOrNull { it.selected } ?: full.firstOrNull { !isAside(it) } ?: full.firstOrNull() ?: fitting.firstOrNull()
    }

    /** Subtitles for somebody who does: signs and songs, if the video has them apart. */
    fun signs(tracks: List<TrackInfo>, language: String?): TrackInfo? =
        tracks.firstOrNull { it.playable && isSigns(it) && (speaks(it, language) || language(it.language) == null) }
}
