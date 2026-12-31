package com.aninext.tv.link

import org.json.JSONArray
import org.json.JSONObject

data class SubtitleTrack(val url: String, val language: String?, val selected: Boolean)

/** One video AniNext asks for. It has private links in it: never store or log it. */
data class PlayRequest(
    val id: String,
    val url: String,
    val title: String,
    val detail: String?,
    val filename: String?,
    /** In seconds. */
    val position: Double,
    val headers: Map<String, String>,
    val subtitles: List<SubtitleTrack>,
) {
    companion object {
        /** Null when it isn't something this app can open. */
        fun from(json: JSONObject): PlayRequest? {
            val id = json.text("id") ?: return null
            val url = json.text("url")?.takeIf(::isWeb) ?: return null
            val headers = json.optJSONObject("headers")?.let { map ->
                map.keys().asSequence().filter { name -> name.isNotBlank() && name.all { it.code in 33..126 && it != ':' } }
                    .associateWith { map.optString(it) }
                    .filterValues { value -> value.all { it == '\t' || it.code in 32..126 } }
            }.orEmpty()
            val tracks = json.optJSONArray("subtitles") ?: JSONArray()
            return PlayRequest(
                id = id, url = url, title = json.text("title") ?: "AniNext", detail = json.text("detail"), filename = json.text("filename"),
                position = json.optDouble("position", 0.0).takeIf { it.isFinite() && it > 0 } ?: 0.0,
                headers = headers,
                subtitles = (0 until tracks.length()).mapNotNull { index ->
                    val track = tracks.optJSONObject(index) ?: return@mapNotNull null
                    SubtitleTrack(track.text("url")?.takeIf(::isWeb) ?: return@mapNotNull null, track.text("language"), track.optBoolean("selected"))
                },
            )
        }

        private fun isWeb(link: String) = link.startsWith("https://", ignoreCase = true) || link.startsWith("http://", ignoreCase = true)
    }
}

fun JSONObject.text(name: String): String? = if (isNull(name)) null else optString(name).takeIf { it.isNotBlank() }

/** What is on, for a remote on the phone: its name, its chapters and how far it is. No link. */
data class NowPlaying(val id: String, val title: String, val detail: String?, val chapters: List<Chapter>, val state: String = "loading", val position: Double = 0.0, val duration: Double? = null) {
    fun toMessage(): JSONObject = JSONObject().put("type", "now").put("id", id).put("title", title).put("detail", detail ?: JSONObject.NULL)
        .put("chapters", JSONArray(chapters.map { JSONObject().put("title", it.title ?: JSONObject.NULL).put("start", it.start) }))
        .put("state", state).put("position", position).put("duration", duration ?: JSONObject.NULL)
}

/** Where a video stopped, kept until the phone that asked for it has collected it. No link and no title. */
data class WatchResult(
    val id: String,
    val position: Double,
    val duration: Double?,
    /** Seconds really played, not skipped. */
    val played: Double,
    /** This TV's clock, in milliseconds. */
    val updatedAt: Long,
    /** Counts up with every change, so an answer for an older state doesn't remove a newer one. */
    val revision: Int,
) {
    /** The two clocks may differ: a phone is told how long ago it was, not when. */
    fun toMessage(now: Long): JSONObject = JSONObject().put("id", id).put("position", position).put("duration", duration ?: JSONObject.NULL)
        .put("played", played).put("age", maxOf(0L, now - updatedAt) / 1000.0).put("revision", revision)

    fun toStored(): JSONObject = JSONObject().put("id", id).put("position", position).put("duration", duration ?: JSONObject.NULL)
        .put("played", played).put("updatedAt", updatedAt).put("revision", revision)

    companion object {
        fun fromStored(json: JSONObject): WatchResult? {
            val id = json.text("id") ?: return null
            return WatchResult(id, json.optDouble("position", 0.0), if (json.isNull("duration")) null else json.optDouble("duration"),
                json.optDouble("played", 0.0), json.optLong("updatedAt"), json.optInt("revision"))
        }
    }
}

/** The results still waiting, newest last. */
class ResultBook(private var entries: List<WatchResult> = emptyList()) {
    val waiting: List<WatchResult> get() = entries

    fun record(id: String, position: Double, duration: Double?, played: Double, now: Long) {
        val last = entries.lastOrNull { it.id == id }
        val next = WatchResult(id, position, duration, played, now, (last?.revision ?: 0) + 1)
        entries = (entries.filter { it.id != id } + next).takeLast(LIMIT)
    }

    /** True when it was still the newest state and is gone now. */
    fun collected(id: String, revision: Int): Boolean {
        val before = entries.size
        entries = entries.filterNot { it.id == id && it.revision == revision }
        return entries.size != before
    }

    fun clear() { entries = emptyList() }

    /** A phone that never comes back shouldn't keep the service running. */
    fun hasRecent(now: Long, within: Long): Boolean = entries.any { now - it.updatedAt < within }

    fun encoded(): String = JSONArray(entries.map { it.toStored() }).toString()

    companion object {
        const val LIMIT = 50
        fun decode(text: String?): ResultBook {
            val list = runCatching { JSONArray(text ?: "[]") }.getOrDefault(JSONArray())
            return ResultBook((0 until list.length()).mapNotNull { list.optJSONObject(it)?.let(WatchResult::fromStored) })
        }
    }
}
