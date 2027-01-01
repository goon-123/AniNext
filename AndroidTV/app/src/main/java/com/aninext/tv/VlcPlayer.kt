package com.aninext.tv

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.SimpleBasePlayer.MediaItemData
import androidx.media3.common.SimpleBasePlayer.State
import androidx.media3.common.TrackGroup
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import com.aninext.tv.link.Chapter
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import org.videolan.libvlc.LibVLC
import org.videolan.libvlc.Media
import org.videolan.libvlc.MediaPlayer
import org.videolan.libvlc.interfaces.IMedia
import org.videolan.libvlc.util.VLCVideoLayout
import java.io.File
import java.net.URL
import kotlin.concurrent.thread

/**
 * The second player, for what the TV itself can't play: VLC decodes those files without the
 * TV's help. It looks like ExoPlayer to the rest of the app, so both have the same controls.
 */
@OptIn(UnstableApi::class)
class VlcPlayer(
    private val context: Context,
    screen: VLCVideoLayout,
    private val item: MediaItem,
    video: Video,
    start: Long,
    private var parameters: TrackSelectionParameters,
) : SimpleBasePlayer(Looper.getMainLooper()) {
    class Video(val address: String, val headers: Map<String, String>, val subtitles: List<Subtitle>)
    class Subtitle(val address: String, val language: String?, val selected: Boolean)

    private val library = LibVLC(context, arrayListOf("--no-stats", "--no-metadata-network-access", "--network-caching=2500", "--audio-time-stretch")
        // Its log has links in it: only in builds for tests.
        .apply { if (BuildConfig.DEBUG) add("-vv") })
    private val vlc = MediaPlayer(library)
    private val media = Media(library, Uri.parse(video.address))
    // Some add-ons offer dozens.
    private val subtitles = video.subtitles.sortedByDescending { it.selected }.take(12)
    private val clock = Handler(Looper.getMainLooper())

    private var wanted = true
    private var started = false
    private var buffering = true
    private var phase = Player.STATE_BUFFERING
    private var problem: PlaybackException? = null
    private var place = start
    private var length = C.TIME_UNSET
    private var quietUntil = 0L
    private var tracks = Tracks.EMPTY
    private var languages: Map<Int, String?>? = null
    private var decided = false
    private var shown = false
    private val added = mutableListOf<Subtitle>()
    private val folder = File(context.cacheDir, "subtitles-${System.nanoTime()}")
    @Volatile private var gone = false

    init {
        media.setHWDecoderEnabled(true, false)
        // Only for a list of files: everything else has them from the relay.
        video.headers.forEach { (name, value) ->
            if (name.equals("Referer", ignoreCase = true)) media.addOption(":http-referrer=$value")
            if (name.equals("User-Agent", ignoreCase = true)) media.addOption(":http-user-agent=$value")
        }
        if (start > 0) media.addOption(":start-time=${start / 1000.0}")
        parameters.preferredAudioLanguages.takeIf { it.isNotEmpty() }?.let { media.addOption(":audio-language=" + it.joinToString(",")) }
        if (subtitles.none { it.selected }) {
            parameters.preferredTextLanguages.takeIf { it.isNotEmpty() }?.let { media.addOption(":sub-language=" + it.joinToString(",")) }
        }
        vlc.setMedia(media)
        vlc.setEventListener(::heard)
        vlc.attachViews(screen, null, true, false)
    }

    /** The video's own list, for files ChapterReader doesn't know. */
    val chapters: List<Chapter>
        get() = if (gone) emptyList() else vlc.getChapters(-1)?.map { Chapter(it.name?.takeIf(String::isNotBlank), it.timeOffset / 1000.0) }.orEmpty()

    // What VLC says

    private fun heard(event: MediaPlayer.Event) {
        if (gone) return
        when (event.type) {
            MediaPlayer.Event.Buffering -> buffering = event.buffering < 100
            MediaPlayer.Event.Playing -> {
                if (!started && subtitles.isNotEmpty()) loadSubtitles()
                if (!started && speed != 1f) vlc.setRate(speed)
                started = true
                buffering = false
                if (!wanted) vlc.pause()
                readTracks()
            }
            MediaPlayer.Event.TimeChanged -> {
                // Right after a jump VLC still tells the old place once or twice.
                if (SystemClock.elapsedRealtime() < quietUntil) return
                place = event.timeChanged
                buffering = false
            }
            MediaPlayer.Event.LengthChanged -> length = event.lengthChanged.takeIf { it > 0 } ?: C.TIME_UNSET
            MediaPlayer.Event.ESAdded, MediaPlayer.Event.ESDeleted, MediaPlayer.Event.ESSelected -> if (started) later()
            MediaPlayer.Event.EndReached -> if (!started) unplayable() else {
                if (length != C.TIME_UNSET) place = length
                phase = Player.STATE_ENDED
            }
            MediaPlayer.Event.EncounteredError -> unplayable()
            else -> return
        }
        if (phase != Player.STATE_ENDED && phase != Player.STATE_IDLE) phase = if (started && !buffering) Player.STATE_READY else Player.STATE_BUFFERING
        invalidateState()
    }

    /** VLC stops reading the video while it loads a subtitle, so each one is a file here first. A slow website then holds up nothing. */
    private fun loadSubtitles() = thread(name = "aninext-subtitles", isDaemon = true) {
        folder.mkdirs()
        for ((index, subtitle) in subtitles.withIndex()) {
            if (gone) break
            val file = File(folder, "$index-" + subtitle.address.substringAfterLast('/'))
            val loaded = runCatching {
                val line = URL(subtitle.address).openConnection().apply { connectTimeout = 5_000; readTimeout = 20_000 }
                line.getInputStream().use { from -> file.outputStream().use { from.copyTo(it) } }
            }
            if (loaded.isSuccess) clock.post {
                if (gone) return@post
                added += subtitle
                vlc.addSlave(IMedia.Slave.Type.Subtitle, Uri.fromFile(file), subtitle.selected)
            }
        }
    }

    private fun unplayable() {
        phase = Player.STATE_IDLE
        problem = PlaybackException("VLC can't play it", null, PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED)
    }

    private val reading = Runnable {
        if (gone) return@Runnable
        readTracks()
        invalidateState()
    }
    /** VLC tells of every track by itself, and of a choice a little before it's made. */
    private fun later() {
        clock.removeCallbacks(reading)
        for (delay in longArrayOf(250, 1_500, 4_000)) clock.postDelayed(reading, delay)
    }

    private fun readTracks() {
        val audio = vlc.audioTracks.orEmpty().filter { it.id >= 0 }
        val text = vlc.spuTracks.orEmpty().filter { it.id >= 0 }
        val picture = vlc.videoTracks.orEmpty().filter { it.id >= 0 }
        if (audio.isEmpty() && picture.isEmpty()) return
        // Media keeps the first answer, so it is only asked once playback has begun.
        val known = languages ?: (0 until media.trackCount).mapNotNull { media.getTrack(it) }.associate { it.id to it.language }.also { languages = it }
        if (!decided) {
            decided = true
            if (isOff(parameters) && subtitles.none { it.selected }) vlc.setSpuTrack(-1)
        }
        val own = text.filter { it.id in known }
        // Picked on the phone: the first one that was added. VLC usually shows it by itself.
        if (!shown && added.firstOrNull()?.selected == true) text.firstOrNull { it.id !in known }?.let {
            shown = true
            if (vlc.spuTrack != it.id) vlc.setSpuTrack(it.id)
        }
        fun groups(list: List<MediaPlayer.TrackDescription>, kind: String, type: String, chosen: Int) = list.map { track ->
            val picked = if (kind == "text" && track.id !in known) added.getOrNull(list.indexOf(track) - own.size) else null
            val format = Format.Builder().setId("vlc-$kind-${track.id}").setSampleMimeType(type).setLabel(track.name)
                .setLanguage((picked?.language ?: known[track.id])?.takeIf { it.isNotBlank() }).build()
            Tracks.Group(TrackGroup("vlc-$kind-${track.id}", format), false, intArrayOf(C.FORMAT_HANDLED), booleanArrayOf(track.id == chosen))
        }
        tracks = Tracks(
            groups(picture, "video", MimeTypes.VIDEO_UNKNOWN, vlc.videoTrack) + groups(audio, "audio", MimeTypes.AUDIO_UNKNOWN, vlc.audioTrack) +
                groups(text, "text", MimeTypes.TEXT_UNKNOWN, vlc.spuTrack),
        )
    }

    private fun isOff(parameters: TrackSelectionParameters) =
        C.TRACK_TYPE_TEXT in parameters.disabledTrackTypes || parameters.ignoredTextSelectionFlags and C.SELECTION_FLAG_DEFAULT != 0

    // What the controls ask

    override fun getState(): State {
        val data = MediaItemData.Builder("video").setMediaItem(item).setTracks(tracks).setIsSeekable(true)
            .setDurationUs(if (length == C.TIME_UNSET) C.TIME_UNSET else length * 1000).build()
        return State.Builder().setAvailableCommands(COMMANDS).setPlayWhenReady(wanted, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setPlaybackState(phase).setPlayerError(problem).setPlaylist(listOf(data)).setCurrentMediaItemIndex(0).setContentPositionMs(place)
            .setSeekBackIncrementMs(10_000).setSeekForwardIncrementMs(10_000).setTrackSelectionParameters(parameters)
            .setPlaybackParameters(PlaybackParameters(speed)).build()
    }
    private var speed = 1f

    override fun handlePrepare(): ListenableFuture<*> {
        if (wanted) focus(true)
        vlc.play()
        return done()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        wanted = playWhenReady
        if (started && !gone) {
            // The place moves on by itself while it plays.
            if (!wanted) vlc.time.takeIf { it > 0 }?.let { place = it }
            if (wanted) vlc.play() else vlc.pause()
        }
        focus(playWhenReady)
        return done()
    }

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
        if (gone || positionMs == C.TIME_UNSET) return done()
        place = positionMs.coerceIn(0, if (length == C.TIME_UNSET) Long.MAX_VALUE else maxOf(0, length - 1_000))
        quietUntil = SystemClock.elapsedRealtime() + 700
        vlc.setTime(place)
        return done()
    }

    override fun handleSetTrackSelectionParameters(trackSelectionParameters: TrackSelectionParameters): ListenableFuture<*> {
        parameters = trackSelectionParameters
        if (gone) return done()
        fun picked(type: Int) = trackSelectionParameters.overrides.keys.firstOrNull { it.type == type && it.id.startsWith("vlc-") }?.id?.substringAfterLast('-')?.toIntOrNull()
        picked(C.TRACK_TYPE_AUDIO)?.let { if (it != vlc.audioTrack) vlc.setAudioTrack(it) }
        val text = picked(C.TRACK_TYPE_TEXT)
        if (text != null) {
            if (text != vlc.spuTrack) vlc.setSpuTrack(text)
        } else if (isOff(trackSelectionParameters)) {
            vlc.setSpuTrack(-1)
        }
        readTracks()
        later()
        return done()
    }

    override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters): ListenableFuture<*> {
        speed = playbackParameters.speed.coerceIn(0.25f, 5f)
        if (!gone) vlc.setRate(speed)
        return done()
    }

    override fun handleStop(): ListenableFuture<*> {
        phase = Player.STATE_IDLE
        leave()
        return done()
    }

    override fun handleRelease(): ListenableFuture<*> {
        leave()
        return done()
    }

    private fun leave() {
        if (gone) return
        gone = true
        clock.removeCallbacksAndMessages(null)
        focus(false)
        vlc.setEventListener(null)
        vlc.detachViews()
        // Waits for VLC's own threads, so not on this one.
        thread(name = "aninext-vlc-end") {
            vlc.stop()
            vlc.release()
            media.release()
            library.release()
            folder.deleteRecursively()
        }
    }

    private fun done(): ListenableFuture<*> = Futures.immediateVoidFuture()

    // Other apps' sound

    private val audio = context.getSystemService(AudioManager::class.java)
    private val lost = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) if (!gone) pause()
    }
    private val request by lazy {
        if (Build.VERSION.SDK_INT < 26) null else AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setOnAudioFocusChangeListener(lost)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()).build()
    }
    @Suppress("DEPRECATION")
    private fun focus(on: Boolean) {
        val new = request
        if (Build.VERSION.SDK_INT >= 26 && new != null) {
            if (on) audio.requestAudioFocus(new) else if (gone) audio.abandonAudioFocusRequest(new)
        } else {
            if (on) audio.requestAudioFocus(lost, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN) else if (gone) audio.abandonAudioFocus(lost)
        }
    }

    private companion object {
        val COMMANDS: Player.Commands = Player.Commands.Builder().addAll(
            Player.COMMAND_PLAY_PAUSE, Player.COMMAND_PREPARE, Player.COMMAND_STOP, Player.COMMAND_RELEASE, Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            Player.COMMAND_SEEK_BACK, Player.COMMAND_SEEK_FORWARD, Player.COMMAND_SET_SPEED_AND_PITCH, Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
            Player.COMMAND_GET_TIMELINE, Player.COMMAND_GET_METADATA, Player.COMMAND_GET_TRACKS, Player.COMMAND_SET_TRACK_SELECTION_PARAMETERS,
        ).build()
    }
}
