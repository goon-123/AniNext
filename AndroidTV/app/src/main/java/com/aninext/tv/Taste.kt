package com.aninext.tv

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import com.aninext.tv.link.PlayRequest
import java.util.Locale

/** The languages heard and read last, so they needn't be chosen again for every episode. */
@OptIn(UnstableApi::class)
class Taste(context: Context) {
    private val store = context.getSharedPreferences("taste", Context.MODE_PRIVATE)

    fun apply(parameters: TrackSelectionParameters, request: PlayRequest): TrackSelectionParameters {
        val choice = parameters.buildUpon()
        store.getString(AUDIO, null)?.let { choice.setPreferredAudioLanguage(it) }
        // Subtitles picked on the phone come first (PlayerActivity.showPicked).
        if (request.subtitles.any { it.selected }) return choice.build()
        when (val text = store.getString(TEXT, null)) {
            // Nothing chosen on this TV yet: many files don't say which of their subtitles to show.
            null -> choice.setPreferredTextLanguage(Locale.getDefault().language)
            OFF -> choice.setIgnoredTextSelectionFlags(C.SELECTION_FLAG_FORCED.inv())
            else -> choice.setPreferredTextLanguage(text)
        }
        return choice.build()
    }

    fun remember(tracks: Tracks, parameters: TrackSelectionParameters) {
        if (tracks.isEmpty) return
        val edit = store.edit()
        selected(tracks, C.TRACK_TYPE_AUDIO)?.let { edit.putString(AUDIO, it) }
        val text = selected(tracks, C.TRACK_TYPE_TEXT)
        // "None" in the player's menu, and not only a video without this language.
        val off = C.TRACK_TYPE_TEXT in parameters.disabledTrackTypes || parameters.ignoredTextSelectionFlags and C.SELECTION_FLAG_DEFAULT != 0
        if (text != null) edit.putString(TEXT, text) else if (off && tracks.containsType(C.TRACK_TYPE_TEXT)) edit.putString(TEXT, OFF)
        edit.apply()
    }

    private fun selected(tracks: Tracks, type: Int): String? {
        for (group in tracks.groups) {
            if (group.type != type || !group.isSelected) continue
            for (index in 0 until group.length) if (group.isTrackSelected(index)) return group.getTrackFormat(index).language
        }
        return null
    }

    private companion object {
        const val AUDIO = "audio"
        const val TEXT = "text"
        const val OFF = "off"
    }
}
