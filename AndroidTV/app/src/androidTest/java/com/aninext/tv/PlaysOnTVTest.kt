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
    private val website = Website(instrumentation.context.assets.open("test.mkv").readBytes())

    private inner class Phone {
        private val socket = Socket(InetAddress.getLoopbackAddress(), 47833).apply { soTimeout = 30_000 }
        private val input = DataInputStream(socket.getInputStream())
        private val line: SecureChannel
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
        fun read() = JSONObject(String(line.open(SecureChannel.read(input))))
        fun until(what: String, fits: (JSONObject) -> Boolean): JSONObject {
            val seen = mutableListOf<String>()
            val end = System.currentTimeMillis() + 60_000
            while (System.currentTimeMillis() < end) read().let { if (fits(it)) return it else seen.add(it.toString()) }
            throw AssertionError("No $what in $seen")
        }
        fun play(id: String, url: String, headers: JSONObject = JSONObject(), subtitles: JSONArray = JSONArray()) = send(JSONObject().put("type", "play").put("id", id).put("url", url).put("title", "Made up")
            .put("detail", "Episode 9").put("position", 3).put("headers", headers).put("subtitles", subtitles))
        fun close() = socket.close()
    }

    private class Website(private val video: ByteArray) {
        private val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        val url = "http://127.0.0.1:${server.localPort}/video.mkv"
        @Volatile var refused = 0
        init { thread(isDaemon = true) { while (true) { val next = runCatching { server.accept() }.getOrNull() ?: break; thread(isDaemon = true) { runCatching { answer(next) } } } } }
        private fun answer(socket: Socket) = socket.use {
            val lines = it.getInputStream().bufferedReader().let { reader -> generateSequence { reader.readLine() }.takeWhile { line -> line.isNotEmpty() }.toList() }
            val out = it.getOutputStream()
            if (" /video.mkv " in lines.first() && lines.none { line -> line.equals("Referer: https://site.example/", ignoreCase = true) }) {
                refused++
                out.write("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
                return@use
            }
            if (" /picked.srt " in lines.first()) {
                val text = "1\n00:00:00,000 --> 00:01:00,000\nPicked on the phone\n".toByteArray()
                out.write("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: ${text.size}\r\nConnection: close\r\n\r\n".toByteArray() + text)
                return@use
            }
            val from = lines.firstOrNull { line -> line.startsWith("Range: bytes=", ignoreCase = true) }?.substringAfter('=')?.substringBefore('-')?.toInt() ?: 0
            out.write("HTTP/1.1 206 Partial Content\r\nContent-Type: video/x-matroska\r\nAccept-Ranges: bytes\r\nContent-Length: ${video.size - from}\r\nContent-Range: bytes $from-${video.size - 1}/${video.size}\r\nConnection: close\r\n\r\n".toByteArray())
            out.write(video, from, video.size - from)
            out.flush()
        }
        fun close() = server.close()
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
            if (System.currentTimeMillis() > end) { picture("missing"); throw AssertionError("No $what on screen. Text track: ${shownText()}") }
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
        phone.play("a", website.url, JSONObject().put("Referer", "https://site.example/"))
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
        phone.play("c", website.url, JSONObject().put("Referer", "https://site.example/"),
            JSONArray().put(JSONObject().put("url", website.url.replace("video.mkv", "picked.srt")).put("selected", true)))
        phone.until("playing") { it.text("state") == "playing" && it.getDouble("position") > 3 }
        appears("picked line", 200, 290, 440, 355)
        picture("6-picked")
        assertTrue("${shownText()}", shownText().orEmpty().contains("aninext-0"))
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }

    @Test fun saysWhenALinkDoesNotLoad() {
        val phone = Phone()
        phone.play("b", website.url)
        assertEquals("source", phone.until("problem") { it.text("state") == "error" }.text("error"))
        assertTrue(website.refused > 0)
        Thread.sleep(500)
        picture("5-problem")
        assertNotNull(app.link.player)
        instrumentation.runOnMainSync { app.link.player?.finish() }
    }
}
