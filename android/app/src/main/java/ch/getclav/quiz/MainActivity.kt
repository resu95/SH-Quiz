package ch.getclav.quiz

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel

/** Laufendes Spiel und Beitritt; überlebt das Drehen des Geräts. */
class Game : ViewModel() {
    var session by mutableStateOf<Session?>(null)
    var pin by mutableStateOf("")
    var needsTeamPin by mutableStateOf(false)
    var needsNewPin by mutableStateOf(false)
    var message by mutableStateOf<String?>(null)

    fun leave(closed: Closed? = null) {
        session?.close()
        session = null
        message = closed?.reason
        needsTeamPin = closed?.needsTeamPin == true
        needsNewPin = closed?.needsNewPin == true
    }

    override fun onCleared() {
        session?.close()
    }
}

class MainActivity : ComponentActivity() {
    private val game by viewModels<Game>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(SystemBarStyle.dark(Color.TRANSPARENT), SystemBarStyle.dark(Color.TRANSPARENT))
        Fonts.load(assets)
        setContent {
            ClavTheme {
                val session = game.session
                if (session == null) {
                    StartScreen(game)
                } else {
                    // Der Server hat das Spiel beendet oder den Beitritt abgelehnt: zurück zum Start, mit Begründung.
                    LaunchedEffect(session.closed) { session.closed?.let(game::leave) }
                    GameScreen(session, leave = { game.leave() })
                }
            }
        }
    }
}
