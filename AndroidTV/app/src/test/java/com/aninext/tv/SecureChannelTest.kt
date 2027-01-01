package com.aninext.tv

import com.aninext.tv.link.PairingCode
import com.aninext.tv.link.SecureChannel
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** The same made-up values as TVLinkTests in AniNext, worked out by a third implementation. */
class SecureChannelTest {
    private val secret = bytes("0102030405060708090a")
    private val clientNonce = ByteArray(32) { it.toByte() }
    private val serverNonce = ByteArray(32) { (it + 100).toByte() }

    @Test fun codeIsReadableAndTheSameOnBothSides() {
        assertEquals("AEBAGBAFAYDQQCIK", PairingCode.text(secret))
        assertEquals("AEBA-GBAF-AYDQ-QCIK", PairingCode.spoken(secret))
        assertEquals(PairingCode.BYTES, PairingCode.random().size)
    }

    @Test fun messagesMatchAniNexts() {
        val tv = SecureChannel(secret, clientNonce, serverNonce)
        assertEquals("""{"type":"hello"}""", String(tv.open(bytes(FROM_CLIENT[0]))))
        assertEquals("""{"type":"play"}""", String(tv.open(bytes(FROM_CLIENT[1]))))
        assertArrayEquals(bytes(FROM_SERVER), tv.seal("""{"type":"hello"}""".toByteArray()))
    }

    @Test fun replayedChangedAndForeignMessagesDontOpen() {
        val tv = SecureChannel(secret, clientNonce, serverNonce)
        tv.open(bytes(FROM_CLIENT[0]))
        assertThrows(Exception::class.java) { tv.open(bytes(FROM_CLIENT[0])) }
        val changed = bytes(FROM_CLIENT[0]).also { it[0] = (it[0] + 1).toByte() }
        assertThrows(Exception::class.java) { SecureChannel(secret, clientNonce, serverNonce).open(changed) }
        assertThrows(Exception::class.java) { SecureChannel(ByteArray(10), clientNonce, serverNonce).open(bytes(FROM_CLIENT[0])) }
    }

    private companion object {
        fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        val FROM_CLIENT = listOf("483648970f5ab8e0d1f49c370634d5d3b988f5b589bbc93b75e3f2e8964b1567", "ea9d7c731bbd4d73e5906ada586892b51e9a822033765703402108df0516b0")
        const val FROM_SERVER = "5f3d760675d6d13827969264e930fca5388920d08bb514665d7d7deaf5f69ff2"
    }
}
