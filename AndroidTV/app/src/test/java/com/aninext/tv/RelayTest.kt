package com.aninext.tv

import com.aninext.tv.link.Relay
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URL
import kotlin.concurrent.thread

class RelayTest {
    private val video = ByteArray(200_000) { (it * 7).toByte() }
    @Volatile private var hangsUpAfter = Int.MAX_VALUE
    private val website = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
    private val relay = Relay(OkHttpClient(), listOf(Relay.Source("http://127.0.0.1:${website.localPort}/a.mkv?t=1", mapOf("Referer" to "https://site.example/"), "video.mkv")))

    init {
        thread(isDaemon = true) {
            while (true) {
                val socket = runCatching { website.accept() }.getOrNull() ?: break
                val lines = socket.getInputStream().bufferedReader().let { reader -> generateSequence { reader.readLine() }.takeWhile { it.isNotEmpty() }.toList() }
                val from = lines.firstOrNull { it.startsWith("Range: bytes=") }?.substringAfter('=')?.substringBefore('-')?.toInt()
                val allowed = "Referer: https://site.example/" in lines && lines.first() == "GET /a.mkv?t=1 HTTP/1.1"
                val body = if (allowed) video.copyOfRange(from ?: 0, video.size) else ByteArray(0)
                val status = if (!allowed) "403 No" else if (from != null) "206 Partial Content\r\nContent-Range: bytes $from-${video.size - 1}/${video.size}" else "200 OK"
                runCatching { socket.getOutputStream().apply { write("HTTP/1.1 $status\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n".toByteArray()); write(body, 0, minOf(body.size, hangsUpAfter)); flush() } }
                socket.close()
            }
        }
    }
    @After fun stop() { relay.close(); website.close() }
    private fun ask(address: String, range: String? = null) = (URL(address).openConnection() as HttpURLConnection).apply { range?.let { setRequestProperty("Range", it) } }

    @Test fun sendsTheHeadersAndTheRightPart() {
        assertArrayEquals(video, ask(relay.address(0)).inputStream.readBytes())
        val part = ask(relay.address(0), "bytes=150000-")
        assertEquals(206, part.responseCode)
        assertEquals("bytes 150000-199999/200000", part.getHeaderField("Content-Range"))
        assertArrayEquals(video.copyOfRange(150_000, 200_000), part.inputStream.readBytes())
    }
    @Test fun goesOnWhenTheWebsiteHangsUp() {
        hangsUpAfter = 70_000
        assertArrayEquals(video.copyOfRange(1_000, 200_000), ask(relay.address(0), "bytes=1000-").inputStream.readBytes())
    }
    @Test fun answersOnlyItsOwnAddresses() {
        assertEquals(404, ask(relay.address(0).replaceFirst(Regex("/[0-9a-f]{32}/"), "/${"0".repeat(32)}/")).responseCode)
        assertEquals(404, ask(relay.address(0).replace("/0/", "/1/")).responseCode)
        relay.close()
        assertEquals(true, runCatching { ask(relay.address(0)).responseCode }.isFailure)
    }
}
