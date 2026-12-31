package com.aninext.tv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.View
import android.widget.TextView
import android.widget.Toast
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import com.aninext.tv.link.PlayRequest
import io.github.peerless2012.ass.media.kt.buildWithAssSupport
import io.github.peerless2012.ass.media.type.AssRenderType
import io.github.peerless2012.ass.media.widget.AssSubtitleView

/** Plays what AniNext sent, and tells it where the video stopped. */
@OptIn(UnstableApi::class)
class PlayerActivity : Activity(), Player.Listener {
    private lateinit var view: PlayerView
    private lateinit var titles: View
    private lateinit var problem: TextView
    private val clock = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private var request: PlayRequest? = null
    private val watched = WatchClock()
    private var failure: String? = null
    private var picked = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.player)
        view = findViewById(R.id.player)
        titles = findViewById(R.id.titles)
        problem = findViewById(R.id.problem)
        view.setShowSubtitleButton(true)
        view.setShowNextButton(false)
        view.setShowPreviousButton(false)
        view.setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
        view.setControllerVisibilityListener(PlayerView.ControllerVisibilityListener { titles.visibility = it })
        link.player = this
        take()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        take()
    }

    /** Left with Home, by turning the TV off or for another app: the video is over here. Ready has a button to go on. */
    override fun onStop() {
        super.onStop()
        end()
        if (!isFinishing) finish()
    }

    override fun onDestroy() {
        if (link.player === this) link.player = null
        super.onDestroy()
    }

    // One video

    private fun take() {
        val next = coming ?: return finish()
        coming = null
        end()
        link.last = next
        request = next
        failure = null
        picked = false
        problem.visibility = View.GONE
        view.useController = true
        findViewById<TextView>(R.id.title).text = next.title
        findViewById<TextView>(R.id.detail).apply {
            text = next.detail.orEmpty()
            visibility = if (next.detail == null) View.GONE else View.VISIBLE
        }
        play(next)
    }

    private fun play(next: PlayRequest) {
        val taste = Taste(this)
        // A new ExoPlayer for each video: the subtitle renderer belongs to one player and one view.
        val built = ExoPlayer.Builder(this)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .buildWithAssSupport(
                context = this,
                renderType = AssRenderType.OVERLAY_CANVAS,
                subtitleView = view.subtitleView,
                dataSourceFactory = VideoSource.factory(this, next),
                renderersFactory = DefaultRenderersFactory(this).setEnableDecoderFallback(true),
            )
        built.trackSelectionParameters = taste.apply(built.trackSelectionParameters, next)
        built.addListener(this)
        built.setMediaItem(
            MediaItem.Builder().setUri(VideoSource.withoutSignIn(next.url))
                .setMediaMetadata(MediaMetadata.Builder().setTitle(next.title).setSubtitle(next.detail).build())
                .setSubtitleConfigurations(next.subtitles.mapIndexed { index, track ->
                    MediaItem.SubtitleConfiguration.Builder(Uri.parse(track.url)).setMimeType(VideoSource.subtitleType(track.url))
                        .setLanguage(track.language).setId("aninext-$index").setLabel(track.language)
                        .setSelectionFlags(if (track.selected) C.SELECTION_FLAG_DEFAULT else 0).build()
                }).build(),
            (next.position * 1000).toLong(),
        )
        player = built
        view.player = built
        watched.reset()
        built.prepare()
        built.play()
        tell("loading")
        clock.removeCallbacks(tick)
        clock.postDelayed(tick, 1_000)
    }

    /** Saves the place and lets the player go. */
    private fun end() {
        val ending = player ?: return
        watched.playing(false, now())
        Taste(this).remember(ending.currentTracks, ending.trackSelectionParameters)
        save()
        tell(if (failure != null) "error" else if (ending.playbackState == Player.STATE_ENDED) "ended" else "stopped")
        clock.removeCallbacks(tick)
        ending.removeListener(this)
        view.player = null
        // The styled subtitles of this video are a view of their own on top.
        view.subtitleView?.let { shown ->
            (shown.childCount - 1 downTo 0).map(shown::getChildAt).filterIsInstance<AssSubtitleView>().forEach(shown::removeView)
            shown.setCues(null)
        }
        ending.release()
        player = null
        request = null
    }

    private var ticks = 0
    private val tick = object : Runnable {
        override fun run() {
            val current = player ?: return
            ticks++
            if (current.isPlaying) {
                if (ticks % 10 == 0) save()
                if (ticks % 5 == 0) tell("playing")
            }
            clock.postDelayed(this, 1_000)
        }
    }

    private fun now() = SystemClock.elapsedRealtime()
    private fun position() = (player?.currentPosition ?: 0) / 1000.0
    private fun duration() = player?.duration?.takeIf { it != C.TIME_UNSET && it > 0 }?.let { it / 1000.0 }

    private fun save() {
        val current = request ?: return
        // A video that never started says nothing about where the person is.
        val played = watched.seconds(now())
        if (played < 1) return
        link.record(current.id, position(), duration(), played)
    }

    private fun tell(state: String) {
        val current = request ?: return
        link.report(current.id, state, position(), duration(), failure)
    }

    // Player

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        watched.playing(isPlaying, now())
        view.keepScreenOn = isPlaying || player?.playbackState == Player.STATE_BUFFERING
        if (isPlaying) tell("playing") else if (player?.playbackState == Player.STATE_READY) {
            save()
            tell("paused")
        }
    }

    override fun onPlaybackStateChanged(state: Int) {
        if (state != Player.STATE_ENDED) return
        watched.playing(false, now())
        finish()
    }

    override fun onTracksChanged(tracks: Tracks) {
        if (tracks.isEmpty) return
        showPicked(tracks)
        if (tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO, true)) {
            fail("format", R.string.problem_format)
        } else if (tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSupported(C.TRACK_TYPE_AUDIO, true)) {
            Toast.makeText(this, R.string.problem_audio, Toast.LENGTH_LONG).show()
        }
    }

    /** Subtitles picked on the phone win over the video's own, whatever language either says it is. Once: the menu here can change them. */
    private fun showPicked(tracks: Tracks) {
        val current = player ?: return
        val index = request?.subtitles?.indexOfFirst { it.selected } ?: -1
        if (index < 0 || picked) return
        // A video with its own subtitles puts a number and a colon in front of the ID.
        val group = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_TEXT && it.getTrackFormat(0).id?.substringAfterLast(':') == "aninext-$index" } ?: return
        picked = true
        current.trackSelectionParameters = current.trackSelectionParameters.buildUpon()
            .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, 0)).build()
    }

    override fun onPlayerError(error: PlaybackException) {
        when (error.errorCode) {
            in 2000..2999 -> fail("source", R.string.problem_source)
            in 3000..4999 -> fail("format", R.string.problem_format)
            else -> fail("player", R.string.problem_player)
        }
    }

    private fun fail(kind: String, text: Int) {
        failure = kind
        save()
        tell("error")
        player?.stop()
        view.hideController()
        view.useController = false
        problem.setText(text)
        problem.visibility = View.VISIBLE
    }

    // Remote controls: the TV's and AniNext's

    fun control(action: String?, position: Double) {
        val current = player ?: return
        when (action) {
            "pause" -> current.pause()
            "resume" -> current.play()
            "seek" -> if (position.isFinite() && position >= 0) current.seekTo((position * 1000).toLong())
            "stop" -> finish()
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val current = player
        if (failure != null || current == null) return super.dispatchKeyEvent(event)
        if (!view.isControllerFullyVisible) {
            // With nothing on screen, left and right skip and OK pauses, without a first press to show the controls.
            when (event.keyCode) {
                KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> {
                    if (event.action == KeyEvent.ACTION_DOWN) {
                        if (event.keyCode == KeyEvent.KEYCODE_DPAD_LEFT) current.seekBack() else current.seekForward()
                        view.showController()
                    }
                    return true
                }
                KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> {
                    if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                        if (current.isPlaying) current.pause() else current.play()
                        view.showController()
                    }
                    return true
                }
            }
        } else if (event.keyCode == KeyEvent.KEYCODE_BACK) {
            if (event.action == KeyEvent.ACTION_UP) view.hideController()
            return true
        }
        return view.dispatchKeyEvent(event) || super.dispatchKeyEvent(event)
    }

    companion object {
        /** Handed over in memory: an intent's extras can be read by other parts of the system. */
        private var coming: PlayRequest? = null

        fun open(context: Context, link: Link, request: PlayRequest): Boolean {
            coming = request
            val from = link.player ?: context
            val intent = Intent(context, PlayerActivity::class.java)
            if (from !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return runCatching { from.startActivity(intent) }.isSuccess
        }
    }
}
