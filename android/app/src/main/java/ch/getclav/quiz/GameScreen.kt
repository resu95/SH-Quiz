package ch.getclav.quiz

import android.graphics.BitmapFactory
import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.math.ceil
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request

@Composable
fun GameScreen(session: Session, leave: () -> Unit) {
    val view = session.view
    // Szene, deren Vorlauf abgelaufen ist; so bleibt eine neue Frage zu, bis ihr eigener Countdown durch ist.
    val scene = view?.let { it.phase to it.q }
    var opened by remember { mutableStateOf<Pair<Phase, Int>?>(null) }
    var confirmLeave by remember { mutableStateOf(false) }
    val mood by animateColorAsState(mood(view), label = "Stimmung")
    // Am Schluss gibt es nichts mehr zu verlieren, sonst lieber nachfragen.
    val quit = { if (view == null || view.phase == Phase.END) leave() else confirmLeave = true }

    BackHandler(onBack = quit)
    LaunchedEffect(scene) {
        delay(session.opensAt - SystemClock.elapsedRealtime())
        opened = scene
    }
    // Auflösung spürbar machen: Treffer, Fehler oder neutral.
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(scene) {
        if (view?.phase != Phase.REVEAL) return@LaunchedEffect
        haptics.performHapticFeedback(
            when (view.hit) {
                true -> HapticFeedbackType.Confirm
                false -> HapticFeedbackType.Reject
                null -> HapticFeedbackType.ContextClick
            },
        )
    }

    CompositionLocalProvider(LocalContentColor provides Kalk, LocalTextStyle provides Fonts.text().copy(textAlign = TextAlign.Center)) {
        Column(
            Modifier.fillMaxSize().background(mood).safeDrawingPadding().padding(20.dp),
            Arrangement.spacedBy(16.dp),
            Alignment.CenterHorizontally,
        ) {
            Header(session, view, quit)
            Box(Modifier.weight(1f)) {
                if (view == null) {
                    Filling {
                        Space()
                        CircularProgressIndicator(color = Kalk)
                        Text("Verbinde …")
                        Space()
                    }
                } else {
                    // Jede Frage beginnt mit leerem Eingabezustand und oben.
                    key(scene, opened == scene) { Content(session, view, opened == scene, leave) }
                }
            }
            session.error?.let { Text(it, color = Color(0xFFFFB8C1), style = Fonts.text(15, FontWeight.Bold)) }
        }
    }

    if (confirmLeave) {
        AlertDialog(
            onDismissRequest = { confirmLeave = false },
            confirmButton = { TextButton({ confirmLeave = false; leave() }) { Text("Verlassen") } },
            dismissButton = { TextButton({ confirmLeave = false }) { Text("Abbrechen") } },
            title = { Text("Spiel wirklich verlassen?", style = Fonts.title(22)) },
            text = if (view?.solo == true) {
                { Text("Die LZK gilt als abgebrochen, wenn du nicht innert 5 Minuten zurückkommst.") }
            } else {
                null
            },
        )
    }
}

/** Bei der Auflösung und beim Urteil am Schluss färbt sich der ganze Bildschirm. */
private fun mood(view: GameView?): Color {
    val good = when (view?.phase) {
        Phase.END -> view.me?.passed
        Phase.REVEAL -> view.hit
        else -> null
    }
    return if (good == null) Ink else if (good) Good else Bad
}

/** Füllt den Bildschirm; was bei grosser Schrift nicht passt, wird gescrollt statt abgeschnitten. */
@Composable
private fun Filling(content: @Composable ColumnScope.() -> Unit) {
    BoxWithConstraints {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).height(IntrinsicSize.Min),
            Arrangement.spacedBy(16.dp),
            Alignment.CenterHorizontally,
            content,
        )
    }
}

@Composable
private fun ColumnScope.Space(weight: Float = 1f) = Spacer(Modifier.weight(weight))

@Composable
private fun Title(text: String) = Big(text, 34, Modifier.semantics { heading() })

@Composable
private fun Big(text: String, size: Int, modifier: Modifier = Modifier) = Text(text, modifier, textAlign = TextAlign.Center, style = Fonts.title(size))

