package com.aninext.tv

import com.aninext.tv.link.Chapter
import com.aninext.tv.link.NowPlaying
import com.aninext.tv.link.PlayRequest
import com.aninext.tv.link.ResultBook
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MessagesTest {
    @Test fun readsWhatAniNextSends() {
        val request = PlayRequest.from(JSONObject("""{"type":"play","id":"a","url":"https://video.example/a.mkv?x=1%2B2","title":"Fixture","detail":"Episode 9",
            "position":125.5,"headers":{"Referer":"https://site.example/","Bad Name":"x","Broken":"a\nb"},
            "subtitles":[{"url":"https://video.example/en.srt","language":"English","selected":true},{"url":"file:///etc/passwd"}]}"""))!!
        assertEquals("https://video.example/a.mkv?x=1%2B2", request.url)
        assertEquals(125.5, request.position, 0.0)
        assertEquals(mapOf("Referer" to "https://site.example/"), request.headers)
        assertEquals(1, request.subtitles.size)
        assertTrue(request.subtitles[0].selected)
    }

    @Test fun onlyWebLinksAreOpened() {
        for (url in listOf("file:///sdcard/a.mkv", "content://x/y", "intent://x", "")) {
            assertNull(PlayRequest.from(JSONObject().put("id", "a").put("url", url)))
        }
        assertNull(PlayRequest.from(JSONObject().put("url", "https://video.example/a.mkv")))
        val odd = PlayRequest.from(JSONObject("""{"id":"a","url":"http://192.0.2.4:8080/a.mkv","position":-5,"title":null}"""))!!
        assertEquals(0.0, odd.position, 0.0)
        assertEquals("AniNext", odd.title)
    }

    @Test fun aResultWaitsUntilItsNewestStateIsCollected() {
        var book = ResultBook()
        book.record("a", 10.0, 1440.0, 10.0, now = 1_000)
        book.record("a", 20.0, null, 20.0, now = 2_000)
        book = ResultBook.decode(book.encoded())
        assertEquals(1, book.waiting.size)
        assertNull(book.waiting[0].duration)
        assertFalse(book.collected("a", 1))
        assertEquals(3.0, book.waiting[0].toMessage(5_000).getDouble("age"), 0.0)
        assertTrue(book.hasRecent(5_000, 4_000))
        assertFalse(book.hasRecent(50_000, 4_000))
        assertTrue(book.collected("a", 2))
        assertTrue(book.waiting.isEmpty())
        repeat(80) { book.record("$it", 1.0, null, 1.0, it.toLong()) }
        assertEquals(ResultBook.LIMIT, book.waiting.size)
        assertEquals("79", book.waiting.last().id)
        assertTrue(ResultBook.decode("not json").waiting.isEmpty())
    }

    @Test fun onlyTimeReallyPlayedCounts() {
        val clock = WatchClock()
        clock.playing(true, 1_000)
        clock.playing(true, 2_000)
        assertEquals(4.0, clock.seconds(5_000), 0.0)
        clock.playing(false, 5_000)
        clock.playing(false, 9_000)
        clock.playing(true, 10_000)
        assertEquals(5.0, clock.seconds(11_000), 0.0)
        clock.reset()
        assertEquals(0.0, clock.seconds(20_000), 0.0)
    }

    @Test fun aSignInInALinkBecomesAHeaderForItsOwnServer() {
        val signIn = LinkSignIn.parse("https://torbox:a%2Bb%40c@dav.example/My%20Show/a.mkv?x=@y")!!
        assertEquals("https://dav.example/My%20Show/a.mkv?x=@y", signIn.link)
        assertEquals("torbox", signIn.user)
        assertEquals("a+b@c", signIn.password)
        assertEquals("dav.example", signIn.host)
        assertFalse(signIn.toString().contains("a+b"))
        assertNull(LinkSignIn.parse("https://video.example/a@b.mkv"))
        assertEquals("video.example:8443", LinkSignIn.host("https://Video.example:8443?x"))
    }

    @Test fun tellsAPhoneWhatIsOn() {
        val on = NowPlaying("a", "Show", null, listOf(Chapter("Opening", 28.5), Chapter(null, 118.0)), "paused", 30.0, 1440.0).toMessage()
        assertEquals("now", on.getString("type"))
        assertEquals("paused", on.getString("state"))
        assertEquals(28.5, on.getJSONArray("chapters").getJSONObject(0).getDouble("start"), 0.0)
        assertTrue(on.getJSONArray("chapters").getJSONObject(1).isNull("title") && on.isNull("detail"))
    }
}
