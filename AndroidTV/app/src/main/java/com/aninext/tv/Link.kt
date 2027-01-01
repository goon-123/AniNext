package com.aninext.tv

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Base64
import com.aninext.tv.link.LinkServer
import com.aninext.tv.link.NowPlaying
import com.aninext.tv.link.PairingCode
import com.aninext.tv.link.PlayRequest
import com.aninext.tv.link.ResultBook
import com.aninext.tv.link.text
import org.json.JSONArray
import org.json.JSONObject
import java.net.Inet4Address
import java.util.UUID

/** This TV's side of the connection: who may use it, what plays, and what phones still have to be told. */
class Link(private val app: Application) : LinkServer.Host {
    private val store = app.getSharedPreferences("link", Context.MODE_PRIVATE)
    private val main = Handler(Looper.getMainLooper())
    private val connectivity = app.getSystemService(ConnectivityManager::class.java)
    private val discovery = app.getSystemService(NsdManager::class.java)
    private val server = LinkServer(this)
    private var announced: NsdManager.RegistrationListener? = null
    private val results = ResultBook.decode(store.getString(RESULTS, null))

    val id: String = store.getString(ID, null) ?: UUID.randomUUID().toString().also { store.edit().putString(ID, it).apply() }
    @Volatile private var code: ByteArray = store.getString(SECRET, null)?.let { Base64.decode(it, Base64.NO_WRAP) }?.takeIf { it.size == PairingCode.BYTES } ?: newCode()

    /** Whether a phone has used this TV with the code it has now. */
    val paired: Boolean get() = store.getBoolean(PAIRED, false)
    @Volatile var address: String? = null
        private set
    /** The screen that shows the code or "Ready". Called on the main thread. */
    var changed: (() -> Unit)? = null
    /** The player on screen. Used on the main thread. */
    var player: PlayerActivity? = null
    /** What played last, to go on with after leaving it by accident. Only in memory: its link is private. */
    var last: PlayRequest? = null

    val name: String
        get() = Settings.Global.getString(app.contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() } ?: Build.MODEL ?: "Android TV"

    @Volatile var visible = false
        set(value) {
            field = value
            main.removeCallbacks(rest)
            if (value) {
                start()
                LinkService.start(app)
            } else {
                // The player's last position still has to go out.
                main.postDelayed(rest, 3_000)
            }
        }

    private val rest = object : Runnable {
        override fun run() {
            if (visible) return
            if (synchronized(results) { results.hasRecent(System.currentTimeMillis(), PATIENCE) }) {
                main.postDelayed(this, 15 * 60_000)
                return
            }
            LinkService.stop(app)
            stop()
        }
    }

    init {
        connectivity.registerDefaultNetworkCallback(NetworkWatch())
    }

