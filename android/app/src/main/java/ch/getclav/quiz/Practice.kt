package ch.getclav.quiz

import android.content.Context
import android.util.AtomicFile
import java.io.File
import java.io.IOException
import java.text.Collator
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

class PracticeQuiz(val id: String, val title: String, val count: Int, val content: JsonElement)

/** Zum Üben freigegebene Quizze, auf dem Gerät gespeichert, damit sie ohne Internet laufen. */
class PracticeStore(context: Context) {
    /** Der Server hat die Anmeldung abgelehnt (keine, abgelaufen, PIN zurückgesetzt, nicht mehr im Team). */
    class Denied : Exception()

    class Refused(val error: String, val newPin: Boolean)

    private val prefs = context.getSharedPreferences("practice", Context.MODE_PRIVATE)
    private val folder = File(context.noBackupFilesDir, "practice").apply { mkdirs() }

    /** Schlüssel aus der Anmeldung mit Name und PIN, im privaten Speicher der App und vom Backup ausgenommen. Die PIN selbst wird nie abgelegt. */
    private var token: String?
        get() = prefs.getString("token", null)
        set(value) = prefs.edit().putString("token", value).apply()

    val signedIn get() = token != null

    /** Meldet sich fürs Üben an. Gibt bei einer Ablehnung den Grund zurück und ob zuerst eine PIN gewählt werden muss. */
    suspend fun signIn(name: String, pin: String, startCode: String?): Refused? = withContext(Dispatchers.IO) {
        @Serializable
        class Reply(val token: String? = null, val error: String? = null, val newPin: Boolean = false)

        val body = buildJsonObject { putLogin(name, pin, startCode) }.toString().toRequestBody()
        val reply = http.newCall(Request.Builder().url("${BuildConfig.SERVER}/practice/login").post(body).build()).execute()
            .use { runCatching { json.decodeFromString<Reply>(it.body.string()) }.getOrElse { throw IOException("Antwort nicht lesbar") } }
        token = reply.token ?: return@withContext Refused(reply.error ?: "Anmeldung fehlgeschlagen", reply.newPin)
        null
    }

    suspend fun saved(): List<PracticeQuiz> = withContext(Dispatchers.IO) {
        files().mapNotNull { file ->
            runCatching {
                val quiz = json.parseToJsonElement(file.readText())
                PracticeQuiz(
                    file.nameWithoutExtension,
                    quiz.jsonObject.getValue("title").jsonPrimitive.content,
                    quiz.jsonObject.getValue("questions").jsonArray.size,
                    quiz,
                )
            }.getOrNull()
        }.sortedWith(compareBy(Collator.getInstance(Locale.GERMAN)) { it.title })
    }

    private fun files() = folder.listFiles { file -> file.extension == "json" }.orEmpty().toList()

    /**
     * Gleicht mit dem Server ab: lädt freigegebene Quizze, entfernt zurückgezogene.
     * shortcut: Bilder werden nicht mitgespeichert und fehlen ohne Internet; bei Bedarf hier mitladen.
     */
    suspend fun refresh() = withContext(Dispatchers.IO) {
        fun fetch(path: String): Pair<Int, String> {
            val request = Request.Builder().url("${BuildConfig.SERVER}/$path").header("Authorization", "Bearer ${token.orEmpty()}").build()
            return http.newCall(request).execute().use { it.code to it.body.string() }
        }
        val (status, list) = fetch("practice")
        if (status == 401) {
            // Kein Zugang mehr: auch die gespeicherten Quizze samt Lösungen verschwinden vom Gerät.
            token = null
            files().forEach { it.delete() }
            throw Denied()
        }
        if (status != 200) throw IOException("Status $status")
        // Die ID wird zum Dateinamen, also nur echte UUIDs annehmen.
        val ids = json.parseToJsonElement(list).jsonArray.map { it.jsonObject.getValue("id").jsonPrimitive.content }
            .filter { runCatching { UUID.fromString(it).toString() == it }.getOrDefault(false) }
        for (id in ids) {
            val (code, quiz) = fetch("practice/$id")
            if (code != 200) continue
            val file = AtomicFile(File(folder, "$id.json"))
            val stream = file.startWrite()
            try {
                stream.write(quiz.encodeToByteArray())
                file.finishWrite(stream)
            } catch (e: IOException) {
                file.failWrite(stream)
                throw e
            }
        }
        files().filter { it.nameWithoutExtension !in ids }.forEach { it.delete() }
    }
}
