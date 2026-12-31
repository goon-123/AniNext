package com.aninext.tv

import com.aninext.tv.link.LinkServer
import com.aninext.tv.link.SecureChannel
import com.aninext.tv.link.text
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.DataInputStream
import java.net.InetAddress
import java.net.Socket
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** Real sockets on this machine, with a phone written for the test. */
class LinkServerTest {
    private val secret = ByteArray(10) { 7 }
    private val received = LinkedBlockingQueue<JSONObject>()
    private val server = LinkServer(object : LinkServer.Host {
        override fun secret() = this@LinkServerTest.secret
        override fun greeting() = JSONObject().put("type", "hello").put("name", "Test TV")
        override fun received(message: JSONObject, reply: (JSONObject) -> Unit) {
            received.add(message)
            reply(JSONObject().put("type", "accepted").put("id", message.optString("id")))
        }
    })

    @After fun stop() = server.stop()

    private inner class Phone(secret: ByteArray) {
        val socket = Socket(InetAddress.getLoopbackAddress(), server.start(0)).apply { soTimeout = 5_000 }
        private val input = DataInputStream(socket.getInputStream())
        private val line: SecureChannel
        init {
            val own = ByteArray(32) { it.toByte() }
            socket.getOutputStream().write("ANT1".toByteArray() + own)
            val answer = ByteArray(36).also { input.readFully(it) }
            line = SecureChannel(secret, own, answer.copyOfRange(4, 36), server = false)
        }
        fun send(message: String) = socket.getOutputStream().write(SecureChannel.frame(line.seal(message.toByteArray())))
        fun read() = JSONObject(String(line.open(SecureChannel.read(input))))
        fun end(): Int = input.read()
    }

    @Test fun greetsAnswersAndTellsEveryPhone() {
        val phone = Phone(secret)
        val other = Phone(secret)
        assertEquals("Test TV", phone.read().text("name"))
        assertEquals("hello", other.read().text("type"))
        phone.send("""{"type":"play","id":"a"}""")
        assertEquals("a", received.poll(5, TimeUnit.SECONDS)?.text("id"))
        assertEquals("accepted", phone.read().text("type"))
        server.broadcast(JSONObject().put("type", "state"))
        assertEquals("state", phone.read().text("type"))
        assertEquals("state", other.read().text("type"))
    }

    @Test fun aPhoneWithAnotherCodeIsNotHeard() {
        val phone = Phone(ByteArray(10) { 8 })
        phone.send("""{"type":"play","id":"a"}""")
        val end = runCatching { while (phone.end() >= 0) Unit }
        assertEquals(true, end.isSuccess || end.exceptionOrNull() is java.net.SocketException)
        assertNull(received.poll(200, TimeUnit.MILLISECONDS))
    }

    @Test fun somethingElseOnThePortIsSentAway() {
        val socket = Socket(InetAddress.getLoopbackAddress(), server.start(0)).apply { soTimeout = 5_000 }
        socket.getOutputStream().write("GET / HTTP/1.1\r\nHost: tv.example\r\n\r\n".toByteArray().copyOf(64))
        assertEquals(-1, runCatching { socket.getInputStream().read() }.getOrDefault(-1))
    }
}