@Composable
private fun Header(session: Session, view: GameView?, quit: () -> Unit) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        val me = view?.me
        Box(Modifier.weight(1f)) { if (me != null) Pill(if (session.isPractice) "Üben" else me.name) }
        // In der LZK bleibt der Punktestand bis zum Schluss verborgen: er würde verraten, ob eine Antwort richtig war.
        if (me != null && (!view.solo || view.phase == Phase.END)) Pill("${formatted(me.score)} Punkte", sun = true)
        RoundButton("Spiel verlassen", quit) { Icon(Icons.Filled.Close, null) }
    }
}

@Composable
private fun RoundButton(label: String, onClick: () -> Unit, content: @Composable () -> Unit) {
    FilledTonalIconButton(
        onClick,
        Modifier.size(48.dp).semantics { contentDescription = label },
        colors = IconButtonDefaults.filledTonalIconButtonColors(Color.White.copy(alpha = 0.14f), Kalk),
        content = content,
    )
}

@Composable
private fun Content(session: Session, view: GameView, isOpen: Boolean, leave: () -> Unit) {
    val question = view.question
    when (view.phase) {
        Phase.LOBBY -> Filling {
            Space()
            Title(if (view.solo) view.title else "Du bist dabei!")
            Big(view.me?.name.orEmpty(), 28)
            Text(
                if (view.solo) {
                    "${view.total} Fragen, ein Versuch, ohne Pause. Jede Frage hat eine Zeitgrenze, das Ergebnis siehst du am Schluss. Starte, wenn du bereit bist."
                } else {
                    "Gleich geht es los. Schau auf den grossen Bildschirm."
                },
                color = Soft,
            )
            Space(2f)
            if (view.solo) ClavButton("Starten", onClick = session::start)
        }
        Phase.QUESTION -> if (question != null) {
            val answer = view.me?.answer
            if (!isOpen) {
                Lead(question, view.q + 1, view.total, session.opensAt)
            } else if (answer != null) {
                Filling {
                    Space()
                    Title("Antwort gesendet")
                    Big(question.answerText(answer), 22)
                    Text(if (session.isPractice) "Einen Moment …" else "Warte auf die Auflösung …", color = Soft)
                    Space(2f)
                }
            } else {
                OpenQuestion(question, session.deadline, session::answer)
            }
        }
        Phase.REVEAL -> if (question != null && view.me != null) Reveal(session, view, view.me, question)
        Phase.END -> End(session, view, leave)
    }
}

@Composable
private fun End(session: Session, view: GameView, leave: () -> Unit) = Filling {
    val me = view.me
    val rank = me?.rank ?: 0
    Space()
    if (me?.passed != null) {
        Title(if (me.passed) "Bestanden" else "Nicht bestanden")
        Verdict(me.passed)
        Big("${me.hits} von ${view.total} richtig (${me.hits * 100 / view.total.coerceAtLeast(1)} %)", 22)
        Text("Nötig sind ${view.pass} %")
    } else {
        Title(if (session.selfPaced) "Geschafft!" else if (rank in 1..3) "Platz $rank: Gratulation!" else "Fertig!")
    }
    if (!session.selfPaced) Big("Platz $rank von ${view.players.size}", 28)
    Big("${formatted(me?.score ?: 0)} Punkte", 22)
    Space()
    ClavButton("Fertig", onClick = leave)
}

