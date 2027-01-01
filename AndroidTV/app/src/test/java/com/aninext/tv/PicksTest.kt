package com.aninext.tv

import com.aninext.tv.link.NowPlaying
import com.aninext.tv.link.PlayRequest
import com.aninext.tv.link.TrackInfo
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PicksTest {
    private fun track(id: String, language: String?, name: String? = null, selected: Boolean = false, playable: Boolean = true, forced: Boolean = false) =
        TrackInfo(id, language, name, selected, playable, forced)

    @Test fun findsTheWishedSound() {
        val japanese = track("1", "jpn", selected = true)
        assertEquals("2", Picks.audio(listOf(japanese, track("2", "en-US")), "en")?.id)
        assertEquals("2", Picks.audio(listOf(japanese, track("2", null, "English 5.1")), "en")?.id)
        assertEquals("2", Picks.audio(listOf(japanese, track("2", "und", "Dub")), "en")?.id)
        assertEquals("2", Picks.audio(listOf(japanese, track("2", "ger")), "de")?.id)
        assertEquals("2", Picks.audio(listOf(japanese, track("2", null, "Track 2 - [Spanish]")), "es")?.id)
        assertNull("Only Japanese", Picks.audio(listOf(japanese), "en"))
        assertNull("Not asked", Picks.audio(listOf(japanese, track("2", "eng")), null))
        assertNull("Its language counts, not its name", Picks.audio(listOf(track("1", "jpn", "Japanese, for the English subtitles")), "en"))
    }

    @Test fun prefersWhatPlaysAndIsNoCommentary() {
        val all = listOf(track("1", "eng", "Director's Commentary"), track("2", "eng", "TrueHD", playable = false), track("3", "eng", "AAC"), track("4", "eng"))
        assertEquals("3", Picks.audio(all, "en")?.id)
        assertNull(Picks.audio(all.take(1), "en"))
        assertFalse("Said, so the other player can take it", Picks.audio(all.take(2), "en")!!.playable)
        assertEquals("The one that is on already", "4", Picks.audio(all.map { it.copy(selected = it.id == "4") }, "en")?.id)
    }

    @Test fun subtitlesGoWithTheSound() {
        val all = listOf(track("1", "eng", "Signs & Songs", selected = true), track("2", "spa", "Completos"), track("3", "eng", "Dialogue"))
        assertEquals("3", Picks.dialogue(all, "en")?.id)
        assertEquals("2", Picks.dialogue(all, "es")?.id)
        assertNull(Picks.dialogue(all, "fr"))
        assertEquals("1", Picks.signs(all, "en")?.id)
        assertNull("Dialogue isn't shown over sound that is understood", Picks.signs(all.drop(1), "en"))
        assertEquals("4", Picks.signs(listOf(track("4", "eng", forced = true)), "en")?.id)
        assertEquals("Better than none", "1", Picks.dialogue(all.take(1), "en")?.id)
    }

    @Test fun readsTheWishAndTellsTheTracks() {
        val asked = JSONObject().put("id", "a").put("url", "https://video.example/a.mkv").put("audio", "ja").put("understands", "en")
        assertEquals(listOf("ja", "en"), PlayRequest.from(asked)!!.let { listOf(it.audio, it.understands) })
        assertEquals("en", PlayRequest.from(asked.put("audio", "en").put("understands", JSONObject.NULL))!!.understands)
        assertNull(PlayRequest.from(JSONObject().put("id", "a").put("url", "https://video.example/a.mkv"))!!.audio)
        val on = NowPlaying("a", "Show", null, emptyList(), speed = 1.25, audio = listOf(track("0/1", "eng", "Dub", selected = true)), vlc = true).toMessage()
        assertEquals(1.25, on.getDouble("speed"), 0.0)
        assertEquals("vlc", on.getString("player"))
        val told = on.getJSONArray("audio").getJSONObject(0)
        assertEquals("0/1", told.getString("id"))
        assertTrue(told.getBoolean("selected") && told.isNull("channels"))
        assertEquals(0, on.getJSONArray("text").length())
    }
}
