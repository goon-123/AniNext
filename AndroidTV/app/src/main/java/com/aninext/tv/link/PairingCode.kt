package com.aninext.tv.link

import java.security.SecureRandom

/** The secret a phone needs to use this TV: 80 random bits, shown as 16 letters and numbers. */
object PairingCode {
    const val BYTES = 10
    private const val ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"

    fun random(): ByteArray = ByteArray(BYTES).also { SecureRandom().nextBytes(it) }

    /** Base32 (RFC 4648): no 0, 1, 8 or 9 to mix up with letters. */
    fun text(secret: ByteArray): String {
        val out = StringBuilder()
        var buffer = 0
        var bits = 0
        for (byte in secret) {
            buffer = (buffer shl 8) or (byte.toInt() and 0xff)
            bits += 8
            while (bits >= 5) {
                bits -= 5
                out.append(ALPHABET[(buffer shr bits) and 31])
            }
        }
        return out.toString()
    }

    /** In groups of four, to read from the sofa. */
    fun spoken(secret: ByteArray): String = text(secret).chunked(4).joinToString("-")
}