@Composable
private fun Reveal(session: Session, view: GameView, me: Me, question: Question) = Filling {
    val hit = view.hit
    val correct = question.answerText(question.correct ?: 0.0)
    Space()
    if (hit != null) Verdict(hit)
    if (me.answer == null) {
        Title("Keine Antwort")
    } else if (question.type == "choice") {
        Title(if (hit == true) "Richtig!" else "Leider falsch")
    } else {
        Title("Richtig: $correct")
        Text("Du hast ${formatted(me.answer)} geschätzt.")
    }
    // Wer falsch lag oder nichts gesagt hat, sieht die richtige Antwort.
    if (hit != true && (question.type == "choice" || me.answer == null)) Big("Richtig wäre: $correct", 20)
    Big("+${formatted(me.points ?: 0)} Punkte", 28)
    if (me.streak >= 2) Pill("${me.streak} Treffer in Folge: Bonus!", sun = true)
    if (!session.selfPaced) {
        Text("Platz ${me.rank} von ${view.players.size}")
        val moved = me.moved ?: 0
        if (moved != 0) {
            val places = if (abs(moved) == 1) "1 Platz" else "${abs(moved)} Plätze"
            Text(if (moved > 0) "$places gutgemacht" else "$places verloren", style = Fonts.text(weight = FontWeight.Bold))
        }
    }
    Space(2f)
    if (session.selfPaced) ClavButton(if (view.q + 1 < view.total) "Weiter" else "Ergebnis zeigen", onClick = session::next)
}

@Composable
private fun Verdict(good: Boolean) {
    val icon: ImageVector = if (good) Icons.Filled.Check else Icons.Filled.Close
    Icon(icon, null, Modifier.size(96.dp).background(Kalk, CircleShape).padding(20.dp), tint = Ink)
}

/** Läuft mit der Uhr mit; nur was diesen Wert liest, wird neu gezeichnet. */
@Composable
private fun millisUntil(time: Long): Long {
    val left by produceState(time - SystemClock.elapsedRealtime(), time) {
        while (true) {
            value = time - SystemClock.elapsedRealtime()
            delay(100)
        }
    }
    return left.coerceAtLeast(0)
}

private fun wholeSeconds(millis: Long) = ceil(millis / 1000.0).toInt()

/** Vorlauf: sagt an, welche Art Frage kommt, und zählt herunter. */
@Composable
private fun Lead(question: Question, number: Int, total: Int, opensAt: Long) = Filling {
    Text("Frage $number von $total", color = Soft)
    Surface(shape = RoundedCornerShape(8.dp), color = Brass, contentColor = Ink) {
        Text(question.kindLabel, Modifier.padding(horizontal = 16.dp, vertical = 8.dp), style = Fonts.text(weight = FontWeight.Bold))
    }
    Big(question.text, 22)
    Countdown(opensAt)
}

@Composable
private fun Countdown(opensAt: Long) {
    val seconds = wholeSeconds(millisUntil(opensAt)).coerceAtLeast(1)
    Text("$seconds", Modifier.semantics { contentDescription = "Start in $seconds Sekunden" }, color = Brass, style = Fonts.title(130))
}

/** Zeitbalken mit Restsekunden. Die Uhr läuft auf dem Gerät; der Server schickt nur Start und Dauer. */
@Composable
private fun TimerBar(deadline: Long, seconds: Int) {
    val left = millisUntil(deadline)
    val whole = wholeSeconds(left)
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        LinearProgressIndicator(
            progress = { left / (seconds * 1000f) },
            modifier = Modifier.weight(1f).height(10.dp).clearAndSetSemantics {},
            color = if (left <= 5000) Color(0xFFD9705A) else Brass,
            trackColor = Color.White.copy(alpha = 0.14f),
            strokeCap = StrokeCap.Round,
            gapSize = 0.dp,
            drawStopIndicator = {},
        )
        Surface(shape = RoundedCornerShape(8.dp), color = Brass, contentColor = Ink) {
            Text(
                "$whole",
                Modifier.padding(horizontal = 12.dp, vertical = 8.dp).semantics { contentDescription = "Noch $whole Sekunden" },
                style = Fonts.title(18),
            )
        }
    }
}

@Composable
private fun OpenQuestion(question: Question, deadline: Long, answer: (Double) -> Unit) {
    val haptics = LocalHapticFeedback.current
    // Ein kurzer Impuls bestätigt den Tipp, bevor der Server antwortet.
    val send = { value: Double ->
        haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
        answer(value)
    }
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        TimerBar(deadline, question.seconds)
        Filling {
            Big(question.text, 20)
            question.image?.let { RemoteImage(it) }
            val range = question.range
            if (question.options != null) {
                question.options.forEachIndexed { index, text -> Tile(index, text, Modifier.weight(1f)) { send(index.toDouble()) } }
            } else if (range != null) {
                SliderInput(question, range, send)
            } else {
                NumberInput(question, send)
            }
        }
    }
}

