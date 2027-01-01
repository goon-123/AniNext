package com.aninext.tv.link

import java.io.DataInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * The encrypted line between AniNext and this TV (AndroidTV/PROTOCOL.md).
 *
 * Both sides send "ANT1" and 32 random bytes. The keys come from those and the pairing
 * secret, one for each direction, so nothing recorded earlier can be played back. A
 * message is its length and AES-GCM with a counter; one that doesn't open ends the line.
 */
class SecureChannel(secret: ByteArray, clientNonce: ByteArray, serverNonce: ByteArray, server: Boolean = true) {
    private val sendKey: SecretKeySpec
    private val receiveKey: SecretKeySpec
    private var sent = 0L
    private var received = 0L

    init {
        val keys = hkdf(secret, clientNonce + serverNonce, INFO.toByteArray(), 64)
        val fromClient = SecretKeySpec(keys, 0, 32, "AES")
        val fromServer = SecretKeySpec(keys, 32, 32, "AES")
        sendKey = if (server) fromServer else fromClient
        receiveKey = if (server) fromClient else fromServer
    }

    fun seal(message: ByteArray): ByteArray = run(Cipher.ENCRYPT_MODE, sendKey, sent++, message)
    fun open(sealed: ByteArray): ByteArray = run(Cipher.DECRYPT_MODE, receiveKey, received++, sealed)

    private fun run(mode: Int, key: SecretKeySpec, count: Long, data: ByteArray): ByteArray {
        val nonce = ByteBuffer.allocate(12).putInt(0).putLong(count).array()
        return Cipher.getInstance("AES/GCM/NoPadding").apply { init(mode, key, GCMParameterSpec(128, nonce)) }.doFinal(data)
    }

    companion object {
        const val NONCE = 32
        const val LARGEST = 256 * 1024
        private const val INFO = "aninext-tv v1"
        private val MAGIC = "ANT1".toByteArray()

        fun hkdf(input: ByteArray, salt: ByteArray, info: ByteArray, size: Int): ByteArray {
            fun mac(key: ByteArray, data: ByteArray) = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key, "HmacSHA256")) }.doFinal(data)
            val key = mac(salt, input)
            var out = ByteArray(0)
            var block = ByteArray(0)
            var round = 1
            while (out.size < size) {
                block = mac(key, block + info + byteArrayOf(round++.toByte()))
                out += block
            }
            return out.copyOf(size)
        }

        /** The TV's side of the greeting. Throws when the other side isn't AniNext. */
        fun accept(input: InputStream, output: OutputStream, secret: ByteArray): SecureChannel {
            val greeting = ByteArray(MAGIC.size + NONCE)
            DataInputStream(input).readFully(greeting)
            if (!greeting.copyOf(MAGIC.size).contentEquals(MAGIC)) throw IOException("Not AniNext")
            val own = ByteArray(NONCE).also { SecureRandom().nextBytes(it) }
            output.write(MAGIC + own)
            output.flush()
            return SecureChannel(secret, greeting.copyOfRange(MAGIC.size, greeting.size), own)
        }

        fun read(input: DataInputStream): ByteArray {
            val size = input.readInt()
            if (size !in 16..LARGEST) throw IOException("Unreadable message")
            return ByteArray(size).also { input.readFully(it) }
        }

        fun frame(sealed: ByteArray): ByteArray = ByteBuffer.allocate(4 + sealed.size).putInt(sealed.size).put(sealed).array()
    }
}
