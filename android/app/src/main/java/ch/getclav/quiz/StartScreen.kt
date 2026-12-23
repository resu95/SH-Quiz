package ch.getclav.quiz

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import java.io.IOException
import kotlinx.coroutines.launch

@Composable
fun StartScreen(game: Game) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("app", Context.MODE_PRIVATE) }
    var name by remember { mutableStateOf(prefs.getString("name", "").orEmpty()) }
    val setName = { new: String ->
        name = new.take(20)
        prefs.edit().putString("name", name).apply()
    }
    Column(
        Modifier.fillMaxSize().background(Ink).safeDrawingPadding().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        Brand()
        JoinCard(game, prefs, name, setName)
        Practice(game, name, setName)
    }
}

@Composable
private fun JoinCard(game: Game, prefs: SharedPreferences, name: String, setName: (String) -> Unit) {
    // Die PIN wird nie auf dem Gerät gemerkt.
    var teamPin by remember { mutableStateOf("") }
    var pinAgain by remember { mutableStateOf("") }
    var startCode by remember { mutableStateOf("") }
    val canJoin = game.pin.length == 6 && name.isNotBlank() &&
        (!game.needsTeamPin || teamPin.length == 4) && (!game.needsNewPin || (pinAgain == teamPin && startCode.length == 6))
    val join = {
        game.message = null
        game.session = OnlineSession(prefs, game.pin, name.trim(), teamPin.takeIf { game.needsTeamPin }, startCode.takeIf { game.needsNewPin })
    }
    Card {
        // Oben in der Karte: unter dem Knopf läge die Meldung bei der PIN-Wahl ausserhalb des Bildschirms.
        game.message?.let { Problem(it) }
        Field("Spielcode", game.pin, {
            game.pin = digits(it, 6)
            game.needsTeamPin = false
            game.needsNewPin = false
        }, "000000", KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Next), big = true)
        NameField(name, setName, KeyboardActions { if (canJoin) join() else defaultKeyboardAction(ImeAction.Done) })
        if (game.needsNewPin) StartCodeField(startCode) { startCode = it }
        if (game.needsTeamPin) PinField(if (game.needsNewPin) "Neue PIN (4 Ziffern)" else "Deine PIN", teamPin) { teamPin = it }
        if (game.needsNewPin) {
            PinField("PIN wiederholen", pinAgain) { pinAgain = it }
            Text("Nimm eine PIN, die du sonst nirgends brauchst.", color = CardSoft, style = Fonts.text(13))
        }
        ClavButton("Mitspielen", canJoin, join)
    }
}

@Composable
private fun Practice(game: Game, name: String, setName: (String) -> Unit) {
    val context = LocalContext.current
    val store = remember { PracticeStore(context) }
    var signedIn by remember { mutableStateOf(store.signedIn) }
    var quizzes by remember { mutableStateOf<List<PracticeQuiz>?>(null) }
    var logins by remember { mutableIntStateOf(0) }
    LaunchedEffect(logins) {
        quizzes = store.saved()
        if (!store.signedIn) return@LaunchedEffect
        try {
            store.refresh()
        } catch (_: PracticeStore.Denied) {
            signedIn = false
        } catch (_: IOException) {
            // Ohne Internet bleibt einfach die gespeicherte Liste stehen.
        }
        quizzes = store.saved()
    }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Üben ohne Internet", Modifier.semantics { heading() }, color = Kalk, style = Fonts.title(22))
        if (!signedIn) {
            PracticeLogin(store, name, setName) {
                signedIn = true
                logins++
            }
        } else if (quizzes?.isEmpty() == true) {
            Text("Noch keine Übungsquizze. Sobald die Leitung eines freigibt, erscheint es hier.", color = Soft)
        }
        for (quiz in quizzes.orEmpty()) {
            ClavButton({
                game.message = null
                runCatching { PracticeSession(quiz.content) }.onSuccess { game.session = it }.onFailure { game.message = it.message }
            }, face = Quiet) {
                Column(Modifier.weight(1f)) {
                    Text(quiz.title)
                    Text(if (quiz.count == 1) "1 Frage" else "${quiz.count} Fragen", color = CardSoft, style = Fonts.text(13, FontWeight.SemiBold))
                }
                Icon(Icons.Filled.PlayArrow, null)
            }
        }
    }
}

/** Einmalige Anmeldung fürs Üben mit Name und PIN aus dem Team: die Übungsquizze enthalten die Lösungen. */
@Composable
private fun PracticeLogin(store: PracticeStore, name: String, setName: (String) -> Unit, done: () -> Unit) {
    // Die PIN wird nie auf dem Gerät gemerkt, nur der Schlüssel, den der Server dafür gibt.
    var pin by remember { mutableStateOf("") }
    var pinAgain by remember { mutableStateOf("") }
    var startCode by remember { mutableStateOf("") }
    var newPin by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun ready() = !busy && name.isNotBlank() && pin.length == 4 && (!newPin || (pinAgain == pin && startCode.length == 6))
    fun signIn() {
        busy = true
        scope.launch {
            try {
                val refused = store.signIn(name.trim(), pin, startCode.takeIf { newPin }) ?: return@launch done()
                message = refused.error
                newPin = refused.newPin
            } catch (_: IOException) {
                message = "Keine Verbindung. Versuch es später nochmals."
            } finally {
                busy = false
            }
            pin = ""
            pinAgain = ""
        }
    }

    Card {
        Text("Melde dich einmal mit deinem Namen und deiner PIN aus dem Team an. Danach lädt die App die Übungsquizze.", style = Fonts.text(15))
        // Oben in der Karte: weiter unten läge die Meldung hinter dem Ziffernblock.
        message?.let { Problem(it) }
        NameField(name, setName)
        if (newPin) StartCodeField(startCode) { startCode = it }
        // Der Ziffernblock verdeckt den Knopf: mit der vierten Ziffer geht es von selbst los.
        PinField(if (newPin) "Neue PIN (4 Ziffern)" else "Deine PIN", pin) {
            val typed = it != pin
            pin = it
            if (typed && !newPin && ready()) signIn()
        }
        if (newPin) {
            PinField("PIN wiederholen", pinAgain) {
                val typed = it != pinAgain
                pinAgain = it
                if (typed && ready()) signIn()
            }
        }
        ClavButton("Anmelden", ready(), ::signIn)
        if (!newPin) {
            TextButton({ newPin = true }, Modifier.fillMaxWidth(), colors = ButtonDefaults.textButtonColors(contentColor = Ink)) {
                Text("Ich habe noch keine PIN", style = Fonts.text(15, FontWeight.SemiBold))
            }
        }
    }
}

private fun digits(text: String, count: Int) = text.filter { it in '0'..'9' }.take(count)

@Composable
private fun Problem(text: String) = Text(text, color = Bad, style = Fonts.text(15, FontWeight.Bold))

@Composable
private fun NameField(name: String, setName: (String) -> Unit, actions: KeyboardActions = KeyboardActions.Default) =
    Field("Dein Name", name, setName, "Name", KeyboardOptions(KeyboardCapitalization.Words, imeAction = ImeAction.Done), actions = actions)

@Composable
private fun StartCodeField(code: String, set: (String) -> Unit) = Field(
    "Startcode der Leitung", code, { set(it.uppercase().take(6)) }, "ABC234",
    KeyboardOptions(KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Next), big = true,
)

@Composable
private fun PinField(label: String, pin: String, set: (String) -> Unit) =
    Field(label, pin, { set(digits(it, 4)) }, "••••", KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done), big = true, secret = true)