@Composable
private fun Tile(index: Int, text: String, modifier: Modifier, onClick: () -> Unit) {
    val slot = index % 4
    ClavButton(onClick, modifier, face = TileFaces[slot], text = TileTexts[slot]) {
        Box(Modifier.size(38.dp).background(Color.White.copy(alpha = 0.9f), RoundedCornerShape(6.dp)), Alignment.Center) {
            Text("${LETTERS[slot]}", color = Ink)
        }
        Text(text, Modifier.weight(1f).padding(start = 12.dp), textAlign = TextAlign.Start)
    }
}

/** Fehlt das Bild (kein Internet beim Üben), bleibt die Frage ohne Bild stehen. */
@Composable
private fun RemoteImage(path: String) {
    val image by produceState<ImageBitmap?>(null, path) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val url = BuildConfig.SERVER.toHttpUrl().resolve(path)!!
                http.newCall(Request.Builder().url(url).build()).execute().use { BitmapFactory.decodeStream(it.body.byteStream()).asImageBitmap() }
            }.getOrNull()
        }
    }
    image?.let { Image(it, null, Modifier.heightIn(max = 180.dp).clip(RoundedCornerShape(12.dp))) }
}

@Composable
private fun ColumnScope.SliderInput(question: Question, range: ClosedFloatingPointRange<Double>, send: (Double) -> Unit) {
    var guess by rememberSaveable { mutableDoubleStateOf(question.snap((range.start + range.endInclusive) / 2)) }
    val haptics = LocalHapticFeedback.current
    val set = { value: Double ->
        val new = question.snap(value)
        // Jeder Rastschritt tickt, wie bei einem Drehrad.
        if (new != guess) haptics.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
        guess = new
    }
    Space()
    Big(question.answerText(guess), 48, Modifier.clearAndSetSemantics {})
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        // Feinjustierung: der Schieber allein trifft auf dem Handy selten genau.
        RoundButton("Weniger", { set(guess - question.step) }) { Text("−", style = Fonts.title(24)) }
        Column(Modifier.weight(1f)) {
            Slider(
                guess.toFloat(),
                { set(it.toDouble()) },
                Modifier.semantics {
                    contentDescription = "Deine Schätzung"
                    stateDescription = question.answerText(guess)
                },
                valueRange = range.start.toFloat()..range.endInclusive.toFloat(),
                colors = SliderDefaults.colors(thumbColor = Brass, activeTrackColor = Brass, inactiveTrackColor = Color.White.copy(alpha = 0.14f)),
            )
            Row(Modifier.fillMaxWidth().clearAndSetSemantics {}, Arrangement.SpaceBetween) {
                Text(formatted(range.start), color = Soft, style = Fonts.text(13, FontWeight.Bold))
                Text(formatted(range.endInclusive), color = Soft, style = Fonts.text(13, FontWeight.Bold))
            }
        }
        RoundButton("Mehr", { set(guess + question.step) }) { Text("+", style = Fonts.title(24)) }
    }
    Space()
    ClavButton("Senden") { send(guess) }
}

@Composable
private fun ColumnScope.NumberInput(question: Question, send: (Double) -> Unit) {
    var guess by rememberSaveable { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    val value = guess.replace(',', '.').toDoubleOrNull()?.takeIf { it.isFinite() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    Box(Modifier.focusRequester(focus)) {
        Card {
            Field(
                if (question.unit.isNullOrEmpty()) "Deine Schätzung" else "Schätzung in ${question.unit}",
                guess, { guess = it }, "0",
                KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done), big = true,
                // Der Ziffernblock verdeckt den Knopf auf kleinen Geräten.
                actions = KeyboardActions { value?.let(send) },
            )
        }
    }
    ClavButton("Senden", value != null) { value?.let(send) }
    Space()
}
