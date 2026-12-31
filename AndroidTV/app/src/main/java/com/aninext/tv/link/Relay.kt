package com.aninext.tv.link

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import kotlin.concurrent.thread

/**
 * Hands a video to the second player. VLC can't send an add-on's headers itself, so it asks
 * here, and this asks the website with them. Only on this TV, and only with the random part
 * of the address, which other apps don't know.
 */
class Relay(private val client: OkHttpClient, private val sources: List<Source>) {
    class Source(val url: String, val headers: Map<String, String>, val name: String)

    private val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    private val key = ByteArray(16).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
    private val open = mutableSetOf<Socket>()
    /** Closing takes the server a moment, and someone may still get in meanwhile. */
    private var closed = false

    init {
        thread(name = "aninext-relay", isDaemon = true) {
            while (true) {
                val next = runCatching { server.accept() }.getOrNull() ?: break
                if (!synchronized(open) { !closed && open.add(next) }) { runCatching { next.close() }; break }
                thread(name = "aninext-relayed", isDaemon = true) {
                    runCatching { answer(next) }
                    synchronized(open) { open -= next }
                    runCatching { next.close() }
                }
            }
        }
    }

    fun address(index: Int): String = "http://127.0.0.1:${server.localPort}/$key/$index/${sources[index].name}"

    private fun answer(socket: Socket) {
        socket.soTimeout = 15_000
        val lines = head(socket) ?: return
        val out = socket.getOutputStream()
        val parts = lines.first().split(' ')
        val path = parts.getOrNull(1).orEmpty().split('/')
        val source = path.getOrNull(2)?.toIntOrNull()?.let(sources::getOrNull)
        if (parts[0] !in setOf("GET", "HEAD") || path.getOrNull(1) != key || source == null) {
            out.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
            return
        }
        val range = lines.firstOrNull { it.startsWith("Range:", ignoreCase = true) }?.substringAfter(':')?.trim()
        val response = try {
            ask(source, parts[0], range)
        } catch (_: Exception) {
            out.write("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
            return
        }
        val text = StringBuilder("HTTP/1.1 ${response.code} Relayed\r\n")
        for (name in PASSED) response.header(name)?.let { value -> text.append("$name: $value\r\n") }
        out.write(text.append("Connection: close\r\n\r\n").toString().toByteArray())
        if (parts[0] == "GET") pass(source, response, out) else response.close()
        out.flush()
    }

    private fun ask(source: Source, method: String, range: String?): Response {
        val request = Request.Builder().url(source.url).method(method, null)
        source.headers.forEach { (name, value) -> request.header(name, value) }
        // The file as it is: a compressed answer has no places to jump to.
        request.header("Accept-Encoding", "identity")
        range?.let { request.header("Range", it) }
        return client.newCall(request.build()).execute()
    }

    /** Websites hang up on a video that was paused for long. VLC would take that for the end, so it goes on here. */
    private fun pass(source: Source, first: Response, out: OutputStream) {
        val length = first.header("Content-Length")?.toLongOrNull()
        val start = if (first.code == 206) first.header("Content-Range")?.substringAfter("bytes ", "")?.substringBefore('-')?.toLongOrNull() else null
        val buffer = ByteArray(64 * 1024)
        var response = first
        var sent = 0L
        var failures = 0
        while (true) {
            response.use {
                val input = it.body?.byteStream() ?: return
                while (true) {
                    val count = try { input.read(buffer) } catch (_: IOException) { -1 }
                    if (count < 0) break
                    out.write(buffer, 0, count)
                    sent += count
                    failures = 0
                }
            }
            if (length == null || start == null || sent >= length) return
            while (true) {
                if (++failures > 5 || server.isClosed) return
                if (failures > 1) Thread.sleep(500L * failures)
                val next = try { ask(source, "GET", "bytes=${start + sent}-${start + length - 1}") } catch (_: IOException) { continue }
                if (next.code == 206) { response = next; break }
                next.close()
            }
        }
    }

    /** The request without its body, line by line, or null when it isn't one. */
    private fun head(socket: Socket): List<String>? {
        val input = socket.getInputStream()
        val text = StringBuilder()
        while (!text.endsWith("\r\n\r\n")) {
            val next = input.read()
            if (next < 0 || text.length > 16_384) return null
            text.append(next.toChar())
        }
        return text.trim().lines()
    }

    fun close() {
        val left = synchronized(open) { closed = true; open.toList() }
        runCatching { server.close() }
        left.forEach { runCatching { it.close() } }
    }

    private companion object {
        val PASSED = listOf("Content-Type", "Content-Length", "Content-Range", "Accept-Ranges")
    }
}
