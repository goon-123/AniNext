package com.aninext.tv

/** How long a video really played. Skipping to the end adds nothing. Times are in milliseconds. */
class WatchClock {
    private var total = 0L
    private var since: Long? = null

    fun reset() {
        total = 0
        since = null
    }

    fun playing(on: Boolean, now: Long) {
        val start = since
        if (on && start == null) since = now
        if (!on && start != null) {
            total += now - start
            since = null
        }
    }

    fun seconds(now: Long): Double = (total + (since?.let { now - it } ?: 0)) / 1000.0
}