    private inner class NetworkWatch : ConnectivityManager.NetworkCallback() {
        override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
            val found = properties.linkAddresses.map { it.address }.firstOrNull { it is Inet4Address && !it.isLoopbackAddress }?.hostAddress
            main.post {
                if (found == address) return@post
                address = found
                server.port?.let { announce(it) }
                changed?.invoke()
            }
        }
    }

    // Pairing

    private fun newCode(): ByteArray = PairingCode.random().also {
        store.edit().putString(SECRET, Base64.encodeToString(it, Base64.NO_WRAP)).putBoolean(PAIRED, false).apply()
    }

    /** Every phone that knew the old code is out. */
    fun forgetPhones() {
        code = newCode()
        synchronized(results) { results.clear(); save() }
        server.disconnect()
        changed?.invoke()
    }

    val spokenCode: String get() = PairingCode.spoken(code)

    /** What the QR code says. The phone's camera opens it in AniNext. */
    fun pairingLink(): String? {
        val host = address ?: return null
        return Uri.Builder().scheme("animecompanion").authority("tv").appendQueryParameter("v", "1").appendQueryParameter("id", id)
            .appendQueryParameter("name", name).appendQueryParameter("host", host).appendQueryParameter("port", (server.port ?: LinkServer.PORT).toString())
            .appendQueryParameter("secret", PairingCode.text(code)).build().toString()
    }

    // Server

    private fun start() {
        val before = server.port
        val port = runCatching { server.start() }.getOrNull() ?: return
        if (port != before || announced == null) announce(port)
        changed?.invoke()
    }

    fun stop() {
        quiet()
        server.stop()
    }

    private fun announce(port: Int) {
        quiet()
        val info = NsdServiceInfo().apply {
            serviceName = "AniNext TV " + id.take(4)
            serviceType = SERVICE
            setPort(port)
            setAttribute("id", id)
            setAttribute("name", clipped(name))
        }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) {}
            override fun onRegistrationFailed(info: NsdServiceInfo, error: Int) { main.post { if (announced === this) announced = null } }
            override fun onServiceUnregistered(info: NsdServiceInfo) {}
            override fun onUnregistrationFailed(info: NsdServiceInfo, error: Int) {}
        }
        announced = listener
        runCatching { discovery.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener) }.onFailure { announced = null }
    }

    private fun quiet() {
        announced?.let { runCatching { discovery.unregisterService(it) } }
        announced = null
    }

    /** A TXT entry holds 255 bytes, its name included. */
    private fun clipped(text: String): String {
        var short = text
        while (short.toByteArray().size > 200) short = short.dropLast(1)
        return short
    }

    override fun secret(): ByteArray = code

    override fun greeting(): JSONObject = JSONObject().put("type", "hello").put("id", id).put("name", name).put("version", BuildConfig.VERSION_NAME)
        .put("protocol", 1).put("visible", visible).put("results", waiting()).put("now", now?.toMessage() ?: JSONObject.NULL)

    override fun received(message: JSONObject, reply: (JSONObject) -> Unit) {
        when (message.text("type")) {
            "hello" -> if (!paired) {
                store.edit().putBoolean(PAIRED, true).apply()
                main.post { changed?.invoke() }
            }
            "play" -> {
                val request = PlayRequest.from(message)
                if (request == null) {
                    reply(JSONObject().put("type", "refused").put("id", message.text("id") ?: ""))
                    return
                }
                main.post {
                    // Android doesn't let an app that was left open a screen by itself.
                    val shown = visible && PlayerActivity.open(app, this, request)
                    reply(JSONObject().put("type", if (shown) "accepted" else "closed").put("id", request.id))
                }
            }
            "control" -> main.post { player?.control(message.text("action"), message.optDouble("position")) }
            "collected" -> synchronized(results) {
                if (results.collected(message.text("id") ?: "", message.optInt("revision"))) save()
            }
        }
    }

    // What plays

    /** On the screen right now. A phone that connects later is told with the greeting. */
    @Volatile var now: NowPlaying? = null
        private set
    fun show(playing: NowPlaying?) {
        now = playing
        // "stopped" and "ended" already say that it's over.
        playing?.let { server.broadcast(it.toMessage()) }
    }

    /** Tells every phone, and only the ones that asked for this video make something of it. */
    fun report(id: String, state: String, position: Double, duration: Double?, error: String? = null) {
        now?.takeIf { it.id == id }?.let { now = it.copy(state = state, position = position, duration = duration) }
        server.broadcast(JSONObject().put("type", "state").put("id", id).put("state", state).put("position", position)
            .put("duration", duration ?: JSONObject.NULL).put("error", error ?: JSONObject.NULL))
    }

    fun record(id: String, position: Double, duration: Double?, played: Double) {
        place = id to position
        synchronized(results) {
            results.record(id, position, duration, played, System.currentTimeMillis())
            save()
        }
        server.broadcast(JSONObject().put("type", "results").put("results", waiting()))
    }

    /** In seconds, for "Continue" on this TV. A phone may have collected it already, so the last place is kept apart. */
    fun lastPosition(id: String): Double? = place?.takeIf { it.first == id }?.second
    private var place: Pair<String, Double>? = null

    private fun waiting(): JSONArray = synchronized(results) {
        val now = System.currentTimeMillis()
        JSONArray(results.waiting.map { it.toMessage(now) })
    }

    private fun save() = store.edit().putString(RESULTS, results.encoded()).apply()

    companion object {
        const val SERVICE = "_aninexttv._tcp"
        /** How long the TV stays reachable after the app was left, for a phone to collect its progress. */
        private const val PATIENCE = 12 * 60 * 60_000L
        private const val ID = "id"
        private const val SECRET = "secret"
        private const val PAIRED = "paired"
        private const val RESULTS = "results"
    }
}
