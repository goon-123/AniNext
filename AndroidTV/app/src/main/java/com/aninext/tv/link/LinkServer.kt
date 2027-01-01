package com.aninext.tv.link

import org.json.JSONObject
import java.io.DataInputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.concurrent.thread

/** Waits for AniNext on this network. Every call to [Host] comes from a background thread. */
class LinkServer(private val host: Host) {
    interface Host {
        fun secret(): ByteArray
        /** Sent first, so a phone with an old code finds out right away. */
        fun greeting(): JSONObject
        fun received(message: JSONObject, reply: (JSONObject) -> Unit)
    }

    private inner class Client(val socket: Socket) {
        private val outbox = Executors.newSingleThreadExecutor()
        @Volatile private var channel: SecureChannel? = null

        fun listen() {
            try {
                socket.tcpNoDelay = true
                socket.keepAlive = true
                socket.soTimeout = GREETING_TIMEOUT
                val input = DataInputStream(socket.getInputStream().buffered())
                val line = SecureChannel.accept(input, socket.getOutputStream(), host.secret())
                channel = line
                send(host.greeting())
                // Nothing is known about the other side until its first message opens.
                var known = false
                while (true) {
                    val message = JSONObject(String(line.open(SecureChannel.read(input))))
                    if (!known) {
                        known = true
                        socket.soTimeout = 0
                    }
                    host.received(message, ::send)
                }
            } catch (_: Exception) {
                // Gone, or not one of the person's phones. Nothing about it is worth keeping.
            } finally {
                close()
            }
        }

        fun send(message: JSONObject) {
            try {
                outbox.execute {
                    val line = channel ?: return@execute
                    try {
                        socket.getOutputStream().apply {
                            write(SecureChannel.frame(line.seal(message.toString().toByteArray())))
                            flush()
                        }
                    } catch (_: Exception) {
                        close()
                    }
                }
            } catch (_: RejectedExecutionException) {
            }
        }

        fun close() {
            clients.remove(this)
            outbox.shutdown()
            runCatching { socket.close() }
        }
    }

    private val clients = CopyOnWriteArrayList<Client>()
    @Volatile private var listening: ServerSocket? = null
    val port: Int? get() = listening?.localPort

    /** Always the same port when it's free: the phone then finds the TV without asking around. */
    @Synchronized fun start(preferred: Int = PORT): Int {
        listening?.let { return it.localPort }
        val socket = try {
            open(preferred)
        } catch (_: Exception) {
            open(0)
        }
        listening = socket
        thread(name = "aninext-link", isDaemon = true) {
            while (!socket.isClosed) {
                val client = try { Client(socket.accept()) } catch (_: Exception) { if (socket.isClosed) break else continue }
                clients.add(client)
                while (clients.size > MOST_CLIENTS) clients.firstOrNull()?.close()
                thread(name = "aninext-client", isDaemon = true) { client.listen() }
            }
        }
        return socket.localPort
    }

    private fun open(port: Int) = ServerSocket().apply {
        reuseAddress = true
        try { bind(InetSocketAddress(port)) } catch (error: Exception) { close(); throw error }
    }

    fun broadcast(message: JSONObject) = clients.forEach { it.send(message) }

    /** Lets every phone go, for a new pairing code. */
    fun disconnect() = clients.forEach { it.close() }

    @Synchronized fun stop() {
        runCatching { listening?.close() }
        listening = null
        disconnect()
    }

    companion object {
        const val PORT = 47833
        private const val GREETING_TIMEOUT = 10_000
        private const val MOST_CLIENTS = 6
    }
}
