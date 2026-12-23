package ch.getclav.quiz

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Ruft den Rust-Kern auf: JSON rein, der Inhalt von `ok` raus, `err` wird zum Fehler. */
object Core {
    init {
        System.loadLibrary("quiz")
    }

    private external fun call(request: ByteArray): ByteArray

    fun call(request: JsonObject): JsonElement {
        val reply = json.parseToJsonElement(call(request.toString().encodeToByteArray()).decodeToString()).jsonObject
        reply["err"]?.let { error(it.jsonPrimitive.content) }
        return reply["ok"] ?: error("Leere Antwort vom Kern")
    }
}
