package com.aninext.tv

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.util.Log
import org.videolan.libvlc.LibVLC
import org.videolan.libvlc.Media
import org.videolan.libvlc.MediaPlayer
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Before its first subtitle, VLC reads every font of the TV, and the video stands still until it
 * has: half a minute on a slow one. It keeps what it found, so this lets it do that ahead, once,
 * with a video of one second that nobody sees or hears.
 */
object VlcFonts {
    private val busy = AtomicBoolean()
    private fun store(context: Context) = context.getSharedPreferences("vlc", Context.MODE_PRIVATE)
    /** A system update can bring other fonts. */
    private val system = "${Build.FINGERPRINT} ${BuildConfig.VERSION_CODE}"

    fun areReady(context: Context) = store(context).getString("fonts", null) == system

    fun prepare(context: Context) {
        val app = context.applicationContext
        if (areReady(app) || !busy.compareAndSet(false, true)) return
        thread(name = "aninext-fonts", isDaemon = true) {
            runCatching { read(app) }.onFailure { Log.w("AniNextTV", "VLC's fonts aren't ready", it) }
            busy.set(false)
        }
    }

    private fun read(context: Context) {
        val began = SystemClock.elapsedRealtime()
        val file = File(context.cacheDir, "letters.mkv")
        context.assets.open("letters.mkv").use { from -> file.outputStream().use { from.copyTo(it) } }
        val library = LibVLC(context, arrayListOf("--no-stats", "--no-audio"))
        val player = MediaPlayer(library)
        val media = Media(library, Uri.fromFile(file))
        try {
            media.addOption(":sub-track=0")
            val over = CountDownLatch(1)
            var opened = false
            // Opening the video includes opening its subtitles, and that waits for the fonts.
            player.setEventListener { event ->
                if (event.type == MediaPlayer.Event.Playing) opened = true
                if (event.type in setOf(MediaPlayer.Event.Playing, MediaPlayer.Event.EndReached, MediaPlayer.Event.EncounteredError)) over.countDown()
            }
            player.setMedia(media)
            player.play()
            over.await(5, TimeUnit.MINUTES)
            player.setEventListener(null)
            player.stop()
            if (opened) store(context).edit().putString("fonts", system).apply()
            Log.i("AniNextTV", "VLC's fonts: ready=$opened after ${SystemClock.elapsedRealtime() - began} ms")
        } finally {
            player.release()
            media.release()
            library.release()
            file.delete()
        }
    }
}
