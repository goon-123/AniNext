package com.aninext.tv

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.util.UnstableApi
import com.aninext.tv.link.PlayRequest
import com.aninext.tv.link.TrackInfo
import java.util.Locale

/** The languages heard and read last, so they needn't be chosen again for every episode. */
@OptIn(UnstableApi::class)
class Taste(context: Context) {
    private val store = context.getSharedPreferences("taste", Context.MODE_PRIVATE)

    /** What to listen to: the language chosen in AniNext, unless another was picked here for this title. */
    fun audio(request: PlayRequest): String? =
        if (request.audio != null && store.getString(SHOW, null) == request.title) store.getString(SHOW_AUDIO, null) ?: request.audio else request.audio

    /** What to read when the sound isn't understood. Null for nothing. */
    fun reading(request: PlayRequest): String? = when (val text = store.getString(TEXT, null)) {
        null -> request.understands ?: Locale.getDefault().language
        OFF -> null
        else -> text
    }

    /** Whether all subtitles were on last time, although the sound was understood. */
    val readsAlong get() = store.getBoolean(ALONG, false)

    fun apply(parameters: TrackSelectionParameters, request: PlayRequest): TrackSelectionParameters {
        val choice = parameters.buildUpon()
        (audio(request) ?: store.getString(AUDIO, null))?.let { choice.setPreferredAudioLanguage(it) }
        // Subtitles picked on the phone come first (PlayerActivity.showPicked).
        if (request.subtitles.any { it.selected }) return choice.build()
        // Nothing chosen on this TV yet: many files don't say which of their subtitles to show.
        val text = reading(request)
        if (text == null) choice.setIgnoredTextSelectionFlags(C.SELECTION_FLAG_FORCED.inv()) else choice.setPreferredTextLanguage(text)
        return choice.build()
    }

    fun remember(request: PlayRequest, audio: List<TrackInfo>, text: List<TrackInfo>, parameters: TrackSelectionParameters) {
        if (audio.isEmpty() && text.isEmpty()) return
        val heard = audio.firstOrNull { it.selected }
        val read = text.firstOrNull { it.selected }
        val edit = store.edit()
        heard?.language?.let { edit.putString(AUDIO, it) }
        if (request.audio != null && heard != null) {
            if (Picks.speaks(heard, request.audio)) {
                if (store.getString(SHOW, null) == request.title) edit.remove(SHOW).remove(SHOW_AUDIO)
            } else if (heard.language != null && Picks.audio(audio, request.audio) != null) {
                edit.putString(SHOW, request.title).putString(SHOW_AUDIO, heard.language)
            }
        }
        if (heard != null && Picks.speaks(heard, request.understands)) {
            // Few or no subtitles here say nothing about videos in other languages.
            if (text.isNotEmpty() && request.subtitles.none { it.selected }) edit.putBoolean(ALONG, read != null && !Picks.isSigns(read))
        } else {
            // "None" in the player's menu, and not only a video without this language.
            val off = C.TRACK_TYPE_TEXT in parameters.disabledTrackTypes || parameters.ignoredTextSelectionFlags and C.SELECTION_FLAG_DEFAULT != 0
            if (read != null) read.language?.let { edit.putString(TEXT, it) } else if (off && text.isNotEmpty()) edit.putString(TEXT, OFF)
        }
        edit.apply()
    }

    private companion object {
        const val AUDIO = "audio"
        const val TEXT = "text"
        const val OFF = "off"
        const val SHOW = "show"
        const val SHOW_AUDIO = "showAudio"
        const val ALONG = "along"
    }
}
