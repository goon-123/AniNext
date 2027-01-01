package com.aninext.tv

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.view.KeyEvent
import androidx.media3.common.C
import androidx.media3.ui.PlayerView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.aninext.tv.link.PairingCode
import com.aninext.tv.link.SecureChannel
import com.aninext.tv.link.text
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.DataInputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/** A phone and a website written for the test, both on the TV itself. The video is made up (make-test-video.sh). */
@RunWith(AndroidJUnit4::class)
class PlaysOnTVTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as TvApp
    private val website = Website { name -> instrumentation.context.assets.open(name).use { it.readBytes() } }

    private inner class Phone {
        private val socket = Socket(InetAddress.getLoopbackAddress(), 47833).apply { soTimeout = 30_000 }
        private val input = DataInputStream(socket.getInputStream())
        private val line: SecureChannel
        /** Everything the TV said so far. */
        private val heard = mutableListOf<JSONObject>()
        val hello: JSONObject
        init {
            val own = ByteArray(32) { it.toByte() }
            socket.getOutputStream().write("ANT1".toByteArray() + own)
            val answer = ByteArray(36).also { input.readFully(it) }
            // AniNext gets it from the link in the QR code.
            val secret = Uri.parse(app.link.pairingLink() ?: error("No address")).getQueryParameter("secret")
            assertEquals(PairingCode.text(app.link.secret()), secret)
            line = SecureChannel(app.link.secret(), own, answer.copyOfRange(4, 36), server = false)
            hello = read()
            send(JSONObject().put("type", "hello").put("protocol", 1))
        }
        fun send(message: JSONObject) = socket.getOutputStream().write(SecureChannel.frame(line.seal(message.toString().toByteArray())))
        fun read() = JSONObject(String(line.open(SecureChannel.read(input)))).also { heard.add(it) }
        fun until(what: String, before: Boolean = false, fits: (JSONObject) -> Boolean): JSONObject {
            if (before) heard.firstOrNull(fits)?.let { return it }
            val seen = mutableListOf<String>()
            val end = System.currentTimeMillis() + 60_000
            while (System.currentTimeMillis() < end) read().let { if (fits(it)) return it else seen.add(it.toString()) }
            throw AssertionError("No $what in $seen")
        }
        fun play(id: String, url: String, headers: JSONObject = JSONObject(), subtitles: JSONArray = JSONArray(), audio: String? = null, title: String = "Made up") = send(JSONObject().put("type", "play").put("id", id).put("url", url).put("title", title).put("audio", audio ?: JSONObject.NULL)
            .put("detail", "Episode 9").put("position", 3).put("headers", headers).put("subtitles", subtitles))
        fun close() = socket.close()
    }

    private class Website(private val file: (String) -> ByteArray) {
        private val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        fun url(name: String = "test.mkv") = "http://127.0.0.1:${server.localPort}/video/$name"
        private val files = mutableMapOf<String, ByteArray>()
        @Volatile var refused = 0
        init { thread(isDaemon = true) { while (true) { val next = runCatching { server.accept() }.getOrNull() ?: break; thread(isDaemon = true) { runCatching { answer(next) } } } } }
        private fun answer(socket: Socket) = socket.use {
            val lines = it.getInputStream().bufferedReader().let { reader -> generateSequence { reader.readLine() }.takeWhile { line -> line.isNotEmpty() }.toList() }
            val out = it.getOutputStream()
            val path = lines.first().split(' ')[1]
            if (path.startsWith("/video/") && lines.none { line -> line.equals("Referer: https://site.example/", ignoreCase = true) }) {
                refused++
                out.write("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
                return@use
            }
            if (path == "/picked.srt") {
                // A line every two seconds, as in a real file: a player may leave out one that began before it did.
                val text = (0 until 30).joinToString("") { "${it + 1}\n00:00:%02d,000 --> 00:00:%02d,900\nPicked on the phone\n\n".format(it * 2, it * 2 + 1) }.toByteArray()
                out.write("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: ${text.size}\r\nConnection: close\r\n\r\n".toByteArray() + text)
                return@use
            }
            val video = synchronized(files) { files.getOrPut(path) { file(path.substringAfterLast('/')) } }
            val from = lines.firstOrNull { line -> line.startsWith("Range: bytes=", ignoreCase = true) }?.substringAfter('=')?.substringBefore('-')?.toInt() ?: 0
            out.write("HTTP/1.1 206 Partial Content\r\nContent-Type: video/x-matroska\r\nAccept-Ranges: bytes\r\nContent-Length: ${video.size - from}\r\nContent-Range: bytes $from-${video.size - 1}/${video.size}\r\nConnection: close\r\n\r\n".toByteArray())
            out.write(video, from, video.size - from)
            out.flush()
        }
        fun close() = server.close()
    }

    private val asked get() = JSONObject().put("Referer", "https://site.example/")
    private fun playedByVlc(): Boolean {
        var vlc = false
        instrumentation.runOnMainSync { vlc = app.link.player!!.findViewById<PlayerView>(R.id.player).player is VlcPlayer }
        return vlc
    }
    private fun focused(): Int {
        var id = 0
        instrumentation.runOnMainSync { id = app.link.player!!.currentFocus?.id ?: 0 }
        return id
    }
    private fun press(key: Int) {
        instrumentation.sendKeyDownUpSync(key)
        Thread.sleep(400)
    }

    private fun picture(name: String) {
        val folder = File(app.getExternalFilesDir(null), "pictures").apply { mkdirs() }
        instrumentation.uiAutomation.takeScreenshot()?.let { shot -> File(folder, "$name.png").outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) } }
    }

    /** The text track on screen: its ID and language. */
    private fun shownText(): String? {
        var found: String? = null
        instrumentation.runOnMainSync {
            val tracks = app.link.player!!.findViewById<PlayerView>(R.id.player).player!!.currentTracks
            found = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_TEXT && it.isSelected }?.getTrackFormat(0)?.let { "${it.id} ${it.language}" }
        }
        return found
    }
    private fun allTracks(): String {
        var found = ""
        instrumentation.runOnMainSync {
            found = app.link.player!!.findViewById<PlayerView>(R.id.player).player!!.currentTracks.groups.joinToString { "${it.type} ${it.getTrackFormat(0).id} ${it.isSelected}" }
        }
        return found
    }
    /** The sign and the dialogue are the only white in the test picture. */
    private fun white(left: Int, top: Int, right: Int, bottom: Int): Int {
        val shot = instrumentation.uiAutomation.takeScreenshot().copy(Bitmap.Config.ARGB_8888, false)
        val scale = shot.width / 640f
        var count = 0
        for (x in (left * scale).toInt() until (right * scale).toInt()) for (y in (top * scale).toInt() until (bottom * scale).toInt()) {
            val color = shot.getPixel(x, y)
            if (Color.red(color) > 235 && Color.green(color) > 235 && Color.blue(color) > 235) count++
        }
        return count
    }
    private fun appears(what: String, left: Int, top: Int, right: Int, bottom: Int) {
        val end = System.currentTimeMillis() + 10_000
        while (white(left, top, right, bottom) < 150) {
            if (System.currentTimeMillis() > end) { picture("missing"); throw AssertionError("No $what on screen. Tracks: ${allTracks()}") }
            Thread.sleep(150)
        }
    }

    /** By the link AniNext asks the TV to open. */
    @Before fun openApp() {
        app.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("aninexttv://open")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        val end = System.currentTimeMillis() + 30_000
        while ((!app.link.visible || app.link.pairingLink() == null) && System.currentTimeMillis() < end) Thread.sleep(200)
        Thread.sleep(1_000)
    }
    @After fun close() = website.close()

    @Test fun playsWithTheAddonsHeadersAndKeepsThePlace() {
        instrumentation.runOnMainSync { app.link.forgetPhones() }
        Thread.sleep(500)
        picture("1-pairing")
        val phone = Phone()
        assertEquals(true, phone.hello.getBoolean("visible"))
        Thread.sleep(1_000)
        picture("2-ready")
        phone.play("a", website.url(), JSONObject().put("Referer", "https://site.example/"))
        assertEquals("a", phone.until("answer") { it.text("type") == "accepted" }.text("id"))
        phone.until("playing") { it.text("state") == "playing" }
        val later = phone.until("moving on") { it.text("state") == "playing" && it.getDouble("position") > 5 }
        assertEquals(60.0, later.getDouble("duration"), 1.0)
        appears("tilted sign", 50, 20, 260, 90)
        appears("line of dialogue", 200, 310, 440, 355)
        picture("3-playing")
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_CENTER)
        phone.until("pause") { it.text("state") == "paused" }
        Thread.sleep(500)
        picture("4-controls")
        val chapters = phone.until("chapters", before = true) { it.text("type") == "now" && it.getJSONArray("chapters").length() > 0 }.getJSONArray("chapters")
        assertEquals("[Prologue, Opening, Episode, Ending]", (0 until chapters.length()).map { chapters.getJSONObject(it).getString("title") }.toString())
        assertEquals(25.0, chapters.getJSONObject(2).getDouble("start"), 0.01)
        phone.send(JSONObject().put("type", "control").put("action", "seek").put("position", 40))
        phone.send(JSONObject().put("type", "control").put("action", "resume"))
        phone.until("the new place") { it.text("state") == "playing" && it.getDouble("position") > 40 }
        phone.close()

        // The phone sleeps while the video is left. It asks again later.
        instrumentation.runOnMainSync { app.link.player?.finish() }
        Thread.sleep(2_000)
        val again = Phone()
        val result = again.hello.getJSONArray("results").getJSONObject(0)
        assertEquals("a", result.text("id"))
        assertTrue("$result", result.getDouble("position") > 40 && result.getDouble("played") in 3.0..30.0)
        again.send(JSONObject().put("type", "collected").put("id", "a").put("revision", result.getInt("revision")))
        Thread.sleep(500)
        again.close()
        assertEquals(0, Phone().hello.getJSONArray("results").length())
    }

    @Test fun showsTheSubtitlesPickedOnThePhone() {
        val phone = Phone()
        phone.play("c", website.url(), JSONObject().put("Referer", "https://site.example/"),
            JSONArray().put(JSONObject().put("url", website.url().replace("video/test.mkv", "picked.srt")).put("selected", true)))
        phone.until("playing") { it.text("state") == "playing" && it.getDouble("position") > 3 }
        appears("picked line", 200, 290, 440, 355)
        picture("6-picked")
        assertTrue("${shownText()}", shownText().orEmpty().contains("aninext-0"))
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }

    @Test fun picksAChapterWithTheRemote() {
        val phone = Phone()
        phone.play("d", website.url(), asked)
        phone.until("chapters") { it.text("type") == "now" && it.getJSONArray("chapters").length() == 4 }
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        phone.until("pause") { it.text("state") == "paused" }
        press(KeyEvent.KEYCODE_DPAD_UP)
        if (focused() == R.id.other_player) press(KeyEvent.KEYCODE_DPAD_LEFT)
        assertEquals("Up leads to the buttons", R.id.chapters, focused())
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        Thread.sleep(500)
        picture("7-chapters")
        press(KeyEvent.KEYCODE_DPAD_DOWN)
        press(KeyEvent.KEYCODE_DPAD_DOWN)
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        phone.send(JSONObject().put("type", "control").put("action", "resume"))
        val there = phone.until("the chapter") { it.text("state") == "playing" && it.getDouble("position") > 20 }
        assertTrue("$there", there.getDouble("position") in 25.0..28.0)
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }

    /** Run by itself first, right after installing: what the first video in VLC would have to wait for. */
    @Test fun getsVlcsFontsReady() {
        val end = System.currentTimeMillis() + 180_000
        while (!VlcFonts.areReady(app)) {
            assertTrue("The fonts take too long", System.currentTimeMillis() < end)
            Thread.sleep(200)
        }
    }

    /** 10-bit H.264 with DTS sound: what most TVs can't decode, and many anime releases are. */
    @Test fun playsWithVlcWhatTheTVCannot() {
        val phone = Phone()
        phone.play("e", website.url("hi10p.mkv"), asked)
        val on = phone.until("moving on") { it.text("state") == "playing" && it.getDouble("position") > 5 }
        assertTrue(playedByVlc())
        assertEquals(60.0, on.getDouble("duration"), 1.0)
        appears("tilted sign", 50, 20, 260, 90)
        appears("line of dialogue", 200, 310, 440, 355)
        picture("8-vlc")
        assertEquals(4, phone.until("chapters", before = true) { it.text("type") == "now" && it.getJSONArray("chapters").length() > 0 }.getJSONArray("chapters").length())
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        phone.until("pause") { it.text("state") == "paused" }
        picture("9-vlc-controls")
        phone.send(JSONObject().put("type", "control").put("action", "seek").put("position", 40))
        phone.send(JSONObject().put("type", "control").put("action", "resume"))
        val there = phone.until("the new place") { it.text("state") == "playing" && it.getDouble("position") > 39 }
        assertTrue("$there", there.getDouble("position") < 45)
        instrumentation.runOnMainSync { app.link.player?.finish() }
        val result = phone.until("result") { it.text("state") == "stopped" }
        assertTrue("$result", result.getDouble("position") > 39)
    }

    private fun order(action: String, name: String? = null, value: Any? = null) = JSONObject().put("type", "control").put("action", action).apply { name?.let { put(it, value ?: JSONObject.NULL) } }
    private fun JSONObject.chosen(kind: String): String? {
        val list = optJSONArray(kind) ?: return null
        return (0 until list.length()).map { list.getJSONObject(it) }.firstOrNull { it.getBoolean("selected") }?.let { "${it.text("language")?.take(2)} ${it.text("name").orEmpty()}" } ?: "none"
    }
    private fun JSONObject.track(kind: String, name: String): String {
        val list = getJSONArray(kind)
        return (0 until list.length()).map { list.getJSONObject(it) }.first { name in it.text("name").orEmpty() || it.text("language").orEmpty().startsWith(name) }.getString("id")
    }

    /** English by itself and its signs, in both players, and what the phone's remote changes. */
    @Test fun startsInEnglishAndTakesOrdersFromThePhone() {
        app.getSharedPreferences("taste", 0).edit().clear().commit()
        val phone = Phone()
        phone.play("h", website.url("dual.mkv"), asked, audio = "en", title = "Two languages")
        fun hears(what: String, audio: String, text: String, vlc: Boolean = false) = phone.until(what) {
            it.text("type") == "now" && it.text("player") == (if (vlc) "vlc" else "own") && it.chosen("audio").orEmpty().startsWith(audio) && text in it.chosen("text").orEmpty()
        }
        val english = hears("English and signs", "en", "Signs")
        phone.until("moving on") { it.text("state") == "playing" && it.getDouble("position") > 4 }
        // Another language is chosen: the dialogue comes along.
        phone.send(order("audio", "track", english.track("audio", "j")))
        val japanese = hears("Japanese and dialogue", "j", "Dialogue")
        phone.send(order("text", "track"))
        hears("no subtitles", "j", "none")
        phone.send(order("text", "track", japanese.track("text", "Dialogue")))
        hears("dialogue again", "j", "Dialogue")
        phone.send(order("speed", "speed", 2))
        assertEquals(2.0, phone.until("speed") { it.text("type") == "now" && it.getDouble("speed") > 1 }.getDouble("speed"), 0.01)
        val start = phone.until("place") { it.text("state") == "playing" && it.text("type") == "state" }.getDouble("position")
        val began = System.currentTimeMillis()
        val end = phone.until("moving faster") { it.text("state") == "playing" && it.text("type") == "state" && it.getDouble("position") > start + 7 }.getDouble("position")
        val rate = (end - start) / ((System.currentTimeMillis() - began) / 1000.0)
        assertTrue("$rate times as fast", rate > 1.5)
        phone.send(order("speed", "speed", 5))
        phone.until("the fastest") { it.text("type") == "now" && it.getDouble("speed") == 5.0 }
        phone.send(order("speed", "speed", 1))

        // The next episode keeps what was chosen for this show. Another show is in English again.
        phone.play("i", website.url("dual.mkv"), asked, audio = "en", title = "Two languages")
        phone.until("the next one") { it.text("type") == "now" && it.text("id") == "i" && it.chosen("audio").orEmpty().startsWith("j") && "Dialogue" in it.chosen("text").orEmpty() }
        phone.play("j", website.url("dual.mkv"), asked, audio = "en", title = "Another show")
        phone.until("the other show") { it.text("type") == "now" && it.text("id") == "j" && it.chosen("audio").orEmpty().startsWith("en") && "Signs" in it.chosen("text").orEmpty() }
        phone.send(order("player", "player", "vlc"))
        val second = hears("English in VLC", "en", "Signs", vlc = true)
        phone.until("moving on in VLC") { it.text("state") == "playing" && it.getDouble("position") > 6 }
        assertTrue(playedByVlc())
        picture("13-dub-vlc")
        phone.send(order("audio", "track", second.track("audio", "j")))
        hears("Japanese in VLC", "j", "Dialogue", vlc = true)
        phone.send(order("speed", "speed", 1.5))
        phone.until("speed in VLC") { it.text("type") == "now" && it.getDouble("speed") == 1.5 }
        phone.send(order("speed", "speed", 5))
        phone.until("the fastest in VLC") { it.text("type") == "now" && it.getDouble("speed") == 5.0 }
        instrumentation.runOnMainSync { app.link.player?.finish() }
        app.getSharedPreferences("taste", 0).edit().clear().commit()
    }

    /** The file has subtitles of its own; the picked ones win. */
    @Test fun showsPickedSubtitlesWithVlcToo() {
        val phone = Phone()
        phone.play("f", website.url("hi10p.mkv"), asked, JSONArray().put(JSONObject().put("url", website.url().replace("video/test.mkv", "picked.srt")).put("selected", true)))
        phone.until("moving on") { it.text("state") == "playing" && it.getDouble("position") > 5 }
        assertTrue(playedByVlc())
        appears("picked line", 200, 290, 440, 355)
        picture("10-vlc-picked")
        assertTrue(allTracks(), shownText().orEmpty().startsWith("vlc-text-"))
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }

    /** One after the other, as when changing streams: the player before is still ending. */
    @Test fun playsAnOldFileAgainAndAgain() {
        val phone = Phone()
        for (time in 1..3) {
            phone.play("old-$time", website.url("old.wmv"), asked)
            phone.until("moving on, time $time") { it.text("id") == "old-$time" && it.text("state") == "playing" && it.getDouble("position") > 5 }
            assertTrue(playedByVlc())
        }
        picture("12-old")
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }

    @Test fun playsHevcWithTheTVsOwnPlayer() {
        val phone = Phone()
        phone.play("g", website.url("hevc.mkv"), asked)
        phone.until("moving on") { it.text("state") == "playing" && it.getDouble("position") > 5 }
        assertEquals(false, playedByVlc())
        picture("11-hevc")
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }

    @Test fun saysWhenALinkDoesNotLoad() {
        val phone = Phone()
        phone.play("b", website.url())
        assertEquals("source", phone.until("problem") { it.text("state") == "error" }.text("error"))
        assertTrue(website.refused > 0)
        Thread.sleep(500)
        picture("5-problem")
        assertNotNull(app.link.player)
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }
}
