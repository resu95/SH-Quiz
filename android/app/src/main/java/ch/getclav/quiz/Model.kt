package ch.getclav.quiz

import java.text.NumberFormat
import java.util.Locale
import kotlin.math.round
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

val json = Json { ignoreUnknownKeys = true }

@Serializable
enum class Phase {
    @SerialName("lobby") LOBBY,
    @SerialName("question") QUESTION,
    @SerialName("reveal") REVEAL,
    @SerialName("end") END,
}

/** Die Sicht eines Spielers, wie sie Server und Kern liefern (`Game::view` in core/src/lib.rs). */
@Serializable
data class GameView(
    val title: String,
    val phase: Phase,
    val q: Int,
    val total: Int,
    /** Einzelprüfung (LZK): die Person startet selbst. */
    val solo: Boolean = false,
    /** Bestanden-Grenze in Prozent, nur am Schluss. */
    val pass: Int? = null,
    val players: List<Entry>,
    val question: Question? = null,
    @SerialName("left_ms") val leftMs: Long? = null,
    @SerialName("wait_ms") val waitMs: Long? = null,
    val me: Me? = null,
) {
    /** `null`: keine Antwort oder eine Schätzung im Mittelfeld. */
    val hit: Boolean?
        get() {
            val answer = me?.answer ?: return null
            if (question?.type == "choice") return answer == question.correct
            val points = me.points ?: 0
            return if (points >= 900) true else if (points == 0) false else null
        }
}

@Serializable
data class Entry(val name: String, val score: Int)

@Serializable
data class Me(
    val name: String,
    val score: Int,
    val rank: Int,
    val answer: Double? = null,
    val streak: Int,
    val hits: Int = 0,
    /** Nur am Schluss eines Quiz mit Bestanden-Grenze gesetzt. */
    val passed: Boolean? = null,
    val points: Int? = null,
    val moved: Int? = null,
)

@Serializable
data class Question(
    val text: String,
    val image: String? = null,
    val seconds: Int,
    val type: String,
    val options: List<String>? = null,
    val unit: String? = null,
    val correct: Double? = null,
    val min: Double? = null,
    val max: Double? = null,
) {
    val kindLabel: String
        get() = if (type == "estimate") "Schätzfrage" else if (options == listOf("Wahr", "Falsch")) "Wahr oder falsch" else "Multiple Choice"

    /** Gesetzt, wenn die Leitung einen Bereich vorgegeben hat: dann wird mit dem Schieber geschätzt. */
    val range: ClosedFloatingPointRange<Double>?
        get() = if (min != null && max != null && min < max) min..max else null

    /** Ganzzahlige Bereiche rasten auf ganzen Zahlen ein, alle anderen in hundert Schritten (wie im Web). */
    val step: Double
        get() {
            val range = range ?: return 1.0
            val span = range.endInclusive - range.start
            val whole = range.start == round(range.start) && range.endInclusive == round(range.endInclusive)
            return if (whole && span >= 20) 1.0 else span / 100
        }

    /** Nächster Rastpunkt des Schiebers, immer im Bereich. */
    fun snap(value: Double): Double {
        val range = range ?: return value
        return (range.start + round((value - range.start) / step) * step).coerceIn(range)
    }

    /** Eine Antwort in Worten: «C: Gutedel» oder «240 Fl.». */
    fun answerText(value: Double): String {
        if (options != null) return options.getOrNull(value.toInt())?.let { "${LETTERS[value.toInt() % 4]}: $it" } ?: ""
        return listOf(formatted(value), unit ?: "").filter { it.isNotEmpty() }.joinToString(" ")
    }
}

const val LETTERS = "ABCD"

fun formatted(number: Number): String =
    NumberFormat.getInstance(Locale.forLanguageTag("de-CH")).apply { maximumFractionDigits = 2 }.format(number)
