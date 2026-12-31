package com.aninext.tv

import java.net.URLDecoder

/** `https://name:password@host/…`: Android's web clients ignore the first part, so it goes along as a header. */
data class LinkSignIn(val link: String, val host: String, val user: String, val password: String) {
    override fun toString() = "LinkSignIn($host)"

    companion object {
        fun parse(link: String): LinkSignIn? {
            val start = link.indexOf("://").takeIf { it > 0 }?.plus(3) ?: return null
            val end = link.indexOfAny(charArrayOf('/', '?', '#'), start).let { if (it < 0) link.length else it }
            val place = link.substring(start, end)
            val at = place.lastIndexOf('@').takeIf { it >= 0 } ?: return null
            val signIn = place.substring(0, at)
            val plain = link.substring(0, start) + place.substring(at + 1) + link.substring(end)
            return LinkSignIn(plain, host(plain), decoded(signIn.substringBefore(':')), decoded(signIn.substringAfter(':', "")))
        }

        /** The host and port of a link, in small letters. */
        fun host(link: String): String {
            val place = link.substringAfter("://", "").takeWhile { it != '/' && it != '?' && it != '#' }
            return place.substringAfterLast('@').lowercase()
        }

        // URLDecoder is made for forms, where a plus is a space.
        private fun decoded(text: String) = runCatching { URLDecoder.decode(text.replace("+", "%2B"), "UTF-8") }.getOrDefault(text)
    }
}
