package com.aninext.tv

import android.content.Context
import android.net.Uri
import android.util.Base64
import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import com.aninext.tv.link.Chapter
import com.aninext.tv.link.ChapterReader
import com.aninext.tv.link.PlayRequest
import com.aninext.tv.link.Relay
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

/** How a video is fetched: with its add-on's headers, and a sign-in that is part of its link. */
@OptIn(UnstableApi::class)
object VideoSource {
    // OkHttp drops Authorization when a server sends it on to another one, which TorBox does.
    private val client by lazy {
        OkHttpClient.Builder().connectTimeout(20, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).build()
    }

    fun factory(context: Context, request: PlayRequest): DataSource.Factory {
        val subtitles = request.subtitles.map { it.url }.toSet()
        val own = LinkSignIn.parse(request.url)
        val video = headers(request)
        val web = ResolvingDataSource.Factory(OkHttpDataSource.Factory(client)) { spec ->
            val address = spec.uri.toString()
            when {
                address in subtitles -> spec
                // The sign-in in a link is for its own server only.
                own != null && LinkSignIn.host(address) != own.host -> spec.withAdditionalHeaders(request.headers)
                else -> spec.withAdditionalHeaders(video)
            }
        }
        return DefaultDataSource.Factory(context, web)
    }

    /** For the second player, which can't send headers itself: the video, then its subtitles. */
    fun relay(request: PlayRequest): Relay = Relay(
        client,
        listOf(Relay.Source(withoutSignIn(request.url).toString(), headers(request), "video" + ending(request.filename ?: request.url, ".mkv"))) +
            request.subtitles.mapIndexed { index, track -> Relay.Source(track.url, emptyMap(), "aninext-$index" + ending(track.url, ".srt")) },
    )

    /** A list of small files instead of one file. Their links count from the list's own, so it can't go through the relay. */
    fun isList(request: PlayRequest): Boolean = ending(request.url, "") in setOf(".m3u8", ".mpd")

    private fun ending(name: String, otherwise: String): String =
        name.substringBefore('?').substringBefore('#').substringAfterLast('/').substringAfterLast('.', "").lowercase()
            .takeIf { it.length in 2..5 && it.all { letter -> letter in 'a'..'z' || letter in '0'..'9' } }?.let { ".$it" } ?: otherwise

    /** The chapters of a video. Reads a few small parts of it, so not on the main thread. */
    fun chapters(request: PlayRequest): List<Chapter> {
        if (isList(request)) return emptyList()
        val link = withoutSignIn(request.url).toString()
        val headers = headers(request)
        return runCatching {
            ChapterReader { position, size ->
                val part = Request.Builder().url(link)
                headers.forEach { (name, value) -> part.header(name, value) }
                part.header("Accept-Encoding", "identity").header("Range", "bytes=$position-${position + size - 1}")
                client.newCall(part.build()).execute().use { answer ->
                    val body = answer.body?.byteStream()
                    // A server without parts sends everything: good only for the start.
                    if (body == null || !(answer.code == 206 || answer.code == 200 && position == 0L)) return@use null
                    val data = ByteArray(size)
                    var filled = 0
                    while (filled < size) {
                        val count = body.read(data, filled, size - filled)
                        if (count < 0) break
                        filled += count
                    }
                    data.copyOf(filled)
                }
            }.chapters()
        }.getOrDefault(emptyList())
    }

    private fun headers(request: PlayRequest): Map<String, String> {
        val signIn = LinkSignIn.parse(request.url) ?: return request.headers
        val value = "Basic " + Base64.encodeToString("${signIn.user}:${signIn.password}".toByteArray(), Base64.NO_WRAP)
        return request.headers.filterKeys { !it.equals("Authorization", ignoreCase = true) } + ("Authorization" to value)
    }

    fun withoutSignIn(link: String): Uri = Uri.parse(LinkSignIn.parse(link)?.link ?: link)

    fun subtitleType(link: String): String {
        val path = link.substringBefore('?').substringBefore('#').lowercase()
        return when {
            path.endsWith(".vtt") || path.endsWith(".webvtt") -> MimeTypes.TEXT_VTT
            path.endsWith(".ass") || path.endsWith(".ssa") -> MimeTypes.TEXT_SSA
            path.endsWith(".ttml") || path.endsWith(".dfxp") -> MimeTypes.APPLICATION_TTML
            // Most subtitle add-ons give links without an ending, to SubRip files.
            else -> MimeTypes.APPLICATION_SUBRIP
        }
    }
}
