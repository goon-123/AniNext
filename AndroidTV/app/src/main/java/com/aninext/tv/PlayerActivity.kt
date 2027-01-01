package com.aninext.tv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import com.aninext.tv.link.Chapter
import com.aninext.tv.link.NowPlaying
import com.aninext.tv.link.PlayRequest
import com.aninext.tv.link.Relay
import com.aninext.tv.link.TrackInfo
import com.aninext.tv.link.text
import io.github.peerless2012.ass.media.kt.buildWithAssSupport
import io.github.peerless2012.ass.media.type.AssRenderType
import io.github.peerless2012.ass.media.widget.AssSubtitleView
import org.json.JSONObject
import org.videolan.libvlc.util.VLCVideoLayout
import kotlin.concurrent.thread

/** Plays what AniNext sent, and tells it where the video stopped. */
@OptIn(UnstableApi::class)
class PlayerActivity : Activity(), Player.Listener {
    private lateinit var view: PlayerView
    private lateinit var titles: View
    private lateinit var problem: TextView
    private val clock = Handler(Looper.getMainLooper())
    private var player: Player? = null
    /** VLC, once the TV's own player couldn't play this video or the person asked for it. */
    private var second = false
    private var triedSecond = false
    private var relay: Relay? = null
    private var screen: VLCVideoLayout? = null
    private var chapters = emptyList<Chapter>()
    private var askedForChapters = false
    private var list: ChapterList? = null
    private var request: PlayRequest? = null
    private val watched = WatchClock()
    private var failure: String? = null
    private var picked = false
    private var speed = 1f
    // What settle() decided last, and for which tracks. Anything else was chosen by the person.
    private var knownAudio: List<String>? = null
    private var ownAudio: String? = null
    private var knownText: List<String>? = null
    private var ownText: String? = null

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
        findViewById<View>(R.id.chapters).setOnClickListener { showChapters() }
        findViewById<View>(R.id.other_player).setOnClickListener { change(!second) }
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
        // The next episode goes on as fast.
        if (link.last?.title != next.title) speed = 1f
        link.last = next
        request = next
        failure = null
        picked = false
        triedSecond = false
        askedForChapters = false
        show(emptyList())
        problem.visibility = View.GONE
        view.useController = true
        findViewById<TextView>(R.id.title).text = next.title
        findViewById<TextView>(R.id.detail).apply {
            text = next.detail.orEmpty()
            visibility = if (next.detail == null) View.GONE else View.VISIBLE
        }
        link.show(NowPlaying(next.id, next.title, next.detail, emptyList(), position = next.position, speed = speed.toDouble()))
        watched.reset()
        play(next, (next.position * 1000).toLong(), Taste(this).apply(TrackSelectionParameters.DEFAULT, next), false)
    }

    private fun play(next: PlayRequest, start: Long, parameters: TrackSelectionParameters, second: Boolean) {
        this.second = second
        if (second) triedSecond = true
        knownAudio = null
        knownText = null
        findViewById<Button>(R.id.other_player).setText(if (second) R.string.first_player else R.string.second_player)
        val built = if (second) vlc(next, start, parameters) else exo(next, start, parameters)
        built.addListener(this)
        player = built
        view.player = built
        if (speed != 1f) built.setPlaybackSpeed(speed)
        built.prepare()
        built.play()
        tell("loading")
        clock.removeCallbacks(tick)
        clock.postDelayed(tick, 1_000)
    }

    private fun item(next: PlayRequest) = MediaItem.Builder().setUri(VideoSource.withoutSignIn(next.url))
        .setMediaMetadata(MediaMetadata.Builder().setTitle(next.title).setSubtitle(next.detail).build())

    private fun exo(next: PlayRequest, start: Long, parameters: TrackSelectionParameters): Player {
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
        built.trackSelectionParameters = parameters
        built.setMediaItem(
            item(next)
                .setSubtitleConfigurations(next.subtitles.mapIndexed { index, track ->
                    MediaItem.SubtitleConfiguration.Builder(Uri.parse(track.url)).setMimeType(VideoSource.subtitleType(track.url))
                        .setLanguage(track.language).setId("aninext-$index").setLabel(track.language)
                        .setSelectionFlags(if (track.selected) C.SELECTION_FLAG_DEFAULT else 0).build()
                }).build(),
            start,
        )
        view.setShutterBackgroundColor(Color.BLACK)
        view.videoSurfaceView?.visibility = View.VISIBLE
        return built
    }

    private fun vlc(next: PlayRequest, start: Long, parameters: TrackSelectionParameters): Player {
        val handing = VideoSource.relay(next)
        relay = handing
        // VLC draws below the controls, on a view of its own.
        val picture = VLCVideoLayout(this)
        findViewById<FrameLayout>(R.id.root).addView(picture, 0, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        screen = picture
        view.setShutterBackgroundColor(Color.TRANSPARENT)
        view.videoSurfaceView?.visibility = View.GONE
        val direct = VideoSource.isList(next)
        val video = VlcPlayer.Video(if (direct) next.url else handing.address(0), if (direct) next.headers else emptyMap(),
            next.subtitles.mapIndexed { index, track -> VlcPlayer.Subtitle(handing.address(index + 1), track.language, track.selected) })
        return VlcPlayer(this, picture, item(next).build(), video, start, parameters)
    }

    /** Goes on with the other player at the same place. */
    private fun change(toSecond: Boolean) {
        val current = request ?: return
        val ending = player ?: return
        val at = if (ending.currentPosition > 0) ending.currentPosition else (current.position * 1000).toLong()
        val taste = Taste(this)
        taste.remember(current, tracks(C.TRACK_TYPE_AUDIO), tracks(C.TRACK_TYPE_TEXT), ending.trackSelectionParameters)
        letGo()
        picked = false
        play(current, at, taste.apply(TrackSelectionParameters.DEFAULT, current), toSecond)
        Toast.makeText(this, if (toSecond) R.string.uses_second else R.string.uses_first, Toast.LENGTH_LONG).show()
    }

    private fun letGo() {
        val ending = player ?: return
        watched.playing(false, now())
        clock.removeCallbacks(tick)
        ending.removeListener(this)
        view.player = null
        // The styled subtitles of this video are a view of their own on top.
        view.subtitleView?.let { shown ->
            (shown.childCount - 1 downTo 0).map(shown::getChildAt).filterIsInstance<AssSubtitleView>().forEach(shown::removeView)
            shown.setCues(null)
        }
        player = null
        // First, or VLC waits for the website before it ends.
        relay?.close()
        relay = null
        ending.release()
        screen?.let { findViewById<FrameLayout>(R.id.root).removeView(it) }
        screen = null
    }

    /** Saves the place and lets the player go. */
    private fun end() {
        val ending = player ?: return
        list?.dismiss()
        watched.playing(false, now())
        request?.let { Taste(this).remember(it, tracks(C.TRACK_TYPE_AUDIO), tracks(C.TRACK_TYPE_TEXT), ending.trackSelectionParameters) }
        save()
        tell(if (failure != null) "error" else if (ending.playbackState == Player.STATE_ENDED) "ended" else "stopped")
        link.show(null)
        letGo()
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
                if (ticks % 5 == 0 && second && chapters.isEmpty()) (current as? VlcPlayer)?.chapters?.takeIf { it.size > 1 }?.let(::show)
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
        if (isPlaying) readChapters()
        if (isPlaying) tell("playing") else if (player?.playbackState == Player.STATE_READY) {
            save()
            tell("paused")
        }
    }

    override fun onPositionDiscontinuity(old: Player.PositionInfo, new: Player.PositionInfo, reason: Int) {
        if (reason != Player.DISCONTINUITY_REASON_SEEK) return
        tell(if (player?.playWhenReady == true) "playing" else "paused")
    }

    override fun onPlaybackStateChanged(state: Int) {
        if (state != Player.STATE_ENDED) return
        watched.playing(false, now())
        finish()
    }

    override fun onTracksChanged(tracks: Tracks) {
        if (tracks.isEmpty) return
        showPicked(tracks)
        if (!settle()) return
        announce()
        if (tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO, true)) {
            notHere()
        } else if (tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSupported(C.TRACK_TYPE_AUDIO, true)) {
            if (triedSecond) Toast.makeText(this, R.string.problem_audio, Toast.LENGTH_LONG).show() else notHere()
        }
    }

    override fun onPlaybackParametersChanged(parameters: PlaybackParameters) {
        speed = parameters.speed
        announce()
    }

    // Sound and subtitles

    private fun tracks(type: Int): List<TrackInfo> = player?.currentTracks?.groups.orEmpty().filter { it.type == type }.flatMap { group ->
        // The same sound in several qualities is one choice.
        val one = type == C.TRACK_TYPE_AUDIO && group.length > 1 && group.isAdaptiveSupported
        (if (one) 0..0 else 0 until group.length).map { index ->
            val format = group.getTrackFormat(index)
            TrackInfo("${group.mediaTrackGroup.id}/${if (one) ALL else index.toString()}", format.language, format.label,
                if (one) group.isSelected else group.isTrackSelected(index), group.isTrackSupported(index),
                format.selectionFlags and C.SELECTION_FLAG_FORCED != 0, format.roleFlags and (C.ROLE_FLAG_COMMENTARY or C.ROLE_FLAG_DESCRIBES_VIDEO) != 0,
                format.channelCount.takeIf { it > 0 })
        }
    }

    /** Null turns this kind off. */
    private fun choose(type: Int, id: String?) {
        val current = player ?: return
        val choice = current.trackSelectionParameters.buildUpon()
        if (id == null) {
            choice.clearOverridesOfType(type).setTrackTypeDisabled(type, true)
        } else {
            val group = current.currentTracks.groups.firstOrNull { it.type == type && it.mediaTrackGroup.id == id.substringBeforeLast('/') } ?: return
            val index = id.substringAfterLast('/')
            val indices = if (index == ALL) (0 until group.length).toList() else listOf(index.toIntOrNull()?.takeIf { it in 0 until group.length } ?: return)
            choice.setTrackTypeDisabled(type, false).setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, indices))
        }
        current.trackSelectionParameters = choice.build()
    }

    /**
     * The language wished for in AniNext, and subtitles that go with it: all of them for a language the person
     * doesn't understand, signs only for one they do. What they choose themselves stays. False when the other player goes on.
     */
    private fun settle(): Boolean {
        val asked = request ?: return true
        if (asked.audio == null) return true
        val taste = Taste(this)
        val audio = tracks(C.TRACK_TYPE_AUDIO)
        var heard = audio.firstOrNull { it.selected }
        val ids = audio.map { it.id }
        if (ids != knownAudio && audio.isNotEmpty() && (knownAudio == null || heard?.id == ownAudio)) {
            val best = Picks.audio(audio, taste.audio(asked))
            if (best != null && !best.playable && !triedSecond) {
                // This TV has no decoder for it. VLC has.
                notHere()
                return false
            }
            knownAudio = ids
            if (best != null && best.playable) {
                if (best.id != heard?.id) choose(C.TRACK_TYPE_AUDIO, best.id)
                heard = best
            }
            ownAudio = heard?.id
        }
        val text = tracks(C.TRACK_TYPE_TEXT)
        val state = listOf(heard?.id.orEmpty()) + text.map { it.id }
        if (heard == null || text.isEmpty() || state == knownText || asked.subtitles.any { it.selected }) return true
        val read = text.firstOrNull { it.selected }?.id
        if (knownText != null && read != ownText) return true
        val understood = Picks.speaks(heard, asked.understands)
        val best = when {
            !understood -> taste.reading(asked)?.let { Picks.dialogue(text, it) }
            taste.readsAlong -> Picks.dialogue(text, asked.understands)
            else -> Picks.signs(text, asked.understands)
        }
        // A video without the wished subtitles keeps the ones it shows by itself.
        val keeps = best == null && !understood && taste.reading(asked) != null && knownText == null
        knownText = state
        ownText = if (keeps) read else best?.id
        if (!keeps && best?.id != read) choose(C.TRACK_TYPE_TEXT, best?.id)
        return true
    }

    /** Tells the phones when something about it changed. */
    private fun announce() {
        val current = link.now?.takeIf { it.id == request?.id } ?: return
        val next = current.copy(speed = speed.toDouble(), audio = tracks(C.TRACK_TYPE_AUDIO), text = tracks(C.TRACK_TYPE_TEXT), vlc = second)
        if (next != current) link.show(next.copy(position = position(), duration = duration()))
    }

    /** This player can't play it. Posted: a player doesn't like to be let go while it tells something. */
    private fun notHere() {
        val current = player
        clock.post {
            if (player !== current || failure != null) return@post
            if (triedSecond) fail("format", R.string.problem_format) else change(true)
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
            in 3000..4999 -> notHere()
            else -> if (triedSecond) fail("player", R.string.problem_player) else notHere()
        }
    }

    // Chapters

    /** Once the video plays: some websites allow only a few connections. */
    private fun readChapters() {
        val current = request ?: return
        if (askedForChapters) return
        askedForChapters = true
        thread(name = "aninext-chapters", isDaemon = true) {
            val found = VideoSource.chapters(current)
            runOnUiThread { if (request === current && found.isNotEmpty()) show(found) }
        }
    }

    private fun show(found: List<Chapter>) {
        chapters = found
        findViewById<View>(R.id.chapters).visibility = if (found.isEmpty()) View.GONE else View.VISIBLE
        // Small marks on the time bar. The first chapter is its start.
        val marks = found.map { (it.start * 1000).toLong() }.filter { it > 0 }.toLongArray()
        view.setExtraAdGroupMarkers(marks, BooleanArray(marks.size))
        val current = request ?: return
        link.now?.takeIf { it.id == current.id && found.isNotEmpty() }?.let { link.show(it.copy(chapters = found, position = position(), duration = duration())) }
    }

    private fun showChapters() {
        val current = player ?: return
        if (chapters.isEmpty()) return
        view.hideController()
        list = ChapterList(this, chapters, duration(), current.currentPosition / 1000.0) { player?.seekTo((it.start * 1000).toLong()) }.also { it.show() }
    }

    /** The Next and Previous keys some remotes have. Back goes to this chapter's start first, as with songs. */
    private fun jump(forward: Boolean) {
        val current = player ?: return
        val at = position()
        val next = if (forward) chapters.firstOrNull { it.start > at + 0.5 } else chapters.lastOrNull { it.start < at - 4 } ?: chapters.firstOrNull()
        next?.let { current.seekTo((it.start * 1000).toLong()) }
        view.showController()
    }

    private fun fail(kind: String, text: Int) {
        failure = kind
        save()
        tell("error")
        link.show(null)
        player?.stop()
        view.hideController()
        view.useController = false
        problem.setText(text)
        problem.visibility = View.VISIBLE
    }

    // Remote controls: the TV's and AniNext's

    fun control(order: JSONObject) {
        val current = player ?: return
        val position = order.optDouble("position")
        when (order.text("action")) {
            "pause" -> current.pause()
            "resume" -> current.play()
            "seek" -> if (position.isFinite() && position >= 0) current.seekTo((position * 1000).toLong())
            "stop" -> finish()
            "speed" -> order.optDouble("speed").takeIf { it in 0.25..5.0 }?.let { current.setPlaybackSpeed(it.toFloat()) }
            "audio" -> order.text("track")?.let { choose(C.TRACK_TYPE_AUDIO, it) }
            "text" -> choose(C.TRACK_TYPE_TEXT, order.text("track"))
            "player" -> (order.text("player") == "vlc").let { if (it != second && failure == null) change(it) }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val current = player
        if (failure != null || current == null) return super.dispatchKeyEvent(event)
        if (chapters.isNotEmpty() && (event.keyCode == KeyEvent.KEYCODE_MEDIA_NEXT || event.keyCode == KeyEvent.KEYCODE_MEDIA_PREVIOUS)) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) jump(event.keyCode == KeyEvent.KEYCODE_MEDIA_NEXT)
            return true
        }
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
        private const val ALL = "all"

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
