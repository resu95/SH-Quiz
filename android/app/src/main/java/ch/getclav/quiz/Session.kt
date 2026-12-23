package ch.getclav.quiz

import android.content.SharedPreferences
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

// Der Ping merkt, wenn die Verbindung still gestorben ist (Netzwechsel, Handy lag in der Tasche).
val http: OkHttpClient = OkHttpClient.Builder().pingInterval(15, TimeUnit.SECONDS).build()

/** Warum das Spiel für dieses Gerät vorbei ist und was die Anmeldung als Nächstes braucht. */
class Closed(val reason: String, val needsTeamPin: Boolean = false, val needsNewPin: Boolean = false)

/**
 * Ein laufendes Spiel aus Sicht der Oberfläche. Online liefert der Server die Sicht,
 * beim Üben der eingebaute Kern; die Bildschirme merken den Unterschied nicht.
 */
abstract class Session {
    protected val scope: CoroutineScope = MainScope()

    var view by mutableStateOf<GameView?>(null)
        private set

    /** Hinweis, der das Spiel nicht beendet (z. B. «Schon geantwortet»). */
    var error by mutableStateOf<String?>(null)
        protected set
    var closed by mutableStateOf<Closed?>(null)
        protected set

    /** Ab wann die aktuelle Frage offen ist und wann ihre Zeit abläuft (SystemClock.elapsedRealtime). */
    var opensAt = 0L
        private set
    var deadline = 0L
        private set

    abstract val isPractice: Boolean

    /** Üben oder Einzelprüfung: kein gemeinsamer Bildschirm, die Person spielt für sich. */
    val selfPaced get() = isPractice || view?.solo == true

    abstract fun start()
    abstract fun answer(value: Double)
    abstract fun next()
    open fun close() = scope.cancel()

    protected fun show(new: GameView) {
        // Zeiten nur beim Szenenwechsel setzen: der Server schickt bei jeder fremden Antwort eine neue Sicht.
        if (new.phase != view?.phase || new.q != view?.q) {
            opensAt = SystemClock.elapsedRealtime() + (new.waitMs ?: 0)
            deadline = opensAt + (new.leftMs ?: 0)
        }
        view = new
        error = null
    }
}

/** Name und PIN, wie sie Team-Runde und Übungs-Anmeldung erwarten. startCode: nur beim ersten Mal, zusammen mit der neu gewählten PIN. */
fun JsonObjectBuilder.putLogin(name: String, teamPin: String?, startCode: String?) {
    put("name", name)
    if (teamPin == null) return
    put("teamPin", teamPin)
    if (startCode == null) return
    put("startCode", startCode)
    put("setPin", true)
}

class OnlineSession(prefs: SharedPreferences, pin: String, name: String, teamPin: String?, startCode: String?) : Session() {
    @Serializable
    private class Message(
        val view: GameView? = null,
        val error: String? = null,
        val fatal: Boolean = false,
        val team: Boolean = false,
        val newPin: Boolean = false,
    )

    override val isPractice = false
    private var socket: WebSocket? = null
    private var joined = false
    private val request = Request.Builder().url("${BuildConfig.SERVER}/ws/$pin").build()

    // Die Geräte-ID ist das Geheimnis, mit dem man nach einem Unterbruch zurück ins Spiel kommt.
    private val hello = buildJsonObject {
        val id = prefs.getString("deviceId", null) ?: UUID.randomUUID().toString().also { prefs.edit().putString("deviceId", it).apply() }
        put("type", "hello")
        put("id", id)
        putLogin(name, teamPin, startCode)
    }.toString()

    init {
        scope.launch { run() }
    }

    /** Hält die Verbindung und meldet sich nach Unterbrüchen neu an. */
    private suspend fun run() {
        while (true) {
            // Der Kanal endet, sobald die Verbindung weg ist.
            val texts = Channel<String>(Channel.UNLIMITED)
            socket = http.newWebSocket(request, object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    webSocket.send(hello)
                }

                override fun onMessage(webSocket: WebSocket, text: String) {
                    texts.trySend(text)
                }

                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                    webSocket.close(1000, null)
                    texts.close()
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    texts.close()
                }
            })
            for (text in texts) {
                closed = handle(text) ?: continue
                socket?.close(1000, null)
                return
            }
            error = "Keine Verbindung. Neuer Versuch …"
            delay(2000)
        }
    }

    /** Gesetzt, wenn das Spiel für dieses Gerät vorbei ist. */
    private fun handle(text: String): Closed? {
        val message = runCatching { json.decodeFromString<Message>(text) }.getOrNull() ?: return null
        if (message.view != null) {
            if (message.view.me == null) return Closed("Du bist nicht mehr im Spiel.")
            joined = true
            show(message.view)
        } else if (message.fatal || !joined) {
            return Closed(message.error ?: "Verbindung beendet", message.team, message.newPin)
        } else {
            error = message.error
        }
        return null
    }

    private fun send(type: String, build: JsonObjectBuilder.() -> Unit = {}) {
        socket?.send(buildJsonObject { put("type", type); build() }.toString())
    }

    override fun answer(value: Double) = send("answer") { put("value", value) }

    // Der Server nimmt Start und Weiter von Spielenden nur in einer Einzelprüfung an.
    override fun start() = send("start")
    override fun next() = send("next")

    override fun close() {
        super.close()
        socket?.close(1000, null)
    }
}

/** Einzelspiel ohne Internet: derselbe Rust-Kern wie auf dem Server wertet auf dem Gerät. Wirft, wenn das Quiz ungültig ist. */
class PracticeSession(quiz: JsonElement) : Session() {
    override val isPractice = true
    private var state = Core.call(buildJsonObject { put("op", "new"); put("quiz", quiz) }).jsonObject.getValue("state")
    private var ticker: Job? = null

    init {
        apply("join") { put("id", "me"); put("name", "Du") }
        apply("start")
    }

    private fun apply(type: String, build: JsonObjectBuilder.() -> Unit = {}) {
        // Läuft gleichmässig weiter, auch wenn jemand die Uhr des Geräts verstellt.
        val now = SystemClock.elapsedRealtime()
        val result: JsonObject = Core.call(buildJsonObject {
            put("op", "apply")
            put("state", state)
            put("event", buildJsonObject { put("type", type); build() })
            put("now", now)
        }).jsonObject
        state = result.getValue("state")
        show(json.decodeFromJsonElement(Core.call(buildJsonObject { put("op", "view"); put("state", state); put("me", "me"); put("now", now) })))
        // Der Server hat dafür einen Alarm; hier löst ein Timer auf, wenn die Zeit um ist.
        ticker?.cancel()
        val deadline = result["deadline"]?.jsonPrimitive?.longOrNull ?: return
        ticker = scope.launch {
            delay(deadline - now + 50)
            send("tick")
        }
    }

    private fun send(type: String, build: JsonObjectBuilder.() -> Unit = {}) {
        runCatching { apply(type, build) }.onFailure { error = it.message }
    }

    override fun start() = Unit
    override fun answer(value: Double) = send("answer") { put("id", "me"); put("value", value) }
    override fun next() = send("next")
}
