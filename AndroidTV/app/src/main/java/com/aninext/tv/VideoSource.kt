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
import com.aninext.tv.link.PlayRequest
import okhttp3.OkHttpClient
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
