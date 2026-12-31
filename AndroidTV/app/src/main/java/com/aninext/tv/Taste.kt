package com.aninext.tv

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import com.aninext.tv.link.PlayRequest

/** The languages heard and read last, so they needn't be chosen again for every episode. */
@OptIn(UnstableApi::class)
class Taste(context: Context) {
    private val store = context.getSharedPreferences("taste", Context.MODE_PRIVATE)

    fun apply(parameters: TrackSelectionParameters, request: PlayRequest): TrackSelectionParameters {
        val choice = parameters.buildUpon()
        store.getString(AUDIO, null)?.let { choice.setPreferredAudioLanguage(it) }
        // Subtitles picked on the phone come first.
        val picked = request.subtitles.firstOrNull { it.selected }
        val text = if (picked != null) picked.language else store.getString(TEXT, null)
        text?.let { choice.setPreferredTextLanguage(it) }
        return choice.build()
    }

    fun remember(tracks: Tracks) {
        if (tracks.isEmpty) return
        val edit = store.edit()
        selected(tracks, C.TRACK_TYPE_AUDIO)?.let { edit.putString(AUDIO, it) }
        if (tracks.containsType(C.TRACK_TYPE_TEXT)) edit.putString(TEXT, selected(tracks, C.TRACK_TYPE_TEXT))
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
    }
}
